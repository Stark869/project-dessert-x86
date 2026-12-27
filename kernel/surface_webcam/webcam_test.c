// SPDX-License-Identifier: GPL-2.0
/* surface-webcam.c with a made-up camera, media controller and v4l2loopback; run by test.sh. */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <unistd.h>

static int fake_open(const char *name, int flags);
static int fake_ioctl(int fd, unsigned long request, void *data);
static void *fake_mmap(void *at, size_t size, int prot, int flags, int fd, off_t offset);
static int fake_poll(struct pollfd *fds, nfds_t count, int ms);
static ssize_t fake_write(int fd, const void *data, size_t size);
static int fake_usleep(unsigned int us);
#define open fake_open
#define ioctl fake_ioctl
#define mmap fake_mmap
#define poll fake_poll
#define write fake_write
#define usleep fake_usleep
#define close(fd) ((void)(fd))
#define main webcam_main
#include "surface-webcam.c"
#undef main
#undef write
#undef open
#undef close

enum { MEDIA = 100, CAMERA, LOOPBACK, SENSOR, OTHER };
#define ROW 1952
#define BUFFER_SIZE (ROW * RAW_HEIGHT * 2)

static int failed;
static char events[4000];		/* what the program did, in letters; see the ioctls */
static uint16_t *memory[4];
static bool queued[4], streaming, linked, wrong_format;
static int waits, pictures, out_width = WIDTH, out_height = HEIGHT, exposure;

static void expect(bool good, const char *what)
{
	printf("%s %s\n", good ? "PASS" : "FAIL", what);
	failed += !good;
}

static void event(char c)
{
	size_t n = strlen(events);

	if (n + 1 < sizeof(events))
		events[n] = c;
}

/* Colour bars as the sensor would see them: a scene of WHAT(x, y) -> 0..1 for each colour, upside down. */
static void scene(uint16_t *raw, double (*light)(int colour, double x, double y), double r, double b)
{
	for (int y = 0; y < RAW_HEIGHT; y++) {
		for (int x = 0; x < RAW_WIDTH; x++) {
			int colour = (x ^ y) & 1 ? (y & 1 ? BLUE : RED) : GREEN;
			double level = light(colour, 1 - (x - LEFT + 0.5) / WIDTH, 1 - (y - TOP + 0.5) / HEIGHT);

			raw[y * ROW + x] = BLACK + lround(level * (WHITE - BLACK) * (colour == RED ? r : colour == BLUE ? b : 1));
		}
	}
}
static double grey(int colour, double x, double y) { (void)colour, (void)x, (void)y; return 0.24; }
static double dark(int colour, double x, double y) { (void)colour, (void)x, (void)y; return 0; }
/* top left red, top right green, bottom left blue, bottom right white */
static double corners(int colour, double x, double y)
{
	return y < 0.5 ? (x < 0.5 ? colour == RED : colour == GREEN) * 0.4 : x < 0.5 ? (colour == BLUE) * 0.4 : 0.4;
}
/* a disc in the middle, a quarter of the height in radius */
static double disc(int colour, double x, double y)
{
	double dx = (x - 0.5) * WIDTH, dy = (y - 0.5) * HEIGHT;

	(void)colour;
	return dx * dx + dy * dy < 270.0 * 270 ? 0.5 : 0;
}

static void rgb(const uint8_t *picture, int width, int x, int y, int out[3])
{
	const uint8_t *p = picture + (y * width + (x & ~1)) * 2;
	double light = p[x & 1 ? 2 : 0], u = p[1] - 128, v = p[3] - 128;

	out[RED] = light + 1.402 * v;
	out[GREEN] = light - 0.344 * u - 0.714 * v;
	out[BLUE] = light + 1.772 * u;
}

static void test_pictures(void)
{
	static uint16_t raw[ROW * RAW_HEIGHT];
	static uint8_t picture[WIDTH * HEIGHT * 2];
	struct look look;
	int c[3], left, right, top, bottom;

	first_look(&look);
	scene(raw, corners, 1 / 2.15, 1 / 1.9);
	for (int small = 0; small < 2; small++) {
		int w = small ? 640 : WIDTH, h = small ? 360 : HEIGHT;

		develop(&look, raw, ROW, picture, w, h);
		rgb(picture, w, w / 4, h / 4, c);
		expect(c[RED] > 150 && c[GREEN] < 60 && c[BLUE] < 60, "red is at the top left");
		rgb(picture, w, w * 3 / 4, h / 4, c);
		expect(c[GREEN] > 150 && c[RED] < 60 && c[BLUE] < 60, "green is at the top right");
		rgb(picture, w, w / 4, h * 3 / 4, c);
		expect(c[BLUE] > 60 && c[BLUE] > c[RED] + 40 && c[BLUE] > c[GREEN] + 40, "blue is at the bottom left");
		rgb(picture, w, w * 3 / 4, h * 3 / 4, c);
		expect(c[RED] > 200 && abs(c[RED] - c[GREEN]) < 6 && abs(c[BLUE] - c[GREEN]) < 6, "white is at the bottom right");
	}
	/* round things stay round in both shapes */
	scene(raw, disc, 1 / 2.15, 1 / 1.9);
	for (int wide = 0; wide < 2; wide++) {
		int w = wide ? 1280 : 640, h = wide ? 720 : 480;

		develop(&look, raw, ROW, picture, w, h);
		for (left = 0; left < w && picture[(h / 2 * w + left) * 2] < 100; left++);
		for (right = w - 1; right > 0 && picture[(h / 2 * w + right) * 2] < 100; right--);
		for (top = 0; top < h && picture[(top * w + w / 2) * 2] < 100; top++);
		for (bottom = h - 1; bottom > 0 && picture[(bottom * w + w / 2) * 2] < 100; bottom--);
		expect(abs((right - left) - (bottom - top)) <= 4 && abs((right - left) - h / 2) <= 4 && abs(right + left - w) <= 4,
		       wide ? "a disc is round and in the middle (16:9)" : "a disc is round and in the middle (4:3)");
	}
	/* warm light: red 1/1.95 of green, blue 1/2.25; the look follows until grey is grey */
	scene(raw, grey, 1 / 1.95, 1 / 2.25);
	for (int i = 0; i < 150; i++)
		adjust_look(&look, raw, ROW);
	expect(fabs(look.balance[RED] - 1.95) < 0.02 && fabs(look.balance[BLUE] - 2.25) < 0.02, "the white balance finds the light's colour");
	expect(fabs(look.exposure - 1) < 0.02, "a well lit scene is left as it is");
	scene(raw, dark, 1, 1);
	for (int i = 0; i < 100; i++)
		adjust_look(&look, raw, ROW);
	expect(isfinite(look.exposure) && look.exposure <= 4.5, "darkness does no harm");
	memset(raw, 0xff, sizeof(raw));
	develop(&look, raw, ROW, picture, WIDTH, HEIGHT);
	for (int i = 0; i < 200; i++)
		adjust_look(&look, raw, ROW);
	expect(fabs(look.exposure - 0.6) < 0.01, "too much light: darker down to the limit");
}

/* ---- the made-up devices ---- */

static int fake_open(const char *name, int flags)
{
	(void)flags;
	if (!strcmp(name, "/dev/media0")) return MEDIA;
	if (!strcmp(name, "/dev/video0")) return CAMERA;
	if (!strcmp(name, "/dev/video42")) return LOOPBACK;
	if (!strcmp(name, "/dev/v4l-subdev0")) return SENSOR;
	if (!strcmp(name, "/dev/v4l-subdev3")) return OTHER;
	errno = ENOENT;
	return -1;
}

static int no(int error)
{
	errno = error;
	return -1;
}

static int fake_ioctl(int fd, unsigned long request, void *data)
{
	static int oldest;

	if (fd == MEDIA && request == MEDIA_IOC_ENUM_ENTITIES) {
		static const char *const names[] = { "ov02c10 1-0036", "Intel IPU7 CSI2 0", "Intel IPU7 ISYS Capture 0", "Intel IPU7 ISYS Capture 1" };
		struct media_entity_desc *e = data;
		unsigned int next = (e->id & ~MEDIA_ENT_ID_FLAG_NEXT) + 1;

		if (next > 4) return no(EINVAL);
		e->id = next;
		strcpy(e->name, names[next - 1]);
		return 0;
	}
	if (fd == MEDIA && request == MEDIA_IOC_SETUP_LINK) {
		struct media_link_desc *l = data;

		linked = l->source.entity == 2 && l->source.index == 1 && l->sink.entity == 3 && l->sink.index == 0 && l->flags == MEDIA_LNK_FL_ENABLED;
		return 0;
	}
	if (fd == SENSOR || fd == OTHER) {
		if (request == VIDIOC_SUBDEV_G_FMT) {
			((struct v4l2_subdev_format *)data)->format.code = fd == SENSOR ? RAW_BUS_FORMAT : 0x2008;
			return 0;
		}
		if (request == VIDIOC_SUBDEV_S_FMT) {
			struct v4l2_subdev_format *f = data;

			if (fd == OTHER || f->format.width != 1928 || f->format.height != 1092) wrong_format = true;
			return 0;
		}
		if (request == VIDIOC_S_CTRL) {
			struct v4l2_control *c = data;

			if (c->id == V4L2_CID_EXPOSURE && fd == SENSOR) exposure = c->value;
			return fd == SENSOR ? 0 : no(EINVAL);
		}
	}
	if (fd == LOOPBACK && request == VIDIOC_G_CTRL) {
		struct v4l2_control *c = data;

		if (c->id != 0x98f904) return no(EINVAL);
		/* nobody at first; then somebody for 12 pictures, a pause, somebody again until the end */
		c->value = waits >= 5 && (pictures < 12 || waits >= 10);
		return 0;
	}
	if (fd == LOOPBACK && (request == VIDIOC_S_FMT || request == VIDIOC_G_FMT)) {
		struct v4l2_format *f = data;

		if (request == VIDIOC_S_FMT) return f->fmt.pix.pixelformat == V4L2_PIX_FMT_YUYV ? 0 : no(EINVAL);
		f->fmt.pix.width = out_width;
		f->fmt.pix.height = out_height;
		return 0;
	}
	if (fd == CAMERA) {
		struct v4l2_buffer *b = data;

		switch (request) {
		case VIDIOC_S_FMT:
			((struct v4l2_format *)data)->fmt.pix.bytesperline = ROW * 2;
			return 0;
		case VIDIOC_REQBUFS:
			return 0;
		case VIDIOC_QUERYBUF:
			b->length = BUFFER_SIZE;
			b->m.offset = b->index;
			return 0;
		case VIDIOC_QBUF:
			if (queued[b->index]) return no(EINVAL);
			queued[b->index] = true;
			return 0;
		case VIDIOC_STREAMON:
			event('+');
			streaming = true;
			return linked && exposure ? 0 : no(EPIPE);
		case VIDIOC_STREAMOFF:
			event('-');
			streaming = false;
			exposure = 0;			/* the sensor forgets */
			memset(queued, 0, sizeof(queued));
			return 0;
		case VIDIOC_DQBUF:
			if (!streaming) return no(EINVAL);
			while (!queued[oldest]) oldest = (oldest + 1) % 4;
			b->index = oldest;
			queued[oldest] = false;
			return 0;
		}
	}
	return no(ENOTTY);
}

static void *fake_mmap(void *at, size_t size, int prot, int flags, int fd, off_t offset)
{
	(void)at, (void)prot, (void)flags;
	if (fd != CAMERA || size != BUFFER_SIZE) return MAP_FAILED;
	memory[offset] = calloc(1, size);
	scene(memory[offset], corners, 0.5, 0.5);
	return memory[offset];
}

static int fake_poll(struct pollfd *fds, nfds_t count, int ms)
{
	(void)fds, (void)count, (void)ms;
	if (pictures != 15) return 1;
	event('!');					/* once the camera gives nothing */
	pictures++;
	return 0;
}

static ssize_t fake_write(int fd, const void *data, size_t size)
{
	const uint8_t *picture = data;

	if (fd != LOOPBACK || size != (size_t)out_width * out_height * 2) event('?');
	else if (!streaming) event(picture[0] == 16 && picture[1] == 128 ? 'b' : '?');
	else event(picture[0] > 20 ? 'p' : '?');
	if (streaming && ++pictures == 13) out_width = 640, out_height = 480;
	if (pictures >= 20) stop = 1;
	return size;
}

static int fake_usleep(unsigned int us)
{
	(void)us;
	if (++waits > 1000) stop = 1;
	return 0;
}

int main(void)
{
	char *arguments[] = { "surface-webcam", NULL };

	test_pictures();
	expect(webcam_main(1, arguments) == 0, "the program ends when it is told to");
	/* black picture; somebody comes: on, 12 pictures; nobody: off; on again, 3 pictures, the camera is stuck: off and on, the rest; off */
	printf("     %s\n", events);
	expect(!strcmp(events, "b+pppppppppppp-+ppp!-+pppp-"), "the camera is on exactly while somebody watches, and restarted when it is stuck");
	expect(linked && !wrong_format, "the parts are connected and set up");
	puts(failed ? "SURFACE_WEBCAM_TEST_FAIL" : "SURFACE_WEBCAM_TEST_PASS");
	return failed != 0;
}
