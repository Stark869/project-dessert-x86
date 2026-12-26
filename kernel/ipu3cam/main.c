/* ipu3-webcam: options, taking turns with the other camera, and the loop. See cam.h. */
#include "cam.h"
#include <errno.h>
#include <fcntl.h>
#include <getopt.h>
#include <math.h>
#include <poll.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <time.h>
#include <unistd.h>

static volatile sig_atomic_t stopped;

static void stop(int sig) { (void)sig; stopped = 1; }

double seconds(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec + t.tv_nsec * 1e-9;
}

void note(const char *format, ...)
{
	va_list args;

	printf("[%10.3f] ", seconds());
	va_start(args, format);
	vprintf(format, args);
	va_end(args);
	puts("");
}

/*
 * Taking turns. The front and the rear camera get their power from the same chip and cannot run at once. Whoever holds the lock file may
 * run, whoever wants to next holds the queue file (*.want). The kernel lets go of both when a program ends, however it ends.
 */
bool turn_open(struct turn *t, const char *path)
{
	char queue[300];

	snprintf(queue, sizeof(queue), "%s.want", path);
	*t = (struct turn){ .lock = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0666), .queue = open(queue, O_RDWR | O_CREAT | O_CLOEXEC, 0666) };
	return t->lock >= 0 && t->queue >= 0;
}

static void leave_queue(struct turn *t)
{
	if (t->queued)
		flock(t->queue, LOCK_UN);
	t->queued = false;
}

bool turn_take(struct turn *t)
{
	if (t->lock < 0 || t->mine)		/* without the file (no place to put it) better a camera than none */
		return true;
	t->mine = !flock(t->lock, LOCK_EX | LOCK_NB);
	if (t->mine)
		leave_queue(t);
	else if (!t->queued)
		t->queued = !flock(t->queue, LOCK_EX | LOCK_NB);
	return t->mine;
}

void turn_give(struct turn *t)
{
	leave_queue(t);
	if (t->mine)
		flock(t->lock, LOCK_UN);
	t->mine = false;
}

/* Does the other camera want to run? */
bool turn_wanted(struct turn *t)
{
	if (t->queue < 0 || t->queued)
		return false;
	if (flock(t->queue, LOCK_SH | LOCK_NB))
		return true;
	flock(t->queue, LOCK_UN);
	return false;
}

/* --- which of the sensor's sizes --- */

#define SAME_SHAPE 0.05		/* 4:3 and 16:9 are 0.29 apart */

static struct size turn_around(struct size s, bool turned) { return turned ? (struct size){ s.h, s.w } : s; }

/* How different the shapes are, and how many pixels of HAVE are across the picture after cutting it to the shape of WANTED */
static double shapes_differ(struct size have, struct size wanted, int *across)
{
	double shape = (double)wanted.w / wanted.h, difference = fabs(log((double)have.w / have.h / shape));

	*across = (int)fmin(have.w, have.h * shape);
	return difference < SAME_SHAPE ? 0 : difference;
}

/* A little enlarging (a quarter) is fine */
bool good_enough(struct size have, struct size wanted, bool turned)
{
	int across;

	wanted = turn_around(wanted, turned);
	return have.w > 0 && have.h > 0 && !shapes_differ(have, wanted, &across) && across * 10 >= wanted.w * 8;
}

/* The one with the right shape that is just large enough; for small pictures one for 1280 pixels, as less looks bad when an app switches */
struct size best_size(const struct size *sizes, int count, struct size wanted, bool turned)
{
	struct size best = { 0 }, largest = { 0 };
	double best_difference = 0;

	wanted = turn_around(wanted, turned);
	if (wanted.w < 1280)
		wanted = (struct size){ 1280, (int)(1280L * wanted.h / wanted.w) };
	for (int i = 0; i < count; i++) {
		long pixels = (long)sizes[i].w * sizes[i].h;
		int across;
		double difference = shapes_differ(sizes[i], wanted, &across);

		if (pixels > (long)largest.w * largest.h)
			largest = sizes[i];
		if (across * 10 < wanted.w * 8)
			continue;
		if (!best.w || difference < best_difference || (difference == best_difference && pixels < (long)best.w * best.h)) {
			best = sizes[i];
			best_difference = difference;
		}
	}
	return best.w ? best : largest.w ? largest : wanted;
}

/* The value a sensor gives for black, from its black level register (OV8858 0x4005 = 0x10 in the drivers of Linux and Windows, OV5670
 * 0x4003 = 0x40). Too high a value cuts off everything dark: a covered OV8858 looked dead. */
int black_level(const char *sensor) { return strncasecmp(sensor, "ov8858", 6) ? 64 : 16; }

/* --- the bridge --- */

static struct settings {
	const char *sensor, *output, *name, *folder, *lock;
	int degrees, black, threads;		/* -1, -1, 0: as the sensor says, as the processor has */
	bool mirror;
	double saturation, sharpness, denoise;
	struct limits limits;
	struct size size;
} set = {
	.output = "/dev/video42", .name = "camera", .lock = "/data/local/tmp/ipu3-webcam.lock", .degrees = -1, .black = -1,
	.saturation = 1.25, .sharpness = 1, .denoise = 1, .limits = { .flicker_hz = 50, .fps = 20, .dark_fps = 10 }, .size = { 1280, 720 },
};

static struct bridge {
	struct camera camera;
	struct picture picture;
	struct exposure exposure;
	struct focus focus;
	struct turn turn;
	struct measure measure;
	int output;
	uint8_t *yuyv;
	size_t yuyv_size;

	struct size other;		/* another sensor size would be better... */
	double other_since;		/* ...since then */
	double unwatched_since, last_frame, last_restart, last_report, busy;	/* busy: time spent on frames since the last report */
	long frames, frames_now, frames_reported;	/* all, since the sensor started, since the last report */
	int skipped, black_frames, to_exposure, pictures_saved, failures;
	bool told_waiting;
} b = { .output = -1 };

static bool same(struct size a, struct size c) { return a.w == c.w && a.h == c.h; }
static long area(struct size s) { return (long)s.w * s.h; }

/* 0 up to gain FROM, 1 from 16 times that on */
static double noisy(double gain, double from) { return clampd(log(gain / from) / log(16), 0, 1); }

/* The more the light had to be amplified, the more noise there is: less sharpening, more smoothing over time */
static void adjust_picture(void)
{
	double gain = exposure_gain(&b.exposure), smooth = noisy(gain, 4);

	picture_tone(&b.picture, set.black, b.exposure.white, b.exposure.soft);
	picture_noise(&b.picture, (int)(215 * smooth * set.denoise), 6 + (int)(18 * smooth));
	b.picture.sharpness = (int)(256 * (0.9 - 0.6 * noisy(gain, 2)) * set.sharpness);
}

static void sensor_off(void)
{
	camera_stop(&b.camera);
	if (b.camera.lens_fd >= 0)
		close(b.camera.lens_fd);
	b.camera.lens_fd = -1;
}

/* Everything anew the next time */
static void restart(const char *why)
{
	note("%s: starting the sensor again", why);
	sensor_off();
	b.camera.size = (struct size){ 0 };
	b.last_frame = seconds();
}

static bool sensor_on(struct size size)
{
	struct camera *c = &b.camera;
	bool new_size = !same(size, c->size) || !c->buffer_count;

	if (new_size) {
		if (!camera_set_size(c, size) || !filter_for(c->code, &b.picture.filter) || !picture_raw_size(&b.picture, c->size)) {
			c->size = (struct size){ 0 };
			return false;
		}
	}
	exposure_begin(&b.exposure, c, new_size);
	adjust_picture();
	if (c->lens_node[0] && c->lens_fd < 0) {
		c->lens_fd = open(c->lens_node, O_RDWR | O_CLOEXEC);
		if (c->lens_fd >= 0)
			focus_begin(&b.focus, c);
	}
	if (!camera_start(c))
		return false;
	b.frames_now = b.black_frames = b.to_exposure = 0;
	b.picture.have_before = false;
	b.other = (struct size){ 0 };
	b.last_frame = seconds();
	note("%s is on, %dx%d", c->sensor, c->size.w, c->size.h);
	return true;
}

/* Get sensor and picture to the size the app wants. false: not now */
static bool prepare(struct size wanted)
{
	struct camera *c = &b.camera;
	bool turned = set.degrees % 180;
	size_t bytes = (size_t)wanted.w * wanted.h * 2;

	if (c->streaming && (!same(wanted, b.picture.size) || b.other.w)) {
		struct size better = best_size(c->sizes, c->size_count, wanted, turned);

		/* never a smaller one while this one does: apps switch back and forth between sizes */
		if (same(better, c->size) || (area(better) < area(c->size) && good_enough(c->size, wanted, turned))) {
			b.other = (struct size){ 0 };
		} else if (!same(better, b.other)) {
			b.other = better;
			b.other_since = seconds();
		} else if (seconds() - b.other_since > 0.3) {
			camera_stop(c);
		}
	}
	if (!c->streaming && !sensor_on(best_size(c->sizes, c->size_count, wanted, turned))) {
		if (++b.failures % 10 == 1)
			note("the sensor does not start (%d times now)", b.failures);
		usleep(400000);
		return false;
	}
	if (!same(wanted, b.picture.size)) {
		if (bytes > b.yuyv_size) {
			free(b.yuyv);
			b.yuyv = malloc(bytes);
			b.yuyv_size = b.yuyv ? bytes : 0;
		}
		if (!b.yuyv || !picture_size(&b.picture, wanted, set.degrees, set.mirror)) {
			note("no memory for %dx%d", wanted.w, wanted.h);
			stopped = 1;
			return false;
		}
		note("picture %dx%d from %dx%d at %d,%d", wanted.w, wanted.h, b.picture.used.w, b.picture.used.h, b.picture.used.x,
		     b.picture.used.y);
	}
	return true;
}

/* Two pictures for a report, an early one and one after half a minute, with what they were made with, to judge the colours */
static void save_picture(void)
{
	static const struct { int frame; const char *suffix; } when[] = { { 90, "" }, { 900, "-late" } };
	const struct measure *m = &b.measure;
	char path[300];

	if (!set.folder || b.pictures_saved > 1 || b.frames_now != when[b.pictures_saved].frame)
		return;
	snprintf(path, sizeof(path), "%s/%s-%dx%d%s.ppm", set.folder, set.name, b.picture.size.w / 2, b.picture.size.h / 2,
		 when[b.pictures_saved++].suffix);
	if (save_ppm(path, b.yuyv, b.picture.size))
		note("saved %s: mean R/G/B %.0f/%.0f/%.0f sw %.2f wb %.3f/%.3f", path, m->mean[RED], m->mean[GREEN], m->mean[BLUE],
		     b.exposure.soft, b.exposure.white[RED], b.exposure.white[BLUE]);
}

/* Every ten seconds. ipu3-camera.sh looks for the second line: black at full gain. */
static void report(void)
{
	const struct exposure *e = &b.exposure;
	const struct measure *m = &b.measure;
	double now = seconds(), since = b.last_report ? now - b.last_report : 10;

	if (since < 10)
		return;
	note("%.1f fps, %.1f ms/frame, %d late frames skipped", b.frames_reported / since, b.busy * 1000 / b.frames_reported, b.skipped);
	note("frames %ld: mean R/G/B %.0f/%.0f/%.0f clip %.1f%% | exp %d again %d dgain %d vblank %d sw %.2f | wb %.2f/%.2f%s | raw %.1f sd %.1f min %d (black %d)",
	     b.frames, m->mean[RED], m->mean[GREEN], m->mean[BLUE], m->clipped * 100, e->lines.now, e->analog.now, e->digital.now,
	     e->blank.now, e->soft, e->white[RED], e->white[BLUE], b.focus.lens.there ? "" : " (no lens)", m->raw_mean, m->raw_spread,
	     m->raw_lowest, set.black);
	b.last_report = now;
	b.busy = b.frames_reported = b.skipped = 0;
}

static void one_frame(void)
{
	struct camera *c = &b.camera;
	struct pollfd wait = { .fd = c->capture_fd, .events = POLLIN };
	const struct measure *m = &b.measure;
	size_t bytes = (size_t)b.picture.size.w * b.picture.size.h * 2;
	double begin;
	int buffer;

	if (poll(&wait, 1, 500) <= 0) {
		if (seconds() - b.last_frame > 1.5)
			restart("no frame for 1.5 seconds");
		return;
	}
	buffer = camera_frame(c, &b.skipped);
	if (buffer < -1) {
		restart("cannot get frames");
		usleep(200000);
	}
	if (buffer < 0)
		return;
	begin = b.last_frame = seconds();
	picture_unpack(&b.picture, c->buffer[buffer].data, c->line);
	camera_give_back(c, buffer);
	picture_measure(&b.picture, set.black, &b.measure);

	/* Even in the dark a sensor that works has noise. One that has none lost its power for a moment. */
	b.black_frames = b.frames_now > 15 && m->raw_spread < 0.75 && m->mean[GREEN] < 0.5 && m->mean[RED] < 0.5 && !m->clipped ?
			 b.black_frames + 1 : 0;
	if (b.black_frames > 45 && begin - b.last_restart > 10) {
		b.last_restart = begin;
		restart("only black, without any noise");
		return;
	}
	if (++b.to_exposure == 3) {		/* a new setting shows two frames later */
		b.to_exposure = 0;
		exposure_step(&b.exposure, c, &set.limits, m, set.black);
		adjust_picture();
	}
	focus_step(&b.focus, c, m, b.exposure.steady > 2);
	picture_make(&b.picture, b.yuyv);
	if (write(b.output, b.yuyv, bytes) < 0 && errno != EAGAIN)
		note("%s: %s", set.output, strerror(errno));
	b.frames++, b.frames_now++, b.frames_reported++;
	b.busy += seconds() - begin;
	save_picture();
	report();
}

/* The sensor (and its light) is on only while an app looks, and two seconds longer: many close and open the camera to change its size. */
static bool wanted_now(void)
{
	if (output_watched(b.output)) {
		b.unwatched_since = 0;
		return true;
	}
	if (b.camera.streaming && !b.unwatched_since)
		b.unwatched_since = seconds();
	if (b.camera.streaming && seconds() - b.unwatched_since < 2 && !turn_wanted(&b.turn))
		return true;
	if (b.camera.streaming) {
		sensor_off();
		note("off, nobody is looking any more after %ld frames", b.frames_now);
	}
	turn_give(&b.turn);
	b.unwatched_since = 0;
	b.told_waiting = false;
	return false;
}

static int bridge(void)
{
	struct camera *c = &b.camera;

	if (!camera_find(c, set.sensor, 0, true)) {
		note("no camera '%s' that is wired up completely", set.sensor);
		return 2;
	}
	note("%s: %s, facing %d, turned by %d degrees; %s, %s, %s; lens %s", set.name, c->sensor, c->facing, c->degrees, c->sensor_node,
	     c->receiver_node, c->capture_node, c->lens[0] ? c->lens : "-");
	for (int i = 0; i < c->size_count; i++)
		note("  %dx%d", c->sizes[i].w, c->sizes[i].h);
	if (set.black < 0 || set.black > 200)
		set.black = black_level(c->sensor);
	if (set.degrees < 0)
		set.degrees = c->degrees;
	if (set.degrees % 90 || set.degrees >= 360)
		set.degrees = 0;
	b.picture.saturation = (int)(256 * set.saturation);
	b.output = output_open(set.output, set.size);
	if (b.output < 0) {
		camera_close(c);
		return 1;
	}
	if (!turn_open(&b.turn, set.lock))
		note("%s: %s, not taking turns", set.lock, strerror(errno));

	/* one black picture: Android wants to see that there is one before it lists the camera */
	set.size = output_size(b.output, set.size);
	b.yuyv_size = (size_t)set.size.w * set.size.h * 2;
	b.yuyv = malloc(b.yuyv_size);
	for (size_t i = 0; b.yuyv && i < b.yuyv_size; i++)
		b.yuyv[i] = i & 1 ? 128 : 0;
	if (!b.yuyv || write(b.output, b.yuyv, b.yuyv_size) < 0)
		note("first picture to %s: %s", set.output, strerror(errno));

	while (!stopped) {
		if (!wanted_now()) {
			usleep(50000);
		} else if (!c->streaming && !turn_take(&b.turn)) {
			if (!b.told_waiting)
				note("waiting for the other camera");
			b.told_waiting = true;
			usleep(30000);
		} else if (prepare(output_size(b.output, set.size))) {
			one_frame();
		}
	}
	camera_close(c);
	turn_give(&b.turn);
	picture_free(&b.picture);
	free(b.yuyv);
	close(b.output);
	note("ended after %ld frames", b.frames);
	return 0;
}

/* One line for each camera that is complete, read by ipu3-camera.sh */
static int probe(void)
{
	struct camera c;
	int n = 0;

	for (; n < 8 && camera_find(&c, NULL, n, false); n++) {
		printf("%s orientation=%d rotation=%d lens=%s modes=", c.sensor, c.facing, c.degrees, c.lens[0] ? c.lens : "-");
		for (int i = 0; i < c.size_count; i++)
			printf("%s%dx%d", i ? "," : "", c.sizes[i].w, c.sizes[i].h);
		printf(" nodes=%s,%s,%s\n", c.sensor_node, c.receiver_node, c.capture_node);
		camera_close(&c);
	}
	return !n;
}

static int usage(void)
{
	fputs("usage: ipu3-webcam --probe | --selftest\n"
	      "       ipu3-webcam --sensor NAME [--out /dev/video42] [--name front] [--size 1280x720] [--rotate auto|0|90|180|270] [--mirror]\n"
	      "                   [--flicker 50|60|0] [--min-fps 20] [--dark-fps 10] [--black N] [--saturation 1.25] [--sharpness 1]\n"
	      "                   [--denoise 1] [--threads N] [--debug-dir FOLDER] [--lock FILE]\n", stderr);
	return 64;
}

int main(int argc, char **argv)
{
	enum { PROBE = 1, SELFTEST, SENSOR, OUT, NAME, SIZE, ROTATE, MIRROR, FLICKER, FPS, DARK_FPS, BLACK, SATURATION, SHARPNESS, DENOISE,
	       THREADS, FOLDER, LOCK };
	static const struct option options[] = {
		{ "probe", 0, 0, PROBE }, { "selftest", 0, 0, SELFTEST }, { "sensor", 1, 0, SENSOR }, { "out", 1, 0, OUT },
		{ "name", 1, 0, NAME }, { "size", 1, 0, SIZE }, { "rotate", 1, 0, ROTATE }, { "mirror", 0, 0, MIRROR },
		{ "flicker", 1, 0, FLICKER }, { "min-fps", 1, 0, FPS }, { "dark-fps", 1, 0, DARK_FPS }, { "black", 1, 0, BLACK },
		{ "saturation", 1, 0, SATURATION }, { "sharpness", 1, 0, SHARPNESS }, { "denoise", 1, 0, DENOISE },
		{ "threads", 1, 0, THREADS }, { "debug-dir", 1, 0, FOLDER }, { "lock", 1, 0, LOCK }, { }
	};

	setlinebuf(stdout);
	for (int o; (o = getopt_long(argc, argv, "", options, NULL)) != -1;) {
		switch (o) {
		case PROBE: return probe();
		case SELFTEST: return selftest();
		case SENSOR: set.sensor = optarg; break;
		case OUT: set.output = optarg; break;
		case NAME: set.name = optarg; break;
		case SIZE:
			if (sscanf(optarg, "%dx%d", &set.size.w, &set.size.h) != 2)
				return usage();
			break;
		case ROTATE: set.degrees = strcmp(optarg, "auto") ? atoi(optarg) : -1; break;
		case MIRROR: set.mirror = true; break;
		case FLICKER: set.limits.flicker_hz = atoi(optarg); break;
		case FPS: set.limits.fps = atof(optarg); break;
		case DARK_FPS: set.limits.dark_fps = atof(optarg); break;
		case BLACK: set.black = atoi(optarg); break;
		case SATURATION: set.saturation = atof(optarg); break;
		case SHARPNESS: set.sharpness = atof(optarg); break;
		case DENOISE: set.denoise = atof(optarg); break;
		case THREADS: set.threads = atoi(optarg); break;
		case FOLDER: set.folder = optarg; break;
		case LOCK: set.lock = optarg; break;
		default: return usage();
		}
	}
	if (!set.sensor || optind < argc)
		return usage();
	if (set.threads < 1)
		set.threads = clamp((int)sysconf(_SC_NPROCESSORS_ONLN), 1, 4);
	workers_start(set.threads);
	signal(SIGINT, stop);
	signal(SIGTERM, stop);
	signal(SIGPIPE, SIG_IGN);
	return bridge();
}
