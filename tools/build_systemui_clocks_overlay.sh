#!/bin/sh
# Build (or, with --check, verify) usb/display/dessert-systemui-clocks.apk: a static overlay of Google's SystemUI that adds the
# lock-screen clock plugins (SystemUIClocks-*) to config_pluginAllowlist (systemui-overlay/clock-plugins/res/values/config.xml)
# with tools/build_static_rro.py (no aapt2/apksigner needed; needs python3 with the `cryptography` package). The APK is
# committed; rebuild it only when the values change. hook.sh (dessert_systemui_clocks_overlay) puts it in /vendor/overlay.
#   tools/build_systemui_clocks_overlay.sh [OUT.apk]      build (signed with a throwaway key; no key is kept)
#   tools/build_systemui_clocks_overlay.sh --check [APK]  verify the signature and that the APK matches the sources
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
PKG=org.dessert86.overlay.systemui.clocks
PRIORITY=103
TARGET=com.android.systemui
VALUES=$ROOT/systemui-overlay/clock-plugins/res/values/config.xml
APK=$ROOT/usb/display/dessert-systemui-clocks.apk
if [ "${1:-}" = --check ]; then
  exec python3 -I "$ROOT/tools/build_static_rro.py" verify --package "$PKG" --priority "$PRIORITY" --target "$TARGET" --values "$VALUES" "${2:-$APK}"
fi
exec python3 -I "$ROOT/tools/build_static_rro.py" build --package "$PKG" --priority "$PRIORITY" --target "$TARGET" --values "$VALUES" "${1:-$APK}"
