#!/bin/sh
# Build the compositor's JNI library (linux/compositor-app/native: core, wl, android) for the laptop: x86_64, Android
# API 34, NDK clang, libc++ static, linked with the static libffi, libwayland-server and libxkbcommon of
# linux/build_compositor_libs.sh. Protocol code comes from wayland-scanner in the dessert-linuxbuild image.
# Output: build/capiva-deps/compositor-jni/x86_64/libpcwayland_jni.so (linux/build_compositor_app.sh packs it).
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
DEPS=${CAPIVA_DEPS:-$(cd "$ROOT/../../.." 2>/dev/null && pwd)/build/capiva-deps}
[ -d "$DEPS" ] || DEPS=$ROOT/build/capiva-deps
NDK=${ANDROID_NDK:-$(ls -d "$HOME"/Android/Sdk/ndk/* 2>/dev/null | sort -V | tail -n 1)}
[ -f "$DEPS/android-x86_64/lib/libwayland-server.a" ] || { echo "run linux/build_compositor_libs.sh first" >&2; exit 1; }
mkdir -p "$DEPS/compositor-jni/x86_64"
docker run --rm -u "$(id -u):$(id -g)" -v "$NDK:/ndk:ro" -v "$DEPS:/deps" -v "$ROOT/linux/compositor-app:/src:ro" \
  dessert-linuxbuild sh -eu -c '
  B=/ndk/toolchains/llvm/prebuilt/linux-x86_64/bin; T=x86_64-linux-android34; P=/deps/android-x86_64
  G=/tmp/gen; O=/tmp/obj; mkdir -p "$G" "$O"
  for x in /src/protocol/*.xml; do n=$(basename "$x" .xml)
    wayland-scanner server-header "$x" "$G/$n-server-protocol.h" 2>/dev/null
    wayland-scanner private-code "$x" "$G/$n-protocol.c" 2>/dev/null
  done
  CF="--target=$T -O2 -fPIC -fvisibility=hidden -ffunction-sections -fdata-sections -ffile-prefix-map=/src=."
  INC="-I/src/native -I/src/compat -I$G -I$P/include"
  for c in "$G"/*.c; do "$B/clang" $CF $INC -c "$c" -o "$O/$(basename "$c" .c).o"; done
  export B CF INC O
  ls /src/native/core/*.cc /src/native/wl/*.cc /src/native/android/*.cc | xargs -P 8 -I{} sh -c '\''
    s={}; d=$(basename "$(dirname "$s")")
    "$B/clang++" $CF -std=c++20 -fno-rtti -Wall -Wextra -Werror -Wno-unused-parameter -Wno-missing-field-initializers \
      $INC -c "$s" -o "$O/$d-$(basename "$s" .cc).o"'\''
  "$B/clang++" --target=$T -shared -static-libstdc++ -Wl,--gc-sections -Wl,--exclude-libs,ALL -Wl,--build-id=none -Wl,-z,max-page-size=16384 \
    -o /deps/compositor-jni/x86_64/libpcwayland_jni.so "$O"/*.o \
    "$P/lib/libwayland-server.a" "$P/lib/libffi.a" "$P/lib/libxkbcommon.a" \
    -landroid -lnativewindow -lEGL -llog -lsync -ldl -lm
  "$B/llvm-strip" --strip-unneeded /deps/compositor-jni/x86_64/libpcwayland_jni.so
'
ls -la "$DEPS/compositor-jni/x86_64/libpcwayland_jni.so" | awk '{print "built", $9, $5, "bytes"}'
