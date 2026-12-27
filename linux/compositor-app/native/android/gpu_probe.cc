#include "android/gpu_probe.h"

#include <android/hardware_buffer.h>
#include <android/log.h>
#include <cutils/native_handle.h>
#include <unistd.h>
#include <vndk/hardware_buffer.h>

#include <algorithm>
#include <cinttypes>
#include <cstdio>
#include <cstring>
#include <set>

#include "android/egl_formats.h"
#include "android/importer.h"
#include "core/gralloc_handle.h"

namespace pcwl {
namespace {

constexpr char kTag[] = "dessert-gpu";

struct Usage {
    const char* name;
    uint64_t bits;
};

// GPU-only buffers get the driver's preferred (tiled) layout, CPU-mappable ones usually LINEAR: between them, the two
// layouts a Linux client's driver may pick.
constexpr Usage kUsages[] = {
    {"gpu", AHARDWAREBUFFER_USAGE_GPU_SAMPLED_IMAGE | AHARDWAREBUFFER_USAGE_GPU_COLOR_OUTPUT |
                AHARDWAREBUFFER_USAGE_COMPOSER_OVERLAY},
    {"cpu", AHARDWAREBUFFER_USAGE_GPU_SAMPLED_IMAGE | AHARDWAREBUFFER_USAGE_CPU_READ_OFTEN |
                AHARDWAREBUFFER_USAGE_CPU_WRITE_OFTEN},
};

std::string fourcc(uint32_t f) {
    char s[5] = {char(f), char(f >> 8), char(f >> 16), char(f >> 24), 0};
    for (int i = 0; i < 4; i++) {
        if (s[i] < 32 || s[i] > 126) s[i] = '?';
    }
    return s;
}

void addLine(GpuProbe& probe, const std::string& line) {
    __android_log_print(ANDROID_LOG_INFO, kTag, "%s", line.c_str());
    probe.report += line + "\n";
}

// minigbm's handle of `buffer` as dmabuf planes, or why not (the handle is not the layout importer.cc builds).
bool planesOf(AHardwareBuffer* buffer, DmabufBuffer& out, std::string& why) {
    const native_handle_t* nh = AHardwareBuffer_getNativeHandle(buffer);
    if (!nh) {
        why = "no native handle (AHardwareBuffer_getNativeHandle)";
        return false;
    }
    if (nh->numFds + nh->numInts != int(sizeof(CrosHandleBody) / sizeof(int))) {
        why = "handle has " + std::to_string(nh->numFds) + "+" + std::to_string(nh->numInts) +
              " words, minigbm's layout here " + std::to_string(sizeof(CrosHandleBody) / sizeof(int));
        return false;
    }
    CrosHandleBody body;
    std::memcpy(&body, &nh->data[0], sizeof body);
    if (body.magic != kCrosGrallocMagic) {
        char s[64];
        std::snprintf(s, sizeof s, "handle magic 0x%x, not minigbm's", body.magic);
        why = s;
        return false;
    }
    if (body.num_planes < 1 || body.num_planes > uint32_t(kCrosMaxPlanes)) {
        why = "handle has " + std::to_string(body.num_planes) + " planes";
        return false;
    }
    out.width = int32_t(body.width);
    out.height = int32_t(body.height);
    out.format = body.format;
    out.modifier = body.format_modifier;
    out.planes.clear();
    for (uint32_t i = 0; i < body.num_planes; i++) {
        off_t end = lseek(body.fds[i], 0, SEEK_END);
        out.planes.push_back({body.fds[i], body.offsets[i], body.strides[i], uint64_t(end > 0 ? end : 0)});
    }
    return true;
}

GpuProbe run() {
    GpuProbe probe;
    probe.canCreateFromHandle = AHardwareBuffer_canCreateFromHandle();
    if (!probe.canCreateFromHandle) {
        addLine(probe, "createFromHandle: missing, dmabuf off (Linux apps copy each frame)");
        return probe;
    }
    probe.eglFormats = queryEglFormats();
    addLine(probe, "createFromHandle: yes; EGL dmabuf formats: " + std::to_string(probe.eglFormats.size()));
    BufferIds ids(0x7f);
    std::set<uint32_t> halFormats;
    for (const FormatInfo& info : knownFormats()) {
        if (!info.isYuv) halFormats.insert(info.halFormat);
    }
    for (uint32_t halFormat : halFormats) {
        for (const Usage& usage : kUsages) {
            AHardwareBuffer_Desc desc{};
            desc.width = 64;
            desc.height = 64;
            desc.layers = 1;
            desc.format = halFormat;
            desc.usage = usage.bits;
            char head[48];
            std::snprintf(head, sizeof head, "hal %u %s: ", halFormat, usage.name);
            AHardwareBuffer* buffer = nullptr;
            if (AHardwareBuffer_allocate(&desc, &buffer) != 0) {
                addLine(probe, std::string(head) + "not allocated");
                continue;
            }
            DmabufBuffer planes;
            std::string why;
            if (planesOf(buffer, planes, why)) {
                char got[64];
                std::snprintf(got, sizeof got, "%s modifier 0x%" PRIx64 " planes %zu", fourcc(planes.format).c_str(),
                              planes.modifier, planes.planes.size());
                AHardwareBuffer* imported = importPlanes(planes, ids, &why);
                if (imported) {
                    AHardwareBuffer_release(imported);
                    auto formats = formatsProvenBy(planes.format, planes.modifier);
                    for (const FormatModifier& fm : formats) {
                        if (std::find(probe.proven.begin(), probe.proven.end(), fm) == probe.proven.end())
                            probe.proven.push_back(fm);
                    }
                    addLine(probe, std::string(head) + got + ": ok" + (formats.empty() ? " (not offered)" : ""));
                } else {
                    addLine(probe, std::string(head) + got + ": " + why);
                }
            } else {
                addLine(probe, std::string(head) + why);
            }
            AHardwareBuffer_release(buffer);
        }
    }
    addLine(probe, probe.isUsable() ? "result: dmabuf ON, " + std::to_string(probe.proven.size()) + " proven format/modifier pairs"
                                    : std::string("result: dmabuf OFF (Linux apps copy each frame)"));
    return probe;
}

}  // namespace

const GpuProbe& probeGpu() {
    static const GpuProbe probe = run();
    return probe;
}

}  // namespace pcwl
