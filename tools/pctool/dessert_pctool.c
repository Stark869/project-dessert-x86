// SPDX-License-Identifier: Apache-2.0
/*
 * dessert-pctool: three small jobs for PC laptops that Android leaves undone. Static: the first two run in stage0, before Android.
 *
 *   dessert-pctool keymap HWDB       name the Fn keys the AT keyboard sends as unknown codes, from systemd's keyboard hwdb
 *   dessert-pctool usbswitch         take USB Wi-Fi sticks out of their "driver CD" mode; exit 0 when one was switched
 *   dessert-pctool daemon SCRIPT [radio] [panel]
 *        radio   airplane, Wi-Fi and Bluetooth keys: runs "/system/bin/sh SCRIPT radio KEY" (usb/optimize.sh)
 *        panel   AMD panel power saving (ABM): level 3 on battery, 0 on the charger
 *   dessert-pctool panel             set the panel level once
 *   dessert-pctool version           sha256 of this source (tools/test_pctool.sh: the binary matches it)
 *
 * Adapted from CapivaOS (github.com/mateusseiboth/android_device_pc_x86_64, Apache-2.0): keyboard/pc-keymap.c, wifi/pc-radio-keys.c,
 * usbmodeswitch/pc_usb_modeswitch.c, power/DeviceTuning.cpp. Changes: one program without Android libraries, a wait for the switched USB
 * device (drivers are only loaded in stage0 here), a device node of its own, no rfkill-input ioctl (this kernel has no RFKILL_INPUT).
 *
 * PCTOOL_ROOT=DIR (tests) uses the sysfs under DIR; keymap and usbswitch then only print what they would do.
 */
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <fnmatch.h>
#include <glob.h>
#include <limits.h>
#include <linux/input.h>
#include <linux/netlink.h>
#include <linux/usbdevice_fs.h>
#include <poll.h>
#include <signal.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/inotify.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <time.h>
#include <unistd.h>

#include "key_names.h"

static const char *root = "";

static void say(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    vprintf(fmt, ap);
    va_end(ap);
    putchar('\n');
    fflush(stdout);
}

/* The first line of a file under root, without its newline; "" when it cannot be read. */
static void read_attr(char *buf, size_t size, const char *fmt, ...) {
    char path[PATH_MAX], rel[PATH_MAX - 256];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(rel, sizeof(rel), fmt, ap);
    va_end(ap);
    snprintf(path, sizeof(path), "%.200s%s", root, rel);
    buf[0] = '\0';
    FILE *f = fopen(path, "re");
    if (!f)
        return;
    if (!fgets(buf, (int)size, f))
        buf[0] = '\0';
    fclose(f);
    buf[strcspn(buf, "\n")] = '\0';
}

/* ---- keymap ---- */

#define MAX_KEYS 512

/* keycode -1: the entry only asks for a forced release ("!"). */
static struct mapping {
    unsigned scancode;
    int keycode;
    int release;
} maps[MAX_KEYS];
static int nmaps;

static int lookup_key(const char *name) {
    for (size_t i = 0; i < sizeof(key_names) / sizeof(key_names[0]); i++)
        if (!strcmp(key_names[i].name, name))
            return (int)key_names[i].code;
    char *end;
    unsigned long code = strtoul(name, &end, 0);
    return end == name || *end || code > KEY_MAX ? -1 : (int)code;
}

static void set_mapping(unsigned scancode, const char *value) {
    int release = value[0] == '!';
    int keycode = -1;
    if (release)
        value++;
    if (*value && (keycode = lookup_key(value)) < 0) {
        say("unknown key name %s for code 0x%x", value, scancode);
        return;
    }
    int i = 0;
    while (i < nmaps && maps[i].scancode != scancode)
        i++;
    if (i == MAX_KEYS)
        return;
    maps[i] = (struct mapping){scancode, keycode, release};
    if (i == nmaps)
        nmaps++;
}

/* The KEYBOARD_KEY_ lines of every record of the hwdb with a match line that matches lookup. The later line wins, as in udev. */
static void apply_lookup(FILE *hwdb, const char *lookup) {
    char line[512];
    int matched = 0, in_data = 0;
    rewind(hwdb);
    while (fgets(line, sizeof(line), hwdb)) {
        if (line[0] == '#')
            continue;
        line[strcspn(line, "#\n")] = '\0';
        size_t len = strlen(line);
        while (len > 0 && (line[len - 1] == ' ' || line[len - 1] == '\t'))
            line[--len] = '\0';
        if (!len) {
            matched = in_data = 0;
            continue;
        }
        if (line[0] != ' ') {
            if (in_data)
                matched = in_data = 0;
            if (!fnmatch(line, lookup, 0))
                matched = 1;
            continue;
        }
        in_data = 1;
        char *key = line + strspn(line, " ");
        char *value = strchr(key, '=');
        if (!matched || strncmp(key, "KEYBOARD_KEY_", 13) || !value)
            continue;
        *value++ = '\0';
        char *end;
        unsigned long scancode = strtoul(key + 13, &end, 16);
        if (end != key + 13 && !*end)
            set_mapping((unsigned)scancode, value);
    }
}

/* Keys whose release the keyboard never sends go on atkbd's force_release list, as udev does. */
static void add_force_release(const char *event) {
    char path[PATH_MAX], list[4096 + 12 * MAX_KEYS];
    read_attr(list, 4096, "/sys/class/input/%s/device/device/force_release", event);
    size_t len = strlen(list);
    int added = 0;
    for (int i = 0; i < nmaps; i++) {
        if (!maps[i].release)
            continue;
        len += (size_t)snprintf(list + len, sizeof(list) - len, "%s%u", len ? "," : "", maps[i].scancode);
        added = 1;
    }
    if (!added)
        return;
    if (*root) {
        say("force_release %s", list);
        return;
    }
    snprintf(path, sizeof(path), "/sys/class/input/%s/device/device/force_release", event);
    int fd = open(path, O_WRONLY | O_CLOEXEC);
    if (fd < 0 || write(fd, list, strlen(list)) < 0)
        say("%s: cannot write force_release", event);
    if (fd >= 0)
        close(fd);
}

static void map_keyboard(FILE *hwdb, const char *event, const char *dmi) {
    char path[PATH_MAX], modalias[4096], name[256], phys[256], ev[64], lookup[8192];
    read_attr(modalias, sizeof(modalias), "/sys/class/input/%s/device/modalias", event);
    read_attr(name, sizeof(name), "/sys/class/input/%s/device/name", event);
    read_attr(phys, sizeof(phys), "/sys/class/input/%s/device/phys", event);
    read_attr(ev, sizeof(ev), "/sys/class/input/%s/device/capabilities/ev", event);

    /* udev's lookups (60-evdev.rules) in its order; a later one wins for the same code. */
    nmaps = 0;
    snprintf(lookup, sizeof(lookup), "evdev:%s", modalias);
    apply_lookup(hwdb, lookup);
    snprintf(lookup, sizeof(lookup), "evdev:atkbd:%s", dmi);
    apply_lookup(hwdb, lookup);
    snprintf(lookup, sizeof(lookup), "evdev:name:%s:%s", name, dmi);
    apply_lookup(hwdb, lookup);
    snprintf(lookup, sizeof(lookup), "evdev:name:%s:phys:%s:ev:%s:%s", name, phys, ev, dmi);
    apply_lookup(hwdb, lookup);
    if (!nmaps) {
        say("%s (%s): no entry for this model", event, name);
        return;
    }

    int fd = -1, done = 0;
    if (!*root) {
        snprintf(path, sizeof(path), "/dev/input/%s", event);
        fd = open(path, O_RDWR | O_CLOEXEC);
        if (fd < 0) {
            say("%s: cannot open %s: %s", event, path, strerror(errno));
            return;
        }
    }
    for (int i = 0; i < nmaps; i++) {
        if (maps[i].keycode < 0)
            continue;
        unsigned codes[2] = {maps[i].scancode, (unsigned)maps[i].keycode};
        if (*root)
            say("code 0x%x key %u", codes[0], codes[1]);
        else if (ioctl(fd, EVIOCSKEYCODE, codes) < 0)
            say("%s: cannot map code 0x%x to key %u", event, codes[0], codes[1]);
        else
            done++;
    }
    if (fd >= 0) {
        close(fd);
        say("%s (%s): %d keys named", event, name, done);
    }
    add_force_release(event);
}

/* The AT keyboard: an input device whose serio port is driven by atkbd. */
static int is_atkbd(const char *event) {
    char path[PATH_MAX], target[PATH_MAX];
    snprintf(path, sizeof(path), "%.200s/sys/class/input/%s/device/device/driver", root, event);
    ssize_t len = readlink(path, target, sizeof(target) - 1);
    if (len < 0)
        return 0;
    target[len] = '\0';
    const char *driver = strrchr(target, '/');
    return !strcmp(driver ? driver + 1 : target, "atkbd");
}

static int keymap(const char *file) {
    FILE *hwdb = fopen(file, "re");
    if (!hwdb) {
        say("cannot open %s", file);
        return 1;
    }
    char dmi[4096], path[PATH_MAX];
    read_attr(dmi, sizeof(dmi), "/sys/class/dmi/id/modalias");
    snprintf(path, sizeof(path), "%.200s/sys/class/input", root);
    DIR *dir = opendir(path);
    struct dirent *entry;
    int n = 0;
    while (dir && (entry = readdir(dir)))
        if (!strncmp(entry->d_name, "event", 5) && is_atkbd(entry->d_name)) {
            map_keyboard(hwdb, entry->d_name, dmi);
            n++;
        }
    if (dir)
        closedir(dir);
    fclose(hwdb);
    if (!n)
        say("no AT keyboard");
    return 0;
}

/* ---- usbswitch ---- */

/*
 * Vendor and product in disk mode. usb-storage leaves these alone on purpose (unusual_devs.h, US_FL_IGNORE_DEVICE): the eject is
 * for user space to send. Add a line for another stick whose usb-modeswitch-data rule is StandardEject.
 */
static const struct {
    unsigned vendor, product;
} disk_mode_ids[] = {
    {0x0bda, 0x1a2b}, /* Realtek RTL8811CU/8821CU and others */
    {0x0bda, 0xa192}, /* Realtek RTL8852BU/CU */
#ifdef PCTOOL_TEST_USB
    {0x46f4, 0x0001}, /* QEMU's usb-bot (kernel/isa_emu_test/run_pctool_qemu.py) */
#endif
};

static int is_disk_mode(unsigned vendor, unsigned product) {
    for (size_t i = 0; i < sizeof(disk_mode_ids) / sizeof(disk_mode_ids[0]); i++)
        if (disk_mode_ids[i].vendor == vendor && disk_mode_ids[i].product == product)
            return 1;
    return 0;
}

struct storage {
    int interface, out, in;
};

/* The Bulk-Only mass-storage interface (8/6/0x50) and its bulk endpoints, in the descriptors usbfs returns. */
static int find_storage(const uint8_t *d, size_t length, struct storage *s) {
    int in_storage = 0;
    s->interface = s->out = s->in = -1;
    for (size_t at = 0; at + 2 <= length && d[at] >= 2 && at + d[at] <= length; at += d[at]) {
        if (d[at + 1] == 4 && d[at] >= 9) {
            in_storage = d[at + 5] == 8 && d[at + 6] == 6 && d[at + 7] == 0x50;
            if (in_storage)
                s->interface = d[at + 2];
        } else if (d[at + 1] == 5 && d[at] >= 7 && in_storage && (d[at + 3] & 3) == 2) {
            if (d[at + 2] & 0x80)
                s->in = d[at + 2];
            else
                s->out = d[at + 2];
        }
    }
    return s->interface >= 0 && s->out >= 0 && s->in >= 0;
}

static int bulk(int fd, int endpoint, void *data, unsigned length) {
    struct usbdevfs_bulktransfer transfer = {.ep = (unsigned)endpoint, .len = length, .timeout = 3000, .data = data};
    return ioctl(fd, USBDEVFS_BULK, &transfer);
}

static int claim(int fd, unsigned interface) {
    if (ioctl(fd, USBDEVFS_CLAIMINTERFACE, &interface) == 0)
        return 0;
    if (errno != EBUSY)
        return -1;
    struct usbdevfs_ioctl detach = {.ifno = (int)interface, .ioctl_code = USBDEVFS_DISCONNECT};
    ioctl(fd, USBDEVFS_IOCTL, &detach);
    return ioctl(fd, USBDEVFS_CLAIMINTERFACE, &interface);
}

static int eject_node(const char *node) {
    int fd = open(node, O_RDWR | O_CLOEXEC);
    if (fd < 0)
        return -1;
    uint8_t descriptors[4096];
    ssize_t length = read(fd, descriptors, sizeof(descriptors));
    struct storage s;
    int result = -1;
    if (length > 0 && find_storage(descriptors, (size_t)length, &s) && claim(fd, (unsigned)s.interface) == 0) {
        /* START STOP UNIT with LoEj=1 in a Bulk-Only Transport command block: usb_modeswitch's StandardEject. */
        uint8_t cbw[31] = {'U', 'S', 'B', 'C', 0x78, 0x56, 0x34, 0x12, [14] = 6, [15] = 0x1b, [19] = 2};
        uint8_t csw[13];
        result = bulk(fd, s.out, cbw, sizeof(cbw));
        if (result >= 0) /* a stick that is already switching never answers */
            bulk(fd, s.in, csw, sizeof(csw));
    }
    int err = errno;
    close(fd);
    errno = err;
    return result >= 0 ? 0 : -1;
}

static void read_ids(const char *dev, unsigned *vendor, unsigned *product) {
    char v[16], p[16];
    read_attr(v, sizeof(v), "/sys/bus/usb/devices/%s/idVendor", dev);
    read_attr(p, sizeof(p), "/sys/bus/usb/devices/%s/idProduct", dev);
    *vendor = (unsigned)strtoul(v, NULL, 16);
    *product = (unsigned)strtoul(p, NULL, 16);
}

static int usbswitch(void) {
    char path[PATH_MAX], found[16][64];
    int n = 0, switched = 0;
    unsigned vendor, product;
    snprintf(path, sizeof(path), "%.200s/sys/bus/usb/devices", root);
    DIR *dir = opendir(path);
    struct dirent *entry;
    while (dir && n < 16 && (entry = readdir(dir))) {
        read_ids(entry->d_name, &vendor, &product);
        if (is_disk_mode(vendor, product))
            snprintf(found[n++], sizeof(found[0]), "%.63s", entry->d_name);
    }
    if (dir)
        closedir(dir);
    for (int i = 0; i < n; i++) {
        char dev[32];
        unsigned major_nr, minor_nr;
        read_ids(found[i], &vendor, &product);
        if (*root) {
            say("%s %04x:%04x", found[i], vendor, product);
            switched++;
            continue;
        }
        /* A node of our own: stage0's /dev may not have the usbfs one yet. */
        read_attr(dev, sizeof(dev), "/sys/bus/usb/devices/%s/dev", found[i]);
        if (sscanf(dev, "%u:%u", &major_nr, &minor_nr) != 2)
            continue;
        const char *node = "/dev/.dessert-usbswitch";
        unlink(node);
        if (mknod(node, S_IFCHR | 0600, makedev(major_nr, minor_nr)) < 0 || eject_node(node) < 0) {
            say("%s %04x:%04x: could not switch: %s", found[i], vendor, product, strerror(errno));
            unlink(node);
            continue;
        }
        unlink(node);
        /* It leaves the bus and comes back on the same port as a Wi-Fi adapter: wait for that, the drivers are looked up next. */
        unsigned v = 0, p = 0;
        for (int t = 0; t < 60; t++) {
            usleep(100 * 1000);
            read_ids(found[i], &v, &p);
            if (v && !is_disk_mode(v, p))
                break;
        }
        say("%s %04x:%04x: switched, now %04x:%04x", found[i], vendor, product, v, p);
        switched++;
    }
    return switched ? 0 : 1;
}

/* ---- daemon ---- */

#define MAX_DEVICES 32
#define LONG_BITS (sizeof(unsigned long) * 8)
#define TEST_BIT(bit, array) (((array)[(bit) / LONG_BITS] >> ((bit) % LONG_BITS)) & 1)

/* fds[0]: inotify on /dev/input; fds[1]: the kernel's uevents; then the input devices. poll ignores a negative fd. */
static struct pollfd fds[2 + MAX_DEVICES];
static char names[2 + MAX_DEVICES][32];
static int nfds = 2;
static const char *script;

static void add_device(const char *name) {
    char path[64];
    for (int i = 2; i < nfds; i++)
        if (!strcmp(names[i], name))
            return;
    if (nfds == 2 + MAX_DEVICES)
        return;
    snprintf(path, sizeof(path), "/dev/input/%.40s", name);
    int fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0)
        return;
    unsigned long keys[KEY_MAX / LONG_BITS + 1] = {0};
    unsigned long switches[SW_MAX / LONG_BITS + 1] = {0};
    ioctl(fd, EVIOCGBIT(EV_KEY, sizeof(keys)), keys);
    ioctl(fd, EVIOCGBIT(EV_SW, sizeof(switches)), switches);
    if (!TEST_BIT(KEY_RFKILL, keys) && !TEST_BIT(KEY_WLAN, keys) && !TEST_BIT(KEY_BLUETOOTH, keys) &&
        !TEST_BIT(SW_RFKILL_ALL, switches)) {
        close(fd);
        return;
    }
    char label[128] = "?";
    ioctl(fd, EVIOCGNAME(sizeof(label) - 1), label);
    fds[nfds] = (struct pollfd){.fd = fd, .events = POLLIN};
    snprintf(names[nfds], sizeof(names[nfds]), "%.31s", name);
    nfds++;
    say("radio keys: watching %s (%s)", name, label);
}

static void remove_device(int i) {
    close(fds[i].fd);
    nfds--;
    fds[i] = fds[nfds];
    memcpy(names[i], names[nfds], sizeof(names[i]));
}

static void read_inotify(void) {
    char buf[4096] __attribute__((aligned(__alignof__(struct inotify_event))));
    ssize_t len = read(fds[0].fd, buf, sizeof(buf));
    for (char *p = buf; len > 0 && p < buf + len;) {
        struct inotify_event *event = (struct inotify_event *)p;
        if (event->len && !strncmp(event->name, "event", 5))
            add_device(event->name); /* IN_ATTRIB: again once ueventd has set the node's mode */
        p += sizeof(*event) + event->len;
    }
}

static void run_action(const char *action) {
    say("radio keys: %s", action);
    if (fork() == 0) {
        execl("/system/bin/sh", "sh", script, "radio", action, (char *)NULL);
        _exit(127);
    }
}

/* Some laptops send one key press from two devices (an HP's keyboard and its wireless hotkeys): within a second it is the same. */
static int is_repeat_press(void) {
    static struct timespec last;
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    int repeat = (last.tv_sec || last.tv_nsec) &&
                 (now.tv_sec - last.tv_sec) * 1000 + (now.tv_nsec - last.tv_nsec) / 1000000 < 1000;
    last = now;
    return repeat;
}

static const char *key_action(unsigned code) {
    switch (code) {
        case KEY_RFKILL: return "rfkill";
        case KEY_WLAN: return "wlan";
        case KEY_BLUETOOTH: return "bluetooth";
        default: return NULL;
    }
}

static void read_device(int i) {
    struct input_event events[16];
    ssize_t len = read(fds[i].fd, events, sizeof(events));
    if (len <= 0) {
        if (len == 0 || (errno != EAGAIN && errno != EINTR))
            remove_device(i);
        return;
    }
    for (size_t n = 0; n < (size_t)len / sizeof(events[0]); n++) {
        const struct input_event *ev = &events[n];
        const char *action = ev->type == EV_KEY && ev->value == 1 ? key_action(ev->code) : NULL;
        if (action && !is_repeat_press())
            run_action(action);
        if (ev->type == EV_SW && ev->code == SW_RFKILL_ALL)
            run_action(ev->value ? "switch-on" : "switch-off");
    }
}

/* 1 on the charger, 0 on battery, -1 without a battery. */
static int on_charger(void) {
    char path[PATH_MAX];
    snprintf(path, sizeof(path), "%.200s/sys/class/power_supply", root);
    DIR *dir = opendir(path);
    struct dirent *entry;
    int battery = 0, online = 0;
    while (dir && (entry = readdir(dir))) {
        char type[32], value[32], scope[32];
        if (entry->d_name[0] == '.')
            continue;
        read_attr(type, sizeof(type), "/sys/class/power_supply/%s/type", entry->d_name);
        read_attr(scope, sizeof(scope), "/sys/class/power_supply/%s/scope", entry->d_name);
        if (!strcmp(scope, "Device")) /* a mouse's or pen's battery */
            continue;
        if (!strcmp(type, "Battery")) {
            battery = 1;
        } else {
            read_attr(value, sizeof(value), "/sys/class/power_supply/%s/online", entry->d_name);
            online |= atoi(value) > 0;
        }
    }
    if (dir)
        closedir(dir);
    return battery ? online : -1;
}

/* The kernel applies a new level at the next commit that carries the panel's connector: the next time the screen turns on. */
static void set_panels(void) {
    int charger = on_charger();
    if (charger < 0)
        return;
    const char *level = charger ? "0" : "3";
    char pattern[PATH_MAX];
    glob_t g;
    snprintf(pattern, sizeof(pattern), "%.200s/sys/class/drm/card*-eDP-*/amdgpu/panel_power_savings", root);
    if (glob(pattern, 0, NULL, &g) == 0) {
        for (size_t i = 0; i < g.gl_pathc; i++) {
            char now[16];
            read_attr(now, sizeof(now), "%s", g.gl_pathv[i] + strlen(root));
            if (!strcmp(now, level))
                continue;
            int fd = open(g.gl_pathv[i], O_WRONLY | O_CLOEXEC);
            int ok = fd >= 0 && write(fd, level, 1) == 1;
            say("panel power saving: %s %s%s", g.gl_pathv[i], level, ok ? "" : " FAILED");
            if (fd >= 0)
                close(fd);
        }
        globfree(&g);
    }
}

static int open_uevents(void) {
    int fd = socket(PF_NETLINK, SOCK_DGRAM | SOCK_CLOEXEC | SOCK_NONBLOCK, NETLINK_KOBJECT_UEVENT);
    struct sockaddr_nl address = {.nl_family = AF_NETLINK, .nl_groups = 1};
    if (fd >= 0 && bind(fd, (struct sockaddr *)&address, sizeof(address)) < 0) {
        close(fd);
        return -1;
    }
    return fd;
}

static int read_uevents(void) { /* 1 when a power supply changed */
    char message[8192];
    int power = 0;
    for (;;) {
        struct sockaddr_nl sender = {0};
        socklen_t sl = sizeof(sender);
        ssize_t len = recvfrom(fds[1].fd, message, sizeof(message), 0, (struct sockaddr *)&sender, &sl);
        if (len < 0 && errno == ENOBUFS) {
            power = 1; /* some were lost: look anyway */
            continue;
        }
        if (len <= 0)
            return power;
        if (sender.nl_pid == 0 && memmem(message, (size_t)len, "SUBSYSTEM=power_supply", 22))
            power = 1;
    }
}

static int run_daemon(int argc, char **argv) {
    int radio = 0, panel = 0;
    script = argv[0];
    for (int i = 1; i < argc; i++) {
        radio |= !strcmp(argv[i], "radio");
        panel |= !strcmp(argv[i], "panel");
    }
    signal(SIGCHLD, SIG_IGN);
    fds[0] = fds[1] = (struct pollfd){.fd = -1, .events = POLLIN};
    if (radio) {
        fds[0].fd = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
        if (fds[0].fd >= 0)
            inotify_add_watch(fds[0].fd, "/dev/input", IN_CREATE | IN_ATTRIB);
        DIR *dir = opendir("/dev/input");
        struct dirent *entry;
        while (dir && (entry = readdir(dir)))
            if (!strncmp(entry->d_name, "event", 5))
                add_device(entry->d_name);
        if (dir)
            closedir(dir);
    }
    if (panel) {
        fds[1].fd = open_uevents();
        set_panels();
    }
    say("ready%s%s", radio ? " radio" : "", panel ? " panel" : "");
    for (;;) {
        if (poll(fds, (nfds_t)nfds, -1) < 0) {
            if (errno == EINTR)
                continue;
            return 1;
        }
        for (int i = nfds - 1; i >= 2; i--)
            if (fds[i].revents)
                read_device(i);
        if (fds[0].revents & POLLIN)
            read_inotify();
        if ((fds[1].revents & (POLLIN | POLLERR)) && read_uevents())
            set_panels();
    }
}

int main(int argc, char **argv) {
    const char *r = getenv("PCTOOL_ROOT");
    if (r)
        root = r;
    if (argc == 3 && !strcmp(argv[1], "keymap"))
        return keymap(argv[2]);
    if (argc == 2 && !strcmp(argv[1], "usbswitch"))
        return usbswitch();
    if (argc == 2 && !strcmp(argv[1], "panel")) {
        set_panels();
        return 0;
    }
    if (argc >= 4 && !strcmp(argv[1], "daemon"))
        return run_daemon(argc - 2, argv + 2);
    if (argc == 2 && !strcmp(argv[1], "version")) {
        puts(DESSERT_SRC_SHA);
        return 0;
    }
    fprintf(stderr, "usage: dessert-pctool keymap HWDB | usbswitch | daemon SCRIPT [radio] [panel] | panel | version\n");
    return 2;
}
