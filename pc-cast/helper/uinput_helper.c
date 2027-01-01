// PC Cast root uinput helper.
//
// Creates a virtual absolute-pointer device on /dev/uinput (ABS_X/ABS_Y range 0..32767, BTN_TOUCH), binds a
// SOCK_SEQPACKET unix socket, and for each 6-byte opcode from the laptop "PC Cast" app injects the matching input
// event sequence. The opcode wire format and the event ordering are the Java authorities:
//   opcode:  Proto.encodeInject  -> [u8 action][u8 pid][u16 absX LE][u16 absY LE]   (pc-cast/common/.../Proto.java)
//   events:  UinputEvents.gesture                                                   (pc-cast/common/.../UinputEvents.java)
// Keep this file in step with those.
//
// Runs as root from the boot service wired in usb/hook.sh (usb/pccast_install.sh becomes it):  pc-cast-uinput-helper APPID
// APPID is PC Cast's app id. Only that app is listened to, in every user of the laptop: a tap can answer any question Android asks, so
// no other app may have this socket. It only ever moves/clicks the pointer and accepts no other commands.
//
// Socket path: /dev/socket/pccast (created 0666, the check above decides); if that directory is not writable (SELinux blocking) it
// falls back to the abstract name "\0pccast".

#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <linux/uinput.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

#define ABS_MAX_VAL 32767

// Keep these in step with org.dessert86.pccast.Proto.
enum { ACTION_DOWN = 0, ACTION_MOVE = 1, ACTION_UP = 2 };

static int emit(int fd, uint16_t type, uint16_t code, int32_t value) {
    struct input_event ev;
    memset(&ev, 0, sizeof(ev));
    // input_event has a timeval; the kernel fills it on SYN if left zero, which is fine for injection.
    ev.type = type;
    ev.code = code;
    ev.value = value;
    if (write(fd, &ev, sizeof(ev)) != (ssize_t)sizeof(ev)) return -1;
    return 0;
}

// Mirror of UinputEvents.gesture(). Returns 0 on success.
static int do_gesture(int ufd, int action, int x, int y) {
    switch (action) {
        case ACTION_DOWN:
            if (emit(ufd, EV_ABS, ABS_X, x)) return -1;
            if (emit(ufd, EV_ABS, ABS_Y, y)) return -1;
            if (emit(ufd, EV_KEY, BTN_TOUCH, 1)) return -1;
            break;
        case ACTION_MOVE:
            if (emit(ufd, EV_ABS, ABS_X, x)) return -1;
            if (emit(ufd, EV_ABS, ABS_Y, y)) return -1;
            break;
        case ACTION_UP:
            if (emit(ufd, EV_KEY, BTN_TOUCH, 0)) return -1;
            break;
        default:
            return 0;  // unknown action: ignore, do not inject
    }
    return emit(ufd, EV_SYN, SYN_REPORT, 0);
}

static int setup_uinput(void) {
    int fd = open("/dev/uinput", O_WRONLY | O_NONBLOCK);
    if (fd < 0) { perror("open /dev/uinput"); return -1; }

    if (ioctl(fd, UI_SET_EVBIT, EV_KEY) < 0 ||
        ioctl(fd, UI_SET_KEYBIT, BTN_TOUCH) < 0 ||
        ioctl(fd, UI_SET_EVBIT, EV_ABS) < 0 ||
        ioctl(fd, UI_SET_ABSBIT, ABS_X) < 0 ||
        ioctl(fd, UI_SET_ABSBIT, ABS_Y) < 0 ||
        ioctl(fd, UI_SET_EVBIT, EV_SYN) < 0 ||
        // Without this Android takes the device for a touchpad and a tap does not land where the phone was touched.
        ioctl(fd, UI_SET_PROPBIT, INPUT_PROP_DIRECT) < 0) {
        perror("UI_SET_*");
        close(fd);
        return -1;
    }

    struct uinput_abs_setup abs_x, abs_y;
    memset(&abs_x, 0, sizeof(abs_x));
    memset(&abs_y, 0, sizeof(abs_y));
    abs_x.code = ABS_X;
    abs_x.absinfo.maximum = ABS_MAX_VAL;
    abs_y.code = ABS_Y;
    abs_y.absinfo.maximum = ABS_MAX_VAL;
    if (ioctl(fd, UI_ABS_SETUP, &abs_x) < 0 || ioctl(fd, UI_ABS_SETUP, &abs_y) < 0) {
        perror("UI_ABS_SETUP");
        close(fd);
        return -1;
    }

    struct uinput_setup setup;
    memset(&setup, 0, sizeof(setup));
    setup.id.bustype = BUS_VIRTUAL;
    setup.id.vendor = 0x6462;   // 'db'
    setup.id.product = 0x6361;  // 'ca'
    snprintf(setup.name, sizeof(setup.name), "PC Cast virtual pointer");
    if (ioctl(fd, UI_DEV_SETUP, &setup) < 0) { perror("UI_DEV_SETUP"); close(fd); return -1; }
    if (ioctl(fd, UI_DEV_CREATE) < 0) { perror("UI_DEV_CREATE"); close(fd); return -1; }
    return fd;
}

static int bind_socket(void) {
    int s = socket(AF_UNIX, SOCK_SEQPACKET, 0);
    if (s < 0) { perror("socket"); return -1; }

    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;

    const char *path = "/dev/socket/pccast";
    unlink(path);
    strncpy(addr.sun_path, path, sizeof(addr.sun_path) - 1);
    if (bind(s, (struct sockaddr *)&addr, sizeof(addr)) == 0) {
        chmod(path, 0666);
    } else {
        // Fall back to an abstract socket (name starts with NUL): "\0pccast".
        memset(&addr, 0, sizeof(addr));
        addr.sun_family = AF_UNIX;
        addr.sun_path[0] = '\0';
        strncpy(addr.sun_path + 1, "pccast", sizeof(addr.sun_path) - 2);
        socklen_t len = (socklen_t)(offsetof(struct sockaddr_un, sun_path) + 1 + strlen("pccast"));
        if (bind(s, (struct sockaddr *)&addr, len) < 0) { perror("bind"); close(s); return -1; }
    }
    if (listen(s, 1) < 0) { perror("listen"); close(s); return -1; }
    return s;
}

// Android gives an app the uid user * 100000 + app id.
static int from_app(int c, unsigned appid) {
    struct ucred who;
    socklen_t len = sizeof(who);
    if (getsockopt(c, SOL_SOCKET, SO_PEERCRED, &who, &len) < 0) return 0;
    if (who.uid % 100000 == appid) return 1;
    fprintf(stderr, "pccast: refused uid %u\n", who.uid);
    return 0;
}

int main(int argc, char **argv) {
    unsigned appid = argc == 2 ? (unsigned)strtoul(argv[1], NULL, 10) % 100000 : 0;
    if (appid < 10000) { fprintf(stderr, "usage: pc-cast-uinput-helper APPID (10000 or more)\n"); return 2; }

    int ufd = setup_uinput();
    if (ufd < 0) return 1;

    int srv = bind_socket();
    if (srv < 0) return 1;

    fprintf(stderr, "pccast: uinput helper ready\n");

    for (;;) {
        int c = accept(srv, NULL, NULL);
        if (c < 0) {
            if (errno == EINTR) continue;
            perror("accept");
            break;
        }
        if (!from_app(c, appid)) { close(c); continue; }
        uint8_t buf[64];
        int down = 0;
        for (;;) {
            ssize_t n = recv(c, buf, sizeof(buf), 0);
            if (n <= 0) break;           // peer closed or error: wait for the next connection
            if (n != 6) continue;        // not a valid 6-byte opcode: ignore, do not inject
            int action = buf[0];
            int x = buf[2] | (buf[3] << 8);
            int y = buf[4] | (buf[5] << 8);
            if (x < 0) x = 0; if (x > ABS_MAX_VAL) x = ABS_MAX_VAL;
            if (y < 0) y = 0; if (y > ABS_MAX_VAL) y = ABS_MAX_VAL;
            if (do_gesture(ufd, action, x, y) == 0 && action != ACTION_MOVE) down = action == ACTION_DOWN;
        }
        if (down) do_gesture(ufd, ACTION_UP, 0, 0);   // the phone went away with its finger on the screen
        close(c);
    }

    ioctl(ufd, UI_DEV_DESTROY);
    close(ufd);
    close(srv);
    return 0;
}
