#!/bin/sh

# Which laptops get the HID sensor HAL and the auto-rotation overlay (sets DESSERT_SENSOR_HAL_REASON). The Latitude 7320
# Detachable and Surface Pro 8 by DMI; every other tablet, convertible or detachable (DMI chassis_type 30/31/32) when a
# HID sensor hub is there (an accel_3d IIO device, a bound hid-sensor-hub, or Intel's ISH). Not the Latitude 5290 2-in-1:
# device/dessert-autorotate rotates it. Generic machines take the 7320's HID axis map; SENSOR_AXES in dessert.cfg overrides it.
dessert_sensor_hal_device() {
  _shd_sys=${1:-/sys}
  _shd_vend=$(cat "$_shd_sys/class/dmi/id/sys_vendor" 2>/dev/null)
  _shd_prod=$(cat "$_shd_sys/class/dmi/id/product_name" 2>/dev/null)
  _shd_board=$(cat "$_shd_sys/class/dmi/id/board_name" 2>/dev/null)
  _shd_chassis=$(cat "$_shd_sys/class/dmi/id/chassis_type" 2>/dev/null)
  if [ "$_shd_vend" = "Dell Inc." ] && [ "$_shd_prod" = "Latitude 7320 Detachable" ] && [ "$_shd_board" = "0TNW0H" ]; then
    DESSERT_SENSOR_HAL_REASON="Latitude 7320 Detachable"; return 0
  fi
  if [ "$_shd_vend" = "Microsoft Corporation" ] && [ "$_shd_prod" = "Surface Pro 8" ]; then
    DESSERT_SENSOR_HAL_REASON="Surface Pro 8"; return 0
  fi
  DESSERT_SENSOR_HAL_REASON="not a tablet/convertible (chassis_type ${_shd_chassis:-unknown})"
  case "$_shd_chassis" in 30|31|32) ;; *) return 1 ;; esac
  if [ "$_shd_vend" = "Dell Inc." ] && [ "$_shd_prod" = "Latitude 5290 2-in-1" ]; then
    DESSERT_SENSOR_HAL_REASON="Latitude 5290 2-in-1 (device/dessert-autorotate)"; return 1
  fi
  for _shd_n in "$_shd_sys"/bus/iio/devices/*/name; do
    [ "$(cat "$_shd_n" 2>/dev/null)" = accel_3d ] || continue
    DESSERT_SENSOR_HAL_REASON="chassis_type $_shd_chassis with a HID accelerometer"; return 0
  done
  for _shd_d in "$_shd_sys"/bus/hid/drivers/hid-sensor-hub/*:* "$_shd_sys"/bus/pci/drivers/intel_ish_ipc/0000:*; do
    [ -e "$_shd_d" ] || continue
    DESSERT_SENSOR_HAL_REASON="chassis_type $_shd_chassis with a HID sensor hub"; return 0
  done
  DESSERT_SENSOR_HAL_REASON="chassis_type $_shd_chassis without a HID sensor hub"
  return 1
}

# A Chromebook convertible whose ChromeOS EC reports its own motion sensors (cros-ec-* IIO devices: IIO_CROS_EC_SENSORS*, kernel
# #89). Google's stock Desktop IIO sub-HAL reads them; only the auto-rotation overlay and the sensor features are missing. A lid
# angle sensor, or accelerometers in both halves, mean a convertible; a clamshell with a single lid accelerometer is left alone.
# Sets DESSERT_CROS_EC_REASON. $1 = sysfs.
dessert_cros_ec_convertible() {
  _cec_acc=0; _cec_lid=0
  for _cec_n in "${1:-/sys}"/bus/iio/devices/*/name; do
    case "$(cat "$_cec_n" 2>/dev/null)" in
      cros-ec-accel) _cec_acc=$((_cec_acc + 1));;
      cros-ec-lid-angle) _cec_lid=1;;
    esac
  done
  if [ $_cec_lid = 1 ]; then DESSERT_CROS_EC_REASON="ChromeOS EC lid angle sensor, $_cec_acc accelerometer(s)"; return 0; fi
  if [ $_cec_acc -ge 2 ]; then DESSERT_CROS_EC_REASON="ChromeOS EC accelerometers in base and lid"; return 0; fi
  if [ $_cec_acc = 1 ]; then DESSERT_CROS_EC_REASON="one ChromeOS EC accelerometer (clamshell)"; else DESSERT_CROS_EC_REASON=; fi
  return 1
}

# $1 = cros: only the writable vendor overlay (for the rotation RRO), without the HID sensor HAL's own conditions.
dessert_prepare_sensor_vendor_overlay() {
  _sensor_root=${NEWROOT:-/new}
  _sensor_sysfs=${SYSFS:-/sys}
  _sensor_vendor=$_sensor_root/vendor
  _sensor_hal_name=android.hardware.sensors@2.1-trogdor-subhal.so
  _sensor_source=$G/sensors/$_sensor_hal_name
  _sensor_hals=$_sensor_vendor/etc/sensors/hals.conf
  # /dev is tmpfs already, and stage0 moves it into the new root before switch_root.
  _sensor_tmp=${SENSOR_HAL_TMP:-/dev/.dessert-sensor-hal}

  dessert_sensor_hal_device "$_sensor_sysfs" && _s_match=1 || _s_match=0
  if [ "${1:-}" = cros ]; then
    [ -d "$_sensor_vendor/etc" ] || return 1
  elif [ "${SENSOR_HAL:-0}" != 1 ] ||
     [ "$_s_match" != 1 ] ||
     [ ! -s "$_sensor_source" ] || [ ! -d "$_sensor_vendor/lib64" ] ||
     [ ! -f "$_sensor_hals" ] ||
     ! grep -Fq '/vendor/lib64/android.hardware.sensors@2.1-Desktop-IIO-Subhal.so' "$_sensor_hals"; then
    return 0
  fi

  if [ "${DESSERT_SENSOR_OVERLAY_FAILED:-0}" = 1 ]; then
    log "hook: experimental Latitude 7320 Sensors HAL not selected (earlier overlay preparation failed)"
    return 1
  fi
  [ -f "$_sensor_tmp/ready" ] && return 0
  _sensor_storage_mounted=0
  _sensor_overlay_mounted=0
  if dessert_sensor_overlay_command mkdir -p "$_sensor_tmp" &&
     dessert_sensor_overlay_command mount -t tmpfs -o size=16m,mode=0755 tmpfs "$_sensor_tmp"; then
    _sensor_storage_mounted=1
    if dessert_sensor_overlay_command mkdir -p "$_sensor_tmp/upper" "$_sensor_tmp/work" "$_sensor_tmp/merged" &&
       dessert_sensor_overlay_command mount -t overlay overlay \
         -o "lowerdir=$_sensor_vendor,upperdir=$_sensor_tmp/upper,workdir=$_sensor_tmp/work" \
         "$_sensor_tmp/merged"; then
      _sensor_overlay_mounted=1
      if dessert_sensor_overlay_command touch "$_sensor_tmp/ready" &&
         dessert_sensor_overlay_command mount --bind "$_sensor_tmp/merged" "$_sensor_vendor"; then
        log "hook: experimental Latitude 7320 Sensors HAL vendor overlay prepared at $_sensor_tmp"
        return 0
      fi
    fi
  fi
  DESSERT_SENSOR_OVERLAY_FAILED=1
  [ "$_sensor_overlay_mounted" = 0 ] || dessert_sensor_overlay_command umount "$_sensor_tmp/merged" || :
  [ "$_sensor_storage_mounted" = 0 ] || dessert_sensor_overlay_command umount "$_sensor_tmp" || :
  log "hook: experimental Latitude 7320 Sensors HAL not selected (overlay preparation failed)"
  return 1
}

dessert_sensor_overlay_command() {
  if _sensor_error=$("$@" 2>&1); then
    return 0
  else
    _sensor_rc=$?
    log "hook: sensor overlay command failed (rc=$_sensor_rc): $*; $_sensor_error"
    return "$_sensor_rc"
  fi
}
