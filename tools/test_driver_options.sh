#!/bin/sh
# What modprobe is told (usb/hwdetect.sh): the options from dessert.cfg and for known computers, and the drivers that have to come first.
#   sh tools/test_driver_options.sh
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/driveropts.XXXXXX"); trap 'rm -rf "$T"' EXIT
. "$ROOT/usb/hwdetect.sh"
log() { echo "$*" >> "$T/log"; }
bad=0 n=0
is() { n=$((n+1)); [ "$2" = "$3" ] || { bad=$((bad+1)); echo "FAIL $1: wanted '$3', got '$2'"; }; }
DESSERT_MODPROBE_D=$T/modprobe.d; conf=$DESSERT_MODPROBE_D/dessert.conf
for f in tablet_switch button_array sdw_link hp1012_rear arl; do eval "dessert_${f}_opts() { :; }"; done
opts() { dessert_modopts; tr '\n' ';' < "$conf"; }

is "nothing set" "$(MODOPTS= opts)" ""
is "MODOPTS" "$(MODOPTS='xe.enable_psr=0  snd-hda-intel.model=a,b=c xe.x=1.5 blacklist=nouveau' opts)" \
  "options xe enable_psr=0;options snd-hda-intel model=a,b=c;options xe x=1.5;blacklist nouveau;"
is "MODOPTS with mistakes in it" "$(MODOPTS='psr .a=1 xe. =x.y xe.psr a=b.c=d blacklist=' opts)" ""
is "LOAD_I915=0, XE_PARAMS" "$(LOAD_I915=0 XE_PARAMS='a=1 b=2' opts)" "blacklist i915;options xe a=1 b=2;"
is "LOAD_I915=auto" "$(LOAD_I915=auto opts)" ""
dessert_tablet_switch_opts() { echo "options t a=0"; }; dessert_button_array_opts() { echo "options b a=0"; }
dessert_sdw_link_opts() { echo "options s a=0"; }; dessert_hp1012_rear_opts() { echo "options h a=0"; }; dessert_arl_opts() { echo "options l a=0"; }
is "a known computer's options, then MODOPTS" "$(MODOPTS='s.a=1' opts)" \
  "options t a=0;options b a=0;options s a=0;options h a=0;options l a=0;options s a=1;"

DESSERT_SYSFS_ROOT=$T/sys DESSERT_PROC_MODULES=$T/modules; : > "$T/modules"
modprobe() { echo "${*#-q }"; [ "$2" != "${REFUSED:-}" ]; }
pci() { mkdir -p "$T/sys/bus/pci/devices/$1"; echo $2 > "$T/sys/bus/pci/devices/$1/vendor"; echo $3 > "$T/sys/bus/pci/devices/$1/class"; }
pci 0000:00:1f.6 0x8086 0x020000; pci 0000:01:00.0 0x8086 0x028000; pci 0000:02:00.0 0x10ec 0xff0000
is "nothing needs another driver" "$(dessert_load_first | tr '\n' ' ')" ""
pci 0000:03:00.0 0x10ec 0x020000
is "Realtek network" "$(dessert_load_first | tr '\n' ' ')" "realtek "
pci 0000:04:00.0 0x17cb 0x028000
is "and Qualcomm Wi-Fi" "$(dessert_load_first | tr '\n' ' ')" "realtek qrtr qrtr_mhi michael_mic "
echo "qrtr 53248 0 - Live 0x0" > "$T/modules"
is "loaded already" "$(dessert_load_first | tr '\n' ' ')" "realtek qrtr_mhi michael_mic "
: > "$T/log"; REFUSED=qrtr_mhi; dessert_load_first > /dev/null
is "a failure is logged" "$(grep -c 'qrtr_mhi FAILED to load (for the Qualcomm Wi-Fi card 0000:04:00.0)' "$T/log")" 1

DESSERT_DMESG_FILE=$T/dmesg; unset REFUSED
echo '[    9.1] iwlwifi 0000:00:14.3: loaded firmware version 89.123 so-a0-gf-a0-89.ucode op_mode iwlmvm' > "$T/dmesg"
is "Intel Wi-Fi's second driver, without the first" "$(dessert_load_opmodes)" ""
echo "iwlwifi 1 0 - Live 0x0" > "$T/modules"
is "Intel Wi-Fi's second driver" "$(dessert_load_opmodes)" "iwlmvm"
echo "iwlmvm 1 0 - Live 0x0" >> "$T/modules"
is "Intel Wi-Fi's second driver, loaded already" "$(dessert_load_opmodes)" ""
[ $bad = 0 ] && echo "DRIVER_OPTIONS_TEST_PASS ($n checks)" || { echo "$bad of $n FAILED"; exit 1; }
