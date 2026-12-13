// Project Dessert x86: liblog's ALOG macros over the NDK's __android_log_print (liblog's private header is not in the NDK).
#pragma once
#include <android/log.h>
#ifndef LOG_TAG
#define LOG_TAG "dessert-wayland"
#endif
#define ALOGV(...) ((void)0)
#define ALOGD(...) __android_log_print(ANDROID_LOG_DEBUG, LOG_TAG, __VA_ARGS__)
#define ALOGI(...) __android_log_print(ANDROID_LOG_INFO, LOG_TAG, __VA_ARGS__)
#define ALOGW(...) __android_log_print(ANDROID_LOG_WARN, LOG_TAG, __VA_ARGS__)
#define ALOGE(...) __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, __VA_ARGS__)
