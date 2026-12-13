#!/bin/sh
# hook.sh dessert_systemui_clocks_overlay (Google's lock-screen clock faces allowed as SystemUI plugins) and its overlay APK.
# The writable-/vendor case only (the tmpfs fallback needs mount: same code as dessert_settings_updater_entry, covered on
# hardware). Prints SYSTEMUI_CLOCKS_TEST_PASS.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
FAILS=0
ok() { echo "ok - $1"; }
bad() { echo "FAIL: $1"; FAILS=$((FAILS + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
APK=dessert-systemui-clocks.apk
sed -n '/^dessert_systemui_clocks_overlay() {$/,/^}$/p' "$ROOT/usb/hook.sh" > "$T/fn.sh"
check "hook.sh defines and calls dessert_systemui_clocks_overlay" "[ -s '$T/fn.sh' ] && grep -qx 'dessert_systemui_clocks_overlay' '$ROOT/usb/hook.sh'"
check "it runs after the Settings updater entry (which may replace /vendor/overlay with a tmpfs)" \
  "[ \$(grep -nx 'dessert_systemui_clocks_overlay' '$ROOT/usb/hook.sh' | cut -d: -f1) -gt \$(grep -nx 'dessert_settings_updater_entry' '$ROOT/usb/hook.sh' | cut -d: -f1) ]"
run() { ( log() { echo "$*" >> "$T/log"; }; G=$T/g; NEWROOT=$T/new; . "$T/fn.sh"; dessert_systemui_clocks_overlay ); }
mkdir -p "$T/g/display" "$T/new/vendor/overlay"
: > "$T/log"; run
check "no APK on the stick: nothing added, nothing logged as added" "[ ! -e '$T/new/vendor/overlay/$APK' ] && ! grep -q 'clock faces allowed' '$T/log'"
cp "$ROOT/usb/display/$APK" "$T/g/display/"; : > "$T/log"; run
check "overlay copied to /vendor/overlay, 0644, logged" "cmp -s '$ROOT/usb/display/$APK' '$T/new/vendor/overlay/$APK' && [ \"\$(stat -c %a '$T/new/vendor/overlay/$APK')\" = 644 ] && grep -q 'clock faces allowed' '$T/log'"
: > "$T/log"; run
check "second run: already in place" "grep -q 'clock overlay in place' '$T/log'"
rm -f "$T/new/vendor/overlay/$APK"; : > "$T/log"; ( LOCKSCREEN_CLOCKS=0; export LOCKSCREEN_CLOCKS; run )
check "LOCKSCREEN_CLOCKS=0: skipped" "[ ! -e '$T/new/vendor/overlay/$APK' ] && grep -q 'LOCKSCREEN_CLOCKS=0' '$T/log'"
check "the committed overlay matches its sources and is signed" "sh '$ROOT/tools/build_systemui_clocks_overlay.sh' --check >/dev/null 2>&1"
V=$ROOT/systemui-overlay/clock-plugins/res/values/config.xml
check "the list keeps Google's own com.android.systemui entry" "grep -q '<item>com.android.systemui</item>' '$V'"
check "the list holds the 7 clock packages" "[ \$(grep -c '<item>com.android.systemui.clocks\.' '$V') = 7 ]"
check "the APK is in every stick and install list" \
  "for f in usb/install.sh tools/deploy_stick.sh tools/make_dessert86_image.sh tools/install_dualboot.sh; do grep -q 'display' \"$ROOT/\$f\" || exit 1; done"
check "dessert.cfg documents LOCKSCREEN_CLOCKS" "grep -q 'LOCKSCREEN_CLOCKS' '$ROOT/usb/dessert.cfg'"
[ $FAILS = 0 ] && { echo SYSTEMUI_CLOCKS_TEST_PASS; exit 0; }
echo "$FAILS FAILED"; exit 1
