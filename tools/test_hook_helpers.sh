#!/bin/sh
# Small functions of usb/hook.sh, without mounting anything:   sh tools/test_hook_helpers.sh
#   putting something over Google's files, what is said when it fails, a folder made changeable; the density for a screen; a sound card's names;
#   touchpads in the list of input devices.
H=$(cd "$(dirname "$0")/.." && pwd)/usb/hook.sh
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
n=0 fail=0
is() { n=$((n+1)); if [ "$2" = "$3" ]; then echo "ok   $1"; else fail=$((fail+1)); echo "FAIL $1: '$2', should be '$3'"; fi; }
fn() { sed -n "/^$1() {/,/^}/p" "$H"; }
log() { echo "$*" >> "$T/log"; }
mount() { [ -z "$REFUSE" ] || return 1; echo "$*" | sed "s#$T/##g" >> "$T/mounts"; case $1 in --bind) [ ! -d "$2" ] || cp -r "$2/." "$3/" ;; -t) for _x in "$6"/*; do rm -r "${_x:?}"; done ;; esac; }
eval "$(sed -n "/^# --- helpers for Google's files ---/,/^# --- end helpers ---/p" "$H" | sed "s#/tmp/#$T/tmp/#g")"
mkdir -p "$T/tmp" "$T/etc"; echo google > "$T/etc/a.rc"; REFUSE=
dessert_over "$T/ours" "$T/etc/a.rc" "a replaced"; is "over: done" "$?:$(cat "$T/log")" "0:hook: a replaced"
rm "$T/log"; dessert_over "$T/ours" "$T/etc/none.rc" "none"; is "over: nothing there: no mount, no word" "$?:$(cat "$T/log" 2>/dev/null)" "1:"
REFUSE=1; dessert_over "$T/ours" "$T/etc/a.rc" "a replaced"; is "over: refused: said" "$?:$(cat "$T/log")" "1:hook: FAILED: a replaced ($T/etc/a.rc)"; REFUSE=
: > "$T/mounts"; dessert_off "$T/etc/a.rc" "a off"; is "off: an empty file" "$(cat "$T/mounts"):$(wc -c < "$T/tmp/empty.rc")" "--bind tmp/empty.rc etc/a.rc:0"
dessert_undeclare "$T/etc/a.rc" "a gone"; is "undeclare: a list with nothing in it" "$(cat "$T/tmp/empty_vintf.xml")" '<manifest version="9.0" type="device"/>'
mkdir -p "$T/apex/dir"; for f in one two strongbox; do echo $f > "$T/apex/$f"; done; : > "$T/mounts"
dessert_open_dir "$T/apex" strongbox; is "open: works" $? 0
is "open: all but the one left out" "$(ls "$T/apex" | tr '\n' ' ')" "dir one two "
is "open: each bound back" "$(grep -c -- '--bind tmp/google.*/[a-z]* apex/' "$T/mounts")" 3
REFUSE=1; dessert_open_dir "$T/apex"; is "open: refused: says no" $? 1; REFUSE=

eval "$(fn dessert_density)"
for c in 1366x768:140 1280x800:140 1600x900:160 1920x1080:160 1920x1200:180 1920x1280:180 2256x1504:220 2560x1600:220 2880x1800:240 3000x2000:320 3840x2160:320; do
  is "density ${c%:*}" "$(dessert_density ${c%:*})" ${c#*:}
done

eval "$(fn dessert_audio_names)"
names() { CARD=$1; dessert_audio_names; echo "$?/$CNO/$CID/$CNAME"; }
is "card: usual" "$(names ' 0 [PCH            ]: HDA-Intel - HDA Intel PCH')" "0/0/PCH/HDA Intel PCH"
is "card: Generic_1" "$(names ' 1 [Generic_1      ]: HDA-Intel - HD-Audio Generic')" "0/1/Generic_1/HD-Audio Generic"
is "card: number 10, dashes in the name" "$(names '10 [sofhdadsp      ]: sof-hda-dsp - sof-hda-dsp')" "0/10/sofhdadsp/sof-hda-dsp"
is "card: none" "$(names '')" "1///"

eval "$(fn dessert_touchpads)"
cat > "$T/inputs" <<'I'
I: Bus=0018 Vendor=27c6 Product=0D53 Version=0100
N: Name="GXTP7936:00 27C6:0D53 Touchpad"
P: Phys=i2c-GXTP7936:00

I: Bus=0003 Vendor=05ac Product=0265 Version=0110
N: Name="Apple Inc. Magic Trackpad 2"

I: Bus=0011 Vendor=0002 Product=000e Version=0000
N: Name="ETPS/2 Elantech Touchpad"

I: Bus=0018 Vendor=27c6 Product=0D53 Version=0100
N: Name="GXTP7936:00 27C6:0D53 Mouse"
I
is "touchpads: not on USB, once, small letters" "$(INPUTS=$T/inputs dessert_touchpads | tr '\n' ' ')" "0002:000e 27c6:0d53 "
eval "$(fn dessert_touchpad_lines)"
is "touchpad settings: any, steady pointer" "$(dessert_touchpad_lines 27c6:0d53 | grep -c '^gestureProp.Box_[WH][a-z]* = 1.0$')" 2
is "touchpad settings: any, no steady pointer" "$(TOUCHPAD_STEADY=0 dessert_touchpad_lines 27c6:0d53 | grep -c Box)" 0
TOUCHPAD_STEADY=0      # the rest is about the other settings
is "touchpad settings: any" "$(dessert_touchpad_lines 27c6:0d53 | wc -l)" 2
is "touchpad settings: any, switched off" "$(TOUCHPAD_FLICK=0 dessert_touchpad_lines 27c6:0d53)" ""
is "touchpad settings: Dragonfly Chromebook" "$(dessert_touchpad_lines 04f3:323b | grep -c '^gestureProp\.[A-Za-z_]* = [0-9.]*$')" 10
is "touchpad settings: Dragonfly Chromebook, no quick flicks" "$(TOUCHPAD_FLICK=0 dessert_touchpad_lines 04f3:323b | wc -l)" 8
is "touchpad settings: Elantech on PS/2" "$(TOUCHPAD_FLICK=0 dessert_touchpad_lines 0002:000e | tr '\n' ' ')" \
  "gestureProp.Tap_Minimum_Pressure = 10.0 gestureProp.Palm_Width = 29.0 "
is "touchpad settings: no pressure setting for a touchpad without pressure" "$(dessert_touchpad_lines 27c6:0d43 | grep -c Pressure)" 0
eval "$(fn dessert_touchpad_event)"
printf '%s\n' 'I: Bus=0018 Vendor=27c6 Product=0d43 Version=0100' 'N: Name="VEN_27C6:00 27C6:0D43 Mouse"' 'H: Handlers=mouse0 event5 ' '' \
  'I: Bus=0018 Vendor=27c6 Product=0d43 Version=0100' 'N: Name="VEN_27C6:00 27C6:0D43 Touchpad"' 'H: Handlers=mouse1 event6 ' > "$T/inputs-3520"
is "touchpad: the one to record, not its mouse" "$(INPUTS=$T/inputs-3520 dessert_touchpad_event 27c6:0d43)" /dev/input/event6
is "touchpad: nothing to record" "$(INPUTS=$T/inputs-3520 dessert_touchpad_event 27c6:0d53)" ""
is "touchpad settings: Elantech on PS/2, with quick flicks" "$(dessert_touchpad_lines 0002:000e | wc -l)" 4

# the part of hook.sh that writes the files, with the switch on and off
sed -n '/^  dessert_idc() {/,/^  \[ -z "\$IDCRC" \]/p' "$H" | sed '$d' > "$T/idc.sh"
idc() { ( eval "$(fn dessert_init_write_rc)"; log() { :; }; L=$T; G=$T/g; IDCRC=; INPUTS=$T/inputs; mkdir -p $G/surface; : > $G/surface/Vendor_045e_Product_0c9f.idc
  TOUCHPAD_FLICK=$1; . "$T/idc.sh"; printf '%s\n' "$IDCRC" ); }
is "touchpad files: no switch, nothing is removed" "$(idc 1 | grep -c '^ *rm /data/system/devices/idc/')" 0
is "touchpad files: switched off, the old ones are removed" "$(idc 0 | sed -n 's,^ *rm /data/system/devices/idc/,,p' | tr '\n' ' ')" \
  "Vendor_27c6_Product_0d53.idc Vendor_045e_Product_0c9f.idc "
is "touchpad files: switched off, Elantech keeps its taps" "$(idc 0 | grep -c 'chown system system .*/Vendor_0002_Product_000e.idc')" 1

eval "$(fn dessert_color_depth)"
depth() { : > "$T/bpc"; (log() { echo "$*" >> "$T/log"; }; : > "$T/log"; BPC_PARAM=${2:-$T/bpc}; COLOR_DEPTH=$1; dessert_color_depth); echo "$(cat "$T/bpc")/$(wc -l < "$T/log")"; }
is "colour depth: automatic" "$(depth auto)" "/0"
is "colour depth: not set" "$(depth '')" "/0"
is "colour depth: 8" "$(depth 8)" "8/1"
is "colour depth: 10" "$(depth 10)" "10/1"
is "colour depth: nonsense is refused" "$(depth 7)" "/1"
is "colour depth: old kernel" "$(depth 8 "$T/none/x")" "/1"

eval "$(fn dessert_ultrawide)"
wide() { rm -rf "$T/mod"; for m in $2; do mkdir -p "$T/mod/$m/parameters"; echo N > "$T/mod/$m/parameters/dessert_ultrawide"; done; : > "$T/log"
  (log() { echo "$*" >> "$T/log"; }; ULTRAWIDE_MODULES=$T/mod; ULTRAWIDE_HDMI=$1; dessert_ultrawide); echo "$(cat "$T"/mod/*/parameters/* 2>/dev/null | tr -d '\n')/$(grep -c offered "$T/log")/$(wc -l < "$T/log")"; }
is "ultrawide: off" "$(wide 0 i915)" "N/0/0"
is "ultrawide: not set" "$(wide '' i915)" "N/0/0"
is "ultrawide: i915" "$(wide 1 i915)" "1/1/1"
is "ultrawide: xe" "$(wide 1 xe)" "1/1/1"
is "ultrawide: both" "$(wide 1 'i915 xe')" "11/1/1"
is "ultrawide: no switch" "$(wide 1 '')" "/0/1"
echo "$n checks, $fail failed"
[ $fail = 0 ] && echo HOOK_HELPERS_PASS
