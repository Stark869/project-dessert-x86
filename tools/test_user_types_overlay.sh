#!/bin/sh
# hook.sh dessert_user_types_overlay (Private Space and app cloning) and its overlay APK. The read-only /product/overlay case
# runs in a user+mount namespace (unshare -rm) with a real tmpfs and bind mounts; skipped where unshare is not allowed.
# Prints USER_TYPES_OVERLAY_TEST_PASS.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
FAILS=0
ok() { echo "ok - $1"; }
bad() { echo "FAIL: $1"; FAILS=$((FAILS + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
APK=dessert-user-types.apk
sed -n '/^dessert_user_types_overlay() {$/,/^}$/p' "$ROOT/usb/hook.sh" > "$T/fn.sh"
check "hook.sh defines and calls dessert_user_types_overlay" "[ -s '$T/fn.sh' ] && grep -qx 'dessert_user_types_overlay' '$ROOT/usb/hook.sh'"
mkdir -p "$T/g/display" "$T/new/product/overlay/DisplayCutoutEmulationCorner"
echo google > "$T/new/product/overlay/FrameworkDesktopOverlay.apk"; echo corner > "$T/new/product/overlay/DisplayCutoutEmulationCorner/x.apk"
run() { ( log() { echo "$*" >> "$T/log"; }; G=$T/g; NEWROOT=$T/new; . "$T/fn.sh"; dessert_user_types_overlay ); }
: > "$T/log"; run
check "no APK on the stick: nothing added" "[ ! -e '$T/new/product/overlay/$APK' ] && ! grep -q 'enabled (' '$T/log'"
cp "$ROOT/usb/display/$APK" "$T/g/display/"; : > "$T/log"; run
check "writable /product/overlay: copied, 0644, logged" "cmp -s '$ROOT/usb/display/$APK' '$T/new/product/overlay/$APK' && [ \"\$(stat -c %a '$T/new/product/overlay/$APK')\" = 644 ] && grep -q 'app cloning enabled' '$T/log'"
: > "$T/log"; run
check "second run: already in place" "grep -q 'overlay in place' '$T/log'"
rm -f "$T/new/product/overlay/$APK"; : > "$T/log"; ( USER_PROFILES=0; export USER_PROFILES; run )
check "USER_PROFILES=0: skipped" "[ ! -e '$T/new/product/overlay/$APK' ] && grep -q 'USER_PROFILES=0' '$T/log'"
if unshare -rm true 2>/dev/null; then
  cat > "$T/ns.sh" <<NS
set -u
log() { echo "\$*" >> '$T/log'; }
G='$T/g'; NEWROOT='$T/new'; DESSERT_UT_KEEP='$T/keep'
rm -f '$T/new/product/overlay/$APK'
mount -t tmpfs tmpfs '$T/new/product/overlay'
mkdir '$T/new/product/overlay/DisplayCutoutEmulationCorner'
echo google > '$T/new/product/overlay/FrameworkDesktopOverlay.apk'; echo corner > '$T/new/product/overlay/DisplayCutoutEmulationCorner/x.apk'
mount --bind '$T/new/product/overlay' '$T/new/product/overlay' && mount -o remount,bind,ro '$T/new/product/overlay'
touch '$T/new/product/overlay/w' 2>/dev/null && echo WRITABLE >> '$T/log'
. '$T/fn.sh'; dessert_user_types_overlay
cat '$T/new/product/overlay/FrameworkDesktopOverlay.apk' '$T/new/product/overlay/DisplayCutoutEmulationCorner/x.apk' > '$T/seen'
cmp -s '$ROOT/usb/display/$APK' '$T/new/product/overlay/$APK' && echo same >> '$T/seen'
ls '$T/new/product/overlay' | wc -l >> '$T/seen'
NS
  : > "$T/log"; unshare -rm sh "$T/ns.sh"
  check "read-only /product/overlay: tmpfs with Google's file and folder kept and the overlay added" \
    "[ \"\$(cat '$T/seen' | tr '\n' ' ')\" = 'google corner same 3 ' ] && grep -q 'app cloning enabled' '$T/log' \
    && ! grep -q WRITABLE '$T/log' && [ -d '$T/keep' ]"
else
  echo "skip - read-only case (unshare -rm not allowed here)"
fi
check "the committed overlay matches its sources and is signed" "sh '$ROOT/tools/build_user_types_overlay.sh' --check >/dev/null 2>&1"
X=$ROOT/framework-overlay/user-types/res/xml/config_user_types.xml
check "both profile types enabled, Google's secondary-user line kept" \
  "grep -q 'profile.PRIVATE\" enabled=\"1\"' '$X' && grep -q 'profile.CLONE\" enabled=\"1\"' '$X' && grep -q 'full.SECONDARY\" max-allowed=\"249\"' '$X'"
check "priority above Google's FrameworkDesktopOverlay (200)" "grep -q 'android:priority=\"201\"' '$ROOT/framework-overlay/user-types/AndroidManifest.xml'"
check "dessert.cfg documents USER_PROFILES" "grep -q USER_PROFILES '$ROOT/usb/dessert.cfg'"
[ $FAILS = 0 ] && { echo USER_TYPES_OVERLAY_TEST_PASS; exit 0; }
echo "$FAILS FAILED"; exit 1
