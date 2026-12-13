#!/bin/sh
# Tests libnb (tools/libnb): upstream's host tests of the patch engine, that usb/libnb.so is what tools/libnb/build.sh makes
# from the source here (when the NDK is installed), and that the patch table matches the libhoudini.so of the Google build in
# lapis/parts (when it and the dessert-erofs docker image are here). Prints LIBNB_TEST_PASS.
#   sh tools/test_libnb.sh
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
U=$HERE/libnb/upstream
T=$(mktemp -d "${TMPDIR:-/tmp}/libnbtest.XXXXXX"); trap 'rm -rf "$T"' EXIT
fails=0
check() { if eval "$2" > "$T/out" 2>&1; then echo "ok - $1"; else echo "FAIL: $1"; sed 's/^/  /' "$T/out" | tail -15; fails=$((fails+1)); fi; }

check "patchHex host test" 'g++ -std=c++17 -Wall -Wextra -I"$U/include" -I"$U/test" -o "$T/patchhex_test" "$U/test/patchhex_test.cpp" -ldl && "$T/patchhex_test"'
check "patch engine host test (byte checks, refusals)" 'gcc -shared -fPIC -o "$T/libprobe_target.so" "$U/test/probe_target.c" &&
  g++ -std=c++20 -Wall -Wextra -I"$U/include" -I"$U/test" -o "$T/patch_engine_test" "$U/test/patch_engine_test.cpp" "$U/src/patch_engine.cpp" "$U/src/houdini_17_39885_patches.cpp" -ldl &&
  "$T/patch_engine_test" "$T/libprobe_target.so"'
check "usb/libnb.so is present" '[ -s "$REPO/usb/libnb.so" ]'

NDK=${ANDROID_NDK_HOME:-$(ls -d "$HOME"/Android/Sdk/ndk/* 2>/dev/null | sort -V | tail -1)}
if [ -n "$NDK" ] && [ -x "$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/clang++" ]; then
  check "usb/libnb.so is the build of tools/libnb/upstream" 'OUT="$T/libnb.so" sh "$HERE/libnb/build.sh" && cmp "$T/libnb.so" "$REPO/usb/libnb.so"'
else
  echo "skip - rebuild check (no Android NDK)"
fi

PARTS=${PARTS:-$REPO/lapis/parts}
if [ -f "$PARTS/system_a.img" ] && docker image inspect dessert-erofs >/dev/null 2>&1; then
  docker run --rm --network none -v "$PARTS:/w:ro" dessert-erofs dump.erofs --path=/system/lib64/libhoudini.so --cat /w/system_a.img > "$T/libhoudini.so" 2>/dev/null
  check "patch table matches lapis/parts' libhoudini.so" 'python3 -I "$U/tools/check-patches.py" "$T/libhoudini.so" "$U/src/houdini_17_39885_patches.cpp"'
else
  echo "skip - patch table vs Google's libhoudini.so (no lapis/parts or no dessert-erofs image)"
fi

[ "$fails" = 0 ] && echo LIBNB_TEST_PASS || { echo "$fails check(s) failed"; exit 1; }
