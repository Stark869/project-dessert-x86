// SPDX-License-Identifier: GPL-2.0
/*
 * Tests the arithmetic of the instruction emulator (../isa_emu_patch/isa_emu_core.c) in an ordinary program. test_core.sh runs it.
 *
 *  - against this computer's own instructions, on random and extreme operands, for everything its processor has;
 *  - against published results: FIPS 197 (AES), FIPS 180-4 (SHA), Intel's GFNI guide;
 *  - AVX-VNNI-INT8, which few processors have, against sums worked out here in another way.
 */
#include <cpuid.h>
#include <immintrin.h>
#include <stdio.h>
#include <string.h>
#include "../isa_emu_patch/isa_emu_core.h"

typedef union isa_vec V;

static int checks, failures, skipped;

static void expect(bool ok, const char *what)
{
	checks++;
	if (!ok && failures++ < 20)
		printf("FAIL %s\n", what);
}

static u64 random64(void)		/* SplitMix64, always the same sequence */
{
	static u64 state = 20261226;
	u64 z = state += 0x9e3779b97f4a7c15ULL;

	z = (z ^ z >> 30) * 0xbf58476d1ce4e5b9ULL;
	z = (z ^ z >> 27) * 0x94d049bb133111ebULL;
	return z ^ z >> 31;
}

/* mostly random, sometimes the values where signs, carries and saturation go wrong */
static V operand(void)
{
	static const u8 edge[] = { 0x00, 0x01, 0x7f, 0x80, 0xff };
	V v;
	int i, kind = random64() % 4;

	for (i = 0; i < 4; i++)
		v.q[i] = random64();
	if (kind == 0)
		for (i = 0; i < 32; i++)
			v.b[i] = edge[random64() % 5];
	if (kind == 1)
		memset(&v, edge[random64() % 5], sizeof(v));
	return v;
}

/* ---- this processor's instructions ---- */

#define FEATURE(name) __attribute__((target(name)))
#define Y(v) _mm256_loadu_si256((const __m256i *)&(v))
#define X(v) _mm_loadu_si128((const __m128i *)&(v))
#define PUT(r) _mm256_storeu_si256((__m256i *)out, r)
#define PUTX(r) _mm_storeu_si128((__m128i *)out, r)

typedef void native_fn(V *out, V d, V a, V b, V xmm0);

#define NATIVE(fn, features, put) static FEATURE(features) void fn(V *out, V d, V a, V b, V xmm0) { (void)d; (void)a; (void)b; (void)xmm0; put; }
NATIVE(n_mulb, "avx2,gfni", PUT(_mm256_gf2p8mul_epi8(Y(a), Y(b))))
NATIVE(n_affine, "avx2,gfni", PUT(_mm256_gf2p8affine_epi64_epi8(Y(a), Y(b), 0xa5)))
NATIVE(n_affineinv, "avx2,gfni", PUT(_mm256_gf2p8affineinv_epi64_epi8(Y(a), Y(b), 0x63)))
/* The EVEX forms: processors with AVX-512 VNNI/IFMA often lack the VEX forms, and the arithmetic is the same. */
NATIVE(n_busd, "avx512vl,avx512vnni", PUT(_mm256_dpbusd_epi32(Y(d), Y(a), Y(b))))
NATIVE(n_busds, "avx512vl,avx512vnni", PUT(_mm256_dpbusds_epi32(Y(d), Y(a), Y(b))))
NATIVE(n_wssd, "avx512vl,avx512vnni", PUT(_mm256_dpwssd_epi32(Y(d), Y(a), Y(b))))
NATIVE(n_wssds, "avx512vl,avx512vnni", PUT(_mm256_dpwssds_epi32(Y(d), Y(a), Y(b))))
NATIVE(n_lo52, "avx512vl,avx512ifma", PUT(_mm256_madd52lo_epu64(Y(d), Y(a), Y(b))))
NATIVE(n_hi52, "avx512vl,avx512ifma", PUT(_mm256_madd52hi_epu64(Y(d), Y(a), Y(b))))
NATIVE(n_enc, "avx2,vaes", PUT(_mm256_aesenc_epi128(Y(a), Y(b))))
NATIVE(n_enclast, "avx2,vaes", PUT(_mm256_aesenclast_epi128(Y(a), Y(b))))
NATIVE(n_dec, "avx2,vaes", PUT(_mm256_aesdec_epi128(Y(a), Y(b))))
NATIVE(n_declast, "avx2,vaes", PUT(_mm256_aesdeclast_epi128(Y(a), Y(b))))
NATIVE(n_clmul00, "avx2,vpclmulqdq", PUT(_mm256_clmulepi64_epi128(Y(a), Y(b), 0x00)))
NATIVE(n_clmul01, "avx2,vpclmulqdq", PUT(_mm256_clmulepi64_epi128(Y(a), Y(b), 0x01)))
NATIVE(n_clmul10, "avx2,vpclmulqdq", PUT(_mm256_clmulepi64_epi128(Y(a), Y(b), 0x10)))
NATIVE(n_clmul11, "avx2,vpclmulqdq", PUT(_mm256_clmulepi64_epi128(Y(a), Y(b), 0x11)))
NATIVE(n_sha1r0, "sha", PUTX(_mm_sha1rnds4_epu32(X(a), X(b), 0)))
NATIVE(n_sha1r1, "sha", PUTX(_mm_sha1rnds4_epu32(X(a), X(b), 1)))
NATIVE(n_sha1r2, "sha", PUTX(_mm_sha1rnds4_epu32(X(a), X(b), 2)))
NATIVE(n_sha1r3, "sha", PUTX(_mm_sha1rnds4_epu32(X(a), X(b), 3)))
NATIVE(n_sha1nexte, "sha", PUTX(_mm_sha1nexte_epu32(X(a), X(b))))
NATIVE(n_sha1msg1, "sha", PUTX(_mm_sha1msg1_epu32(X(a), X(b))))
NATIVE(n_sha1msg2, "sha", PUTX(_mm_sha1msg2_epu32(X(a), X(b))))
NATIVE(n_sha256r, "sha", PUTX(_mm_sha256rnds2_epu32(X(a), X(b), X(xmm0))))
NATIVE(n_sha256m1, "sha", PUTX(_mm_sha256msg1_epu32(X(a), X(b))))
NATIVE(n_sha256m2, "sha", PUTX(_mm_sha256msg2_epu32(X(a), X(b))))

enum { HAS_GFNI, HAS_VNNI, HAS_IFMA, HAS_VAES, HAS_CLMUL, HAS_SHA, HAS_ADX, FEATURES };
static const char * const feature_names[FEATURES] = { "GFNI", "AVX-512 VNNI", "AVX-512 IFMA", "VAES", "VPCLMULQDQ", "SHA", "ADX" };
static bool has[FEATURES];

static void find_features(void)
{
	unsigned int a, b = 0, c = 0, d;
	bool avx2, avx512vl;

	__get_cpuid_count(7, 0, &a, &b, &c, &d);
	avx2 = __builtin_cpu_supports("avx2");		/* these two also ask whether the system saves the registers */
	avx512vl = __builtin_cpu_supports("avx512vl");
	has[HAS_GFNI] = avx2 && c >> 8 & 1;
	has[HAS_VAES] = avx2 && c >> 9 & 1;
	has[HAS_CLMUL] = avx2 && c >> 10 & 1;
	has[HAS_VNNI] = avx512vl && c >> 11 & 1;
	has[HAS_IFMA] = avx512vl && b >> 21 & 1;
	has[HAS_SHA] = b >> 29 & 1;
	has[HAS_ADX] = b >> 19 & 1;
}

static const struct {
	const char *name;
	int feature;
	enum isa_op op;
	native_fn *native;
	u8 imm;
	bool two_operands;		/* SSE form: the destination is the first source, 128 bits only */
} native_tests[] = {
	{ "gf2p8mulb", HAS_GFNI, ISA_GF2P8MULB, n_mulb },
	{ "gf2p8affineqb", HAS_GFNI, ISA_GF2P8AFFINEQB, n_affine, 0xa5 },
	{ "gf2p8affineinvqb", HAS_GFNI, ISA_GF2P8AFFINEINVQB, n_affineinv, 0x63 },
	{ "vpdpbusd", HAS_VNNI, ISA_DPBUSD, n_busd },
	{ "vpdpbusds", HAS_VNNI, ISA_DPBUSDS, n_busds },
	{ "vpdpwssd", HAS_VNNI, ISA_DPWSSD, n_wssd },
	{ "vpdpwssds", HAS_VNNI, ISA_DPWSSDS, n_wssds },
	{ "vpmadd52luq", HAS_IFMA, ISA_MADD52LO, n_lo52 },
	{ "vpmadd52huq", HAS_IFMA, ISA_MADD52HI, n_hi52 },
	{ "vaesenc", HAS_VAES, ISA_AESENC, n_enc },
	{ "vaesenclast", HAS_VAES, ISA_AESENCLAST, n_enclast },
	{ "vaesdec", HAS_VAES, ISA_AESDEC, n_dec },
	{ "vaesdeclast", HAS_VAES, ISA_AESDECLAST, n_declast },
	{ "vpclmulqdq 00", HAS_CLMUL, ISA_CLMULQDQ, n_clmul00, 0x00 },
	{ "vpclmulqdq 01", HAS_CLMUL, ISA_CLMULQDQ, n_clmul01, 0x01 },
	{ "vpclmulqdq 10", HAS_CLMUL, ISA_CLMULQDQ, n_clmul10, 0x10 },
	{ "vpclmulqdq 11", HAS_CLMUL, ISA_CLMULQDQ, n_clmul11, 0x11 },
	{ "sha1rnds4 0", HAS_SHA, ISA_SHA1RNDS4, n_sha1r0, 0, true },
	{ "sha1rnds4 1", HAS_SHA, ISA_SHA1RNDS4, n_sha1r1, 1, true },
	{ "sha1rnds4 2", HAS_SHA, ISA_SHA1RNDS4, n_sha1r2, 2, true },
	{ "sha1rnds4 3", HAS_SHA, ISA_SHA1RNDS4, n_sha1r3, 3, true },
	{ "sha1nexte", HAS_SHA, ISA_SHA1NEXTE, n_sha1nexte, 0, true },
	{ "sha1msg1", HAS_SHA, ISA_SHA1MSG1, n_sha1msg1, 0, true },
	{ "sha1msg2", HAS_SHA, ISA_SHA1MSG2, n_sha1msg2, 0, true },
	{ "sha256rnds2", HAS_SHA, ISA_SHA256RNDS2, n_sha256r, 0, true },
	{ "sha256msg1", HAS_SHA, ISA_SHA256MSG1, n_sha256m1, 0, true },
	{ "sha256msg2", HAS_SHA, ISA_SHA256MSG2, n_sha256m2, 0, true },
};

static void compare_with_processor(void)
{
	int t, i;

	for (t = 0; t < sizeof(native_tests) / sizeof(native_tests[0]); t++) {
		int bytes = native_tests[t].two_operands ? 16 : 32;

		if (!has[native_tests[t].feature]) {
			skipped++;
			continue;
		}
		for (i = 0; i < 20000; i++) {
			V d = operand(), a = operand(), b = operand(), xmm0 = operand(), real, ours, low;

			if (native_tests[t].two_operands)
				a = d;
			native_tests[t].native(&real, d, a, b, xmm0);
			ours = d;
			isa_vec_op(native_tests[t].op, &ours, &a, &b, &xmm0, native_tests[t].imm, bytes / 16);
			expect(!memcmp(&ours, &real, bytes), native_tests[t].name);
			/* one lane only: the same first half, the second half untouched */
			low = d;
			isa_vec_op(native_tests[t].op, &low, &a, &b, &xmm0, native_tests[t].imm, 1);
			expect(!memcmp(&low, &real, 16) && !memcmp(&low.b[16], &d.b[16], 16), native_tests[t].name);
			/* the destination may also be the second source */
			ours = b;
			if (native_tests[t].feature != HAS_VNNI && native_tests[t].feature != HAS_IFMA && !native_tests[t].two_operands) {
				isa_vec_op(native_tests[t].op, &ours, &a, &ours, &xmm0, native_tests[t].imm, 2);
				expect(!memcmp(&ours, &real, 32), native_tests[t].name);
			}
		}
	}
}

FEATURE("adx") static u64 native_add(bool adox, bool wide, u64 a, u64 b, bool *carry)
{
	u8 c = *carry;

	/* adding 7fh to c sets OF when c is 1; adding ffh sets CF. XOR clears the other flag first. */
	if (adox && wide)
		asm("addb $0x7f, %1; adoxq %2, %0; seto %1" : "+r"(a), "+q"(c) : "r"(b) : "cc");
	else if (adox)
		asm("addb $0x7f, %1; adoxl %k2, %k0; seto %1" : "+r"(a), "+q"(c) : "r"(b) : "cc");
	else if (wide)
		asm("addb $0xff, %1; adcxq %2, %0; setc %1" : "+r"(a), "+q"(c) : "r"(b) : "cc");
	else
		asm("addb $0xff, %1; adcxl %k2, %k0; setc %1" : "+r"(a), "+q"(c) : "r"(b) : "cc");
	*carry = c;
	return a;
}

static void add_with_carry(void)
{
	int i;

	for (i = 0; i < 200000; i++) {
		u64 a = operand().q[0], b = operand().q[1], ours, real;
		bool wide = i & 1, in = i & 2, c1 = in, c2 = in;
		int bits = wide ? 64 : 32;

		ours = isa_add_carry(a, b, bits, &c1);
		if (has[HAS_ADX]) {
			real = native_add(i & 4, wide, a, b, &c2);
			expect(ours == real && c1 == c2, i & 4 ? "adox" : "adcx");
		}
	}
	{
		bool c = true;

		expect(isa_add_carry(~0ULL, 0, 64, &c) == 0 && c, "all ones plus carry");
		expect(isa_add_carry(~0ULL, 0, 32, &c) == 0 && c, "32 bits: all ones plus carry");
		c = false;
		expect(isa_add_carry(~0ULL << 32 | 5, 6, 32, &c) == 11 && !c, "32 bits: the upper half is not looked at");
	}
	skipped += !has[HAS_ADX];
}

/* The 8-bit dot products by the schoolbook: products as 64-bit numbers with the signs taken off first */
static void int8_products(void)
{
	static const struct { enum isa_op op; bool as, bs; int saturate; const char *name; } t[] = {
		{ ISA_DPBSSD, 1, 1, 0, "vpdpbssd" }, { ISA_DPBSSDS, 1, 1, 1, "vpdpbssds" },
		{ ISA_DPBSUD, 1, 0, 0, "vpdpbsud" }, { ISA_DPBSUDS, 1, 0, 1, "vpdpbsuds" },
		{ ISA_DPBUUD, 0, 0, 0, "vpdpbuud" }, { ISA_DPBUUDS, 0, 0, 2, "vpdpbuuds" },
		{ ISA_DPBUSD, 0, 1, 0, "vpdpbusd" }, { ISA_DPBUSDS, 0, 1, 1, "vpdpbusds" },
	};
	int k, i, n, j;

	for (k = 0; k < 8; k++) {
		for (i = 0; i < 20000; i++) {
			V d = operand(), a = operand(), b = operand(), ours = d;

			isa_vec_op(t[k].op, &ours, &a, &b, NULL, 0, 2);
			for (n = 0; n < 8; n++) {
				long long plus = 0, minus = 0, sum;

				for (j = 0; j < 4; j++) {
					int x = a.b[4 * n + j], y = b.b[4 * n + j];
					bool negative = false;

					if (t[k].as && x > 127) { x = 256 - x; negative = !negative; }
					if (t[k].bs && y > 127) { y = 256 - y; negative = !negative; }
					*(negative ? &minus : &plus) += (long long)x * y;
				}
				sum = plus - minus + (t[k].saturate == 2 ? (long long)d.d[n] : (long long)(int)d.d[n]);
				if (t[k].saturate == 1)
					sum = sum > 2147483647LL ? 2147483647LL : sum < -2147483648LL ? -2147483648LL : sum;
				if (t[k].saturate == 2 && sum > 4294967295LL)
					sum = 4294967295LL;
				expect(ours.d[n] == (u32)sum, t[k].name);
			}
		}
	}
}

/* ---- published results, for a computer without these instructions ---- */

static V bytes16(const char *hex)
{
	V v = {};
	unsigned int x;
	int i;

	for (i = 0; i < 16 && sscanf(hex + 2 * i, "%2x", &x) == 1; i++)
		v.b[i] = v.b[16 + i] = x;
	return v;
}

static void published(void)
{
	/* FIPS 197 appendix B: round 1, and the last round. The state is given column by column. */
	V s = bytes16("193de3bea0f4e22b9ac68d2ae9f84808"), k = bytes16("a0fafe1788542cb123a339392a6c7605"), r = s, back;
	V last = bytes16("eb40f21e592e38848ba113e71bc342d2"), k10 = bytes16("d014f9a8c9ee2589e13f0cc8b6630ca6"), want;
	V zero = {}, x, y;
	u32 h1[5] = { 0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476, 0xc3d2e1f0 };
	u32 h2[8] = { 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19 };
	int i;

	isa_vec_op(ISA_AESENC, &r, &s, &k, NULL, 0, 2);
	want = bytes16("a49c7ff2689f352b6b5bea43026a5049");
	expect(!memcmp(&r, &want, 32), "FIPS 197 B: round 1");
	isa_vec_op(ISA_AESENCLAST, &r, &last, &k10, NULL, 0, 2);
	want = bytes16("3925841d02dc09fbdc118597196a0b32");
	expect(!memcmp(&r, &want, 32), "FIPS 197 B: ciphertext");
	/* and back: remove the key, undo the last round */
	for (i = 0; i < 4; i++)
		r.q[i] ^= k10.q[i];
	isa_vec_op(ISA_AESDECLAST, &back, &r, &zero, NULL, 0, 2);
	expect(!memcmp(&back, &last, 32), "aesdeclast undoes aesenclast");
	/* AESENC(s, 0) = MixColumns(t); AESDEC of ShiftRows^-1... is undone by AESENCLAST^-1 of InvMixColumns = AESDEC(AESENCLAST(v,0),0) */
	isa_vec_op(ISA_AESENC, &r, &s, &zero, NULL, 0, 2);
	isa_vec_op(ISA_AESENCLAST, &x, &r, &zero, NULL, 0, 2);
	isa_vec_op(ISA_AESDEC, &y, &x, &zero, NULL, 0, 2);
	isa_vec_op(ISA_AESENCLAST, &x, &s, &zero, NULL, 0, 2);
	expect(!memcmp(&y, &x, 32), "aesdec undoes aesenc");

	memset(&x, 0x57, 32);
	memset(&y, 0x83, 32);
	isa_vec_op(ISA_GF2P8MULB, &r, &x, &y, NULL, 0, 2);
	expect(r.b[0] == 0xc1 && r.b[31] == 0xc1, "FIPS 197, 4.2: 57 x 83 = c1");
	for (i = 0; i < 4; i++)
		y.q[i] = 0x0102040810204080ULL;		/* the identity matrix */
	memset(&x, 0x53, 32);
	isa_vec_op(ISA_GF2P8AFFINEINVQB, &r, &x, &y, NULL, 0, 2);
	expect(r.b[0] == 0xca && r.b[31] == 0xca, "FIPS 197, 4.2: inverse of 53 = ca");

	{	/* SHA-1 and SHA-256 of "abc" (FIPS 180-4 examples) with the instructions, as Intel's SHA extension paper combines them */
		static const u32 sha256_k[64] = {
			0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
			0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
			0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
			0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
			0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
			0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
			0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
			0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2 };
		V m1[20] = {}, m2[16] = {}, abcd = {}, before, e = {}, abef = {}, cdgh = {}, wk;
		int g;

		m1[0].d[3] = 0x61626380;
		m1[3].d[0] = 24;
		for (g = 4; g < 20; g++) {
			m1[g] = m1[g - 4];
			isa_vec_op(ISA_SHA1MSG1, &m1[g], &m1[g], &m1[g - 3], NULL, 0, 1);
			for (i = 0; i < 4; i++)
				m1[g].d[i] ^= m1[g - 2].d[i];
			isa_vec_op(ISA_SHA1MSG2, &m1[g], &m1[g], &m1[g - 1], NULL, 0, 1);
		}
		for (i = 0; i < 4; i++)
			abcd.d[3 - i] = h1[i];
		before = abcd;
		for (g = 0; g < 20; g++) {
			if (g) {
				e = before;
				isa_vec_op(ISA_SHA1NEXTE, &e, &e, &m1[g], NULL, 0, 1);
			} else {
				e = m1[0];
				e.d[3] += h1[4];
			}
			before = abcd;
			isa_vec_op(ISA_SHA1RNDS4, &abcd, &abcd, &e, NULL, g / 5, 1);
		}
		memset(&e, 0, sizeof(e));
		e.d[3] = h1[4];
		isa_vec_op(ISA_SHA1NEXTE, &before, &before, &e, NULL, 0, 1);
		expect(h1[0] + abcd.d[3] == 0xa9993e36 && h1[1] + abcd.d[2] == 0x4706816a && h1[2] + abcd.d[1] == 0xba3e2571 &&
		       h1[3] + abcd.d[0] == 0x7850c26c && before.d[3] == 0x9cd0d89d, "SHA-1 of abc");

		m2[0].d[0] = 0x61626380;
		m2[3].d[3] = 24;
		for (g = 4; g < 16; g++) {
			m2[g] = m2[g - 4];
			isa_vec_op(ISA_SHA256MSG1, &m2[g], &m2[g], &m2[g - 3], NULL, 0, 1);
			for (i = 0; i < 4; i++)
				m2[g].d[i] += i < 3 ? m2[g - 2].d[i + 1] : m2[g - 1].d[0];
			isa_vec_op(ISA_SHA256MSG2, &m2[g], &m2[g], &m2[g - 1], NULL, 0, 1);
		}
		abef.d[3] = h2[0]; abef.d[2] = h2[1]; abef.d[1] = h2[4]; abef.d[0] = h2[5];
		cdgh.d[3] = h2[2]; cdgh.d[2] = h2[3]; cdgh.d[1] = h2[6]; cdgh.d[0] = h2[7];
		for (i = 0; i < 64; i += 4) {
			wk.d[0] = m2[i / 4].d[0] + sha256_k[i];
			wk.d[1] = m2[i / 4].d[1] + sha256_k[i + 1];
			isa_vec_op(ISA_SHA256RNDS2, &cdgh, &cdgh, &abef, &wk, 0, 1);
			wk.d[0] = m2[i / 4].d[2] + sha256_k[i + 2];
			wk.d[1] = m2[i / 4].d[3] + sha256_k[i + 3];
			isa_vec_op(ISA_SHA256RNDS2, &abef, &abef, &cdgh, &wk, 0, 1);
		}
		expect(h2[0] + abef.d[3] == 0xba7816bf && h2[1] + abef.d[2] == 0x8f01cfea && h2[2] + cdgh.d[3] == 0x414140de &&
		       h2[3] + cdgh.d[2] == 0x5dae2223 && h2[4] + abef.d[1] == 0xb00361a3 && h2[5] + abef.d[0] == 0x96177a9c &&
		       h2[6] + cdgh.d[1] == 0xb410ff61 && h2[7] + cdgh.d[0] == 0xf20015ad, "SHA-256 of abc");
	}
}

int main(void)
{
	int f;

	isa_emu_core_init();
	find_features();
	compare_with_processor();
	add_with_carry();
	int8_products();
	published();
	for (f = 0; f < FEATURES; f++)
		if (!has[f])
			printf("not compared with hardware, this processor lacks it: %s\n", feature_names[f]);
	printf("%d checks, %d failed\n", checks, failures);
	printf(failures ? "ISA_CORE_TEST_FAIL\n" : "ISA_CORE_TEST_PASS\n");
	return failures != 0;
}
