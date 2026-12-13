// Project Dessert x86: ASurfaceTransaction_setBufferWithRelease is Android 16's (API 36) and NDK r27 does not declare it. The
// device's libandroid.so exports it (version LIBANDROID, Google's build 17068098), so it is looked up at first use.
// Without it the buffer is set with the plain API and released at once, which tears but shows the window.
#pragma once
#include <android/surface_control.h>
#include <dlfcn.h>

#if !defined(__ANDROID_API__) || __ANDROID_API__ < 36
typedef void (*ASurfaceTransaction_OnBufferRelease)(void* context, int release_fence_fd);

inline void ASurfaceTransaction_setBufferWithRelease(ASurfaceTransaction* transaction, ASurfaceControl* control,
                                                     AHardwareBuffer* buffer, int acquire_fence_fd, void* context,
                                                     ASurfaceTransaction_OnBufferRelease func) {
    using Fn = void (*)(ASurfaceTransaction*, ASurfaceControl*, AHardwareBuffer*, int, void*,
                        ASurfaceTransaction_OnBufferRelease);
    static Fn fn = [] {
        void* library = dlopen("libandroid.so", RTLD_NOW);
        return library ? reinterpret_cast<Fn>(dlsym(library, "ASurfaceTransaction_setBufferWithRelease")) : nullptr;
    }();
    if (fn) {
        fn(transaction, control, buffer, acquire_fence_fd, context, func);
        return;
    }
    ASurfaceTransaction_setBuffer(transaction, control, buffer, acquire_fence_fd);
    func(context, -1);
}
#endif
