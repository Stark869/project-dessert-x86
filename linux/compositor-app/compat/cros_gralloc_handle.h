// Project Dessert x86: minigbm's buffer handle (external/minigbm/cros_gralloc/cros_gralloc_handle.h, BSD-3-Clause, The
// ChromiumOS Authors) as Google's build 17068098 lays it out. Measured from its vendor libminigbm_gralloc.so
// (cros_gralloc_driver::allocate): id..tiling at 0x50..0x60, format_modifier 0x64, use_flags 0x6c, magic 0x74
// (compared in cros_gralloc_convert_handle), pixel_stride 0x78, droid_format 0x7c, usage 0x80, num_planes 0x88,
// reserved_region_size 0x8c, total_size 0x94, nothing written past 0x9c. A new Google build can change it: the
// asserts below pin the offsets, and the GPU self-test (native/android/gpu_probe.cc, every boot, logs/boot-N/linux.txt)
// reads the handle of real gralloc buffers and says when its size or magic no longer match.
#pragma once
#include <cutils/native_handle.h>
#include <stddef.h>
#include <stdint.h>

#define DRV_MAX_PLANES 4
#define DRV_MAX_FDS (DRV_MAX_PLANES + 1)

struct cros_gralloc_handle : public native_handle_t {
    int32_t fds[DRV_MAX_FDS];
    uint32_t strides[DRV_MAX_PLANES];
    uint32_t offsets[DRV_MAX_PLANES];
    uint32_t sizes[DRV_MAX_PLANES];
    uint32_t id;
    uint32_t width;
    uint32_t height;
    uint32_t format;
    uint32_t tiling;
    uint64_t format_modifier;
    uint64_t use_flags;
    uint32_t magic;
    uint32_t pixel_stride;
    int32_t droid_format;
    int64_t usage;
    uint32_t num_planes;
    uint64_t reserved_region_size;
    uint64_t total_size;
} __attribute__((packed));

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Winvalid-offsetof"
static_assert(offsetof(cros_gralloc_handle, id) == 0x50);
static_assert(offsetof(cros_gralloc_handle, format_modifier) == 0x64);
static_assert(offsetof(cros_gralloc_handle, use_flags) == 0x6c);
static_assert(offsetof(cros_gralloc_handle, magic) == 0x74);
static_assert(offsetof(cros_gralloc_handle, usage) == 0x80);
static_assert(offsetof(cros_gralloc_handle, num_planes) == 0x88);
static_assert(offsetof(cros_gralloc_handle, reserved_region_size) == 0x8c);
static_assert(offsetof(cros_gralloc_handle, total_size) == 0x94);
static_assert(sizeof(cros_gralloc_handle) == 0x9c);
#pragma clang diagnostic pop
