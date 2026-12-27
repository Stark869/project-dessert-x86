#!/bin/sh
# Build tools/dessert_bowrestore.c (the /data checkpoint's restore/commit tool, usb/data_checkpoint.sh) into
# usb/installer/bin/dessert-bowrestore: static (stage0 runs it before Android, with only busybox), stamped with the source's sha256
# (`dessert-bowrestore version`; tools/test_bow_checkpoint.py refuses a binary that does not match the source).
#   tools/build_bowrestore.sh [OUT]
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SRC=$ROOT/tools/dessert_bowrestore.c
OUT=${1:-$ROOT/usb/installer/bin/dessert-bowrestore}
SHA=$(sha256sum "$SRC" | cut -c1-64)
${CC:-gcc} -std=gnu11 -O2 -Wall -Wextra -Werror -static -s -DDESSERT_SRC_SHA="\"$SHA\"" -o "$OUT.tmp" "$SRC"
mv "$OUT.tmp" "$OUT"
"$OUT" version
ls -l "$OUT"
