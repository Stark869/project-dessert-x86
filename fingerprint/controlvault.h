/* SPDX-License-Identifier: Apache-2.0 */
/*
 * Broadcom ControlVault 3 fingerprint readers (USB 0a5c:5843, BCM58200: Dell Latitude 5420 and relatives).
 *
 * EXPERIMENTAL: stored fingers and unlocked on one Latitude 5420; the rest only on the reader in controlvault_sim_test.c.
 *
 * Written for Project Dessert x86. The protocol facts come from two MIT-licensed projects that worked them out on
 * real readers; no code of theirs is used here:
 *   https://github.com/japananimetime/controlvault3-linux-fingerprint   (and its pull request 3)
 *   https://github.com/cceglia/cv3-tod
 *
 * The same functions as goodix.h, so dessert_fp.c includes this file instead when built with
 * -DDESSERT_FP_CONTROLVAULT (the dessert_fp_cv3 binary, fingerprint/build.sh).
 *
 * How the reader works
 *   - A command goes out on bulk 0x01. The answer is announced on interrupt 0x85 (status, length) and read from
 *     bulk 0x81. The same interrupt endpoint also says "finger read" (3) and "tell me the time" (5). Until the
 *     time request is answered the reader stays silent, whatever it was doing.
 *   - The second word is a length only when an answer could be that short: 44 bytes or more. A Latitude 5420 sent a 7
 *     there while it waited for a finger. Such a message is a notice, and its first word says what it is.
 *   - Everything about fingers happens in a session: a key exchange, then encrypted commands with a counter.
 *   - Templates stay in the reader. It names each with a 32-bit handle and refuses to list them, so the names
 *     dessert_fp uses are kept with their handles in CV_RECORD. Losing that file leaves templates in the reader that
 *     nothing here can reach; a live boot forgets it at every restart.
 *
 * What a match is worth: the key exchange does not prove who the other side is, and the counter check uses a key
 * printed in public documents. A match means "the chip on that USB port named a handle we stored". That is the same
 * as for the other readers, and the reason dessert_fp declares itself WEAK.
 *
 * Never reset the USB port of this reader: its firmware does not come back until the laptop is powered off. For the
 * same reason every session is cancelled and closed before the device is let go, and no command is cut short.
 */
#ifndef DESSERT_GOODIX_H
#define DESSERT_GOODIX_H

#include "goodix_proto.h"

#ifndef GOODIX_ERRNO
#define GOODIX_ERRNO errno
#endif
#ifndef GOODIX_LOGI
#define GOODIX_LOGI(...) ((void)0)
#define GOODIX_LOGW(...) ((void)0)
#define GOODIX_LOGE(...) ((void)0)
#endif
#ifndef CV_RECORD
#define CV_RECORD "/data/vendor/crosfp/dessert_fp/controlvault"
#endif

/* dessert_fp.c declares the rest of libcrypto; these two are only used here */
const EVP_MD *EVP_sha1(void);
const EVP_CIPHER *EVP_aes_128_cbc(void);

#define CV_VID 0x0a5c
#define CV_PID 0x5843
#define CV_EP_OUT 0x01
#define CV_EP_IN 0x81
#define CV_EP_INT 0x85

#define CV_USB_CONTROL 0xc0185500
#define CV_USB_BULK 0xc0185502
#define CV_USB_SUBMITURB 0x8038550a
#define CV_USB_DISCARDURB 0x550b
#define CV_USB_REAPURBNDELAY 0x4008550d
#define CV_USB_CLAIMINTERFACE 0x8004550f
#define CV_USB_RELEASEINTERFACE 0x80045510

/* commands */
#define CV_OPEN 0x02
#define CV_CLOSE 0x04
#define CV_DELETE 0x0a
#define CV_HELLO 0x23
#define CV_HELLO_KEY 0x24
#define CV_MATCH 0x2f
#define CV_CAPTURE 0x66
#define CV_CANCEL 0x68
#define CV_ENROLL_ADD 0x6c
#define CV_ENROLL_DISCARD 0x6d
#define CV_ENROLL_COMMIT 0x6e
#define CV_ENROLL_START 0x8a

/* what an answer's status says */
#define CV_ST_OK 0x00
#define CV_ST_COUNTER 0x0f		/* the command counter is not the one it expects: command ignored */
#define CV_ST_NO_OBJECT 0x1b		/* delete: there is no such template */
#define CV_ST_BAD_HANDLE 0x59		/* match: a handle it does not know */
#define CV_ST_CAPTURE_PENDING 0x85	/* a capture was already armed */
#define CV_ST_RESCAN_B 0x89
#define CV_ST_ENROLL_FULL 0x8c
#define CV_ST_SAMPLE_OK 0x8f
#define CV_ST_RESCAN_A 0xa4

/* what the interrupt endpoint says when it does not announce an answer */
#define CV_EVENT_FINGER 3
#define CV_EVENT_CLOCK 5

#define CV_HEADER 44
#define CV_ID 20			/* sample and enrollment ids */
#define CV_MAX_BODY 8192
#define CV_MAX_PARAMS 192
#define CV_MAX_EVENTS 8			/* events tolerated while an answer is due */
#define CV_ENROLL_SAMPLES_MAX 16	/* good samples after which we stop waiting for "complete" */
#define CV_ENROLL_TOUCHES_MAX 40
#define CV_TIME_COMMAND 5000
#define CV_TIME_ANSWER 15000
#define CV_TIME_TEARDOWN 3000
#ifndef CV_PAUSE_MS
#define CV_PAUSE_MS 700			/* after a finger that did not match, so one touch is counted once */
#endif

enum {
	GOODIX_OK = 0,
	GOODIX_NOMATCH,
	GOODIX_RETRY,
	GOODIX_NORECORD,
	GOODIX_FAILED,
	GOODIX_DUPLICATE,
};

enum {
	GOODIX_EV_CAPTURE,
	GOODIX_EV_RETRY,
	GOODIX_EV_PROGRESS,
};

struct goodix_ev {
	void (*fn)(void *ctx, int kind, int value);
	void *ctx;
};

struct goodix {
	int fd;
	char path[32];
	uint16_t pid;
	bool need_reset;	/* the USB side failed: do not talk to it again before a new open */
	bool cancel;
	char fw_version[9];
	int64_t slept_ref;
	/* the session */
	bool live;		/* the reader gave us a session handle that must be closed */
	uint32_t session;
	uint32_t counter;	/* of encrypted commands */
	uint8_t key[16];
	bool one_by_one;	/* it refused a list of handles: ask for each */
	bool pause;		/* the last touch did not match */
};

struct cv_answer {
	uint32_t status, session;
	uint8_t data[CV_MAX_BODY];	/* the parameters, decrypted */
	size_t len;
	bool sealed;			/* they came encrypted under this session's key */
	bool bare;			/* only the interrupt's status word, no answer to read */
};

struct cv_usb_control {
	uint8_t type, request;
	uint16_t value, index, length;
	uint32_t timeout;
	void *data;
};

struct cv_usb_bulk {
	unsigned int ep, len, timeout;
	void *data;
};

struct cv_usb_urb {	/* struct usbdevfs_urb, 64 bit */
	uint8_t type, endpoint;
	int status;
	unsigned int flags;
	void *buffer;
	int buffer_length, actual_length, start_frame, packets, error_count;
	unsigned int signr;
	void *context;
};

static inline void goodix_init(struct goodix *s)
{
	memset(s, 0, sizeof(*s));
	s->fd = -1;
}

static inline void goodix_request_cancel(struct goodix *s) { __atomic_store_n(&s->cancel, true, __ATOMIC_RELEASE); }
static inline void goodix_clear_cancel(struct goodix *s) { __atomic_store_n(&s->cancel, false, __ATOMIC_RELEASE); }
static inline bool goodix_cancel_requested(struct goodix *s) { return __atomic_load_n(&s->cancel, __ATOMIC_ACQUIRE); }

#define GOODIX_SLEPT (-116)	/* the laptop slept while a finger was awaited: the session is gone */
#ifndef GOODIX_SLEPT_NS
static inline int64_t goodix_slept_ns_now(void)
{
	struct timespec all, awake;

	if (clock_gettime(CLOCK_BOOTTIME, &all) < 0 || clock_gettime(CLOCK_MONOTONIC, &awake) < 0)
		return 0;
	return ((int64_t)all.tv_sec - awake.tv_sec) * 1000000000LL + (all.tv_nsec - awake.tv_nsec);
}
#define GOODIX_SLEPT_NS() goodix_slept_ns_now()
#endif

static inline bool goodix_slept_since_open(struct goodix *s)
{
	return GOODIX_SLEPT_NS() - s->slept_ref >= 1000000000LL;
}

static inline void goodix_emit(const struct goodix_ev *ev, int kind, int value)
{
	if (ev && ev->fn)
		ev->fn(ev->ctx, kind, value);
}

static inline uint32_t cv_get32(const uint8_t *p)
{
	return p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}

static inline void cv_put32(uint8_t *p, uint32_t v)
{
	for (int i = 0; i < 4; i++)
		p[i] = (uint8_t)(v >> 8 * i);
}

/* ---- parameters: type, length, value ---- */

struct cv_params { uint8_t data[CV_MAX_PARAMS]; size_t len; };

static inline void cv_add(struct cv_params *p, uint32_t type, const void *value, uint32_t len)
{
	cv_put32(p->data + p->len, type);
	cv_put32(p->data + p->len + 4, len);
	if (value)
		memcpy(p->data + p->len + 8, value, len);
	p->len += 8 + (value ? len : 0);
}

static inline void cv_add_u32(struct cv_params *p, uint32_t v)
{
	uint8_t raw[4];

	cv_put32(raw, v);
	cv_add(p, 0, raw, 4);
}

/* The first value of `len` bytes among an answer's parameters, or NULL. Entries are read one after the other. */
static inline const uint8_t *cv_value(const struct cv_answer *a, uint32_t len)
{
	size_t at = 0;

	while (a->len - at >= 8) {
		uint32_t type = cv_get32(a->data + at), n = cv_get32(a->data + at + 4);

		if (type > 3 || n > a->len - at - 8)
			return NULL;
		if (n == len)
			return a->data + at + 8;
		at += 8 + (((size_t)n + 3) & ~(size_t)3);
		if (at > a->len)
			return NULL;
	}
	return NULL;
}

/* A sample or enrollment id. Found by its length wherever it stands: what else these answers hold is not documented. */
static inline const uint8_t *cv_id(const struct cv_answer *a)
{
	for (size_t at = 0; a->sealed && at + 8 + CV_ID <= a->len; at += 4)
		if (cv_get32(a->data + at) <= 3 && cv_get32(a->data + at + 4) == CV_ID)
			return a->data + at + 8;
	return NULL;
}

/* ---- USB ---- */

static inline int cv_usb_result(struct goodix *s, int n)
{
	int e = GOODIX_ERRNO;

	if (n >= 0)
		return n;
	s->need_reset = true;
	return e > 0 ? -e : -EIO;
}

static inline int cv_bulk(struct goodix *s, unsigned int ep, void *data, size_t len, unsigned int ms)
{
	struct cv_usb_bulk bulk = { ep, (unsigned int)len, ms, data };

	return cv_usb_result(s, ioctl(s->fd, (int)CV_USB_BULK, &bulk));
}

/* Does this message announce an answer to read? Otherwise it is a notice; an unknown one is logged with its type. */
static inline bool cv_announced(uint32_t what, uint32_t size)
{
	if (size >= CV_HEADER)
		return true;
	if (size)
		GOODIX_LOGW("ControlVault: notice 0x%02x with %u, not an answer", what, size);
	return false;
}

/* One message from the interrupt endpoint. The request stays with the kernel until something arrives, so an event is
 * never lost between two short waits. ms 0 = for a finger: no end, but a cancel or a sleep stops it. */
static inline int cv_interrupt(struct goodix *s, uint8_t *buf, size_t size, unsigned int ms)
{
	struct cv_usb_urb urb, *done = NULL;
	struct pollfd p = { .fd = s->fd, .events = POLLOUT };
	unsigned int waited = 0;
	int stop = 0, late = 0;

	memset(&urb, 0, sizeof(urb));
	urb.type = 1;	/* interrupt */
	urb.endpoint = CV_EP_INT;
	urb.buffer = buf;
	urb.buffer_length = (int)size;
	if (ioctl(s->fd, (int)CV_USB_SUBMITURB, &urb) < 0)
		return cv_usb_result(s, -1);
	for (;;) {
		if (ioctl(s->fd, (int)CV_USB_REAPURBNDELAY, &done) == 0)
			break;
		if (GOODIX_ERRNO != EAGAIN && GOODIX_ERRNO != EINTR)
			return cv_usb_result(s, -1);	/* unplugged: the kernel already dropped the request */
		if (stop) {	/* taken back; the kernel hands it over in a moment */
			if (late++ == 500) {
				s->need_reset = true;	/* closing the device frees it */
				return -EIO;
			}
			usleep(2000);
			continue;
		}
		if (!ms && goodix_cancel_requested(s))
			stop = -ECANCELED;
		else if (!ms && goodix_slept_since_open(s))
			stop = GOODIX_SLEPT;
		else if (ms && waited >= ms)
			stop = -ETIMEDOUT;
		if (stop) {
			(void)ioctl(s->fd, (int)CV_USB_DISCARDURB, &urb);
			continue;
		}
		if (poll(&p, 1, 100) == 0)
			waited += 100;
		else if (p.revents & ~POLLOUT)
			waited += 100, usleep(1000);	/* the next look says what is wrong */
	}
	if (urb.status == 0)
		return urb.actual_length;	/* also when it arrived just as we gave up */
	if (stop)
		return stop;
	s->need_reset = true;
	return urb.status < 0 ? urb.status : -EIO;
}

/* "Tell me the time": day, month, year since 2000, hour, minute, second, packed from the lowest bit up. Only when asked:
 * readers were seen to hang on a time they had not asked for. */
static inline uint32_t cv_clock_pack(const struct tm *t)
{
	int year = t->tm_year - 100;

	if (year < 0 || year > 63)
		year = year < 0 ? 0 : 63;
	return (uint32_t)t->tm_mday | (uint32_t)(t->tm_mon + 1) << 5 | (uint32_t)year << 9 | (uint32_t)t->tm_hour << 15 |
	       (uint32_t)t->tm_min << 20 | (uint32_t)(t->tm_sec > 59 ? 59 : t->tm_sec) << 26;
}

static inline int cv_answer_clock(struct goodix *s)
{
	struct timespec now;
	struct tm t;
	struct cv_usb_control c = { .type = 0x40, .request = 0x0d, .timeout = 1000 };
	uint32_t packed;

	if (clock_gettime(CLOCK_REALTIME, &now) < 0 || !localtime_r(&now.tv_sec, &t))
		return -EIO;
	packed = cv_clock_pack(&t);
	c.value = (uint16_t)packed;
	c.index = (uint16_t)(packed >> 16);
	return cv_usb_result(s, ioctl(s->fd, (int)CV_USB_CONTROL, &c));
}

/* ---- encryption ---- */

static inline bool cv_sha(const EVP_MD *md, const uint8_t *data, size_t len, uint8_t *out)
{
	unsigned int n = 0;

	return EVP_Digest(data, len, out, &n, md, NULL) == 1;
}

/* What proves a command belongs to this place in the session: header, parameters and counter */
static inline bool cv_token(const uint8_t *header, const uint8_t *params, size_t len, uint32_t counter, uint8_t out[32])
{
	static const char seed[] = "CV secure session blob";	/* its final zero belongs to it */
	uint8_t key[32], text[CV_HEADER + CV_MAX_PARAMS + 4];
	unsigned int n = 0;

	if (len > CV_MAX_PARAMS || !cv_sha(EVP_sha256(), (const uint8_t *)seed, sizeof(seed), key))
		return false;
	memcpy(text, header, CV_HEADER);
	memcpy(text + CV_HEADER, params, len);
	cv_put32(text + CV_HEADER + len, counter);
	return HMAC(EVP_sha256(), key, sizeof(key), text, CV_HEADER + len + 4, out, &n) && n == 32;
}

static inline int cv_aes(const uint8_t key[16], const uint8_t iv[16], bool seal, const uint8_t *in, size_t len, uint8_t *out)
{
	EVP_CIPHER_CTX *c = EVP_CIPHER_CTX_new();
	int a = 0, b = 0;
	bool ok = c != NULL;

	if (seal)
		ok = ok && EVP_EncryptInit_ex(c, EVP_aes_128_cbc(), NULL, key, iv) == 1 &&
		     EVP_EncryptUpdate(c, out, &a, in, (int)len) == 1 && EVP_EncryptFinal_ex(c, out + a, &b) == 1;
	else
		ok = ok && EVP_DecryptInit_ex(c, EVP_aes_128_cbc(), NULL, key, iv) == 1 &&
		     EVP_DecryptUpdate(c, out, &a, in, (int)len) == 1 && EVP_DecryptFinal_ex(c, out + a, &b) == 1;
	EVP_CIPHER_CTX_free(c);
	return ok ? a + b : -1;
}

/* ---- commands ---- */

#define CV_PLAIN 0
#define CV_SEALED 2
#define CV_CLOSING 4

static inline void cv_header(uint8_t *f, uint16_t cmd, uint8_t attr, uint8_t how, uint32_t session, size_t total,
			     size_t params)
{
	memset(f, 0, CV_HEADER);
	cv_put32(f, 1);
	cv_put32(f + 4, (uint32_t)total);
	f[8] = (uint8_t)cmd;
	f[9] = (uint8_t)(cmd >> 8);
	f[10] = attr;
	f[11] = how;
	cv_put32(f + 12, 2);
	cv_put32(f + 16, session);
	cv_put32(f + 40, (uint32_t)params);
}

/* The announced answer: `len` bytes, exactly. `a` is left with its status and parameters. */
static inline int cv_read_answer(struct goodix *s, uint32_t len, unsigned int ms, struct cv_answer *a)
{
	uint8_t body[CV_MAX_BODY];
	int n;

	if (len < CV_HEADER || len > CV_MAX_BODY) {
		GOODIX_LOGE("ControlVault: an answer of %u bytes was announced", len);
		s->need_reset = true;
		return -EPROTO;
	}
	if ((n = cv_bulk(s, CV_EP_IN, body, len, ms)) < 0)
		return n;
	if ((uint32_t)n != len || cv_get32(body) != 1 || cv_get32(body + 4) != len) {
		GOODIX_LOGE("ControlVault: a damaged answer (%d of %u bytes)", n, len);
		s->need_reset = true;
		return -EPROTO;
	}
	a->status = cv_get32(body + 20);
	a->session = cv_get32(body + 16);
	a->len = len - CV_HEADER;
	a->sealed = false;
	if (body[11] == 2 || body[11] == 3) {
		if (a->len == 0)
			return 0;	/* only a status */
		n = a->len % 16 ? -1 : cv_aes(s->key, body + 24, false, body + CV_HEADER, a->len, a->data);
		a->len = 0;
		if (n >= 0) {
			a->len = (size_t)n;
			a->sealed = true;
		} else if (a->status == CV_ST_OK) {
			GOODIX_LOGE("ControlVault: an answer that is not from this session");
			return -EPROTO;
		}
	} else {
		memcpy(a->data, body + CV_HEADER, a->len);
	}
	return 0;
}

/* Send one finished command and wait for its answer, telling the time if asked meanwhile. */
static inline int cv_exchange(struct goodix *s, uint8_t *frame, size_t len, unsigned int ms, struct cv_answer *a)
{
	uint8_t word[64];
	unsigned int cmd = frame[8];
	int r;

	a->status = 0;
	a->len = 0;
	a->sealed = a->bare = false;
	if (s->need_reset)
		return -EIO;
	if ((r = cv_bulk(s, CV_EP_OUT, frame, len, CV_TIME_COMMAND)) < 0)
		return r;
	if ((size_t)r != len) {
		s->need_reset = true;
		return -EIO;
	}
	for (int events = 0; events < CV_MAX_EVENTS; events++) {
		uint32_t what, size;

		if ((r = cv_interrupt(s, word, sizeof(word), ms)) < 0) {
			if (r == -ETIMEDOUT)
				s->need_reset = true;	/* it still owes an answer: a next command would get this one's */
			GOODIX_LOGE("ControlVault: no answer to command 0x%02x: %d", cmd, r);
			return r;
		}
		if (r < 4)
			continue;
		what = cv_get32(word);
		size = r >= 8 ? cv_get32(word + 4) : 0;
		if (cv_announced(what, size))
			return cv_read_answer(s, size, ms, a);
		if (what == CV_EVENT_CLOCK) {
			if ((r = cv_answer_clock(s)) < 0) {
				GOODIX_LOGE("ControlVault: it asked for the time and did not take it: %d", r);
				return r;
			}
		} else if (what == CV_EVENT_FINGER) {
			GOODIX_LOGI("ControlVault: a finger event while waiting for the answer to 0x%02x", cmd);
		} else if (!size) {
			a->status = what;
			a->bare = true;
			return 0;
		}
	}
	GOODIX_LOGE("ControlVault: only events, no answer to command 0x%02x", cmd);
	s->need_reset = true;
	return -EPROTO;
}

static inline int cv_plain(struct goodix *s, uint16_t cmd, uint8_t attr, uint8_t how, uint32_t session,
			   const void *params, size_t len, unsigned int ms, struct cv_answer *a)
{
	uint8_t f[CV_HEADER + CV_MAX_PARAMS];

	cv_header(f, cmd, attr, how, session, CV_HEADER + len, len);
	memcpy(f + CV_HEADER, params, len);
	return cv_exchange(s, f, CV_HEADER + len, ms, a);
}

/* An encrypted command. Its answer moves the counter on, unless the reader said the counter was wrong. */
static inline int cv_sealed(struct goodix *s, uint16_t cmd, uint8_t attr, const struct cv_params *p, struct cv_answer *a)
{
	uint8_t text[CV_MAX_PARAMS + 48], f[CV_HEADER + sizeof(text) + 16];
	size_t size = (p->len + 32 + 15) & ~(size_t)15;
	int r;

	if (!s->live)
		return -EIO;
	/* one whole block of padding always follows, as the text is a multiple of 16 */
	cv_header(f, cmd, attr, CV_SEALED, s->session, CV_HEADER + size + 16, p->len);
	arc4random_buf(f + 24, 16);
	memset(text, 0, sizeof(text));
	memcpy(text, p->data, p->len);
	if (!cv_token(f, p->data, p->len, s->counter, text + p->len) ||
	    cv_aes(s->key, f + 24, true, text, size, f + CV_HEADER) != (int)size + 16)
		return -EIO;
	if ((r = cv_exchange(s, f, CV_HEADER + size + 16, CV_TIME_ANSWER, a)) < 0)
		return r;
	if (a->status == CV_ST_COUNTER) {
		GOODIX_LOGE("ControlVault: command 0x%02x refused, the counter (%u) is out of step", cmd, s->counter);
		return -EPROTO;
	}
	if (!a->bare)
		s->counter++;
	return 0;
}

/* ---- the session ---- */

/* Always both: what is armed must be cancelled before the handle is given back, or the reader hangs. */
static inline void cv_session_end(struct goodix *s)
{
	struct cv_params p = { .len = 0 };
	struct cv_answer a;
	int r;

	if (s->live && !s->need_reset) {
		cv_add_u32(&p, s->session);
		r = cv_plain(s, CV_CANCEL, 0x44, CV_PLAIN, 0, p.data, p.len, CV_TIME_TEARDOWN, &a);
		if (r == 0)
			r = cv_plain(s, CV_CLOSE, 0x40, CV_CLOSING, 0, p.data, p.len, CV_TIME_TEARDOWN, &a);
		if (r < 0)
			GOODIX_LOGW("ControlVault: the session was not closed properly: %d", r);
	}
	s->live = false;
	s->counter = 0;
	memset(s->key, 0, sizeof(s->key));
}

/* The key both sides get from the exchange. `point` is the reader's public key, x and y. */
static inline bool cv_session_key(const EC_KEY *mine, const uint8_t point[64], const uint8_t theirs[20],
				  const uint8_t ours[20], uint8_t key[16])
{
	const EC_GROUP *g = EC_KEY_get0_group(mine);
	BIGNUM *x = BN_bin2bn(point, 32, NULL), *y = BN_bin2bn(point + 32, 32, NULL);
	EC_POINT *p = EC_POINT_new(g);
	uint8_t secret[32], mix[60], digest[20];
	bool ok;

	/* setting the point fails when it is not on the curve */
	ok = x && y && p && EC_POINT_set_affine_coordinates_GFp(g, p, x, y, NULL) == 1 &&
	     ECDH_compute_key(secret, sizeof(secret), p, mine, NULL) == (int)sizeof(secret) &&
	     cv_sha(EVP_sha1(), secret, sizeof(secret), mix);
	if (ok) {
		memcpy(mix + 20, theirs, 20);
		memcpy(mix + 40, ours, 20);
		ok = cv_sha(EVP_sha1(), mix, sizeof(mix), digest);
	}
	if (ok)
		memcpy(key, digest, 16);
	memset(secret, 0, sizeof(secret));
	memset(mix, 0, sizeof(mix));
	BN_free(x);
	BN_free(y);
	EC_POINT_free(p);
	return ok;
}

static inline bool cv_public_key(const EC_KEY *mine, uint8_t out[64])
{
	BIGNUM *x = BN_new(), *y = BN_new();
	bool ok = x && y && EC_POINT_get_affine_coordinates_GFp(EC_KEY_get0_group(mine), EC_KEY_get0_public_key(mine), x, y,
								NULL) == 1;

	memset(out, 0, 64);
	if (ok) {
		BN_bn2bin(x, out + 32 - (BN_num_bits(x) + 7) / 8);
		BN_bn2bin(y, out + 64 - (BN_num_bits(y) + 7) / 8);
	}
	BN_free(x);
	BN_free(y);
	return ok;
}

static inline int cv_session_begin(struct goodix *s)
{
	uint8_t hello[24], reply[84], point[64], theirs[20];
	struct cv_params p = { .len = 0 };
	struct cv_answer a;
	EC_KEY *mine = NULL;
	int r;

	s->counter = 0;
	arc4random_buf(hello, 20);
	cv_put32(hello + 20, 1);
	if ((r = cv_plain(s, CV_HELLO, 0x41, CV_PLAIN, 0, hello, sizeof(hello), CV_TIME_COMMAND, &a)) < 0)
		return r;
	if (a.status != CV_ST_OK || a.sealed || a.len < 148) {
		GOODIX_LOGE("ControlVault: no session: status 0x%02x, %u bytes", a.status, (unsigned int)a.len);
		return -EPROTO;
	}
	s->session = a.session;
	s->live = true;		/* from here on it must be closed */
	memcpy(point, a.data, 64);
	memcpy(theirs, a.data + 128, 20);
	/* The reader does not check who we are, so a new key each time is as good as a stored one */
	arc4random_buf(reply, 20);
	mine = EC_KEY_new_by_curve_name(415);	/* P-256 */
	r = -EIO;
	if (!mine || EC_KEY_generate_key(mine) != 1 || !cv_public_key(mine, reply + 20))
		goto fail;
	if (!cv_session_key(mine, point, theirs, reply, s->key)) {
		GOODIX_LOGE("ControlVault: the reader sent a key that is no key");
		r = -EPROTO;
		goto fail;
	}
	if ((r = cv_plain(s, CV_HELLO_KEY, 0x01, CV_PLAIN, s->session, reply, sizeof(reply), CV_TIME_ANSWER, &a)) < 0)
		goto fail;
	if (a.status == CV_ST_OK) {
		cv_add_u32(&p, 0x4f);
		cv_add(&p, 1, NULL, 0);
		cv_add(&p, 1, NULL, 0);
		cv_add(&p, 1, NULL, 0);
		if ((r = cv_sealed(s, CV_OPEN, 0x45, &p, &a)) < 0)
			goto fail;
	}
	if (a.status != CV_ST_OK) {
		GOODIX_LOGE("ControlVault: the session was refused: status 0x%02x", a.status);
		r = -EPROTO;
		goto fail;
	}
	EC_KEY_free(mine);
	return 0;
fail:
	if (mine)
		EC_KEY_free(mine);
	cv_session_end(s);
	return r;
}

/* ---- opening the device ---- */

static inline bool goodix_probe_node(const char *path, uint16_t *pid)
{
	uint8_t d[18];
	int fd = open(path, O_RDONLY | O_CLOEXEC), n;

	if (fd < 0)
		return false;
	n = (int)read(fd, d, sizeof(d));
	close(fd);
	if (n != (int)sizeof(d) || d[1] != 1 || (d[8] | d[9] << 8) != CV_VID || (d[10] | d[11] << 8) != CV_PID)
		return false;
	*pid = CV_PID;
	return true;
}

static inline int goodix_find(struct goodix *s)
{
	if (s->path[0] && goodix_probe_node(s->path, &s->pid))
		return 0;
	for (int bus = 1; bus <= 32; bus++)
		for (int dev = 1; dev <= 127; dev++) {
			snprintf(s->path, sizeof(s->path), "/dev/bus/usb/%03d/%03d", bus, dev);
			if (goodix_probe_node(s->path, &s->pid))
				return 0;
		}
	s->path[0] = 0;
	return -ENODEV;
}

static inline void cv_release(struct goodix *s)
{
	unsigned int interface = 0;

	if (s->fd < 0)
		return;
	(void)ioctl(s->fd, (int)CV_USB_RELEASEINTERFACE, &interface);
	close(s->fd);
	s->fd = -1;
}

static inline void goodix_close(struct goodix *s)
{
	if (s->fd < 0)
		return;
	cv_session_end(s);
	cv_release(s);
	goodix_clear_cancel(s);
}

static inline int goodix_open(struct goodix *s)
{
	unsigned int interface = 0;
	uint8_t d[18];
	int r;

	if (s->fd >= 0)
		return 0;
	if ((r = goodix_find(s)) < 0)
		return r;
	s->fd = open(s->path, O_RDWR | O_CLOEXEC);
	if (s->fd < 0)
		return -GOODIX_ERRNO;
	s->need_reset = false;
	s->live = false;
	s->pause = false;
	if (read(s->fd, d, sizeof(d)) == (long)sizeof(d))
		snprintf(s->fw_version, sizeof(s->fw_version), "%x.%02x", d[13], d[12]);
	/* interface 0 is the reader; the smart card slots of the same chip are others and stay with their driver */
	if (ioctl(s->fd, (int)CV_USB_CLAIMINTERFACE, &interface) < 0) {
		r = -GOODIX_ERRNO;
		close(s->fd);
		s->fd = -1;
		return r;
	}
	r = cv_session_begin(s);
	if (r == -ETIMEDOUT) {
		/* Seen after a sleep: bulk is frozen, the control endpoint is not, and asking it anything (it refuses this
		 * request) wakes the rest. Once; never a reset. */
		uint8_t dummy[8];
		struct cv_usb_control c = { .type = 0xc0, .request = 0x44, .length = sizeof(dummy), .timeout = 1000,
					    .data = dummy };

		GOODIX_LOGW("ControlVault: no answer to the first command, waking it and trying once more");
		(void)ioctl(s->fd, (int)CV_USB_CONTROL, &c);
		s->need_reset = false;
		r = cv_session_begin(s);
	}
	if (r < 0) {
		cv_release(s);
		return r;
	}
	s->slept_ref = GOODIX_SLEPT_NS();
	return 0;
}

static inline int goodix_reopen_after_sleep(struct goodix *s)
{
	goodix_close(s);
	return goodix_open(s);
}

/* After a cancel. The counter is not to be trusted any more then, so the session ends; the next use starts one. */
static inline int goodix_settle(struct goodix *s)
{
	if (s->fd < 0)
		return -ENODEV;
	cv_session_end(s);
	goodix_clear_cancel(s);
	return s->need_reset ? -EIO : 0;
}

/* ---- which handle belongs to which name ---- */

struct cv_record { int n; struct { char uid[GOODIX_MAX_UID + 1]; uint32_t handle; } t[GOODIX_MAX_TEMPLATES]; };

/* Lines "<handle, 8 hex digits> <name>", then "end". No file: nothing stored yet. */
static inline int cv_record_load(struct cv_record *rec)
{
	char text[GOODIX_MAX_TEMPLATES * (GOODIX_MAX_UID + 10) + 8];
	int fd = open(CV_RECORD, O_RDONLY | O_CLOEXEC | O_NOFOLLOW), n, e;
	const char *p;
	bool whole = false;

	rec->n = 0;
	if (fd < 0)
		return GOODIX_ERRNO == ENOENT ? 0 : -GOODIX_ERRNO;
	n = (int)read(fd, text, sizeof(text) - 1);
	e = GOODIX_ERRNO;
	close(fd);
	if (n < 0)
		return e > 0 ? -e : -EIO;
	text[n] = 0;
	for (p = text; *p && !whole; ) {
		const char *line = p;
		size_t len;
		uint32_t handle = 0;
		int i;

		while (*p && *p != '\n')
			p++;
		len = (size_t)(p - line);
		if (!*p)
			break;	/* cut off */
		p++;
		if (len == 3 && memcmp(line, "end", 3) == 0) {
			whole = true;
			break;
		}
		for (i = 0; i < 8 && (size_t)i < len; i++) {
			char c = line[i];

			if (c >= '0' && c <= '9')
				handle = handle << 4 | (uint32_t)(c - '0');
			else if (c >= 'a' && c <= 'f')
				handle = handle << 4 | (uint32_t)(c - 'a' + 10);
			else
				break;
		}
		if (i < 8 || len < 10 || line[8] != ' ' || len - 9 > GOODIX_MAX_UID || !handle || rec->n == GOODIX_MAX_TEMPLATES)
			break;
		memcpy(rec->t[rec->n].uid, line + 9, len - 9);
		rec->t[rec->n].uid[len - 9] = 0;
		rec->t[rec->n++].handle = handle;
	}
	if (!whole) {
		GOODIX_LOGE("ControlVault: " CV_RECORD " is damaged");
		return -EPROTO;
	}
	return 0;
}

/* The old file or the new one, never half of one */
static inline int cv_record_save(const struct cv_record *rec)
{
	char text[GOODIX_MAX_TEMPLATES * (GOODIX_MAX_UID + 10) + 8];
	int len = 0, fd, ok;

	for (int i = 0; i < rec->n; i++)
		len += snprintf(text + len, sizeof(text) - (size_t)len, "%08x %s\n", rec->t[i].handle, rec->t[i].uid);
	len += snprintf(text + len, sizeof(text) - (size_t)len, "end\n");
	fd = open(CV_RECORD ".tmp", O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC | O_NOFOLLOW, 0600);
	if (fd < 0)
		return -GOODIX_ERRNO;
	ok = write(fd, text, (size_t)len) == len && fsync(fd) == 0;
	close(fd);
	if (!ok || rename(CV_RECORD ".tmp", CV_RECORD) != 0) {
		GOODIX_LOGE("ControlVault: " CV_RECORD " could not be written");
		return -EIO;
	}
	return 0;
}

static inline int cv_record_find(const struct cv_record *rec, const char *uid)
{
	for (int i = 0; i < rec->n; i++)
		if (strcmp(rec->t[i].uid, uid) == 0)
			return i;
	return -1;
}

static inline void cv_record_drop(struct cv_record *rec, int i)
{
	rec->t[i] = rec->t[--rec->n];
}

/* ---- fingers ---- */

static inline int cv_need_session(struct goodix *s)
{
	if (s->fd < 0)
		return -ENODEV;
	if (s->need_reset)
		return -EIO;
	return s->live ? 0 : cv_session_begin(s);
}

/* Arm a capture and wait for the finger; `id` is the reader's name for the image it takes. */
static inline int cv_capture(struct goodix *s, const struct goodix_ev *ev, uint8_t id[CV_ID], int *fail)
{
	struct cv_params p = { .len = 0 };
	struct cv_answer a;
	const uint8_t *v;
	uint8_t word[64];
	int r;

	if (goodix_cancel_requested(s))
		return -ECANCELED;
	cv_add_u32(&p, s->session);
	cv_add_u32(&p, 1);
	cv_add_u32(&p, 0x23);
	if ((r = cv_sealed(s, CV_CAPTURE, 0x47, &p, &a)) < 0)
		return r;
	if (a.status != CV_ST_OK) {
		*fail = (int)a.status;
		return GOODIX_FAILED;
	}
	if (!(v = cv_id(&a))) {
		GOODIX_LOGE("ControlVault: a capture without an id");
		return -EPROTO;
	}
	memcpy(id, v, CV_ID);
	for (;;) {
		uint32_t what, size;

		if ((r = cv_interrupt(s, word, sizeof(word), 0)) < 0)
			return r;
		if (r < 4)
			continue;
		what = cv_get32(word);
		size = r >= 8 ? cv_get32(word + 4) : 0;
		if (cv_announced(what, size)) {	/* an answer nobody waits for: take it, so it cannot pass for the next one */
			GOODIX_LOGW("ControlVault: an unexpected answer of %u bytes while waiting for a finger", size);
			if ((r = cv_read_answer(s, size, CV_TIME_COMMAND, &a)) < 0)
				return r;
		} else if (what == CV_EVENT_CLOCK) {
			if ((r = cv_answer_clock(s)) < 0)
				return r;
		} else if (what == CV_EVENT_FINGER) {
			goodix_emit(ev, GOODIX_EV_CAPTURE, 0);
			return GOODIX_OK;
		} else if (!size) {
			GOODIX_LOGW("ControlVault: event 0x%02x while waiting for a finger", what);
		}
	}
}

/* The first capture of an operation: a reader left with one armed is put right by a new session, once. */
static inline int cv_first_capture(struct goodix *s, const struct goodix_ev *ev, uint8_t id[CV_ID], int *fail)
{
	int r = cv_capture(s, ev, id, fail);

	if (r != GOODIX_FAILED || *fail != CV_ST_CAPTURE_PENDING)
		return r;
	GOODIX_LOGW("ControlVault: a capture was still armed: starting a new session");
	cv_session_end(s);
	*fail = 0;
	if ((r = cv_need_session(s)) < 0)
		return r;
	return cv_capture(s, ev, id, fail);
}

static inline bool cv_wait(struct goodix *s, unsigned int ms)
{
	for (unsigned int t = 0; t < ms && !goodix_cancel_requested(s); t += 50)
		usleep(50 * 1000);
	return goodix_cancel_requested(s);
}

/* Compare the finger just read with these handles. On GOODIX_OK *found is one of them. */
static inline int cv_match(struct goodix *s, const uint32_t *handles, int n, uint32_t *found, int *fail)
{
	struct cv_params p = { .len = 0 };
	uint8_t list[4 * GOODIX_MAX_TEMPLATES];
	struct cv_answer a;
	uint32_t yes, which;
	int r;

	for (int i = 0; i < n; i++)
		cv_put32(list + 4 * i, handles[i]);
	cv_add_u32(&p, s->session);
	cv_add_u32(&p, 0x48);
	cv_add_u32(&p, 0x53e2);
	cv_add_u32(&p, 0);
	cv_add(&p, 2, list, (uint32_t)(4 * n));
	if ((r = cv_sealed(s, CV_MATCH, 0x47, &p, &a)) < 0)
		return r;
	if (a.status == CV_ST_RESCAN_A || a.status == CV_ST_RESCAN_B)
		return GOODIX_RETRY;
	if (a.status != CV_ST_OK) {
		*fail = (int)a.status;
		return GOODIX_FAILED;
	}
	/* (0,4,yes or no) (0,4,handle), encrypted, and nothing else is a verdict */
	if (!a.sealed || a.len < 24 || cv_get32(a.data) != 0 || cv_get32(a.data + 4) != 4 || cv_get32(a.data + 12) != 0 ||
	    cv_get32(a.data + 16) != 4) {
		GOODIX_LOGE("ControlVault: an answer that is no verdict (%u bytes)", (unsigned int)a.len);
		return -EPROTO;
	}
	yes = cv_get32(a.data + 8);
	which = cv_get32(a.data + 20);
	if (yes == 0)
		return GOODIX_NOMATCH;
	for (int i = 0; yes == 1 && i < n; i++)
		if (which == handles[i]) {
			*found = which;
			return GOODIX_OK;
		}
	GOODIX_LOGE("ControlVault: verdict %u for handle %08x, which was not asked about: refused", yes, which);
	return GOODIX_NOMATCH;
}

static inline int goodix_identify(struct goodix *s, const char *const *uids, int count, const struct goodix_ev *ev,
				  char matched[GOODIX_MAX_UID + 1], int *fail)
{
	struct cv_record rec;
	uint32_t handles[GOODIX_MAX_TEMPLATES], found = 0;
	uint8_t id[CV_ID];
	int n = 0, r, i;

	matched[0] = 0;
	if (count <= 0 || count > GOODIX_MAX_TEMPLATES)
		return -EINVAL;
	if ((r = cv_record_load(&rec)) < 0) {
		GOODIX_LOGE("ControlVault: cannot read " CV_RECORD ": %d", r);
		return GOODIX_FAILED;
	}
	for (i = 0; i < count; i++) {
		int at = cv_record_find(&rec, uids[i]);

		if (at >= 0)
			handles[n++] = rec.t[at].handle;
	}
	if (!n)
		return GOODIX_NORECORD;
	if (s->pause) {
		s->pause = false;
		if (cv_wait(s, CV_PAUSE_MS))
			return -ECANCELED;
	}
	if ((r = cv_need_session(s)) < 0 || (r = cv_first_capture(s, ev, id, fail)) != GOODIX_OK)
		return r;
	if (n > 1 && s->one_by_one) {
		r = GOODIX_FAILED;
		*fail = CV_ST_BAD_HANDLE;
	} else {
		r = cv_match(s, handles, n, &found, fail);
	}
	if (r == GOODIX_FAILED && *fail == CV_ST_BAD_HANDLE && n > 1) {
		/* It does not take lists, or one handle in it is gone: a lost template must not lock the others out. */
		int known = 0;

		if (!s->one_by_one)
			GOODIX_LOGW("ControlVault: the list of %d templates was refused: asking for each", n);
		s->one_by_one = true;
		for (i = 0; i < n; i++) {
			*fail = 0;
			r = cv_match(s, &handles[i], 1, &found, fail);
			if (r == GOODIX_FAILED && *fail == CV_ST_BAD_HANDLE)
				continue;	/* not in the reader any more */
			known++;
			if (r != GOODIX_NOMATCH)
				break;
		}
		if (i == n)
			r = known ? GOODIX_NOMATCH : GOODIX_NORECORD;
	} else if (r == GOODIX_FAILED && *fail == CV_ST_BAD_HANDLE) {
		r = GOODIX_NORECORD;
	}
	s->pause = r == GOODIX_NOMATCH || r == GOODIX_RETRY;
	if (r == GOODIX_RETRY)
		goodix_emit(ev, GOODIX_EV_RETRY, 0);
	if (r != GOODIX_OK)
		return r;
	for (i = 0; i < count; i++) {
		int at = cv_record_find(&rec, uids[i]);

		if (at >= 0 && rec.t[at].handle == found) {
			memcpy(matched, rec.t[at].uid, sizeof(rec.t[at].uid));
			return GOODIX_OK;
		}
	}
	return GOODIX_NOMATCH;
}

/* Remove a template from the reader: GOODIX_OK, GOODIX_NORECORD (it had none), GOODIX_FAILED or an error */
static inline int cv_erase(struct goodix *s, uint32_t handle, int *fail)
{
	struct cv_params p = { .len = 0 };
	struct cv_answer a;
	int r;

	if ((r = cv_need_session(s)) < 0)
		return r;
	cv_add_u32(&p, s->session);
	cv_add_u32(&p, handle);
	cv_add(&p, 2, NULL, 0);
	if ((r = cv_sealed(s, CV_DELETE, 0x47, &p, &a)) < 0)
		return r;
	if (a.status == CV_ST_OK)
		return GOODIX_OK;
	if (a.status == CV_ST_NO_OBJECT)
		return GOODIX_NORECORD;
	*fail = (int)a.status;
	return GOODIX_FAILED;
}

/* The samples: until the reader names the finished enrollment. *id is what to commit. */
static inline int cv_enroll_samples(struct goodix *s, const struct goodix_ev *ev, uint8_t id[CV_ID], int *fail)
{
	int good = 0, r;

	for (int touch = 0; touch < CV_ENROLL_TOUCHES_MAX; touch++) {
		struct cv_params p = { .len = 0 };
		struct cv_answer a;
		uint8_t sample[CV_ID];
		const uint8_t *v;

		if ((r = cv_capture(s, ev, sample, fail)) != GOODIX_OK)
			return r;
		cv_add_u32(&p, s->session);
		cv_add(&p, 0, sample, CV_ID);
		cv_add(&p, 2, NULL, 0);
		if ((r = cv_sealed(s, CV_ENROLL_ADD, 0x45, &p, &a)) < 0)
			return r;
		if (a.status == CV_ST_RESCAN_A || a.status == CV_ST_RESCAN_B) {
			goodix_emit(ev, GOODIX_EV_RETRY, good);
			continue;
		}
		if (a.status == CV_ST_ENROLL_FULL && good)
			return GOODIX_OK;	/* `id` is the last good sample's */
		if (a.status != CV_ST_OK && a.status != CV_ST_SAMPLE_OK) {
			*fail = (int)a.status;
			return GOODIX_FAILED;
		}
		good++;
		goodix_emit(ev, GOODIX_EV_PROGRESS, good);
		/* A name that is not the sample's own: the enrollment is complete, and this is what to commit. A sample
		 * more would spoil it. */
		v = cv_id(&a);
		memcpy(id, sample, CV_ID);
		if (v && memcmp(v, sample, CV_ID) != 0) {
			memcpy(id, v, CV_ID);
			return GOODIX_OK;
		}
		if (good == CV_ENROLL_SAMPLES_MAX) {
			GOODIX_LOGW("ControlVault: %d good samples and no word that it is complete: storing it as it is", good);
			return GOODIX_OK;
		}
	}
	GOODIX_LOGW("ControlVault: %d touches and only %d good ones", CV_ENROLL_TOUCHES_MAX, good);
	*fail = CV_ST_RESCAN_A;
	return GOODIX_FAILED;
}

static inline int goodix_enroll(struct goodix *s, const char *uid, const struct goodix_ev *ev, int *fail,
				struct goodix_template *dup)
{
	struct cv_params p = { .len = 0 };
	struct cv_record rec;
	struct cv_answer a;
	const uint8_t *v;
	uint8_t id[CV_ID];
	uint32_t handle;
	int r, at, ignored = 0;

	memset(dup, 0, sizeof(*dup));
	if (!uid[0] || strlen(uid) > GOODIX_MAX_UID)
		return -EINVAL;
	/* Before anyone puts a finger on it: a template we cannot write down is one nobody can delete */
	if ((r = cv_record_load(&rec)) == -EPROTO) {
		GOODIX_LOGW("ControlVault: starting a new record; the templates of the damaged one stay in the reader");
		rec.n = 0;
	} else if (r < 0) {
		return GOODIX_FAILED;
	}
	if (rec.n == GOODIX_MAX_TEMPLATES) {
		*fail = GOODIX_NO_SPACE;
		return GOODIX_FAILED;
	}
	if ((r = cv_record_save(&rec)) < 0)
		return GOODIX_FAILED;
	if ((r = cv_need_session(s)) < 0)
		return r;

	/* half an enrollment may be left from before; there is usually none, so the answer does not matter */
	cv_add_u32(&p, s->session);
	if ((r = cv_sealed(s, CV_ENROLL_DISCARD, 0x45, &p, &a)) < 0)
		return r;
	p.len = 0;
	cv_add_u32(&p, 0);
	if ((r = cv_plain(s, CV_ENROLL_START, 0x44, CV_PLAIN, 0, p.data, p.len, CV_TIME_ANSWER, &a)) < 0)
		return r;
	if (a.status != CV_ST_OK)
		GOODIX_LOGW("ControlVault: starting an enrollment answered 0x%02x", a.status);

	if ((r = cv_enroll_samples(s, ev, id, fail)) != GOODIX_OK)
		return r;

	p.len = 0;
	cv_add_u32(&p, s->session);
	cv_add(&p, 0, id, CV_ID);
	cv_add(&p, 2, NULL, 0);
	cv_add(&p, 2, NULL, 0);
	cv_add(&p, 3, NULL, 0);
	if ((r = cv_sealed(s, CV_ENROLL_COMMIT, 0x45, &p, &a)) < 0)
		return r;
	if (a.status != CV_ST_OK) {
		/* 0x24 and 0x8e were seen on Latitude 5420s; what they mean is not known */
		GOODIX_LOGE("ControlVault: the reader did not store the finger: status 0x%02x", a.status);
		*fail = (int)a.status;
		return GOODIX_FAILED;
	}
	v = a.sealed ? cv_value(&a, 4) : NULL;
	handle = v ? cv_get32(v) : 0;
	if (!handle) {
		GOODIX_LOGE("ControlVault: the finger was stored, but the reader did not say under which handle");
		return GOODIX_FAILED;
	}
	for (at = rec.n - 1; at >= 0; at--)	/* a handle given out again: the old template is gone */
		if (rec.t[at].handle == handle || strcmp(rec.t[at].uid, uid) == 0)
			cv_record_drop(&rec, at);
	memcpy(rec.t[rec.n].uid, uid, strlen(uid) + 1);
	rec.t[rec.n++].handle = handle;
	if (cv_record_save(&rec) < 0) {
		(void)cv_erase(s, handle, &ignored);
		return GOODIX_FAILED;
	}
	GOODIX_LOGI("ControlVault: %s is template %08x", uid, handle);
	return GOODIX_OK;
}

/* The reader does not list its templates: these are the ones we know of. */
static inline int goodix_list_templates(struct goodix *s, struct goodix_template *templates, size_t *count, int *fail)
{
	struct cv_record rec;

	(void)s;
	*count = 0;
	if (cv_record_load(&rec) < 0) {
		*fail = GOODIX_FAILED;
		return GOODIX_FAILED;
	}
	for (int i = 0; i < rec.n; i++) {
		struct goodix_template *t = &templates[(*count)++];

		memset(t, 0, sizeof(*t));
		cv_put32(t->tid, rec.t[i].handle);
		t->uid_len = strlen(rec.t[i].uid);
		memcpy(t->uid, rec.t[i].uid, t->uid_len + 1);
	}
	return GOODIX_OK;
}

static inline int goodix_delete(struct goodix *s, const char *uid, int *fail)
{
	struct cv_record rec;
	int r, at;

	if (cv_record_load(&rec) < 0)
		return GOODIX_FAILED;
	if ((at = cv_record_find(&rec, uid)) < 0)
		return GOODIX_NORECORD;
	if ((r = cv_erase(s, rec.t[at].handle, fail)) < 0)
		return r;
	/* Refused: the user still wants this finger gone. Only handles in the record are ever compared, so without its line
	 * it opens nothing, even though the reader keeps it. */
	if (r == GOODIX_FAILED)
		GOODIX_LOGW("ControlVault: the reader keeps template %08x (status 0x%02x); it no longer unlocks anything",
			    rec.t[at].handle, *fail);
	cv_record_drop(&rec, at);
	return cv_record_save(&rec) < 0 ? GOODIX_FAILED : GOODIX_OK;
}

static inline int goodix_delete_template(struct goodix *s, const struct goodix_template *t, int *fail)
{
	return goodix_delete(s, t->uid, fail);
}

static inline int goodix_template_listed(struct goodix *s, const char *uid, int *fail)
{
	struct cv_record rec;

	(void)s;
	(void)fail;
	return cv_record_load(&rec) < 0 ? -EPROTO : cv_record_find(&rec, uid) >= 0;
}

#endif
