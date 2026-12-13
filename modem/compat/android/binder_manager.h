// Project Dessert x86: the platform-only libbinder_ndk service-manager calls (AOSP frameworks/native/libs/binder/ndk/include_platform,
// same signatures). The NDK has no header or link stub for them; the device's /system/lib64/libbinder_ndk.so provides them.
// Weak, so the link against the NDK stub succeeds (as thermal/binder_platform.h).
#pragma once
#include <android/binder_ibinder.h>
#include <android/binder_status.h>
extern "C" {
binder_exception_t AServiceManager_addService(AIBinder* binder, const char* instance) __attribute__((weak));
AIBinder* AServiceManager_waitForService(const char* instance) __attribute__((weak));
}
