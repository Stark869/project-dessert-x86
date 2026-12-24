#!/bin/sh
# Monitor and dock fixes from the stable kernel (kernel.org linux-6.18.y, 6.18.42 to 6.18.55) that our 6.18.39 does not have, applied to
# the kernel source root (default /build/src). Run inside dessert-kbuild. Idempotent: a stamp per patch in .dessert-stable/.
#   0001-0007  DisplayPort MST (docks with several monitors): a dock unplugged while it is being probed, endless or damaged messages from
#              a dock, a monitor disconnected while its stream is set up (i915).
#   0008-0012  Thunderbolt/USB4: docks that need longer to become ready, routers not ready yet, bandwidth groups, unplugging.
# Each file is the stable commit itself (its id is on the "From" line). Drop them once the kernel is 6.18.55 or newer.
# Already in the Android kernel: "xhci: Prevent queuing new commands if xhci is inaccessible".
set -e
P=${P:-/host/kernel/stable}
SRC=${SRC:-/build/src}
cd "$SRC"
STAMP=.dessert-stable
mkdir -p $STAMP
for p in "$P"/0*.patch; do
  n=$(basename "$p")
  if [ -f "$STAMP/$n" ]; then echo "stable: already applied $n"; continue; fi
  git apply -p1 "$p"
  : > "$STAMP/$n"
  echo "stable: applied $n"
done
