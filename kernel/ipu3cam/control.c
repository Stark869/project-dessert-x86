/* ipu3-webcam: exposure, white balance and focus. See cam.h. */
#include "cam.h"
#include <linux/v4l2-controls.h>
#include <math.h>
#include <stdlib.h>

static double gain_of(const struct knob *k) { return k->there && k->normal > 0 ? (double)k->now / k->normal : 1; }

double exposure_gain(const struct exposure *e) { return gain_of(&e->analog) * gain_of(&e->digital) * e->soft; }

/* By what the light has to be multiplied. Half-way steps, so that it does not swing. */
double correction(const struct measure *m, double soft, int black)
{
	static const struct { double clipped, most; } too_bright[] = { { 0.04, 0.85 }, { 0.15, 0.5 }, { 0.40, 0.3 } };
	double wanted = 0.17 * (BRIGHTEST - black) / (fmax(m->mean[GREEN], 1) * soft);

	for (int i = 0; i < 3; i++)
		if (m->clipped > too_bright[i].clipped)
			wanted = fmin(wanted, too_bright[i].most);
	return wanted > 0.9 && wanted < 1.1 ? 1 : clampd(pow(wanted, 0.75), 0.25, 2.5);
}

/*
 * How many lines a frame should have. More of them allow a longer exposure, but fewer frames a second:
 *   up to 4 times gain      as many as the sensor's normal frame
 *   beyond that             longer frames, down to L->fps
 *   beyond 16 times gain    still longer ones, down to L->dark_fps
 */
int frame_length(const struct exposure *e, const struct limits *l, double total)
{
	int normal = e->height + e->blank.normal, longer = normal, longest;
	int need = (int)(total / 4) + e->reserve;

	if (e->line_us > 0 && l->fps > 0)
		longer = (int)fmax(normal, 1e6 / l->fps / e->line_us);
	longest = longer;
	if (e->line_us > 0 && l->dark_fps > 0)
		longest = (int)fmax(longer, 1e6 / l->dark_fps / e->line_us);
	if (need > longer)
		need = (int)fmax(longer, (int)(total / 16) + e->reserve);
	return clamp(need, normal, longest);
}

/* First time, which costs nothing but blur, then the sensor's own gain, then its digital one, and the rest is multiplied here. */
struct shares divide(const struct exposure *e, const struct limits *l, double total)
{
	struct shares s = { .lines = e->lines.now, .analog = e->analog.now, .digital = e->digital.now };
	double rest = total;

	if (e->lines.there) {
		double lines = clampd(total, e->lines.min, e->lines.max);

		/* lamps flicker twice per mains period: a whole number of flickers looks the same in every line */
		if (l->flicker_hz > 0 && e->line_us > 0) {
			double flicker = 1e6 / (2 * l->flicker_hz) / e->line_us;

			if (lines >= flicker)
				lines = floor(lines / flicker) * flicker;
		}
		s.lines = (int)lines;
		rest /= s.lines > 0 ? s.lines : 1;
	}
	if (e->analog.there && e->analog.normal > 0) {
		s.analog = clamp((int)(e->analog.normal * rest + 0.5), e->analog.normal, (int)fmin(16.0 * e->analog.normal, e->analog.max));
		rest /= (double)s.analog / e->analog.normal;
	}
	if (e->digital.there && e->digital.normal > 0) {
		if (rest > 1.01)
			s.digital = clamp((int)(e->digital.normal * rest), e->digital.normal, (int)fmin(4.0 * e->digital.normal, e->digital.max));
		else if (rest <= 1)
			s.digital = e->digital.normal;
		if (rest > 1.01)
			rest /= (double)s.digital / e->digital.normal;
	}
	s.soft = clampd(rest, 0.5, 8);
	return s;
}

void exposure_begin(struct exposure *e, struct camera *c, bool new_size)
{
	int fd = c->sensor_fd;
	struct knob side;
	long long pixels = control64(fd, V4L2_CID_PIXEL_RATE);

	knob_read(fd, &e->blank, V4L2_CID_VBLANK);
	knob_read(fd, &side, V4L2_CID_HBLANK);
	if (new_size && e->blank.there)
		knob_turn(fd, &e->blank, e->blank.normal);
	knob_read(fd, &e->lines, V4L2_CID_EXPOSURE);		/* after the frame length, which limits it */
	knob_read(fd, &e->analog, V4L2_CID_ANALOGUE_GAIN);
	knob_read(fd, &e->digital, V4L2_CID_DIGITAL_GAIN);
	e->height = c->size.h;
	e->line_us = pixels > 0 && side.there ? (c->size.w + side.now) * 1e6 / pixels : 0;
	e->reserve = e->lines.there && e->blank.there ? e->height + e->blank.now - e->lines.max : 8;
	if (e->reserve < 0)
		e->reserve = 8;
	e->steady = 0;
	if (!e->begun) {		/* later the last values are the best guess */
		e->begun = true;
		e->soft = 1;
		e->white[RED] = 1.8, e->white[GREEN] = 1, e->white[BLUE] = 1.6;		/* daylight, more or less */
		if (e->lines.there)
			knob_turn(fd, &e->lines, e->line_us > 0 ? (int)(20000 / e->line_us) : e->lines.normal);
		if (e->analog.there && e->analog.normal > 0)
			knob_turn(fd, &e->analog, e->analog.normal);
		if (e->digital.there && e->digital.normal > 0)
			knob_turn(fd, &e->digital, e->digital.normal);
	}
	note("exposure: %d lines (%d to %d, %.2f us each), gain %d (%d to %d, normal %d)%s, %d extra lines (normal %d, up to %d), %lld pixels/s",
	     e->lines.now, e->lines.min, e->lines.max, e->line_us, e->analog.now, e->analog.min, e->analog.max, e->analog.normal,
	     e->digital.there ? " and digital" : "", e->blank.now, e->blank.normal, e->blank.max, pixels);
}

void exposure_step(struct exposure *e, struct camera *c, const struct limits *l, const struct measure *m, int black)
{
	double change = correction(m, e->soft, black);

	e->steady = change == 1 ? e->steady + 1 : 0;
	if (change != 1) {
		double total = (e->lines.there ? e->lines.now : 1) * exposure_gain(e) * change;
		struct shares s;

		if (e->blank.there && e->lines.there) {
			int normal = e->height + e->blank.normal;
			int blank = clamp(frame_length(e, l, total) - e->height, e->blank.min, e->blank.max);

			/* the picture stutters for a moment, so not for less than a twentieth, but always back to normal */
			if ((abs(blank - e->blank.now) > normal / 20 || blank == e->blank.normal) && knob_turn(c->sensor_fd, &e->blank, blank))
				knob_read(c->sensor_fd, &e->lines, V4L2_CID_EXPOSURE);
		}
		s = divide(e, l, total);
		if (e->lines.there)
			knob_turn(c->sensor_fd, &e->lines, s.lines);
		if (e->analog.there && e->analog.normal > 0)
			knob_turn(c->sensor_fd, &e->analog, s.analog);
		if (e->digital.there && e->digital.normal > 0)
			knob_turn(c->sensor_fd, &e->digital, s.digital);
		e->soft = s.soft;
	}
	/* white balance: on average the world is grey. Not in the dark, where the colours are noise. */
	if (m->mean[RED] > 2 && m->mean[BLUE] > 2 && m->mean[GREEN] > 8)
		for (int i = RED; i <= BLUE; i += BLUE - RED)
			e->white[i] += 0.15 * (clampd(m->mean[GREEN] / m->mean[i], 1, 3.5) - e->white[i]);
}

/* --- focus: try STOPS positions, then more closely around the best one --- */

static int position(const struct focus *f) { return f->from + (int)((long)(f->to - f->from) * f->stop / (f->stops - 1)); }

static void sweep(struct focus *f, struct camera *c, int phase, int from, int to, int stops)
{
	f->phase = phase;
	f->from = clamp(from, f->lens.min, f->lens.max);
	f->to = clamp(to, f->lens.min, f->lens.max);
	f->stops = stops;
	f->stop = f->waited = f->blurred = 0;
	f->best_detail = -1;
	knob_turn(c->lens_fd, &f->lens, position(f));
}

void focus_begin(struct focus *f, struct camera *c)
{
	knob_read(c->lens_fd, &f->lens, V4L2_CID_FOCUS_ABSOLUTE);
	if (f->lens.there)
		sweep(f, c, COARSE, f->lens.min, f->lens.max, 12);
}

void focus_step(struct focus *f, struct camera *c, const struct measure *m, bool steady)
{
	if (c->lens_fd < 0 || !f->lens.there)
		return;
	if (f->phase == RESTING) {
		/* much less sharp than it was for one and a half seconds, and not because the light changed */
		f->blurred = steady && m->detail < 0.6 * f->sharp ? f->blurred + 1 : 0;
		if (f->blurred > 45)
			sweep(f, c, COARSE, f->lens.min, f->lens.max, 12);
		return;
	}
	if (++f->waited < 3)		/* the lens moves, and frames taken before are still on their way */
		return;
	f->waited = 0;
	if (m->detail > f->best_detail) {
		f->best_detail = m->detail;
		f->best = position(f);
	}
	if (++f->stop < f->stops) {
		knob_turn(c->lens_fd, &f->lens, position(f));
	} else if (f->phase == COARSE) {
		int gap = (f->to - f->from) / (f->stops - 1);

		sweep(f, c, FINE, f->best - gap, f->best + gap, 7);
	} else {
		knob_turn(c->lens_fd, &f->lens, f->best);
		f->sharp = f->best_detail;
		f->phase = RESTING;
		note("focus %d (sharpness %.4f)", f->best, f->sharp);
	}
}
