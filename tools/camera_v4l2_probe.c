/*
 * Camera debugging (CAMERA_DEBUG=1, usb/camera_debug.sh): what a V4L2 capture node offers, and whether it delivers frames.
 * Separates "the kernel driver gives no picture" from "Android does not show it". No picture is stored: only counts, sizes
 * and the mean brightness are printed.
 * Build: tools/build_camera_probe.sh
 * Run:   camera-v4l2-probe /dev/video0            formats, sizes, frame rates, controls
 *        camera-v4l2-probe --grab 15 /dev/video0  the same, then 15 frames in each of MJPG and YUYV the camera has
 * Exit:  0 ok, 1 cannot open or not a capture node, 3 a grab gave no usable frame, 4 the camera is busy (an app has it open)
 */
#include <errno.h>
#include <fcntl.h>
#include <linux/videodev2.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

#define BUFFERS 8 /* v4l2loopback returns its producer's buffer numbers (0-7), even beyond what it granted */
#define MAX_BUFFERS 32 /* a driver may grant more than it was asked for */
#define FRAME_TIMEOUT_MS 3000

static int xioctl(int fd, unsigned long request, void *arg)
{
	int r;

	do
		r = ioctl(fd, request, arg);
	while (r < 0 && errno == EINTR);
	return r;
}

static const char *fourcc(uint32_t f, char *s)
{
	for (int i = 0; i < 4; i++) {
		char c = (f >> (8 * i)) & 0x7f;

		s[i] = c >= 32 && c < 127 ? c : '?';
	}
	s[4] = 0;
	return s;
}

static void list_intervals(int fd, uint32_t fmt, uint32_t w, uint32_t h)
{
	struct v4l2_frmivalenum iv = { .pixel_format = fmt, .width = w, .height = h };

	for (iv.index = 0; iv.index < 16 && xioctl(fd, VIDIOC_ENUM_FRAMEINTERVALS, &iv) == 0; iv.index++) {
		if (iv.type != V4L2_FRMIVAL_TYPE_DISCRETE) {
			printf(" (range)");
			break;
		}
		if (iv.discrete.numerator)
			printf(" %.4g", (double)iv.discrete.denominator / iv.discrete.numerator);
	}
}

static void list_formats(int fd, uint32_t type, int *mjpg, int *yuyv)
{
	struct v4l2_fmtdesc f = { .type = type };
	char s[5];

	for (f.index = 0; f.index < 64 && xioctl(fd, VIDIOC_ENUM_FMT, &f) == 0; f.index++) {
		struct v4l2_frmsizeenum sz = { .pixel_format = f.pixelformat };

		if (f.pixelformat == V4L2_PIX_FMT_MJPEG)
			*mjpg = 1;
		if (f.pixelformat == V4L2_PIX_FMT_YUYV)
			*yuyv = 1;
		printf("  format %s \"%.32s\"\n", fourcc(f.pixelformat, s), f.description);
		for (sz.index = 0; sz.index < 64 && xioctl(fd, VIDIOC_ENUM_FRAMESIZES, &sz) == 0; sz.index++) {
			if (sz.type != V4L2_FRMSIZE_TYPE_DISCRETE) {
				printf("    %ux%u to %ux%u\n", sz.stepwise.min_width, sz.stepwise.min_height,
				       sz.stepwise.max_width, sz.stepwise.max_height);
				break;
			}
			printf("    %ux%u fps:", sz.discrete.width, sz.discrete.height);
			list_intervals(fd, f.pixelformat, sz.discrete.width, sz.discrete.height);
			printf("\n");
		}
	}
	if (f.index == 0)
		printf("  no formats\n");
}

static void list_controls(int fd)
{
	struct v4l2_queryctrl q = { .id = V4L2_CTRL_FLAG_NEXT_CTRL };

	for (int i = 0; i < 128 && xioctl(fd, VIDIOC_QUERYCTRL, &q) == 0; i++, q.id |= V4L2_CTRL_FLAG_NEXT_CTRL) {
		struct v4l2_control c = { .id = q.id };

		if (q.type == V4L2_CTRL_TYPE_CTRL_CLASS || (q.flags & V4L2_CTRL_FLAG_DISABLED))
			continue;
		printf("  control %.32s: min %d max %d default %d", q.name, q.minimum, q.maximum, q.default_value);
		if (q.type != V4L2_CTRL_TYPE_BUTTON && !(q.flags & V4L2_CTRL_FLAG_WRITE_ONLY) && xioctl(fd, VIDIOC_G_CTRL, &c) == 0)
			printf(" now %d", c.value);
		printf("%s\n", q.flags & V4L2_CTRL_FLAG_INACTIVE ? " (inactive)" : "");
	}
}

/* 0 = frames arrived, 3 = none usable, 4 = busy */
static int grab(int fd, uint32_t pixfmt, int frames)
{
	struct v4l2_format fmt = { .type = V4L2_BUF_TYPE_VIDEO_CAPTURE };
	struct v4l2_requestbuffers req = { .count = BUFFERS, .type = V4L2_BUF_TYPE_VIDEO_CAPTURE, .memory = V4L2_MEMORY_MMAP };
	enum v4l2_buf_type type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
	void *mem[MAX_BUFFERS] = { 0 };
	size_t len[MAX_BUFFERS] = { 0 };
	struct timespec t0, t1, t2;
	int good = 0, bad = 0, flagged = 0, empty = 0, foreign = 0, rc = 3, streaming = 0;
	uint32_t least = UINT32_MAX, most = 0;
	double mean = -1;
	char s[5];

	fmt.fmt.pix.width = 640;
	fmt.fmt.pix.height = 480;
	fmt.fmt.pix.pixelformat = pixfmt;
	if (xioctl(fd, VIDIOC_S_FMT, &fmt) < 0) {
		rc = errno == EBUSY ? 4 : 3;
		printf("  grab %s: set format: %s\n", fourcc(pixfmt, s), strerror(errno));
		return rc;
	}
	if (xioctl(fd, VIDIOC_REQBUFS, &req) < 0) {
		rc = errno == EBUSY ? 4 : 3;
		printf("  grab %s: buffers: %s\n", fourcc(pixfmt, s), strerror(errno));
		return rc;
	}
	if (req.count > MAX_BUFFERS) {
		printf("  grab %s: %u buffers are more than this tool handles\n", fourcc(pixfmt, s), req.count);
		goto out;
	}
	for (uint32_t i = 0; i < req.count; i++) {
		struct v4l2_buffer b = { .index = i, .type = type, .memory = V4L2_MEMORY_MMAP };

		if (xioctl(fd, VIDIOC_QUERYBUF, &b) < 0)
			goto fail;
		mem[i] = mmap(NULL, b.length, PROT_READ | PROT_WRITE, MAP_SHARED, fd, b.m.offset);
		if (mem[i] == MAP_FAILED) {
			mem[i] = NULL;
			goto fail;
		}
		len[i] = b.length;
		if (xioctl(fd, VIDIOC_QBUF, &b) < 0)
			goto fail;
	}
	clock_gettime(CLOCK_MONOTONIC, &t0);
	t1 = t2 = t0;
	if (xioctl(fd, VIDIOC_STREAMON, &type) < 0) {
		if (errno == EBUSY)
			rc = 4;
		goto fail;
	}
	streaming = 1;
	while (good + bad < frames) {
		struct pollfd p = { .fd = fd, .events = POLLIN };
		struct v4l2_buffer b = { .type = type, .memory = V4L2_MEMORY_MMAP };
		int r = poll(&p, 1, FRAME_TIMEOUT_MS);

		if (r == 0) {
			printf("  grab %s: no frame for %d ms\n", fourcc(pixfmt, s), FRAME_TIMEOUT_MS);
			break;
		}
		if (r < 0 && errno == EINTR)
			continue;
		if (r < 0 || xioctl(fd, VIDIOC_DQBUF, &b) < 0) {
			printf("  grab %s: dequeue: %s\n", fourcc(pixfmt, s), strerror(errno));
			break;
		}
		clock_gettime(CLOCK_MONOTONIC, &t2);
		if (good + bad == 0)
			t1 = t2;
		if ((b.flags & V4L2_BUF_FLAG_ERROR) || b.bytesused == 0 || b.index >= req.count) {
			bad++;
			if (b.flags & V4L2_BUF_FLAG_ERROR)
				flagged++;
			else if (b.bytesused == 0)
				empty++;
			else
				foreign++;
		} else {
			good++;
			if (b.bytesused < least)
				least = b.bytesused;
			if (b.bytesused > most)
				most = b.bytesused;
			if (fmt.fmt.pix.pixelformat == V4L2_PIX_FMT_YUYV) {
				const uint8_t *y = mem[b.index];
				size_t n = b.bytesused < len[b.index] ? b.bytesused : len[b.index];
				uint64_t sum = 0;
				size_t cnt = 0;

				for (size_t i = 0; i < n; i += 2, cnt++)
					sum += y[i];
				if (cnt)
					mean = (double)sum / cnt;
			}
		}
		if (b.index < req.count && xioctl(fd, VIDIOC_QBUF, &b) < 0)
			break;
	}
	if (good)
		rc = 0;
	{
		double first = (t1.tv_sec - t0.tv_sec) + (t1.tv_nsec - t0.tv_nsec) / 1e9;
		double run = (t2.tv_sec - t1.tv_sec) + (t2.tv_nsec - t1.tv_nsec) / 1e9;

		printf("  grab %s %ux%u: %d good, %d bad frames", fourcc(fmt.fmt.pix.pixelformat, s), fmt.fmt.pix.width,
		       fmt.fmt.pix.height, good, bad);
		if (bad)
			printf(" (%d damaged, %d empty, %d with a buffer number never granted)", flagged, empty, foreign);
		if (good + bad)
			printf(", first after %.2f s", first);
		if (good + bad > 1 && run > 0)
			printf(", %.1f fps", (good + bad - 1) / run);
		if (good)
			printf(", %u to %u bytes", least, most);
		if (mean >= 0)
			printf(", last frame's mean brightness %.0f of 255%s", mean, mean < 18 ? " (black: covered lens or shutter?)" : "");
		printf("\n");
	}
	goto out;
fail:
	printf("  grab %s: %s\n", fourcc(pixfmt, s), strerror(errno));
out:
	if (streaming)
		xioctl(fd, VIDIOC_STREAMOFF, &type);
	for (uint32_t i = 0; i < MAX_BUFFERS; i++)
		if (mem[i])
			munmap(mem[i], len[i]);
	req.count = 0;
	xioctl(fd, VIDIOC_REQBUFS, &req);
	return rc;
}

int main(int argc, char **argv)
{
	struct v4l2_capability cap = { 0 };
	int frames = 0, mjpg = 0, yuyv = 0, fd, rc = 0, r;
	uint32_t caps;

	setvbuf(stdout, NULL, _IOLBF, 0);
	if (argc == 4 && !strcmp(argv[1], "--grab")) {
		frames = atoi(argv[2]);
		argv += 2;
		argc -= 2;
	}
	if (argc != 2 || frames < 0 || frames > 300) {
		fprintf(stderr, "usage: camera-v4l2-probe [--grab FRAMES] /dev/videoN\n");
		return 2;
	}
	fd = open(argv[1], O_RDWR | O_NONBLOCK | O_CLOEXEC);
	if (fd < 0) {
		printf("%s: open: %s\n", argv[1], strerror(errno));
		return errno == EBUSY ? 4 : 1;
	}
	if (xioctl(fd, VIDIOC_QUERYCAP, &cap) < 0) {
		printf("%s: not a V4L2 device: %s\n", argv[1], strerror(errno));
		close(fd);
		return 1;
	}
	caps = cap.capabilities & V4L2_CAP_DEVICE_CAPS ? cap.device_caps : cap.capabilities;
	printf("%s: \"%.32s\" driver=%.16s bus=%.32s caps=0x%08x\n", argv[1], (char *)cap.card, (char *)cap.driver,
	       (char *)cap.bus_info, caps);
	if (!(caps & (V4L2_CAP_VIDEO_CAPTURE | V4L2_CAP_VIDEO_CAPTURE_MPLANE))) {
		printf("  not a video capture node\n");
		close(fd);
		return 1;
	}
	list_formats(fd, caps & V4L2_CAP_VIDEO_CAPTURE ? V4L2_BUF_TYPE_VIDEO_CAPTURE : V4L2_BUF_TYPE_VIDEO_CAPTURE_MPLANE, &mjpg, &yuyv);
	list_controls(fd);
	if (frames && (caps & V4L2_CAP_VIDEO_CAPTURE)) {
		if (!mjpg && !yuyv) {
			printf("  grab: neither MJPG nor YUYV\n");
			rc = 3;
		}
		if (mjpg)
			rc = grab(fd, V4L2_PIX_FMT_MJPEG, frames);
		if (yuyv && rc != 4) {
			r = grab(fd, V4L2_PIX_FMT_YUYV, frames);
			if (r > rc)
				rc = r;
		}
	}
	close(fd);
	return rc;
}
