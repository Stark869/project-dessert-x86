#!/bin/sh
# Build SwiftShader, Google's Vulkan driver that draws with the processor, as an Android driver: OUT_FOLDER/vulkan.swiftshader.so.
#   tools/swiftshader-android/build.sh SYSTEM_LIB64 [OUT_FOLDER]                 (OUT_FOLDER: build/swr)
#
# For graphics chips that nothing better exists for; hook.sh puts it in the place of Google's vulkan.intel.so. SYSTEM_LIB64 is
# system/lib64 of Google's image: the driver is linked against its liblog, libcutils, libhardware, libnativewindow and libsync.
# Takes about 40 minutes with 8 cores; KEEP_BUILD=1 goes on with the last build. Sources and the NDK (650 MB) stay in the docker volume
# dessert-swsr. Test: tools/vulkan-test/run.py.
set -eu
TOOLS=$(cd "$(dirname "$0")/.." && pwd)
[ $# -ge 1 ] || { sed -n '3,4s/^# *//p' "$0" >&2; exit 2; }
OUT=${2:-$TOOLS/../build/swr}
mkdir -p "$OUT"
docker build -q --platform linux/amd64 -t dessert-swbuild - > /dev/null <<'IMAGE'
FROM debian:trixie-slim
RUN apt-get update && apt-get install -y --no-install-recommends binutils ca-certificates cmake curl git ninja-build python3 unzip && rm -rf /var/lib/apt/lists/*
IMAGE
docker run --rm -i --platform linux/amd64 -e KEEP_BUILD="${KEEP_BUILD:-0}" -v dessert-swsr:/w -v "$TOOLS:/tools:ro" -v "$(cd "$1" && pwd):/google:ro" \
  -v "$(cd "$OUT" && pwd):/out" dessert-swbuild bash -eu <<'IN_CONTAINER'
. /tools/android_sources.sh
S=/w/swiftshader B=/w/swiftshader-build NDK=/w/android-ndk-r27c
get_ndk r27c
get_android_headers
get_git $S https://swiftshader.googlesource.com/SwiftShader cddb5c91b23ff70a1f607ea31610aa0d7f4b5ad5
python3 $S/src/commit_id.py gen $S/src/Vulkan/commit.h

# Its CMake files know Android only as a part of Android's own build. android.cmake has what is missing: it is read twice, where they
# decide about the system, and after the library is described. The library's list of exported names is Android's instead of Linux's.
change() { # change FILE OLD-LINE NEW-LINE
  [ "$(grep -cxF -- "$2" "$1")" = 1 ] || { echo "$1 has changed: no line '$2'" >&2; exit 1; }
  python3 - "$@" <<'P'
import sys
path, old, new = sys.argv[1:]
text = open(path).read()
open(path, 'w').write(text.replace('\n' + old + '\n', '\n' + new + '\n'))
P
}
change $S/CMakeLists.txt '    set(CMAKE_CXX_FLAGS "-DANDROID_NDK_BUILD")' '    include(/tools/swiftshader-android/android.cmake)'
change $S/src/Vulkan/CMakeLists.txt 'set_shared_library_export_map(vk_swiftshader ${CMAKE_CURRENT_SOURCE_DIR})' 'include(/tools/swiftshader-android/android.cmake)'

# Android has these two inside of its libc
mkdir -p /w/empty; for name in pthread rt; do [ -f /w/empty/lib$name.a ] || ar rc /w/empty/lib$name.a; done
[ "$KEEP_BUILD" = 1 ] || rm -rf $B
quietly swiftshader-setup cmake -S $S -B $B -G Ninja -DCMAKE_TOOLCHAIN_FILE=$NDK/build/cmake/android.toolchain.cmake -DANDROID_ABI=x86_64 \
  -DANDROID_PLATFORM=android-34 -DANDROID_STL=c++_static -DCMAKE_BUILD_TYPE=Release -DCMAKE_CXX_FLAGS=-Wno-missing-field-initializers \
  -DCMAKE_SHARED_LINKER_FLAGS="-L/w/empty -Wl,--allow-shlib-undefined" -DSWIFTSHADER_WARNINGS_AS_ERRORS=OFF -DSWIFTSHADER_BUILD_TESTS=OFF \
  -DSWIFTSHADER_BUILD_BENCHMARKS=OFF -DSWIFTSHADER_BUILD_PVR=OFF -DSWIFTSHADER_BUILD_WSI_XCB=OFF -DSWIFTSHADER_BUILD_WSI_WAYLAND=OFF
quietly swiftshader-build ninja -C $B vk_swiftshader
$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strip --strip-unneeded -o /out/vulkan.swiftshader.so $B/libvk_swiftshader.so
sha256sum /out/vulkan.swiftshader.so
IN_CONTAINER
