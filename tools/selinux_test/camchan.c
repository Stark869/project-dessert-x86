/* camchan CONTEXT [SERVER-CONTEXT]: does what the camera service does with our IPU6 camera bridge (kernel/ipu6-channel.h). A server in Dessert's own domain (or SERVER-CONTEXT)
 * listens on an abstract SOCK_SEQPACKET socket and passes a memfd; a client in CONTEXT finds the socket in /proc/net/unix as our
 * libcamera plugin does, connects, receives the memfd and maps it.
 * The client may not write to our terminal, so it leaves its result in shared memory and the server prints it:
 * "frames-ok" or the step that was refused. Test only (tools/qemu_selinux_test.py), static, run as root. */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <unistd.h>

static int fail(const char *step) { printf("%s: %s\n", step, strerror(errno)); fflush(stdout); return 1; }
static struct result { int error; char step[60]; } *res;
static int leave(const char *step) { res->error = errno; strcpy(res->step, step); return 1; }
static int context(const char *c)
{
#ifdef NO_SELINUX	/* to try the program itself on a PC */
	return 1;
#endif
	int fd = open("/proc/self/attr/current", O_WRONLY), ok = fd >= 0 && write(fd, c, strlen(c)) == (ssize_t)strlen(c);
	if (fd >= 0) close(fd);
	return ok;
}
int main(int argc, char **argv)
{
	struct sockaddr_un a = { .sun_family = AF_UNIX };
	socklen_t len = offsetof(struct sockaddr_un, sun_path) + 1 + sprintf(a.sun_path + 1, "dessert-camtest:%d", getpid());
	char control[CMSG_SPACE(sizeof(int))] = { 0 }, byte = 'x';
	struct iovec io = { &byte, 1 };
	struct msghdr m = { .msg_iov = &io, .msg_iovlen = 1, .msg_control = control, .msg_controllen = sizeof(control) };
	if (argc < 2) return 2;
	if (!context(argc > 2 ? argv[2] : "u:r:dessert:s0")) return fail("server context");
	int s = socket(AF_UNIX, SOCK_SEQPACKET, 0), fd = memfd_create("dessert-camera-frames", MFD_CLOEXEC);
	if (s < 0 || fd < 0 || ftruncate(fd, 4096) || pwrite(fd, "frame", 5, 0) != 5 || bind(s, (void *)&a, len) || listen(s, 1)) return fail("server");
	res = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	if (res == MAP_FAILED) return fail("result memory");
	strcpy(res->step, "client left no result");
	pid_t p = fork();
	if (!p) {
		if (!context(argv[1])) return leave("client context");
		int c = socket(AF_UNIX, SOCK_SEQPACKET, 0), got = -1;
		char line[512]; int found = 0;
		FILE *f = fopen("/proc/net/unix", "r");
		if (!f) return leave("/proc/net/unix");
		while (fgets(line, sizeof(line), f)) if (strstr(line, a.sun_path + 1)) found = 1;
		fclose(f);
		if (!found) { errno = ENOENT; return leave("socket not listed"); }
		if (c < 0 || connect(c, (void *)&a, len)) return leave("connect");
		if (recvmsg(c, &m, 0) != 1) return leave("receive");
		struct cmsghdr *h = CMSG_FIRSTHDR(&m);
		if (h && h->cmsg_type == SCM_RIGHTS) memcpy(&got, CMSG_DATA(h), sizeof(int));
		if (got < 0) { errno = EACCES; return leave("frame memory not passed"); }
		char *map = mmap(NULL, 4096, PROT_READ, MAP_SHARED, got, 0);
		if (map == MAP_FAILED) return leave("map");
		errno = 0; leave(memcmp(map, "frame", 5) ? "wrong data" : "frames-ok");
		return 0;
	}
	alarm(10);
	fcntl(s, F_SETFL, O_NONBLOCK);
	for (int i = 0; i < 50; i++) {
		int c = accept(s, NULL, NULL);
		if (c >= 0) {
			struct cmsghdr *h = CMSG_FIRSTHDR(&m);
			h->cmsg_level = SOL_SOCKET; h->cmsg_type = SCM_RIGHTS; h->cmsg_len = CMSG_LEN(sizeof(int));
			memcpy(CMSG_DATA(h), &fd, sizeof(int));
			if (sendmsg(c, &m, MSG_NOSIGNAL) != 1) fail("send");
			break;
		}
		if (waitpid(p, NULL, WNOHANG) == p) { p = 0; break; }
		usleep(100000);
	}
	if (p) waitpid(p, NULL, 0);
	printf(res->error ? "%s: %s\n" : "%s\n", res->step, strerror(res->error));
	return 0;
}
