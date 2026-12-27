// SPDX-License-Identifier: GPL-2.0
/*
 * Tests the instruction emulator from the program's side: executes every instruction it covers and compares registers, flags and
 * memory with isa_emu_core.c, which core_test.c compares with real processors. run_isa_qemu.py boots a kernel with this program as
 * /init on a virtual processor that lacks the instructions; build_test.sh builds it.
 *
 * It uses no library. On a computer that has the instructions it can also run as an ordinary program: that tests the test.
 */
#include "../isa_emu_patch/isa_emu_core.h"

typedef union isa_vec V;

/* ---- the little of a C library that is needed ---- */

static long call(long n, long a, long b, long c, long d)
{
	register long r10 asm("r10") = d;
	long r;

	asm volatile("syscall" : "=a"(r) : "a"(n), "D"(a), "S"(b), "d"(c), "r"(r10) : "rcx", "r11", "memory");
	return r;
}

void *memcpy(void *to, const void *from, unsigned long n)
{
	void *r = to;

	asm volatile("rep movsb" : "+D"(to), "+S"(from), "+c"(n) : : "memory");
	return r;
}

void *memset(void *to, int value, unsigned long n)
{
	void *r = to;

	asm volatile("rep stosb" : "+D"(to), "+c"(n) : "a"(value) : "memory");
	return r;
}

static bool same(const void *a, const void *b, int n)
{
	const u8 *x = a, *y = b;
	int i;

	for (i = 0; i < n; i++)
		if (x[i] != y[i])
			return false;
	return true;
}

static void print(const char *text)
{
	long n = 0;

	while (text[n])
		n++;
	call(1, 1, (long)text, n, 0);
}

static int failures;

static void check(const char *name, bool ok)
{
	print(ok ? "PASS " : "FAIL ");
	print(name);
	print("\n");
	failures += !ok;
}

static u64 random64(void)
{
	static u64 x = 0x2545f4914f6cdd1dULL;

	x ^= x << 13;
	x ^= x >> 7;
	return x ^= x << 17;
}

/* ---- vector instructions ---- */

/*
 * All 16 registers are loaded from `file`, one instruction runs, and all 16 are stored again: a wrong destination, a wrong source
 * and a damaged neighbour all show. RBX points into `memory`; RCX and R9 are index and base for the longer addressing forms.
 */
static struct { V reg[16]; } before, after;
static V memory[8] __attribute__((aligned(64)));

#define ALL(X) X(0) X(1) X(2) X(3) X(4) X(5) X(6) X(7) X(8) X(9) X(10) X(11) X(12) X(13) X(14) X(15)
#define LOAD(n) "vmovdqu 32*" #n "(%0), %%ymm" #n "\n"
#define STORE(n) "vmovdqu %%ymm" #n ", 32*" #n "(%1)\n"
#define CLOBBER "xmm0", "xmm1", "xmm2", "xmm3", "xmm4", "xmm5", "xmm6", "xmm7", \
		"xmm8", "xmm9", "xmm10", "xmm11", "xmm12", "xmm13", "xmm14", "xmm15"
#define RUN(text) do {								\
		register long r9 asm("r9") = (long)memory + 48;			\
										\
		asm volatile(ALL(LOAD) text "\n" ALL(STORE) : : "r"(&before), "r"(&after), "b"(memory), "c"(2L), "r"(r9) : CLOBBER, "memory"); \
	} while (0)

/* the expected registers: `dst` changed by the core, everything else as before */
static bool expect(enum isa_op op, int dst, int a, int b, u8 imm, int lanes, bool vex)
{
	V want = before.reg[dst];
	const V *second = b >= 0 ? &before.reg[b] : &memory[-b - 1];
	int i;

	isa_vec_op(op, &want, &before.reg[a], second, &before.reg[0], imm, lanes);
	if (vex && lanes == 1)
		memset(&want.b[16], 0, 16);
	for (i = 0; i < 16; i++)
		if (!same(&after.reg[i], i == dst ? &want : &before.reg[i], 32))
			return false;
	return true;
}

/* now and then the values where the saturating instructions reach their limits */
static u64 number(void)
{
	static const u64 limits[4] = { ~0ULL, 0x7fffffff7fffffffULL, 0x8000000080000000ULL, 0x807f807f807f807fULL };
	u64 r = random64();

	return r >> 60 ? random64() : limits[r & 3];
}

static void new_operands(void)
{
	bool extreme = (random64() & 3) == 0;
	u64 *p;

	for (p = (u64 *)&before; p < (u64 *)(&before + 1); p++)
		*p = extreme ? ~0ULL >> (random64() & 1) * 33 : number();
	for (p = (u64 *)memory; p < (u64 *)(memory + 8); p++)
		*p = extreme ? ~0ULL : number();
	memset(&after, 0x11, sizeof(after));
}

#define ROUNDS 40
/* memory operands for expect(): the n-th element of memory[] */
#define MEM(n) (-(n) - 1)

#define TRY(text, op, dst, a, b, imm, lanes, vex) do {				\
		new_operands();							\
		RUN(text);							\
		ok &= expect(op, dst, a, b, imm, lanes, vex);			\
	} while (0)

/* low and high register numbers, the destination as a source, a memory operand through each kind of address, both widths */
#define VEX_FORMS(name, op, i, imm) do {					\
		TRY("%{vex%} " name " " i "%%ymm3, %%ymm2, %%ymm1", op, 1, 2, 3, imm, 2, true);	\
		TRY("%{vex%} " name " " i "%%ymm14, %%ymm5, %%ymm12", op, 12, 5, 14, imm, 2, true);	\
		TRY("%{vex%} " name " " i "%%ymm7, %%ymm13, %%ymm7", op, 7, 13, 7, imm, 2, true);	\
		TRY("%{vex%} " name " " i "32(%%rbx), %%ymm9, %%ymm0", op, 0, 9, MEM(1), imm, 2, true);	\
		TRY("%{vex%} " name " " i "32(%%r9,%%rcx,8), %%ymm4, %%ymm15", op, 15, 4, MEM(3), imm, 2, true); \
		TRY("%{vex%} " name " " i "%%xmm8, %%xmm10, %%xmm6", op, 6, 10, 8, imm, 1, true);	\
		TRY("%{vex%} " name " " i "64(%%rbx), %%xmm2, %%xmm11", op, 11, 2, MEM(2), imm, 1, true);	\
	} while (0)

#define VEX_256(name, op, i, imm) do {						\
		TRY("%{vex%} " name " " i "%%ymm3, %%ymm2, %%ymm1", op, 1, 2, 3, imm, 2, true);	\
		TRY("%{vex%} " name " " i "%%ymm14, %%ymm5, %%ymm12", op, 12, 5, 14, imm, 2, true);	\
		TRY("%{vex%} " name " " i "%%ymm7, %%ymm13, %%ymm7", op, 7, 13, 7, imm, 2, true);	\
		TRY("%{vex%} " name " " i "32(%%rbx), %%ymm9, %%ymm0", op, 0, 9, MEM(1), imm, 2, true);	\
		TRY("%{vex%} " name " " i "32(%%r9,%%rcx,8), %%ymm4, %%ymm15", op, 15, 4, MEM(3), imm, 2, true); \
	} while (0)

#define SSE_FORMS(name, op, i, imm) do {					\
		TRY(name " " i "%%xmm3, %%xmm1", op, 1, 1, 3, imm, 1, false);	\
		TRY(name " " i "%%xmm12, %%xmm14", op, 14, 14, 12, imm, 1, false);	\
		TRY(name " " i "%%xmm5, %%xmm5", op, 5, 5, 5, imm, 1, false);	\
		TRY(name " " i "96(%%rbx), %%xmm9", op, 9, 9, MEM(3), imm, 1, false);	\
		TRY(name " " i "32(%%r9,%%rcx,8), %%xmm2", op, 2, 2, MEM(3), imm, 1, false); \
	} while (0)

#define TEST(label, body) do {							\
		bool ok = true;							\
		int round;							\
										\
		for (round = 0; round < ROUNDS; round++)			\
			body;							\
		check(label, ok);						\
	} while (0)

#define VEX_TEST(name, op) TEST(name, VEX_FORMS(name, op, "", 0))
#define VEX_256_TEST(name, op) TEST(name " ymm", VEX_256(name, op, "", 0))
#define SSE_TEST(name, op) TEST(name, SSE_FORMS(name, op, "", 0))

static void gfni(void)
{
	TEST("gf2p8mulb", SSE_FORMS("gf2p8mulb", ISA_GF2P8MULB, "", 0));
	TEST("gf2p8affineqb", SSE_FORMS("gf2p8affineqb", ISA_GF2P8AFFINEQB, "$0x63, ", 0x63));
	TEST("gf2p8affineinvqb", SSE_FORMS("gf2p8affineinvqb", ISA_GF2P8AFFINEINVQB, "$0xc5, ", 0xc5));
	VEX_TEST("vgf2p8mulb", ISA_GF2P8MULB);
	TEST("vgf2p8affineqb", VEX_FORMS("vgf2p8affineqb", ISA_GF2P8AFFINEQB, "$0x5a, ", 0x5a));
	TEST("vgf2p8affineinvqb", VEX_FORMS("vgf2p8affineinvqb", ISA_GF2P8AFFINEINVQB, "$0x63, ", 0x63));
}

static void vnni_ifma(void)
{
	VEX_TEST("vpdpbusd", ISA_DPBUSD);
	VEX_TEST("vpdpbusds", ISA_DPBUSDS);
	VEX_TEST("vpdpwssd", ISA_DPWSSD);
	VEX_TEST("vpdpwssds", ISA_DPWSSDS);
	VEX_TEST("vpmadd52luq", ISA_MADD52LO);
	VEX_TEST("vpmadd52huq", ISA_MADD52HI);
}

static void vnni_int8(void)
{
	VEX_TEST("vpdpbssd", ISA_DPBSSD);
	VEX_TEST("vpdpbssds", ISA_DPBSSDS);
	VEX_TEST("vpdpbsud", ISA_DPBSUD);
	VEX_TEST("vpdpbsuds", ISA_DPBSUDS);
	VEX_TEST("vpdpbuud", ISA_DPBUUD);
	VEX_TEST("vpdpbuuds", ISA_DPBUUDS);
}

static void aes_clmul(void)
{
	VEX_256_TEST("vaesenc", ISA_AESENC);
	VEX_256_TEST("vaesenclast", ISA_AESENCLAST);
	VEX_256_TEST("vaesdec", ISA_AESDEC);
	VEX_256_TEST("vaesdeclast", ISA_AESDECLAST);
	TEST("vpclmulqdq ymm 00", VEX_256("vpclmulqdq", ISA_CLMULQDQ, "$0x00, ", 0x00));
	TEST("vpclmulqdq ymm 01", VEX_256("vpclmulqdq", ISA_CLMULQDQ, "$0x01, ", 0x01));
	TEST("vpclmulqdq ymm 10", VEX_256("vpclmulqdq", ISA_CLMULQDQ, "$0x10, ", 0x10));
	TEST("vpclmulqdq ymm 11", VEX_256("vpclmulqdq", ISA_CLMULQDQ, "$0x11, ", 0x11));
}

static void sha(void)
{
	TEST("sha1rnds4 0", SSE_FORMS("sha1rnds4", ISA_SHA1RNDS4, "$0, ", 0));
	TEST("sha1rnds4 1", SSE_FORMS("sha1rnds4", ISA_SHA1RNDS4, "$1, ", 1));
	TEST("sha1rnds4 2", SSE_FORMS("sha1rnds4", ISA_SHA1RNDS4, "$2, ", 2));
	TEST("sha1rnds4 3", SSE_FORMS("sha1rnds4", ISA_SHA1RNDS4, "$3, ", 3));
	SSE_TEST("sha1nexte", ISA_SHA1NEXTE);
	SSE_TEST("sha1msg1", ISA_SHA1MSG1);
	SSE_TEST("sha1msg2", ISA_SHA1MSG2);
	SSE_TEST("sha256rnds2", ISA_SHA256RNDS2);
	SSE_TEST("sha256msg1", ISA_SHA256MSG1);
	SSE_TEST("sha256msg2", ISA_SHA256MSG2);
}

/* ---- ADCX, ADOX, RDSEED, CLFLUSHOPT ---- */

#define CF 0x001UL
#define OF 0x800UL
#define ARITHMETIC 0x8d5UL	/* OF SF ZF AF PF CF */

/* runs `text` on a (operand 0) and b (operand 2) with the flags `*flags`, and returns the flags after it */
#define WITH_FLAGS(text, a, b, flags)						\
	asm volatile("push %1\n popfq\n" text "\n pushfq\n pop %1" : "+r"(a), "+r"(flags) : "r"(b) : "cc", "memory")

static void adx(void)
{
	bool ok64 = true, ok32 = true, okmem = true;
	int i;

	for (i = 0; i < 400; i++) {
		u64 start = random64(), b = random64(), a, want, m[2] = { 0, random64() };
		unsigned long in = 0x202 | (random64() & ARITHMETIC), flags, flag;
		bool carry;

		if (i & 1) {
			start |= ~0ULL << 20;
			b |= 0xffffffff00000000ULL;
		}
#define ONE(text, b_value, bits, which, result) do {				\
			a = start;						\
			flags = in;						\
			flag = which;						\
			carry = in & flag;					\
			want = isa_add_carry(a, b_value, bits, &carry);		\
			WITH_FLAGS(text, a, b_value == m[1] ? (u64)m : b, flags);	\
			result &= a == want && (flags & ARITHMETIC) == ((in & ARITHMETIC & ~flag) | (carry ? flag : 0)); \
		} while (0)
		ONE("adcxq %2, %0", b, 64, CF, ok64);
		ONE("adoxq %2, %0", b, 64, OF, ok64);
		ONE("adcxl %k2, %k0", b, 32, CF, ok32);
		ONE("adoxl %k2, %k0", b, 32, OF, ok32);
		ONE("adcxq 8(%2), %0", m[1], 64, CF, okmem);
		ONE("adoxl 8(%2), %k0", m[1], 32, OF, okmem);
	}
	check("adcx/adox 64 bits: result, own flag, other flags", ok64);
	check("adcx/adox 32 bits", ok32);
	check("adcx/adox memory operand", okmem);
}

static void rdseed_clflushopt(void)
{
	static u8 line[256] __attribute__((aligned(64)));
	u64 seen[4] = {}, r, unused = 0;
	unsigned long flags;
	bool ok = true, narrow = true;
	int i, got = 0, tries;

	/* the real instruction may have no number ready (CF = 0) */
	for (tries = 0; got < 4 && tries < 100000; tries++) {
		r = 0;
		flags = 0x202 | (ARITHMETIC & ~CF);
		WITH_FLAGS("rdseed %0", r, unused, flags);
		if (flags & CF) {
			ok &= (flags & ARITHMETIC) == CF;
			seen[got++] = r;
		}
	}
	for (i = 1; i < 4; i++)
		ok &= seen[i] != seen[i - 1];
	check("rdseed 64 bits: different numbers, only CF set", ok && got == 4);

	for (i = 0, got = 0; got < 8 && i < 100000; i++) {
		r = ~0ULL;
		flags = 0x202;
		WITH_FLAGS("rdseed %k0", r, unused, flags);
		if (flags & CF) {
			got++;
			narrow &= r >> 32 == 0;
		}
		r = 0x1122334455667788ULL;
		flags = 0x202;
		WITH_FLAGS("rdseed %w0", r, unused, flags);
		if (flags & CF)
			narrow &= r >> 16 == 0x112233445566ULL;
	}
	check("rdseed 32 bits clears, 16 bits keeps the rest", narrow && got == 8);

	for (i = 0; i < 256; i++)
		line[i] = i * 7;
	asm volatile("clflushopt (%0)\n clflushopt 5(%0,%1,4)\n mfence" : : "r"(line), "r"(16L) : "memory");
	ok = true;
	for (i = 0; i < 256; i++)
		ok &= line[i] == (u8)(i * 7);
	check("clflushopt keeps the data", ok);
}

/* ---- what must not work ---- */

static volatile int signal_number;
static void *volatile resume;

/* The handler gets (number, siginfo, ucontext); it continues at `resume` by changing RIP in the saved registers. */
static void on_signal(int number, void *info, void *context)
{
	/* struct ucontext: flags 8, link 8, stack 24, then r8-r15, di, si, bp, bx, dx, ax, cx, sp, ip */
	((void **)((char *)context + 40))[16] = resume;
	(void)info;
	signal_number = number;
}

__attribute__((naked)) static void restorer(void)
{
	asm("mov $15, %eax\n syscall");
}

static void catch_signals(void)
{
	/* struct sigaction of the kernel: handler, flags (SIGINFO | RESTORER | NODEFER), restorer, mask */
	const struct { void *handler; unsigned long flags; void *restorer; u64 mask; } sa = { on_signal, 0x44000004UL, restorer, 0 };

	call(13, 4, (long)&sa, 0, 8);		/* SIGILL */
	call(13, 11, (long)&sa, 0, 8);		/* SIGSEGV */
}

#define SIGNAL_OF(text) ({							\
		signal_number = 0;						\
		asm volatile("lea 1f(%%rip), %%rax\n mov %%rax, %0\n" text "\n1:"	\
			     : "=m"(resume) : "b"(8L) : "rax", "memory", "cc", CLOBBER);	\
		signal_number;							\
	})

static void refusals(void)
{
	V kept, now;

	catch_signals();
	check("ud2 is still SIGILL", SIGNAL_OF("ud2") == 4);
	check("unreadable operand is SIGSEGV", SIGNAL_OF("%{vex%} vaesenc (%%rbx), %%ymm1, %%ymm1") == 11 &&
	      SIGNAL_OF("sha256msg1 (%%rbx), %%xmm1") == 11 && SIGNAL_OF("adcxq (%%rbx), %%rax") == 11);
	if (call(39, 0, 0, 0, 0) != 1)		/* QEMU's own processor never looks at the address of CLFLUSH */
		check("clflushopt on an unmapped address is SIGSEGV", SIGNAL_OF("clflushopt (%%rbx)") == 11);
	check("a register with F3 0F 38 C8 is SIGILL", SIGNAL_OF(".byte 0xf3, 0x0f, 0x38, 0xc8, 0xc1") == 4);
	check("vaesenc with a 66 in front is SIGILL", SIGNAL_OF(".byte 0x66, 0xc4, 0xe2, 0x75, 0xdc, 0xc9") == 4);

	/* registers survive a system call and other programs after they were written by the emulator */
	new_operands();
	asm volatile("vmovdqu %1, %%ymm6\n %{vex%} vaesenc %%ymm6, %%ymm6, %%ymm6\n vmovdqu %%ymm6, %0" : "=m"(kept) : "m"(before.reg[0]) : "xmm6");
	asm volatile("vmovdqu %2, %%ymm6\n %{vex%} vaesenc %%ymm6, %%ymm6, %%ymm6\n mov $24, %%eax\n syscall\n mov $24, %%eax\n syscall\n"
		     "vmovdqu %%ymm6, %0" : "=m"(now), "=m"(after) : "m"(before.reg[0]) : "rax", "rcx", "r11", "xmm6");
	check("the result survives system calls", same(&kept, &now, 32));
}

/* Two processes on the same processors, each checking its own registers while both are being switched */
static void two_processes(void)
{
	long child, waited;
	int status = 1, i;
	V start, want, now;

	child = call(57, 0, 0, 0, 0);
	for (i = 0; i < 4; i++)
		start.q[i] = random64() ^ (child ? 0x0123456789abcdefULL : 0);
	want = start;
	for (i = 0; i < 3000; i++)
		isa_vec_op(ISA_AESENC, &want, &want, &want, 0, 0, 2);
	i = 3000;
	asm volatile("vmovdqu %2, %%ymm11\n1: %{vex%} vaesenc %%ymm11, %%ymm11, %%ymm11\n dec %1\n jnz 1b\n vmovdqu %%ymm11, %0"
		     : "=m"(now), "+r"(i) : "m"(start) : "xmm11", "cc");
	if (!child)
		call(60, !same(&want, &now, 32), 0, 0, 0);
	waited = call(61, child, (long)&status, 0, 0);
	check("two processes at once keep their registers", same(&want, &now, 32) && waited == child && status == 0);
}

__attribute__((used)) static void run(long *stack)
{
	/* with an argument: only the groups a processor without AVX-VNNI/IFMA in their VEX forms can run (testing the test) */
	bool all = stack[0] < 2;

	isa_emu_core_init();
	gfni();
	if (all) {
		vnni_ifma();
		vnni_int8();
	}
	aes_clmul();
	sha();
	adx();
	rdseed_clflushopt();
	refusals();
	two_processes();
	print(failures ? "ISA_EMU_TEST_FAIL\n" : "ISA_EMU_TEST_PASS\n");
	if (call(39, 0, 0, 0, 0) == 1)			/* /init: switch the virtual computer off */
		call(169, 0xfee1dead, 0x28121969, 0x4321fedc, 0);
	call(231, failures != 0, 0, 0, 0);
}

__attribute__((naked)) void _start(void)
{
	asm("xor %ebp, %ebp\n mov %rsp, %rdi\n and $-64, %rsp\n call run");
}
