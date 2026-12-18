#!/bin/sh
# ipu3_acpi_dump (usb/device/ipu3-camera.sh): saves DSDT/SSDT* as hex text only when a TPS68470 (i2c-INT3472:*) has no
# driver, once per boot folder, never other tables, and not with CAMERA_ACPI_DUMP=0.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
awk '/^ipu3_acpi_dump\(\) \{/{c=1} c{print} c&&/^}/{c=0}' "$ROOT/usb/device/ipu3-camera.sh" > "$T/f.sh"
[ -s "$T/f.sh" ] || { echo "FAIL: ipu3_acpi_dump missing"; exit 1; }
grep -Fqx 'ipu3_acpi_dump' "$ROOT/usb/device/ipu3-camera.sh" || { echo "FAIL: ipu3_acpi_dump not called"; exit 1; }
. "$T/f.sh"
fail() { echo "FAIL: $*"; exit 1; }
IPU3_SYS=$T/sys; L=$T/log
mkdir -p "$L" "$IPU3_SYS/firmware/acpi/tables" "$IPU3_SYS/bus/i2c/devices/i2c-INT3472:05"
printf 'DSDT\001\002' > "$IPU3_SYS/firmware/acpi/tables/DSDT"
printf 'SSDT' > "$IPU3_SYS/firmware/acpi/tables/SSDT1"
printf 'SSDT2' > "$IPU3_SYS/firmware/acpi/tables/SSDT2"
printf 'MSDM-product-key' > "$IPU3_SYS/firmware/acpi/tables/MSDM"
out=$(ipu3_acpi_dump)
echo "$out" | grep -Fq 'i2c-INT3472:05 (TPS68470) has no driver: 3 ACPI table(s) saved' || fail "message: $out"
[ "$(tr -d ' \n' < "$L/acpi-DSDT.txt")" = 445344540102 ] || fail "DSDT hex: $(cat "$L/acpi-DSDT.txt")"
[ -s "$L/acpi-SSDT1.txt" ] && [ -s "$L/acpi-SSDT2.txt" ] || fail "SSDTs not saved"
[ ! -e "$L/acpi-MSDM.txt" ] && ! ls "$L" | grep -qv '^acpi-\(DSDT\|SSDT[0-9]*\)\.txt$' || fail "other files written: $(ls "$L")"
[ -z "$(ipu3_acpi_dump)" ] || fail "second run in the same boot folder dumped again"
rm -f "$L"/*; CAMERA_ACPI_DUMP=0; [ -z "$(ipu3_acpi_dump)" ] && [ -z "$(ls "$L")" ] || fail "CAMERA_ACPI_DUMP=0 ignored"
unset CAMERA_ACPI_DUMP
mkdir -p "$IPU3_SYS/bus/i2c/drivers/int3472-tps68470"; ln -s "$IPU3_SYS/bus/i2c/drivers/int3472-tps68470" "$IPU3_SYS/bus/i2c/devices/i2c-INT3472:05/driver"
[ -z "$(ipu3_acpi_dump)" ] && [ -z "$(ls "$L")" ] || fail "dumped although the TPS68470 has its driver"
rm -rf "$IPU3_SYS/bus/i2c/devices"; [ -z "$(ipu3_acpi_dump)" ] || fail "dumped without a TPS68470"
echo IPU3_ACPI_DUMP_TEST_PASS
