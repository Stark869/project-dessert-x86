// SPDX-License-Identifier: GPL-2.0
/*
 * surface-webcam -- the front camera of the Surface Laptop 7 (Intel) for Android.
 *
 *   surface-webcam [MEDIA [CAMERA [LOOPBACK]]]        /dev/media0 /dev/video0 /dev/video42
 *
 * The sensor (OV02C10) sits on the processor's own camera interface (IPU7), whose driver hands out what the sensor sees: 1928x1092 numbers
 * of 10 bits, one colour per pixel. Android's camera service for USB webcams cannot do anything with that. This program develops the pictures
 * and writes them to a v4l2loopback device, which looks like a webcam. The sensor, and with it the camera light, is only on while a program
 * reads from there; our v4l2loopback says so in a control (kernel/v4l2loopback).
 *
 * Tests on a PC: kernel/surface_webcam/test.sh
 */
#include <errno.h>
#include <fcntl.h>
#include <linux/media.h>
#include <linux/v4l2-subdev.h>
#include <linux/videodev2.h>
#include <math.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <unistd.h>

/* What the sensor delivers: rows of G R G R ... and B G B G ... in turn. */
#define RAW_WIDTH 1928
#define RAW_HEIGHT 1092
#define RAW_FORMAT V4L2_PIX_FMT_SGRBG10
#define RAW_BUS_FORMAT 0x300a			/* MEDIA_BUS_FMT_SGRBG10_1X10 */
#define BLACK 64				/* the number for no light */
#define WHITE 1023

/* The picture: the middle of it, so that its size is the usual one. */
#define WIDTH 1920
#define HEIGHT 1080
#define LEFT ((RAW_WIDTH - WIDTH) / 2)
#define TOP ((RAW_HEIGHT - HEIGHT) / 2)

#define CONTROL_READERS (V4L2_CID_USER_BASE + 0xf004)	/* kernel/v4l2loopback: is anybody reading? */

static int clamp(int value, int low, int high)
{
	return value < low ? low : value > high ? high : value;
}

static double limit(double value, double low, double high)
{
	return value < low ? low : value > high ? high : value;
}

/* ---- developing a picture ---- */

enum { RED, GREEN, BLUE };

/* Brightness and white balance follow the picture slowly, so that nothing flickers. The start and the limits were found with a laptop. */
struct look {
	double exposure;			/* everything times this */
	double balance[3];			/* and each colour times this */
	uint8_t curve[3][WHITE + 1];		/* from the sensor's number to 0-255 */
};

static void make_curves(struct look *look)
{
	for (int colour = RED; colour <= BLUE; colour++) {
		double factor = look->exposure * look->balance[colour] / (WHITE - BLACK);

		for (int raw = 0; raw <= WHITE; raw++)
			look->curve[colour][raw] = lround(255 * pow(limit((raw - BLACK) * factor, 0, 1), 1 / 2.2));
	}
}

static void first_look(struct look *look)
{
	look->exposure = 1.6;
	look->balance[RED] = 2.15;		/* the sensor sees green best */
	look->balance[GREEN] = 1;
	look->balance[BLUE] = 1.9;
	make_curves(look);
}

/* Look at every 16th 2x2 square of the middle, where the face is. ROW is the distance between two rows in numbers. */
static void adjust_look(struct look *look, const uint16_t *raw, int row)
{
	double all = 0, sum[3] = {}, exposure;
	int squares = 0, grey = 0;

	for (int y = RAW_HEIGHT * 15 / 100 & ~1; y < RAW_HEIGHT * 85 / 100; y += 16) {
		for (int x = RAW_WIDTH * 15 / 100 & ~1; x < RAW_WIDTH * 85 / 100; x += 16) {
			const uint16_t *square = raw + y * row + x;
			int r = clamp(square[1] - BLACK, 0, WHITE), b = clamp(square[row] - BLACK, 0, WHITE);
			int g = (clamp(square[0] - BLACK, 0, WHITE) + clamp(square[row + 1] - BLACK, 0, WHITE)) / 2;

			all += g;
			squares++;
			/* Something grey gives about half as much red and blue as green. Only that tells the colour of the light. */
			if (g > 30 && abs(2 * r - g) < 0.6 * g && abs(2 * b - g) < 0.6 * g) {
				sum[RED] += r;
				sum[GREEN] += g;
				sum[BLUE] += b;
				grey++;
			}
		}
	}
	if (all == 0)
		return;
	/* a face looks right at about a quarter of full brightness, before the curve */
	exposure = limit(0.24 * (WHITE - BLACK) / fmax(all / squares, 15), 0.6, 4.5);
	look->exposure += 0.15 * (exposure - look->exposure);
	if (grey > 30 && sum[RED] > 0 && sum[BLUE] > 0) {
		look->balance[RED] += 0.06 * (limit(sum[GREEN] / sum[RED], 1.9, 2.45) - look->balance[RED]);
		look->balance[BLUE] += 0.06 * (limit(sum[GREEN] / sum[BLUE], 1.7, 2.3) - look->balance[BLUE]);
	}
	make_curves(look);
}

/*
 * One picture of WIDTH x HEIGHT pixels in YUYV. The sensor is mounted upside down, so from the last pixel to the first. Every 2x2 square of
 * the sensor has all colours and becomes two pixels: both have its red and blue, and one of its greens each. No finer than that, but quick.
 */
static void develop(const struct look *look, const uint16_t *raw, int row, uint8_t *out, int width, int height)
{
	/* 4:3 pictures are cut out of the middle, otherwise faces would get narrow */
	int seen = fabs((double)width / height - 4.0 / 3) < 0.05 ? HEIGHT * 4 / 3 : WIDTH;
	int left = LEFT + (WIDTH - seen) / 2;

	for (int y = height - 1; y >= 0; y--) {
		const uint16_t *line = raw + (TOP + (y * HEIGHT / height & ~1)) * row;
		/* full size: the two rows of a square are two rows of the picture, with the other green first */
		bool lower = height == HEIGHT && y & 1;

		for (int x = width - 2; x >= 0; x -= 2, out += 4) {
			const uint16_t *square = line + left + ((x + 1) * seen / width & ~1);
			int g0 = look->curve[GREEN][square[0] & WHITE], g1 = look->curve[GREEN][square[row + 1] & WHITE];
			int r = look->curve[RED][square[1] & WHITE], b = look->curve[BLUE][square[row] & WHITE];
			int g = (g0 + g1) / 2, light0, light1, strength;

			/* BT.601, all in 1/256 */
			light0 = (77 * r + 150 * g0 + 29 * b + 128) >> 8;
			light1 = (77 * r + 150 * g1 + 29 * b + 128) >> 8;
			/* colours a little stronger than they are, but not in the dark, where they are only noise */
			strength = 280 * clamp((light0 + light1) / 2, 0, 40) / 40;
			out[0] = lower ? light0 : light1;
			out[1] = clamp(128 + (((-43 * r - 85 * g + 128 * b) >> 8) * strength >> 8), 0, 255);
			out[2] = lower ? light1 : light0;
			out[3] = clamp(128 + (((128 * r - 107 * g - 21 * b) >> 8) * strength >> 8), 0, 255);
		}
	}
}

/* ---- the camera ---- */

struct camera {
	const char *media;
	int fd, row;				/* row: numbers, not bytes */
	bool on;
	struct { void *data; size_t size; } buffer[4];
	unsigned int buffers;
};

static bool fail(const char *what, const char *name)
{
	fprintf(stderr, "%s %s: %s\n", what, name, strerror(errno));
	return false;
}

/* Connect the receiver of the sensor's data (CSI2 0) with /dev/video0 (ISYS Capture 0). */
static void connect_receiver(const char *media)
{
	struct media_entity_desc entity = { .id = MEDIA_ENT_ID_FLAG_NEXT };
	struct media_link_desc link = {
		.source = { .index = 1, .flags = MEDIA_PAD_FL_SOURCE },
		.sink = { .index = 0, .flags = MEDIA_PAD_FL_SINK },
		.flags = MEDIA_LNK_FL_ENABLED,
	};
	int fd = open(media, O_RDWR | O_CLOEXEC);

	if (fd < 0) {
		fail("open", media);
		return;
	}
	for (; ioctl(fd, MEDIA_IOC_ENUM_ENTITIES, &entity) == 0; entity.id |= MEDIA_ENT_ID_FLAG_NEXT) {
		if (strstr(entity.name, "CSI2 0"))
			link.source.entity = entity.id;
		else if (strstr(entity.name, "ISYS Capture 0"))
			link.sink.entity = entity.id;
	}
	if (!link.source.entity || !link.sink.entity)
		fprintf(stderr, "%s has no CSI2 0 or no ISYS Capture 0\n", media);
	else if (ioctl(fd, MEDIA_IOC_SETUP_LINK, &link))
		fail("connect the receiver in", media);
	close(fd);
}

/* The same picture size in every part on the way, and the sensor's exposure. A part that does not know a control refuses it, which is fine. */
static void set_up_parts(void)
{
	static const struct v4l2_control controls[] = {
		{ V4L2_CID_EXPOSURE, 1200 },
		{ V4L2_CID_ANALOGUE_GAIN, 48 },
		{ V4L2_CID_DIGITAL_GAIN, 1024 },	/* 1.0 */
		{ V4L2_CID_TEST_PATTERN, 0 },
	};

	for (int i = 0; i < 32; i++) {
		struct v4l2_subdev_format format = { .which = V4L2_SUBDEV_FORMAT_ACTIVE };
		char name[32];
		int fd;

		snprintf(name, sizeof(name), "/dev/v4l-subdev%d", i);
		fd = open(name, O_RDWR | O_CLOEXEC);
		if (fd < 0)
			continue;
		if (!ioctl(fd, VIDIOC_SUBDEV_G_FMT, &format) && format.format.code == RAW_BUS_FORMAT) {
			for (int pad = 0; pad < 2; pad++) {
				format = (struct v4l2_subdev_format) {
					.which = V4L2_SUBDEV_FORMAT_ACTIVE, .pad = pad,
					.format = { .width = RAW_WIDTH, .height = RAW_HEIGHT, .code = RAW_BUS_FORMAT, .field = V4L2_FIELD_NONE },
				};
				ioctl(fd, VIDIOC_SUBDEV_S_FMT, &format);
			}
		}
		for (size_t c = 0; c < sizeof(controls) / sizeof(*controls); c++) {
			struct v4l2_control control = controls[c];

			ioctl(fd, VIDIOC_S_CTRL, &control);
		}
		close(fd);
	}
}

static bool open_camera(struct camera *camera, const char *name)
{
	struct v4l2_format format = {
		.type = V4L2_BUF_TYPE_VIDEO_CAPTURE,
		.fmt.pix = { .width = RAW_WIDTH, .height = RAW_HEIGHT, .pixelformat = RAW_FORMAT, .field = V4L2_FIELD_NONE },
	};
	struct v4l2_requestbuffers request = { .count = 4, .type = V4L2_BUF_TYPE_VIDEO_CAPTURE, .memory = V4L2_MEMORY_MMAP };

	camera->fd = open(name, O_RDWR | O_CLOEXEC);
	if (camera->fd < 0)
		return fail("open", name);
	if (ioctl(camera->fd, VIDIOC_S_FMT, &format))
		return fail("set the picture format of", name);
	if (format.fmt.pix.width != RAW_WIDTH || format.fmt.pix.height != RAW_HEIGHT || format.fmt.pix.pixelformat != RAW_FORMAT) {
		fprintf(stderr, "%s does not deliver %dx%d raw pictures\n", name, RAW_WIDTH, RAW_HEIGHT);
		return false;
	}
	/* the IPU's rows are longer than the picture: 3904 bytes instead of 3856 */
	camera->row = format.fmt.pix.bytesperline >= RAW_WIDTH * 2 ? format.fmt.pix.bytesperline / 2 : 1952;
	if (ioctl(camera->fd, VIDIOC_REQBUFS, &request))
		return fail("get buffers from", name);
	camera->buffers = request.count < 4 ? request.count : 4;
	for (unsigned int i = 0; i < camera->buffers; i++) {
		struct v4l2_buffer buffer = { .index = i, .type = V4L2_BUF_TYPE_VIDEO_CAPTURE, .memory = V4L2_MEMORY_MMAP };

		if (ioctl(camera->fd, VIDIOC_QUERYBUF, &buffer))
			return fail("ask for a buffer of", name);
		if (buffer.length < (size_t)camera->row * RAW_HEIGHT * 2) {
			fprintf(stderr, "%s: a buffer of %u bytes is too small\n", name, buffer.length);
			return false;
		}
		camera->buffer[i].size = buffer.length;
		camera->buffer[i].data = mmap(NULL, buffer.length, PROT_READ, MAP_SHARED, camera->fd, buffer.m.offset);
		if (camera->buffer[i].data == MAP_FAILED)
			return fail("map a buffer of", name);
	}
	return true;
}

static bool camera_on(struct camera *camera)
{
	int type = V4L2_BUF_TYPE_VIDEO_CAPTURE;

	/* the sensor has forgotten its settings since it was off */
	connect_receiver(camera->media);
	set_up_parts();
	for (unsigned int i = 0; i < camera->buffers; i++) {
		struct v4l2_buffer buffer = { .index = i, .type = type, .memory = V4L2_MEMORY_MMAP };

		if (ioctl(camera->fd, VIDIOC_QBUF, &buffer))
			return fail("queue a buffer of", "the camera");
	}
	if (ioctl(camera->fd, VIDIOC_STREAMON, &type)) {
		fail("start", "the camera");
		ioctl(camera->fd, VIDIOC_STREAMOFF, &type);	/* takes the buffers back */
		return false;
	}
	camera->on = true;
	puts("camera on");
	return true;
}

static void camera_off(struct camera *camera)
{
	int type = V4L2_BUF_TYPE_VIDEO_CAPTURE;

	if (!camera->on)
		return;
	ioctl(camera->fd, VIDIOC_STREAMOFF, &type);
	camera->on = false;
	puts("camera off");
}

/* ---- the webcam Android sees ---- */

static int open_loopback(const char *name)
{
	struct v4l2_format format = {
		.type = V4L2_BUF_TYPE_VIDEO_OUTPUT,
		.fmt.pix = { .width = WIDTH, .height = HEIGHT, .pixelformat = V4L2_PIX_FMT_YUYV, .field = V4L2_FIELD_NONE,
			     .bytesperline = WIDTH * 2, .sizeimage = WIDTH * HEIGHT * 2, .colorspace = V4L2_COLORSPACE_SRGB },
	};
	int fd = open(name, O_RDWR | O_CLOEXEC);

	if (fd < 0)
		fail("open", name);
	else if (ioctl(fd, VIDIOC_S_FMT, &format))
		fail("set the picture format of", name);
	return fd;
}

/* A v4l2loopback without the control: always on. */
static bool somebody_watches(int loopback)
{
	struct v4l2_control readers = { .id = CONTROL_READERS };

	return ioctl(loopback, VIDIOC_G_CTRL, &readers) || readers.value;
}

/* The program that reads may have chosen a smaller picture. */
static void wanted_size(int loopback, int *width, int *height)
{
	struct v4l2_format format = { .type = V4L2_BUF_TYPE_VIDEO_OUTPUT };

	*width = WIDTH;
	*height = HEIGHT;
	if (ioctl(loopback, VIDIOC_G_FMT, &format))
		return;
	if (format.fmt.pix.width >= 2 && format.fmt.pix.width <= WIDTH && format.fmt.pix.height && format.fmt.pix.height <= HEIGHT) {
		*width = format.fmt.pix.width & ~1;
		*height = format.fmt.pix.height;
	}
}

static volatile sig_atomic_t stop;

static void on_signal(int number)
{
	(void)number;
	stop = 1;
}

/* Take one picture from the camera and pass it on. False: the camera has to be started again. */
static bool pass_on(struct camera *camera, int loopback, struct look *look, unsigned int number, uint8_t *picture)
{
	struct pollfd ready = { .fd = camera->fd, .events = POLLIN };
	struct v4l2_buffer buffer = { .type = V4L2_BUF_TYPE_VIDEO_CAPTURE, .memory = V4L2_MEMORY_MMAP };
	const uint16_t *raw;
	int width, height;

	if (poll(&ready, 1, 2000) == 0) {
		fprintf(stderr, "no picture for two seconds\n");
		return false;
	}
	if (ioctl(camera->fd, VIDIOC_DQBUF, &buffer))
		return errno == EINTR || errno == EAGAIN || fail("take a picture from", "the camera");
	raw = camera->buffer[buffer.index].data;
	if (number % 8 == 0)
		adjust_look(look, raw, camera->row);
	wanted_size(loopback, &width, &height);
	develop(look, raw, camera->row, picture, width, height);
	if (write(loopback, picture, (size_t)width * height * 2) < 0 && errno != EINTR && errno != EAGAIN)
		fail("write to", "the loopback");
	return !ioctl(camera->fd, VIDIOC_QBUF, &buffer) || fail("give a buffer back to", "the camera");
}

int main(int argc, char **argv)
{
	static uint8_t picture[WIDTH * HEIGHT * 2];
	struct camera camera = { .media = argc > 1 ? argv[1] : "/dev/media0" };
	struct look look;
	unsigned int number = 0;
	int loopback;

	setvbuf(stdout, NULL, _IOLBF, 0);
	sigaction(SIGINT, &(struct sigaction) { .sa_handler = on_signal }, NULL);
	sigaction(SIGTERM, &(struct sigaction) { .sa_handler = on_signal }, NULL);
	first_look(&look);
	connect_receiver(camera.media);
	set_up_parts();
	loopback = open_loopback(argc > 3 ? argv[3] : "/dev/video42");
	if (loopback < 0 || !open_camera(&camera, argc > 2 ? argv[2] : "/dev/video0"))
		return 1;

	/* v4l2loopback refuses readers until something was written: one black picture */
	for (size_t i = 0; i < sizeof(picture); i += 2) {
		picture[i] = 16;
		picture[i + 1] = 128;
	}
	if (write(loopback, picture, sizeof(picture)) < 0)
		fail("write to", "the loopback");
	puts("ready");

	while (!stop) {
		if (!somebody_watches(loopback)) {
			camera_off(&camera);
			usleep(10000);
		} else if (!camera.on) {
			number = 0;
			if (!camera_on(&camera))
				usleep(200000);
		} else if (!pass_on(&camera, loopback, &look, number++, picture)) {
			camera_off(&camera);
			usleep(200000);
		}
	}
	camera_off(&camera);
	return 0;
}
