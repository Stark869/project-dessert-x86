/* ipu3-webcam: the camera and the loopback device it is copied to. See cam.h. */
#include "cam.h"
#include <errno.h>
#include <fcntl.h>
#include <linux/media-bus-format.h>
#include <linux/media.h>
#include <linux/v4l2-subdev.h>
#include <linux/videodev2.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <unistd.h>

static int ask(int fd, unsigned long what, void *data)
{
	int ret;

	while ((ret = ioctl(fd, what, data)) < 0 && errno == EINTR)
		;
	return ret;
}

static bool failed(const char *what)
{
	note("%s: %s", what, strerror(errno));
	return false;
}

/* --- pixel formats --- */

static const struct format {
	uint32_t wire, memory;		/* between sensor and receiver, and as the IPU3 writes it */
	struct filter filter;
} formats[] = {
	{ MEDIA_BUS_FMT_SRGGB10_1X10, V4L2_PIX_FMT_IPU3_SRGGB10, { .green_first = false, .red_first = true } },
	{ MEDIA_BUS_FMT_SGRBG10_1X10, V4L2_PIX_FMT_IPU3_SGRBG10, { .green_first = true, .red_first = true } },
	{ MEDIA_BUS_FMT_SGBRG10_1X10, V4L2_PIX_FMT_IPU3_SGBRG10, { .green_first = true, .red_first = false } },
	{ MEDIA_BUS_FMT_SBGGR10_1X10, V4L2_PIX_FMT_IPU3_SBGGR10, { .green_first = false, .red_first = false } },
};

static const struct format *format_for(uint32_t wire)
{
	for (size_t i = 0; i < sizeof(formats) / sizeof(formats[0]); i++)
		if (formats[i].wire == wire)
			return &formats[i];
	return NULL;
}

bool filter_for(uint32_t code, struct filter *filter)
{
	const struct format *f = format_for(code);

	if (f)
		*filter = f->filter;
	return f;
}

/* --- controls --- */

void knob_read(int fd, struct knob *k, uint32_t id)
{
	struct v4l2_queryctrl range = { .id = id };
	struct v4l2_control value = { .id = id };

	*k = (struct knob){ .id = id };
	if (ask(fd, VIDIOC_QUERYCTRL, &range) || range.flags & V4L2_CTRL_FLAG_DISABLED)
		return;
	k->there = true;
	k->min = range.minimum;
	k->max = range.maximum;
	k->normal = range.default_value;
	k->now = ask(fd, VIDIOC_G_CTRL, &value) ? k->normal : value.value;
}

/* false: the sensor refused */
bool knob_turn(int fd, struct knob *k, int value)
{
	struct v4l2_control set = { .id = k->id, .value = clamp(value, k->min, k->max) };

	if (set.value == k->now)
		return true;
	if (ask(fd, VIDIOC_S_CTRL, &set))
		return false;
	k->now = clamp(value, k->min, k->max);
	return true;
}

long long control64(int fd, uint32_t id)
{
	struct v4l2_ext_control control = { .id = id };
	struct v4l2_ext_controls list = { .which = V4L2_CTRL_WHICH_CUR_VAL, .count = 1, .controls = &control };

	return ask(fd, VIDIOC_G_EXT_CTRLS, &list) ? 0 : control.value64;
}

/* --- the wiring, as the kernel describes it: entities (chips), their pads (plugs), links (wires) and device nodes --- */

struct wiring {
	struct media_v2_topology t;
	struct media_v2_entity *entity;
	struct media_v2_interface *node;
	struct media_v2_pad *pad;
	struct media_v2_link *link;
};

static void wiring_free(struct wiring *w)
{
	free(w->entity), free(w->node), free(w->pad), free(w->link);
	memset(w, 0, sizeof(*w));
}

static bool wiring_read(int media, struct wiring *w)
{
	memset(w, 0, sizeof(*w));
	if (ask(media, MEDIA_IOC_G_TOPOLOGY, &w->t))		/* how many there are */
		return false;
	w->entity = calloc(w->t.num_entities + 1, sizeof(*w->entity));
	w->node = calloc(w->t.num_interfaces + 1, sizeof(*w->node));
	w->pad = calloc(w->t.num_pads + 1, sizeof(*w->pad));
	w->link = calloc(w->t.num_links + 1, sizeof(*w->link));
	w->t.ptr_entities = (uintptr_t)w->entity;
	w->t.ptr_interfaces = (uintptr_t)w->node;
	w->t.ptr_pads = (uintptr_t)w->pad;
	w->t.ptr_links = (uintptr_t)w->link;
	if (w->entity && w->node && w->pad && w->link && !ask(media, MEDIA_IOC_G_TOPOLOGY, &w->t))
		return true;
	wiring_free(w);
	return false;
}

static const struct media_v2_pad *pad_by_id(const struct wiring *w, uint32_t id)
{
	for (uint32_t i = 0; i < w->t.num_pads; i++)
		if (w->pad[i].id == id)
			return &w->pad[i];
	return NULL;
}

/* Follow a wire out of ENTITY to one whose name contains NAME */
static const struct media_v2_entity *next_entity(const struct wiring *w, uint32_t entity, const char *name, const struct media_v2_pad **out,
						 const struct media_v2_pad **in)
{
	for (uint32_t i = 0; i < w->t.num_links; i++) {
		if ((w->link[i].flags & MEDIA_LNK_FL_LINK_TYPE) != MEDIA_LNK_FL_DATA_LINK)
			continue;
		*out = pad_by_id(w, w->link[i].source_id);
		*in = pad_by_id(w, w->link[i].sink_id);
		if (!*out || !*in || (*out)->entity_id != entity)
			continue;
		for (uint32_t k = 0; k < w->t.num_entities; k++)
			if (w->entity[k].id == (*in)->entity_id && strstr(w->entity[k].name, name))
				return &w->entity[k];
	}
	return NULL;
}

/* The device node of an entity: /dev/... in PATH, and in I2C (if given) the name of the I2C device behind it. */
static void node_of(const struct wiring *w, uint32_t entity, char *path, size_t size, char *i2c, size_t i2c_size)
{
	path[0] = 0;
	if (i2c)
		i2c[0] = 0;
	for (uint32_t i = 0; i < w->t.num_links; i++) {
		if ((w->link[i].flags & MEDIA_LNK_FL_LINK_TYPE) != MEDIA_LNK_FL_INTERFACE_LINK || w->link[i].sink_id != entity)
			continue;
		for (uint32_t k = 0; k < w->t.num_interfaces; k++) {
			char link[80], target[300];
			ssize_t length;

			if (w->node[k].id != w->link[i].source_id)
				continue;
			snprintf(link, sizeof(link), "/sys/dev/char/%u:%u", w->node[k].devnode.major, w->node[k].devnode.minor);
			length = readlink(link, target, sizeof(target) - 1);
			if (length <= 0)
				return;
			target[length] = 0;
			snprintf(path, size, "/dev/%.40s", strrchr(target, '/') ? strrchr(target, '/') + 1 : target);
			strcat(link, "/device");
			length = i2c ? readlink(link, target, sizeof(target) - 1) : 0;
			if (length > 0) {
				target[length] = 0;
				snprintf(i2c, i2c_size, "%.90s", strrchr(target, '/') ? strrchr(target, '/') + 1 : target);
			}
			return;
		}
	}
}

/* Does the lens driver belong to this sensor (names of the I2C devices)? The kernel calls it "<sensor>-VCM". 1: yes, 0: to another one,
 * -1: it has no such name. */
int lens_of(const char *sensor, const char *lens)
{
	size_t length = strlen(lens);

	if (!*sensor || length < 4 || strcmp(lens + length - 4, "-VCM"))
		return -1;
	return strlen(sensor) == length - 4 && !strncmp(sensor, lens, length - 4);
}

/* "ov8858 10-0010" and "dw9714 10-000c" are on the same I2C bus */
static bool same_bus(const char *a, const char *b)
{
	const char *bus_a = strchr(a, ' '), *bus_b = strchr(b, ' ');
	size_t length = bus_a ? strcspn(bus_a, "-") : 0;

	return bus_a && bus_b && bus_a[length] == '-' && !strncmp(bus_a, bus_b, length + 1);
}

static void find_lens(struct camera *c, const struct wiring *w, const char *sensor_i2c)
{
	for (uint32_t i = 0; i < w->t.num_entities; i++) {
		char node[48], i2c[96];
		int ours;

		if (w->entity[i].function != MEDIA_ENT_F_LENS)
			continue;
		node_of(w, w->entity[i].id, node, sizeof(node), i2c, sizeof(i2c));
		/* two sensors can share a bus, so the name goes first */
		ours = lens_of(sensor_i2c, i2c);
		if (ours == 1 || (ours < 0 && same_bus(c->sensor, w->entity[i].name))) {
			snprintf(c->lens, sizeof(c->lens), "%s", w->entity[i].name);
			snprintf(c->lens_node, sizeof(c->lens_node), "%s", node);
		}
	}
}

/* What the sensor can deliver. false: nothing this program understands */
static bool read_abilities(struct camera *c, bool explain)
{
	struct v4l2_subdev_format now = { .which = V4L2_SUBDEV_FORMAT_ACTIVE, .pad = c->out.pad };
	struct v4l2_subdev_mbus_code_enum code = { .which = V4L2_SUBDEV_FORMAT_ACTIVE, .pad = c->out.pad };
	struct v4l2_subdev_frame_size_enum size = { .which = V4L2_SUBDEV_FORMAT_ACTIVE, .pad = c->out.pad };
	struct knob k;

	if (!ask(c->sensor_fd, VIDIOC_SUBDEV_G_FMT, &now))
		c->code = now.format.code;
	for (; !format_for(c->code) && !ask(c->sensor_fd, VIDIOC_SUBDEV_ENUM_MBUS_CODE, &code); code.index++)
		if (format_for(code.code))
			c->code = code.code;
	if (!format_for(c->code)) {
		if (explain)
			note("%s: no raw format with 10 bits (it has 0x%x)", c->sensor, c->code);
		return false;
	}
	size.code = c->code;
	for (; size.index < 16 && !ask(c->sensor_fd, VIDIOC_SUBDEV_ENUM_FRAME_SIZE, &size); size.index++)
		c->sizes[c->size_count++] = (struct size){ size.max_width, size.max_height };
	knob_read(c->sensor_fd, &k, V4L2_CID_CAMERA_ORIENTATION);
	c->facing = k.there ? k.now : -1;
	knob_read(c->sensor_fd, &k, V4L2_CID_CAMERA_SENSOR_ROTATION);
	c->degrees = k.there ? k.now : 0;
	return true;
}

static bool fill_in(struct camera *c, const struct wiring *w, const struct media_v2_entity *sensor, bool explain)
{
	const struct media_v2_entity *receiver, *capture = NULL;
	const struct media_v2_pad *out, *in, *out2, *in2;
	char i2c[96];

	snprintf(c->sensor, sizeof(c->sensor), "%s", sensor->name);
	node_of(w, sensor->id, c->sensor_node, sizeof(c->sensor_node), i2c, sizeof(i2c));
	receiver = next_entity(w, sensor->id, "ipu3-csi2", &out, &in);
	if (receiver) {
		c->out.entity = sensor->id, c->out.pad = out->index;
		c->in.entity = receiver->id, c->in.pad = in->index;
		node_of(w, receiver->id, c->receiver_node, sizeof(c->receiver_node), NULL, 0);
		capture = next_entity(w, receiver->id, "ipu3-cio2", &out2, &in2);
	}
	if (capture)
		node_of(w, capture->id, c->capture_node, sizeof(c->capture_node), NULL, 0);
	if (!c->sensor_node[0] || !c->receiver_node[0] || !c->capture_node[0]) {
		if (explain)
			note("%s: not wired up completely (sensor '%s', receiver '%s', capture '%s')", c->sensor, c->sensor_node,
			     c->receiver_node, c->capture_node);
		return false;
	}
	find_lens(c, w, i2c);
	c->sensor_fd = open(c->sensor_node, O_RDWR | O_CLOEXEC);
	if (c->sensor_fd < 0)
		return explain && failed(c->sensor_node);
	return read_abilities(c, explain);
}

/* The camera whose sensor's name contains NAME, or (NAME is NULL) the one with this NUMBER, from 0 */
bool camera_find(struct camera *c, const char *name, int number, bool explain)
{
	for (int i = 0; i < 16; i++) {
		struct media_device_info info = { 0 };
		struct wiring w;
		char path[24];
		int media;

		snprintf(path, sizeof(path), "/dev/media%d", i);
		media = open(path, O_RDWR | O_CLOEXEC);
		if (media < 0)
			continue;
		if (ask(media, MEDIA_IOC_DEVICE_INFO, &info) || strcmp(info.driver, "ipu3-cio2") || !wiring_read(media, &w)) {
			close(media);
			continue;
		}
		for (uint32_t k = 0; k < w.t.num_entities; k++) {
			if (w.entity[k].function != MEDIA_ENT_F_CAM_SENSOR || (name && !strcasestr(w.entity[k].name, name)))
				continue;
			*c = (struct camera){ .media = media, .sensor_fd = -1, .receiver_fd = -1, .capture_fd = -1, .lens_fd = -1 };
			if (fill_in(c, &w, &w.entity[k], explain) && (name || !number--)) {
				wiring_free(&w);
				return true;
			}
			if (c->sensor_fd >= 0)
				close(c->sensor_fd);
		}
		wiring_free(&w);
		close(media);
	}
	return false;
}

/* --- frames --- */

#define CAPTURE V4L2_BUF_TYPE_VIDEO_CAPTURE_MPLANE

static bool send_buffer(struct camera *c, unsigned long what, struct v4l2_buffer *b, struct v4l2_plane *plane, int number)
{
	memset(plane, 0, sizeof(*plane));
	*b = (struct v4l2_buffer){ .type = CAPTURE, .memory = V4L2_MEMORY_MMAP, .index = number, .m.planes = plane, .length = 1 };
	return !ask(c->capture_fd, what, b);
}

static void drop_buffers(struct camera *c)
{
	struct v4l2_requestbuffers none = { .type = CAPTURE, .memory = V4L2_MEMORY_MMAP };

	while (c->buffer_count > 0) {
		c->buffer_count--;
		munmap(c->buffer[c->buffer_count].data, c->buffer[c->buffer_count].length);
	}
	if (c->capture_fd >= 0)
		ask(c->capture_fd, VIDIOC_REQBUFS, &none);
}

void camera_close(struct camera *c)
{
	int *const all[] = { &c->lens_fd, &c->capture_fd, &c->receiver_fd, &c->sensor_fd, &c->media };

	camera_stop(c);
	drop_buffers(c);
	for (size_t i = 0; i < sizeof(all) / sizeof(all[0]); i++) {
		if (*all[i] >= 0)
			close(*all[i]);
		*all[i] = -1;
	}
}

static bool set_pad(int fd, int pad, struct v4l2_mbus_framefmt *format)
{
	struct v4l2_subdev_format f = { .which = V4L2_SUBDEV_FORMAT_ACTIVE, .pad = pad, .format = *format };

	if (ask(fd, VIDIOC_SUBDEV_S_FMT, &f))
		return false;
	*format = f.format;
	return true;
}

/* Every part between the lens and the memory gets the same size and format, starting with the sensor, which may change them. */
static bool set_up(struct camera *c, struct size size)
{
	struct media_link_desc wire = { .source = { .entity = c->out.entity, .index = c->out.pad, .flags = MEDIA_PAD_FL_SOURCE },
					.sink = { .entity = c->in.entity, .index = c->in.pad, .flags = MEDIA_PAD_FL_SINK },
					.flags = MEDIA_LNK_FL_ENABLED };
	struct v4l2_mbus_framefmt frame = { .width = size.w, .height = size.h, .code = c->code, .field = V4L2_FIELD_NONE }, same;
	struct v4l2_requestbuffers want = { .count = BUFFERS, .type = CAPTURE, .memory = V4L2_MEMORY_MMAP };
	struct v4l2_format memory = { .type = CAPTURE };

	if (c->capture_fd < 0 && (c->capture_fd = open(c->capture_node, O_RDWR | O_NONBLOCK | O_CLOEXEC)) < 0)
		return failed(c->capture_node);
	if (c->receiver_fd < 0 && (c->receiver_fd = open(c->receiver_node, O_RDWR | O_CLOEXEC)) < 0)
		return failed(c->receiver_node);
	if (ask(c->media, MEDIA_IOC_SETUP_LINK, &wire))
		return failed("connect the sensor");
	if (!set_pad(c->sensor_fd, c->out.pad, &frame))
		return failed("set the sensor's size");
	if (!format_for(frame.code)) {
		note("the sensor changed to format 0x%x", frame.code);
		return false;
	}
	c->code = frame.code;
	for (int pad = 0; pad < 2; pad++) {	/* in and out; what does not fit shows when the stream starts */
		same = frame;
		set_pad(c->receiver_fd, pad ? 1 : c->in.pad, &same);
	}

	memory.fmt.pix_mp.width = frame.width;
	memory.fmt.pix_mp.height = frame.height;
	memory.fmt.pix_mp.pixelformat = format_for(frame.code)->memory;
	memory.fmt.pix_mp.field = V4L2_FIELD_NONE;
	memory.fmt.pix_mp.num_planes = 1;
	if (ask(c->capture_fd, VIDIOC_S_FMT, &memory))
		return failed("set the picture format");
	if (memory.fmt.pix_mp.width != frame.width || memory.fmt.pix_mp.height != frame.height) {
		note("the receiver wants %ux%u, the sensor sends %ux%u", memory.fmt.pix_mp.width, memory.fmt.pix_mp.height, frame.width,
		     frame.height);
		return false;
	}
	c->line = memory.fmt.pix_mp.plane_fmt[0].bytesperline;
	if (c->line < packed_line(frame.width))
		c->line = packed_line(frame.width);

	if (ask(c->capture_fd, VIDIOC_REQBUFS, &want) || want.count < 2)
		return failed("get memory for frames");
	for (uint32_t i = 0; i < want.count && i < BUFFERS; i++) {
		struct v4l2_plane plane;
		struct v4l2_buffer b;
		void *data;

		if (!send_buffer(c, VIDIOC_QUERYBUF, &b, &plane, i))
			return failed("ask for a frame's memory");
		data = mmap(NULL, plane.length, PROT_READ, MAP_SHARED, c->capture_fd, plane.m.mem_offset);
		if (data == MAP_FAILED)
			return failed("map a frame's memory");
		c->buffer[i].data = data;
		c->buffer[i].length = plane.length;
		c->buffer_count++;
		if (plane.length < (size_t)c->line * frame.height) {
			note("a frame has %u bytes, %zu expected", plane.length, (size_t)c->line * frame.height);
			return false;
		}
	}
	c->size = (struct size){ frame.width, frame.height };
	note("%s: %dx%d, format 0x%x, %d buffers, %d bytes a line", c->sensor, c->size.w, c->size.h, c->code, c->buffer_count, c->line);
	return true;
}

bool camera_set_size(struct camera *c, struct size size)
{
	camera_stop(c);
	drop_buffers(c);
	c->size = (struct size){ 0 };
	return set_up(c, size);
}

bool camera_start(struct camera *c)
{
	int type = CAPTURE;

	for (int i = 0; i < c->buffer_count; i++) {
		struct v4l2_plane plane;
		struct v4l2_buffer b;

		if (!send_buffer(c, VIDIOC_QBUF, &b, &plane, i))
			break;		/* STREAMON tells what is wrong */
	}
	c->streaming = !ask(c->capture_fd, VIDIOC_STREAMON, &type);
	if (!c->streaming) {
		failed("start the sensor");
		ask(c->capture_fd, VIDIOC_STREAMOFF, &type);	/* takes the buffers back */
	}
	return c->streaming;
}

void camera_stop(struct camera *c)
{
	int type = CAPTURE;

	if (c->streaming)
		ask(c->capture_fd, VIDIOC_STREAMOFF, &type);
	c->streaming = false;
}

void camera_give_back(struct camera *c, int buffer)
{
	struct v4l2_plane plane;
	struct v4l2_buffer b;

	send_buffer(c, VIDIOC_QBUF, &b, &plane, buffer);
}

/* The newest frame's buffer; older ones are given back at once, so that the receiver never runs out of them. -1: none, or a broken one,
 * -2: something is wrong. */
int camera_frame(struct camera *c, int *skipped)
{
	int newest = -1;
	bool broken = false;

	for (;;) {
		struct v4l2_plane plane;
		struct v4l2_buffer b;

		if (!send_buffer(c, VIDIOC_DQBUF, &b, &plane, 0))
			break;
		if (newest >= 0) {
			camera_give_back(c, newest);
			++*skipped;
		}
		newest = b.index;
		broken = b.flags & V4L2_BUF_FLAG_ERROR;
	}
	if (errno != EAGAIN && newest < 0) {
		failed("get a frame");
		return -2;
	}
	if (broken) {
		camera_give_back(c, newest);
		return -1;
	}
	return newest;
}

/* --- the loopback device --- */

int output_open(const char *path, struct size size)
{
	struct v4l2_format f = { .type = V4L2_BUF_TYPE_VIDEO_OUTPUT };
	int fd = open(path, O_RDWR | O_CLOEXEC);

	if (fd < 0) {
		failed(path);
		return -1;
	}
	f.fmt.pix = (struct v4l2_pix_format){ .width = size.w, .height = size.h, .pixelformat = V4L2_PIX_FMT_YUYV, .field = V4L2_FIELD_NONE,
					      .bytesperline = size.w * 2, .sizeimage = size.w * size.h * 2,
					      .colorspace = V4L2_COLORSPACE_SRGB };
	if (ask(fd, VIDIOC_S_FMT, &f))
		failed("set the output size");		/* an app has it open already: then its size counts */
	return fd;
}

struct size output_size(int fd, struct size otherwise)
{
	struct v4l2_format f = { .type = V4L2_BUF_TYPE_VIDEO_OUTPUT };

	if (ask(fd, VIDIOC_G_FMT, &f) || f.fmt.pix.width < 16 || f.fmt.pix.height < 16)
		return otherwise;
	return (struct size){ f.fmt.pix.width & ~1, f.fmt.pix.height };
}

/* Is an app looking? Our v4l2loopback counts its readers; without that count better always yes. */
bool output_watched(int fd)
{
	struct v4l2_control readers = { .id = (V4L2_CID_USER_BASE | 0xf000) + 4 };

	return ask(fd, VIDIOC_G_CTRL, &readers) || readers.value > 0;
}
