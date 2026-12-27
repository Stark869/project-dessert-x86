#!/bin/sh
# Builds usb/libnb.so: a native-bridge shim that loads Google's unmodified libhoudini.so, fixes 7 bytes of it in memory and
# forwards every ART callback to it. Source: SGNight/libnb (Apache-2.0), copied into upstream/ at the commit in UPSTREAM.
#   sh tools/libnb/build.sh            (needs the Android NDK: $ANDROID_NDK_HOME or ~/Android/Sdk/ndk/<newest>)
#   OUT=/path/libnb.so sh tools/libnb/build.sh
# The 7 bytes (upstream/README.md): 1-3 fix Houdini's workspace deadlock (ARM64 games freeze with "App isn't responding" or
# never draw a frame), 4-7 skip its four GenuineIntel checks so it also starts on AMD (inert on Intel). libnb checks every
# byte before writing it, so a different Houdini build is left alone (logcat tag "libnb"). tools/test_libnb.sh tests it.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
SRC=$HERE/upstream
OUT=${OUT:-$REPO/usb/libnb.so}
NDK=${ANDROID_NDK_HOME:-$(ls -d "$HOME"/Android/Sdk/ndk/* 2>/dev/null | sort -V | tail -1)}
BIN=$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin
[ -x "$BIN/clang++" ] || { echo "build.sh: no NDK clang++ under ${NDK:-?} (set ANDROID_NDK_HOME)" >&2; exit 1; }
T=$(mktemp -d "${TMPDIR:-/tmp}/libnb.XXXXXX"); trap 'rm -rf "$T"' EXIT
# Same flags as upstream's Android.bp: only NativeBridgeItf leaves the library (it is loaded into the zygote, and a static
# libc++ exporting its symbols would interpose on every app's own libc++). The file prefix map keeps the build reproducible.
"$BIN/clang++" --target=x86_64-linux-android30 -std=c++20 -O2 -fPIC -shared \
  -Wall -Wextra -Werror -Wno-unused-parameter -fvisibility=hidden \
  -ffile-prefix-map="$SRC"=libnb -DUSE_NATIVEBRIDGE='"libhoudini"' -DREAL_BRIDGE_PATH='"/system/lib64/libhoudini.so"' \
  -I"$SRC/include" "$SRC/src/main.cpp" "$SRC/src/patch_engine.cpp" "$SRC/src/houdini_17_39885_patches.cpp" \
  -static-libstdc++ -Wl,--exclude-libs,ALL -Wl,-soname,libnb.so -Wl,--build-id=sha1 -llog -ldl -o "$T/libnb.so"
"$BIN/llvm-strip" --strip-unneeded "$T/libnb.so"
EXPORTS=$("$BIN/llvm-nm" -D --defined-only "$T/libnb.so" | awk '{print $3}' | sort -u | tr '\n' ' ')
[ "$EXPORTS" = "NativeBridgeItf " ] || { echo "build.sh: libnb.so exports more than NativeBridgeItf: $EXPORTS" >&2; exit 1; }
"$BIN/llvm-readelf" -d "$T/libnb.so" | grep -q 'NEEDED.*libhoudini' && { echo "build.sh: libnb.so must not link libhoudini.so" >&2; exit 1; }
cp "$T/libnb.so" "$OUT"
echo "libnb.so: $(sha256sum "$OUT" | cut -d' ' -f1) $(wc -c < "$OUT") bytes -> $OUT (NDK $(basename "$NDK"))"
