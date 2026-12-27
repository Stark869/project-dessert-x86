// Project Dessert x86: the formats a gralloc buffer that came back through the importer proves (android/gpu_probe.cc).
#include "check.hh"
#include "core/formats.h"

using namespace pcwl;

constexpr uint64_t kIntelYTiled = (1ull << 56) | 2;  // I915_FORMAT_MOD_Y_TILED
constexpr uint64_t kIntelYTiledCcs = (1ull << 56) | 4;  // I915_FORMAT_MOD_Y_TILED_CCS: an aux plane

static void aBgraBufferProvesArgbAndXrgb() {
    auto out = formatsProvenBy(kDrmArgb8888, kIntelYTiled);
    CHECK_EQ(out.size(), size_t(2));
    CHECK((out[0] == FormatModifier{kDrmArgb8888, kIntelYTiled}));
    CHECK((out[1] == FormatModifier{kDrmXrgb8888, kIntelYTiled}));
}

static void anRgbxBufferProvesOnlyXbgr() {
    auto out = formatsProvenBy(kDrmXbgr8888, kModLinear);
    CHECK_EQ(out.size(), size_t(1));
    CHECK((out[0] == FormatModifier{kDrmXbgr8888, kModLinear}));
}

static void compressedOrUnknownProveNothing() {
    CHECK(formatsProvenBy(kDrmArgb8888, kIntelYTiledCcs).empty());
    CHECK(formatsProvenBy(kDrmArgb8888, kModInvalid).empty());
    CHECK(formatsProvenBy(0x20203859u, kModLinear).empty());  // "Y8  ": not a format we know
    CHECK(formatsProvenBy(kDrmNv12, kModLinear).empty());     // YUV: SurfaceFlinger samples it differently
}

int main() {
    aBgraBufferProvesArgbAndXrgb();
    anRgbxBufferProvesOnlyXbgr();
    compressedOrUnknownProveNothing();
    return check_failures ? 1 : 0;
}
