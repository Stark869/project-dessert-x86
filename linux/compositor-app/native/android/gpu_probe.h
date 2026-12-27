// Project Dessert x86: can a Linux app's GPU buffer reach the screen without a copy? The device's EGL is ANGLE, which offers no dmabuf
// import on Android (eglQueryDmaBufFormatsEXT lists nothing), so instead of asking EGL this tests the real path: buffers
// the gralloc allocates (GPU-only and CPU-mappable, every RGB format), re-imported from their dmabufs through the
// compositor's own minigbm handle (android/importer.cc) and sampled by the GPU. What passes is what linux-dmabuf offers;
// when nothing passes, Linux apps use wl_shm (a CPU copy per frame).
#pragma once

#include <string>
#include <vector>

#include "core/formats.h"

namespace pcwl {

struct GpuProbe {
    bool canCreateFromHandle = false;
    std::vector<FormatModifier> eglFormats;  // what EGL itself lists (empty with ANGLE)
    std::vector<FormatModifier> proven;      // what came back through the importer
    std::string report;                      // one line per test, for the log
    bool isUsable() const { return canCreateFromHandle && !proven.empty(); }
};

// Runs once per process (later calls return the first result). Logs each line under the tag dessert-gpu.
const GpuProbe& probeGpu();

}  // namespace pcwl
