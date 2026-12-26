#!/bin/sh
# usb/hook.sh: which temperature service Android gets, ours (usb/dessert_thermal_hal) or Google's. Two of them would both answer to the
# same name, and none would let a laptop overheat, so every way through is tried here.   Prints "test_thermal_hal_hook: PASS".
set -u
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
bad=0
want() { # TEXT COMMAND...
  _text=$1; shift
  "$@" || { echo "FAIL: $_text"; sed 's/^/      log: /' "$T/log"; bad=1; }
}
logged() { grep -q "$1" "$T/log"; }
not() { ! "$@"; }

sed -n '/^dessert_thermal_hal_select() {/,/^}/p; /^dessert_thermal_hal_hide_google() {/,/^}/p' usb/hook.sh > "$T/functions"
. "$T/functions"
log() { echo "$*" >> "$T/log"; }
mount() { echo "$*" >> "$T/mounts"; return $MOUNT_RESULT; }
# try SETTING ROOT [RESULT-OF-MOUNT]: as the start does it, with THERMAL_HAL=SETTING ("none": not in the settings file)
try() {
  : > "$T/log"; : > "$T/mounts"
  DESSERT_THERMAL_HAL_RC="from before" MOUNT_RESULT=${3:-0}
  if [ "$1" = none ]; then unset THERMAL_HAL; else THERMAL_HAL=$1; fi
  dessert_thermal_hal_select
  ( cd "$T"; dessert_thermal_hal_hide_google "$2" )
}
ours() { [ -n "$DESSERT_THERMAL_HAL_RC" ]; }
googles() { [ -z "$DESSERT_THERMAL_HAL_RC" ] && [ ! -s "$T/mounts" ]; }

# Google's file has the name of the program: "pixel" at first, "desktop" since build 17068098
G=$T/dessert; mkdir "$G"
for build in pixel desktop nothing; do
  mkdir -p "$T/$build/vendor/etc/init"
  : > "$T/$build/vendor/etc/init/thermal-symlinks-desktop.rc"
  [ $build = nothing ] || : > "$T/$build/vendor/etc/init/android.hardware.thermal-service.$build.rc"
done

for file in missing not-executable; do
  [ $file = missing ] || { : > "$G/dessert_thermal_hal"; chmod 644 "$G/dessert_thermal_hal"; }
  for setting in none 1; do
    try $setting "$T/desktop"
    want "$file, THERMAL_HAL $setting: Google's stays" googles
    want "$file, THERMAL_HAL $setting: the log says why" logged 'dessert_thermal_hal missing or not executable'
  done
done
chmod 755 "$G/dessert_thermal_hal"

try 0 "$T/desktop"
want "THERMAL_HAL=0: Google's" googles
want "THERMAL_HAL=0 is in the log" logged "Google's (THERMAL_HAL=0)"

for build in pixel desktop; do
  for setting in none 1; do
    try $setting "$T/$build"
    want "$build, THERMAL_HAL $setting: ours" ours
    want "$build: Google's file is emptied, and no other" \
      [ "$(cat "$T/mounts")" = "--bind /tmp/empty.rc $T/$build/vendor/etc/init/android.hardware.thermal-service.$build.rc" ]
    want "$build: that is in the log" logged "Google's android.hardware.thermal-service.$build not started"
    want "$build: no problem is in the log" not logged 'cannot hide\|no Google thermal-service'
  done
  want "THERMAL_HAL=1 is in the log" logged 'selected (THERMAL_HAL=1)'
done
try none "$T/desktop"; want "the default is in the log" logged 'selected (THERMAL_HAL=unset, default 1)'

echo "$DESSERT_THERMAL_HAL_RC" > "$T/service"
want "the service starts our program" [ "$(head -n 1 "$T/service")" = "service dessert_thermal_hal /postinstall/dessert/dessert_thermal_hal" ]
for line in 'interface aidl android.hardware.thermal.IThermal/default' 'seclabel u:r:hal_thermal_default:s0' 'user system'; do
  want "the service has the line: $line" grep -qx "    $line" "$T/service"       # without a seclabel init does not start it
done
want "no \$ in the service: init would take it for a property" not grep -qF '$' "$T/service"

try 1 "$T/nothing"
want "Google's file has another name again: nothing is covered" [ ! -s "$T/mounts" ]
want "Google's file has another name again: that is in the log" logged 'no Google thermal-service rc found'
try 1 "$T/desktop" 1
want "Google's file cannot be covered: that is in the log" logged "cannot hide Google's android.hardware.thermal-service.desktop.rc"

: > "$T/log"
want "usb/dessert.cfg has THERMAL_HAL=1" grep -qx 'THERMAL_HAL=1' usb/dessert.cfg
want "hook.sh chooses" grep -qx ' *dessert_thermal_hal_select' usb/hook.sh
want "hook.sh covers Google's" grep -qx 'dessert_thermal_hal_hide_google /new' usb/hook.sh
want "the service gets into dessert.rc" grep -qF '$DESSERT_THERMAL_HAL_RC' usb/hook.sh
want "the program is built, not in git" git check-ignore -q usb/dessert_thermal_hal
for list in usb/install.sh tools/deploy_stick.sh tools/make_dessert86_image.sh tools/install_dualboot.sh; do
  want "$list copies the program" grep -q dessert_thermal_hal $list
done
[ $bad = 0 ] && echo "test_thermal_hal_hook: PASS"
exit $bad
