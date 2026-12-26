#!/bin/sh
# Host tests for the Latitude 7320 tablet mode pieces: usb/tablet_mode.sh (switch parsing, rotation re-apply, on-screen
# keyboard), the intel_hid option and input report in usb/hwdetect.sh, and the service wiring in usb/hook.sh.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT HUP INT TERM
fail() { echo "FAIL: $*" >&2; exit 1; }

# ---- usb/tablet_mode.sh ---------------------------------------------------------------------------------------------
cat > "$T/devices" <<'EOF'
I: Bus=0019 Vendor=0000 Product=0005 Version=0000
N: Name="Lid Switch"
P: Phys=PNP0C0D/button/input0
H: Handlers=event0
B: PROP=0
B: EV=21
B: SW=1

I: Bus=0011 Vendor=0001 Product=0001 Version=ab41
N: Name="AT Translated Set 2 keyboard"
H: Handlers=sysrq kbd leds event3
B: EV=120013
B: KEY=402000000 3803078f800d001 feffffdfffefffff fffffffffffffffe

I: Bus=0019 Vendor=0000 Product=0000 Version=0000
N: Name="Intel HID switches"
H: Handlers=event21
B: PROP=0
B: EV=21
B: SW=2

I: Bus=0003 Vendor=056a Product=5150 Version=0110
N: Name="Wacom Pen and multitouch sensor Finger"
H: Handlers=event7
B: PROP=2
B: EV=1b
EOF

DESSERT_TABLET_MODE_LIB=1
DESSERT_INPUT_DEVICES=$T/devices
DESSERT_TABLET_STATE_DIR=$T/state
DESSERT_TABLET_RUN_DIR=$T/run
DESSERT_SYSFS_ROOT=$T/sys
mkdir -p "$T/state" "$T/run" "$T/sys/bus/serio/devices/serio0" "$T/sys/bus/serio/drivers/atkbd"
. "$ROOT/usb/tablet_mode.sh"
TM_OUT=$T/tablet-mode.txt TM_ROTATION=1 TM_KEYBOARD=ime

tm_switch_devices > "$T/switches"
cat > "$T/expected" <<'EOF'
/dev/input/event0 lid "Lid Switch"
/dev/input/event21 tablet "Intel HID switches"
EOF
diff -u "$T/expected" "$T/switches"
[ "$(tm_tablet_device)" = /dev/input/event21 ] || fail "tablet device not found"

# getevent -qS stub. Android's toolbox prints only the bits for one device ("0002", seen on every Latitude
# boot); GETEVENT_PREFIX=1 also checks a "<device>: <bits>" form.
GETEVENT_BITS=0002
GETEVENT_PREFIX=0
# -qc N NODE: the next N lines of $T/evq.<node> ("TYPE CODE VALUE" in hex as Android's getevent -q prints them, fewer if
# the queue runs out); an empty or missing queue = the device went away (error). Lines queued together arrive together,
# like a USB key press (scan code, key, SYN): a reader that takes one event per run sees only the scan codes.
evq() { _q=$T/evq.$1; shift; printf '%s\n' "$@" > "$_q"; }
getevent() {
  case "$1" in -qc) _n=$2 ;; -qc[0-9]*) _n=${1#-qc}; set -- "$1" x "$2" ;; *) _n= ;; esac
  if [ -n "$_n" ]; then
    _q=$T/evq.${3##*/}
    [ -s "$_q" ] || return 1
    # A reader that restarts after each event misses the rest of a key press: with N=1 drop the 2 events that follow.
    head -n "$_n" "$_q"; if [ "$_n" = 1 ]; then sed -i 1,3d "$_q"; else sed -i "1,${_n}d" "$_q"; fi; return 0
  fi
  [ "$1" = -qS ] || return 1
  [ -n "$GETEVENT_BITS" ] || return 0
  if [ "$GETEVENT_PREFIX" = 1 ]; then printf '%s: %s\n' "$2" "$GETEVENT_BITS"; else printf '%s\n' "$GETEVENT_BITS"; fi
  return 0
}
[ "$(tm_tablet_state /dev/input/event21)" = 1 ] || fail "SW_TABLET_MODE=1 not parsed"
GETEVENT_BITS=0003
[ "$(tm_tablet_state /dev/input/event21)" = 1 ] || fail "lid+tablet bits not parsed"
GETEVENT_BITS=0001
[ "$(tm_tablet_state /dev/input/event21)" = 0 ] || fail "lid-only bits read as tablet"
GETEVENT_PREFIX=1 GETEVENT_BITS=0002
[ "$(tm_tablet_state /dev/input/event21)" = 1 ] || fail "prefixed SW_TABLET_MODE=1 not parsed"
GETEVENT_BITS=0000
[ "$(tm_tablet_state /dev/input/event21)" = 0 ] || fail "prefixed cover-attached bits not parsed"
GETEVENT_PREFIX=0
GETEVENT_BITS=
[ "$(tm_tablet_state /dev/input/event21)" = unknown ] || fail "empty getevent output not unknown"
[ "$(tm_tablet_state '')" = unknown ] || fail "missing device not unknown"
# Real getevent with one device argument prints the bits alone (ThinkPad X380 Yoga boot-10: "0008" = SW_RFKILL_ALL only).
GETEVENT_BITS=0008
[ "$(tm_tablet_state /dev/input/event9)" = 0 ] || fail "bare bits 0008 not parsed as laptop"
GETEVENT_BITS=000a
[ "$(tm_tablet_state /dev/input/event9)" = 1 ] || fail "bare bits 000a not parsed as tablet"
DESSERT_INPUT_DEVICES=$T/none TM_INPUT_DEVICES=$T/none
[ -z "$(tm_tablet_device)" ] || fail "device found without /proc/bus/input/devices"
TM_INPUT_DEVICES=$T/devices DESSERT_INPUT_DEVICES=$T/devices

# Rotation: re-applied only when LaptopController has reset it, and logged.
echo default > "$T/rotation"
cmd() {
  [ "$1 $2" = "window fixed-to-user-rotation" ] || { [ "$1 $2" = "window user-rotation" ] && echo lock 0; return 0; }
  if [ $# -eq 3 ]; then echo "$3" > "$T/rotation"; echo "set $3" >> "$T/cmd.log"; else cat "$T/rotation"; fi
}
dumpsys() { echo "  mCommittedState=DeviceState{identifier=3, name='TABLET'}"; }
timeout() { shift; "$@"; }
: > "$T/tablet-mode.txt"
tm_rotation_check boot
[ "$(cat "$T/rotation")" = disabled ] || fail "rotation policy not re-applied"
grep -q "rotation: fixed-to-user-rotation was 'default' (boot); re-applied disabled, now 'disabled'" "$T/tablet-mode.txt" ||
  fail "re-apply not logged: $(cat "$T/tablet-mode.txt")"
: > "$T/cmd.log"; : > "$T/tablet-mode.txt"
tm_rotation_check poll
[ ! -s "$T/cmd.log" ] && [ ! -s "$T/tablet-mode.txt" ] || fail "rotation re-applied although already disabled"
TM_ROTATION=0
echo default > "$T/rotation"
tm_rotation_check poll
[ "$(cat "$T/rotation")" = default ] || fail "rotation changed with ROTATION=0"
# "Auto-rotate" off and on, once per user
(
  mkdir "$T/wake"; TM_RUN=$T/wake; echo 10 > "$T/wake/who"
  am() { cat "$T/wake/who"; }
  settings() { # --user N get|put system accelerometer_rotation [VALUE]
    _f=$T/wake/user$2; if [ "$3" = get ]; then cat "$_f"; return; fi
    [ "$6" != "$(cat "$T/wake/refuse" 2>/dev/null)" ] || return 1
    echo "$6" > "$_f"; echo "$2=$6" >> "$T/wake/puts"
  }
  puts() { cat "$T/wake/puts" 2>/dev/null | tr '\n' ' '; }
  echo 1 > "$T/wake/user10"; echo 0 > "$T/wake/user11"; echo 1 > "$T/wake/user12"
  tm_rotation_wake; tm_rotation_wake; [ "$(puts)" = "10=0 10=1 " ] || fail "auto-rotate is not switched off and on once: $(puts)"
  echo 11 > "$T/wake/who"; tm_rotation_wake; [ "$(puts)" = "10=0 10=1 " ] || fail "auto-rotate changed for a user who has it off"
  echo 12 > "$T/wake/who"; echo 0 > "$T/wake/refuse"; tm_rotation_wake; [ "$(puts)" = "10=0 10=1 " ] && [ ! -e "$T/wake/auto-rotate.12" ] || fail "off was refused, and it does not try again later"
  echo 1 > "$T/wake/refuse"; tm_rotation_wake; tm_rotation_wake; [ "$(cat "$T/wake/user12")" = 0 ] || fail "the test itself: on was not refused"
  : > "$T/wake/refuse"; tm_rotation_wake; tm_rotation_wake; [ "$(puts)" = "10=0 10=1 12=0 12=1 " ] || fail "auto-rotate stays off after a refusal: $(puts)"
  echo "Error: no user" > "$T/wake/who"; tm_rotation_wake; [ "$(ls "$T/wake" | grep -c auto-rotate)" = 3 ] || fail "an error message taken for a user"
) || exit 1
TM_ROTATION=1

# Keyboard (ime): saved on detach, restored on attach; only on a mode change; every user (user 10 = the desktop user,
# started after the helper's first run on hardware).
USERS='0'
pm() { [ "$1 $2" = "list users" ] || return 1; echo Users:; for _x in $USERS; do printf '\tUserInfo{%s:User%s:c13} running\n' "$_x" "$_x"; done; }
settings() {
  [ "$1" = --user ] || { echo "settings without --user: $*" >> "$T/errors"; return 1; }
  case "$2" in ''|*[!0-9]*) [ "$2" = current ] || { echo "bad user: $*" >> "$T/errors"; return 1; } ;; esac
  _su=$2; shift 2
  case "$1" in
    get) cat "$T/ime.$_su" 2>/dev/null || echo null ;;
    put) echo "$4" > "$T/ime.$_su" ;;
    delete) rm -f "$T/ime.$_su"; echo "Deleted 1 rows" ;;
  esac
}
# Device state: cmd device_state state N|reset; dumpsys shows the committed state (3 = TABLET, the switch's base state).
echo 3 > "$T/ds"
cmd() {
  case "$1 $2" in
    "device_state state")
      echo "$3" >> "$T/ds.log"
      if [ "$3" = reset ]; then echo 3 > "$T/ds"; else echo "$3" > "$T/ds"; fi ;;
    "window fixed-to-user-rotation") echo disabled ;;
    "window user-rotation") echo lock 0 ;;
  esac
  return 0
}
dumpsys() { echo "  mCommittedState=Optional[DeviceState{identifier=$(cat "$T/ds"), name='X'}]"; }
TM_EXT_KEYBOARD=desktop
echo 0 > "$T/ime.0"
TM_DEV=/dev/input/event21
GETEVENT_BITS=0002
tm_apply_mode test || fail "detach not applied"
[ "$(cat "$T/ime.0")" = 1 ] && [ "$(cat "$T/state/ime_saved.0")" = 0 ] || fail "tablet did not enable show_ime_with_hard_keyboard"
grep -q 'mode tablet (was unset, test); SW_TABLET_MODE=1; external keyboards: none' "$T/tablet-mode.txt" || fail "mode change not logged: $(cat "$T/tablet-mode.txt")"
if tm_apply_mode again; then fail "unchanged state applied twice"; fi
# The desktop user starts later: the slow poll gives it the setting too, and leaves user 0 alone.
USERS='0 10'; echo 0 > "$T/ime.10"; : > "$T/tablet-mode.txt"
tm_keep_mode
[ "$(cat "$T/ime.10")" = 1 ] && [ "$(cat "$T/state/ime_saved.10")" = 0 ] || fail "user 10 did not get show_ime_with_hard_keyboard"
grep -q 'user 10 show_ime_with_hard_keyboard=1' "$T/tablet-mode.txt" && ! grep -q 'user 0 ' "$T/tablet-mode.txt" || fail "keep_mode log wrong: $(cat "$T/tablet-mode.txt")"
: > "$T/tablet-mode.txt"; tm_keep_mode
[ ! -s "$T/tablet-mode.txt" ] || fail "keep_mode logged without a change"
[ ! -e "$T/ds.log" ] || fail "device state touched in tablet mode"
GETEVENT_BITS=0000
tm_apply_mode attach || fail "attach not applied"
[ "$(cat "$T/ime.0")" = 0 ] && [ "$(cat "$T/ime.10")" = 0 ] && [ -z "$(ls "$T/state" | grep ime_saved)" ] ||
  fail "laptop did not restore show_ime_with_hard_keyboard for both users"
[ ! -e "$T/ds.log" ] || fail "device state reset without a request of ours"
# The setting was never set (null): restore by deleting it.
USERS=0; rm -f "$T/ime.0" "$T/ime.10" "$T/run/mode"
GETEVENT_BITS=0002; tm_apply_mode detach
[ "$(cat "$T/state/ime_saved.0")" = null ] || fail "null setting not saved"
GETEVENT_BITS=0000; tm_apply_mode attach
[ ! -e "$T/ime.0" ] || fail "null setting not deleted on attach"
# A reboot in tablet mode: the next start in laptop state restores the saved value (also the old single-file record).
echo 1 > "$T/ime.0"; echo 0 > "$T/state/ime_saved"; rm -f "$T/run/mode"
tm_apply_mode start
[ "$(cat "$T/ime.0")" = 0 ] && [ ! -e "$T/state/ime_saved" ] || fail "stale tablet setting not restored at start"

# External keyboard -> desktop mode. USB keyboard and a Bluetooth one count; a USB mouse, a consumer-control device
# (kbd handler, no letters) and the pen do not; the EC's i8042 keyboard does not.
cp "$T/devices" "$T/devices-ext"
cat >> "$T/devices-ext" <<'EOF'

I: Bus=0003 Vendor=046d Product=c077 Version=0111
N: Name="USB Optical Mouse"
H: Handlers=mouse0 event22
B: EV=17
B: KEY=70000 0 0 0 0

I: Bus=0003 Vendor=03f0 Product=0024 Version=0110
N: Name="HP USB Keyboard Consumer Control"
H: Handlers=kbd event24
B: EV=1f
B: KEY=3f000303ff 0 0 483ffff17aff32d bfd4444600000000 1 130ff38b17c007 ffe77bfad9415fff febeffdfffefffff fffffffffffffffe

I: Bus=0018 Vendor=2d1f Product=49a5 Version=0100
N: Name="Wacom HID 49A5 Pen"
H: Handlers=kbd event25
B: KEY=1c03 0 0 0 0 0
EOF
TM_INPUT_DEVICES=$T/devices-ext
[ "$(tm_ext_keyboards)" = 'event24||"HP USB Keyboard Consumer Control"' ] || fail "consumer control with letters: $(tm_ext_keyboards)"
# A real consumer-control device has no letter keys.
sed -i 's/^B: KEY=3f000303ff 0 0 483ffff17aff32d.*/B: KEY=1 0 0 0 0 0 0 0 7c000000000/' "$T/devices-ext"
cat >> "$T/devices-ext" <<'EOF2'

I: Bus=0003 Vendor=1234 Product=0001 Version=0100
N: Name="Half Keypad"
H: Handlers=kbd event27
B: KEY=43ff0000
EOF2
[ -z "$(tm_ext_keyboards)" ] || fail "consumer control / mouse / pen counted as a keyboard: $(tm_ext_keyboards)"
cat >> "$T/devices-ext" <<'EOF'

I: Bus=0003 Vendor=03f0 Product=0024 Version=0110
N: Name="HP USB Keyboard"
H: Handlers=sysrq kbd leds event23
B: EV=120013
B: KEY=1000000000007 ff9f207ac14057ff febeffdfffefffff fffffffffffffffe

I: Bus=0005 Vendor=05ac Product=0255 Version=0050
N: Name="BT Keyboard"
H: Handlers=sysrq kbd leds event26
B: KEY=1000000000007 ff9f207ac14057ff febeffdfffefffff fffffffffffffffe
EOF
[ "$(tm_ext_keyboards | tr '\n' ,)" = 'event23||"HP USB Keyboard",event26||"BT Keyboard",' ] || fail "external keyboards not found: $(tm_ext_keyboards)"

USERS='0 10'; echo 0 > "$T/ime.0"; echo 0 > "$T/ime.10"; rm -f "$T/run/mode" "$T/ds.log"; echo 3 > "$T/ds"; : > "$T/tablet-mode.txt"
TM_INPUT_DEVICES=$T/devices
GETEVENT_BITS=0002; tm_apply_mode detach
[ "$(cat "$T/run/mode")" = tablet ] && [ "$(cat "$T/ime.10")" = 1 ] || fail "no tablet mode before the keyboard"
TM_INPUT_DEVICES=$T/devices-ext
# Plugged in but nothing typed (a mouse receiver's keyboard interface looks the same): still tablet.
rm -f "$T"/evq.*; tm_kbd_watch; wait
if tm_apply_mode "keyboard in"; then fail "desktop without a key typed"; fi
[ "$(cat "$T/run/mode")" = tablet ] && [ ! -e "$T/ds.log" ] || fail "an untyped keyboard changed the mode"
[ -z "$(ls "$T/run" | grep -E '^(watch|typed)\.')" ] || fail "watch/typed records left without a key: $(ls "$T/run")"
# A key typed on the HP keyboard: desktop (the BT keyboard, never typed on, is not listed).
# Only a letter key press counts: on the HP keyboard a scan code (EV_MSC), a SYN, a letter release and a volume key come
# first; on the BT keyboard (a mouse receiver's keyboard interface, boot 31) a mouse button, a media key and a space bar.
evq event23 '0004 0004 00070004' '0001 001e 00000000' '0000 0000 00000000' '0004 0004 000700e9' '0001 0073 00000001' '0000 0000 00000000' \
  '0004 0004 00070004' '0001 001e 00000001' '0000 0000 00000000'
evq event26 '0001 0110 00000001' '0001 00a4 00000001' '0001 0039 00000001' '0001 0020 00000000'
tm_kbd_watch; wait
[ "$(cat "$T/run/typed.event23")" = 'event23||"HP USB Keyboard"' ] && [ ! -e "$T/run/typed.event26" ] || fail "typed record wrong: $(ls "$T/run")"
grep -q 'keyboard: letter key on event23 "HP USB Keyboard"' "$T/tablet-mode.txt" || fail "typing not logged"
tm_apply_mode "keyboard in" || fail "keyboard plug-in not applied"
[ "$(cat "$T/run/mode")" = desktop ] || fail "not desktop with an external keyboard"
# Watching again does not start a second getevent for a typed keyboard.
rm -f "$T"/evq.*; tm_kbd_watch; wait
[ -e "$T/run/typed.event23" ] || fail "typed record dropped by a later watch"
[ "$(cat "$T/ds.log")" = 2 ] && [ -e "$T/run/override" ] || fail "desktop state not requested: $(cat "$T/ds.log" 2>/dev/null)"
[ "$(cat "$T/ime.0")" = 0 ] && [ "$(cat "$T/ime.10")" = 0 ] || fail "on-screen keyboard setting not restored in desktop mode"
grep -q 'mode desktop (was tablet, keyboard in); SW_TABLET_MODE=1; external keyboards: "HP USB Keyboard"; ' "$T/tablet-mode.txt" ||
  fail "desktop not logged: $(cat "$T/tablet-mode.txt")"
grep -q 'desktop: requested device state 2' "$T/tablet-mode.txt" || fail "request not logged"
# Android dropped the request: the slow poll asks again; while it holds, nothing happens.
echo 3 > "$T/ds"; tm_keep_mode
[ "$(tr '\n' ' ' < "$T/ds.log")" = '2 2 ' ] || fail "lost request not renewed: $(cat "$T/ds.log")"
tm_keep_mode
[ "$(tr '\n' ' ' < "$T/ds.log")" = '2 2 ' ] || fail "request renewed while it held"
# Unplugged: back to tablet, request reset, on-screen keyboard again.
TM_INPUT_DEVICES=$T/devices
tm_apply_mode "keyboard out" || fail "unplug not applied"
[ "$(cat "$T/run/mode")" = tablet ] && [ "$(tail -n 1 "$T/ds.log")" = reset ] && [ ! -e "$T/run/override" ] || fail "unplug did not reset the device state"
[ "$(cat "$T/ime.10")" = 1 ] || fail "on-screen keyboard not back after unplug"
# Another device on the same node number is not "typed".
sed 's/^N: Name="HP USB Keyboard"$/N: Name="Other Keyboard"/' "$T/devices-ext" > "$T/devices-other"
TM_INPUT_DEVICES=$T/devices-other
[ -z "$(tm_typed_keyboards)" ] || fail "typed record matched another device: $(tm_typed_keyboards)"
# Cover attached with the keyboard in: laptop, request reset.
TM_INPUT_DEVICES=$T/devices-ext; tm_apply_mode "keyboard in"; GETEVENT_BITS=0000; tm_apply_mode attach
[ "$(cat "$T/run/mode")" = laptop ] && [ "$(tail -n 1 "$T/ds.log")" = reset ] && [ "$(cat "$T/ime.10")" = 0 ] || fail "attach from desktop wrong"
# EXT_KEYBOARD=0: the keyboard changes nothing.
TM_EXT_KEYBOARD=0; rm -f "$T/run/mode"; GETEVENT_BITS=0002; tm_apply_mode detach
[ "$(cat "$T/run/mode")" = tablet ] || fail "EXT_KEYBOARD=0 still went to desktop"
GETEVENT_BITS=0000; tm_apply_mode attach; TM_EXT_KEYBOARD=desktop
TM_INPUT_DEVICES=$T/devices
[ ! -e "$T/errors" ] || fail "$(cat "$T/errors")"

# ---- PS/2: serio0 is the keyboard (driver atkbd), serio1 the touchpad (psmouse). In tablet mode their driver is taken away
SERIO=$T/sys/bus/serio/devices
mkdir -p "$SERIO/serio1" "$T/sys/bus/serio/drivers/psmouse"
echo 'i8042 KBD port' > "$SERIO/serio0/description"; echo 'i8042 AUX port' > "$SERIO/serio1/description"
# ps2_fresh: both have their driver, nothing is written yet
ps2_fresh() {
  rm -f "$SERIO"/serio?/driver "$T/run/mode"
  ln -s ../../drivers/atkbd "$SERIO/serio0/driver"; ln -s ../../drivers/psmouse "$SERIO/serio1/driver"
  for _port in serio0 serio1; do : > "$SERIO/$_port/drvctl"; : > "$SERIO/$_port/bind_mode"; done
  : > "$T/tablet-mode.txt"
}
# ps2 TEXT PORT DRVCTL BIND_MODE RECORD: what was written to the port, and which port is remembered for the way back ("-": none).
# Compared with its bytes: a line end after "none" and the kernel does not understand it
ps2() {
  _driver=atkbd; [ "$2" = serio0 ] || _driver=psmouse
  _is="$(cat "$SERIO/$2/drvctl"; echo .)$(cat "$SERIO/$2/bind_mode")/$(cat "$T/state/${_driver}_ports" 2>/dev/null || echo -)"
  [ "$_is" = "$3.$4/$5" ] || fail "$1: $2 has $_is, not $3.$4/$5"
}
turn() { if [ "$1" = tablet ]; then GETEVENT_BITS=0002; tm_apply_mode detach; else GETEVENT_BITS=0000; tm_apply_mode attach; fi; }

[ "$TM_POINTER" = unbind ] || fail "the touchpad is not switched off by itself: $TM_POINTER"
for _case in 'unbind 0 serio0 atkbd' 'ime unbind serio1 psmouse'; do
  set -- $_case; TM_KEYBOARD=$1 TM_POINTER=$2; _other=serio1; [ $3 = serio0 ] || _other=serio0
  ps2_fresh; turn tablet
  ps2 "KEYBOARD=$1 POINTER=$2, tablet" $3 none manual $3
  ps2 "KEYBOARD=$1 POINTER=$2, tablet" $_other '' '' -
  [ $4 != psmouse ] || grep -q 'pointer: tablet: psmouse detached from serio1 (i8042 AUX port)' "$T/tablet-mode.txt" || fail "nothing about the touchpad in the log"
  rm "$SERIO/$3/driver"; turn laptop                    # the kernel has taken it away, as it was told
  ps2 "KEYBOARD=$1 POINTER=$2, back" $3 $4 auto -
done
TM_KEYBOARD=ime TM_POINTER=0; ps2_fresh; turn tablet; ps2 "POINTER=0" serio1 '' '' -; turn laptop
TM_POINTER=unbind

# Without a touchscreen nobody could use the computer then: some firmware says "tablet" by mistake
tm_has_touchscreen || fail "the touchscreen was not found"
grep -v 'Wacom' "$T/devices" | sed '/^B: PROP=2$/d' > "$T/devices-notouch"
TM_INPUT_DEVICES=$T/devices-notouch
! tm_has_touchscreen || fail "a touchscreen was found where there is none"
ps2_fresh; turn tablet; ps2 "no touchscreen" serio1 '' '' -
grep -q 'pointer: tablet: no touchscreen: touchpad and pointing stick stay on' "$T/tablet-mode.txt" || fail "no touchscreen: not in the log"
turn laptop
TM_INPUT_DEVICES=$T/devices; rm -f "$SERIO"/serio?/driver
unset -f getevent cmd dumpsys settings timeout pm

# ---- A tablet without a switch (Panasonic FZ-G2): it is in tablet mode while no keyboard is plugged in. Its own controller shows itself
# as a PS/2 keyboard, which does not count. A keyboard has bit 20 (key repeat) in EV; the buttons of the case do not.
device() { printf 'I: Bus=%s\nN: Name="%s"\nP: Phys=%s\nH: Handlers=%s\n%sB: EV=%s\n\n' "$@"; }     # BUS NAME WHERE HANDLERS MORE EV
{
  device 0011 'AT Translated Set 2 keyboard' isa0060/serio0/input0 'sysrq kbd event3' '' 120013
  device 0019 'Panasonic Laptop Support' panasonic/hkey0 'kbd event12' '' 13
  device 0018 'Wacom HID 522F Finger' i2c-WACF2200:00 event4 'B: PROP=2
' 1b
} > "$T/slate"
{
  cat "$T/slate"
  device 0003 'USB Keyboard' usb-0000:00:14.0-1/input0 'sysrq kbd leds event5' '' 120013
  device 0003 'USB Keyboard Consumer Control' usb-0000:00:14.0-1/input1 'kbd event6' '' 1f
} > "$T/slate-usb"
TM_INPUT_DEVICES=$T/slate
[ -z "$(tm_tablet_device)" ] || fail "FZ-G2: a tablet switch was found"
for _case in "slate 1" "slate-usb 0"; do
  TM_INPUT_DEVICES=$T/${_case% *}
  [ "$(tm_keyboard_state)$(tm_tablet_state keyboards)" = "${_case#* }${_case#* }" ] || fail "${_case% *}: tablet mode is not ${_case#* }"
done
_dmi=$T/sys/class/dmi/id; mkdir -p "$_dmi"
for _case in "30 yes" "32 yes" "31 no" "10 no"; do       # tablet, detachable, convertible, notebook
  echo "${_case% *}" > "$_dmi/chassis_type"
  _is=no; if tm_is_slate; then _is=yes; fi
  [ $_is = "${_case#* }" ] || fail "chassis type ${_case% *}: a tablet without a switch? $_is"
done
rm "$_dmi/chassis_type"

# The on-screen keyboard follows: its setting is 1 without a keyboard, and what it was before with one
getevent() { return 1; }; dumpsys() { :; }; timeout() { shift; "$@"; }
pm() { [ "$*" = "list users" ] && printf 'Users:\n\tUserInfo{0:User0:c13} running\n'; }
settings() { # --user USER get|put|delete secure NAME [VALUE]
  case $3 in get) cat "$T/ime.$2" 2>/dev/null || echo null ;; put) echo "$6" > "$T/ime.$2" ;; delete) rm -f "$T/ime.$2" ;; esac
}
echo 0 > "$T/ime.0"; rm -f "$T/run/mode" "$T"/state/ime_saved*; : > "$T/tablet-mode.txt"
TM_DEV=keyboards TM_SRC=no-keyboard TM_KEYBOARD=ime
TM_INPUT_DEVICES=$T/slate; tm_apply_mode start || fail "FZ-G2: nothing done at the start"
[ "$(cat "$T/ime.0")" = 1 ] || fail "FZ-G2 without a keyboard: no on-screen keyboard"
grep -q 'switch: mode tablet (was unset, start); no-keyboard=1;' "$T/tablet-mode.txt" || fail "FZ-G2: not in the log: $(cat "$T/tablet-mode.txt")"
TM_INPUT_DEVICES=$T/slate-usb; tm_apply_mode poll || fail "FZ-G2: nothing done when a keyboard comes"
[ "$(cat "$T/ime.0")" = 0 ] && [ ! -e "$T/state/ime_saved.0" ] || fail "FZ-G2 with a keyboard: the setting is not what it was"
TM_INPUT_DEVICES=$T/devices TM_DEV= TM_SRC=; rm -f "$T/run/mode"
unset -f getevent dumpsys timeout settings pm device

# ---- Nothing to watch, neither a switch nor rotation: the program says so and ends. On the device it runs without -e
grep -v 'Intel HID switches' "$T/devices" | sed '/^B: SW=2$/d' > "$T/devices-noswitch"
rm -f "$T/state/ime_saved" "$T/state/atkbd_ports"; : > "$T/tablet-mode.txt"
( set +e; TM_INPUT_DEVICES=$T/devices-noswitch TM_ROTATION=0; tm_main ) > /dev/null 2>&1 &
_pid=$! _wait=20
while kill -0 $_pid 2>/dev/null; do
  _wait=$((_wait - 1)); [ $_wait -gt 0 ] || { kill $_pid; fail "nothing to watch, but the program goes on"; }
  sleep 0.25
done
for _line in 'switch: no SW_TABLET_MODE device' 'rotation: off; nothing left to watch'; do
  grep -q "$_line" "$T/tablet-mode.txt" || fail "nothing to watch: '$_line' is not in the log"
done

# ---- usb/hwdetect.sh ------------------------------------------------------------------------------------------------
log() { echo "$*" >> "$T/hwlog"; }
. "$ROOT/usb/hwdetect.sh"
# computer MAKER MODEL CHASSIS-TYPE
computer() { mkdir -p "$_dmi"; echo "$1" > "$_dmi/sys_vendor"; echo "$2" > "$_dmi/product_name"; echo "$3" > "$_dmi/chassis_type"; }
# The Latitude 7320 Detachable needs an option for intel_hid before that reports its switch: 2, or TABLET_SWITCH
switch_option() { # TEXT EXPECTED
  _is=$(dessert_tablet_switch_opts 2>/dev/null); [ "$_is" = "${2:+options intel_hid enable_sw_tablet_mode=$2}" ] || fail "$1: the option is '$_is'"
}
computer 'Dell Inc.' 'Latitude 7320 Detachable' 32
MODOPTS=; unset TABLET_SWITCH; switch_option "Latitude 7320 Detachable" 2
for _case in '1 1' '0 ' 'bogus 2'; do TABLET_SWITCH=${_case% *}; switch_option "TABLET_SWITCH=$TABLET_SWITCH" "${_case#* }"; done
unset TABLET_SWITCH
MODOPTS="xe.enable_psr=0 intel_hid.enable_sw_tablet_mode=1"; switch_option "the same option in MODOPTS" ''; MODOPTS=
computer 'Dell Inc.' 'Latitude 7320' 10; switch_option "Latitude 7320 with a fixed keyboard" ''

# hwdetect.txt says what there is to find out about a switch that does not work
computer 'Dell Inc.' 'Latitude 7320 Detachable' 32
_input=$T/sys/class/input/input21; _hid=$T/sys/module/intel_hid/parameters
mkdir -p "$_input/capabilities" "$_hid" "$T/sys/bus/acpi/devices/INTC1051:00"
echo 'Intel HID switches' > "$_input/name"; echo 21 > "$_input/capabilities/ev"; echo 2 > "$_input/capabilities/sw"
echo 2 > "$_hid/enable_sw_tablet_mode"
DESSERT_PROC_MODULES=$T/modules; : > "$T/modules"
rm -f "$SERIO/serio0/driver"; echo auto > "$SERIO/serio0/bind_mode"
dmesg() { echo '[   15.3] intel-hid INTC1051:00: platform supports switches'; }
dessert_report_input > "$T/input-report" 2>&1
while read -r _line; do grep -q "$_line" "$T/input-report" || fail "the input report has no line with: $_line"; done <<'LINES'
chassis_type=32 intel_hid enable_sw_tablet_mode=2 intel_vbtn=not loaded
^input21 Intel HID switches: ev=21 sw=2$
^serio0 i8042 KBD port driver= bind_mode=auto$
ACPI: INTC1051:00
platform supports switches
N: Name="Intel HID switches"
LINES
grep -q '^    dessert_report_input$' "$ROOT/usb/hwdetect.sh" || fail "hwdetect.txt has no input report"
unset -f dmesg

# ---- usb/hook.sh service wiring -------------------------------------------------------------------------------------
sed -n '/^dessert_tablet_capable() {/,/^}/p; /^dessert_tablet_mode_config() {/,/^}/p' "$ROOT/usb/hook.sh" > "$T/hook-tablet.sh"
. "$T/hook-tablet.sh"
SYSFS=$T/sys G=$T/dessert N=7
mkdir -p "$G"; : > "$G/tablet_mode.sh"
# service TEXT ARGUMENTS [PROPERTY]: with today's settings the program is started with these arguments (rotation, keyboard, pointer,
# plugged-in keyboard). Without ARGUMENTS: it is not started
service() {
  dessert_tablet_mode_config
  if [ -z "$2" ]; then
    [ -z "$DESSERT_TABLET_MODE_START$DESSERT_TABLET_MODE_SERVICE" ] || fail "$1: the program is started"
    return
  fi
  [ "$DESSERT_TABLET_MODE_START" = '    start dessert_tablet_mode' ] || fail "$1: the program is not started"
  _is=$(echo "$DESSERT_TABLET_MODE_SERVICE" | sed -n '1s,^service dessert_tablet_mode /system/bin/sh /postinstall/dessert/tablet_mode.sh /postinstall/dessert/logs/boot-7/tablet-mode.txt ,,p')
  [ "$_is" = "$2" ] || fail "$1: started with '$_is', not '$2'"
  for _line in 'seclabel u:r:shell:s0' oneshot disabled; do
    echo "$DESSERT_TABLET_MODE_SERVICE" | grep -qx " *$_line" || fail "$1: the service has no line $_line"
  done
  [ "$DESSERT_ROTATION_OVERRIDE_PROP" = "${3:+    setprop config.override_forced_orient true}" ] || fail "$1: '$DESSERT_ROTATION_OVERRIDE_PROP'"
}
because() { # REASON: why the program is wanted; empty: it is not
  _is=$(dessert_tablet_capable "$T/sys") || _is=; [ "$_is" = "$1" ] || fail "the reason is '$_is', not '$1'"
}
DESSERT_SENSOR_ROTATION_POLICY_SELECTED=1
service "Latitude 7320 Detachable" '1 ime unbind desktop'
because 'Latitude 7320 Detachable'
ROTATION_OVERRIDE=1 TABLET_KEYBOARD=unbind; service "ROTATION_OVERRIDE=1, TABLET_KEYBOARD=unbind" '1 unbind unbind desktop' yes
TABLET_EXT_KEYBOARD=0; service "TABLET_EXT_KEYBOARD=0" '1 unbind unbind 0' yes
TABLET_EXT_KEYBOARD=bogus; service "an unknown TABLET_EXT_KEYBOARD" '1 unbind unbind desktop' yes
unset TABLET_EXT_KEYBOARD
DESSERT_SENSOR_ROTATION_POLICY_SELECTED=0; service "no motion sensors" '0 unbind unbind desktop'
unset ROTATION_OVERRIDE TABLET_KEYBOARD
TABLET_MODE=0; service "TABLET_MODE=0" ''; unset TABLET_MODE

computer LENOVO 20LH0024GE 31                              # ThinkPad X380 Yoga, a convertible
service "convertible" '0 ime unbind desktop'
because 'chassis type 31'
TABLET_POINTER=0; service "convertible, TABLET_POINTER=0" '0 ime 0 desktop'
TABLET_POINTER=bogus; service "convertible, an unknown TABLET_POINTER" '0 ime unbind desktop'
unset TABLET_POINTER

# A notebook that has the switch all the same (bit 1 of "sw"; here with bit 3). Its touchpad is left alone unless that is asked for
switch_on() { mkdir -p "$T/sys/class/input/$1/capabilities"; echo "$2" > "$T/sys/class/input/$1/name"; echo "$3" > "$T/sys/class/input/$1/capabilities/sw"; }
computer LENOVO 20LH0024GE 10; rm -rf "$T/sys/class/input"
switch_on input2 'Lid Switch' 1
service "notebook" ''; because ''
switch_on input14 'ThinkPad Extra Buttons' a
service "notebook with the switch" '0 ime 0 desktop'
because 'SW_TABLET_MODE on ThinkPad Extra Buttons'
TABLET_POINTER=unbind; service "notebook with the switch, TABLET_POINTER=unbind" '0 ime unbind desktop'
TABLET_POINTER=bogus; service "notebook with the switch, an unknown TABLET_POINTER" '0 ime 0 desktop'
unset TABLET_POINTER
switch_on input14 'ThinkPad Extra Buttons' '2 0'          # the last word counts, not the first
service "bit 1 of another word" ''; because ''

# Surfaces with an Aggregator: their switch comes later, so its ACPI name counts. Surface Laptop 5 has one without a switch
rm -rf "$T/sys/class/input/input14"; mkdir -p "$T/sys/bus/acpi/devices/MSHW0343:00"
computer 'Microsoft Corporation' 'Surface Pro 9' 9
service "Surface Pro 9" '0 ime 0 desktop'
because 'SW_TABLET_MODE of the Surface Aggregator (MSHW0343)'
rm -rf "$T/sys/bus/acpi"; mkdir -p "$T/sys/bus/acpi/devices/MSHW0350:00"
service "Surface Laptop 5" ''; because ''
rm -rf "$T/sys/bus/acpi"

for _line in '^\$DESSERT_TABLET_MODE_SERVICE$' '^\$DESSERT_TABLET_MODE_START$' '^\$DESSERT_ROTATION_OVERRIDE_PROP$' '^  dessert_tablet_mode_config$'; do
  grep -q "$_line" "$ROOT/usb/hook.sh" || fail "hook.sh has no line $_line"
done
for f in usb/install.sh tools/deploy_stick.sh tools/make_dessert86_image.sh; do grep -q 'tablet_mode\.sh' "$ROOT/$f" || fail "$f does not copy tablet_mode.sh"; done
sh -n "$ROOT/usb/tablet_mode.sh"
# Android's /system/bin/sh is mksh, which reads "|" inside a ${var%pattern} as alternation (boot 28): none of those here.
! grep -nE '\$\{[A-Za-z_][A-Za-z0-9_]*(%%?|##?)[^}]*\|' "$ROOT/usb/tablet_mode.sh" || fail "a | inside a \${...} pattern (mksh alternation)"

# ---- built-in touchpad and keyboard inhibit (POINTER=unbind, KEYBOARD=ime-inhibit; HP Dragonfly Chromebook fork) ------------
mkdir -p "$T/inh/sys/devices/i2c/input/input9" "$T/inh/sys/devices/i8042/input/input3" "$T/inh/sys/devices/usb/input/input12" "$T/inh/state"
for d in i2c/input/input9 i8042/input/input3 usb/input/input12; do echo 0 > "$T/inh/sys/devices/$d/inhibited"; done
echo "ELAN2703:00 04F3:323B Touchpad" > "$T/inh/sys/devices/i2c/input/input9/name"
cat > "$T/inh/devices" <<'EOF2'
I: Bus=0018 Vendor=04f3 Product=323b Version=0100
N: Name="ELAN2703:00 04F3:323B Touchpad"
S: Sysfs=/devices/i2c/input/input9
H: Handlers=mouse1 event9

I: Bus=0011 Vendor=0001 Product=0001 Version=ab83
N: Name="AT Translated Set 2 keyboard"
S: Sysfs=/devices/i8042/input/input3
H: Handlers=sysrq kbd leds event3

I: Bus=0003 Vendor=046d Product=c52b Version=0111
N: Name="Logitech USB Touchpad"
S: Sysfs=/devices/usb/input/input12
H: Handlers=mouse2 event12
EOF2
(
  TM_INPUT_DEVICES="$T/inh/devices"; TM_SYS="$T/inh/sys"; TM_STATE="$T/inh/state"; TM_OUT="$T/inh/log"
  [ "$(tm_builtin_inputs touchpad)" = /devices/i2c/input/input9 ] || fail "built-in touchpad: $(tm_builtin_inputs touchpad)"
  [ "$(tm_builtin_inputs keyboard)" = /devices/i8042/input/input3 ] || fail "built-in keyboard: $(tm_builtin_inputs keyboard)"
  tm_inhibit touchpad touchpad_inhibited pointer; tm_inhibit keyboard keyboard_inhibited keyboard
  [ "$(cat "$TM_SYS/devices/i2c/input/input9/inhibited")" = 1 ] || fail "I2C touchpad not inhibited"
  [ "$(cat "$TM_SYS/devices/i8042/input/input3/inhibited")" = 1 ] || fail "i8042 keyboard not inhibited"
  [ "$(cat "$TM_SYS/devices/usb/input/input12/inhibited")" = 0 ] || fail "USB touchpad was inhibited"
  tm_uninhibit touchpad_inhibited pointer; tm_uninhibit keyboard_inhibited keyboard
  [ "$(cat "$TM_SYS/devices/i2c/input/input9/inhibited")$(cat "$TM_SYS/devices/i8042/input/input3/inhibited")" = 00 ] || fail "not uninhibited"
  [ ! -e "$TM_STATE/touchpad_inhibited" ] || fail "state file left"
  grep -q "pointer: tablet: ELAN2703:00 04F3:323B Touchpad inhibited" "$TM_OUT" || fail "inhibit not logged"
)
grep -q 'ime|ime-inhibit|unbind|0)' "$ROOT/usb/hook.sh" && grep -q '_tm_kdef=ime-inhibit' "$ROOT/usb/hook.sh" || fail "hook: ime-inhibit not wired"

echo "tablet mode tests passed"
