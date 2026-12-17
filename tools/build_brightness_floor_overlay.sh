#!/bin/sh
# Build (or, with --check, verify) usb/display/dessert-brightness-floor.apk, the static overlay of framework-res that sets
# the lowest slider brightness (framework-overlay/brightness-floor), with tools/build_static_rro.py. The APK is committed;
# rebuild it only when the value changes.
#   tools/build_brightness_floor_overlay.sh [OUT.apk]      build (signed with a throwaway key)
#   tools/build_brightness_floor_overlay.sh --check [APK]  verify the signature and that the APK matches the sources
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
PKG=org.dessert86.overlay.brightness.floor
PRIORITY=104
VALUES=$ROOT/framework-overlay/brightness-floor/res/values/config.xml
APK=$ROOT/usb/display/dessert-brightness-floor.apk
if [ "${1:-}" = --check ]; then
  exec python3 -I "$ROOT/tools/build_static_rro.py" verify --package "$PKG" --priority "$PRIORITY" --values "$VALUES" "${2:-$APK}"
fi
exec python3 -I "$ROOT/tools/build_static_rro.py" build --package "$PKG" --priority "$PRIORITY" --values "$VALUES" "${1:-$APK}"
