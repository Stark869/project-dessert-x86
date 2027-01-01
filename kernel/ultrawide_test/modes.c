/* For tools/qemu_ultrawide_test.py: asks a screen for its modes, as Android does, and prints them: "MODE width height hertz kilohertz [preferred]". */
#include <drm/drm.h>
#include <drm/drm_mode.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <sys/ioctl.h>

int main(int argc, char **argv)
{
	uint32_t conns[4], crtcs[4];
	struct drm_mode_modeinfo modes[128];
	struct drm_mode_card_res r = { .connector_id_ptr = (uintptr_t)conns, .count_connectors = 4, .crtc_id_ptr = (uintptr_t)crtcs, .count_crtcs = 4 };
	struct drm_mode_get_connector ask = { 0 }, c = { .modes_ptr = (uintptr_t)modes, .count_modes = 128 };
	int fd = open(argc > 1 ? argv[1] : "/dev/dri/card0", O_RDWR);

	if (fd < 0 || ioctl(fd, DRM_IOCTL_MODE_GETRESOURCES, &r) || !r.count_connectors) return puts("no screen"), 1;
	ask.connector_id = c.connector_id = conns[0];
	/* (without room for modes the driver looks at the screen again) */
	if (ioctl(fd, DRM_IOCTL_MODE_GETCONNECTOR, &ask) || ioctl(fd, DRM_IOCTL_MODE_GETCONNECTOR, &c) || c.count_modes > 128) return puts("no modes"), 1;
	for (unsigned int i = 0; i < c.count_modes; i++)
		printf("MODE %d %d %d %d%s\n", modes[i].hdisplay, modes[i].vdisplay, modes[i].vrefresh, modes[i].clock,
		       modes[i].type & DRM_MODE_TYPE_PREFERRED ? " preferred" : "");
	return 0;
}
