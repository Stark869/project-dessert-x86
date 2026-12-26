/* ipu3-webcam --selftest: everything that needs no camera. See cam.h. */
#include "cam.h"
#include <linux/media-bus-format.h>
#include <linux/v4l2-controls.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int failures;

#define CHECK(good, ...) do { if (!(good)) { failures++; printf("FAIL %s:%d: ", __FILE__, __LINE__); printf(__VA_ARGS__); puts(""); } } while (0)

static const double plain[3] = { 1, 1, 1 };

static struct picture picture(uint32_t code, struct size raw, struct size size, int degrees, bool mirror)
{
	struct picture p = { .saturation = 256 };

	CHECK(filter_for(code, &p.filter), "format 0x%x", code);
	CHECK(picture_raw_size(&p, raw) && picture_size(&p, size, degrees, mirror), "memory");
	picture_tone(&p, 64, plain, 1);
	picture_noise(&p, 0, 6);
	return p;
}

static enum colour colour_at(const struct picture *p, int x, int y)
{
	if (((x + y) % 2 == 0) == p->filter.green_first)
		return GREEN;
	return (y % 2 == 0) == p->filter.red_first ? RED : BLUE;
}

static void pack(const uint16_t *from, uint8_t *to, int width)
{
	memset(to, 0, packed_line(width));
	for (int x = 0; x < width; x++)
		for (int i = 0; i < 10; i++)
			to[x / 25 * 32 + (x % 25 * 10 + i) / 8] |= (from[x] >> i & 1) << (x % 25 * 10 + i) % 8;
}

static void test_unpack(void)
{
	static const int widths[] = { 1, 24, 25, 26, 50, 1296, 1632, 2592, 3264 };
	uint16_t in[3264], out[3264];
	uint8_t packed[8192];

	for (size_t i = 0; i < sizeof(widths) / sizeof(widths[0]); i++) {
		for (int x = 0; x < widths[i]; x++)
			in[x] = rand() % LEVELS;
		pack(in, packed, widths[i]);
		unpack_line(packed, out, widths[i]);
		CHECK(!memcmp(in, out, widths[i] * 2), "unpack %d pixels", widths[i]);
	}
	CHECK(packed_line(2592) == 3328 && packed_line(50) == 64 && packed_line(51) == 128, "length of a line");
}

/* An orange wall is orange with every order of the filters */
static void test_colours(void)
{
	static const uint32_t codes[] = { MEDIA_BUS_FMT_SRGGB10_1X10, MEDIA_BUS_FMT_SGRBG10_1X10, MEDIA_BUS_FMT_SGBRG10_1X10,
					  MEDIA_BUS_FMT_SBGGR10_1X10 };
	static const int wall[3] = { [RED] = 700, [GREEN] = 400, [BLUE] = 200 };
	uint8_t first[4], out[32 * 24 * 2];
	struct measure m;

	for (int i = 0; i < 4; i++)
		for (int degrees = 0; degrees < 360; degrees += 90) {
			struct picture p = picture(codes[i], (struct size){ 64, 48 }, (struct size){ 32, 24 }, degrees, i & 1);

			for (int n = 0; n < 64 * 48; n++)
				p.raw[n] = wall[colour_at(&p, n % 64, n / 64)];
			picture_make(&p, out);
			if (!i && !degrees)
				memcpy(first, out, 4);
			for (size_t n = 0; n < sizeof(out); n++)
				if (out[n] != first[n % 4]) {
					CHECK(false, "format %d, %d degrees: byte %zu is %d, not %d", i, degrees, n, out[n], first[n % 4]);
					break;
				}
			picture_measure(&p, 64, &m);
			CHECK(fabs(m.mean[RED] - 636) < 1e-6 && fabs(m.mean[GREEN] - 336) < 1e-6 && fabs(m.mean[BLUE] - 136) < 1e-6 && m.raw_lowest == 200 && !m.clipped,
			      "format %d measures %.0f/%.0f/%.0f", i, m.mean[RED], m.mean[GREEN], m.mean[BLUE]);
			picture_free(&p);
		}
	CHECK(first[1] < 110 && first[3] > 146, "orange is U %d V %d", first[1], first[3]);
}

/* Grey stays grey at every brightness after white balance, and what is too bright is white */
static void test_grey(void)
{
	static const double whites[][3] = { { 1.41, 1, 1.85 }, { 1.21, 1, 2.08 }, { 1, 1, 1 } }, gains[] = { 0.6, 1, 4 };
	struct picture *p = calloc(1, sizeof(*p));

	for (int i = 0; i < 9; i++) {
		const double *white = whites[i / 3], gain = gains[i % 3];

		picture_tone(p, 64, white, gain);
		for (int grey = 40; grey < LEVELS - 64; grey += 20) {
			int c[3];

			for (int k = 0; k < 3; k++)
				c[k] = p->tone[k][64 + (int)(grey / white[k] + 0.5)];
			CHECK(abs(c[0] - c[1]) <= 2 && abs(c[2] - c[1]) <= 2, "grey %d (gain %.1f) is %d/%d/%d", grey, gain, c[0], c[1], c[2]);
		}
		for (int k = 0; k < 3; k++)
			CHECK(p->tone[k][BRIGHTEST] == p->tone[GREEN][BRIGHTEST] && (gain < 1 || p->tone[k][BRIGHTEST] == 255) && !p->tone[k][64],
			      "white (gain %.1f) is %d", gain, p->tone[k][BRIGHTEST]);
	}
	free(p);
}

/* A bright corner, top left in the raw frame, goes where it should */
static void test_turning(void)
{
	static const struct { int degrees; bool mirror; int right, below; } to[] = {
		{ 0, false, 0, 0 }, { 180, false, 1, 1 }, { 90, false, 1, 0 }, { 270, false, 0, 1 },
		{ 0, true, 1, 0 }, { 180, true, 0, 1 }, { 90, true, 0, 0 }, { 270, true, 1, 1 } };
	uint8_t out[80 * 80 * 2];

	for (size_t i = 0; i < sizeof(to) / sizeof(to[0]); i++) {
		struct picture p = picture(MEDIA_BUS_FMT_SGRBG10_1X10, (struct size){ 160, 160 }, (struct size){ 80, 80 }, to[i].degrees, to[i].mirror);

		for (int n = 0; n < 160 * 160; n++)
			p.raw[n] = n % 160 < 80 && n / 160 < 80 ? 700 : 100;
		picture_make(&p, out);
		for (int corner = 0; corner < 4; corner++) {
			int right = corner & 1, below = corner >> 1, light = out[((below ? 60 : 20) * 80 + (right ? 60 : 20)) * 2];

			CHECK((light > 150) == (right == to[i].right && below == to[i].below), "%d degrees%s: corner %d is %d", to[i].degrees,
			      to[i].mirror ? ", mirrored" : "", corner, light);
		}
		picture_free(&p);
	}
}

static void test_sharpness_and_noise(void)
{
	const struct size s = { 64, 48 };
	const int wall = (20 * 64 + 10) * 2, dark = (20 * 64 + 30) * 2, bright = (20 * 64 + 33) * 2;
	struct picture p = picture(MEDIA_BUS_FMT_SGRBG10_1X10, s, s, 0, false);
	uint8_t soft[64 * 48 * 2], out[64 * 48 * 2];
	long restless = 0, calm = 0;

	for (int n = 0; n < s.w * s.h; n++)
		p.raw[n] = n % s.w < 32 ? 200 : 600;
	picture_make(&p, soft);
	p.sharpness = 256;
	picture_make(&p, out);
	CHECK(out[wall] == soft[wall] && out[dark] < soft[dark] && out[bright] > soft[bright], "sharpening");

	p.sharpness = 0;
	for (int calming = 0; calming < 2; calming++) {
		p.have_before = false;
		picture_noise(&p, calming ? 200 : 0, 24);
		for (int frame = 0; frame < 10; frame++) {
			for (int n = 0; n < s.w * s.h; n++)
				p.raw[n] = 300 + rand() % 25 - 12;
			memcpy(soft, out, sizeof(out));
			picture_make(&p, out);
			for (size_t n = 0; frame > 2 && n < sizeof(out); n += 2)
				*(calming ? &calm : &restless) += abs(out[n] - soft[n]);
		}
	}
	CHECK(calm * 3 < restless, "noise %ld, with noise reduction %ld", restless, calm);
	for (int n = 0; n < s.w * s.h; n++)
		p.raw[n] = 900;
	picture_make(&p, out);
	p.have_before = false;
	picture_make(&p, soft);
	for (size_t n = 0; n < sizeof(out); n += 2)
		CHECK(out[n] == soft[n], "something new is shown at once: %d, not %d", out[n], soft[n]);
	picture_free(&p);
}

static void test_sizes(void)
{
	static const struct size ov5670[] = { { 2592, 1944 }, { 1296, 972 }, { 648, 486 }, { 2560, 1440 }, { 1280, 720 }, { 640, 360 } };
	static const struct size ov8858[] = { { 3264, 2448 }, { 1632, 1224 } };
	static const struct { struct size wanted, best; } cases[] = {
		{ { 1280, 720 }, { 1280, 720 } }, { { 1920, 1080 }, { 2560, 1440 } }, { { 640, 480 }, { 1296, 972 } }, { { 1280, 960 }, { 1296, 972 } },
		{ { 320, 240 }, { 1296, 972 } }, { { 3000, 2000 }, { 2592, 1944 } }, { { 640, 360 }, { 1280, 720 } } };

	for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
		struct size got = best_size(ov5670, 6, cases[i].wanted, false);

		CHECK(got.w == cases[i].best.w && got.h == cases[i].best.h, "for %dx%d: %dx%d", cases[i].wanted.w, cases[i].wanted.h, got.w, got.h);
	}
	CHECK(best_size(ov8858, 2, (struct size){ 1920, 1080 }, false).w == 1632, "OV8858, full HD");
	CHECK(best_size(ov5670, 6, (struct size){ 720, 1280 }, true).w == 1280, "turned");
	CHECK(best_size(NULL, 0, (struct size){ 1920, 1080 }, false).w == 1920, "a sensor without a list");
	CHECK(good_enough((struct size){ 2560, 1440 }, (struct size){ 320, 180 }, false), "larger than needed");
	CHECK(!good_enough((struct size){ 2560, 1440 }, (struct size){ 640, 480 }, false), "another shape");
	CHECK(!good_enough((struct size){ 640, 360 }, (struct size){ 1280, 720 }, false), "too small");
}

/* An OV5670-like sensor: 16.7 us a line, 2000 lines a frame, which is 30 frames a second */
static void test_exposure(void)
{
	struct exposure e = { .lines = { .there = true, .min = 4, .max = 1992, .now = 1000 }, .soft = 1, .line_us = 16.67, .reserve = 8, .height = 1440,
			      .analog = { .there = true, .min = 128, .max = 8191, .normal = 128, .now = 128 }, .blank = { .there = true, .normal = 560 },
			      .digital = { .there = true, .min = 1024, .max = 16383, .normal = 1024, .now = 1024 } };
	const struct limits l = { .flicker_hz = 50, .fps = 20, .dark_fps = 10 };
	double last = 0;
	struct shares s;

	CHECK(frame_length(&e, &l, 1000) == 2000 && frame_length(&e, &l, 8000) == 2008, "normal frames");
	CHECK(frame_length(&e, &l, 20000) == 2999 && frame_length(&e, &l, 80000) == 5008 && frame_length(&e, &l, 1e6) == 5998, "long frames");
	for (double total = 10; total < 1e6; total *= 1.1) {
		double got;

		s = divide(&e, &l, total);
		got = s.lines * (s.analog / 128.0) * (s.digital / 1024.0) * s.soft;
		CHECK(s.lines <= 1992 && s.analog <= 2048 && s.digital <= 4096 && s.soft <= 8, "limits at %.0f", total);
		CHECK(got >= last && (total > 1e6 || fabs(got / total - 1) < 0.02), "%.0f lines wanted, %.0f given", total, got);
		CHECK(total < 600 || fmod(s.lines * 16.67 + 17, 10000) < 34, "%d lines flicker", s.lines);
		last = got;
	}
	s = divide(&e, &l, 1799);
	CHECK(s.analog < 260 && s.digital == 1024, "gain before time is used up: %d", s.analog);

	CHECK(correction(&(struct measure){ .mean = { 0, 163, 0 } }, 1, 64) == 1, "right already");
	CHECK(correction(&(struct measure){ .mean = { 0, 1, 0 } }, 1, 64) == 2.5, "black");
	CHECK(correction(&(struct measure){ .mean = { 0, 160, 0 }, .clipped = 0.5 }, 1, 64) < 0.5, "too bright in places");
	CHECK(exposure_gain(&e) == 1, "gain");
}

static void test_turns(void)
{
	struct turn front, rear;
	char path[64], queue[80];

	snprintf(path, sizeof(path), "/tmp/ipu3-webcam-test-%d", getpid());
	snprintf(queue, sizeof(queue), "%s.want", path);
	CHECK(turn_open(&front, path) && turn_open(&rear, path), "lock files");
	CHECK(turn_take(&front) && turn_take(&front) && !turn_wanted(&front), "the first one gets it");
	CHECK(!turn_take(&rear) && !turn_take(&rear) && turn_wanted(&front) && !turn_wanted(&rear), "the second one waits, and the first one sees that");
	turn_give(&front);
	CHECK(turn_take(&rear) && !turn_wanted(&rear) && !turn_take(&front), "then it is the second one's turn");
	turn_give(&front);
	CHECK(!turn_wanted(&rear), "the first one changed its mind");
	CHECK(!turn_take(&front) && turn_wanted(&rear), "and again");
	close(front.lock), close(front.queue);
	CHECK(!turn_wanted(&rear), "a program that ended waits no more");
	close(rear.lock), close(rear.queue);
	unlink(path), unlink(queue);
}

static void test_ppm(void)
{
	static const char header[] = "P6\n4 2\n255\n";
	uint8_t in[8 * 4 * 2], got[64];
	char path[64];
	size_t length = 0;
	FILE *f;

	for (size_t i = 0; i < sizeof(in); i += 4)
		memcpy(in + i, "\x5a\x80\x6e\x80", 4);
	snprintf(path, sizeof(path), "/tmp/ipu3-webcam-test-%d.ppm", getpid());
	CHECK(save_ppm(path, in, (struct size){ 8, 4 }), "write a picture");
	if ((f = fopen(path, "rb"))) {
		length = fread(got, 1, sizeof(got), f);
		fclose(f);
	}
	unlink(path);
	CHECK(length == strlen(header) + 24 && !memcmp(got, header, strlen(header)), "a picture of %zu bytes", length);
	for (size_t i = strlen(header); i < length; i++)
		CHECK(got[i] == 100, "grey 100 is %d", got[i]);
}

/* Full HD from 2560x1440, turned around, as on the Latitude 5290 */
static void measure_speed(void)
{
	const struct size raw = { 2560, 1440 }, size = { 1920, 1080 };
	struct picture p = picture(MEDIA_BUS_FMT_SGRBG10_1X10, raw, size, 180, false);
	uint8_t *packed = malloc((size_t)packed_line(raw.w) * raw.h), *out = malloc((size_t)size.w * size.h * 2);
	struct measure m;
	double begin;

	for (int i = 0; i < packed_line(raw.w) * raw.h; i++)
		packed[i] = rand();
	p.sharpness = 230;
	picture_noise(&p, 100, 10);
	begin = seconds();
	for (int i = 0; i < 20; i++) {
		picture_unpack(&p, packed, packed_line(raw.w));
		picture_measure(&p, 64, &m);
		picture_make(&p, out);
	}
	printf("a full HD frame takes %.1f ms\n", (seconds() - begin) * 1000 / 20);
	free(packed), free(out);
	picture_free(&p);
}

int selftest(void)
{
	workers_start(clamp((int)sysconf(_SC_NPROCESSORS_ONLN), 1, 4));
	test_unpack();
	test_colours();
	test_grey();
	test_turning();
	test_sharpness_and_noise();
	test_sizes();
	test_exposure();
	test_turns();
	test_ppm();
	CHECK(black_level("ov8858 1-0010") == 16 && black_level("ov5670 1-0036") == 64, "black level");
	CHECK(lens_of("i2c-INT3477:00", "i2c-INT3477:00-VCM") == 1 && !lens_of("i2c-INT3479:00", "i2c-INT3477:00-VCM") &&
	      lens_of("i2c-INT3477:00", "1-000c") == -1 && lens_of("", "i2c-INT3477:00-VCM") == -1, "whose lens");
	measure_speed();
	if (failures)
		printf("SELFTEST FAILED (%d)\n", failures);
	else
		puts("SELFTEST PASS");
	return !!failures;
}
