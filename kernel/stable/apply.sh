#!/bin/sh
# Dock fixes that android17-6.18-lts at 6.18.70 does not have, applied to the kernel source root (default /build/src). Run inside dessert-kbuild.
# Idempotent: a stamp per patch in .dessert-stable/. Each file is the upstream commit itself (its id is on the "From" line).
#   0012       Thunderbolt: work still running after another PC on the cable is gone. In 6.18.71: drop it there.
#   0013-0016  Copy protection (HDCP) on a dock's monitor locked the dock's state through a lock context that no longer existed: the kernel
#              crashed in modeset_lock, or the monitor went black (Latitude 7400 + WD19TBS, report bb527efb). From mainline; no 6.18.y has
#              them (0016's context follows the stream limit check, which 6.18.70 has).
#   0020       Ours: copy protection is never started on a dock's monitor with graphics older than display version 12 (up to Ice Lake): it cannot work there and
#              kept the monitor black with red flashes (same laptop, kernel #110).
# 0001-0011 and 0017-0019 (MST, Thunderbolt, HDCP, btusb) came with 6.18.70.
#   0021       Upstream 493daf5bf2 (7.4): 6.18.70 made debugfs_create_str() read-only without it, so Google's interconnect test client gave two
#              kernel warnings at every start.
#   0022       Ours: a dock that did not answer while it was starting is asked again (monitor black until replugged, same laptop, kernel #116).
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
