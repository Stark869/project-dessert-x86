#!/bin/sh
# Shell unit test of hwdetect.sh's device wait (HANDOFF.md 2026-12-01): which classes a machine has (dessert_wait_needed) and the
# one-time Wi-Fi reset + re-probe after a failed probe (dessert_wifi_recover), against fake sysfs trees and a fake kernel log.
#   sh tools/test_wait_devices.sh        Prints WAIT_DEVICES_TEST_PASS.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/waitdev.XXXXXX"); trap 'rm -rf "$T"' EXIT
sed -n '/^# --- device wait/,/^# --- end device wait ---/p' "$HERE/../usb/hwdetect.sh" > "$T/block.sh"
[ -s "$T/block.sh" ] || { echo "FAIL: device wait block not found in usb/hwdetect.sh"; exit 1; }
. "$T/block.sh"
fails=0; n=0
ok()  { n=$((n+1)); echo "ok   $1"; }
bad() { n=$((n+1)); fails=$((fails+1)); echo "FAIL $1"; }
log() { echo "$*" >> "$T/log"; }
DESSERT_WIFI_RESET_SETTLE=0

S=$T/sys; DESSERT_SYSFS_ROOT=$S; DESSERT_DMESG_FILE=$T/dmesg; DESSERT_WIFI_RETRY_DIR=$T/retry
reset_tree() {
  rm -rf "$S" "$T/retry" "$T/log"; mkdir -p "$S/bus/pci/devices" "$S/bus/usb/devices" "$S/bus/pci/drivers/iwlwifi" "$T/retry"; : > "$T/dmesg"
  : > "$S/bus/pci/drivers_probe"
}
pci() { # addr class [bound]
  mkdir -p "$S/bus/pci/devices/$1"; echo "$2" > "$S/bus/pci/devices/$1/class"
  [ "${3:-}" = bound ] && ln -s ../../drivers/iwlwifi "$S/bus/pci/devices/$1/driver"
  : > "$S/bus/pci/devices/$1/reset"
}
usbif() { mkdir -p "$S/bus/usb/devices/$1"; echo "$2" > "$S/bus/usb/devices/$1/bInterfaceClass"; echo "$3" > "$S/bus/usb/devices/$1/bInterfaceSubClass"; echo "$4" > "$S/bus/usb/devices/$1/bInterfaceProtocol"; }

# Latitude 7320, good boot: CNVi Wi-Fi bound, Intel BT on USB, SOF audio
reset_tree; pci 0000:00:14.3 0x028000 bound; pci 0000:00:1f.3 0x040100; usbif 3-10:1.0 e0 01 01; usbif 3-10:1.1 e0 01 01
[ "$(dessert_wait_needed)" = "wifi sound bt" ] && ok "7320 good boot: waits for wifi sound bt" || bad "7320 good boot: '$(dessert_wait_needed)'"

# 7320 after Windows Fast Startup: probe failed (boot-1 on the NVMe)
reset_tree; pci 0000:00:14.3 0x028000; pci 0000:00:1f.3 0x040100; usbif 3-10:1.0 e0 01 01
echo '[    6.559813][  T360] iwlwifi 0000:00:14.3: probe with driver iwlwifi failed with error -110' > "$T/dmesg"
[ "$(dessert_wait_needed)" = "sound bt" ] && ok "failed Wi-Fi probe: not waited for" || bad "failed probe: '$(dessert_wait_needed)'"

# not probed yet (driver still loading): waited for
reset_tree; pci 0000:00:14.3 0x028000
[ "$(dessert_wait_needed)" = "wifi" ] && ok "Wi-Fi card not probed yet: waited for" || bad "unprobed: '$(dessert_wait_needed)'"

# desktop without Wi-Fi/BT, HDA audio
reset_tree; pci 0000:00:1f.3 0x040300; pci 0000:00:02.0 0x030000
[ "$(dessert_wait_needed)" = "sound" ] && ok "no Wi-Fi, no BT: only sound" || bad "desktop: '$(dessert_wait_needed)'"
reset_tree; usbif 1-1:1.0 03 01 01; usbif 1-2:1.0 e0 01 02
[ -z "$(dessert_wait_needed)" ] && ok "nothing of the three (HID, non-HCI e0): nothing to wait for" || bad "none: '$(dessert_wait_needed)'"

# recovery: probe failed, reset + new probe binds the driver
reset_tree; pci 0000:00:14.3 0x028000
echo 'iwlwifi 0000:00:14.3: probe with driver iwlwifi failed with error -110' > "$T/dmesg"
# fake drivers_probe: a write binds the device (the "it worked" case)
probe_binds() { ln -s ../../drivers/iwlwifi "$S/bus/pci/devices/0000:00:14.3/driver"; }
dessert_wifi_recover
grep -qx 1 "$S/bus/pci/devices/0000:00:14.3/reset" && ok "recover: PCI function reset written" || bad "recover: no reset"
grep -qx 0000:00:14.3 "$S/bus/pci/drivers_probe" && ok "recover: new probe requested through drivers_probe" || bad "recover: no drivers_probe write"
grep -q "new probe failed too: no Wi-Fi this boot" "$T/log" && ok "recover: still unbound -> logged, with the Fast Startup hint" || bad "recover log: $(cat "$T/log")"
: > "$S/bus/pci/devices/0000:00:14.3/reset"; : > "$S/bus/pci/drivers_probe"; : > "$T/log"
dessert_wifi_recover
[ ! -s "$S/bus/pci/devices/0000:00:14.3/reset" ] && [ ! -s "$T/log" ] && ok "recover: only one try per card per boot" || bad "recover: tried again"
[ "$(dessert_wait_needed)" = "" ] && ok "after a failed retry: Wi-Fi not waited for" || bad "after retry: '$(dessert_wait_needed)'"

# recovery that works: drivers_probe binds (emulated by binding before the check)
reset_tree; pci 0000:00:14.3 0x028000
echo 'iwlwifi 0000:00:14.3: probe with driver iwlwifi failed with error -110' > "$T/dmesg"
sleep() { [ -e "$S/bus/pci/devices/0000:00:14.3/driver" ] || probe_binds; }
dessert_wifi_recover
unset -f sleep
grep -q "driver bound now" "$T/log" && ok "recover: bound after the retry -> logged" || bad "recover ok log: $(cat "$T/log")"
[ "$(dessert_wait_needed)" = "wifi" ] && ok "bound after retry: Wi-Fi waited for again" || bad "bound after retry: '$(dessert_wait_needed)'"

# bound cards and non-Wi-Fi devices are never touched
reset_tree; pci 0000:00:14.3 0x028000 bound; pci 0000:00:1f.3 0x040100
echo 'snd_sof 0000:00:1f.3: probe with driver x failed with error -2' > "$T/dmesg"
dessert_wifi_recover
[ ! -s "$S/bus/pci/devices/0000:00:14.3/reset" ] && [ ! -s "$S/bus/pci/devices/0000:00:1f.3/reset" ] && ok "bound Wi-Fi and audio left alone" || bad "touched a device it should not"

sed -n '/^dessert_wait_missing() {/,/^}/p; /^dessert_wait_devices() {/,/^}/p' "$HERE/../usb/hwdetect.sh" > "$T/wait.sh"
( . "$T/wait.sh"; : > "$T/log"; rounds=0 passes=0
  ls() { case $1 in */net) echo lo; [ $rounds -ge 3 ] && echo wlan0;; esac; }
  dessert_wait_needed() { echo wifi; }; dessert_load_opmodes() { :; }; dessert_rename_wifi() { :; }
  dessert_wifi_recover() { echo tried >> "$T/log"; }; dessert_coldplug_pass() { passes=$((passes+1)); }; sleep() { rounds=$((rounds+1)); }
  dessert_wait_devices 9; echo "rounds=$rounds passes=$passes" >> "$T/log"
  ls() { :; }; rounds=0; dessert_wait_devices 5; echo "gave up after $rounds" >> "$T/log" )
grep -qx 'rounds=3 passes=1' "$T/log" && grep -q tried "$T/log" && ok "waits until Wi-Fi is there, tries to recover it, looks for devices again" || bad "wait: $(cat "$T/log")"
grep -qx 'gave up after 5' "$T/log" && grep -q 'after 5s: still missing: wifi' "$T/log" && ok "gives up after the time it is given" || bad "wait: $(cat "$T/log")"

echo "$n checks, $fails failed"
[ $fails = 0 ] && echo WAIT_DEVICES_TEST_PASS || exit 1
