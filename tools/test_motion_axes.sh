#!/bin/sh
# Which accelerometer belongs to the screen, and how is it turned? dessert_motion_* of usb/sensor_vendor_overlay.sh against made-up
# computers in a temporary sysfs, with systemd's own list. Also the hook's choice and the files it leaves for the sensor HAL.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
is() { [ "$1" = "$2" ] || fail "$3: got '$1', wanted '$2'"; }
G=$T/g; mkdir -p "$G/installer/hwdb"; cp "$ROOT/usb/installer/hwdb/60-sensor.hwdb" "$G/installer/hwdb/"
log() { echo "$*" >> "$T/log"; }
. "$ROOT/usb/sensor_vendor_overlay.sh"
awk '/^(dessert_sensor_axes|dessert_sensor_features)\(\) \{/ { c=1 } c { print } c && /^}/ { c=0 }' "$ROOT/usb/hook.sh" > "$T/f.sh"; . "$T/f.sh"

# the matrix: chips and sensor hubs
is "$(dessert_motion_axes '1, 0, 0; 0, 1, 0; 0, 0, 1' chip)" "-x,-y,z" "plain chip"
is "$(dessert_motion_axes '1, 0, 0; 0, 1, 0; 0, 0, 1' hid)" "-x,-y,-z" "plain sensor hub (the 7320's default)"
is "$(dessert_motion_axes '0, 1, 0; -1, 0, 0; 0, 0, 1' hid)" "-y,x,-z" "Legion Go"
is "$(dessert_motion_axes '0, 1, 0; 1, 0, 0; 0, 0, 1' chip)" "-y,-x,-z" "chip on the back of the board"
is "$(dessert_motion_axes '0, -1, 0; 0, 0, 1; -1, 0, 0' chip)" "y,-z,-x" "chip standing on its edge"
is "$(dessert_motion_axes '1.000000, 0.000000, 0; 0, -1.0, 0; 0, 0, 1' chip)" "-x,y,-z" "decimals"
for m in '' '1, 0, 0' '1, 1, 0; 0, 1, 0; 0, 0, 1' '0, 0, 0; 0, 1, 0; 0, 0, 1' '1, 0, 0; 1, 0, 0; 0, 0, 1' '0.5, 0, 0; 0, 1, 0; 0, 0, 1' '1, 0; 0, 1; 0, 0' '1, 0, 0, 0; 0, 1, 0; 0, 0, 1'; do
  ! dessert_motion_axes "$m" chip > /dev/null || fail "accepted '$m'"
done
# Every matrix in the list gives three different axes, right-handed for a chip: turning must never mirror.
n=0; sed -n 's/^ ACCEL_MOUNT_MATRIX=//p' "$G/installer/hwdb/60-sensor.hwdb" | sort -u > "$T/m"
while read -r m; do
  a=$(dessert_motion_axes "$m" chip) || fail "not understood: $m"
  echo "$a" | awk -F, '{ for (i = 1; i <= 3; i++) { s[i] = $i ~ /^-/ ? -1 : 1; p[i] = index("xyz", substr($i, length($i))) }
    par = (p[1] p[2] p[3]) ~ /^(123|231|312)$/ ? 1 : (p[1] p[2] p[3]) ~ /^(132|213|321)$/ ? -1 : 0; exit par * s[1] * s[2] * s[3] != 1 }' || fail "$m -> $a mirrors"
  n=$((n + 1))
done < "$T/m"; [ $n -ge 15 ] || fail "only $n matrices in the list"

pc() { # CHASSIS DMI-MODALIAS
  rm -rf "$T/s" "$T/v"; mkdir -p "$T/s/class/dmi/id" "$T/s/bus/iio/devices" "$T/v/etc/sensors"; : > "$T/log"
  echo "$1" > "$T/s/class/dmi/id/chassis_type"; echo "$2" > "$T/s/class/dmi/id/modalias"; echo X > "$T/s/class/dmi/id/sys_vendor"; echo X > "$T/s/class/dmi/id/product_name"
}
dev() { # NUMBER NAME PARENT-MODALIAS [accel|gyro|both] [LABEL] [MATRIX]
  p=$T/s/devices/$(echo "$3" | tr ':' '_'); mkdir -p "$p/iio:device$1"; echo "$3" > "$p/modalias"; d=$p/iio:device$1; echo "$2" > "$d/name"
  case "${4:-accel}" in accel|both) echo 1 > "$d/in_accel_x_raw" ;; esac
  case "${4:-accel}" in gyro|both) echo 1 > "$d/in_anglvel_x_raw" ;; esac
  [ -z "${5:-}" ] || echo "$5" > "$d/label"
  [ -z "${6:-}" ] || echo "$6" > "$d/in_mount_matrix"
  ln -s "$d" "$T/s/bus/iio/devices/iio:device$1"
}
found() { dessert_motion_find "$T/s" || { echo none; return 0; }; echo "$DESSERT_MOTION_DEVICE $DESSERT_MOTION_KIND ${DESSERT_MOTION_AXES:-?} $DESSERT_MOTION_GYRO"; }

pc 10 dmi:bvnX:svnGPD:pnG1619-04:pvrX:
dev 0 bmi160 acpi:BMI0160:BMI0160: both
is "$(found)" "iio:device0 chip $(dessert_motion_axes "$(awk '/pnG1619-04/ { f=1 } f && /MATRIX=/ { sub(/.*=/, ""); print; exit }' "$G/installer/hwdb/60-sensor.hwdb")" chip) 1" "a handheld from the list"
dessert_sensor_hal_device "$T/s" || fail "handheld with a known direction not selected"
dessert_sensor_axes "$T/v" "$T/s"; grep -qx "iio:device0 [-xyz,]*" "$T/v/etc/sensors/dessert-polled-motion" || fail "no choice for the HAL"
[ ! -e "$T/v/etc/sensors/dessert-accel-axes" ] || fail "a chip's axes in the sensor hub's file"
dessert_sensor_features "$T/v" "$T/s"; grep -q gyroscope "$T/v/etc/permissions/dessert-sensors.xml" || fail "gyroscope not declared"
SENSOR_AXES=x,y,z; dessert_sensor_axes "$T/v" "$T/s"; is "$(cat "$T/v/etc/sensors/dessert-polled-motion")" "iio:device0 x,y,z" "own setting"; unset SENSOR_AXES

pc 10 dmi:bvnX:svnNobody:pnLaptop:
dev 0 bmi323-imu acpi:BOSC0200:BOSC0200: both "" "1, 0, 0; 0, 1, 0; 0, 0, 1"
is "$(found)" "iio:device0 chip ? 1" "nothing known"
! dessert_sensor_hal_device "$T/s" || fail "a laptop whose chip's direction nobody knows was selected"
echo 31 > "$T/s/class/dmi/id/chassis_type"; dessert_sensor_hal_device "$T/s" || fail "convertible with a chip not selected"
dessert_sensor_axes "$T/v" "$T/s"; is "$(cat "$T/v/etc/sensors/dessert-polled-motion")" "iio:device0 -x,-y,z" "usual mounting"

pc 10 dmi:bvnX:svnNobody:pnHandheld:
dev 0 bmi323-imu acpi:BOSC0200:BOSC0200: both "" "0, 1, 0; -1, 0, 0; 0, 0, 1"
is "$(found)" "iio:device0 chip -y,x,z 1" "direction from the BIOS"
dessert_sensor_hal_device "$T/s" || fail "direction from the BIOS: not selected"

pc 31 dmi:bvnX:svnNobody:pnYoga:
dev 0 bmc150_accel acpi:BOSC0200:BOSC0200: accel accel-base
dev 1 bmc150_accel acpi:BOSC0200:second accel accel-display "0, -1, 0; 1, 0, 0; 0, 0, 1"
is "$(found)" "iio:device1 chip y,-x,z 0" "two accelerometers"
pc 31 dmi:bvnX:svnNobody:pnYoga:
dev 0 inv-icm42600-gyro acpi:INVN0001: gyro; dev 1 inv-icm42600-accel acpi:INVN0001: accel
is "$(found)" "iio:device1 chip ? 1" "gyroscope as a neighbour"

pc 10 dmi:bvnX:svnLENOVO:pn83E1:pvrX:
dev 0 als platform:HID-SENSOR-200041 none; dev 1 accel_3d platform:HID-SENSOR-200073
is "$(found)" "iio:device1 hid -y,x,-z 0" "Legion Go (sensor hub)"
dessert_sensor_hal_device "$T/s" || fail "Legion Go not selected"
dessert_sensor_axes "$T/v" "$T/s"; is "$(cat "$T/v/etc/sensors/dessert-accel-axes")" "-y,x,-z" "Legion Go's file"
[ ! -e "$T/v/etc/sensors/dessert-polled-motion" ] || fail "sensor hub taken for a chip"
pc 10 dmi:bvnX:svnDellInc.:pnLatitude7420:sku0A36:
dev 0 accel_3d platform:HID-SENSOR-200073
is "$(found)" none "sensor in the keyboard half only"
! dessert_sensor_hal_device "$T/s" || fail "a Dell laptop with the sensor in its base was selected"
pc 31 dmi:bvnX:svnDellInc.:pnLatitude7320:
dev 0 accel_3d platform:HID-SENSOR-200073
dessert_sensor_hal_device "$T/s"; dessert_sensor_axes "$T/v" "$T/s"; [ ! -e "$T/v/etc/sensors/dessert-accel-axes" ] || fail "unknown sensor hub: file written"
pc 31 dmi:x; dev 0 cros-ec-accel platform:cros-ec-accel; is "$(found)" none "ChromeOS EC"
pc 31 dmi:x; is "$(found)" none "no IIO devices"
echo "MOTION_AXES_TEST_PASS ($n matrices)"
