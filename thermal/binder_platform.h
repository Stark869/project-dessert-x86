// Functions of Android's libbinder_ndk.so for system services. The NDK has no header and no stub for them (AOSP: frameworks/native/libs/binder/
// ndk/include_platform). "weak" lets the program link anyway; on the device they are there.
#pragma once

#include <android/binder_ibinder.h>

extern "C" {
[[gnu::weak]] binder_exception_t AServiceManager_addService(AIBinder* service, const char* name);
[[gnu::weak]] AIBinder* AServiceManager_waitForService(const char* name);
[[gnu::weak]] bool ABinderProcess_setThreadPoolMaxThreadCount(uint32_t threads);
[[gnu::weak]] void ABinderProcess_joinThreadPool();
}
