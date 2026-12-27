#!/bin/sh
# Build dessert-linuxd (linux/containerd, from CapivaOS's pc-containerd) for the laptop: x86_64 Android 33, NDK clang,
# zstd 1.5.7 built in statically (Google's image has no libzstd for vendor binaries). Output: usb/linux/dessert-linuxd.
#
#   linux/build_daemon.sh            build
#   linux/build_daemon.sh --test     also run the host tests (gcc, the host's libzstd-dev)
#
# Needs: ANDROID_NDK (default: the newest ~/Android/Sdk/ndk/*), and the zstd source tarball
# build/capiva-deps/dl/zstd-1.5.7.tar.gz (https://github.com/facebook/zstd/releases/download/v1.5.7/, 2.4 MB).
# Nothing is downloaded here: a missing or different tarball stops the build.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SRC=$ROOT/linux/containerd
DEPS=${CAPIVA_DEPS:-$(cd "$ROOT/../../.." 2>/dev/null && pwd)/build/capiva-deps}
[ -d "$DEPS" ] || DEPS=$ROOT/build/capiva-deps
ZSTD_TGZ=$DEPS/dl/zstd-1.5.7.tar.gz
ZSTD_SHA=eb33e51f49a15e023950cd7825ca74a4a2b43db8354825ac24fc1b7ee09e6fa3
OUT=$ROOT/usb/linux/dessert-linuxd

NDK=${ANDROID_NDK:-$(ls -d "$HOME"/Android/Sdk/ndk/* 2>/dev/null | sort -V | tail -n 1)}
BIN=$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin
[ -x "$BIN/clang" ] || { echo "no NDK clang under $NDK" >&2; exit 1; }
[ -f "$ZSTD_TGZ" ] || { echo "missing $ZSTD_TGZ" >&2; exit 1; }
echo "$ZSTD_SHA  $ZSTD_TGZ" | sha256sum -c --quiet - || { echo "zstd tarball hash differs" >&2; exit 1; }

W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
tar xzf "$ZSTD_TGZ" -C "$W"
CC="$BIN/clang --target=x86_64-linux-android33"
make -s -C "$W/zstd-1.5.7/lib" CC="$CC" AR="$BIN/llvm-ar" ZSTD_LEGACY_SUPPORT=0 libzstd.a >/dev/null
mkdir -p "$(dirname "$OUT")"
# -Wno-unused-result: upstream builds with Soong, which does not mark these libc calls; the code is unchanged.
$CC -O2 -Wall -Wextra -Werror -std=gnu11 -ffile-prefix-map="$ROOT"=. -I"$SRC/src" -I"$W/zstd-1.5.7/lib" \
  -o "$OUT.part" "$SRC"/src/*.c "$W/zstd-1.5.7/lib/libzstd.a"
"$BIN/llvm-strip" "$OUT.part"
mv -f "$OUT.part" "$OUT"
chmod 0755 "$OUT"
echo "built $OUT ($(wc -c < "$OUT") bytes, $(sha256sum "$OUT" | cut -c1-16))"

if [ "${1:-}" = --test ]; then
  T=$W/host
  cp -r "$SRC" "$T"
  make -s -C "$T" test CFLAGS="-O1 -g -std=gnu11 -w -Isrc" 2>&1 | grep -E '^(ok|FAIL)|failed|^OK|^FAILED' || true
fi
