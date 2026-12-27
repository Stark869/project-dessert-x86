// SPDX-License-Identifier: GPL-2.0
/*
 * Arithmetic of the emulated vector instructions, from the "Operation" sections of Intel's Software Developer's Manual (volume 2)
 * and the Instruction Set Extensions reference; AES after FIPS 197, SHA after FIPS 180-4. See isa_emu_core.h.
 */
#include "isa_emu_core.h"

/* ---- the field GF(2^8) of AES and GFNI, modulo x^8 + x^4 + x^3 + x + 1 ---- */

static u8 gf_inverse[256];
static u8 sbox[256], inv_sbox[256];
/* MixColumns / InvMixColumns of a column that holds only one byte, in row 0; the other rows are rotations of it */
static u32 mix[256], inv_mix[256];

static u8 gf_double(u8 v)
{
	return v & 0x80 ? v << 1 ^ 0x1b : v << 1;
}

static u8 gf_mul(u8 a, u8 b)
{
	u8 product = 0;
	int bit;

	/* Horner's rule, from the highest bit of b */
	for (bit = 7; bit >= 0; bit--) {
		product = gf_double(product);
		if (b >> bit & 1)
			product ^= a;
	}
	return product;
}

static u32 rol32_(u32 v, unsigned int n)
{
	return n ? v << n | v >> (32 - n) : v;
}

static u32 ror32_(u32 v, unsigned int n)
{
	return rol32_(v, 32 - n);
}

void isa_emu_core_init(void)
{
	/* 3 generates the field's 255 non-zero elements, and 0xf6 is its inverse: walk both ways round at once */
	u8 power = 1, inverse = 1;
	int i;

	for (i = 0; i < 255; i++) {
		gf_inverse[power] = inverse;
		power = gf_mul(power, 0x03);
		inverse = gf_mul(inverse, 0xf6);
	}
	gf_inverse[0] = 0;

	for (i = 0; i < 256; i++) {
		/* FIPS 197, 5.1.1: s = b ^ (b rotated by 1..4) ^ 63h; doubling the byte into 16 bits makes rotations shifts */
		unsigned int twice = gf_inverse[i] * 0x101u;
		u8 s = twice ^ twice >> 4 ^ twice >> 5 ^ twice >> 6 ^ twice >> 7 ^ 0x63;

		sbox[i] = s;
		inv_sbox[s] = i;
		mix[i] = gf_mul(i, 2) | (u32)i << 8 | (u32)i << 16 | (u32)gf_mul(i, 3) << 24;
		inv_mix[i] = gf_mul(i, 14) | (u32)gf_mul(i, 9) << 8 | (u32)gf_mul(i, 13) << 16 | (u32)gf_mul(i, 11) << 24;
	}
}

/* 8x8 bit matrix times vector: result bit i is the parity of (matrix byte 7-i AND x), then XOR imm. */
static u8 gf_affine(u64 matrix, u8 x, u8 imm)
{
	u64 v = matrix & x * 0x0101010101010101ULL;
	u8 out = 0;
	int row;

	v ^= v >> 4;
	v ^= v >> 2;
	v ^= v >> 1;		/* bit 0 of every byte is now that byte's parity */
	for (row = 0; row < 8; row++)
		out = out << 1 | (v >> 8 * row & 1);
	return out ^ imm;
}

/* ---- AES: state byte (row, column) is byte row + 4 * column ---- */

static void aes_round(union isa_vec *r, const union isa_vec *s, const union isa_vec *key, int lane, bool decrypt, bool last)
{
	const u8 *in = &s->b[16 * lane];
	const u8 *box = decrypt ? inv_sbox : sbox;
	const u32 *table = decrypt ? inv_mix : mix;
	int row, col;

	for (col = 0; col < 4; col++) {
		u32 out = 0;

		for (row = 0; row < 4; row++) {
			/* ShiftRows moves row n by n columns to the left, its inverse to the right */
			u8 v = box[in[row + 4 * ((decrypt ? col - row : col + row) & 3)]];

			out ^= rol32_(last ? v : table[v], 8 * row);
		}
		r->d[4 * lane + col] = out ^ key->d[4 * lane + col];
	}
}

/* ---- multiplications ---- */

static void clmul(u64 a, u64 b, u64 out[2])
{
	u64 low = 0, high = 0;
	int bit;

	for (bit = 63; bit >= 0; bit--) {
		high = high << 1 | low >> 63;
		low <<= 1;
		if (b >> bit & 1)
			low ^= a;
	}
	out[0] = low;
	out[1] = high;
}

/* Bits 0-51 or 52-103 of the product of two 52-bit numbers */
static u64 mul52(u64 a, u64 b, bool high)
{
	const u64 mask = (1ULL << 52) - 1;
	unsigned __int128 product = (unsigned __int128)(a & mask) * (b & mask);

	return (high ? (u64)(product >> 52) : (u64)product) & mask;
}

enum { WRAP, SIGNED_SAT, UNSIGNED_SAT };

static u32 accumulate(u32 acc, s64 sum, int how)
{
	if (how == UNSIGNED_SAT) {
		u64 r = acc + (u64)sum;		/* only the unsigned x unsigned form: sum >= 0 */

		return r > 0xffffffffULL ? 0xffffffff : r;
	}
	if (how == SIGNED_SAT) {
		s64 r = (s32)acc + sum;

		return r > 0x7fffffffLL ? 0x7fffffff : r < -0x80000000LL ? 0x80000000 : (u32)r;
	}
	return acc + (u32)sum;
}

static void dot_bytes(union isa_vec *r, const union isa_vec *a, const union isa_vec *b, int n, bool as, bool bs, int how)
{
	int i, k;

	for (i = 0; i < n; i++) {
		s64 sum = 0;

		for (k = 4 * i; k < 4 * i + 4; k++)
			sum += (as ? a->sb[k] : a->b[k]) * (bs ? b->sb[k] : b->b[k]);
		r->d[i] = accumulate(r->d[i], sum, how);
	}
}

static void dot_words(union isa_vec *r, const union isa_vec *a, const union isa_vec *b, int n, int how)
{
	int i;

	for (i = 0; i < n; i++)
		r->d[i] = accumulate(r->d[i], (s64)a->sw[2 * i] * b->sw[2 * i] + (s64)a->sw[2 * i + 1] * b->sw[2 * i + 1], how);
}

/* ---- SHA. The registers hold the words in reverse: the oldest SHA-1 word is element 3, the oldest SHA-256 message word 0. ---- */

static void sha1_rounds(union isa_vec *r, const union isa_vec *w, int which)
{
	static const u32 k[4] = { 0x5a827999, 0x6ed9eba1, 0x8f1bbcdc, 0xca62c1d6 };
	u32 a = r->d[3], b = r->d[2], c = r->d[1], d = r->d[0], e = 0;	/* E is already added to the first word */
	int i;

	for (i = 3; i >= 0; i--) {
		u32 f = which == 0 ? d ^ (b & (c ^ d)) : which == 2 ? (b & c) | (d & (b | c)) : b ^ c ^ d;
		u32 next = rol32_(a, 5) + f + e + k[which] + w->d[i];

		e = d;
		d = c;
		c = rol32_(b, 30);
		b = a;
		a = next;
	}
	r->d[3] = a;
	r->d[2] = b;
	r->d[1] = c;
	r->d[0] = d;
}

static void sha256_rounds(union isa_vec *r, const union isa_vec *abef, const union isa_vec *wk)
{
	u32 a = abef->d[3], b = abef->d[2], e = abef->d[1], f = abef->d[0];
	u32 c = r->d[3], d = r->d[2], g = r->d[1], h = r->d[0];
	int i;

	for (i = 0; i < 2; i++) {
		u32 t1 = h + (ror32_(e, 6) ^ ror32_(e, 11) ^ ror32_(e, 25)) + (g ^ (e & (f ^ g))) + wk->d[i];
		u32 t2 = (ror32_(a, 2) ^ ror32_(a, 13) ^ ror32_(a, 22)) + ((a & b) | (c & (a | b)));

		h = g;
		g = f;
		f = e;
		e = d + t1;
		d = c;
		c = b;
		b = a;
		a = t1 + t2;
	}
	r->d[3] = a;
	r->d[2] = b;
	r->d[1] = e;
	r->d[0] = f;
}

static u32 sha256_sigma0(u32 v)
{
	return ror32_(v, 7) ^ ror32_(v, 18) ^ v >> 3;
}

static u32 sha256_sigma1(u32 v)
{
	return ror32_(v, 17) ^ ror32_(v, 19) ^ v >> 10;
}

/* ---- one instruction ---- */

void isa_vec_op(enum isa_op op, union isa_vec *dst, const union isa_vec *a_in, const union isa_vec *b_in,
		const union isa_vec *xmm0, u8 imm, unsigned int lanes)
{
	/* copies, because dst may be one of the sources */
	const union isa_vec a = *a_in, b = *b_in;
	int i, bytes = 16 * lanes, dwords = 4 * lanes, qwords = 2 * lanes;
	union isa_vec r = *dst;

	switch (op) {
	case ISA_GF2P8MULB:
		for (i = 0; i < bytes; i++)
			r.b[i] = gf_mul(a.b[i], b.b[i]);
		break;
	case ISA_GF2P8AFFINEQB:
		for (i = 0; i < bytes; i++)
			r.b[i] = gf_affine(b.q[i / 8], a.b[i], imm);
		break;
	case ISA_GF2P8AFFINEINVQB:
		for (i = 0; i < bytes; i++)
			r.b[i] = gf_affine(b.q[i / 8], gf_inverse[a.b[i]], imm);
		break;

	case ISA_DPBUSD:	dot_bytes(&r, &a, &b, dwords, false, true, WRAP); break;
	case ISA_DPBUSDS:	dot_bytes(&r, &a, &b, dwords, false, true, SIGNED_SAT); break;
	case ISA_DPBSSD:	dot_bytes(&r, &a, &b, dwords, true, true, WRAP); break;
	case ISA_DPBSSDS:	dot_bytes(&r, &a, &b, dwords, true, true, SIGNED_SAT); break;
	case ISA_DPBSUD:	dot_bytes(&r, &a, &b, dwords, true, false, WRAP); break;
	case ISA_DPBSUDS:	dot_bytes(&r, &a, &b, dwords, true, false, SIGNED_SAT); break;
	case ISA_DPBUUD:	dot_bytes(&r, &a, &b, dwords, false, false, WRAP); break;
	case ISA_DPBUUDS:	dot_bytes(&r, &a, &b, dwords, false, false, UNSIGNED_SAT); break;
	case ISA_DPWSSD:	dot_words(&r, &a, &b, dwords, WRAP); break;
	case ISA_DPWSSDS:	dot_words(&r, &a, &b, dwords, SIGNED_SAT); break;

	case ISA_MADD52LO:
	case ISA_MADD52HI:
		for (i = 0; i < qwords; i++)
			r.q[i] += mul52(a.q[i], b.q[i], op == ISA_MADD52HI);
		break;

	case ISA_AESENC:
	case ISA_AESENCLAST:
	case ISA_AESDEC:
	case ISA_AESDECLAST:
		for (i = 0; i < lanes; i++)
			aes_round(&r, &a, &b, i, op == ISA_AESDEC || op == ISA_AESDECLAST, op == ISA_AESENCLAST || op == ISA_AESDECLAST);
		break;
	case ISA_CLMULQDQ:
		for (i = 0; i < lanes; i++)
			clmul(a.q[2 * i + (imm & 1)], b.q[2 * i + (imm >> 4 & 1)], &r.q[2 * i]);
		break;

	case ISA_SHA1RNDS4:
		sha1_rounds(&r, &b, imm & 3);
		break;
	case ISA_SHA1NEXTE:
		for (i = 0; i < 4; i++)
			r.d[i] = b.d[i];
		r.d[3] += rol32_(a.d[3], 30);
		break;
	case ISA_SHA1MSG1:	/* W[t-16] ^ W[t-14] */
		r.d[3] = a.d[3] ^ a.d[1];
		r.d[2] = a.d[2] ^ a.d[0];
		r.d[1] = a.d[1] ^ b.d[3];
		r.d[0] = a.d[0] ^ b.d[2];
		break;
	case ISA_SHA1MSG2:	/* ^ W[t-3], rotated; the fourth word needs the first one of this group */
		for (i = 3; i > 0; i--)
			r.d[i] = rol32_(a.d[i] ^ b.d[i - 1], 1);
		r.d[0] = rol32_(a.d[0] ^ r.d[3], 1);
		break;
	case ISA_SHA256RNDS2:
		sha256_rounds(&r, &b, xmm0);
		break;
	case ISA_SHA256MSG1:	/* W[t-16] + sigma0(W[t-15]) */
		for (i = 0; i < 4; i++)
			r.d[i] = a.d[i] + sha256_sigma0(i < 3 ? a.d[i + 1] : b.d[0]);
		break;
	case ISA_SHA256MSG2:	/* + sigma1(W[t-2]); words 2 and 3 need words 0 and 1 of this group */
		for (i = 0; i < 4; i++)
			r.d[i] = a.d[i] + sha256_sigma1(i < 2 ? b.d[i + 2] : r.d[i - 2]);
		break;
	default:
		break;
	}
	*dst = r;
}

u64 isa_add_carry(u64 a, u64 b, unsigned int bits, bool *carry)
{
	u64 mask = ~0ULL >> (64 - bits);
	unsigned __int128 sum = (unsigned __int128)(a & mask) + (b & mask) + *carry;

	*carry = sum >> bits & 1;
	return sum & mask;
}
