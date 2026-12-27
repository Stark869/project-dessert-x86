#!/bin/sh
# Chromebook convertibles (ChromeOS EC sensors, kernel #89): hook.sh's dessert_enable_cros_ec_rotation stages the rotation RRO and
# declares the sensor features only for a convertible (lid angle, or accelerometers in base and lid), never for a clamshell, never
# when the HID sensor HAL already took the machine, and not with SENSOR_HAL=0.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
awk '/^(dessert_enable_cros_ec_rotation|dessert_sensor_features)\(\) \{/ { copy=1 } copy { print } copy && /^}/ { copy=0 }' \
  "$ROOT/usb/hook.sh" > "$T/f.sh"
grep -q '^dessert_enable_cros_ec_rotation()' "$T/f.sh" || { echo "FAIL: dessert_enable_cros_ec_rotation missing"; exit 1; }
grep -q '^dessert_enable_cros_ec_rotation$' "$ROOT/usb/hook.sh" || { echo "FAIL: dessert_enable_cros_ec_rotation is never called"; exit 1; }
. "$T/f.sh"
fails=0
log() { printf '%s\n' "$*" >> "$T/log"; }
mount() { printf 'mount %s\n' "$*" >> "$T/mounts"; }
umount() { :; }
setup() {
  rm -rf "$T/root" "$T/sys" "$T/dessert" "$T/ovl" "$T/log" "$T/mounts"
  mkdir -p "$T/root/vendor/etc/sensors" "$T/root/vendor/lib64" "$T/sys/class/dmi/id" "$T/sys/bus/iio/devices" "$T/dessert/display"
  printf 'Google\n' > "$T/sys/class/dmi/id/sys_vendor"; printf 'Nightfury\n' > "$T/sys/class/dmi/id/product_name"
  printf '9\n' > "$T/sys/class/dmi/id/chassis_type"
  printf 'rro\n' > "$T/dessert/display/dessert-latitude7320-rotation-policy.apk"
  cp "$ROOT/usb/sensor_vendor_overlay.sh" "$T/dessert/"
  NEWROOT=$T/root; SYSFS=$T/sys; G=$T/dessert; SENSOR_HAL_TMP=$T/ovl; SENSOR_HAL=1; DESSERT_SENSOR_HAL_SELECTED=0
  unset DESSERT_SENSOR_OVERLAY_FAILED DESSERT_SENSOR_ROTATION_POLICY_SELECTED
  unset -f dessert_cros_ec_convertible 2>/dev/null || :
}
iio() { _i=0; for n in "$@"; do mkdir -p "$T/sys/bus/iio/devices/iio:device$_i"; printf '%s\n' "$n" > "$T/sys/bus/iio/devices/iio:device$_i/name"; _i=$((_i + 1)); done; }
check() { # name, expect rro (1/0), expect log fragment
  _got=0; [ -s "$T/root/vendor/overlay/dessert-latitude7320-rotation-policy.apk" ] && _got=1
  if [ "$_got" = "$2" ] && { [ -z "$3" ] || grep -Fq -- "$3" "$T/log" 2>/dev/null; }; then echo "ok: $1"
  else echo "FAIL: $1 (rro=$_got, log: $(cat "$T/log" 2>/dev/null))"; fails=$((fails + 1)); fi
}
setup; iio cros-ec-accel cros-ec-accel cros-ec-gyro cros-ec-lid-angle; dessert_enable_cros_ec_rotation
check "convertible with lid angle: RRO staged" 1 "ChromeOS EC auto-rotation enabled (ChromeOS EC lid angle sensor, 2 accelerometer(s))"
grep -Fq 'android.hardware.sensor.gyroscope' "$T/root/vendor/etc/permissions/dessert-sensors.xml" && grep -Fq 'android.hardware.sensor.accelerometer' "$T/root/vendor/etc/permissions/dessert-sensors.xml" \
  && echo "ok: accelerometer and gyroscope declared" || { echo "FAIL: features"; fails=$((fails + 1)); }
grep -Fq 'mount -t overlay' "$T/mounts" && echo "ok: vendor overlay mounted" || { echo "FAIL: no vendor overlay"; fails=$((fails + 1)); }
setup; iio cros-ec-accel cros-ec-accel; dessert_enable_cros_ec_rotation
check "two accelerometers, no lid angle: RRO staged" 1 "accelerometers in base and lid"
setup; iio cros-ec-accel; dessert_enable_cros_ec_rotation
check "clamshell with one lid accelerometer: left alone" 0 "one ChromeOS EC accelerometer (clamshell)"
setup; iio accel_3d gyro_3d; dessert_enable_cros_ec_rotation
check "no ChromeOS EC sensors: nothing, silent" 0 ""
[ ! -s "$T/log" ] && echo "ok: silent without EC sensors" || { echo "FAIL: logged without EC sensors"; fails=$((fails + 1)); }
setup; iio cros-ec-accel cros-ec-lid-angle; SENSOR_HAL=0; dessert_enable_cros_ec_rotation
check "SENSOR_HAL=0: off" 0 ""
setup; iio cros-ec-accel cros-ec-lid-angle; DESSERT_SENSOR_HAL_SELECTED=1; dessert_enable_cros_ec_rotation
check "HID sensor HAL already selected: untouched" 0 ""
setup; iio cros-ec-accel cros-ec-lid-angle; rm "$T/dessert/display/dessert-latitude7320-rotation-policy.apk"; dessert_enable_cros_ec_rotation
check "missing RRO: logged, nothing staged" 0 "auto-rotation unavailable (missing"
if [ $fails = 0 ]; then echo "test_cros_ec_rotation: PASS"; else echo "test_cros_ec_rotation: $fails FAILED"; exit 1; fi
