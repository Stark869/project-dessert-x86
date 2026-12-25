#!/bin/sh
# Monitor and dock fixes from the stable kernel (kernel.org linux-6.18.y, 6.18.42 to 6.18.71, and Linux 7.2) that our 6.18.39 does not have, applied to
# the kernel source root (default /build/src). Run inside dessert-kbuild. Idempotent: a stamp per patch in .dessert-stable/.
#   0001-0007  DisplayPort MST (docks with several monitors): a dock unplugged while it is being probed, endless or damaged messages from
#              a dock, a monitor disconnected while its stream is set up (i915).
#   0008-0012  Thunderbolt/USB4: docks that need longer to become ready, routers not ready yet, bandwidth groups, unplugging.
#   0013-0016  Copy protection (HDCP) on a dock's monitor locked the dock's state through a lock context that no longer existed: the kernel
#              crashed in modeset_lock, or the monitor went black (Latitude 7400 + WD19TBS, report bb527efb). From mainline; 6.18.y has none.
#   0017-0018  HDCP: more streams than the array holds, a sequence number that goes back (0017's context changed to follow 0016).
#   0019       Bluetooth (btusb): receive work still running after the adapter is gone.
# Each file is the stable commit itself (its id is on the "From" line). Drop 0001-0012 once the kernel is 6.18.55 or newer, 0017-0019 at
# 6.18.71; 0013-0016 stay until a kernel has them.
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
