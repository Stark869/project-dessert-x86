/*
 * ipu3-webcam: the cameras of laptops with Intel's IPU3 (Skylake, Kaby Lake) for Android.
 *
 * Their sensors deliver raw 10-bit pixels behind colour filters, and Google's image has nothing that turns them into a picture. This
 * program does, for one sensor, on the processor: device.c gets the raw frames, picture.c makes the picture, control.c sets exposure,
 * colour and focus, and main.c hands the result to a v4l2loopback device, which Android takes for a USB webcam.
 *
 * Built by tools/build_camera_tools.sh, started by usb/device/ipu3-camera.sh.
 */
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define LEVELS 1024		/* what a 10-bit pixel can be */
#define BRIGHTEST (LEVELS - 1)

enum colour { RED, GREEN, BLUE };

struct size { int w, h; };

__attribute__((format(printf, 1, 2))) void note(const char *format, ...);
double seconds(void);
static inline int clamp(int v, int low, int high) { return v < low ? low : v > high ? high : v; }
static inline double clampd(double v, double low, double high) { return v < low ? low : v > high ? high : v; }

/* --- picture.c --- */

/* Which filter is on which pixel. In every row green alternates with one other colour. */
struct filter {
	bool green_first;	/* the pixel in the corner is green */
	bool red_first;		/* the first row is the one with red */
};

struct picture {
	struct size raw_size, size;
	struct filter filter;
	uint16_t *raw;
	struct { int x, y, w, h; } used;	/* the part of the raw frame that is in the picture */

	/* The raw pixel for column x and row y of the picture is raw[column[x].at + row[y].at]: turning and mirroring are only a matter of
	 * what is in these tables. */
	struct step { int at; uint8_t odd, red; } *column, *row;

	uint8_t tone[3][LEVELS];	/* raw value to brightness, for each colour */
	int saturation, sharpness;	/* 256 = as it is, 256 = full */
	uint8_t *light;			/* brightness before sharpening */
	uint8_t *before;		/* the last picture */
	bool have_before;
	int16_t follow[511];		/* noise reduction: how far to go back towards the last picture, for a difference of -255..255 */
};

struct measure {
	double mean[3];		/* above black, the middle of the picture counts three times as much as the corners */
	double clipped;		/* part of the picture that is too bright for the sensor */
	double detail;		/* the higher the sharper */
	double raw_mean, raw_spread;
	int raw_lowest;
};

int packed_line(int width);
void unpack_line(const uint8_t *from, uint16_t *to, int width);
bool picture_raw_size(struct picture *p, struct size raw);
bool picture_size(struct picture *p, struct size size, int degrees, bool mirror);
void picture_tone(struct picture *p, int black, const double white[3], double gain);
void picture_noise(struct picture *p, int strength, int limit);
void picture_unpack(struct picture *p, const uint8_t *packed, int line);
void picture_make(struct picture *p, uint8_t *yuyv);
void picture_measure(const struct picture *p, int black, struct measure *m);
void picture_free(struct picture *p);
bool save_ppm(const char *path, const uint8_t *yuyv, struct size size);
void workers_start(int wanted);

/* --- device.c --- */

#define BUFFERS 8

struct camera {
	char sensor[64], sensor_node[48], receiver_node[48], capture_node[48], lens[64], lens_node[48];
	int media, sensor_fd, receiver_fd, capture_fd, lens_fd;		/* -1: not open */
	struct { uint32_t entity; uint16_t pad; } out, in;		/* the wire from the sensor to the receiver */
	uint32_t code;							/* pixel format on that wire */
	struct size sizes[16];
	int size_count, facing, degrees;

	struct size size;						/* {0, 0}: not set up */
	int line;
	struct { uint8_t *data; size_t length; } buffer[BUFFERS];
	int buffer_count;
	bool streaming;
};

struct knob { uint32_t id; bool there; int min, max, normal, now; };

bool camera_find(struct camera *c, const char *name, int number, bool explain);
void camera_close(struct camera *c);
bool camera_set_size(struct camera *c, struct size size);
bool camera_start(struct camera *c);
void camera_stop(struct camera *c);
int camera_frame(struct camera *c, int *skipped);
void camera_give_back(struct camera *c, int buffer);
bool filter_for(uint32_t code, struct filter *filter);
int lens_of(const char *sensor, const char *lens);

void knob_read(int fd, struct knob *k, uint32_t id);
bool knob_turn(int fd, struct knob *k, int value);
long long control64(int fd, uint32_t id);

int output_open(const char *path, struct size size);
struct size output_size(int fd, struct size otherwise);
bool output_watched(int fd);

/* --- control.c --- */

struct exposure {
	struct knob lines, analog, digital, blank;
	double line_us;		/* 0: unknown */
	int reserve;		/* lines of a frame that cannot be exposed */
	int height;
	double soft;		/* the rest of the gain, done by picture_tone() */
	double white[3];
	int steady;		/* times in a row that nothing had to change */
	bool begun;
};

struct limits { int flicker_hz; double fps, dark_fps; };

/* How a wanted total (lines x gains) is divided up */
struct shares { int frame, lines, analog, digital; double soft; };

struct focus {
	struct knob lens;
	enum { RESTING, COARSE, FINE } phase;
	int from, to, stops, stop, waited, blurred;
	double best_detail, sharp;
	int best;
};

int frame_length(const struct exposure *e, const struct limits *l, double total);
struct shares divide(const struct exposure *e, const struct limits *l, double total);
double correction(const struct measure *m, double soft, int black);
void exposure_begin(struct exposure *e, struct camera *c, bool new_size);
void exposure_step(struct exposure *e, struct camera *c, const struct limits *l, const struct measure *m, int black);
double exposure_gain(const struct exposure *e);
void focus_begin(struct focus *f, struct camera *c);
void focus_step(struct focus *f, struct camera *c, const struct measure *m, bool steady);

/* --- main.c --- */

struct size best_size(const struct size *sizes, int count, struct size wanted, bool turned);
bool good_enough(struct size have, struct size wanted, bool turned);
int black_level(const char *sensor);

struct turn { int lock, queue; bool mine, queued; };
bool turn_open(struct turn *t, const char *path);
bool turn_take(struct turn *t);
void turn_give(struct turn *t);
bool turn_wanted(struct turn *t);

int selftest(void);
