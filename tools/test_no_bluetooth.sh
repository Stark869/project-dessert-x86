#!/bin/sh
# Test of hook.sh's "no Bluetooth chip" step against fake sysfs trees: Bluetooth is taken out of Android only where no chip can be there.
#   sh tools/test_no_bluetooth.sh        Prints NO_BLUETOOTH_TEST_PASS.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/nobt.XXXXXX"); trap 'rm -rf "$T"' EXIT
sed -n '/^# --- no Bluetooth chip/,/^# --- end no Bluetooth chip ---/p' "$HERE/../usb/hook.sh" > "$T/block.sh"
[ -s "$T/block.sh" ] || { echo "FAIL block not found in usb/hook.sh"; exit 1; }
. "$T/block.sh"
fails=0; S=$T/sys; F=$T/new/system/etc/permissions/features.xml
log() { echo "$*" >> "$T/log"; }
mount() { [ "$1" = --bind ] && cp "$2" "$3"; }
fresh() {
  rm -rf "$S" "$T/new" "$T/log"; mkdir -p "$S/class" "$S/bus/pci/devices" "$S/bus/usb/devices" "${F%/*}"; : > "$T/log"
  printf '<permissions>\n    <feature name="android.hardware.bluetooth" />\n</permissions>\n' > "$F"
  pci 0000:00:02.0 0x030000; pci 0000:01:00.0 0x020000; usbif 1-1:1.0 03 01 02
}
pci() { mkdir -p "$S/bus/pci/devices/$1"; echo "$2" > "$S/bus/pci/devices/$1/class"; }
usbif() { mkdir -p "$S/bus/usb/devices/$1"; echo "$2" > "$S/bus/usb/devices/$1/bInterfaceClass"; echo "$3" > "$S/bus/usb/devices/$1/bInterfaceSubClass"; echo "$4" > "$S/bus/usb/devices/$1/bInterfaceProtocol"; }
want() { # name out|kept
  dessert_no_bluetooth "$T/new" "$S" "$T/staged.xml"
  grep -q 'unavailable-feature name="android.hardware.bluetooth"' "$F" && got=out || got=kept
  [ "$got" = "$2" ] && echo "ok   $1: $got" || { fails=$((fails+1)); echo "FAIL $1: wanted $2, got $got"; }
}
fresh; want "OptiPlex 3060 (wired network, mouse, keyboard)" out
python3 -c 'import sys,xml.dom.minidom as m; d=m.parse(sys.argv[1]); n=[e.getAttribute("name") for e in d.getElementsByTagName("unavailable-feature")]; sys.exit(n!=["android.hardware.bluetooth","android.hardware.bluetooth_le"])' "$F" && echo "ok   the file is valid XML and takes away both features" || { fails=$((fails+1)); echo "FAIL features.xml"; }
fresh; mkdir -p "$S/class/bluetooth/hci0"; want "an hci device" kept
fresh; usbif 1-5:1.0 e0 01 01; want "a USB Bluetooth adapter" kept
fresh; usbif 1-5:1.0 ff 01 01; want "a USB chip with a vendor class" kept
fresh; pci 0000:00:14.3 0x028000; want "a Wi-Fi card whose Bluetooth half is switched off" kept
fresh; pci 0000:00:14.7 0x0d1100; want "Bluetooth on PCI (Intel BE200 and newer)" kept
fresh; mkdir -p "$S/bus/serial/devices/serial0-0"; want "Bluetooth on a serial port" kept
fresh; mkdir -p "$S/bus/sdio/devices/mmc1:0001:1"; want "an SDIO card" kept
fresh; BLUETOOTH_CHECK=0; want "BLUETOOTH_CHECK=0" kept; unset BLUETOOTH_CHECK
fresh; rm -rf "$S"; want "no sysfs: nothing is guessed" kept
grep -q '^dessert_no_bluetooth /new /sys$' "$HERE/../usb/hook.sh" && echo "ok   hook.sh calls it" || { fails=$((fails+1)); echo "FAIL hook.sh does not call it"; }
[ $fails = 0 ] && echo NO_BLUETOOTH_TEST_PASS || { echo "NO_BLUETOOTH_TEST_FAIL ($fails)"; exit 1; }
