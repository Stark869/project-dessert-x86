/* Test only: feeds grey 640x480 YUYV frames (brightness 100) at about 30 fps into a v4l2loopback node. */
#include <fcntl.h>
#include <linux/videodev2.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

int main(int argc, char **argv)
{
	static unsigned char frame[640 * 480 * 2];
	struct v4l2_format f = { .type = V4L2_BUF_TYPE_VIDEO_OUTPUT };
	int fd = open(argc > 1 ? argv[1] : "/dev/video42", O_RDWR);

	f.fmt.pix.width = 640;
	f.fmt.pix.height = 480;
	f.fmt.pix.pixelformat = V4L2_PIX_FMT_YUYV;
	f.fmt.pix.sizeimage = sizeof(frame);
	f.fmt.pix.bytesperline = 1280;
	if (fd < 0 || ioctl(fd, VIDIOC_S_FMT, &f) < 0)
		return 1;
	for (unsigned i = 0; i < sizeof(frame); i++)
		frame[i] = i & 1 ? 128 : 100;
	while (write(fd, frame, sizeof(frame)) > 0)
		usleep(33000);
	return 2;
}
