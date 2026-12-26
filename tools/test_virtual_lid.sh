#!/bin/sh
# The lid that hook.sh gives to a PC without one, with a made-up /sys and /proc: who gets it, and what Android's init and uinput are told.
HERE=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d) || exit 1; trap 'rm -rf "${T:?}"' EXIT
sed -n '/^# --- virtual lid /,/^# --- end virtual lid/p' "$HERE/usb/hook.sh" > "$T/part.sh"
. "$T/part.sh"
log() { echo "$*" >> "$C/log"; }
bad=0 cases=0 N=12 DESSERT_NEW_ROOT=$T/android LID=lid
mkdir -p "$T/android/system/bin"; : > "$T/android/system/bin/uinput"

# is yes|no TITLE CHASSIS "SOCKET..." [SWITCHES]    SWITCHES: what the input devices have, in hex
is() {
  cases=$((cases + 1)); C=$T/$cases                  # a folder of its own for each case
  SYSFS=$C/sys DESSERT_INPUT_DEVICES=$C/inputs DESSERT_VIRTUAL_LID_JSON=$C/$LID
  mkdir -p "$SYSFS/class/drm" "$SYSFS/class/dmi/id"; : > "$C/log"
  [ -z "$3" ] || echo "$3" > "$SYSFS/class/dmi/id/chassis_type"
  for socket in $4; do mkdir "$SYSFS/class/drm/card1-$socket"; done
  for switches in ${5:-10 140}; do printf 'N: Name="x"\nB: EV=21\nB: SW=%s\n\n' "$switches"; done > "$C/inputs"
  dessert_virtual_lid_config
  got=no; [ -z "$DESSERT_VIRTUAL_LID_SERVICE" ] || got=yes
  if [ $got = yes ] && { [ ! -s "$C/lid" ] || [ "$DESSERT_VIRTUAL_LID_START" != "    start dessert_virtual_lid" ]; }; then got="half of it"; fi
  if [ "$got" = no ] && [ -e "$C/lid" ]; then got="a file for nothing"; fi
  if [ "$got" = "$1" ]; then echo "PASS $2"; else echo "FAIL $2: $got ($(cat "$C/log"))"; bad=1; fi
}
is yes "mini PC with seven sockets (issue 105)" "" "DP-1 DP-2 DP-3 HDMI-A-1 HDMI-A-2 HDMI-A-3 HDMI-A-4 Writeback-1"
grep -q 'no built-in screen' "$C/log" || { echo "FAIL the reason is not in the log"; bad=1; }
for panel in eDP-1 LVDS-1 DSI-1; do is no "built-in screen: $panel" "" "$panel DP-1 HDMI-A-1"; done
for type in 3 7 13 35; do is yes "desktop of type $type with a socket for a built-in screen" $type "eDP-1 DP-1"; done
for type in 8 9 10 14 30 31 32; do is no "laptop or tablet of type $type" $type "eDP-1 DP-1"; done
is no "a PC that has a lid switch" "" "DP-1" "10 1"
is no "the lid is one of more switches" "" "DP-1" "10 2b"
is no "a desktop with a lid switch" 13 "eDP-1" "1"
is no "no graphics driver" "" ""
is no "only a socket that is none" "" "Writeback-1"
VIRTUAL_LID=0; is no "VIRTUAL_LID=0" "" "DP-1"
VIRTUAL_LID=1; is yes "VIRTUAL_LID=1 on a laptop" 10 "eDP-1" 1
VIRTUAL_LID=maybe; is yes "a setting that means nothing: by itself, a PC" "" "DP-1"; is no "a setting that means nothing: by itself, a laptop" "" "eDP-1"
unset VIRTUAL_LID
DESSERT_NEW_ROOT=$T/none; is no "Android without uinput" "" "DP-1"; DESSERT_NEW_ROOT=$T/android
LID=none/lid; is no "no place for the file" "" "DP-1"; LID=lid

is yes "for the last checks" "" "DP-1"
printf '%s\n' "$DESSERT_VIRTUAL_LID_SERVICE" > "$C/service"
python3 - "$C/lid" "$C/service" "$HERE/usb/hook.sh" <<'P' || bad=1
import json, sys
lid, service, hook = (open(path).read() for path in sys.argv[1:])
lid = json.loads(lid)
told = {part['type']: part['data'] for part in lid['configuration']}
first, *options = service.splitlines()
checks = {
    'uinput is told of a switch that is a lid (linux/input-event-codes.h)': lid['command'] == 'register' and told == {'UI_SET_EVBIT': [5], 'UI_SET_SWBIT': [0]},
    'the service is one line, and has no $, which init would replace': first.startswith('service dessert_virtual_lid /system/bin/sh -c "') and first.endswith('"') and '$' not in service,
    'its output is in the folder of this boot': '/logs/boot-12/virtual-lid.txt' in first,
    'init starts it only when told to, as shell': {'disabled', 'seclabel u:r:shell:s0'} <= {line.strip() for line in options},
    'hook.sh writes both parts for init': '\n$DESSERT_VIRTUAL_LID_START\n' in hook and '\n$DESSERT_VIRTUAL_LID_SERVICE\n' in hook,
}
for what, good in checks.items():
    print('PASS' if good else 'FAIL', what)
sys.exit(not all(checks.values()))
P
[ $bad = 0 ] && echo VIRTUAL_LID_TEST_PASS || { echo VIRTUAL_LID_TEST_FAIL; exit 1; }
