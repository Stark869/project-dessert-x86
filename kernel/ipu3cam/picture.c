/* ipu3-webcam: from a raw frame to a picture. See cam.h. */
#include "cam.h"
#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* The loops over pixels exist twice, for processors with and without AVX2 (Pentium and Celeron have none). */
#define FAST __attribute__((target_clones("avx2", "default")))

/* --- workers: every part of the work is done by all threads at once, each on its own rows --- */

#define MOST_WORKERS 8

static struct {
	int count;		/* with the main thread; 0: not started */
	pthread_barrier_t begin, end;
	void (*work)(struct picture *p, void *data, int first, int last);
	struct picture *picture;
	void *data;
	int rows;
} team;

static void own_rows(int number)
{
	team.work(team.picture, team.data, team.rows * number / team.count, team.rows * (number + 1) / team.count);
}

static void *worker(void *number)
{
	for (;;) {
		pthread_barrier_wait(&team.begin);
		own_rows((int)(intptr_t)number);
		pthread_barrier_wait(&team.end);
	}
	return NULL;
}

/* Once, before the first frame. The threads stay and sleep between frames. */
void workers_start(int wanted)
{
	pthread_t thread;

	if (team.count)
		return;
	team.count = clamp(wanted, 1, MOST_WORKERS);
	pthread_barrier_init(&team.begin, NULL, team.count);
	pthread_barrier_init(&team.end, NULL, team.count);
	for (int i = 1; i < team.count; i++) {
		if (pthread_create(&thread, NULL, worker, (void *)(intptr_t)i)) {
			note("cannot start %d threads", team.count);
			exit(1);
		}
		pthread_detach(thread);
	}
}

static void all_rows(struct picture *p, int rows, void (*work)(struct picture *, void *, int, int), void *data)
{
	workers_start(1);
	team.work = work;
	team.picture = p;
	team.data = data;
	team.rows = rows;
	pthread_barrier_wait(&team.begin);
	own_rows(0);
	pthread_barrier_wait(&team.end);
}

/* --- raw frames --- */

/* The IPU3 packs 25 pixels of 10 bits into 32 bytes, lowest bits first, with 6 bits left over; a line is a multiple of 64 bytes. */
#define GROUP 25
#define GROUP_BYTES 32

int packed_line(int width) { return (width + 2 * GROUP - 1) / (2 * GROUP) * 2 * GROUP_BYTES; }

void unpack_line(const uint8_t *from, uint16_t *to, int width)
{
	for (; width > 0; width -= GROUP, from += GROUP_BYTES) {
		uint64_t word[4];

		memcpy(word, from, sizeof(word));
		for (int i = 0; i < GROUP && i < width; i++) {
			int bit = i * 10, shift = bit % 64;
			uint64_t v = word[bit / 64] >> shift;

			if (shift > 54)			/* continues in the next word */
				v |= word[bit / 64 + 1] << (64 - shift);
			*to++ = v & BRIGHTEST;
		}
	}
}

struct packed { const uint8_t *data; int line, first; };

static void unpack_rows(struct picture *p, void *data, int first, int last)
{
	const struct packed *from = data;

	for (int y = from->first + first; y < from->first + last; y++)
		unpack_line(from->data + (size_t)y * from->line, p->raw + (size_t)y * p->raw_size.w, p->raw_size.w);
}

/* Only the rows that are in the picture, and two more on each side for their neighbours */
void picture_unpack(struct picture *p, const uint8_t *packed, int line)
{
	int first = clamp(p->used.y - 2, 0, p->raw_size.h), last = clamp(p->used.y + p->used.h + 2, 0, p->raw_size.h);
	struct packed from = { packed, line, first };

	all_rows(p, last - first, unpack_rows, &from);
}

bool picture_raw_size(struct picture *p, struct size raw)
{
	free(p->raw);
	p->raw_size = raw;
	p->size = (struct size){ 0 };
	p->raw = calloc((size_t)raw.w * raw.h, sizeof(*p->raw));
	return p->raw;
}

/* --- which raw pixel goes where --- */

/* COUNT pixels of the picture taken evenly from LENGTH raw pixels at START, never one at the edge: it would miss a neighbour */
static void lay(struct step *to, int count, int start, int length, int most, bool backwards)
{
	for (int i = 0; i < count; i++) {
		long long n = backwards ? count - 1 - i : i;
		int at = clamp(start + (int)((2 * n + 1) * length / (2 * count)), 1, most - 2);

		to[i] = (struct step){ .at = at, .odd = at & 1 };
	}
}

bool picture_size(struct picture *p, struct size size, int degrees, bool mirror)
{
	int quarter = degrees / 90 & 3;
	bool turned = quarter & 1;
	struct step *across, *down;	/* the raw frame's directions */
	int pixels = size.w * size.h;
	double shape = turned ? (double)size.h / size.w : (double)size.w / size.h;

	free(p->column), free(p->row), free(p->light), free(p->before);
	p->column = calloc(size.w, sizeof(*p->column));
	p->row = calloc(size.h, sizeof(*p->row));
	p->light = malloc(pixels);
	p->before = malloc(pixels * 2);
	p->have_before = false;
	if (!p->column || !p->row || !p->light || !p->before)
		return false;
	p->size = size;

	/* the largest part of the raw frame with the picture's shape, from its middle */
	p->used.w = clamp((int)(p->raw_size.h * shape + 0.5), 1, p->raw_size.w);
	p->used.h = clamp((int)(p->raw_size.w / shape + 0.5), 1, p->raw_size.h);
	p->used.x = (p->raw_size.w - p->used.w) / 2;
	p->used.y = (p->raw_size.h - p->used.h) / 2;

	across = turned ? p->row : p->column;
	down = turned ? p->column : p->row;
	lay(across, turned ? size.h : size.w, p->used.x, p->used.w, p->raw_size.w, turned ? quarter == 3 : (quarter == 2) != mirror);
	lay(down, turned ? size.w : size.h, p->used.y, p->used.h, p->raw_size.h, turned ? (quarter == 1) != mirror : quarter == 2);
	for (int i = 0; i < (turned ? size.w : size.h); i++) {
		down[i].red = down[i].odd != p->filter.red_first;
		down[i].at *= p->raw_size.w;
	}
	return true;
}

/* --- brightness --- */

/*
 * From light (1 = as bright as the sensor can tell from too bright, at gain 1) to what a screen shows. WHITE is the light that becomes
 * white: everything below keeps some difference instead of being cut off (Reinhard's extended curve). Then sRGB, then a little contrast.
 */
static double tone(double light, double white)
{
	double v = clampd(light, 0, white);

	v = fmin(v * (1 + v / fmax(white * white, 1)) / (1 + v), 1);
	v = v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055;
	return clampd(v + 0.24 * v * (1 - v) * (2 * v - 1), 0, 1);
}

#define EXPOSE 1.18

void picture_tone(struct picture *p, int black, const double white[3], double gain)
{
	/* One white for all three colours, that of the colour that is full first (green). With one for each, white balance would bend each
	 * curve differently, and everything bright and grey would come out green. */
	double full = EXPOSE * gain * fmin(white[RED], fmin(white[GREEN], white[BLUE]));

	for (int c = RED; c <= BLUE; c++)
		for (int v = 0; v < LEVELS; v++) {
			double light = (double)(v > black ? v - black : 0) / (BRIGHTEST - black);

			p->tone[c][v] = (uint8_t)(tone(EXPOSE * gain * white[c] * light, full) * 255 + 0.5);
		}
}

/* --- the picture --- */

/*
 * Two pixels of the picture at a time, as YUYV wants them. The two colours a raw pixel has no filter for come from its neighbours:
 *
 *   on a green pixel       the other colour of its row from left and right, that of the other rows from above and below
 *   on a red or blue one   green from all four sides, the third colour from the four corners
 */
FAST static void colour_rows(struct picture *p, void *data, int first, int last)
{
	const int w = p->raw_size.w, width = p->size.w;
	const uint8_t *red = p->tone[RED], *green = p->tone[GREEN], *blue = p->tone[BLUE];

	for (int y = first; y < last; y++) {
		const struct step row = p->row[y];
		uint8_t *out = (uint8_t *)data + (size_t)y * width * 2, *light = p->light + (size_t)y * width;

		for (int x = 0; x + 1 < width; x += 2, out += 4) {
			int r[2], g[2], b[2], bright[2], u, v, colour;

			for (int i = 0; i < 2; i++) {
				const struct step column = p->column[x + i];
				const uint16_t *here = p->raw + row.at + column.at;
				bool on_green = (column.odd ^ row.odd) != p->filter.green_first;
				int sides = here[-1] + here[1], ends = here[-w] + here[w];
				int corners = here[-w - 1] + here[-w + 1] + here[w - 1] + here[w + 1];
				int in_row = on_green ? (sides + 1) >> 1 : *here;		/* the colour of this row */
				int other = on_green ? (ends + 1) >> 1 : (corners + 2) >> 2;	/* that of the rows next to it */
				bool red_row = column.red | row.red;

				g[i] = green[on_green ? *here : (sides + ends + 2) >> 2];
				r[i] = red[red_row ? in_row : other];
				b[i] = blue[red_row ? other : in_row];
				bright[i] = (77 * r[i] + 150 * g[i] + 29 * b[i] + 128) >> 8;
			}
			r[0] += r[1], g[0] += g[1], b[0] += b[1];
			u = (128 * b[0] - 43 * r[0] - 85 * g[0]) >> 9;
			v = (128 * r[0] - 107 * g[0] - 21 * b[0]) >> 9;
			/* less colour where it is dark: there it is mostly noise */
			colour = (bright[0] + bright[1]) >> 1;
			colour = colour < 48 ? p->saturation * colour / 48 : p->saturation;
			out[0] = light[x] = bright[0];
			out[1] = clamp(128 + (u * colour >> 8), 0, 255);
			out[2] = light[x + 1] = bright[1];
			out[3] = clamp(128 + (v * colour >> 8), 0, 255);
		}
	}
}

/* Raise the difference between a pixel and its four neighbours */
FAST static void sharpen_rows(struct picture *p, void *data, int first, int last)
{
	const int width = p->size.w, amount = p->sharpness;

	for (int y = first > 1 ? first : 1; y < last && y < p->size.h - 1; y++) {
		const uint8_t *light = p->light + (size_t)y * width;
		uint8_t *out = (uint8_t *)data + (size_t)y * width * 2;

		for (int x = 1; x < width - 1; x++) {
			int around = light[x - 1] + light[x + 1] + light[x - width] + light[x + width];

			out[2 * x] = clamp(light[x] + ((4 * light[x] - around) * amount >> 10), 0, 255);
		}
	}
}

/* What hardly changed since the last picture is noise, what changed a lot has moved: follow[] knows how much is which. */
static void calm_rows(struct picture *p, void *data, int first, int last)
{
	const size_t line = (size_t)p->size.w * 2;
	uint8_t *now = (uint8_t *)data + first * line, *before = p->before + first * line;

	for (size_t i = 0; i < (last - first) * line; i++)
		now[i] = before[i] = now[i] + p->follow[before[i] - now[i] + 255];
}

/* STRENGTH: 0 (off) to 256 (a still picture never changes); from a difference of LIMIT on nothing is changed */
void picture_noise(struct picture *p, int strength, int limit)
{
	for (int d = -255; d <= 255; d++) {
		int share = abs(d) < limit ? strength * (limit - abs(d)) / limit : 0;

		p->follow[d + 255] = d * share >> 8;
	}
}

void picture_make(struct picture *p, uint8_t *yuyv)
{
	all_rows(p, p->size.h, colour_rows, yuyv);
	if (p->sharpness > 0)
		all_rows(p, p->size.h, sharpen_rows, yuyv);
	if (p->have_before)
		all_rows(p, p->size.h, calm_rows, yuyv);
	else
		memcpy(p->before, yuyv, (size_t)p->size.w * p->size.h * 2);
	p->have_before = true;
}

void picture_free(struct picture *p)
{
	free(p->raw), free(p->column), free(p->row), free(p->light), free(p->before);
	memset(p, 0, sizeof(*p));
}

/* --- measuring --- */

/* About 70 x 70 places, four pixels at each: one red, one blue, two green */
void picture_measure(const struct picture *p, int black, struct measure *m)
{
	const int w = p->raw_size.w, stride = clamp(p->used.w / 96, 2, 1 << 20) & ~1;
	const double middle_x = p->used.x + p->used.w / 2.0, middle_y = p->used.y + p->used.h / 2.0;
	double colour[3] = { 0 }, weights = 0, sum = 0, squares = 0, change = 0, change_of = 0;
	long places = 0, bright = 0;
	int lowest = BRIGHTEST;

	for (int y = (p->used.y + p->used.h / 8) & ~1; y < p->used.y + p->used.h * 7 / 8 - 1; y += stride)
		for (int x = (p->used.x + p->used.w / 8) & ~1; x < p->used.x + p->used.w * 7 / 8 - 3; x += stride) {
			const uint16_t *at = p->raw + (size_t)y * w + x;
			const int four[4] = { at[0], at[1], at[w], at[w + 1] };
			double away_x = fabs(x - middle_x) * 2 / p->used.w, away_y = fabs(y - middle_y) * 2 / p->used.h;
			double weight = 1 + 2 * fmax(0, 1 - away_x * away_x - away_y * away_y);
			bool too_bright = false;

			for (int i = 0; i < 4; i++) {
				bool green = (i == 0 || i == 3) == p->filter.green_first;
				enum colour c = green ? GREEN : (i < 2) == p->filter.red_first ? RED : BLUE;

				colour[c] += weight * (four[i] > black ? four[i] - black : 0) / (green ? 2 : 1);
				sum += four[i];
				squares += (double)four[i] * four[i];
				lowest = four[i] < lowest ? four[i] : lowest;
				too_bright |= four[i] > BRIGHTEST - 25;
			}
			weights += weight;
			bright += too_bright;
			places++;
			if (away_x < 0.5 && away_y < 0.5) {	/* focus on the middle: a green pixel and the next green ones */
				const uint16_t *green = at + !p->filter.green_first;

				change += abs(green[0] - green[2]) + abs(green[0] - green[2 * w]);
				change_of += green[0];
			}
		}
	*m = (struct measure){ 0 };
	if (!places)
		return;
	for (int c = RED; c <= BLUE; c++)
		m->mean[c] = colour[c] / weights;
	m->clipped = (double)bright / places;
	m->detail = change_of > 0 ? change / change_of : 0;
	m->raw_mean = sum / (4 * places);
	m->raw_spread = sqrt(fmax(0, squares / (4 * places) - m->raw_mean * m->raw_mean));
	m->raw_lowest = lowest;
}

/* --- for reports --- */

/* At half the size, each pixel the mean of four: small enough for a report */
bool save_ppm(const char *path, const uint8_t *yuyv, struct size size)
{
	const int line = size.w * 2;
	FILE *f = fopen(path, "wbe");

	if (!f)
		return false;
	fprintf(f, "P6\n%d %d\n255\n", size.w / 2, size.h / 2);
	for (int y = 0; y + 1 < size.h; y += 2)
		for (int x = 0; x + 1 < size.w; x += 2) {
			const uint8_t *a = yuyv + (size_t)y * line + x * 2, *b = a + line;
			int light = (a[0] + a[2] + b[0] + b[2] + 2) / 4, u = (a[1] + b[1] + 1) / 2 - 128, v = (a[3] + b[3] + 1) / 2 - 128;

			fputc(clamp(light + (359 * v >> 8), 0, 255), f);
			fputc(clamp(light - ((88 * u + 183 * v) >> 8), 0, 255), f);
			fputc(clamp(light + (454 * u >> 8), 0, 255), f);
		}
	return !fclose(f);
}
