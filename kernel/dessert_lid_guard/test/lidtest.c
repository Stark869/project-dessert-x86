// SPDX-License-Identifier: GPL-2.0
/* QEMU test helper for dessert-lid-guard (kernel/isa_emu_test/run_lid_guard_qemu.py): a uinput "lid" (SW_LID, phys
 * PNP0C0D/...) and a uinput "power button" (KEY_WAKEUP, KEY_POWER, phys LNXPWRBN/...), then a scripted sequence.
 *   lidtest setup   create both devices, print SETUP_DONE, then read commands from stdin, one per line:
 *     lid 0|1       report the lid open/closed      wake | power   tap KEY_WAKEUP / KEY_POWER on the power button
 *     quit          destroy the devices */
#include <fcntl.h>
#include <linux/uinput.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

static int mk(const char *name, const char *phys, int sw)
{
	struct uinput_setup us;
	int fd = open("/dev/uinput", O_WRONLY);

	if (fd < 0) { perror("uinput"); return -1; }
	if (sw) {
		ioctl(fd, UI_SET_EVBIT, EV_SW);
		ioctl(fd, UI_SET_SWBIT, SW_LID);
	} else {
		ioctl(fd, UI_SET_EVBIT, EV_KEY);
		ioctl(fd, UI_SET_KEYBIT, KEY_WAKEUP);
		ioctl(fd, UI_SET_KEYBIT, KEY_POWER);
	}
	ioctl(fd, UI_SET_PHYS, phys);
	memset(&us, 0, sizeof(us));
	us.id.bustype = BUS_HOST;
	strncpy(us.name, name, sizeof(us.name) - 1);
	if (ioctl(fd, UI_DEV_SETUP, &us) || ioctl(fd, UI_DEV_CREATE)) { perror("create"); return -1; }
	return fd;
}

static void ev(int fd, int type, int code, int value)
{
	struct input_event e;

	memset(&e, 0, sizeof(e));
	e.type = type; e.code = code; e.value = value;
	if (write(fd, &e, sizeof(e)) != sizeof(e)) perror("write");
	e.type = EV_SYN; e.code = SYN_REPORT; e.value = 0;
	if (write(fd, &e, sizeof(e)) != sizeof(e)) perror("write");
}

int main(void)
{
	char line[64];
	int lid = mk("Test Lid Switch", "PNP0C0D/button/input9", 1);
	int pwr = mk("Test Power Button", "LNXPWRBN/button/input9", 0);

	if (lid < 0 || pwr < 0) return 1;
	printf("SETUP_DONE\n"); fflush(stdout);
	while (fgets(line, sizeof(line), stdin)) {
		if (!strncmp(line, "lid ", 4)) ev(lid, EV_SW, SW_LID, line[4] == '1');
		else if (!strncmp(line, "wake", 4)) { ev(pwr, EV_KEY, KEY_WAKEUP, 1); ev(pwr, EV_KEY, KEY_WAKEUP, 0); }
		else if (!strncmp(line, "power", 5)) { ev(pwr, EV_KEY, KEY_POWER, 1); ev(pwr, EV_KEY, KEY_POWER, 0); }
		else if (!strncmp(line, "quit", 4)) break;
		usleep(100000);
		printf("DID %s", line); fflush(stdout);
	}
	ioctl(lid, UI_DEV_DESTROY); ioctl(pwr, UI_DEV_DESTROY);
	return 0;
}
