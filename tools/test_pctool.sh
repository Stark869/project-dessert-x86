#!/bin/sh
# Host tests for dessert-pctool (tools/pctool) and its wiring: Fn key names from the hwdb, USB Wi-Fi sticks in disk mode, radio keys, AMD
# panel power saving, Arrow Lake-H driver options. The real key codes and uinput keys are tested by kernel/isa_emu_test/run_pctool_qemu.py.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT HUP INT TERM
fail() { echo "test_pctool: FAIL: $*" >&2; exit 1; }
B=$ROOT/usb/installer/bin/dessert-pctool
H=$ROOT/usb/installer/hwdb/60-keyboard.hwdb
fn() { awk -v fn="$2" '$0 ~ "^" fn "\\(\\)" { e=1 } e { print } e && /^}/ { exit }' "$ROOT/usb/$1" > "$T/f"; [ -s "$T/f" ] || fail "$2 not in $1"; cat "$T/f" >> "$T/fns.sh"; }
log() { echo "$*" >> "$T/log"; }
[ "$("$B" version)" = "$(cat "$ROOT/tools/pctool/dessert_pctool.c" "$ROOT/tools/pctool/key_names.h" | sha256sum | cut -c1-64)" ] || fail "the binary is not built from these sources (tools/build_pctool.sh)"

# keymap: a fake machine with an AT keyboard
mk() { # DMI modalias
  rm -rf "$T/r"; d=$T/r/sys/class/input/event2/device; mkdir -p "$d/capabilities" "$d/device" "$T/r/sys/class/dmi/id" "$T/drv/atkbd"
  echo "$1" > "$T/r/sys/class/dmi/id/modalias"; echo "AT Translated Set 2 keyboard" > "$d/name"; echo isa0060/serio0/input0 > "$d/phys"
  echo input:b0011v0001p0001eAB83 > "$d/modalias"; echo 120013 > "$d/capabilities/ev"; ln -s "$T/drv/atkbd" "$d/device/driver"; echo "${FR:-}" > "$d/device/force_release"
}
map() { PCTOOL_ROOT=$T/r "$B" keymap "$H"; }
mk "dmi:bvnDellInc.:bvr1.2.3:bd01/01/2024:br1.2:svnDellInc.:pnLatitude7490:pvr:rvnDellInc.:rn0:rvrA00:cvnDellInc.:ct10:cvr:sku081C:"
map > "$T/o"; grep -qx 'code 0x85 key 224' "$T/o" && grep -qx 'code 0x9e key 530' "$T/o" || fail "Dell keys: $(cat "$T/o")"
mk "dmi:bvnDellInc.:bvrA01:bd01/01/2010:br1.2:svnDellInc.:pnInspiron1210:pvr:rvnDellInc.:rn0:rvrA00:cvnDellInc.:ct8:cvr:"
map > "$T/o"; [ "$(grep -c '^code 0x84 ' "$T/o")" = 1 ] && grep -qx 'code 0x84 key 238' "$T/o" || fail "a model's own entry must win over the maker's: $(grep 0x84 "$T/o")"
mk "dmi:bvnInsydeCorp.:bvrF.10:bd01/01/2020:br1.2:svnHewlett-Packard:pnHPZBookStudioG5:pvr:rvnHP:rn1:rvr1:cvnHP:ct10:cvr:"
map > "$T/o"; grep -q '^code 0x[0-9a-f]* key ' "$T/o" || fail "HP: no keys"
! grep -q 'unknown key name' "$T/o" || fail "key names missing: $(grep unknown "$T/o")"
mk "dmi:bvnX:bvr1:bd1:svnNobody:pnNothing:pvr1:"; map | grep -q 'no entry for this model' || fail "unknown maker mapped"
rm -rf "$T/r/sys/class/input/event2/device/device/driver"; map | grep -q 'no AT keyboard' || fail "a USB keyboard was taken for an AT one"
# every key name of the whole database is known
grep -o '^ KEYBOARD_KEY_[0-9a-f]*=[^ #]*' "$H" | sed 's/.*=!*//' | sort -u | grep . > "$T/names"
while read -r k; do grep -q "\"$k\"," "$ROOT/tools/pctool/key_names.h" || fail "hwdb key name '$k' is not in key_names.h"; done < "$T/names"
# forced releases are appended to the keyboard's list
m=$(awk '/^evdev:atkbd:dmi/ { r=$0 } /=!/ && r { print r; exit }' "$H" | sed 's/^evdev:atkbd://; s/\[\([^]]\)[^]]*\]/\1/g; s/\*/x/g')
FR=200; mk "$m"; FR=; map | grep -q '^force_release 200,' || fail "forced release for $m"

# usbswitch: only the known disk-mode ids
u=$T/r/sys/bus/usb/devices; mkdir -p "$u/1-1" "$u/1-2" "$u/usb1"; echo 0bda > "$u/1-1/idVendor"; echo 1a2b > "$u/1-1/idProduct"; echo 0781 > "$u/1-2/idVendor"; echo 5581 > "$u/1-2/idProduct"
[ "$(PCTOOL_ROOT=$T/r "$B" usbswitch)" = "1-1 0bda:1a2b" ] || fail "usbswitch"
echo c811 > "$u/1-1/idProduct"; ! PCTOOL_ROOT=$T/r "$B" usbswitch > "$T/o" || fail "usbswitch took a Wi-Fi adapter: $(cat "$T/o")"

# panel: level 3 on battery, 0 on the charger, only on the built-in panel, never without a battery; a pen's battery does not count
p=$T/r/sys/class/power_supply; c=$T/r/sys/class/drm; mkdir -p "$p/AC" "$p/BAT0" "$p/pen" "$c/card1-eDP-1/amdgpu" "$c/card1-DP-1/amdgpu"
echo Mains > "$p/AC/type"; echo Battery > "$p/BAT0/type"; echo Battery > "$p/pen/type"; echo Device > "$p/pen/scope"
L=$c/card1-eDP-1/amdgpu/panel_power_savings; echo 0 > "$L"; echo 0 > "$c/card1-DP-1/amdgpu/panel_power_savings"
pn() { echo "$1" > "$p/AC/online"; PCTOOL_ROOT=$T/r "$B" panel > "$T/o"; [ "$(head -c 1 "$L")" = "$2" ] || fail "panel: charger $1 -> $(cat "$L")"; }
pn 0 3; pn 0 3; [ ! -s "$T/o" ] || fail "panel written again"; pn 1 0; [ "$(cat "$c/card1-DP-1/amdgpu/panel_power_savings")" = 0 ] || fail "panel: external monitor"
rm -r "$p/BAT0"; pn 0 0

# hook.sh and hwdetect.sh
fn hook.sh dessert_fn_keys; fn hook.sh dessert_pctool_config; fn hwdetect.sh dessert_usb_modeswitch; fn hwdetect.sh dessert_arl_opts; . "$T/fns.sh"
G=$T/g; N=5; SYSFS=$T/s; DESSERT_SYSFS_ROOT=$T/s; mkdir -p "$G/installer/bin" "$G/installer/hwdb" "$T/s/class/dmi/id" "$T/s/bus/usb/devices/1-1" "$T/s/bus/pci/devices/0000:00:02.0"
printf '#!/bin/sh\necho "$@" >> %s/calls; echo done\n' "$T" > "$G/installer/bin/dessert-pctool"; chmod +x "$G/installer/bin/dessert-pctool"; : > "$G/installer/hwdb/60-keyboard.hwdb"
t() { : > "$T/log"; : > "$T/calls"; "$@"; }
echo "Latitude 7490" > "$T/s/class/dmi/id/product_name"; t dessert_fn_keys; grep -q '^keymap ' "$T/calls" && grep -qx 'hook: Fn keys: done' "$T/log" || fail "Fn keys not run"
FN_KEYS=0; t dessert_fn_keys; [ ! -s "$T/calls" ] || fail "FN_KEYS=0 ran"; unset FN_KEYS
echo "Latitude 7320 Detachable" > "$T/s/class/dmi/id/product_name"; t dessert_fn_keys; [ ! -s "$T/calls" ] || fail "ran on the 7320"
FN_KEYS=force; t dessert_fn_keys; [ -s "$T/calls" ] || fail "FN_KEYS=force did not run on the 7320"; unset FN_KEYS
t dessert_pctool_config; echo "$DESSERT_PCTOOL_SERVICE" > "$T/svc"
grep -q 'dessert-pctool daemon /postinstall/dessert/optimize.sh radio > /postinstall/dessert/logs/boot-5/pctool.txt' "$T/svc" || fail "service: $(cat "$T/svc")"
grep -q '^    seclabel u:r:shell:s0$' "$T/svc" && ! grep -q '\$' "$T/svc" || fail "service options"
PANEL_POWER_SAVING=1; t dessert_pctool_config; echo "$DESSERT_PCTOOL_SERVICE" | grep -q 'optimize.sh radio panel >' || fail "panel"
RADIO_KEYS=0; PANEL_POWER_SAVING=0; t dessert_pctool_config; [ -z "$DESSERT_PCTOOL_START$DESSERT_PCTOOL_SERVICE" ] || fail "nothing wanted, but a service"
grep -qx '\$DESSERT_PCTOOL_SERVICE' "$ROOT/usb/hook.sh" && grep -qx '\$DESSERT_PCTOOL_START' "$ROOT/usb/hook.sh" && grep -qx '  dessert_fn_keys' "$ROOT/usb/hook.sh" || fail "not wired into hook.sh"
echo 'PRODUCT=bda/1a2b/200' > "$T/s/bus/usb/devices/1-1/uevent"; t dessert_usb_modeswitch; grep -qx usbswitch "$T/calls" || fail "modeswitch not run"
USB_MODESWITCH=0; t dessert_usb_modeswitch; [ ! -s "$T/calls" ] || fail "USB_MODESWITCH=0 ran"; unset USB_MODESWITCH
echo 'PRODUCT=bda/c811/200' > "$T/s/bus/usb/devices/1-1/uevent"; t dessert_usb_modeswitch; [ ! -s "$T/calls" ] || fail "modeswitch on a Wi-Fi adapter"
p=$T/s/bus/pci/devices/0000:00:02.0; echo 0x030000 > "$p/class"; echo 0x8086 > "$p/vendor"; echo 0x7d51 > "$p/device"; MODOPTS=
[ "$(dessert_arl_opts 2>/dev/null)" = "options xe force_probe=7d51 enable_psr=0 enable_fbc=0
options i915 force_probe=!7d51" ] || fail "Arrow Lake options"
MODOPTS="xe.force_probe=7d51"; [ -z "$(dessert_arl_opts)" ] || fail "MODOPTS must win"; MODOPTS=; ARL_XE=0; [ -z "$(dessert_arl_opts)" ] || fail "ARL_XE=0"; unset ARL_XE
echo 0x9a40 > "$p/device"; [ -z "$(dessert_arl_opts)" ] || fail "Tiger Lake got the Arrow Lake options"

# optimize.sh radio KEY
sed -n '/^# --- radio keys/,/^# --- end radio keys/p' "$ROOT/usb/optimize.sh" > "$T/radio.sh"; . "$T/radio.sh"
getprop() { echo "${BOOTED:-1}"; }; settings() { eval "echo \$S_$3"; }; cmd() { if [ "$*" = "connectivity airplane-mode" ]; then echo $AIR; else echo "$*" >> "$T/cmd"; fi; }
r() { : > "$T/cmd"; dessert_radio_key "$1"; [ "$(cat "$T/cmd")" = "$2" ] || fail "radio $1: '$(cat "$T/cmd")', wanted '$2'"; }
AIR=disabled; r rfkill "connectivity airplane-mode enable"; AIR=enabled; r rfkill "connectivity airplane-mode disable"
r switch-off "connectivity airplane-mode enable"; r switch-on "connectivity airplane-mode disable"
S_wifi_on=2; r wlan "wifi set-wifi-enabled disabled"; S_wifi_on=0; r wlan "wifi set-wifi-enabled enabled"; S_bluetooth_on=1; r bluetooth "bluetooth_manager disable"
S_bluetooth_on=0; r bluetooth "bluetooth_manager enable"; BOOTED=0; r rfkill ""
for o in FN_KEYS RADIO_KEYS PANEL_POWER_SAVING; do grep -q "^#@option $o$" "$ROOT/usb/dessert.cfg" || fail "dessert.cfg: no $o"; done
[ -f "$ROOT/usb/installer/hwdb/LGPL-2.1.txt" ] || fail "the hwdb's licence is missing"
echo PCTOOL_TEST_PASS
