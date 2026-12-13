// QEMU test stand-in for dessert_modemd (not shipped): listens on the daemon's socket like init's "socket pc_modemd", and when the
// HAL sends "GPS ON" answers as the daemon does: a "!gps streaming" state line, then a fixed NMEA set (a 3D fix at Sydney Opera
// House, 4 satellites, 2 used) once a second until "GPS OFF" or hang-up.
#include <poll.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>

static const char* kNmea[] = {
    "$GPGSV,1,1,04,05,45,120,38,12,60,200,42,19,30,045,30,24,10,300,25*7B",
    "$GPGSA,A,3,05,12,,,,,,,,,,,1.8,1.0,1.5*3A",
    "$GPGGA,123519,3351.4560,S,15112.9310,E,1,08,0.9,25.4,M,22.0,M,,*58",
    "$GPRMC,123519,A,3351.4560,S,15112.9310,E,000.0,000.0,101226,,,A*7C",
};

// Writes the sentence with its real checksum, so the table above needs no hand-computed ones.
static void with_checksum(const char* in, char* out, size_t size) {
    const char* star = strchr(in, '*');
    size_t body = star ? (size_t)(star - in) : strlen(in);
    unsigned char c = 0;
    for (size_t i = 1; i < body; i++) c ^= (unsigned char)in[i];
    snprintf(out, size, "%.*s*%02X\n", (int)body, in, c);
}

int main(int argc, char** argv) {
    const char* path = argc > 1 ? argv[1] : "/dev/socket/pc_modemd";
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    struct sockaddr_un a = {.sun_family = AF_UNIX};
    strncpy(a.sun_path, path, sizeof a.sun_path - 1);
    unlink(path);
    if (fd < 0 || bind(fd, (struct sockaddr*)&a, sizeof a) < 0 || listen(fd, 4) < 0) { perror("fake_modemd"); return 1; }
    chmod(path, 0666);
    printf("FAKE_MODEMD listening\n"); fflush(stdout);
    for (;;) {
        int c = accept(fd, NULL, NULL);
        if (c < 0) continue;
        char req[64] = {0};
        if (read(c, req, sizeof req - 1) <= 0 || strncmp(req, "GPS ON", 6) != 0) { close(c); continue; }
        printf("FAKE_MODEMD got GPS ON\n"); fflush(stdout);
        const char st[] = "!gps streaming fake\n";
        if (write(c, st, sizeof st - 1) < 0) { close(c); continue; }
        for (int round = 0; round < 60; round++) {
            for (unsigned i = 0; i < sizeof kNmea / sizeof *kNmea; i++) {
                char line[160];
                with_checksum(kNmea[i], line, sizeof line);
                if (send(c, line, strlen(line), MSG_NOSIGNAL) < 0) goto done;
            }
            struct pollfd p = {c, POLLIN, 0};
            if (poll(&p, 1, 1000) > 0) {
                char b[64] = {0};
                if (read(c, b, sizeof b - 1) <= 0 || strstr(b, "GPS OFF")) { printf("FAKE_MODEMD got GPS OFF\n"); fflush(stdout); goto done; }
            }
        }
    done:
        close(c);
    }
}
