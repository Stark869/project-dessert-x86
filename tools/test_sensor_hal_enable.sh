#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

awk '
  /^(dessert_enable_latitude7320_sensors|dessert_sensor_axes|dessert_sensor_features)\(\) \{/ { copy=1 }
  copy { print }
  copy && /^}/ { copy=0 }
' "$ROOT/usb/hook.sh" > "$T/function.sh"
grep -q '^dessert_sensor_axes()' "$T/function.sh" || { echo "FAIL: dessert_sensor_axes missing"; exit 1; }
grep -q '^dessert_sensor_features()' "$T/function.sh" || { echo "FAIL: dessert_sensor_features missing"; exit 1; }
[ -s "$T/function.sh" ] || { echo "FAIL: sensor HAL function missing"; exit 1; }
. "$T/function.sh"
grep -Fq 'sensor_vendor_overlay.sh' "$ROOT/tools/make_dessert86_image.sh"
grep -Fq 'sensor_vendor_overlay.sh' "$ROOT/usb/install.sh"
grep -Fq '. "$G/sensor_vendor_overlay.sh"' "$ROOT/usb/early_patch.sh"
grep -Fq 'sensor_trial_diag.sh' "$ROOT/tools/make_dessert86_image.sh"
grep -Fq 'sensor_trial_diag.sh' "$ROOT/usb/install.sh"
grep -Fq 'tablet_mode.sh' "$ROOT/tools/make_dessert86_image.sh"
grep -Fq 'tablet_mode.sh' "$ROOT/usb/install.sh"
# The rotation RRO is committed signed under usb/display/ (shipped by deploy_stick/make_dessert86_image/install.sh with
# display/); the unsigned aapt2 build passed in DESSERT_ROTATION_POLICY_OVERLAY was never registered by Android.
if grep -q 'DESSERT_ROTATION_POLICY_OVERLAY' "$ROOT/tools/make_dessert86_image.sh" "$ROOT/tools/deploy_stick.sh"; then
  echo "FAIL: DESSERT_ROTATION_POLICY_OVERLAY (unsigned overlay path) is back"; exit 1
fi
for f in "$ROOT/tools/make_dessert86_image.sh" "$ROOT/tools/deploy_stick.sh"; do
  grep -Eq '^for d in .* display( [a-z0-9_]+)*; do' "$f" || { echo "FAIL: $f does not ship display/"; exit 1; }
done
grep -Eq 'for d in sensors camera thermal display( [a-z0-9_]+)*;' "$ROOT/usb/install.sh"
grep -Fq '_sensor_policy_source=$G/display/$_sensor_policy_name' "$ROOT/usb/hook.sh"
sh "$ROOT/tools/build_rotation_policy_overlay.sh" --check > "$T/rro-check" ||
  { cat "$T/rro-check"; echo "FAIL: committed rotation overlay is unsigned or differs from its sources"; exit 1; }
grep -Fq 'fixed-to-user-rotation disabled' "$ROOT/usb/tablet_mode.sh"
grep -Fq '<bool name="config_supportAutoRotation">true</bool>' \
  "$ROOT/sensors/trogdor/display-policy/res/values/config.xml"
grep -Fq 'android:priority="100"' "$ROOT/sensors/trogdor/display-policy/AndroidManifest.xml"

log() { printf '%s\n' "$*" >> "$T/log"; }
mount() {
  printf 'mount %s\n' "$*" >> "$T/mounts"
  case "$1 $2" in
    "-t tmpfs"|-t\ overlay) ;;
    "--bind "* ) ;;
    *) return 1 ;;
  esac
  case "${FAIL_MOUNT:-}" in
    tmpfs) [ "$1 $2" != "-t tmpfs" ] || return 1 ;;
    overlay) [ "$2" != overlay ] || { echo "simulated overlay failure" >&2; return 1; } ;;
    bind) [ "$1" != --bind ] || return 1 ;;
  esac
}
umount() { printf 'umount %s\n' "$*" >> "$T/mounts"; }

setup() {
  rm -rf "$T/root" "$T/sys" "$T/dessert" "$T/sensor-overlay" "$T/log" "$T/mounts"
  mkdir -p "$T/root/vendor/lib64" "$T/root/vendor/etc/sensors" \
    "$T/sys/class/dmi/id" "$T/dessert/sensors" "$T/dessert/display"
  printf '%s' '/vendor/lib64/android.hardware.sensors@2.1-Desktop-IIO-Subhal.so' \
    > "$T/root/vendor/etc/sensors/hals.conf"
  cp "$T/root/vendor/etc/sensors/hals.conf" "$T/expected-hals.conf"
  printf 'library payload\n' > \
    "$T/dessert/sensors/android.hardware.sensors@2.1-trogdor-subhal.so"
  printf 'rotation policy payload\n' > \
    "$T/dessert/display/dessert-latitude7320-rotation-policy.apk"
  cp "$ROOT/usb/sensor_vendor_overlay.sh" "$T/dessert/sensor_vendor_overlay.sh"
  printf 'Dell Inc.\n' > "$T/sys/class/dmi/id/sys_vendor"
  printf 'Latitude 7320 Detachable\n' > "$T/sys/class/dmi/id/product_name"
  printf '0TNW0H\n' > "$T/sys/class/dmi/id/board_name"
  NEWROOT=$T/root
  SYSFS=$T/sys
  G=$T/dessert
  SENSOR_HAL=1
  SENSOR_HAL_TMP=$T/sensor-overlay
  export NEWROOT SYSFS G SENSOR_HAL SENSOR_HAL_TMP
  unset FAIL_MOUNT DESSERT_SENSOR_OVERLAY_FAILED
}

setup
. "$T/dessert/sensor_vendor_overlay.sh"
dessert_prepare_sensor_vendor_overlay
dessert_prepare_sensor_vendor_overlay
dessert_enable_latitude7320_sensors
[ "$DESSERT_SENSOR_HAL_SELECTED" = 1 ] && [ "$DESSERT_SENSOR_ROTATION_POLICY_SELECTED" = 1 ]
grep -Fqx '/vendor/lib64/android.hardware.sensors@2.1-Desktop-IIO-Subhal.so' \
  "$T/root/vendor/etc/sensors/hals.conf"
grep -Fqx '/vendor/lib64/android.hardware.sensors@2.1-trogdor-subhal.so' \
  "$T/root/vendor/etc/sensors/hals.conf"
cmp "$T/dessert/sensors/android.hardware.sensors@2.1-trogdor-subhal.so" \
  "$T/root/vendor/lib64/android.hardware.sensors@2.1-trogdor-subhal.so"
cmp "$T/dessert/display/dessert-latitude7320-rotation-policy.apk" \
  "$T/root/vendor/overlay/dessert-latitude7320-rotation-policy.apk"
dessert_enable_latitude7320_sensors
[ "$DESSERT_SENSOR_HAL_SELECTED" = 1 ] && [ "$DESSERT_SENSOR_ROTATION_POLICY_SELECTED" = 1 ]
[ "$(grep -Fc '/vendor/lib64/android.hardware.sensors@2.1-trogdor-subhal.so' \
  "$T/root/vendor/etc/sensors/hals.conf")" = 1 ]
[ "$(grep -c '^mount -t overlay ' "$T/mounts")" = 1 ]
# Sensor features (Settings' Auto-rotate toggle needs android.hardware.sensor.accelerometer): the 7320 fixture has no IIO
# names, so only the accelerometer; the re-run ("already selected") rewrites the same file.
F=$T/root/vendor/etc/permissions/dessert-sensors.xml
grep -Fq '<feature name="android.hardware.sensor.accelerometer" />' "$F" || { cat "$T/log"; echo "FAIL: accelerometer feature not declared"; exit 1; }
! grep -Fq 'gyroscope' "$F" && ! grep -Fq 'sensor.light' "$F" && ! grep -Fq 'compass' "$F"
[ "$(grep -c '<feature ' "$F")" = 1 ] && grep -Fqx '</permissions>' "$F" && [ ! -e "$F.part" ]
grep -Fq 'hook: sensor features declared (android.hardware.sensor.accelerometer)' "$T/log"

setup
printf 'Other Product\n' > "$T/sys/class/dmi/id/product_name"
dessert_enable_latitude7320_sensors
[ "$DESSERT_SENSOR_HAL_SELECTED" = 0 ]
[ "$DESSERT_SENSOR_ROTATION_POLICY_SELECTED" = 0 ]
[ ! -e "$T/root/vendor/lib64/android.hardware.sensors@2.1-trogdor-subhal.so" ]
[ ! -e "$T/root/vendor/overlay/dessert-latitude7320-rotation-policy.apk" ]
! grep -Fq 'trogdor-subhal.so' "$T/root/vendor/etc/sensors/hals.conf"

setup
SENSOR_HAL=0
export SENSOR_HAL
. "$T/dessert/sensor_vendor_overlay.sh"
dessert_prepare_sensor_vendor_overlay
dessert_enable_latitude7320_sensors
[ "$DESSERT_SENSOR_HAL_SELECTED" = 0 ]
[ "$DESSERT_SENSOR_ROTATION_POLICY_SELECTED" = 0 ]
[ ! -e "$T/mounts" ]
[ ! -e "$T/root/vendor/lib64/android.hardware.sensors@2.1-trogdor-subhal.so" ]
! grep -Fq 'trogdor-subhal.so' "$T/root/vendor/etc/sensors/hals.conf"

setup
rm "$T/dessert/sensors/android.hardware.sensors@2.1-trogdor-subhal.so"
. "$T/dessert/sensor_vendor_overlay.sh"
dessert_prepare_sensor_vendor_overlay
dessert_enable_latitude7320_sensors
[ "$DESSERT_SENSOR_HAL_SELECTED" = 0 ]
[ "$DESSERT_SENSOR_ROTATION_POLICY_SELECTED" = 0 ]
[ ! -e "$T/mounts" ]
cmp "$T/expected-hals.conf" "$T/root/vendor/etc/sensors/hals.conf"

setup
mv "$T/dessert/display/dessert-latitude7320-rotation-policy.apk" "$T/dessert/sensors/"   # only the old unsigned stick copy
dessert_enable_latitude7320_sensors
[ "$DESSERT_SENSOR_HAL_SELECTED" = 0 ]
[ "$DESSERT_SENSOR_ROTATION_POLICY_SELECTED" = 0 ]
[ ! -e "$T/mounts" ]
cmp "$T/expected-hals.conf" "$T/root/vendor/etc/sensors/hals.conf"
grep -Fq "missing display policy overlay $T/dessert/display/dessert-latitude7320-rotation-policy.apk" "$T/log"
[ ! -e "$T/root/vendor/overlay/dessert-latitude7320-rotation-policy.apk" ]

setup
FAIL_MOUNT=overlay
export FAIL_MOUNT
if dessert_enable_latitude7320_sensors; then
  echo "FAIL: accepted unavailable vendor overlay" >&2
  exit 1
fi
[ -f "$T/expected-hals.conf" ]
cmp "$T/expected-hals.conf" "$T/root/vendor/etc/sensors/hals.conf"
[ ! -e "$T/root/vendor/lib64/android.hardware.sensors@2.1-trogdor-subhal.so" ]
grep -Fq 'sensor overlay command failed (rc=1): mount -t overlay' "$T/log"
grep -Fq 'simulated overlay failure' "$T/log"
grep -Fq "umount $T/sensor-overlay" "$T/mounts"
unset FAIL_MOUNT
if dessert_enable_latitude7320_sensors; then
  echo "FAIL: retried failed overlay during the same boot" >&2
  exit 1
fi

setup
FAIL_MOUNT=bind
export FAIL_MOUNT
if dessert_enable_latitude7320_sensors; then
  echo "FAIL: accepted failed vendor bind" >&2
  exit 1
fi
grep -Fq "umount $T/sensor-overlay/merged" "$T/mounts"
grep -Fq "umount $T/sensor-overlay" "$T/mounts"
cmp "$T/expected-hals.conf" "$T/root/vendor/etc/sensors/hals.conf"

# Any tablet/convertible/detachable with a HID sensor hub (chassis_type 30-32), not only the 7320 / Surface Pro 8.
generic() {
  setup
  printf '%s\n' "$1" > "$T/sys/class/dmi/id/sys_vendor"
  printf '%s\n' "$2" > "$T/sys/class/dmi/id/product_name"
  printf 'X\n' > "$T/sys/class/dmi/id/board_name"
  printf '%s\n' "$3" > "$T/sys/class/dmi/id/chassis_type"
  case "$4" in
    iio) mkdir -p "$T/sys/bus/iio/devices/iio:device0"; printf 'accel_3d\n' > "$T/sys/bus/iio/devices/iio:device0/name" ;;
    iio3) for _i in 0:accel_3d 1:gyro_3d 2:als 3:gyro_3d 4:magn_3d; do mkdir -p "$T/sys/bus/iio/devices/iio:device${_i%%:*}"
            printf '%s\n' "${_i#*:}" > "$T/sys/bus/iio/devices/iio:device${_i%%:*}/name"; done ;;
    ish) mkdir -p "$T/sys/bus/pci/drivers/intel_ish_ipc/0000:00:12.0" ;;
  esac
}
generic "LENOVO" "82N6" 31 iio3
dessert_enable_latitude7320_sensors
[ "$DESSERT_SENSOR_HAL_SELECTED" = 1 ] || { cat "$T/log"; echo "FAIL: convertible with accel_3d not selected"; exit 1; }
grep -Fq 'chassis_type 31 with a HID accelerometer' "$T/log"
F=$T/root/vendor/etc/permissions/dessert-sensors.xml
grep -Fq '<feature name="android.hardware.sensor.accelerometer" />' "$F"
grep -Fq '<feature name="android.hardware.sensor.gyroscope" />' "$F"
grep -Fq '<feature name="android.hardware.sensor.light" />' "$F"
grep -Fq '<feature name="android.hardware.sensor.compass" />' "$F" || { cat "$F"; echo "FAIL: compass feature not declared for magn_3d"; exit 1; }
[ "$(grep -c '<feature ' "$F")" = 4 ]
SENSOR_FEATURES=0
dessert_sensor_features "$T/root/vendor" "$T/sys"
[ ! -e "$F" ] && grep -Fq 'sensor features not declared (SENSOR_FEATURES=0)' "$T/log"
unset SENSOR_FEATURES
[ ! -e "$T/root/vendor/etc/sensors/dessert-accel-axes" ]
generic "Dell Inc." "XPS 13 9365" 31 ish
SENSOR_AXES=y,-x,-z
dessert_enable_latitude7320_sensors
[ "$DESSERT_SENSOR_HAL_SELECTED" = 1 ]
[ "$(cat "$T/root/vendor/etc/sensors/dessert-accel-axes")" = "y,-x,-z" ]
SENSOR_AXES='y;reboot'
dessert_sensor_axes "$T/root/vendor"
grep -Fq 'SENSOR_AXES=y;reboot ignored' "$T/log"
[ "$(cat "$T/root/vendor/etc/sensors/dessert-accel-axes")" = "y,-x,-z" ]
unset SENSOR_AXES
generic "HP" "HP Laptop" 10 iio
dessert_enable_latitude7320_sensors
[ "$DESSERT_SENSOR_HAL_SELECTED" = 0 ]
grep -Fq 'not a tablet/convertible (chassis_type 10)' "$T/log"
! grep -Fq 'trogdor-subhal.so' "$T/root/vendor/etc/sensors/hals.conf"
generic "LENOVO" "Yoga" 31 none
dessert_enable_latitude7320_sensors
[ "$DESSERT_SENSOR_HAL_SELECTED" = 0 ]
grep -Fq 'chassis_type 31 without a HID sensor hub' "$T/log"
generic "Dell Inc." "Latitude 5290 2-in-1" 32 iio
dessert_enable_latitude7320_sensors
[ "$DESSERT_SENSOR_HAL_SELECTED" = 0 ]
grep -Fq 'dessert-autorotate' "$T/log"

echo "SENSOR_HAL_ENABLE_TEST_PASS"
