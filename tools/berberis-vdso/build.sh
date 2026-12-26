#!/bin/sh
# Builds usb/berberis_vdso.so from vdso.S (what it is for: there, and docs/arm-translation.md).
#   sh tools/berberis-vdso/build.sh            needs the Android NDK: $ANDROID_NDK_HOME or ~/Android/Sdk/ndk/<newest>
#   OUT=/path/file.so sh tools/berberis-vdso/build.sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
OUT=${OUT:-$here/../../usb/berberis_vdso.so}
ndk=${ANDROID_NDK_HOME:-$(ls -d "$HOME"/Android/Sdk/ndk/* 2>/dev/null | sort -V | tail -n 1)}
bin=$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin
[ -x "$bin/clang" ] || { echo "berberis-vdso: no Android NDK (set ANDROID_NDK_HOME)" >&2; exit 1; }
# The name is the one the ARM linker knows it by. separate-loadable-segments: whoever reads this library in memory expects everything at the
# same distances as in the file, so nothing may be packed closer together there. Both hash tables, and pages of 16 KB, as in Google's.
"$bin/clang" --target=aarch64-linux-android35 -nostdlib -shared -o "$OUT" "$here/vdso.S" \
  -Wl,-soname,linux-vdso.so.1 -Wl,--hash-style=both -Wl,-z,max-page-size=16384 -Wl,-z,separate-loadable-segments -Wl,-z,now -Wl,--build-id=none -Wl,-s
size=$("$bin/llvm-readelf" --dyn-symbols "$OUT" | awk '$8 == "native_bridge_jni_trampolines" {print $3}')
[ "$size" = 3320 ] || { echo "berberis-vdso: the table has ${size:-no} bytes instead of 3320" >&2; exit 1; }
echo "berberis_vdso.so: $(sha256sum "$OUT" | cut -d' ' -f1), $(wc -c < "$OUT") bytes"
