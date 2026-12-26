/* The /init of run_ashmem_qemu.py: ashmem's calls on a memfd, made as a 64-bit and as a 32-bit program does. Prints "WAY WHAT: ANSWER". */
#define _GNU_SOURCE
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <unistd.h>

#define NR(dir, n, size) _IOC(dir, 0x77, n, size)
#define W _IOC_WRITE
#define R _IOC_READ
#define N _IOC_NONE

static union { char text[300]; unsigned long number; unsigned int half[2]; } answer;	/* below 4 GB, where 32-bit programs live */
static int narrow;									/* 1: as a 32-bit program */
static const char *way;

/* the kernel's answer: a number, or -errno */
static long number(int fd, unsigned int cmd, unsigned long arg)
{
	int ret;

	if (narrow)
		asm volatile("int $0x80" : "=a"(ret) : "a"(54), "b"(fd), "c"(cmd), "d"(arg) : "memory", "r8", "r9", "r10", "r11");
	else
		asm volatile("syscall" : "=a"(ret) : "a"(SYS_ioctl), "D"(fd), "S"(cmd), "d"(arg) : "memory", "rcx", "r11");
	return ret;
}

static void say(const char *what, long ret) { printf("%s %s: %ld\n", way, what, ret); }

static void name(const char *what, const char *given)
{
	int fd = memfd_create(given, 0);
	long ret;

	memset(&answer, '#', sizeof(answer));
	ret = number(fd, NR(R, 2, 256), (unsigned long)&answer);
	printf("%s %s: %ld, %zu characters, %s, %s\n", way, what, ret, strnlen(answer.text, 300),
	       !strncmp(answer.text, given, strnlen(answer.text, 300)) ? "right" : "wrong",
	       answer.text[strnlen(answer.text, 299) + 1] == '#' ? "nothing behind it" : "something behind it");
	close(fd);
}

static void all(void)
{
	int width = narrow ? 4 : 8, fd = memfd_create("bitmap", MFD_ALLOW_SEALING), plain = memfd_create("no seals", 0), file;
	unsigned int set_prot = NR(W, 5, width);
	struct stat st;
	char *before;

	ftruncate(fd, 12288);
	fstat(fd, &st);
	before = mmap(0, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);

	say("size", number(fd, NR(N, 4, 0), 0));
	name("name", "bitmap");
	name("empty name", "");
	name("name with memfd: in it", "memfd:x");
	name("longest name", "0123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789"
	     "0123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789"
	     "0123456789012345678901234567890123456789012345678");
	say("name to a bad address", number(fd, NR(R, 2, 256), 16));

	memset(&answer, 0xff, sizeof(answer));
	say("id", number(fd, NR(R, 11, width), (unsigned long)&answer));
	printf("%s id is the inode: %s\n", way, (narrow ? answer.half[0] == (unsigned int)st.st_ino && answer.half[1] == ~0u : answer.number == st.st_ino) ? "yes" : "no");
	say("id to a bad address", number(fd, NR(R, 11, width), 16));

	say("access", number(fd, NR(N, 6, 0), 0));
	say("keep all access", number(fd, set_prot, PROT_READ | PROT_WRITE));
	say("access after that", number(fd, NR(N, 6, 0), 0));
	say("forbid writing", number(fd, set_prot, PROT_READ));
	say("access after that", number(fd, NR(N, 6, 0), 0));
	say("forbid it again", number(fd, set_prot, PROT_READ));
	say("allow it again", number(fd, set_prot, PROT_READ | PROT_WRITE));
	*before = 1;
	printf("%s the old mapping can be written, a new one is %s\n", way,
	       mmap(0, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0) == MAP_FAILED ? "refused" : "allowed");
	say("access of one that cannot be sealed", number(plain, NR(N, 6, 0), 0));
	say("forbid writing there", number(plain, set_prot, PROT_READ));

	say("pin", number(fd, NR(W, 7, 8), (unsigned long)&answer));
	say("unpin", number(fd, NR(W, 8, 8), (unsigned long)&answer));
	say("is it pinned", number(fd, NR(N, 9, 0), 0));
	say("set the name", number(fd, NR(W, 1, 256), (unsigned long)&answer));
	say("set the size", number(fd, NR(W, 3, width), 4096));
	say("purge as root", number(fd, NR(N, 10, 0), 0));
	fflush(stdout);
	if (!fork()) {
		setuid(1000);
		say("purge as an app", number(fd, NR(N, 10, 0), 0));
		fflush(stdout);
		_exit(0);
	}
	wait(0);
	say("no such call", number(fd, NR(N, 12, 0), 0));
	say("right number, wrong width", number(fd, NR(W, 5, 2), PROT_READ));
	file = open("/tmp/file", O_CREAT | O_RDWR, 0600);
	say("size of a file that is no memfd", number(file, NR(N, 4, 0), 0));
	close(fd), close(plain), close(file);
}

int main(void)
{
	mkdir("/tmp", 0755);
	mount("tmpfs", "/tmp", "tmpfs", 0, 0);
	way = "64", all();
	narrow = 1, way = "32", all();
	printf("GUEST_DONE\n");
	fflush(stdout);
	sync();
	reboot(RB_POWER_OFF);
}
