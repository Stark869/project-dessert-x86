/* SPDX-License-Identifier: GPL-2.0 */
/*
 * The arithmetic of the vector instructions Dessert emulates, without anything of the kernel in it: the same file is part of the
 * kernel and of kernel/isa_emu_test, where it is compared with the instructions of a real processor.
 */
#ifndef ISA_EMU_CORE_H
#define ISA_EMU_CORE_H

#ifdef __KERNEL__
#include <linux/types.h>
#else
#include <stdbool.h>
#include <stdint.h>
typedef uint8_t u8;
typedef uint16_t u16;
typedef uint32_t u32;
typedef uint64_t u64;
typedef int8_t s8;
typedef int16_t s16;
typedef int32_t s32;
typedef int64_t s64;
#endif

/* One XMM (first half) or YMM register. x86 is little endian, so element 0 is the lowest one, as in Intel's manual. */
union isa_vec {
	u8 b[32];
	s8 sb[32];
	s16 sw[16];
	u32 d[8];
	u64 q[4];
};

enum isa_op {
	ISA_NONE,
	/* GFNI */
	ISA_GF2P8MULB, ISA_GF2P8AFFINEQB, ISA_GF2P8AFFINEINVQB,
	/* AVX-VNNI, and AVX-VNNI-INT8 (the letters: signedness of the first and the second source) */
	ISA_DPBUSD, ISA_DPBUSDS, ISA_DPWSSD, ISA_DPWSSDS,
	ISA_DPBSSD, ISA_DPBSSDS, ISA_DPBSUD, ISA_DPBSUDS, ISA_DPBUUD, ISA_DPBUUDS,
	/* AVX-IFMA */
	ISA_MADD52LO, ISA_MADD52HI,
	/* 256-bit VAES and VPCLMULQDQ */
	ISA_AESENC, ISA_AESENCLAST, ISA_AESDEC, ISA_AESDECLAST, ISA_CLMULQDQ,
	/* SHA */
	ISA_SHA1RNDS4, ISA_SHA1NEXTE, ISA_SHA1MSG1, ISA_SHA1MSG2, ISA_SHA256RNDS2, ISA_SHA256MSG1, ISA_SHA256MSG2,
	/* no vectors: these are done in isa_emu.c */
	ISA_ADCX, ISA_ADOX, ISA_RDSEED, ISA_CLFLUSHOPT,
	ISA_OPS
};

/* Fills the AES and inverse tables. Call it once, before isa_vec_op(). */
void isa_emu_core_init(void);

/*
 * dst = op(dst, a, b, imm) on `lanes` 128-bit lanes (1 or 2). `a` is the first source (VEX.vvvv; the destination itself in the
 * two-operand SSE forms), `b` the second (ModRM r/m). `xmm0` is only read by SHA256RNDS2. dst may be the same object as a or b.
 */
void isa_vec_op(enum isa_op op, union isa_vec *dst, const union isa_vec *a, const union isa_vec *b,
		const union isa_vec *xmm0, u8 imm, unsigned int lanes);

/* ADCX/ADOX: returns a + b + *carry in `bits` (32 or 64) bits and leaves the carry out in *carry. */
u64 isa_add_carry(u64 a, u64 b, unsigned int bits, bool *carry);

#endif
