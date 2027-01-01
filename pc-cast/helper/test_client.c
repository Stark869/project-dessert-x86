// For tools/qemu_pccast_test.py: a program that is not PC Cast asks the input helper to tap the top left corner. Prints what came of it.  test_client [UID]
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>
int main(int argc, char **argv) {
    if (argc == 2 && setuid((uid_t)atoi(argv[1]))) { puts("setuid"); return 1; }
    struct sockaddr_un a = {.sun_family = AF_UNIX, .sun_path = "/dev/socket/pccast"};
    int s = socket(AF_UNIX, SOCK_SEQPACKET, 0);
    if (connect(s, (struct sockaddr *)&a, sizeof(a)) < 0) {
        memset(a.sun_path, 0, sizeof(a.sun_path));
        memcpy(a.sun_path + 1, "pccast", 6);
        if (connect(s, (struct sockaddr *)&a, offsetof(struct sockaddr_un, sun_path) + 7) < 0) { puts("nobody listens"); return 1; }
    }
    unsigned char down[6] = {0, 0, 1, 0, 1, 0}, up[6] = {2, 0, 1, 0, 1, 0}, b;
    usleep(300000);
    int sent = send(s, down, 6, MSG_NOSIGNAL) == 6 && send(s, up, 6, MSG_NOSIGNAL) == 6;
    puts(sent ? "sent" : recv(s, &b, 1, 0) <= 0 ? "refused" : "odd");
    return 0;
}
