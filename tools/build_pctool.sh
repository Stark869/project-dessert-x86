#!/bin/sh
# Build tools/pctool/dessert_pctool.c (Fn key names, USB Wi-Fi sticks in disk mode, radio keys, AMD panel power saving) into
# usb/installer/bin/dessert-pctool: static (stage0 runs it before Android), stamped with the sources' sha256 (tools/test_pctool.sh
# refuses a binary that does not match them).
#   tools/build_pctool.sh [OUT]
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SRC=$ROOT/tools/pctool
OUT=${1:-$ROOT/usb/installer/bin/dessert-pctool}
SHA=$(cat "$SRC/dessert_pctool.c" "$SRC/key_names.h" | sha256sum | cut -c1-64)
${CC:-gcc} ${PCTOOL_CFLAGS:-} -std=gnu11 -O2 -Wall -Wextra -Werror -static -s -DDESSERT_SRC_SHA="\"$SHA\"" -o "$OUT.tmp" "$SRC/dessert_pctool.c"
mv "$OUT.tmp" "$OUT"
"$OUT" version
ls -l "$OUT"
