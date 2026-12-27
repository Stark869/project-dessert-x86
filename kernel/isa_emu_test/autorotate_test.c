/* The /init of run_autorotate_qemu.py: a fake tablet switch (uinput) and a fake accelerometer (files) for /rotate, which it starts as a child.
 * The same file is /system/bin/cmd, where it writes down what Android would have been told. */
#include <fcntl.h>
#include <glob.h>
#include <linux/uinput.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <sys/wait.h>
#include <unistd.h>

static int uinput;

static void put(const char *path, const char *text)
{
	FILE *f = fopen(path, "w");

	fputs(text, f);
	fclose(f);
}

static void sensor(const char *x, const char *y, const char *z)
{
	put("/iio/in_accel_x_raw", x), put("/iio/in_accel_y_raw", y), put("/iio/in_accel_z_raw", z);
}

static void tablet(int on)
{
	struct input_event e[2] = { { .type = EV_SW, .code = SW_TABLET_MODE, .value = on }, { .type = EV_SYN } };

	write(uinput, e, sizeof(e));
}

/* what is true now: is the keyboard bound, and the last value of each setting */
static void state(const char *what)
{
	glob_t g;
	char line[200], last[2][40] = { "none", "none" };
	FILE *f = fopen("/told", "r");

	while (f && fgets(line, sizeof(line), f)) {
		char table[40], key[60], value[20];

		if (sscanf(line, "%39s %59s %19s", table, key, value) != 3)
			continue;
		if (!strcmp(key, "user_rotation"))
			strcpy(last[0], value);
		if (!strcmp(key, "show_ime_with_hard_keyboard"))
			strcpy(last[1], value);
	}
	if (f)
		fclose(f);
	printf("STATE %s: rotation %s, screen keyboard %s, built-in keyboard %s\n", what, last[0], last[1],
	       glob("/sys/bus/serio/drivers/atkbd/serio*", 0, 0, &g) ? "off" : "on");
	fflush(stdout);
}

static void step(const char *what) { usleep(1300000); state(what); }

int main(int argc, char **argv)
{
	struct uinput_setup setup = { .name = "fake tablet switch" };
	glob_t g;
	pid_t child;
	int status;

	if (getpid() != 1) {				/* cmd settings put TABLE KEY VALUE */
		FILE *f = fopen("/told", "a");

		fprintf(f, "%s %s %s\n", argc > 3 ? argv[3] : "?", argc > 4 ? argv[4] : "?", argc > 5 ? argv[5] : "?");
		fclose(f);
		return 0;
	}
	mount("proc", "/proc", "proc", 0, 0), mount("sysfs", "/sys", "sysfs", 0, 0), mount("tmpfs", "/dev", "tmpfs", 0, 0);
	mkdir("/dev/input", 0755), mkdir("/iio", 0755);
	mknod("/dev/null", S_IFCHR | 0666, makedev(1, 3)), mknod("/dev/uinput", S_IFCHR | 0600, makedev(10, 223));
	uinput = open("/dev/uinput", O_RDWR);
	ioctl(uinput, UI_SET_EVBIT, EV_SW), ioctl(uinput, UI_SET_SWBIT, SW_TABLET_MODE);
	if (ioctl(uinput, UI_DEV_SETUP, &setup) || ioctl(uinput, UI_DEV_CREATE))
		puts("STATE no uinput");
	sleep(1);
	glob("/sys/class/input/event*", 0, 0, &g);
	for (size_t i = 0; i < g.gl_pathc; i++) {
		int major, minor;
		char path[200];
		FILE *f;

		snprintf(path, sizeof(path), "%s/dev", g.gl_pathv[i]);
		f = fopen(path, "r");
		fscanf(f, "%d:%d", &major, &minor);
		fclose(f);
		snprintf(path, sizeof(path), "/dev/input%s", strrchr(g.gl_pathv[i], '/'));
		mknod(path, S_IFCHR | 0600, makedev(major, minor));
	}
	sensor("0", "-1000000", "0");
	if (!(child = fork())) {
		dup2(open("/log", O_CREAT | O_WRONLY, 0600), 1);
		execl("/rotate", "rotate", "--iio", "/iio", argc > 1 ? argv[1] : (char *)0, (char *)0);
		_exit(127);
	}
	step("laptop");
	sensor("0", "1000000", "0"), step("laptop upside down");
	tablet(1), step("tablet upside down");
	sensor("-990000", "50000", "-90000"), step("tablet on one side");
	sensor("900000", "0", "-400000"), step("tablet on the other side, leaning back");
	sensor("100000", "-300000", "-950000"), step("tablet flat on the table");
	sensor("0", "-1000000", "0"), usleep(300000), sensor("900000", "0", "0"), step("tablet turned for a moment only");
	put("/iio/in_accel_y_raw", ""), step("tablet, sensor silent");
	sensor("0", "-7", "0"), step("tablet upright, another unit");
	sensor("-1", "0", "0"), tablet(0), step("laptop again");
	tablet(1), step("tablet again");
	kill(child, SIGTERM);
	waitpid(child, &status, 0);
	printf("STATE ended with %d\n", status);
	state("after the end");
	printf("LOG\n");
	fflush(stdout);
	for (FILE *f = fopen("/log", "r"); f;) {
		int c = fgetc(f);

		if (c == EOF)
			break;
		putchar(c);
	}
	printf("GUEST_DONE\n");
	fflush(stdout);
	reboot(RB_POWER_OFF);
}
