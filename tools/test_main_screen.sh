#!/bin/sh
# Which graphics card becomes /dev/dri/card0 (the "main screen" part of usb/hook.sh), on made-up computers. mknod only writes a file with
# the device's numbers.   sh tools/test_main_screen.sh
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/mainscreen.XXXXXX"); trap 'rm -rf "$T"' EXIT
sed -n '/^# --- main screen/,/^# --- end main screen ---$/p' "$ROOT/usb/hook.sh" > "$T/block"
. "$T/block"
log() { echo "$*" >> "$T/log"; }
mknod() { echo "$5:$6" > "$3"; }
bad=0 n=0
card() { # PC, cardN, driver, minor, [connector status]...
  _d=$T/$1/sys/class/drm; mkdir -p "$_d/$2/device" "$T/$1/drivers/$3"
  ln -s "$T/$1/drivers/$3" "$_d/$2/device/driver"; echo "226:$4" > "$_d/$2/dev"; _k=$2; shift 4
  for _s in "$@"; do mkdir -p "$_d/$_k-${_s%%=*}"; echo "${_s#*=}" > "$_d/$_k-${_s%%=*}/status"; done
}
t() { # PC, its main card, what /dev/dri/card0 has to be
  n=$((n+1)); DESSERT_SYSFS_ROOT=$T/$1/sys; DESSERT_DRI=$T/$1/dri; : > "$T/log"
  dessert_drm_nodes 2> "$T/err"
  a="$(dessert_main_card) $(cat "$DESSERT_DRI/card0" 2>/dev/null)"
  [ "$a" = "$2 $3" ] && [ ! -s "$T/err" ] || { bad=$((bad+1)); echo "FAIL $1: wanted '$2 $3', got '$a'"; cat "$T/err"; }
}
card one card0 i915 0 eDP-1=connected HDMI-A-1=disconnected; echo 226:128 > "$T/one/sys/class/drm/card0/x"
mkdir -p "$T/one/sys/class/drm/renderD128"; echo 226:128 > "$T/one/sys/class/drm/renderD128/dev"
t one card0 226:0
[ "$(cat "$T/one/dri/renderD128")" = 226:128 ] && [ ! -s "$T/log" ] || { bad=$((bad+1)); echo "FAIL one: render node or message"; }
card firmware card0 simpledrm 0 Unknown-1=disconnected; card firmware card1 xe 1 eDP-1=connected; t firmware card1 226:1
[ "$(cat "$T/firmware/dri/card1")" = 226:1 ] && grep -q 'the screen is on card1' "$T/log" || { bad=$((bad+1)); echo "FAIL firmware: card1 or message"; }
card two card0 amdgpu 0 HDMI-A-1=disconnected; card two card1 i915 1 eDP-1=connected; t two card1 226:1
card dark card0 simpledrm 0; card dark card1 nouveau 1 DP-1=disconnected; t dark card1 226:1
card other card0 virtio_gpu 0 Virtual-1=disconnected; t other '' 226:0
mkdir -p "$T/none/sys/class/drm"; t none '' ''
[ $bad = 0 ] && echo "MAIN_SCREEN_TEST_PASS ($n computers)" || { echo "$bad FAILED"; exit 1; }
