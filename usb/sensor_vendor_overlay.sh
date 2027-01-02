#!/bin/sh

# --- How is the accelerometer turned against the screen? ---
# Linux keeps that as a matrix: ours to read from systemd's list of computers (installer/hwdb/60-sensor.hwdb), else from the kernel,
# which asks the BIOS. With it upright means -1 g on y and right side up -1 g on x; what z means differs from entry to entry, so only
# the first two rows are used and z follows from the chip being an ordinary right-handed one.

# One row, "0, -1, 0", with the sign turned for Android: prints "y" here, "-y" for "0, 1, 0", nothing if it is no plain axis.
dessert_motion_row() {
  _mr_out=; _mr_axis=x
  for _mr_v in $(echo "$1" | tr ',' ' '); do
    case "$_mr_v" in
      0|-0|0.0*) ;;
      1|1.0*) _mr_out=$_mr_out-$_mr_axis ;;
      -1|-1.0*) _mr_out=$_mr_out$_mr_axis ;;
      *) return 1 ;;
    esac
    case $_mr_axis in x) _mr_axis=y ;; y) _mr_axis=z ;; z) _mr_axis=end ;; *) return 1 ;; esac
  done
  case "$_mr_out" in x|y|z|-x|-y|-z) [ $_mr_axis = end ] && echo "$_mr_out" ;; *) return 1 ;; esac
}
# $1 = matrix, $2 = hid (a sensor hub counts every direction the other way round) or chip. Prints SENSOR_AXES text: "-x,-y,z".
dessert_motion_axes() {
  _ma_x=$(dessert_motion_row "${1%%;*}") || return 1
  _ma_y=${1#*;}; _ma_y=$(dessert_motion_row "${_ma_y%%;*}") || return 1
  case "${_ma_x#-}${_ma_y#-}" in xy) _ma_z=z ;; yz) _ma_z=x ;; zx) _ma_z=y ;; yx) _ma_z=-z ;; zy) _ma_z=-x ;; xz) _ma_z=-y ;; *) return 1 ;; esac
  for _ma_s in "$_ma_x" "$_ma_y" "$2"; do
    case "$_ma_s" in -*|hid) case "$_ma_z" in -*) _ma_z=${_ma_z#-} ;; *) _ma_z=-$_ma_z ;; esac ;; esac
  done
  echo "$_ma_x,$_ma_y,$_ma_z"
}
# The list's answer for the IIO device $1 (its folder): sets _ml_matrix and _ml_place (display, base). $2 = sysfs.
dessert_motion_list() {
  _ml_matrix=; _ml_place=; _ml_hit=0; _ml_in=match
  _ml_file=${G:-}/installer/hwdb/60-sensor.hwdb
  _ml_key=$(cat "$1/../modalias" 2>/dev/null) && [ -n "$_ml_key" ] && [ -f "$_ml_file" ] || return 1
  _ml_key=modalias:$_ml_key:$(cat "${2:-/sys}/class/dmi/id/modalias" 2>/dev/null)
  _ml_label=$(cat "$1/label" 2>/dev/null)
  while IFS= read -r _ml_line; do
    case "$_ml_line" in
      '#'*) continue ;;
      sensor:*)
        [ $_ml_in = match ] || { _ml_hit=0; _ml_in=match; }
        _ml_line=${_ml_line%%#*}; _ml_line=${_ml_line%"${_ml_line##*[! 	]}"}
        case "sensor:$_ml_key" in $_ml_line) _ml_hit=1 ;; esac
        [ -z "$_ml_label" ] || case "sensor:$_ml_label:$_ml_key" in $_ml_line) _ml_hit=1 ;; esac ;;
      ' ACCEL_'*)
        _ml_in=values
        [ $_ml_hit = 0 ] || case "$_ml_line" in
          ' ACCEL_MOUNT_MATRIX='*) _ml_matrix=${_ml_line#*=} ;;
          ' ACCEL_LOCATION='*) _ml_place=${_ml_line#*=} ;;
        esac ;;
    esac
  done < "$_ml_file"
  [ -n "$_ml_matrix$_ml_place" ]
}
# The accelerometer that belongs to the screen, $1 = sysfs. Sets DESSERT_MOTION_DEVICE (iio:deviceN), _KIND (hid or chip), _AXES (empty:
# not known), _GYRO (1: a chip with a gyroscope) and _WHY. A sensor hub comes first. ChromeOS EC sensors are Google's driver's business.
dessert_motion_find() {
  DESSERT_MOTION_DEVICE=; DESSERT_MOTION_KIND=; DESSERT_MOTION_AXES=; DESSERT_MOTION_GYRO=0; DESSERT_MOTION_WHY=
  for _mf_kind in hid chip; do
    for _mf_d in "${1:-/sys}"/bus/iio/devices/iio:device?  "${1:-/sys}"/bus/iio/devices/iio:device??; do
      _mf_name=$(cat "$_mf_d/name" 2>/dev/null) || continue
      case "$_mf_kind $_mf_name" in
        "hid accel_3d") ;;
        hid*|*" accel_3d"|*" gyro_3d"|*" magn_3d"|*" cros-ec"*) continue ;;
        *) [ -e "$_mf_d/in_accel_x_raw" ] || continue ;;
      esac
      _mf_list=0; if dessert_motion_list "$_mf_d" "${1:-/sys}"; then _mf_list=1; fi
      [ "$_ml_place" != base ] && [ "$(cat "$_mf_d/label" 2>/dev/null)" != accel-base ] || continue
      _mf_axes=
      if [ -n "$_ml_matrix" ]; then
        _mf_axes=$(dessert_motion_axes "$_ml_matrix" $_mf_kind) || _mf_axes=
        _mf_why="the list of computers"
      elif [ $_mf_kind = chip ]; then
        for _mf_f in in_accel_mount_matrix in_mount_matrix mount_matrix; do
          _mf_m=$(cat "$_mf_d/$_mf_f" 2>/dev/null) || continue
          case "$_mf_m" in '1, 0, 0; 0, 1, 0; 0, 0, 1') break ;; esac     # what the kernel says when the BIOS says nothing
          _mf_axes=$(dessert_motion_axes "$_mf_m" chip) || _mf_axes=
          _mf_why="the BIOS"; break
        done
      fi
      DESSERT_MOTION_DEVICE=${_mf_d##*/}; DESSERT_MOTION_KIND=$_mf_kind; DESSERT_MOTION_AXES=$_mf_axes
      [ -z "$_mf_axes" ] || DESSERT_MOTION_WHY=$_mf_why
      [ $_mf_kind = hid ] || for _mf_g in "$_mf_d" "$_mf_d"/../iio:device*; do
        if [ -e "$_mf_g/in_anglvel_x_raw" ]; then DESSERT_MOTION_GYRO=1; fi
      done
      return 0
    done
  done
  return 1
}

# Which laptops get the HID sensor HAL and the auto-rotation overlay (sets DESSERT_SENSOR_HAL_REASON). The Latitude 7320
# Detachable and Surface Pro 8 by DMI; every other tablet, convertible or detachable (DMI chassis_type 30/31/32) when a
# HID sensor hub is there (an accel_3d IIO device, a bound hid-sensor-hub, or Intel's ISH). Not the Latitude 5290 2-in-1:
# device/dessert-autorotate rotates it. Generic machines take the 7320's HID axis map; SENSOR_AXES in dessert.cfg overrides it.
# Also an accelerometer chip without a hub (kernel #142): on a tablet or convertible always, on any other chassis (handhelds say
# "laptop" or "other") only when somebody knows which way it is turned, or the picture would turn wrong on a computer that stands still.
dessert_sensor_hal_device() {
  _shd_sys=${1:-/sys}
  _shd_vend=$(cat "$_shd_sys/class/dmi/id/sys_vendor" 2>/dev/null)
  _shd_prod=$(cat "$_shd_sys/class/dmi/id/product_name" 2>/dev/null)
  _shd_chassis=$(cat "$_shd_sys/class/dmi/id/chassis_type" 2>/dev/null)
  if [ "$_shd_vend" = "Dell Inc." ] && [ "$_shd_prod" = "Latitude 7320 Detachable" ]; then
    DESSERT_SENSOR_HAL_REASON="Latitude 7320 Detachable"; return 0
  fi
  if [ "$_shd_vend" = "Microsoft Corporation" ] && [ "$_shd_prod" = "Surface Pro 8" ]; then
    DESSERT_SENSOR_HAL_REASON="Surface Pro 8"; return 0
  fi
  DESSERT_SENSOR_HAL_REASON="not a tablet/convertible (chassis_type ${_shd_chassis:-unknown})"
  case "$_shd_chassis" in
    30|31|32) ;;
    *) dessert_motion_find "$_shd_sys" && [ -n "$DESSERT_MOTION_AXES" ] || return 1
       DESSERT_SENSOR_HAL_REASON="chassis_type ${_shd_chassis:-unknown}, $DESSERT_MOTION_DEVICE has a known direction"; return 0 ;;
  esac
  if [ "$_shd_vend" = "Dell Inc." ] && [ "$_shd_prod" = "Latitude 5290 2-in-1" ]; then
    DESSERT_SENSOR_HAL_REASON="Latitude 5290 2-in-1 (device/dessert-autorotate)"; return 1
  fi
  for _shd_n in "$_shd_sys"/bus/iio/devices/*/name; do
    [ "$(cat "$_shd_n" 2>/dev/null)" = accel_3d ] || continue
    DESSERT_SENSOR_HAL_REASON="chassis_type $_shd_chassis with a HID accelerometer"; return 0
  done
  # In a Chromebook the Intel sensor chip runs Google's program and its sensors are cros-ec-*: see dessert_cros_ec_convertible.
  if dessert_cros_ish "$_shd_sys"; then
    DESSERT_SENSOR_HAL_REASON="Chromebook, its sensors come through the ChromeOS EC driver"; return 1
  fi
  for _shd_d in "$_shd_sys"/bus/hid/drivers/hid-sensor-hub/*:* "$_shd_sys"/bus/pci/drivers/intel_ish_ipc/0000:*; do
    [ -e "$_shd_d" ] || continue
    DESSERT_SENSOR_HAL_REASON="chassis_type $_shd_chassis with a HID sensor hub"; return 0
  done
  if dessert_motion_find "$_shd_sys"; then
    DESSERT_SENSOR_HAL_REASON="chassis_type $_shd_chassis with the accelerometer $(cat "$_shd_sys/bus/iio/devices/$DESSERT_MOTION_DEVICE/name")"; return 0
  fi
  DESSERT_SENSOR_HAL_REASON="chassis_type $_shd_chassis without a HID sensor hub"
  return 1
}

# Is this a Chromebook with Intel's sensor chip (ISH)? $1 = sysfs.
dessert_cros_ish() {
  case "$(cat "${1:-/sys}/class/dmi/id/sys_vendor" 2>/dev/null)" in GOOGLE|Google) ;; *) return 1 ;; esac
  for _cis_d in "${1:-/sys}"/bus/pci/drivers/intel_ish_ipc/0000:*; do [ -e "$_cis_d" ] && return 0; done
  return 1
}

# That chip gets its program from us (firmware/intel/drallion_ish.bin for the Latitude 7410 Chromebook), starts again with it, and only
# then reports its sensors, each needing one more driver. Waits up to 5 seconds for them; other computers do not wait. $1 = sysfs.
dessert_cros_ish_wait() {
  dessert_cros_ish "$1" || return 0
  for _ciw_n in 1 2 3 4 5 6 7 8 9 10; do
    if dessert_cros_ec_convertible "$1"; then log "hook: the Chromebook's sensors are there (look $_ciw_n)"; return 0; fi
    sleep 0.5
    if command -v dessert_coldplug_pass >/dev/null 2>&1; then dessert_coldplug_pass || :; fi
  done
  log "hook: the Chromebook's sensor chip reports no sensors (see ish-loader in the kernel log)"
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
