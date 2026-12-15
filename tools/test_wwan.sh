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
reset() { rm -rf "$T/sys" "$T/calls" "$T/log"; mkdir -p "$T/sys/bus/usb/devices" "$T/sys/bus/pci/devices"; : > "$T/calls"; : > "$T/log"; usbdev 1-1 8087 0026; usbdev 1-3 27c6 6384
  unset DESSERT_WWAN_MODEM; pcidev 0000:00:14.3 8086 a0f0 0280 8086 0244; }   # every laptop also has Wi-Fi etc. on PCI
pcidev() { # BDF VENDOR DEVICE CLASS SUBVENDOR SUBDEVICE
  _d=$T/sys/bus/pci/devices/$1; mkdir -p "$_d"; echo "0x$2" > "$_d/vendor"; echo "0x$3" > "$_d/device"
  printf 'pci:v0000%sd0000%ssv0000%ssd0000%sbc%ssc%si00\n' "$(echo "$2" | tr a-f A-F)" "$(echo "$3" | tr a-f A-F)" \
    "$(echo "$5" | tr a-f A-F)" "$(echo "$6" | tr a-f A-F)" "$(echo "$4" | cut -c1-2)" "$(echo "$4" | cut -c3-4)" > "$_d/modalias"; }
# A modules.alias like the kernel's (lines copied from kernel #78's): iosm, mtk_t7xx, mhi_pci_generic (one with a subsystem id), iwlwifi.
cat > "$T/modules.alias" <<'AL'
alias pci:v00008086d00007560sv*sd*bc*sc*i* iosm
alias pci:v000014C3d00004D75sv*sd*bc*sc*i* mtk_t7xx
alias pci:v000017CBd00000308sv00001EACsd00001007bc*sc*i* mhi_pci_generic
alias pci:v00008086d0000A0F0sv*sd*bc*sc*i* iwlwifi
alias mhi:MBIM mhi_wwan_ctrl
AL
DESSERT_MODALIAS=$T/modules.alias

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
# PCIe modems: drivers from the kernel's own module tree, found through modules.alias.
reset; dessert_wwan_load
[ ! -s "$T/calls" ] && [ -z "${DESSERT_WWAN_MODEM:-}" ] && ok "Wi-Fi on PCI only: no modem" || bad "pci, no modem: $(cat "$T/calls")"
reset; pcidev 0000:08:00.0 8086 7560 0d40 8086 1000; dessert_wwan_load
[ "$(cat "$T/calls" | tr '\n' ' ')" = "modprobe iosm " ] && ok "Intel 7560 (Fibocom L860): modprobe iosm only (no USB modules)" || bad "iosm: $(cat "$T/calls" | tr '\n' ' ')"
[ "${DESSERT_WWAN_MODEM:-}" = "PCIe 0000:08:00.0 8086:7560 (iosm)" ] && ok "DESSERT_WWAN_MODEM names it, so hook.sh starts the GPS service" || bad "modem var: ${DESSERT_WWAN_MODEM:-}"
grep -q '^hwdetect: wwan: PCIe modem 0000:08:00.0 8086:7560 (iosm); wwan devices now: ' "$T/log" && ok "one log line for the PCIe modem" || bad "pci log: $(cat "$T/log")"
reset; pcidev 0000:05:00.0 14c3 4d75 0d40 14c3 4d75; mkdir -p "$T/sys/class/wwan/wwan0mbim0" "$T/sys/class/wwan/wwan0at0"; dessert_wwan_load
grep -qx 'modprobe mtk_t7xx' "$T/calls" && grep -q 'wwan devices now: wwan0at0 wwan0mbim0' "$T/log" && ok "MediaTek T700 (FM350): mtk_t7xx, wwan devices listed" || bad "t7xx: $(cat "$T/calls" "$T/log")"
reset; pcidev 0000:06:00.0 17cb 0308 0d40 1eac 1007; dessert_wwan_load
[ "$(cat "$T/calls" | tr '\n' ' ')" = "modprobe mhi_pci_generic modprobe mhi_wwan_ctrl modprobe mhi_wwan_mbim " ] \
  && ok "Quectel (subsystem-specific alias): mhi_pci_generic, then the MHI WWAN control and MBIM drivers" || bad "mhi: $(cat "$T/calls" | tr '\n' ' ')"
reset; pcidev 0000:06:00.0 17cb 0308 0d40 17aa 0001; dessert_wwan_load
[ ! -s "$T/calls" ] && ok "same chip, another subsystem id the driver does not list: not claimed" || bad "mhi other subsys: $(cat "$T/calls")"
mkdir -p "$G/kmod/wwan"; for m in cdc-wdm usbserial usb_wwan option qcserial qmi_wwan cdc_mbim; do : > "$G/kmod/wwan/$m.ko"; done
reset; pcidev 0000:08:00.0 8086 7560 0d40 8086 1000; usbdev 1-4 413c 81d7; dessert_wwan_load
case "${DESSERT_WWAN_MODEM:-}" in "PCIe 0000:08:00.0 8086:7560 (iosm), 413c:81d7") ok "PCIe and USB modem: both named" ;; *) bad "both: ${DESSERT_WWAN_MODEM:-}" ;; esac
reset; pcidev 0000:08:00.0 8086 7560 0d40 8086 1000; WWAN=0 dessert_wwan_load; [ ! -s "$T/calls" ] && [ -z "${DESSERT_WWAN_MODEM:-}" ] && ok "WWAN=0: no PCIe modem either" || bad "WWAN=0 pci"
reset; pcidev 0000:08:00.0 8086 7560 0d40 8086 1000; fake_modprobe() { echo "modprobe $1" >> "$T/calls"; return 1; }; dessert_wwan_load
fake_modprobe() { echo "modprobe $1" >> "$T/calls"; }
[ -z "${DESSERT_WWAN_MODEM:-}" ] && grep -q '(iosm) FAILED to load' "$T/log" && ok "driver failed to load: logged, no GPS service" || bad "fail: ${DESSERT_WWAN_MODEM:-} $(cat "$T/log")"
# The real module tree has the three drivers and their aliases (kernel #78 and newer).
_ra=$(ls "$U"/modules/lib/modules/*/modules.alias 2>/dev/null | head -n 1)
if [ -n "$_ra" ]; then
  for d in iosm mtk_t7xx mhi_pci_generic mhi_wwan_ctrl mhi_wwan_mbim; do grep -q " $d\$" "$_ra" || bad "usb/modules: no alias for $d"; done
  grep -q '^alias pci:v00008086d00007560sv\*sd\*bc\*sc\*i\* iosm$' "$_ra" && ok "usb/modules: the PCIe modem drivers and their aliases are there" || bad "usb/modules: iosm alias"
fi
for m in cdc-wdm usbserial usb_wwan option qcserial qmi_wwan cdc_mbim; do [ -f "$U/kmod/wwan/$m.ko" ] || bad "usb/kmod/wwan/$m.ko missing"; done; ok "usb/kmod/wwan has the 7 modules"
grep -q '^  dessert_wwan_load$' "$U/hook.sh" && ok "hook.sh calls dessert_wwan_load after hwdetect" || bad "hook.sh: no dessert_wwan_load"
echo "$n checks, $fails failed"; [ $fails = 0 ] && echo WWAN_TEST_PASS || exit 1
