#!/bin/sh
# Builds usb/installer/bin/camera-v4l2-probe (committed, static) from tools/camera_v4l2_probe.c in the kernel build image.
set -e
REPO=$(cd "$(dirname "$0")/.." && pwd)
docker run --rm -u "$(id -u):$(id -g)" -v "$REPO:/repo" "${IMAGE:-dessert-kbuild}" sh -ec '
  gcc -std=gnu11 -O2 -Wall -Wextra -Werror -static /repo/tools/camera_v4l2_probe.c -o /repo/usb/installer/bin/camera-v4l2-probe
  strip /repo/usb/installer/bin/camera-v4l2-probe'
ls -l "$REPO/usb/installer/bin/camera-v4l2-probe"
