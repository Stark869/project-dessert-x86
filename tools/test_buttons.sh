#!/bin/sh
# Shell unit test of the Latitude 7320 side-button pieces (HANDOFF.md 2026-12-02), against fake sysfs trees and a fake getevent
# (no root, nothing touches the machine):
#   dessert_button_array_opts (usb/hwdetect.sh)   intel_hid enable_5_button_array=1: 7320 only with BUTTON_ARRAY=1, HP Elite x2 1012 G2 by default
#   dessert_volkeys_load      (usb/hwdetect.sh)   insmod dessert/kmod/dessert-volkeys.ko on the 7320 only (VOLUME_KEYS=0 = off)
#   dessert_keylog            (usb/hwdetect.sh)   keys.txt: button devices' events + power/volume/mute keys, never other keys
#   dessert_power_button_cmd  (usb/hook.sh)       POWER_BUTTON -> Settings.Global power_button_short_press
# plus the dessert.rc wiring. Prints BUTTONS_TEST_PASS.
#   sh tools/test_buttons.sh        (also: busybox sh tools/test_buttons.sh)
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
U=$HERE/../usb
T=$(mktemp -d "${TMPDIR:-/tmp}/buttons.XXXXXX"); trap 'rm -rf "$T"' EXIT
fails=0; n=0
ok()  { n=$((n+1)); echo "ok   $1"; }
bad() { n=$((n+1)); fails=$((fails+1)); echo "FAIL $1"; }
log() { echo "$*" >> "$T/log"; }

# ---------------------------------------------------------------- dessert_button_array_opts
. "$U/hwdetect.sh"
log() { echo "$*" >> "$T/log"; }
DESSERT_SYSFS_ROOT=$T/sys; export DESSERT_SYSFS_ROOT
mkdir -p "$T/sys/class/dmi/id"
echo 'Dell Inc.' > "$T/sys/class/dmi/id/sys_vendor"
echo 'Latitude 7320 Detachable' > "$T/sys/class/dmi/id/product_name"
MODOPTS=
[ -z "$(dessert_button_array_opts 2>/dev/null)" ] && ok "7320 default: no button array (power keeps its real release)" || bad "7320: button array forced by default"
BUTTON_ARRAY=1
[ "$(dessert_button_array_opts 2>/dev/null)" = 'options intel_hid enable_5_button_array=1' ] && ok "BUTTON_ARRAY=1: button array forced" || bad "BUTTON_ARRAY=1 ignored"
MODOPTS="intel_hid.enable_5_button_array=0"
[ -z "$(dessert_button_array_opts 2>/dev/null)" ] && ok "MODOPTS override respected" || bad "MODOPTS override ignored"
MODOPTS=
echo 'Latitude 7320' > "$T/sys/class/dmi/id/product_name"
[ -z "$(dessert_button_array_opts 2>/dev/null)" ] && ok "other laptop: no option" || bad "option written on another laptop"
unset BUTTON_ARRAY
echo 'Latitude 7320 Detachable' > "$T/sys/class/dmi/id/product_name"
echo 'HP' > "$T/sys/class/dmi/id/sys_vendor"; echo 'HP Elite x2 1012 G2' > "$T/sys/class/dmi/id/product_name"
[ "$(dessert_button_array_opts 2>/dev/null)" = 'options intel_hid enable_5_button_array=1' ] && ok "HP Elite x2 1012 G2 default: button array on" || bad "HP Elite x2 1012 G2: no button array by default"
BUTTON_ARRAY=0
[ -z "$(dessert_button_array_opts 2>/dev/null)" ] && ok "HP Elite x2 1012 G2, BUTTON_ARRAY=0: off" || bad "HP Elite x2 1012 G2: BUTTON_ARRAY=0 ignored"
unset BUTTON_ARRAY
echo 'HP Elite x2 1012 G1' > "$T/sys/class/dmi/id/product_name"
[ -z "$(dessert_button_array_opts 2>/dev/null)" ] && ok "other HP model: no option" || bad "option written on another HP model"
echo 'Dell Inc.' > "$T/sys/class/dmi/id/sys_vendor"; echo 'Latitude 7320 Detachable' > "$T/sys/class/dmi/id/product_name"
sed -n '/^dessert_modopts() {/,/^}/p' "$U/hwdetect.sh" | grep -q 'dessert_button_array_opts >> /etc/modprobe.d/dessert.conf' &&
  ok "dessert_modopts writes it" || bad "dessert_modopts does not write the button array option"

# ---------------------------------------------------------------- dessert_volkeys_load
G=$T/g; mkdir -p "$G/kmod"; : > "$G/kmod/dessert-volkeys.ko"
fake_insmod() { echo "$*" >> "$T/insmod"; [ -z "${FAKE_INSMOD_FAIL:-}" ]; }
DESSERT_INSMOD=fake_insmod
vk() { rm -f "$T/insmod"; : > "$T/log"; dessert_volkeys_load; }
vk
[ "$(cat "$T/insmod" 2>/dev/null)" = "$G/kmod/dessert-volkeys.ko" ] && grep -q 'dessert-volkeys loaded' "$T/log" &&
  ok "7320: dessert-volkeys loaded" || bad "7320: dessert-volkeys not loaded"
VOLUME_KEYS=0; vk; unset VOLUME_KEYS
[ ! -f "$T/insmod" ] && grep -q 'VOLUME_KEYS=0' "$T/log" && ok "VOLUME_KEYS=0: not loaded" || bad "VOLUME_KEYS=0 ignored"
FAKE_INSMOD_FAIL=1; vk; unset FAKE_INSMOD_FAIL
grep -q 'dessert-volkeys load FAILED' "$T/log" && ok "load failure logged" || bad "load failure not logged"
mv "$G/kmod/dessert-volkeys.ko" "$G/kmod/x"; vk; mv "$G/kmod/x" "$G/kmod/dessert-volkeys.ko"
[ ! -f "$T/insmod" ] && grep -q 'dessert-volkeys.ko missing' "$T/log" && ok "missing module logged" || bad "missing module not handled"
echo 'Latitude 7320' > "$T/sys/class/dmi/id/product_name"; vk
echo 'Latitude 7320 Detachable' > "$T/sys/class/dmi/id/product_name"
[ ! -f "$T/insmod" ] && ok "other laptop: not loaded" || bad "dessert-volkeys loaded on another laptop"
grep -A1 '^  dessert_hwdetect 15$' "$U/hook.sh" | grep -q '^  dessert_volkeys_load$' && ok "hook.sh loads it after hwdetect" || bad "hook.sh does not load dessert-volkeys"
unset DESSERT_INSMOD
K=$HERE/../kernel/dessert_volkeys/dessert-volkeys.c
grep -q '#define VK_NAME "Project Dessert x86 volume buttons"' "$K" && grep -q 'KEY_MUTE, KEY_VOLUMEDOWN, KEY_VOLUMEUP' "$K" &&
  grep -q 'static char \*match = "AT Translated Set 2 keyboard";' "$K" && ok "module: name, keys, source device" || bad "module source changed"

# ---------------------------------------------------------------- dessert_keylog
for i in 3 4 14 21 23; do mkdir -p "$T/sys/class/input/event$i/device"; done
echo 'Project Dessert x86 volume buttons' > "$T/sys/class/input/event23/device/name"
echo 'AT Translated Set 2 keyboard' > "$T/sys/class/input/event3/device/name"
echo 'Power Button' > "$T/sys/class/input/event4/device/name"
echo 'Intel HID 5 button array' > "$T/sys/class/input/event14/device/name"
echo 'HP USB Keyboard' > "$T/sys/class/input/event21/device/name"
mkdir -p "$T/sys/class/input/event22/device"; echo 'HP WMI hotkeys' > "$T/sys/class/input/event22/device/name"
cat > "$T/events" <<'EOF'
[   60.100000] /dev/input/event3: EV_MSC       MSC_SCAN             0000001e
[   60.100001] /dev/input/event3: EV_KEY       KEY_A                DOWN
[   60.100002] /dev/input/event3: EV_SYN       SYN_REPORT           00000000
[   60.200000] /dev/input/event21: EV_KEY       KEY_P                DOWN
[   61.000000] /dev/input/event14: EV_MSC       MSC_SCAN             000000c6
[   61.000001] /dev/input/event14: EV_KEY       KEY_VOLUMEDOWN       DOWN
[   61.000002] /dev/input/event14: EV_SYN       SYN_REPORT           00000000
[   62.000000] /dev/input/event3: EV_KEY       KEY_VOLUMEUP         DOWN
[   62.500000] /dev/input/event21: EV_KEY       KEY_MUTE             DOWN
[   63.000000] /dev/input/event4: EV_KEY       KEY_POWER            DOWN
[   63.100000] /dev/input/event4: EV_KEY       KEY_POWER            UP
[   64.000000] /dev/input/event3: EV_KEY       KEY_POWER2           DOWN
EOF
fake_getevent() { cat "$T/events"; }
DESSERT_GETEVENT=fake_getevent dessert_keylog "$T/keys.txt" 600
has()  { grep -q -- "$1" "$T/keys.txt" && ok "keys.txt: $2" || bad "keys.txt: $2 (missing '$1')"; }
hasnt() { grep -q -- "$1" "$T/keys.txt" && bad "keys.txt: $2 ('$1' logged)" || ok "keys.txt: $2"; }
has '/dev/input/event14 Intel HID 5 button array' "lists the devices"
grep '^button devices' "$T/keys.txt" | grep -q ' /dev/input/event4:' && grep '^button devices' "$T/keys.txt" | grep -q ' /dev/input/event14:' &&
  grep '^button devices' "$T/keys.txt" | grep -q ' /dev/input/event23:' &&
  grep '^button devices' "$T/keys.txt" | grep -q ' /dev/input/event22:' &&
  ! grep '^button devices' "$T/keys.txt" | grep -q 'event3:\|event21:' && ok "keys.txt: button devices picked by name" || bad "keys.txt: button devices"
has 'event14: EV_MSC       MSC_SCAN             000000c6' "button device scan code kept"
has 'event14: EV_KEY       KEY_VOLUMEDOWN' "volume down from the button array"
has 'event3: EV_KEY       KEY_VOLUMEUP' "volume up from a keyboard kept"
has 'event21: EV_KEY       KEY_MUTE' "mute from a keyboard kept"
has 'event4: EV_KEY       KEY_POWER            UP' "power button kept"
hasnt 'KEY_A ' "letter key from the keyboard dropped"
hasnt 'KEY_P ' "letter key from a USB keyboard dropped"
hasnt 'MSC_SCAN             0000001e' "keyboard scan codes dropped"
hasnt 'KEY_POWER2' "KEY_POWER2 not taken for KEY_POWER"
hasnt 'SYN_REPORT' "SYN_REPORT dropped"
DESSERT_GETEVENT=fake_getevent dessert_keylog "$T/keys2.txt" 2
[ "$(sed -n '/^== events/,$p' "$T/keys2.txt" | grep -c 'dev/input')" = 2 ] && grep -q 'stopped after 2 lines' "$T/keys2.txt" &&
  ok "stops at the line limit" || bad "line limit not kept"

# ---------------------------------------------------------------- dessert_penlog
dessert_penlog "$T/pen0.txt"
grep -q 'no pen device' "$T/pen0.txt" && [ "$(wc -l < "$T/pen0.txt")" = 1 ] && ok "pen.txt: no pen device, one line" || bad "pen.txt without a pen"
for i in 5 6; do mkdir -p "$T/sys/class/input/event$i/device"; done
echo 'Wacom HID 49A5 Pen' > "$T/sys/class/input/event5/device/name"; echo 'Wacom HID 49A5 Finger' > "$T/sys/class/input/event6/device/name"
cat > "$T/pevents" <<'EOF'
[  100.000000] /dev/input/event5: EV_KEY       BTN_TOOL_PEN         DOWN
[  100.000001] /dev/input/event5: EV_ABS       ABS_X                00000100
[  100.000002] /dev/input/event5: EV_ABS       ABS_Y                00000200
[  100.500000] /dev/input/event5: EV_KEY       BTN_TOOL_PEN         UP
[  101.000000] /dev/input/event5: EV_KEY       BTN_TOOL_PEN         DOWN
[  101.010000] /dev/input/event6: EV_ABS       ABS_MT_TRACKING_ID   00000007
[  101.100000] /dev/input/event5: EV_KEY       BTN_TOUCH            DOWN
[  101.100001] /dev/input/event5: EV_ABS       ABS_PRESSURE         00000400
[  101.100002] /dev/input/event5: EV_ABS       ABS_TILT_X           ffffffec
[  101.100003] /dev/input/event5: EV_ABS       ABS_TILT_Y           0000000f
[  101.100004] /dev/input/event5: EV_SYN       SYN_REPORT           00000000
[  101.200000] /dev/input/event5: EV_ABS       ABS_PRESSURE         00000fff
[  101.200001] /dev/input/event5: EV_ABS       ABS_TILT_X           00000005
[  101.300000] /dev/input/event5: EV_KEY       BTN_TOUCH            UP
[  101.400000] /dev/input/event5: EV_KEY       BTN_STYLUS           DOWN
[  101.500000] /dev/input/event5: EV_KEY       BTN_TOUCH            DOWN
[  101.600000] /dev/input/event5: EV_KEY       BTN_TOUCH            UP
[  102.000000] /dev/input/event5: EV_KEY       BTN_TOOL_PEN         UP
[  103.000000] /dev/input/event5: EV_KEY       BTN_TOOL_RUBBER      DOWN
[  103.100000] /dev/input/event5: EV_KEY       BTN_TOUCH            DOWN
[  103.200000] /dev/input/event5: EV_ABS       ABS_PRESSURE         00000010
[  103.900000] /dev/input/event5: EV_KEY       BTN_TOOL_RUBBER      UP
[  104.000000] /dev/input/event5: EV_ABS       ABS_PRESSURE         00000999
EOF
fake_pen_getevent() { if [ "$1" = -lp ]; then echo "add device 1: $2"; echo '    ABS_PRESSURE : value 0, min 0, max 4095'; else cat "$T/pevents"; fi; }
DESSERT_GETEVENT=fake_pen_getevent dessert_penlog "$T/pen.txt"
ph() { grep -q -- "$1" "$T/pen.txt" && ok "pen.txt: $2" || bad "pen.txt: $2 (missing '$1')"; }
ph 'pen devices: /dev/input/event5$' "only the pen device, not the finger one"
ph 'ABS_PRESSURE : value 0, min 0, max 4095' "the pen's axis ranges"
ph '^\[100.000000\] /dev/input/event5 pen hover taps=0 0.50s pressure=- tilt=-/- x=256..256 y=512..512 buttons=-$' "hover stroke"
ph '^\[101.000000\] /dev/input/event5 pen touch taps=2 1.00s pressure=4095 tilt=-20..5/15..15 x=- y=- buttons=stylus$' "touch stroke: taps, top pressure, signed tilt, side button"
ph '^\[103.000000\] /dev/input/event5 eraser touch taps=1 0.90s pressure=16 ' "eraser stroke"
[ "$(sed -n '/^== strokes/,$p' "$T/pen.txt" | grep -c '/dev/input/event')" = 3 ] && ok "pen.txt: 3 strokes, nothing outside them" || bad "pen.txt: stroke count"
DESSERT_GETEVENT=fake_pen_getevent dessert_penlog "$T/pen2.txt" 1
grep -q 'stopped after 1 strokes' "$T/pen2.txt" && [ "$(sed -n '/^== strokes/,$p' "$T/pen2.txt" | grep -c '/dev/input/event')" = 1 ] && ok "pen.txt: stroke limit" || bad "pen.txt: stroke limit"
BB=/home/david/project-dessert-x86/kernel/out/busybox
if [ -x "$BB" ]; then mkdir -p "$T/bbin"; ln -sf "$BB" "$T/bbin/awk"; PATH="$T/bbin:$PATH" DESSERT_GETEVENT=fake_pen_getevent "$BB" sh -c ". '$U/hwdetect.sh'; DESSERT_SYSFS_ROOT='$T/sys'; fake_pen_getevent() { if [ \"\$1\" = -lp ]; then echo x; else cat '$T/pevents'; fi; }; DESSERT_GETEVENT=fake_pen_getevent; dessert_penlog '$T/pen3.txt'" 2>/dev/null
  sed -n '/^== strokes/,$p' "$T/pen3.txt" > "$T/p3"; sed -n '/^== strokes/,$p' "$T/pen.txt" > "$T/p1"
  cmp -s "$T/p1" "$T/p3" && ok "pen.txt: busybox sh/awk give the same strokes" || bad "pen.txt: busybox differs: $(diff "$T/p1" "$T/p3" | head -4 | tr '\n' ' ')"; fi

# ---------------------------------------------------------------- dessert_power_button_cmd
sed -n '/^# --- power button ---/,/^# --- end power button ---/p' "$U/hook.sh" > "$T/pb.sh"
[ -s "$T/pb.sh" ] || { echo "FAIL: marker block 'power button' not found in hook.sh"; exit 1; }
. "$T/pb.sh"
is() { [ "$1" = "$2" ] && ok "$3" || bad "$3 (got '$1')"; }
is "$(dessert_power_button_cmd auto "$T/sys")" 'settings put global power_button_short_press 1' "auto on the 7320: sleep"
echo 'ThinkPad X13' > "$T/sys/class/dmi/id/product_name"
is "$(dessert_power_button_cmd auto "$T/sys")" '' "auto elsewhere: untouched"
is "$(dessert_power_button_cmd sleep "$T/sys")" 'settings put global power_button_short_press 1' "sleep"
is "$(dessert_power_button_cmd lock "$T/sys")" 'settings delete global power_button_short_press' "lock: setting removed"
: > "$T/log"
is "$(dessert_power_button_cmd off "$T/sys")" '' "unknown value: nothing"
grep -q 'POWER_BUTTON=off ignored' "$T/log" && ok "unknown value logged" || bad "unknown value not logged"

# ---------------------------------------------------------------- wiring
grep -q '^service dessert_keylog /system/bin/sh -c ". /postinstall/dessert/hwdetect.sh; dessert_keylog /postinstall/dessert/logs/boot-$N/keys.txt"$' "$U/hook.sh" &&
  ok "dessert.rc: dessert_keylog service" || bad "dessert.rc: no dessert_keylog service"
grep -q '^service dessert_powerbtn /system/bin/sh -c "sleep 5; $DESSERT_POWERBTN_CMD"$' "$U/hook.sh" &&
  ok "dessert.rc: dessert_powerbtn service" || bad "dessert.rc: no dessert_powerbtn service"
grep -q '^service dessert_penlog /system/bin/sh -c ". /postinstall/dessert/hwdetect.sh; dessert_penlog /postinstall/dessert/logs/boot-$N/pen.txt"$' "$U/hook.sh" &&
  grep -q '^\$DESSERT_PENLOG_START$' "$U/hook.sh" && ok "dessert.rc: dessert_penlog service, started" || bad "dessert.rc: no dessert_penlog"
grep -q '^\$DESSERT_KEYLOG_START$' "$U/hook.sh" && grep -q '^\$DESSERT_POWERBTN_START$' "$U/hook.sh" &&
  ok "dessert.rc: both started at boot_completed" || bad "dessert.rc: start lines missing"
grep -q '^#@option POWER_BUTTON$' "$U/dessert.cfg" && ok "dessert.cfg: POWER_BUTTON option" || bad "dessert.cfg: no POWER_BUTTON option"

echo "$n checks, $fails failed"
[ $fails = 0 ] && echo BUTTONS_TEST_PASS || exit 1
