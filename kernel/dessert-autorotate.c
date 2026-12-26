/*
 * dessert-autorotate: turn the screen of a 2-in-1 whose Android lists no sensors (Dell Latitude 5290 2-in-1).
 *
 * Every TICK_MS it looks at two things the kernel offers, the accelerometer (IIO) and the switch that says "used as a tablet", decides()
 * which way up the picture belongs, and tells Android through its settings once the answer has been the same for a while. As a tablet the
 * built-in keyboard, which then lies under the screen, is also taken off the kernel and Android shows its keyboard on the screen.
 *
 * Started by usb/device/autorotate.sh. Built by tools/build_camera_tools.sh, tested by kernel/isa_emu_test/run_autorotate_qemu.py.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <errno.h>
#include <fcntl.h>
#include <getopt.h>
#include <glob.h>
#include <linux/input.h>
#include <math.h>
#include <signal.h>
#include <spawn.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define TICK_MS 100
#define UPRIGHT 0.65		/* of 1 g along one edge; flatter than that (about 50 degrees) nobody can say which way up it is */
#define ATKBD "/sys/bus/serio/drivers/atkbd"

enum { NOTHING = -1 };		/* no answer: rotation, switch */
enum policy { NEVER, AS_TABLET, ALWAYS };

/* the direction (axis 0..2, sign) that points up for each of Android's four rotations */
struct edge { int axis, sign; };

static bool dry_run;
static volatile sig_atomic_t stopped;

static void stop(int sig) { (void)sig; stopped = 1; }

__attribute__((format(printf, 1, 2))) static void note(const char *format, ...)
{
	time_t now = time(NULL);
	char clock[16];
	va_list args;

	strftime(clock, sizeof(clock), "%T", localtime(&now));
	printf("[%s] ", clock);
	va_start(args, format);
	vprintf(format, args);
	va_end(args);
	puts("");
}

static long now_ms(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000L + t.tv_nsec / 1000000;
}

/* --- the accelerometer --- */

static FILE *open_in(const char *folder, const char *file)
{
	char path[400];

	snprintf(path, sizeof(path), "%s/%s", folder, file);
	return fopen(path, "re");
}

/* The HID sensor hub calls the one that is meant for this "accel_3d"; without it any accelerometer has to do. */
static bool find_accelerometer(char *folder, size_t size)
{
	glob_t found;
	bool any = false, right = false;

	if (glob("/sys/bus/iio/devices/iio:device*", 0, NULL, &found))
		return false;
	for (size_t i = 0; i < found.gl_pathc && !right; i++) {
		char name[32] = "";
		FILE *f = open_in(found.gl_pathv[i], "in_accel_x_raw");

		if (!f)
			continue;
		fclose(f);
		if ((f = open_in(found.gl_pathv[i], "name"))) {
			if (fscanf(f, "%31s", name) != 1)
				name[0] = 0;
			fclose(f);
		}
		right = !strcmp(name, "accel_3d");
		if (right || !any)
			snprintf(folder, size, "%s", found.gl_pathv[i]);
		any = true;
	}
	globfree(&found);
	return any;
}

/* Which way is up, as a vector of length 1. The unit of the raw values does not matter. */
static bool read_up(const char *folder, double up[3])
{
	static const char *const files[] = { "in_accel_x_raw", "in_accel_y_raw", "in_accel_z_raw" };
	double length;

	for (int i = 0; i < 3; i++) {
		FILE *f = open_in(folder, files[i]);
		bool ok = f && fscanf(f, "%lf", &up[i]) == 1;

		if (f)
			fclose(f);
		if (!ok)
			return false;
	}
	length = hypot(hypot(up[0], up[1]), up[2]);
	for (int i = 0; i < 3; i++)
		up[i] /= length > 0 ? length : 1;
	return length > 0;
}

/* --- the tablet switch --- */

static bool has_bit(const unsigned char *bits, int n) { return bits[n / 8] >> (n % 8) & 1; }

/* 1: tablet, 0: laptop, NOTHING: this device has no such switch. x86 is little endian, so the kernel's bit fields can be read as bytes. */
static int tablet_switch(int device)
{
	unsigned char bits[SW_MAX / 8 + 8] = { 0 };

	if (device < 0 || ioctl(device, EVIOCGBIT(EV_SW, sizeof(bits)), bits) < 0 || !has_bit(bits, SW_TABLET_MODE))
		return NOTHING;
	memset(bits, 0, sizeof(bits));
	return ioctl(device, EVIOCGSW(sizeof(bits)), bits) < 0 ? NOTHING : has_bit(bits, SW_TABLET_MODE);
}

static int open_tablet_switch(void)
{
	glob_t found;
	int device = -1;

	if (glob("/dev/input/event*", 0, NULL, &found))
		return -1;
	for (size_t i = 0; i < found.gl_pathc && device < 0; i++) {
		device = open(found.gl_pathv[i], O_RDONLY | O_NONBLOCK | O_CLOEXEC);
		if (tablet_switch(device) != NOTHING) {
			note("tablet switch: %s", found.gl_pathv[i]);
		} else if (device >= 0) {
			close(device);
			device = -1;
		}
	}
	globfree(&found);
	return device;
}

/* --- the decision --- */

/* "-y,-x,+y,+x": what points up at rotation 0, 1, 2 and 3 */
static bool parse_edges(const char *text, struct edge edges[4])
{
	for (int i = 0; i < 4; i++, text += 3) {
		if ((text[0] != '+' && text[0] != '-') || text[1] < 'x' || text[1] > 'z' || text[2] != (i < 3 ? ',' : '\0'))
			return false;
		edges[i] = (struct edge){ .axis = text[1] - 'x', .sign = text[0] == '-' ? -1 : 1 };
	}
	return true;
}

static int rotation_for(const struct edge edges[4], const double up[3])
{
	for (int i = 0; i < 4; i++) {
		double most = edges[i].sign * up[edges[i].axis];
		bool highest = most >= UPRIGHT;

		for (int k = 0; k < 4; k++)
			highest &= edges[k].sign * up[edges[k].axis] <= most;
		if (highest)
			return i;
	}
	return NOTHING;
}

/* up: NULL when the accelerometer gave nothing */
static int decide(enum policy policy, int tablet, const struct edge edges[4], const double *up)
{
	if (policy == NEVER)
		return NOTHING;
	if (policy == AS_TABLET && tablet == 0)
		return 0;			/* on its keyboard it can only stand one way */
	return up ? rotation_for(edges, up) : NOTHING;
}

/* --- what is done about it --- */

static bool android_setting(const char *table, const char *key, int value)
{
	char number[12];
	char *args[] = { "cmd", "settings", "put", (char *)table, (char *)key, number, NULL };
	extern char **environ;
	posix_spawn_file_actions_t files;
	int status = -1;
	pid_t child;

	if (dry_run) {
		note("(dry run) %s %s = %d", table, key, value);
		return true;
	}
	snprintf(number, sizeof(number), "%d", value);
	posix_spawn_file_actions_init(&files);
	posix_spawn_file_actions_addopen(&files, 0, "/dev/null", O_RDONLY, 0);
	posix_spawn_file_actions_addopen(&files, 1, "/dev/null", O_WRONLY, 0);
	if (!posix_spawn(&child, "/system/bin/cmd", &files, NULL, args, environ))
		while (waitpid(child, &status, 0) < 0 && errno == EINTR)
			;
	posix_spawn_file_actions_destroy(&files);
	if (status)
		note("Android refused %s %s = %d (%d)", table, key, value, status);
	return !status;
}

/* The PS/2 port of the built-in keyboard has no name to rely on, but it is the one its driver has when this program first needs it. */
static void keyboard(bool wanted)
{
	static char port[32];
	char path[96];
	FILE *f;

	if (!port[0]) {
		glob_t found;

		if (glob(ATKBD "/serio*", 0, NULL, &found))
			return;
		snprintf(port, sizeof(port), "%s", strrchr(found.gl_pathv[0], '/') + 1);
		globfree(&found);
	}
	snprintf(path, sizeof(path), ATKBD "/%s", port);
	if (dry_run || wanted == !access(path, F_OK)) {
		if (dry_run)
			note("(dry run) keyboard %s %s", port, wanted ? "on" : "off");
		return;
	}
	f = fopen(wanted ? ATKBD "/bind" : ATKBD "/unbind", "we");
	if (f)
		fputs(port, f);
	/* the kernel's answer comes with the write, so at the latest here */
	note("keyboard %s %s%s", port, wanted ? "on" : "off", !f || fclose(f) ? ": FAILED" : "");
}

static int usage(void)
{
	fputs("usage: dessert-autorotate [--mode tablet|always|off] [--map -y,-x,+y,+x] [--hold MS] [--no-ime] [--dry-run] [--read] [--iio FOLDER]\n",
	      stderr);
	return 64;
}

int main(int argc, char **argv)
{
	static const struct option options[] = {
		{ "mode", required_argument, NULL, 'm' }, { "map", required_argument, NULL, 'a' }, { "hold", required_argument, NULL, 'h' },
		{ "iio", required_argument, NULL, 'i' }, { "no-ime", no_argument, NULL, 'k' }, { "dry-run", no_argument, NULL, 'd' },
		{ "read", no_argument, NULL, 'r' }, { }
	};
	const char *map = "-y,-x,+y,+x";
	enum policy policy = AS_TABLET;
	bool with_keyboard = true, once = false, failing = false;
	char folder[300] = "";
	struct edge edges[4];
	double up[3] = { 0 };
	int device, tablet, before = NOTHING - 1, shown = NOTHING, candidate = NOTHING;
	long hold = 500, since = 0, last_good = now_ms();

	for (int o; (o = getopt_long(argc, argv, "", options, NULL)) != -1;) {
		switch (o) {
		case 'm': policy = !strcmp(optarg, "off") ? NEVER : !strcmp(optarg, "always") ? ALWAYS : AS_TABLET; break;
		case 'a': map = optarg; break;
		case 'h': hold = atol(optarg); break;
		case 'i': snprintf(folder, sizeof(folder), "%s", optarg); break;
		case 'k': with_keyboard = false; break;
		case 'd': dry_run = true; break;
		case 'r': once = true; break;
		default: return usage();
		}
	}
	if (optind < argc || !parse_edges(map, edges))
		return usage();
	setlinebuf(stdout);
	if (!folder[0] && !find_accelerometer(folder, sizeof(folder))) {
		note("no accelerometer: nothing to do");
		return 0;
	}
	device = open_tablet_switch();
	if (device < 0)
		note("no tablet switch");
	if (once) {
		if (!read_up(folder, up)) {
			puts("the accelerometer does not answer");
			return 1;
		}
		printf("accel %s: x=%+.2f y=%+.2f z=%+.2f -> rotation %d (map %s), tablet_mode=%d\n", folder, up[0], up[1], up[2],
		       rotation_for(edges, up), map, tablet_switch(device));
		return 0;
	}

	signal(SIGINT, stop);
	signal(SIGTERM, stop);
	signal(SIGHUP, SIG_IGN);
	note("accelerometer %s, map %s, hold %ld ms, %s", folder, map, hold,
	     policy == NEVER ? "never turning" : policy == ALWAYS ? "always turning" : "turning as a tablet");
	if (policy != NEVER)
		android_setting("system", "accelerometer_rotation", 0);		/* Android would wait for a sensor it does not have */

	for (; !stopped; usleep(TICK_MS * 1000)) {
		long now = now_ms();
		bool good;
		int want;

		tablet = tablet_switch(device);
		if (tablet != before) {
			note("tablet mode %d", tablet);
			if (with_keyboard && tablet != NOTHING) {
				keyboard(!tablet);
				android_setting("secure", "show_ime_with_hard_keyboard", tablet);
			}
			before = tablet;
		}

		/* read only when the answer depends on it: each reading wakes the sensor hub */
		if (policy == ALWAYS || (policy == AS_TABLET && tablet != 0)) {
			good = read_up(folder, up);
		} else {
			good = false;
			last_good = now;
		}
		if (good)
			last_good = now;
		if (failing != (now - last_good > 2000)) {
			failing = !failing;
			note("the accelerometer %s", failing ? "stopped answering" : "answers again");
		}

		want = decide(policy, tablet, edges, good ? up : NULL);
		if (want == NOTHING || want == shown) {
			candidate = NOTHING;
		} else if (want != candidate) {
			candidate = want;
			since = now;
		} else if (now - since >= hold && android_setting("system", "user_rotation", want)) {
			note("rotation -> %d (x=%+.2f y=%+.2f z=%+.2f)", want, up[0], up[1], up[2]);
			shown = want;
		}
	}
	if (with_keyboard)
		keyboard(true);
	return 0;
}
