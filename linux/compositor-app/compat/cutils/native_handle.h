// Project Dessert x86: libcutils's native_handle, for an app built with the NDK (libcutils is not public). Same layout and
// behaviour as system/core/libcutils/native_handle.cpp: a header of three ints, then the fds, then the ints.
#pragma once
#include <stdlib.h>

typedef struct native_handle {
    int version;  // sizeof(native_handle_t)
    int numFds;
    int numInts;
    int data[0];
} native_handle_t;

static inline native_handle_t* native_handle_create(int numFds, int numInts) {
    if (numFds < 0 || numInts < 0 || numFds > 1024 || numInts > 1024) return nullptr;
    native_handle_t* h = static_cast<native_handle_t*>(
        malloc(sizeof(native_handle_t) + sizeof(int) * size_t(numFds + numInts)));
    if (h) {
        h->version = sizeof(native_handle_t);
        h->numFds = numFds;
        h->numInts = numInts;
    }
    return h;
}

static inline int native_handle_delete(native_handle_t* h) {
    if (h && h->version != sizeof(native_handle_t)) return -22;  // -EINVAL
    free(h);
    return 0;
}
