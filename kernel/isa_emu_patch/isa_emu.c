// SPDX-License-Identifier: GPL-2.0
/*
 * Instructions Google's Android build uses and older processors do not have, done in software when a program runs into one.
 *
 * Google compiles for a newer processor than many supported laptops have. Such an instruction raises #UD; traps.c asks
 * isa_emu_handle_ud() before it sends SIGILL. Covered: GFNI, AVX-VNNI (also INT8), AVX-IFMA, 256-bit VAES and VPCLMULQDQ, SHA,
 * ADCX/ADOX, RDSEED and CLFLUSHOPT. Not covered: AVX-512 (EVEX) and AMX.
 *
 * The operands are read from and written to the processor's own vector registers, as KVM does (fpregs_lock_and_load()), so the
 * upper half of a register follows the hardware's rules by itself: a VEX instruction clears it, an SSE one keeps it.
 *
 * "noisaemu" on the kernel command line turns it off.
 */
#include <linux/atomic.h>
#include <linux/dcache.h>
#include <linux/file.h>
#include <linux/fs.h>
#include <linux/init.h>
#include <linux/mm.h>
#include <linux/random.h>
#include <linux/sched/signal.h>
#include <linux/slab.h>
#include <linux/spinlock.h>
#include <linux/string.h>
#include <linux/uaccess.h>
#include <asm/asm.h>
#include <asm/cpufeature.h>
#include <asm/fpu/api.h>
#include <asm/insn.h>
#include <asm/insn-eval.h>
#include <asm/ptrace.h>
#include "isa_emu_core.h"

bool isa_emu_handle_ud(struct pt_regs *regs);

static bool isa_emu_off __ro_after_init;

static int __init isa_emu_param(char *unused)
{
	isa_emu_off = true;
	return 1;
}
__setup("noisaemu", isa_emu_param);

static int __init isa_emu_init(void)
{
	isa_emu_core_init();
	return 0;
}
early_initcall(isa_emu_init);

/* ---- which instruction is it ---- */

enum { NP, P66, PF3, PF2 };		/* the mandatory prefix, numbered like VEX.pp */
enum { SSE = 1, VEX = 2, BOTH = SSE | VEX };
enum { W0, W1, WIG };
enum { L_ANY, L256 };			/* L256: the 128-bit form exists in every processor that gets here */

static const struct encoding {
	u8 op, map, prefix, opcode, form, w, l;	/* map 2 = 0F 38, map 3 = 0F 3A (with an immediate byte). w and l: VEX form only */
} encodings[] = {
	{ ISA_GF2P8MULB,	2, P66, 0xcf, BOTH, W0 },
	{ ISA_GF2P8AFFINEQB,	3, P66, 0xce, BOTH, W1 },
	{ ISA_GF2P8AFFINEINVQB,	3, P66, 0xcf, BOTH, W1 },
	{ ISA_DPBUSD,		2, P66, 0x50, VEX, W0 },
	{ ISA_DPBUSDS,		2, P66, 0x51, VEX, W0 },
	{ ISA_DPWSSD,		2, P66, 0x52, VEX, W0 },
	{ ISA_DPWSSDS,		2, P66, 0x53, VEX, W0 },
	{ ISA_DPBSSD,		2, PF2, 0x50, VEX, W0 },
	{ ISA_DPBSSDS,		2, PF2, 0x51, VEX, W0 },
	{ ISA_DPBSUD,		2, PF3, 0x50, VEX, W0 },
	{ ISA_DPBSUDS,		2, PF3, 0x51, VEX, W0 },
	{ ISA_DPBUUD,		2, NP,  0x50, VEX, W0 },
	{ ISA_DPBUUDS,		2, NP,  0x51, VEX, W0 },
	{ ISA_MADD52LO,		2, P66, 0xb4, VEX, W1 },
	{ ISA_MADD52HI,		2, P66, 0xb5, VEX, W1 },
	{ ISA_AESENC,		2, P66, 0xdc, VEX, WIG, L256 },
	{ ISA_AESENCLAST,	2, P66, 0xdd, VEX, WIG, L256 },
	{ ISA_AESDEC,		2, P66, 0xde, VEX, WIG, L256 },
	{ ISA_AESDECLAST,	2, P66, 0xdf, VEX, WIG, L256 },
	{ ISA_CLMULQDQ,		3, P66, 0x44, VEX, WIG, L256 },
	{ ISA_SHA1NEXTE,	2, NP,  0xc8, SSE },
	{ ISA_SHA1MSG1,		2, NP,  0xc9, SSE },
	{ ISA_SHA1MSG2,		2, NP,  0xca, SSE },
	{ ISA_SHA256RNDS2,	2, NP,  0xcb, SSE },
	{ ISA_SHA256MSG1,	2, NP,  0xcc, SSE },
	{ ISA_SHA256MSG2,	2, NP,  0xcd, SSE },
	{ ISA_SHA1RNDS4,	3, NP,  0xcc, SSE },
	{ ISA_ADCX,		2, P66, 0xf6, SSE },
	{ ISA_ADOX,		2, PF3, 0xf6, SSE },
};

static const char * const op_names[ISA_OPS] = {
	[ISA_GF2P8MULB] = "gf2p8mulb", [ISA_GF2P8AFFINEQB] = "gf2p8affineqb", [ISA_GF2P8AFFINEINVQB] = "gf2p8affineinvqb",
	[ISA_DPBUSD] = "vpdpbusd", [ISA_DPBUSDS] = "vpdpbusds", [ISA_DPWSSD] = "vpdpwssd", [ISA_DPWSSDS] = "vpdpwssds",
	[ISA_DPBSSD] = "vpdpbssd", [ISA_DPBSSDS] = "vpdpbssds", [ISA_DPBSUD] = "vpdpbsud", [ISA_DPBSUDS] = "vpdpbsuds",
	[ISA_DPBUUD] = "vpdpbuud", [ISA_DPBUUDS] = "vpdpbuuds", [ISA_MADD52LO] = "vpmadd52luq", [ISA_MADD52HI] = "vpmadd52huq",
	[ISA_AESENC] = "vaesenc", [ISA_AESENCLAST] = "vaesenclast", [ISA_AESDEC] = "vaesdec", [ISA_AESDECLAST] = "vaesdeclast",
	[ISA_CLMULQDQ] = "vpclmulqdq", [ISA_SHA1RNDS4] = "sha1rnds4", [ISA_SHA1NEXTE] = "sha1nexte", [ISA_SHA1MSG1] = "sha1msg1",
	[ISA_SHA1MSG2] = "sha1msg2", [ISA_SHA256RNDS2] = "sha256rnds2", [ISA_SHA256MSG1] = "sha256msg1", [ISA_SHA256MSG2] = "sha256msg2",
	[ISA_ADCX] = "adcx", [ISA_ADOX] = "adox", [ISA_RDSEED] = "rdseed", [ISA_CLFLUSHOPT] = "clflushopt",
};

struct request {
	enum isa_op op;
	bool vex;
	u8 lanes;
	u8 reg, vvvv, rm;		/* vector register numbers; rm only when the operand is not in memory */
	bool memory;
	u8 rex_w;
};

/* The last of F2/F3 decides, and 66 counts only without them. LOCK makes all of these instructions invalid. */
static int mandatory_prefix(struct insn *insn)
{
	bool opsize = false;
	int i, rep = NP;
	insn_byte_t p;

	for_each_insn_prefix(insn, i, p) {
		if (p == 0xf0)
			return -EINVAL;
		if (p == 0x66)
			opsize = true;
		else if (p == 0xf2)
			rep = PF2;
		else if (p == 0xf3)
			rep = PF3;
	}
	return rep ? rep : opsize ? P66 : NP;
}

static bool classify(struct insn *insn, struct request *rq)
{
	int map, prefix = mandatory_prefix(insn), opcode, i;
	bool vex_w = false;
	u8 rex;

	if (prefix < 0)
		return false;
	memset(rq, 0, sizeof(*rq));
	rq->lanes = 1;
	rq->vex = insn->vex_prefix.nbytes != 0;

	if (rq->vex) {
		const u8 *v = insn->vex_prefix.bytes;

		/* only C4 can name the maps 0F 38 and 0F 3A; 62 is EVEX. 66, F2, F3 or REX in front of VEX is invalid. */
		if (insn->vex_prefix.nbytes != 3 || v[0] != 0xc4 || prefix != NP || insn->rex_prefix.nbytes || insn->opcode.nbytes != 1)
			return false;
		/* R, X and B are stored inverted in the top bits. The decoder's helpers for addresses only know REX: hand them over. */
		rex = 0x40 | (~v[1] >> 5 & 7);
		insn->rex_prefix.value = rex;
		insn->rex_prefix.nbytes = 1;
		map = v[1] & 0x1f;
		prefix = v[2] & 3;
		vex_w = v[2] >> 7;
		rq->lanes = v[2] & 4 ? 2 : 1;
		rq->vvvv = ~v[2] >> 3 & 15;
		opcode = insn->opcode.bytes[0];
	} else {
		if (insn->rex_prefix.nbytes > 1 || insn->opcode.bytes[0] != 0x0f)
			return false;				/* two bytes: REX2 */
		rex = insn->rex_prefix.nbytes ? insn->rex_prefix.value : 0;
		rq->rex_w = rex >> 3 & 1;
		rq->memory = X86_MODRM_MOD(insn->modrm.value) != 3;
		if (insn->opcode.nbytes == 2 && X86_MODRM_REG(insn->modrm.value) == 7) {
			/* with F3 0F C7 /7 is RDPID; in memory it is another instruction. 0F AE /7 without 66 is CLFLUSH. */
			if (insn->opcode.bytes[1] == 0xc7 && !rq->memory && (prefix == NP || prefix == P66))
				rq->op = ISA_RDSEED;
			else if (insn->opcode.bytes[1] == 0xae && rq->memory && prefix == P66)
				rq->op = ISA_CLFLUSHOPT;
			return rq->op != ISA_NONE;
		}
		if (insn->opcode.nbytes != 3)
			return false;
		map = insn->opcode.bytes[1] == 0x38 ? 2 : insn->opcode.bytes[1] == 0x3a ? 3 : 0;
		opcode = insn->opcode.bytes[2];
	}

	rq->memory = X86_MODRM_MOD(insn->modrm.value) != 3;
	rq->reg = X86_MODRM_REG(insn->modrm.value) | (rex & 4) << 1;
	rq->rm = X86_MODRM_RM(insn->modrm.value) | (rex & 1) << 3;
	if (!rq->vex)
		rq->vvvv = rq->reg;

	for (i = 0; i < ARRAY_SIZE(encodings); i++) {
		const struct encoding *e = &encodings[i];

		if (e->opcode != opcode || e->map != map || e->prefix != prefix || !(e->form & (rq->vex ? VEX : SSE)))
			continue;
		if (rq->vex && ((e->w != WIG && e->w != (vex_w ? W1 : W0)) || (e->l == L256 && rq->lanes != 2)))
			return false;
		rq->op = e->op;
		return true;
	}
	return false;
}

/* ---- the processor's vector registers; only between fpregs_lock_and_load() and fpregs_unlock() ---- */

#define EACH_REG(X) X(0) X(1) X(2) X(3) X(4) X(5) X(6) X(7) X(8) X(9) X(10) X(11) X(12) X(13) X(14) X(15)

static void read_vec(int reg, union isa_vec *v, bool ymm)
{
	switch (reg | ymm << 4) {
#define READ_XMM(n) case n: asm volatile("movdqu %%xmm" #n ", %0" : "=m" (*v)); break;
#define READ_YMM(n) case n + 16: asm volatile("vmovdqu %%ymm" #n ", %0" : "=m" (*v)); break;
	EACH_REG(READ_XMM)
	EACH_REG(READ_YMM)
	}
}

static void write_vec(int reg, const union isa_vec *v, bool vex, int lanes)
{
	switch (reg | (vex ? lanes : 0) << 4) {
#define WRITE_SSE(n) case n: asm volatile("movdqu %0, %%xmm" #n : : "m" (*v)); break;
#define WRITE_XMM(n) case n + 16: asm volatile("vmovdqu %0, %%xmm" #n : : "m" (*v)); break;
#define WRITE_YMM(n) case n + 32: asm volatile("vmovdqu %0, %%ymm" #n : : "m" (*v)); break;
	EACH_REG(WRITE_SSE)
	EACH_REG(WRITE_XMM)
	EACH_REG(WRITE_YMM)
	}
}

static void vector_op(const struct request *rq, union isa_vec *operand, u8 imm)
{
	union isa_vec dst = {}, a = {}, xmm0 = {};
	bool ymm = rq->lanes == 2;

	fpregs_lock_and_load();
	read_vec(rq->reg, &dst, ymm);
	read_vec(rq->vvvv, &a, ymm);
	if (!rq->memory)
		read_vec(rq->rm, operand, ymm);
	if (rq->op == ISA_SHA256RNDS2)
		read_vec(0, &xmm0, false);
	isa_vec_op(rq->op, &dst, &a, operand, &xmm0, imm, rq->lanes);
	write_vec(rq->reg, &dst, rq->vex, rq->lanes);
	fpregs_unlock();
}

/* ---- the instructions on general registers and memory ---- */

static unsigned long *gpr(struct pt_regs *regs, int offset)
{
	return offset < 0 ? NULL : (unsigned long *)((char *)regs + offset);
}

static bool add_carry(struct insn *insn, struct pt_regs *regs, const struct request *rq, u64 operand)
{
	unsigned long flag = rq->op == ISA_ADCX ? X86_EFLAGS_CF : X86_EFLAGS_OF;
	unsigned long *dst = gpr(regs, insn_get_modrm_reg_off(insn, regs));
	bool carry = regs->flags & flag;

	if (!dst)
		return false;
	/* a 32-bit result clears the upper half of the register, like every 32-bit operation */
	*dst = isa_add_carry(*dst, operand, rq->rex_w ? 64 : 32, &carry);
	regs->flags = (regs->flags & ~flag) | (carry ? flag : 0);
	return true;
}

static bool rdseed(struct insn *insn, struct pt_regs *regs, const struct request *rq)
{
	unsigned long *dst = gpr(regs, insn_get_modrm_rm_off(insn, regs));

	if (!dst)
		return false;
	insn_assign_reg(dst, get_random_u64(), rq->rex_w ? 8 : mandatory_prefix(insn) == P66 ? 2 : 4);
	/* CF = 1: there was a number. The other arithmetic flags are cleared. */
	regs->flags &= ~(X86_EFLAGS_OF | X86_EFLAGS_SF | X86_EFLAGS_ZF | X86_EFLAGS_AF | X86_EFLAGS_PF);
	regs->flags |= X86_EFLAGS_CF;
	return true;
}

/* CLFLUSH does the same as CLFLUSHOPT, only with stricter ordering, and every x86-64 processor has it. */
static bool flush_line(const void __user *addr)
{
	if (!user_access_begin(addr, 1))
		return false;
	asm goto("1: clflush %0\n" _ASM_EXTABLE_UA(1b, %l[fault]) : : "m" (*(const char __force *)addr) : : fault);
	user_access_end();
	return true;
fault:
	user_access_end();
	return false;
}

/* ---- statistics: which files need the emulator most (dmesg, every 2^20 instructions) ---- */

#define SAMPLE		61		/* only every 61st instruction is looked up (that takes a lock); prime, so loops do not fall in step */
#define REPORT		(1UL << 20)
#define NAMES		64

static struct usage {
	char name[96];
	enum isa_op op;
	unsigned long hits;
} usage[NAMES];
static DEFINE_SPINLOCK(usage_lock);

static void sample(unsigned long ip, enum isa_op op)
{
	struct file *file = NULL;
	struct vm_area_struct *vma;
	char *buf, *path;
	int i;

	buf = kmalloc(PATH_MAX, GFP_KERNEL);
	if (!buf)
		return;
	mmap_read_lock(current->mm);
	vma = vma_lookup(current->mm, ip);
	if (vma && vma->vm_file)
		file = get_file(vma->vm_file);
	mmap_read_unlock(current->mm);
	path = file ? d_path(&file->f_path, buf, PATH_MAX) : current->comm;
	if (IS_ERR(path))
		path = "?";

	spin_lock(&usage_lock);
	for (i = 0; i < NAMES; i++) {
		struct usage *u = &usage[i];

		if (!u->hits) {
			strscpy(u->name, path, sizeof(u->name));
			u->op = op;
		} else if (u->op != op || strncmp(u->name, path, sizeof(u->name) - 1)) {
			continue;
		}
		u->hits++;
		break;
	}
	spin_unlock(&usage_lock);
	if (file)
		fput(file);
	kfree(buf);
}

static void report(unsigned long total)
{
	unsigned long limit = ULONG_MAX;
	int line, i;

	pr_info("isa_emu: %lu instructions emulated\n", total);
	/* the 16 largest entries, largest first; entries with the same count share a turn */
	for (line = 0; line < 16;) {
		unsigned long best = 0;

		for (i = 0; i < NAMES; i++)
			if (READ_ONCE(usage[i].hits) < limit)
				best = max(best, READ_ONCE(usage[i].hits));
		if (!best)
			break;
		for (i = 0; i < NAMES && line < 16; i++) {
			if (READ_ONCE(usage[i].hits) != best)
				continue;
			pr_info("isa_emu_prof: ~%lu %s %s\n", best * SAMPLE, op_names[usage[i].op], usage[i].name);
			line++;
		}
		limit = best;
	}
}

static void count(unsigned long ip, enum isa_op op)
{
	static atomic_long_t total;
	unsigned long n = atomic_long_inc_return(&total);

	if (n % SAMPLE == 0)
		sample(ip, op);
	if (n % REPORT == 0)
		report(n);
}

/* ---- the entry from the #UD handler ---- */

/*
 * True when the instruction is dealt with: done, or its memory operand was not readable and SIGSEGV is on its way. Runs with
 * interrupts on, because reading the program's memory may sleep.
 */
bool isa_emu_handle_ud(struct pt_regs *regs)
{
	unsigned char code[MAX_INSN_SIZE];
	union isa_vec operand = {};
	unsigned long ip = regs->ip;
	void __user *addr = NULL;
	struct request rq;
	struct insn insn;
	bool done = true;
	int n;

	if (isa_emu_off || !user_mode(regs))
		return false;
	n = insn_fetch_from_user(regs, code);
	if (n <= 0 || !insn_decode_from_regs(&insn, regs, code, n) || !classify(&insn, &rq))
		return false;
	if (rq.vex && !cpu_feature_enabled(X86_FEATURE_AVX))
		return false;

	if (rq.memory) {
		int size = rq.op == ISA_ADCX || rq.op == ISA_ADOX ? (rq.rex_w ? 8 : 4) : 16 * rq.lanes;

		addr = insn_get_addr_ref(&insn, regs);
		if (addr == (void __user *)-1L)
			return false;
		if (rq.op == ISA_CLFLUSHOPT ? !flush_line(addr) : copy_from_user(&operand, addr, size) != 0) {
			force_sig_fault(SIGSEGV, SEGV_MAPERR, addr);
			return true;
		}
	}

	switch (rq.op) {
	case ISA_ADCX:
	case ISA_ADOX:
		if (!rq.memory) {
			unsigned long *src = gpr(regs, insn_get_modrm_rm_off(&insn, regs));

			if (!src)
				return false;
			operand.q[0] = *src;
		}
		done = add_carry(&insn, regs, &rq, operand.q[0]);
		break;
	case ISA_RDSEED:
		done = rdseed(&insn, regs, &rq);
		break;
	case ISA_CLFLUSHOPT:
		break;
	default:
		vector_op(&rq, &operand, insn.immediate.value);
	}
	if (!done)
		return false;
	regs->ip = ip + insn.length;
	count(ip, rq.op);
	return true;
}
