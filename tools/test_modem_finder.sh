#!/bin/sh
# Host check of pc-modemd's modem finder (modem/capiva/daemon/ModemFinder.cpp, compiled with g++) on simulated sysfs layouts:
# the PCIe modems kernel #78's drivers create (iosm, mtk_t7xx, mhi_pci_generic: the kernel's wwan class, /dev/wwan0mbim0 ...)
# and the 7320's USB DW5821e (cdc_mbim + option). Prints MODEM_FINDER_TEST_PASS.
set -u
HERE=$(cd "$(dirname "$0")" && pwd); M=$HERE/../modem
T=$(mktemp -d "${TMPDIR:-/tmp}/modemfinder.XXXXXX"); trap 'rm -rf "$T"' EXIT
n=0; fails=0
ok()  { n=$((n+1)); echo "ok   $1"; }
bad() { n=$((n+1)); fails=$((fails+1)); echo "FAIL $1"; }
command -v g++ >/dev/null || { echo "no g++"; exit 1; }
g++ -std=c++17 -O1 -o "$T/finder" "$M/host_test/finder_main.cpp" "$M/capiva/daemon/ModemFinder.cpp" 2> "$T/cc.log" \
  || { cat "$T/cc.log"; echo "FAIL: ModemFinder does not build on the host"; exit 1; }
reset() { rm -rf "$T/sys" "$T/dev"; mkdir -p "$T/sys/class/wwan" "$T/sys/class/net" "$T/sys/bus/usb/devices" "$T/dev"; }
wwan()  { for d in "$@"; do mkdir -p "$T/sys/class/wwan/$d"; : > "$T/dev/$d"; done; }
run()   { "$T/finder" "$T/sys" "$T/dev" > "$T/out" 2>&1; }

reset; run; grep -qx 'modems 0' "$T/out" && ok "nothing: no modem" || bad "empty: $(cat "$T/out")"

# Intel 7560 (iosm): MBIM control, AT port, network interface wwan0.
reset; wwan wwan0mbim0 wwan0at0 wwan0at1; mkdir -p "$T/sys/class/net/wwan0/device"; run
grep -qx 'modems 1' "$T/out" && grep -qx "  control $T/dev/wwan0mbim0 (wwan, MBIM)" "$T/out" \
  && ok "iosm layout: one modem, MBIM control on /dev/wwan0mbim0" || bad "iosm: $(cat "$T/out")"
grep -qx '  network interface wwan0' "$T/out" && ok "iosm layout: network interface wwan0" || bad "iosm net: $(cat "$T/out")"
[ "$(grep -c "port $T/dev/wwan0at" "$T/out")" = 2 ] && ok "iosm layout: both AT ports listed" || bad "iosm ports: $(cat "$T/out")"

# MediaTek T700 (mtk_t7xx): MBIM + AT; its data interface is named wwan0 by the driver too.
reset; wwan wwan0mbim0 wwan0at0; mkdir -p "$T/sys/class/net/wwan0"; run
grep -q "control $T/dev/wwan0mbim0 (wwan, MBIM)" "$T/out" && ok "t7xx layout: MBIM control" || bad "t7xx: $(cat "$T/out")"

# Quectel EM120/Foxconn (mhi_pci_generic + mhi_wwan_ctrl): MBIM, AT, NMEA (GPS), QMI-less.
reset; wwan wwan0mbim0 wwan0at0 wwan0nmea0; run
grep -q "control $T/dev/wwan0mbim0 (wwan, MBIM)" "$T/out" && grep -q "port $T/dev/wwan0nmea0 driver wwan" "$T/out" \
  && ok "MHI layout: MBIM control and the NMEA (GPS) port" || bad "mhi: $(cat "$T/out")"
grep -qx '  network interface none' "$T/out" && ok "MHI layout without mhi_wwan_mbim's netdev yet: no network interface (GPS still works)" || bad "mhi net: $(cat "$T/out")"

# QMI-only PCIe modem: control kind QMI (pc-modemd then runs GPS only).
reset; wwan wwan0qmi0 wwan0at0; run
grep -q "control $T/dev/wwan0qmi0 (wwan, QMI)" "$T/out" && ok "QMI over the wwan class: control kind QMI" || bad "qmi: $(cat "$T/out")"

# Two modems: wwan0 and wwan1 stay separate.
reset; wwan wwan0mbim0 wwan1mbim0 wwan1at0; run
grep -qx 'modems 2' "$T/out" && ok "two wwan prefixes: two modems" || bad "two: $(cat "$T/out")"

# Names the kernel class also holds that are not ports (e.g. wwan0 itself, firmware-upload nodes) are ignored.
reset; wwan wwan0 wwan0fastboot0 wwan0mbim0; run
grep -qx 'modems 1' "$T/out" && ! grep -q fastboot "$T/out" && ok "unknown wwan class names ignored" || bad "names: $(cat "$T/out")"

# The 7320's USB DW5821e (cdc_mbim on interface 0 with cdc-wdm0, option serial ports) is still found the USB way.
reset
D=$T/sys/bus/usb/devices; mkdir -p "$T/drivers/cdc_mbim" "$T/drivers/option"
mkdir -p "$D/2-3"; echo 413c > "$D/2-3/idVendor"; echo 81d7 > "$D/2-3/idProduct"; echo "DW5821e Snapdragon X20 LTE" > "$D/2-3/product"
mkdir -p "$D/2-3/2-3:1.0/usbmisc/cdc-wdm0" "$D/2-3/2-3:1.0/net/wwan0"; ln -s "$T/drivers/cdc_mbim" "$D/2-3/2-3:1.0/driver"; echo 00 > "$D/2-3/2-3:1.0/bInterfaceNumber"
mkdir -p "$D/2-3/2-3:1.2/ttyUSB0"; ln -s "$T/drivers/option" "$D/2-3/2-3:1.2/driver"; echo 02 > "$D/2-3/2-3:1.2/bInterfaceNumber"
: > "$T/dev/cdc-wdm0"; : > "$T/dev/ttyUSB0"; run
grep -qx 'modems 1' "$T/out" && grep -q "control $T/dev/cdc-wdm0 (cdc_mbim, MBIM)" "$T/out" \
  && ok "USB DW5821e (the 7320): cdc-wdm0 MBIM control still found" || bad "usb: $(cat "$T/out")"

# The service source that ships (modem/out/src, what build.sh compiles) carries the same finder.
cmp -s "$M/capiva/daemon/ModemFinder.cpp" "$M/out/src/daemon/ModemFinder.cpp" 2>/dev/null || [ ! -d "$M/out/src" ] \
  && ok "the built copy has the same ModemFinder.cpp" || bad "modem/out/src/daemon/ModemFinder.cpp differs from capiva/"
echo "$n checks, $fails failed"; [ $fails = 0 ] && echo MODEM_FINDER_TEST_PASS || exit 1
