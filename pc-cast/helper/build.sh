#!/bin/sh
# Build the PC Cast root uinput helper (pc-cast/helper/uinput_helper.c) into build/pc-cast/uinput_helper and copy it to
# usb/pc-cast-uinput-helper. Statically linked so it needs nothing from the system at runtime.
#   sh pc-cast/helper/build.sh           x86_64 (the image's ABI)
#   ABI=arm64-v8a sh pc-cast/helper/build.sh   aarch64
# Needs the Android NDK (ANDROID_HOME/ndk/<ver>, default ~/Android/Sdk). Nothing is downloaded.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
ABI=${ABI:-x86_64}
API=${API:-30}
SDK=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Android/Sdk}}
NDK=$(ls -d "$SDK"/ndk/* 2>/dev/null | sort -V | tail -n 1)
[ -n "$NDK" ] || { echo "missing NDK under $SDK/ndk" >&2; exit 1; }
BIN=$(ls -d "$NDK"/toolchains/llvm/prebuilt/*/bin 2>/dev/null | head -n 1)
[ -n "$BIN" ] || { echo "missing NDK clang toolchain" >&2; exit 1; }

case "$ABI" in
  x86_64)     TRIPLE=x86_64-linux-android ;;
  arm64-v8a)  TRIPLE=aarch64-linux-android ;;
  *) echo "unknown ABI $ABI" >&2; exit 1 ;;
esac
CC="$BIN/${TRIPLE}${API}-clang"
[ -x "$CC" ] || { echo "missing $CC" >&2; exit 1; }

OUT=$ROOT/build/pc-cast
mkdir -p "$OUT"
echo "== clang ($ABI, API $API)"
"$CC" -static -O2 -s -Wall -Wextra -o "$OUT/uinput_helper" "$HERE/uinput_helper.c"
cp "$OUT/uinput_helper" "$ROOT/usb/pc-cast-uinput-helper"
"$CC" -static -O2 -s -Wall -Wextra -o "$OUT/test_client" "$HERE/test_client.c"   # (tools/qemu_pccast_test.py)
file "$OUT/uinput_helper" 2>/dev/null || true
ls -l "$ROOT/usb/pc-cast-uinput-helper"
echo "built $OUT/uinput_helper -> usb/pc-cast-uinput-helper"
