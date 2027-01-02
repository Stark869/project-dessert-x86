#!/bin/sh
# dessert_i2c_hid_again (usb/hwdetect.sh) on a made-up /sys/bus/i2c: a touchscreen without a driver is asked again, nothing else is touched.
#   sh tools/test_i2c_hid_again.sh        prints I2C_HID_AGAIN_TEST_PASS
set -eu
U=$(cd "$(dirname "$0")/../usb" && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
sed -n '/^dessert_i2c_hid_again() {/,/^}/p' "$U/hwdetect.sh" > "$T/f.sh"
[ -s "$T/f.sh" ] && grep -q '^  dessert_i2c_hid_again$' "$U/hwdetect.sh"
log() { echo "$*" >> "$T/log"; }
DESSERT_I2C=$T/i2c; : > "$T/log"
. "$T/f.sh"
dessert_i2c_hid_again && [ ! -s "$T/log" ]                                   # no i2c-hid driver in the kernel
mkdir -p "$DESSERT_I2C/drivers/i2c_hid_acpi" "$DESSERT_I2C/devices"; : > "$DESSERT_I2C/drivers/i2c_hid_acpi/bind"
dev() { mkdir -p "$DESSERT_I2C/devices/$1"; echo "$2" > "$DESSERT_I2C/devices/$1/modalias"; }
dev i2c-PNP0C50:00 acpi:PNP0C50:; ln -s ../../drivers/i2c_hid_acpi "$DESSERT_I2C/devices/i2c-PNP0C50:00/driver"   # the touchpad works
dev i2c-10EC5682:00 acpi:10EC5682:                                           # a sound chip
mkdir -p "$DESSERT_I2C/devices/i2c-0"                                        # a bus has no modalias
dessert_i2c_hid_again
[ ! -s "$T/log" ] && [ ! -s "$DESSERT_I2C/drivers/i2c_hid_acpi/bind" ]
dev i2c-GXTP7385:00 acpi:GXTP7385:PNP0C50:
dessert_i2c_hid_again
[ "$(cat "$DESSERT_I2C/drivers/i2c_hid_acpi/bind")" = i2c-GXTP7385:00 ]
grep -qx 'hwdetect: i2c-GXTP7385:00 does not answer' "$T/log"
echo I2C_HID_AGAIN_TEST_PASS
