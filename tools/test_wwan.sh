#!/bin/sh
# Shell unit test of dessert_wwan_load (usb/hwdetect.sh, between its marker comments) against a fake sysfs, with insmod/modprobe
# stubs: which modules load, in which order, only for a known modem, and the WWAN= switch. The modules themselves are tested
# on kernel #70 by kernel/dessert_wwan/qemu_test.py. Prints WWAN_TEST_PASS.
set -u
HERE=$(cd "$(dirname "$0")" && pwd); U=$HERE/../usb
T=$(mktemp -d "${TMPDIR:-/tmp}/wwan.XXXXXX"); trap 'rm -rf "$T"' EXIT
n=0; fails=0
ok()  { n=$((n+1)); echo "ok   $1"; }
bad() { n=$((n+1)); fails=$((fails+1)); echo "FAIL $1"; }
sed -n '/^# --- wwan load/,/^# --- end wwan load ---/p' "$U/hwdetect.sh" > "$T/f.sh"; [ -s "$T/f.sh" ] || { echo "FAIL: no wwan load block"; exit 1; }
. "$T/f.sh"
log() { echo "$*" >> "$T/log"; }
sleep() { :; }
G=$T/g; mkdir -p "$G/kmod/wwan"; for m in cdc-wdm usbserial usb_wwan option qcserial qmi_wwan cdc_mbim; do : > "$G/kmod/wwan/$m.ko"; done
DESSERT_INSMOD=fake_insmod; DESSERT_MODPROBE=fake_modprobe; DESSERT_SYSFS_ROOT=$T/sys
fake_insmod() { echo "insmod ${1##*/}" >> "$T/calls"; case "${1##*/}" in "${FAILMOD:-none}.ko") return 1 ;; esac; }
fake_modprobe() { echo "modprobe $1" >> "$T/calls"; }
usbdev() { mkdir -p "$T/sys/bus/usb/devices/$1"; echo "$2" > "$T/sys/bus/usb/devices/$1/idVendor"; echo "$3" > "$T/sys/bus/usb/devices/$1/idProduct"; }
reset() { rm -rf "$T/sys" "$T/calls" "$T/log"; mkdir -p "$T/sys/bus/usb/devices"; : > "$T/calls"; : > "$T/log"; usbdev 1-1 8087 0026; usbdev 1-3 27c6 6384; }

reset; dessert_wwan_load
[ ! -s "$T/calls" ] && [ ! -s "$T/log" ] && ok "no modem: nothing loaded, nothing logged" || bad "no modem: $(cat "$T/calls")"
reset; usbdev 1-4 413c 81d7; dessert_wwan_load
[ "$(grep insmod "$T/calls" | tr '\n' ' ')" = "insmod cdc-wdm.ko insmod usbserial.ko insmod usb_wwan.ko insmod option.ko insmod qcserial.ko insmod qmi_wwan.ko insmod cdc_mbim.ko " ] \
  && ok "DW5821e: the 7 modules in dependency order" || bad "order: $(cat "$T/calls" | tr '\n' ' ')"
[ "$(grep modprobe "$T/calls" | tr '\n' ' ')" = "modprobe usbnet modprobe cdc_ether modprobe cdc_ncm " ] && ok "usbnet, cdc_ether, cdc_ncm from the module tree first" || bad "modprobe: $(grep modprobe "$T/calls")"
grep -q '^hwdetect: wwan: modem 413c:81d7: loaded cdc-wdm usbserial usb_wwan option qcserial qmi_wwan cdc_mbim; ' "$T/log" && ok "one log line" || bad "log: $(cat "$T/log")"
reset; usbdev 1-4 413c 81d7; FAILMOD=qcserial dessert_wwan_load
grep -q 'loaded cdc-wdm usbserial usb_wwan option qmi_wwan cdc_mbim, FAILED qcserial;' "$T/log" && ok "a failed module is named, the others still load" || bad "fail log: $(cat "$T/log")"
reset; usbdev 1-4 413c 81d7; WWAN=0 dessert_wwan_load; [ ! -s "$T/calls" ] && ok "WWAN=0: never" || bad "WWAN=0"
reset; WWAN=1 dessert_wwan_load; grep -q 'insmod cdc_mbim.ko' "$T/calls" && grep -q 'modem (WWAN=1)' "$T/log" && ok "WWAN=1: loaded without a known modem" || bad "WWAN=1"
reset; usbdev 1-4 413c 81d7; rm -rf "$G/kmod/wwan"; dessert_wwan_load; [ ! -s "$T/calls" ] && grep -q 'missing' "$T/log" && ok "no kmod/wwan: logged, nothing loaded" || bad "missing dir"
for m in cdc-wdm usbserial usb_wwan option qcserial qmi_wwan cdc_mbim; do [ -f "$U/kmod/wwan/$m.ko" ] || bad "usb/kmod/wwan/$m.ko missing"; done; ok "usb/kmod/wwan has the 7 modules"
grep -q '^  dessert_wwan_load$' "$U/hook.sh" && ok "hook.sh calls dessert_wwan_load after hwdetect" || bad "hook.sh: no dessert_wwan_load"
echo "$n checks, $fails failed"; [ $fails = 0 ] && echo WWAN_TEST_PASS || exit 1
