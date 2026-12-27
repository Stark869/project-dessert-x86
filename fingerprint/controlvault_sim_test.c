/* SPDX-License-Identifier: Apache-2.0 */
/*
 * Host test of controlvault.h against a simulated Broadcom ControlVault 3 reader (0a5c:5843).
 *
 * The simulator is written from the protocol description, not from the driver: it has its own encryption, its own
 * copy of every parameter block, and it stops the test when the driver does what hangs a real reader: a command while
 * an answer is due, an unasked or missing answer to "tell me the time", a wrong read length, a USB reset, or
 * letting go of the device with a session open. known_answers() compares with numbers computed elsewhere.
 *
 * It says nothing about the parts of a real reader that nobody has described.
 *
 *   cc -std=gnu11 -O2 -Wall -Wextra -Werror -o controlvault_sim_test controlvault_sim_test.c -lcrypto && ./controlvault_sim_test
 */
#define _GNU_SOURCE
#pragma GCC diagnostic ignored "-Wdeprecated-declarations"
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include <openssl/bn.h>
#include <openssl/ec.h>
#include <openssl/ecdh.h>
#include <openssl/evp.h>
#include <openssl/hmac.h>
#include <openssl/sha.h>

static char last_log[8192];
static void sim_log(const char *format, ...)
{
	size_t at = strlen(last_log);
	va_list ap;

	if (at > sizeof(last_log) - 300)
		at = 0;
	va_start(ap, format);
	vsnprintf(last_log + at, sizeof(last_log) - at, format, ap);
	va_end(ap);
	strcat(last_log, "\n");
}
static const char *where = "start";
#define CHECK(c) do { if (!(c)) { printf("FAIL %s, line %d: %s\n--- log\n%s", where, __LINE__, #c, last_log); exit(1); } } while (0)

static long long sim_slept;
static void fill_random(void *p, size_t n) { for (uint8_t *b = p; n--; b++) *b = (uint8_t)(rand() >> 7); }
static int sim_open(const char *path, int flags, ...);
static int sim_close(int fd);
static long sim_read(int fd, void *buf, size_t n);
static int sim_ioctl(int fd, int request, ...);
static int sim_poll(struct pollfd *p, unsigned int n, int ms);
static int sim_usleep(unsigned int us);
static int sim_rename(const char *from, const char *to);
#define GOODIX_LOGI(...) sim_log(__VA_ARGS__)
#define GOODIX_LOGW(...) sim_log(__VA_ARGS__)
#define GOODIX_LOGE(...) sim_log(__VA_ARGS__)
#define FP_LOGI(...) sim_log(__VA_ARGS__)
#define FP_LOGW(...) sim_log(__VA_ARGS__)
#define GOODIX_SLEPT_NS() sim_slept
#define CV_RECORD "controlvault.test-record"
#define arc4random_buf fill_random
#define open sim_open
#define close sim_close
#define read sim_read
#define ioctl sim_ioctl
#define poll sim_poll
#define usleep sim_usleep
#define rename sim_rename
#include "controlvault.h"
#include "dessert_fp_policy.h"
#undef open
#undef close
#undef read
#undef ioctl
#undef poll
#undef usleep
#undef rename

/* ---- the simulated reader ---- */
#define USB_FD 1000
#define NODE "/dev/bus/usb/003/005"
#define COMPLETE 12

enum forge { HONEST, OTHER_HANDLE, VERDICT_TWO, UNSEALED, TOO_SHORT, OTHER_KEY, HANDLE_ONLY };

static struct {
	bool plugged, claimed, opened;
	struct { uint32_t handle; int finger; } t[32];
	int nt;
	uint32_t next_handle, next_session;
	/* the session */
	bool live, ready;
	uint32_t session, counter;
	uint8_t key[16], device_nonce[20];
	EC_KEY *ec;
	bool armed, have_image;
	int image, touches;
	uint8_t sample[20], enrollment[20], spare[20];
	bool enrolling, complete;
	int good, enroll_finger;
	/* USB */
	struct { uint8_t b[8]; int n; } events[64];
	int nev;
	uint8_t answer[1024];
	int answer_len;			/* announced, to be read */
	bool owes;			/* a command has not been answered yet */
	bool asked_time;
	struct cv_usb_urb *urb;
	bool discarded;
	uint32_t clock;
	int clocks, commands[256], idle, claims, controls;
	/* what the test wants */
	int finger, bad_samples;	/* who touches; the next touches that are unreadable */
	int cancel_after, sleep_after, unplug_after;	/* idle moments until ... */
	int clock_before[256];		/* ask for the time before the next n answers to a command */
	bool clock_waiting;		/* and while waiting for a finger */
	int notices;			/* the next n waits for a finger begin with this short notice */
	uint32_t notice[2];
	uint32_t finger_extra;		/* second word of "finger read" */
	bool status_set[256];
	uint32_t status[256];		/* the next answer to this command */
	bool no_lists, silent_hello, never_complete, save_fails, dead;
	bool full_at_ten;
	enum forge forge;
	int expect_open_session;	/* an unplugged or dead reader cannot be closed */
} m;
static struct goodix dev;

static void event(uint32_t a, uint32_t b)
{
	CHECK(m.nev < 64);
	cv_put32(m.events[m.nev].b, a);
	cv_put32(m.events[m.nev].b + 4, b);
	m.events[m.nev++].n = 8;
}

static void ask_time(void) { CHECK(!m.asked_time); m.asked_time = true; event(5, 0); }

static void new_id(uint8_t id[20]) { fill_random(id, 20); }

static uint32_t rd(const uint8_t *p) { uint32_t v; memcpy(&v, p, 4); return v; }

/* an answer; sealed when `sealed`, under `key` */
static void reply_with(unsigned cmd, uint32_t status, const void *params, int len, bool sealed, const uint8_t *key)
{
	uint8_t *a = m.answer;
	int total = 44 + len, x = 0, y = 0;

	memset(a, 0, sizeof(m.answer));
	if (sealed && len) {
		uint8_t text[256] = {0};
		EVP_CIPHER_CTX *c = EVP_CIPHER_CTX_new();

		memcpy(text, params, (size_t)len);
		fill_random(text + len, 32);	/* where its own token stands */
		fill_random(a + 24, 16);
		len += 32;
		EVP_EncryptInit_ex(c, EVP_aes_128_cbc(), NULL, key, a + 24);
		EVP_EncryptUpdate(c, a + 44, &x, text, len);
		EVP_EncryptFinal_ex(c, a + 44 + x, &y);
		EVP_CIPHER_CTX_free(c);
		total = 44 + x + y;
	} else if (len) {
		memcpy(a + 44, params, (size_t)len);
	}
	cv_put32(a, 1);
	cv_put32(a + 4, (uint32_t)total);
	a[8] = (uint8_t)cmd;
	a[11] = sealed ? 3 : 0;
	cv_put32(a + 12, 2);
	cv_put32(a + 16, m.session);
	cv_put32(a + 20, status);
	m.answer_len = total;
	if (m.clock_before[cmd] > 0) {
		m.clock_before[cmd]--;
		ask_time();		/* the announcement comes once the time is told */
	} else {
		event(status, (uint32_t)total);
	}
}
static void reply(unsigned cmd, uint32_t status, const void *params, int len, bool sealed)
{
	if (m.status_set[cmd] && status == 0) {
		m.status_set[cmd] = false;
		status = m.status[cmd];
		len = 0;
	}
	reply_with(cmd, status, params, len, sealed, m.key);
}

static void on_hello(const uint8_t *p, int len)
{
	uint8_t out[152];
	BIGNUM *x = BN_new(), *y = BN_new();

	CHECK(len == 24 && rd(p + 20) == 1);
	CHECK(!m.live);		/* one session at a time here: an earlier one must have been closed */
	fill_random(out, sizeof(out));
	EC_KEY_free(m.ec);
	m.ec = EC_KEY_new_by_curve_name(NID_X9_62_prime256v1);
	EC_KEY_generate_key(m.ec);
	EC_POINT_get_affine_coordinates_GFp(EC_KEY_get0_group(m.ec), EC_KEY_get0_public_key(m.ec), x, y, NULL);
	BN_bn2binpad(x, out, 32);
	BN_bn2binpad(y, out + 32, 32);
	BN_free(x);
	BN_free(y);
	if (m.forge == OTHER_KEY)
		out[63] ^= 1;		/* not a point of the curve */
	memcpy(m.device_nonce, out + 128, 20);
	m.session = m.next_session++;
	m.live = true;
	m.ready = false;
	m.counter = 0;
	reply(0x23, 0, out, sizeof(out), false);
}

static void on_hello_key(const uint8_t *p, int len)
{
	const EC_GROUP *g = EC_KEY_get0_group(m.ec);
	EC_POINT *point = EC_POINT_new(g);
	BIGNUM *x = BN_bin2bn(p + 20, 32, NULL), *y = BN_bin2bn(p + 52, 32, NULL);
	uint8_t z[32], in[60], d[20];

	CHECK(len == 84);
	CHECK(EC_POINT_set_affine_coordinates_GFp(g, point, x, y, NULL) == 1);
	CHECK(ECDH_compute_key(z, 32, point, m.ec, NULL) == 32);
	SHA1(z, 32, in);
	memcpy(in + 20, m.device_nonce, 20);
	memcpy(in + 40, p, 20);
	SHA1(in, 60, d);
	memcpy(m.key, d, 16);
	EC_POINT_free(point);
	BN_free(x);
	BN_free(y);
	reply(0x24, 0, NULL, 0, false);
}

/* parameters as the descriptions print them; S = the session handle, * = anything */
static void expect(const uint8_t *p, int len, int n, const int64_t *words)
{
	CHECK(len == n * 4);
	for (int i = 0; i < n; i++)
		CHECK(words[i] == -1 || rd(p + 4 * i) == (words[i] == -2 ? m.session : (uint32_t)words[i]));
}
#define S -2
#define ANY -1
#define EXPECT(...) do { const int64_t w_[] = { __VA_ARGS__ }; expect(p, len, (int)(sizeof(w_) / 8), w_); } while (0)

static void on_match(const uint8_t *p, int len)
{
	int n = (len - 56) / 4;
	uint32_t out[6] = { 0, 4, 0, 0, 4, 0 };
	bool known = true;
	uint8_t other[16] = {9};

	CHECK(len >= 60 && len == 56 + 4 * n);
	{
		const uint8_t *q = p;
		const int64_t w[] = { 0, 4, S, 0, 4, 0x48, 0, 4, 0x53e2, 0, 4, 0, 2, 4 * n };

		expect(q, 56, 14, w);
	}
	CHECK(m.have_image);
	if (n > 1 && m.no_lists) {
		reply(0x2f, 0x59, NULL, 0, true);
		return;
	}
	for (int i = 0; i < n; i++) {
		uint32_t h = rd(p + 56 + 4 * i);
		int k;

		for (k = 0; k < m.nt && m.t[k].handle != h; k++)
			;
		if (k == m.nt)
			known = false;
		else if (m.t[k].finger == m.image)
			out[2] = 1, out[5] = h;
	}
	if (!known) {
		reply(0x2f, 0x59, NULL, 0, true);
		return;
	}
	switch (m.forge) {
	case OTHER_HANDLE: out[2] = 1; out[5] = 0x00abcdef; break;
	case VERDICT_TWO: out[2] = 2; out[5] = rd(p + 56); break;
	case HANDLE_ONLY: out[2] = 0; out[5] = rd(p + 56); break;
	case UNSEALED: out[2] = 1; out[5] = rd(p + 56); reply(0x2f, 0, out, 24, false); return;
	case TOO_SHORT: reply(0x2f, 0, NULL, 0, true); return;
	case OTHER_KEY: out[2] = 1; out[5] = rd(p + 56); reply_with(0x2f, 0, out, 24, true, other); return;
	default: break;
	}
	reply(0x2f, 0, out, 24, true);
}

static void on_add(const uint8_t *p, int len)
{
	uint8_t out[28] = {0, 0, 0, 0, 20};

	EXPECT(0, 4, S, 0, 20, ANY, ANY, ANY, ANY, ANY, 2, 0);
	CHECK(m.enrolling && m.have_image && !m.complete);
	CHECK(memcmp(p + 20, m.sample, 20) == 0);
	m.have_image = false;
	if (m.bad_samples > 0) {
		reply(0x6c, m.bad_samples-- % 2 ? 0xa4 : 0x89, NULL, 0, true);
		return;
	}
	if (m.full_at_ten && m.good == 10) {
		reply(0x6c, 0x8c, NULL, 0, true);
		return;
	}
	m.good++;
	m.enroll_finger = m.image;
	memcpy(out + 8, m.sample, 20);
	memcpy(m.spare, m.sample, 20);
	if (m.good == COMPLETE && !m.never_complete) {
		m.complete = true;
		new_id(m.enrollment);
		memcpy(out + 8, m.enrollment, 20);
	}
	reply_with(0x6c, m.good % 3 ? 0 : 0x8f, out, 28, true, m.key);
}

static void on_commit(const uint8_t *p, int len)
{
	uint32_t out[5] = { 3, 0, 0, 4, 0 };

	EXPECT(0, 4, S, 0, 20, ANY, ANY, ANY, ANY, ANY, 2, 0, 2, 0, 3, 0);
	CHECK(m.enrolling);
	m.enrolling = false;
	if (memcmp(p + 20, m.complete ? m.enrollment : m.spare, 20) != 0) {
		reply(0x6e, 0x8e, NULL, 0, true);
		return;
	}
	if (!m.status_set[0x6e]) {
		m.t[m.nt].handle = out[4] = m.next_handle++;
		m.t[m.nt++].finger = m.enroll_finger;
	}
	reply(0x6e, 0, out, 20, true);
}

static void on_delete(const uint8_t *p, int len)
{
	EXPECT(0, 4, S, 0, 4, ANY, 2, 0);
	if (m.status_set[0x0a]) {
		reply(0x0a, 0, NULL, 0, true);
		return;
	}
	for (int i = 0; i < m.nt; i++)
		if (m.t[i].handle == rd(p + 20)) {
			m.t[i] = m.t[--m.nt];
			reply(0x0a, 0, NULL, 0, true);
			return;
		}
	reply(0x0a, 0x1b, NULL, 0, true);
}

static void on_command(const uint8_t *f, int total)
{
	static const struct { uint8_t cmd, attr, how; bool session; } known[] = {
		{0x23, 0x41, 0, 0}, {0x24, 0x01, 0, 1}, {0x02, 0x45, 2, 1}, {0x8a, 0x44, 0, 0}, {0x6d, 0x45, 2, 1},
		{0x66, 0x47, 2, 1}, {0x6c, 0x45, 2, 1}, {0x6e, 0x45, 2, 1}, {0x2f, 0x47, 2, 1}, {0x0a, 0x47, 2, 1},
		{0x68, 0x44, 0, 0}, {0x04, 0x40, 4, 0},
	};
	uint8_t text[512];
	const uint8_t *p = f + 44;
	unsigned cmd = f[8];
	int len = (int)rd(f + 40), k;

	CHECK(!m.owes && !m.answer_len && !m.asked_time);	/* one thing at a time */
	CHECK(total >= 44 && rd(f) == 1 && rd(f + 4) == (uint32_t)total && f[9] == 0 && rd(f + 12) == 2 && rd(f + 20) == 0);
	for (k = 0; k < 12 && known[k].cmd != cmd; k++)
		;
	CHECK(k < 12);
	CHECK(f[10] == known[k].attr && f[11] == known[k].how);
	CHECK(rd(f + 16) == (known[k].session ? m.session : 0));
	m.commands[cmd]++;
	m.owes = true;
	if (cmd == 0x23 && m.silent_hello)
		return;
	if (known[k].how == 2) {
		uint8_t mackey[32], said[64], token[32];
		static const char seed[23] = "CV secure session blob";
		EVP_CIPHER_CTX *c = EVP_CIPHER_CTX_new();
		int a = 0, b = 0;
		unsigned n = 32;
		uint8_t *all = malloc(1024);

		CHECK(m.live && (total - 44) % 16 == 0);
		EVP_DecryptInit_ex(c, EVP_aes_128_cbc(), NULL, m.key, f + 24);
		CHECK(EVP_DecryptUpdate(c, text, &a, f + 44, total - 44) == 1);
		CHECK(EVP_DecryptFinal_ex(c, text + a, &b) == 1);
		EVP_CIPHER_CTX_free(c);
		CHECK(a + b == ((len + 32 + 15) & ~15));
		SHA256((const uint8_t *)seed, 23, mackey);
		memcpy(all, f, 44);
		memcpy(all + 44, text, (size_t)len);
		cv_put32(all + 44 + len, m.counter);
		HMAC(EVP_sha256(), mackey, 32, all, (size_t)len + 48, token, &n);
		free(all);
		memcpy(said, text + len, 32);
		CHECK(memcmp(said, token, 32) == 0);
		for (int i = len + 32; i < a + b; i++)
			CHECK(text[i] == 0);
		m.counter++;
		p = text;
		CHECK(cmd == 0x02 || m.ready);
	} else {
		CHECK(total == 44 + len);
	}
	switch (cmd) {
	case 0x23: on_hello(p, len); break;
	case 0x24: on_hello_key(p, len); break;
	case 0x02:
		EXPECT(0, 4, 0x4f, 1, 0, 1, 0, 1, 0);
		m.ready = true;
		reply(cmd, 0, NULL, 0, true);
		break;
	case 0x66:
		EXPECT(0, 4, S, 0, 4, 1, 0, 4, 0x23);
		if (m.armed) {
			reply(cmd, 0x85, NULL, 0, true);
			break;
		}
		if (m.status_set[0x66]) {
			reply(cmd, 0, NULL, 0, true);
			break;
		}
		m.armed = true;
		m.have_image = false;
		new_id(m.sample);
		{
			/* something undocumented first: the id has to be found */
			uint8_t out[36] = {7, 0, 0, 0, 1, 1, 1, 1, 0, 0, 0, 0, 20};

			memcpy(out + 16, m.sample, 20);
			reply(cmd, 0, out, 36, true);
		}
		break;
	case 0x6d:
		EXPECT(0, 4, S);
		m.enrolling = false;
		reply(cmd, 0x24, NULL, 0, true);	/* nothing to discard */
		break;
	case 0x8a:
		EXPECT(0, 4, 0);
		m.enrolling = true;
		m.complete = false;
		m.good = 0;
		reply(cmd, 0, NULL, 0, false);
		break;
	case 0x6c: on_add(p, len); break;
	case 0x6e: on_commit(p, len); break;
	case 0x2f: on_match(p, len); break;
	case 0x0a: on_delete(p, len); break;
	case 0x68:
		EXPECT(0, 4, S);
		m.armed = false;
		reply(cmd, 0, NULL, 0, false);
		break;
	case 0x04:
		EXPECT(0, 4, S);
		CHECK(!m.armed);
		m.live = m.ready = false;
		reply(cmd, 0, NULL, 0, false);
		break;
	}
}

static int fail_with(int e) { errno = e; return -1; }

static int sim_ioctl(int fd, int request, ...)
{
	va_list ap;
	void *arg;

	va_start(ap, request);
	arg = va_arg(ap, void *);
	va_end(ap);
	CHECK(fd == USB_FD && m.opened);
	CHECK((unsigned)request != 0x5514);	/* never a reset */
	if (!m.plugged)
		return fail_with(ENODEV);
	switch ((unsigned)request) {
	case 0x8004550f:
		CHECK(*(unsigned *)arg == 0 && !m.claimed);
		m.claimed = true;
		m.claims++;
		return 0;
	case 0x80045510:
		CHECK(m.claimed && !m.urb);
		m.claimed = false;
		return 0;
	case 0xc0185500: {
		struct cv_usb_control *c = arg;

		m.controls++;
		if (c->type == 0xc0) {		/* the waking request, refused */
			m.silent_hello = m.dead;
			m.owes = false;
			return fail_with(EPIPE);
		}
		CHECK(c->type == 0x40 && c->request == 0x0d && c->length == 0 && c->timeout >= 500);
		CHECK(m.asked_time);
		m.asked_time = false;
		m.clock = c->value | (uint32_t)c->index << 16;
		m.clocks++;
		if (m.answer_len && m.clock_before[m.answer[8]] > 0) {
			m.clock_before[m.answer[8]]--;
			ask_time();
		} else if (m.answer_len) {	/* now the answer it held back */
			event(rd(m.answer + 20), (uint32_t)m.answer_len);
		}
		return 0;
	}
	case 0xc0185502: {
		struct cv_usb_bulk *b = arg;
		int n;

		CHECK(m.claimed && b->timeout >= 1000);
		if (b->ep == 0x01) {
			on_command(b->data, (int)b->len);
			return (int)b->len;
		}
		CHECK(b->ep == 0x81);
		CHECK(m.answer_len && (int)b->len == m.answer_len);	/* exactly what was announced */
		n = m.answer_len;
		memcpy(b->data, m.answer, (size_t)n);
		m.answer_len = 0;
		m.owes = false;
		return n;
	}
	case 0x8038550a:
		CHECK(!m.urb && m.claimed);
		m.urb = arg;
		CHECK(m.urb->type == 1 && m.urb->endpoint == 0x85 && m.urb->buffer_length >= 8 && sizeof(*m.urb) == 56);
		m.discarded = false;
		return 0;
	case 0x550b:
		CHECK(arg == m.urb);
		m.discarded = true;
		return 0;
	case 0x4008550d:
		CHECK(m.urb);
		if (m.nev) {
			m.urb->status = 0;
			m.urb->actual_length = m.events[0].n;
			memcpy(m.urb->buffer, m.events[0].b, 8);
			memmove(m.events, m.events + 1, sizeof(m.events[0]) * (size_t)--m.nev);
		} else if (m.discarded) {
			m.urb->status = -ENOENT;
			m.urb->actual_length = 0;
		} else {
			return fail_with(EAGAIN);
		}
		*(struct cv_usb_urb **)arg = m.urb;
		m.urb = NULL;
		return 0;
	}
	CHECK(!"an ioctl nobody expected");
	return -1;
}

/* nothing to do: time passes, and people do things */
static int sim_poll(struct pollfd *p, unsigned int n, int ms)
{
	CHECK(n == 1 && p->fd == USB_FD && ms > 0);
	p->revents = 0;
	CHECK(++m.idle < 2000);
	if (m.nev) {
		p->revents = POLLOUT;
		return 1;
	}
	if (m.unplug_after && --m.unplug_after == 0) {
		m.plugged = false;
		m.live = false;
		m.urb = NULL;
		p->revents = POLLERR | POLLHUP;
		return 1;
	}
	if (m.cancel_after && --m.cancel_after == 0)
		goodix_request_cancel(&dev);
	if (m.sleep_after && --m.sleep_after == 0)
		sim_slept += 5000000000LL;
	if (m.armed && !m.owes && !m.asked_time) {
		if (m.clock_waiting) {
			m.clock_waiting = false;
			ask_time();
		} else if (m.notices) {
			m.notices--;
			event(m.notice[0], m.notice[1]);
		} else if (m.finger) {
			m.armed = false;
			m.have_image = true;
			m.image = m.finger;
			m.touches++;
			event(3, m.finger_extra);
		}
	}
	return 0;
}

static int sim_usleep(unsigned int us) { (void)us; return 0; }
static int sim_open(const char *path, int flags, ...)
{
	if (strncmp(path, "/dev/bus/usb/", 13) == 0) {
		if (strcmp(path, NODE) != 0 || !m.plugged)
			return fail_with(ENOENT);
		m.opened = true;
		return USB_FD;
	}
	if (m.save_fails && (flags & O_WRONLY))
		return fail_with(ENOSPC);
	return open(path, flags, 0600);
}
static int sim_close(int fd)
{
	if (fd != USB_FD)
		return close(fd);
	CHECK(!m.live || m.expect_open_session);
	m.opened = m.claimed = false;
	return 0;
}
static long sim_read(int fd, void *buf, size_t n)
{
	static const uint8_t d[18] = { 18, 1, 0, 2, 0, 0, 0, 64, 0x5c, 0x0a, 0x43, 0x58, 0x02, 0x01, 1, 2, 3, 1 };

	if (fd != USB_FD)
		return read(fd, buf, n);
	CHECK(n == 18);
	memcpy(buf, d, 18);
	return 18;
}
static int sim_rename(const char *from, const char *to) { return rename(from, to); }

/* ---- tests ---- */
static struct { int capture, retry, progress, last; } got;
static void on_event(void *ctx, int kind, int value)
{
	(void)ctx;
	if (kind == GOODIX_EV_CAPTURE) got.capture++;
	if (kind == GOODIX_EV_RETRY) got.retry++;
	if (kind == GOODIX_EV_PROGRESS) { got.progress++; got.last = value; }
}
static const struct goodix_ev ev = { on_event, NULL };
static struct goodix_template dup_;
static char who[GOODIX_MAX_UID + 1];
static int code;

static void fresh(const char *name)
{
	EC_KEY_free(m.ec);
	memset(&m, 0, sizeof(m));
	memset(&got, 0, sizeof(got));
	m.plugged = true;
	m.next_handle = 0x00f2361f;
	m.next_session = 0x51000001;
	sim_slept = 0;
	code = 0;
	last_log[0] = 0;
	unlink(CV_RECORD);
	unlink(CV_RECORD ".tmp");
	goodix_init(&dev);
	where = name;
	printf("  %s\n", name);
}
static void done(void)
{
	goodix_close(&dev);
	CHECK(dev.fd < 0 && !m.opened && !m.claimed && !m.urb);
	if (m.plugged && !m.expect_open_session)
		CHECK(!m.live && !m.armed && !m.asked_time && !m.owes);
}
static void put(const char *uid, int finger)
{
	CHECK(goodix_open(&dev) == 0);
	m.finger = finger;
	CHECK(goodix_enroll(&dev, uid, &ev, &code, &dup_) == GOODIX_OK);
}
static int touch(int finger, const char *const *uids, int n)
{
	int r = goodix_open(&dev);

	CHECK(r == 0);
	m.finger = finger;
	code = 0;
	return goodix_identify(&dev, uids, n, &ev, who, &code);
}

#define A "DSRT-0123abcd-u10-00000001"
#define B "DSRT-0123abcd-u10-00000002"
#define C "DSRT-0123abcd-u10-00000003"
static const char *const all[] = { A, B, C };

static void hex(const char *s, uint8_t *out) { for (; *s; s += 2) { unsigned v; sscanf(s, "%2x", &v); *out++ = (uint8_t)v; } }

/* Numbers computed by others: cv3-tod's vectors for the first encrypted command (made with OpenSSL's tools), RFC 5903's
 * key pair for the exchange, and a date packed by cv3-tod. */
static void known_answers(void)
{
	uint8_t key[16], iv[16], f[44], text[80] = {0}, want[96], have[96], token[32], z[20 + 40], d[20], point[64], priv[32];
	struct cv_params p = { .len = 0 };
	struct tm t = { .tm_year = 124, .tm_mon = 1, .tm_mday = 29, .tm_hour = 12, .tm_min = 34, .tm_sec = 56 };
	EC_KEY *mine = EC_KEY_new_by_curve_name(NID_X9_62_prime256v1);
	EC_POINT *pub = EC_POINT_new(EC_KEY_get0_group(mine));
	BIGNUM *k;
	uint8_t a[20], b[20], secret[32];

	fresh("known answers: encryption, key exchange, clock");
	for (int i = 0; i < 16; i++)
		key[i] = (uint8_t)i, iv[i] = (uint8_t)(0x10 + i);
	cv_add_u32(&p, 0x4f);
	cv_add(&p, 1, NULL, 0);
	cv_add(&p, 1, NULL, 0);
	cv_add(&p, 1, NULL, 0);
	CHECK(p.len == 36);
	cv_header(f, CV_OPEN, 0x45, CV_SEALED, 0x11223344, 44 + 96, p.len);
	memcpy(f + 24, iv, 16);
	hex("2bba408708a14eb1709d8a6fe3b4ce474f82d0b9ffb474b01fcb6335c3f67f9c", want);
	CHECK(cv_token(f, p.data, p.len, 1, token) && memcmp(token, want, 32) == 0);
	hex("60c6595f0b287635c09ddb82ae1970fd3289bca47dd7dea24102ecddcd12975c", want);
	CHECK(cv_token(f, p.data, p.len, 0, token) && memcmp(token, want, 32) == 0);
	memcpy(text, p.data, p.len);
	memcpy(text + p.len, token, 32);
	hex("b569af53382ede7d72e6f2a71c6c97cc7cff61487ebcf116752d5e68471dc24df1b78326250c0bf1a4160b201b8305d8"
	    "5b9611fbed1936d2f1ed83d367a829398246f803ed4940ce24dbe2e0902fccd5815e0354dee9b605e45002c99dbdf6ce", want);
	CHECK(cv_aes(key, iv, true, text, 80, have) == 96 && memcmp(have, want, 96) == 0);

	/* RFC 5903, 8.1: the initiator's private key, the responder's public key and the shared secret */
	hex("c88f01f510d9ac3f70a292daa2316de544e9aab8afe84049c62a9c57862d1433", priv);
	hex("d12dfb5289c8d4f81208b70270398c342296970a0bccb74c736fc7554494bf63"
	    "56fbf3ca366cc23e8157854c13c58d6aac23f046ada30f8353e74f33039872ab", point);
	hex("d6840f6b42f6edafd13116e0e12565202fef8e9ece7dce03812464d04b9442de", secret);
	k = BN_bin2bn(priv, 32, NULL);
	EC_KEY_set_private_key(mine, k);
	EC_POINT_mul(EC_KEY_get0_group(mine), pub, k, NULL, NULL, NULL);
	EC_KEY_set_public_key(mine, pub);
	for (int i = 0; i < 20; i++)
		a[i] = (uint8_t)i, b[i] = (uint8_t)(0x40 + i);
	SHA1(secret, 32, z);
	memcpy(z + 20, a, 20);
	memcpy(z + 40, b, 20);
	SHA1(z, 60, d);
	CHECK(cv_session_key(mine, point, a, b, key) && memcmp(key, d, 16) == 0);
	point[63] ^= 1;
	CHECK(!cv_session_key(mine, point, a, b, key));
	BN_free(k);
	EC_POINT_free(pub);
	EC_KEY_free(mine);

	CHECK(cv_clock_pack(&t) == 0xe226305d);
}

static void everyday(void)
{
	uint32_t h;

	fresh("enroll, unlock, wrong finger, restart, remove");
	put(A, 1);
	CHECK(m.good == COMPLETE && got.progress == COMPLETE && got.last == COMPLETE && got.capture == COMPLETE);
	CHECK(m.touches == COMPLETE);	/* not one touch more than it asked for */
	CHECK(strcmp(dev.fw_version, "1.02") == 0 && dev.pid == 0x5843);
	put(B, 2);
	done();
	goodix_init(&dev);		/* the program starts anew: only the file remembers */
	CHECK(touch(2, all, 3) == GOODIX_OK && strcmp(who, B) == 0);
	CHECK(touch(1, all, 3) == GOODIX_OK && strcmp(who, A) == 0);
	CHECK(touch(7, all, 3) == GOODIX_NOMATCH && who[0] == 0);
	CHECK(touch(1, all + 1, 2) == GOODIX_NOMATCH && who[0] == 0);	/* another user's finger is not offered */
	CHECK(goodix_template_listed(&dev, A, &code) == 1);
	h = m.t[0].handle;
	CHECK(goodix_delete(&dev, A, &code) == GOODIX_OK && m.nt == 1 && m.t[0].handle != h);
	CHECK(goodix_template_listed(&dev, A, &code) == 0);
	CHECK(goodix_delete(&dev, A, &code) == GOODIX_NORECORD);
	CHECK(touch(1, all, 1) == GOODIX_NORECORD && who[0] == 0);
	CHECK(touch(1, all, 3) == GOODIX_NOMATCH);
	CHECK(touch(2, all, 3) == GOODIX_OK && strcmp(who, B) == 0);
	done();
	CHECK(m.commands[0x23] == m.commands[0x04]);
}

static void bad_touches(void)
{
	fresh("unreadable touches do not count");
	m.bad_samples = 5;
	put(A, 1);
	CHECK(got.retry == 5 && got.progress == COMPLETE && got.capture == COMPLETE + 5);
	m.status_set[0x2f] = true;
	m.status[0x2f] = 0x89;
	CHECK(touch(1, all, 1) == GOODIX_RETRY);
	CHECK(touch(1, all, 1) == GOODIX_OK);
	done();

	fresh("nothing but unreadable touches ends");
	CHECK(goodix_open(&dev) == 0);
	m.finger = 1;
	m.bad_samples = 1000;
	CHECK(goodix_enroll(&dev, A, &ev, &code, &dup_) == GOODIX_FAILED && m.nt == 0);
	done();
}

static void the_time(void)
{
	static const uint8_t during[] = { 0x23, 0x24, 0x02, 0x66, 0x6d, 0x8a, 0x6c, 0x6e, 0x2f, 0x0a, 0x68, 0x04 };
	time_t now;
	struct tm t;

	fresh("it asks for the time in the middle of everything");
	for (size_t i = 0; i < sizeof(during); i++)
		m.clock_before[during[i]] = 2;
	m.clock_waiting = true;
	put(A, 1);
	m.clock_waiting = true;
	CHECK(touch(1, all, 1) == GOODIX_OK && strcmp(who, A) == 0);
	CHECK(goodix_delete(&dev, A, &code) == GOODIX_OK);
	done();
	CHECK(m.clocks >= 20);
	now = time(NULL);
	localtime_r(&now, &t);
	CHECK((m.clock & 31) == (uint32_t)t.tm_mday || t.tm_hour == 0);
	CHECK((m.clock >> 5 & 15) == (uint32_t)t.tm_mon + 1 || t.tm_mday == 1);
	CHECK((m.clock >> 9 & 63) == (uint32_t)t.tm_year - 100 || t.tm_yday == 0);

	fresh("asking for the time without end does not hold it forever");
	put(A, 1);
	m.clock_before[0x66] = 1000;
	m.expect_open_session = true;	/* it still owes an answer, so nothing more can be sent, not even the closing */
	CHECK(touch(1, all, 1) == -EPROTO && m.clocks == CV_MAX_EVENTS);
	CHECK(goodix_identify(&dev, all, 1, &ev, who, &code) == -EIO);
	done();
}

static void lies(void)
{
	static const struct { enum forge how; const char *name; int want; } t[] = {
		{ OTHER_HANDLE, "a match with a handle nobody asked about", GOODIX_NOMATCH },
		{ VERDICT_TWO, "a verdict that is neither yes nor no", GOODIX_NOMATCH },
		{ HANDLE_ONLY, "a handle without a yes", GOODIX_NOMATCH },
		{ UNSEALED, "a yes that is not encrypted", -EPROTO },
		{ TOO_SHORT, "an empty verdict", -EPROTO },
		{ OTHER_KEY, "a yes from another session", -EPROTO },
	};

	for (size_t i = 0; i < sizeof(t) / sizeof(t[0]); i++) {
		fresh(t[i].name);
		put(A, 1);
		CHECK(goodix_open(&dev) == 0);
		m.forge = t[i].how;
		CHECK(touch(9, all, 1) == t[i].want && who[0] == 0);
		m.forge = HONEST;
		done();
		CHECK(touch(1, all, 1) == GOODIX_OK);
		done();
	}
	fresh("a public key that is none");
	m.forge = OTHER_KEY;
	CHECK(goodix_open(&dev) == -EPROTO && dev.fd < 0 && !m.live && !m.opened);
}

static void stopping(void)
{
	fresh("cancel while waiting to unlock, then unlock");
	put(A, 1);
	m.finger = 0;
	m.cancel_after = 4;
	CHECK(touch(0, all, 1) == -ECANCELED);
	CHECK(goodix_settle(&dev) == 0 && !m.live && !m.armed && !goodix_cancel_requested(&dev));
	CHECK(touch(1, all, 1) == GOODIX_OK);
	m.finger = 0;
	m.cancel_after = 2;
	CHECK(touch(0, all, 1) == -ECANCELED);
	done();
	CHECK(!goodix_cancel_requested(&dev));

	fresh("cancel an enrollment half-way, then enroll");
	CHECK(goodix_open(&dev) == 0);
	m.finger = 1;
	m.cancel_after = 6;
	CHECK(goodix_enroll(&dev, A, &ev, &code, &dup_) == -ECANCELED && m.nt == 0 && got.progress > 0 && got.progress < COMPLETE);
	CHECK(goodix_settle(&dev) == 0);
	CHECK(goodix_template_listed(&dev, A, &code) == 0);
	put(A, 1);
	done();

	fresh("cancel during the pause after a wrong finger");
	put(A, 1);
	CHECK(touch(5, all, 1) == GOODIX_NOMATCH);
	goodix_request_cancel(&dev);
	CHECK(goodix_identify(&dev, all, 1, &ev, who, &code) == -ECANCELED);
	done();

	fresh("the laptop sleeps while it waits");
	put(A, 1);
	m.sleep_after = 3;
	CHECK(touch(0, all, 1) == GOODIX_SLEPT);
	CHECK(goodix_reopen_after_sleep(&dev) == 0);
	CHECK(touch(1, all, 1) == GOODIX_OK);
	done();

	fresh("it froze during the sleep: woken, one more try");
	put(A, 1);
	done();
	m.silent_hello = true;
	CHECK(goodix_open(&dev) == 0 && m.controls == 1 && m.commands[0x23] == 3);
	CHECK(touch(1, all, 1) == GOODIX_OK);
	done();

	fresh("it froze for good: given up, nothing left open");
	m.silent_hello = m.dead = true;
	CHECK(goodix_open(&dev) == -ETIMEDOUT && m.commands[0x23] == 2 && dev.fd < 0 && !m.opened);
	m.silent_hello = m.dead = m.owes = false;
	put(A, 1);
	done();

	fresh("unplugged while waiting, then back");
	put(A, 1);
	m.unplug_after = 3;
	CHECK(touch(0, all, 1) == -ENODEV);
	CHECK(goodix_identify(&dev, all, 1, &ev, who, &code) == -EIO);
	done();
	CHECK(goodix_open(&dev) == -ENODEV);
	m.plugged = true;
	m.opened = m.claimed = m.armed = false;
	CHECK(touch(1, all, 1) == GOODIX_OK);
	done();

	fresh("a capture left armed by someone else");
	put(A, 1);
	m.armed = true;
	CHECK(touch(1, all, 1) == GOODIX_OK && strcmp(who, A) == 0);
	done();
	CHECK(m.commands[0x23] == 2);

	fresh("a finger event left over from before");
	put(A, 1);
	done();
	event(3, 0);
	CHECK(touch(1, all, 1) == GOODIX_OK);
	done();
}

/* A Latitude 5420 sent a second word of 7 while it waited for a finger (report dessert86-3cda8f87) */
static void short_notices(void)
{
	fresh("a short notice while waiting for a finger is not an answer");
	m.notice[0] = 0x11;
	m.notice[1] = 7;
	m.notices = 3;
	put(A, 1);
	CHECK(m.touches == COMPLETE && got.capture == COMPLETE);
	CHECK(strstr(last_log, "0x11") && strstr(last_log, "7"));	/* the next report must show its type */
	m.notices = 2;
	CHECK(touch(1, all, 1) == GOODIX_OK && strcmp(who, A) == 0);
	CHECK(touch(5, all, 1) == GOODIX_NOMATCH && who[0] == 0);
	done();

	fresh("a finger event that carries a number is still a finger event");
	m.finger_extra = 7;
	put(A, 1);
	CHECK(m.touches == COMPLETE);
	CHECK(touch(1, all, 1) == GOODIX_OK && strcmp(who, A) == 0);
	CHECK(touch(5, all, 1) == GOODIX_NOMATCH && who[0] == 0);
	done();

	fresh("short notices left over before a command");
	put(A, 1);
	event(0x11, 7);
	event(3, 7);
	CHECK(touch(1, all, 1) == GOODIX_OK && strcmp(who, A) == 0);
	done();

	fresh("cancel after a short notice");
	put(A, 1);
	m.finger = 0;
	m.notices = 1;
	m.notice[0] = 0x11;
	m.notice[1] = 43;
	m.cancel_after = 6;
	CHECK(touch(0, all, 1) == -ECANCELED);
	CHECK(goodix_settle(&dev) == 0 && !m.live && !m.armed);
	CHECK(touch(1, all, 1) == GOODIX_OK);
	done();
}

static void lists(void)
{
	fresh("a reader that takes one handle at a time");
	put(A, 1);
	put(B, 2);
	put(C, 3);
	m.no_lists = true;
	CHECK(touch(3, all, 3) == GOODIX_OK && strcmp(who, C) == 0);
	CHECK(touch(9, all, 3) == GOODIX_NOMATCH);
	CHECK(touch(1, all, 1) == GOODIX_OK && strcmp(who, A) == 0);
	CHECK(touch(2, all, 3) == GOODIX_OK && strcmp(who, B) == 0);
	done();

	fresh("a template that vanished does not lock the others out");
	put(A, 1);
	put(B, 2);
	m.t[0] = m.t[--m.nt];		/* A is gone */
	CHECK(touch(2, all, 2) == GOODIX_OK && strcmp(who, B) == 0);
	CHECK(touch(1, all, 2) == GOODIX_NOMATCH);
	m.nt = 0;
	CHECK(touch(2, all, 2) == GOODIX_NORECORD);
	CHECK(touch(2, all, 1) == GOODIX_NORECORD);
	CHECK(goodix_delete(&dev, A, &code) == GOODIX_OK && goodix_template_listed(&dev, A, &code) == 0);
	done();
}

static void refusals(void)
{
	static const uint32_t seen[] = { 0x24, 0x8e };

	for (int i = 0; i < 2; i++) {
		fresh(i ? "commit refused (0x8e)" : "commit refused (0x24, Latitude 5420)");
		CHECK(goodix_open(&dev) == 0);
		m.finger = 1;
		m.status_set[0x6e] = true;
		m.status[0x6e] = seen[i];
		CHECK(goodix_enroll(&dev, A, &ev, &code, &dup_) == GOODIX_FAILED && code == (int)seen[i]);
		CHECK(goodix_template_listed(&dev, A, &code) == 0 && strstr(last_log, "did not store the finger"));
		put(A, 1);
		done();
	}
	fresh("never says it is complete: stored after 16 samples");
	m.never_complete = true;
	put(A, 1);
	CHECK(m.good == 16);
	CHECK(touch(1, all, 1) == GOODIX_OK);
	done();

	fresh("takes no more samples after ten");
	m.never_complete = m.full_at_ten = true;
	put(A, 1);
	CHECK(m.good == 10);
	done();

	fresh("a capture refused");
	put(A, 1);
	m.status_set[0x66] = true;
	m.status[0x66] = 0x0e;
	CHECK(touch(1, all, 1) == GOODIX_FAILED && code == 0x0e);
	CHECK(touch(1, all, 1) == GOODIX_OK);
	done();

	fresh("the counter out of step: a new session puts it right");
	put(A, 1);
	m.status_set[0x66] = true;
	m.status[0x66] = 0x0f;
	CHECK(touch(1, all, 1) == -EPROTO);
	done();
	CHECK(touch(1, all, 1) == GOODIX_OK);
	done();

	fresh("a delete refused: the finger opens nothing all the same");
	put(A, 1);
	put(B, 2);
	m.status_set[0x0a] = true;
	m.status[0x0a] = 0x24;
	CHECK(goodix_delete(&dev, A, &code) == GOODIX_OK && m.nt == 2);
	CHECK(touch(1, all, 1) == GOODIX_NORECORD);
	CHECK(touch(1, all, 2) == GOODIX_NOMATCH);
	CHECK(touch(2, all, 2) == GOODIX_OK);
	done();
}

static void write_text(const char *text)
{
	FILE *f = fopen(CV_RECORD, "w");

	fputs(text, f);
	fclose(f);
}

static void the_record(void)
{
	static const char *const damaged[] = {
		"", "00f2361f " A "\n", "00f2361f " A "\nen", "zz " A "\nend\n", "00000000 " A "\nend\n", "00f2361f\nend\n",
		"00f2361f \nend\n", "00f2361f 1234567890123456789012345678901234567890123456789012345678901234567890\nend\n",
	};
	struct goodix_template list[GOODIX_MAX_TEMPLATES];
	struct stat st;
	size_t n;
	char uid[48];

	fresh("the record cannot be written: no template without a name");
	CHECK(goodix_open(&dev) == 0);
	m.finger = 1;
	m.save_fails = true;
	CHECK(goodix_enroll(&dev, A, &ev, &code, &dup_) == GOODIX_FAILED && m.nt == 0 && m.touches == 0);
	m.save_fails = false;
	put(A, 1);
	CHECK(stat(CV_RECORD, &st) == 0 && (st.st_mode & 0777) == 0600);
	done();

	for (size_t i = 0; i < sizeof(damaged) / sizeof(damaged[0]); i++) {
		fresh("a damaged record");
		write_text(damaged[i]);
		CHECK(goodix_list_templates(&dev, list, &n, &code) == GOODIX_FAILED && n == 0);
		CHECK(touch(1, all, 1) == GOODIX_FAILED && m.touches == 0);
		CHECK(goodix_delete(&dev, A, &code) == GOODIX_FAILED);
		put(B, 2);
		CHECK(touch(2, all, 2) == GOODIX_OK && strcmp(who, B) == 0);
		done();
	}

	fresh("the record is full");
	for (int i = 0; i < GOODIX_MAX_TEMPLATES; i++) {
		snprintf(uid, sizeof(uid), "DSRT-0123abcd-u10-%08x", i + 1);
		put(uid, i + 1);
	}
	CHECK(goodix_list_templates(&dev, list, &n, &code) == GOODIX_OK && n == GOODIX_MAX_TEMPLATES);
	CHECK(strcmp(list[19].uid, uid) == 0 && list[19].uid_len == strlen(uid));
	CHECK(goodix_enroll(&dev, "DSRT-0123abcd-u10-000000ff", &ev, &code, &dup_) == GOODIX_FAILED && code == GOODIX_NO_SPACE);
	CHECK(touch(17, (const char *const[]){ "DSRT-0123abcd-u10-00000011" }, 1) == GOODIX_OK);
	{
		char names[GOODIX_MAX_TEMPLATES][48];
		const char *p[GOODIX_MAX_TEMPLATES];

		for (int i = 0; i < GOODIX_MAX_TEMPLATES; i++) {
			snprintf(names[i], sizeof(names[i]), "DSRT-0123abcd-u10-%08x", i + 1);
			p[i] = names[i];
		}
		CHECK(touch(20, p, GOODIX_MAX_TEMPLATES) == GOODIX_OK && strcmp(who, uid) == 0);	/* the longest list */
	}
	done();

	fresh("a handle given out again belongs to the new finger only");
	put(A, 1);
	m.nt = 0;
	m.next_handle = 0x00f2361f;
	put(B, 2);
	CHECK(goodix_template_listed(&dev, A, &code) == 0);
	CHECK(touch(2, all, 2) == GOODIX_OK && strcmp(who, B) == 0);
	done();
}

/* the shared rules of dessert_fp on top of it */
static void rules(void)
{
	int32_t ids[] = { 2 };
	struct fp_policy p = { .instance = "0123abcd", .user = 10, .ids = ids, .n = 1, .ids_trusted = true, .installed = true };
	int deleted, failed, restarted;

	fresh("the clean-up removes what Android does not know, and only that");
	put(A, 1);
	put(B, 2);
	put("DSRT-0123abcd-u11-00000001", 3);
	CHECK(fp_reconcile(&dev, &p, &deleted, &failed, &code) == GOODIX_OK && deleted == 1 && failed == 0 && m.nt == 2);
	CHECK(touch(2, all, 2) == GOODIX_OK && strcmp(who, B) == 0);
	CHECK(fp_enroll(&dev, &p, C, &ev, &code, &dup_, &restarted) == GOODIX_OK && restarted == 0);
	done();
}

int main(void)
{
	char dir[] = "/tmp/controlvault_sim.XXXXXX";

	if (!mkdtemp(dir) || chdir(dir) != 0)
		return 1;
	srand(5843);
	known_answers();
	everyday();
	bad_touches();
	the_time();
	lies();
	stopping();
	short_notices();
	lists();
	refusals();
	the_record();
	rules();
	EC_KEY_free(m.ec);
	unlink(CV_RECORD);
	unlink(CV_RECORD ".tmp");
	if (chdir("/") == 0)
		rmdir(dir);
	printf("CONTROLVAULT_SIM_TEST_PASS\n");
	return 0;
}
