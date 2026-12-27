#!/bin/sh
# DISPLAY_PRIMARY and DISPLAY_EXTERNAL of dessert.cfg: what hook.sh makes of them in the vendor's build.prop.
HERE=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d) || exit 1; trap 'rm -rf "${T:?}"' EXIT
sed -n '/^# --- monitors /,/^# --- end monitors/p' "$HERE/usb/hook.sh" > "$T/part.sh"
printf 'a=1\nvendor.hwc.drm.internal_display_names=eDP-1\nvendor.hwc.drm.enable_external_displays=true\n' > "$T/build.prop"
bad=0
is() { # TITLE PRIMARY EXTERNAL WANTED
  got=$(log() { :; }; DROP='^nothing='; DISPLAY_PRIMARY=$2 DISPLAY_EXTERNAL=$3; . "$T/part.sh"; { grep -vE "$DROP" "$T/build.prop"; printf %s "$HWC_PROPS"; } | sort | sed 's/^vendor.hwc.drm.//' | xargs)
  if [ "$got" = "$4" ]; then echo "PASS $1"; else echo "FAIL $1: $got"; bad=1; fi
}
is "neither: Google's stay" "" "" "a=1 enable_external_displays=true internal_display_names=eDP-1"
is "another main monitor" "DP-1,HDMI-A-1" "" "a=1 enable_external_displays=true internal_display_names=DP-1,HDMI-A-1"
is "no more monitors" "" 0 "a=1 enable_external_displays=false internal_display_names=eDP-1"
is "both" DP-2 1 "a=1 enable_external_displays=true internal_display_names=DP-2"
is "things that mean nothing" 'DP-1;reboot' yes "a=1 enable_external_displays=true internal_display_names=eDP-1"
grep -qx '  printf %s "$HWC_PROPS"' "$HERE/usb/hook.sh" || { echo "FAIL hook.sh does not write them"; bad=1; }
[ $bad = 0 ] && echo MONITOR_SETTINGS_TEST_PASS || { echo MONITOR_SETTINGS_TEST_FAIL; exit 1; }
