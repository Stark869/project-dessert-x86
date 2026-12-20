// SPDX-License-Identifier: Apache-2.0
/* QEMU test helper (kernel/isa_emu_test/run_pctool_qemu.py): getkey DEV CODE prints what the keyboard maps a code to; radio makes a
 * uinput device with the radio keys and the slider and reads "key CODE" and "slider 0|1" lines. */
#include <fcntl.h>
#include <linux/uinput.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

static void ev(int fd, int type, int code, int value) {
    struct input_event e[2] = {{.type = (unsigned short)type, .code = (unsigned short)code, .value = value}, {.type = EV_SYN}};
    if (write(fd, e, sizeof(e)) != sizeof(e))
        perror("write");
}

int main(int argc, char **argv) {
    char line[64];
    if (argc == 4 && !strcmp(argv[1], "getkey")) {
        unsigned codes[2] = {(unsigned)strtoul(argv[3], NULL, 0), 0};
        int fd = open(argv[2], O_RDONLY);
        if (fd < 0 || ioctl(fd, EVIOCGKEYCODE, codes) < 0)
            return perror("EVIOCGKEYCODE"), 1;
        printf("%u\n", codes[1]);
        return 0;
    }
    int fd = open("/dev/uinput", O_WRONLY);
    struct uinput_setup us = {.id.bustype = BUS_HOST, .name = "Test Radio Keys"};
    ioctl(fd, UI_SET_EVBIT, EV_KEY);
    ioctl(fd, UI_SET_EVBIT, EV_SW);
    ioctl(fd, UI_SET_KEYBIT, KEY_RFKILL);
    ioctl(fd, UI_SET_KEYBIT, KEY_WLAN);
    ioctl(fd, UI_SET_KEYBIT, KEY_BLUETOOTH);
    ioctl(fd, UI_SET_SWBIT, SW_RFKILL_ALL);
    if (ioctl(fd, UI_DEV_SETUP, &us) || ioctl(fd, UI_DEV_CREATE))
        return perror("uinput"), 1;
    while (fgets(line, sizeof(line), stdin)) {
        if (!strncmp(line, "key ", 4)) {
            ev(fd, EV_KEY, atoi(line + 4), 1);
            ev(fd, EV_KEY, atoi(line + 4), 0);
        } else if (!strncmp(line, "slider ", 7)) {
            ev(fd, EV_SW, SW_RFKILL_ALL, atoi(line + 7));
        } else {
            break;
        }
    }
    return 0;
}
