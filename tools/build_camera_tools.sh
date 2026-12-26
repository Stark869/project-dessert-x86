#!/bin/sh
# Build and test the two programs in usb/device: ipu3-webcam (kernel/ipu3cam) and dessert-autorotate (kernel/dessert-autorotate.c).
# Uses the image dessert-kbuild (kernel/docker), or this computer's gcc with HOST=1. The results are committed.
set -e
cd "$(dirname "$0")/.."
if [ -z "$HOST" ]; then
  exec docker run --rm -u "$(id -u):$(id -g)" -v "$PWD:/src" -e HOST=1 dessert-kbuild sh /src/tools/build_camera_tools.sh
fi
build() { # NAME SOURCE...: static, because Android has another C library
  _name=$1; shift
  gcc -O3 -Wall -Wextra -Werror -D_GNU_SOURCE -static -pthread -s -Wl,--build-id=none -o "usb/device/$_name" "$@" -lm
  echo "usb/device/$_name: $(wc -c < "usb/device/$_name") bytes"
}
build ipu3-webcam kernel/ipu3cam/*.c
build dessert-autorotate kernel/dessert-autorotate.c
usb/device/ipu3-webcam --selftest
