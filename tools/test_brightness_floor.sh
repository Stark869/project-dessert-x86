#!/bin/sh
# hook.sh dessert_brightness_floor_overlay (Google's lock-screen brightness floor set as SystemUI plugins) and its overlay APK.
# The writable-/vendor case only (the tmpfs fallback needs mount: same code as dessert_settings_updater_entry, covered on
# hardware). Prints BRIGHTNESS_FLOOR_TEST_PASS.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
FAILS=0
ok() { echo "ok - $1"; }
bad() { echo "FAIL: $1"; FAILS=$((FAILS + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
APK=dessert-brightness-floor.apk
sed -n '/^dessert_brightness_floor_overlay() {$/,/^}$/p' "$ROOT/usb/hook.sh" > "$T/fn.sh"
check "hook.sh defines and calls dessert_brightness_floor_overlay" "[ -s '$T/fn.sh' ] && grep -qx 'dessert_brightness_floor_overlay' '$ROOT/usb/hook.sh'"
check "it runs after the Settings updater entry (which may replace /vendor/overlay with a tmpfs)" \
  "[ \$(grep -nx 'dessert_brightness_floor_overlay' '$ROOT/usb/hook.sh' | cut -d: -f1) -gt \$(grep -nx 'dessert_settings_updater_entry' '$ROOT/usb/hook.sh' | cut -d: -f1) ]"
run() { ( log() { echo "$*" >> "$T/log"; }; G=$T/g; NEWROOT=$T/new; . "$T/fn.sh"; dessert_brightness_floor_overlay ); }
mkdir -p "$T/g/display" "$T/new/vendor/overlay"
: > "$T/log"; run
check "no APK on the stick: nothing added, nothing logged as added" "[ ! -e '$T/new/vendor/overlay/$APK' ] && ! grep -q 'brightness floor set' '$T/log'"
cp "$ROOT/usb/display/$APK" "$T/g/display/"; : > "$T/log"; run
check "overlay copied to /vendor/overlay, 0644, logged" "cmp -s '$ROOT/usb/display/$APK' '$T/new/vendor/overlay/$APK' && [ \"\$(stat -c %a '$T/new/vendor/overlay/$APK')\" = 644 ] && grep -q 'brightness floor set' '$T/log'"
: > "$T/log"; run
check "second run: already in place" "grep -q 'brightness floor overlay in place' '$T/log'"
rm -f "$T/new/vendor/overlay/$APK"; : > "$T/log"; ( BRIGHTNESS_FLOOR=0; export BRIGHTNESS_FLOOR; run )
check "BRIGHTNESS_FLOOR=0: skipped" "[ ! -e '$T/new/vendor/overlay/$APK' ] && grep -q 'BRIGHTNESS_FLOOR=0' '$T/log'"
check "the committed overlay matches its sources and is signed" "sh '$ROOT/tools/build_brightness_floor_overlay.sh' --check >/dev/null 2>&1"
check "the APK is in every stick and install list" \
  "for f in usb/install.sh tools/deploy_stick.sh tools/make_dessert86_image.sh tools/install_dualboot.sh; do grep -q 'display' \"$ROOT/\$f\" || exit 1; done"
check "dessert.cfg documents BRIGHTNESS_FLOOR" "grep -q 'BRIGHTNESS_FLOOR' '$ROOT/usb/dessert.cfg'"
V=$ROOT/framework-overlay/brightness-floor/res/values/config.xml
check "the floor is the float (Google sets only the integer, which Android ignores when the float is set)" \
  "grep -q 'name=\"config_screenBrightnessSettingMinimumFloat\" type=\"dimen\" format=\"float\">0.02<' '$V'"
[ $FAILS = 0 ] && { echo BRIGHTNESS_FLOOR_TEST_PASS; exit 0; }
echo "$FAILS FAILED"; exit 1
