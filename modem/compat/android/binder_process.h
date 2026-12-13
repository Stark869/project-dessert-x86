// Project Dessert x86: the platform-only libbinder_ndk thread-pool calls (see binder_manager.h here).
#pragma once
#include <stdbool.h>
#include <stdint.h>
extern "C" {
void ABinderProcess_startThreadPool(void) __attribute__((weak));
bool ABinderProcess_setThreadPoolMaxThreadCount(uint32_t numThreads) __attribute__((weak));
void ABinderProcess_joinThreadPool(void) __attribute__((weak));
}
