#!/bin/sh
# OV02C10 webcam sensor with a 26 MHz external clock (some Samsung Galaxy Book3/Book4 boards). See the patch header.
# Applied to the kernel source root (default /build/src) inside dessert-kbuild. Idempotent through a stamp, like kernel/max98390/apply.sh.
# Drop it once the tree's driver accepts 26 MHz.
set -e
P=${P:-/host/kernel/ov02c10}
SRC=${SRC:-/build/src}
cd "$SRC"
STAMP=.dessert-ov02c10
n=0001-media-ov02c10-accept-a-26-MHz-external-clock.patch
mkdir -p $STAMP
if [ -f "$STAMP/$n" ]; then
  echo "ov02c10: already applied $n"
else
  git apply -p1 "$P/$n"   # git apply, not patch: the dessert-kbuild image has no patch(1)
  : > "$STAMP/$n"
  echo "ov02c10: applied $n"
fi
grep -q 'freq != OV02C10_MCLK_26MHZ' drivers/media/i2c/ov02c10.c
