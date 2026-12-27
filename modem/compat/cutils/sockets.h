// Project Dessert x86: android_get_control_socket of AOSP's libcutils: init passes a socket it created for a service
// ("socket NAME ..." in the .rc) as the fd number in the environment variable ANDROID_SOCKET_NAME.
#pragma once
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>

static inline int android_get_control_socket(const char* name) {
    char key[64] = "ANDROID_SOCKET_";
    strncat(key, name, sizeof key - strlen(key) - 1);
    const char* value = getenv(key);
    if (!value || !*value) return -1;
    char* end = nullptr;
    long fd = strtol(value, &end, 10);
    if (*end || fd < 0 || fd > 1024) return -1;
    int type = 0;
    socklen_t length = sizeof type;
    return getsockopt(static_cast<int>(fd), SOL_SOCKET, SO_TYPE, &type, &length) == 0 ? static_cast<int>(fd) : -1;
}
