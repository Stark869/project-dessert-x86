# Fits Google's system to the computer it runs on. stage0_init.sh sources this last, right before Android starts: Android's files are
# mounted read-only under /new, so a changed file is put over the original with "mount --bind"; nothing of Google's is ever written.
# From there come G (the volume's dessert folder), L and N (this start's logs), DEV, FROM, STICK and log, fail, shell, dmctl.
# Most settings of dessert.cfg are applied here. /tmp is gone once Android runs, but files bound from it stay usable (folders do not).

# /dev/null has to be the device. In kernels up to #46 the first stage redirected to it too early, which left an ordinary file that grew,
# and whose place in it moved: Android 17's second zygote (zygote_next) compares its open files before each new process, and refused.
# No Chrome tab and no web view opened, then everything hung (2026-11-16; found by itakosu55). Repaired here for old kernels: the new one is
# made beside it and moved over, so there is always something there.
dessert_null_device() {
  [ -c /dev/null ] && return
  rm -f /dev/.dessert-null
  mknod -m 666 /dev/.dessert-null c 1 3 && mv -f /dev/.dessert-null /dev/null
  if [ -c /dev/null ]; then log "hook: /dev/null was an ordinary file, now it is the device"; return; fi
  rm -f /dev/.dessert-null
  log "hook: /dev/null is not the device, and making it failed"
}
dessert_null_device

# --- helpers for Google's files ---
# Each says in the log whether it worked, with WHAT; a file that this Google build does not have is no error.
dessert_over() { # OURS GOOGLES WHAT
  [ -e "$2" ] || return 1
  if mount --bind "$1" "$2"; then log "hook: $3"; else log "hook: FAILED: $3 ($2)"; return 1; fi
}
dessert_off() { # INIT_FILE WHAT: a service that init must not start, by an empty file over its .rc
  : > /tmp/empty.rc
  dessert_over /tmp/empty.rc "$1" "$2"
}
dessert_undeclare() { # VINTF_FILE WHAT: an interface nobody should wait for, because its service can never answer here
  echo '<manifest version="9.0" type="device"/>' > /tmp/empty_vintf.xml
  dessert_over /tmp/empty_vintf.xml "$1" "$2"
}
dessert_open_dir() { # DIR [WITHOUT]: makes DIR changeable: an empty one over it, with everything of Google's (but for WITHOUT) back in its place
  _od=/tmp/google$(echo $1 | tr / _); mkdir -p $_od
  mount --bind $1 $_od && mount -t tmpfs -o mode=0755 tmpfs $1 || return 1
  for _oe in $_od/*; do
    _on=$1/${_oe##*/}
    [ "${_oe##*/}" = "${2:-}" ] && continue
    if [ -d $_oe ]; then mkdir $_on; else : > $_on; fi
    mount --bind $_oe $_on || return 1
  done
}
# --- end helpers ---

# --- device name --- (tools/test_device_name.sh runs this part)
# Device name (DEVICE_MODEL in dessert.cfg): "Model" and "Device name" in Settings > About, and the name other devices see.
# auto (the default, also when dessert.cfg has no DEVICE_MODEL line) = this PC's maker and model from the firmware (DMI), e.g.
# "Dell Latitude 7320 Detachable"; empty (DEVICE_MODEL=) = Google's own ("ASUS Googlebook 14"); anything else = that name.
# Resolved here, before dessert.rc is written: its dessert_devname service and the build.prop rewrite use the result.
dessert_dmi() { tr -d '\000\r' < "${DESSERT_DMI_DIR:-/sys/class/dmi/id}/$1" 2>/dev/null | tr '\n\t' '  ' | sed -e 's/  */ /g' -e 's/^ //; s/ $//'; }
dessert_dmi_junk() { case "$1" in ''|None|'Default string'|'System Product Name'|'System Version'|'System manufacturer'|'To be filled by O.E.M.'|O.E.M.|'All Series') return 0;; esac; return 1; }
dessert_name_clean() { # keeps letters, digits, space and ._+-; at most 40 characters, cut at a word
  printf '%s\n' "$1" | tr -c 'A-Za-z0-9 ._+\n-' ' ' | sed -e 's/  */ /g' -e 's/^[^A-Za-z0-9]*//' -e 's/ *$//' \
    | awk '{ if (length($0) > 40) { s = substr($0, 1, 41); if (!sub(/ [^ ]*$/, "", s)) s = substr($0, 1, 40); $0 = s } print }'
}
dessert_device_model() { # prints "Maker Model" from DMI, or nothing
  _vend=$(dessert_dmi sys_vendor); _prod=$(dessert_dmi product_name); _ver=$(dessert_dmi product_version)
  dessert_dmi_junk "$_vend" && _vend=
  case "$_vend" in
    Dell*) _vend=Dell ;;
    LENOVO|Lenovo*) _vend=Lenovo ;;
    HP|Hewlett-Packard*|'HP '*) _vend=HP ;;
    ASUSTeK*|ASUS*) _vend=ASUS ;;
    Acer*) _vend=Acer ;;
    'Microsoft Corporation') _vend=Microsoft ;;
    'Samsung Electronics'*|SAMSUNG*) _vend=Samsung ;;
    'Micro-Star International'*) _vend=MSI ;;
    *) _vend=$(printf '%s\n' "$_vend" | sed -E 's/,? *(Inc\.?|Corporation|Corp\.?|Co\., *Ltd\.?|Ltd\.?|GmbH|LLC)$//') ;;
  esac
  # Lenovo keeps the machine type (e.g. 20XW0026GE) in product_name and the name people know in product_version.
  [ "$_vend" = Lenovo ] && ! dessert_dmi_junk "$_ver" && _prod=$_ver
  dessert_dmi_junk "$_prod" && return 0
  case "$_prod" in "$_vend"*) _m=$_prod ;; *) _m="$_vend $_prod" ;; esac   # "HP EliteBook 840 G7" names its maker already
  # The app's pattern for this field (and dessert.rc's quoting): letters, digits, space and ._+-, at most 40 characters.
  dessert_name_clean "$_m"
}
[ -n "${DEVICE_MODEL+x}" ] || DEVICE_MODEL=auto
if [ "$DEVICE_MODEL" = auto ]; then
  DEVICE_MODEL=$(dessert_device_model)
  log "hook: device name: ${DEVICE_MODEL:-Google's own (the firmware names no model)} (DEVICE_MODEL=auto)"
else
  # A hand-edited dessert.cfg may hold characters dessert.rc cannot quote: keep what the app allows.
  DEVICE_MODEL=$(dessert_name_clean "$DEVICE_MODEL")
  log "hook: device name: ${DEVICE_MODEL:-Google's own (DEVICE_MODEL is empty)}"
fi
# --- end device name ---

# The dessert FAT volume (the stick, or the NVMe install's DESSERTSYS): report the previous shutdown and run a read-only fsck.fat when it was not
# clean (fat-check.txt), and start the watcher that remounts it read-only at init's last shutdown step, so the next boot finds it clean.
# usb/stick_fat.sh; dessert.cfg FAT_FSCK=auto|1|0, FAT_CLEAR_DIRTY=1|0, FAT_REPAIR_LOGS=1|0, FAT_SHUTDOWN_RO=1|0, FAT_SHUTDOWN_SYSRQ=1|0. Reports: fat-check.txt,
# fat-shutdown.txt (armed now; failures appended at shutdown).
if [ -f $G/stick_fat.sh ] && . $G/stick_fat.sh; then
  dessert_fat_boot_check "$DEV" /dessert "$L"
  dessert_fat_start_shutdown_watch "$DEV" /dessert "$L"
else
  log "hook: fat: dessert/stick_fat.sh missing: no FAT check, no read-only remount at shutdown"
fi

# /data checkpoint while a system update is tried (usb/data_checkpoint.sh, dessert.cfg DATA_CHECKPOINT): first settle a checkpoint an earlier
# start left on DESSERT_DATA (undo it after a rollback or a failed try, else keep it), which must come before stage0's fsck of DESSERT_DATA
# (after this hook); then, on a tried start, wrap stage0's /data mount so /data runs on a dm-bow device until sysupdate.sh boot-ok.
if [ "$FROM" = nvme ] && [ -f $G/data_checkpoint.sh ] && . $G/data_checkpoint.sh; then
  dessert_dcp_settle
  dessert_dcp_arm
fi

# Google's libraries with our patches. tools/port_build.py writes patched/MANIFEST, a line for each: kind, path (under /new), checksum of the
# file it was made from, our file (in dessert/). Only that very file is replaced: after an update of Google's a patch is left out, not wrong,
# and the log has the checksum that tools/port_build.sh asks for. "early" ones are needed sooner (early_patch.sh, before the first dmctl),
# those of kind "apex" later (apex_patch.sh).
dessert_bind_patches() {
  if [ ! -f $G/patched/MANIFEST ]; then
    log "hook: PATCH-STATUS patched/MANIFEST missing: Google's libraries stay as they are, on most CPUs very slow (the kernel emulates instructions)"
    return 0
  fi
  _pyes=0 _pno=0
  while read -r _pkind _ptarget _psum _pfile _prest; do
    case $_pkind in early|bind) ;; *) continue ;; esac
    if grep -q " $_ptarget " /proc/mounts; then
      _pyes=$((_pyes+1)); log "hook: $_ptarget already patched (early_patch.sh)"
      continue
    fi
    _pwhy=
    if [ ! -f $_ptarget ]; then _pwhy="not in this Google build"
    elif [ ! -f $G/$_pfile ]; then _pwhy="missing $_pfile"
    else
      _phave=$(sha256sum $_ptarget); _phave=${_phave%% *}
      if [ $_phave != $_psum ]; then _pwhy="original is $_phave, patch was made for $_psum: run tools/port_build.sh"
      elif ! mount --bind $G/$_pfile $_ptarget; then _pwhy="bind mount failed"; fi
    fi
    if [ -n "$_pwhy" ]; then _pno=$((_pno+1)); log "hook: $_ptarget NOT patched ($_pwhy)"
    else _pyes=$((_pyes+1)); log "hook: patched $_ptarget ($_pfile) active"; fi
  done < $G/patched/MANIFEST
  log "hook: PATCH-STATUS $_pyes applied, $_pno not applied"
}

# --- processor check ---
# Google builds everything for processors with AVX2, down to the C library and the program loader. The kernel stands in for newer instructions
# only (kernel/isa_emu_patch), so without AVX2 the very first program dies and the kernel stops with it. Better to say why.
# Without BMI1 or ABM it is worse: their tzcnt and lzcnt run as older instructions with other results, and nothing reports it. Real processors
# with AVX2 have both, a virtual machine's made-up one may not (found by NORD-LABS/gbos-tremont). REQUIRE_AVX=0 in dessert.cfg: no check.
dessert_cpu_check() {
  _cf=" $(grep -m1 '^flags' ${CPUINFO:-/proc/cpuinfo}) "
  _cn=$(sed -n 's/^model name[^:]*: *//p' ${CPUINFO:-/proc/cpuinfo} | head -n 1)
  _cx="Power off, or type exit to try all the same (REQUIRE_AVX=0 in dessert.cfg switches this check off)."
  case $_cf in
    *" avx2 "*) ;;
    *) fail "$_cn has no AVX2, which all of Google's programs need: Intel from the 4th generation Core (Haswell) on, AMD from Ryzen on. No driver can change that. $_cx"
       return ;;
  esac
  for _c in bmi1 abm; do
    case $_cf in *" $_c "*) ;; *) fail "$_cn says it has AVX2 but not $_c: Google's programs would calculate wrong results. In a virtual machine choose a complete processor (QEMU: -cpu host, or Haswell and later). $_cx" ;; esac
  done
}
# --- end processor check ---
[ "${REQUIRE_AVX:-1}" = 0 ] || dessert_cpu_check

# The boot menu's screen reader (Speakup) must not look for a speech device while Android runs: on newer computers that stops the kernel.
[ -e /sys/accessibility/speakup/synth ] && echo none > /sys/accessibility/speakup/synth

# Drivers: once more after stage0, now with time for Wi-Fi, Bluetooth and sound to come up (usb/hwdetect.sh, log hwdetect.txt).
if [ "$HWDETECT" != 0 ] && [ -f $G/hwdetect.sh ] && [ -d $G/modules/lib/modules ]; then
  . $G/hwdetect.sh
  dessert_hwdetect 15
  dessert_volkeys_load
  dessert_lid_guard_load
  dessert_torch_load
  dessert_layoutkey_load
  dessert_wwan_load
else
  log "hook: no hardware detection (HWDETECT=${HWDETECT:-1}, or no dessert/modules): only the drivers inside the kernel"
fi
# Google's memory manager (mmd_setup) gives up without a zram device, even though the swap on it is off here (ZRAM below).
modprobe zram && log "hook: zram loaded" || log "hook: modprobe zram FAILED"
# Firmware that is asked for later is found under Android's name for the volume.
printf %s /postinstall/dessert/firmware > /sys/module/firmware_class/parameters/path

# Optional compressed swap in RAM (zram). Off by default: Google's mmd (which would set up 24 GB zram plus disk writeback) is
# removed below, so zram0 exists but nothing swaps on it. ZRAM in dessert.cfg: 0/empty off, 1 = half the RAM, N% of the RAM
# (1-200), or a size like 4G / 2048M. ZRAM_ALGO: lz4 (default, fastest), zstd (smaller), lzo-rle (kernel default).
# Set up here, before Android starts; swap is kernel-wide, so it stays on after switch_root. No writeback to any disk.
# dessert_zram_bytes CFG MEMTOTAL_KB: prints the zram size in bytes, nothing when off or invalid (exit 1 when invalid).
dessert_zram_bytes() {
  case "$1" in
    ''|0|off|no) return 0;;
    1|on|yes) echo $(( $2 * 1024 / 2 ));;
    *%) _zp=${1%\%}; case "$_zp" in ''|*[!0-9]*) return 1;; esac
        [ "$_zp" -ge 1 ] && [ "$_zp" -le 200 ] || return 1; echo $(( $2 * 1024 * _zp / 100 ));;
    *[Gg]) _zp=${1%?}; case "$_zp" in ''|*[!0-9]*) return 1;; esac; [ "$_zp" -ge 1 ] || return 1; echo $(( _zp * 1073741824 ));;
    *[Mm]) _zp=${1%?}; case "$_zp" in ''|*[!0-9]*) return 1;; esac; [ "$_zp" -ge 64 ] || return 1; echo $(( _zp * 1048576 ));;
    *) return 1;;
  esac
}
dessert_zram_setup() {
  _zb=$(dessert_zram_bytes "$ZRAM" "$(sed -n 's/^MemTotal: *\([0-9]*\) kB/\1/p' /proc/meminfo)") \
    || { log "hook: ZRAM: invalid ZRAM=$ZRAM in dessert.cfg (use 0, 1, 50% or 4G): zram swap off"; return 1; }
  [ -n "$_zb" ] || return 0
  _zs=/sys/block/zram0
  [ -e $_zs/disksize ] || modprobe zram 2>/dev/null
  [ -e $_zs/disksize ] && [ -b /dev/zram0 ] || { log "hook: ZRAM: no zram0 device (zram module missing?): zram swap off"; return 1; }
  _za=${ZRAM_ALGO:-lz4}
  if grep -qw "$_za" $_zs/comp_algorithm 2>/dev/null; then echo "$_za" > $_zs/comp_algorithm 2>/dev/null
  else log "hook: ZRAM: algorithm $_za not offered ($(cat $_zs/comp_algorithm 2>/dev/null)), kernel default kept"; fi
  if echo "$_zb" > $_zs/disksize && mkswap /dev/zram0 >/dev/null 2>&1 && swapon /dev/zram0; then
    log "hook: ZRAM: swap on /dev/zram0, $(( _zb / 1048576 )) MiB, $(sed -n 's/.*\[\(.*\)\].*/\1/p' $_zs/comp_algorithm) (ZRAM=$ZRAM)"
  else
    log "hook: ZRAM: setup FAILED (disksize $_zb, ZRAM=$ZRAM): zram swap off"; return 1
  fi
}
dessert_zram_setup

# The HID-IIO sensor HAL runs as system and writes these attributes when activating or batching.
# The stock ueventd rules cover an unprefixed sampling_frequency, but HID exposes the prefixed names.
dessert_sensor_ueventd() {
  _sensor_ueventd_root=${NEWROOT:-/new}
  _sensor_ueventd_rc=$_sensor_ueventd_root/vendor/etc/ueventd.rc
  _sensor_ueventd_dir=$_sensor_ueventd_root/vendor/etc/ueventd
  _sensor_ueventd_tmp=${UEVENTD_TMP:-/tmp/dessert-sensor-ueventd}
  if [ ! -f "$_sensor_ueventd_rc" ]; then
    log "hook: IIO permissions NOT fixed (missing $_sensor_ueventd_rc)"
    return 1
  fi
  if [ ! -d "$_sensor_ueventd_dir" ] || ! grep -Eq '^[[:space:]]*import[[:space:]]+/vendor/etc/ueventd([[:space:]]|$)' "$_sensor_ueventd_rc"; then
    log "hook: IIO permissions NOT fixed (vendor ueventd directory not imported)"
    return 1
  fi
  if ! mkdir -p "$_sensor_ueventd_tmp" ||
     ! cp -a "$_sensor_ueventd_dir/." "$_sensor_ueventd_tmp/"; then
    log "hook: IIO permissions NOT fixed (cannot stage vendor ueventd directory)"
    return 1
  fi
  if ! printf '%s\n' \
    '/sys/bus/iio/devices/iio:device* in_accel_sampling_frequency 0660 system system' \
    '/sys/bus/iio/devices/iio:device* in_anglvel_sampling_frequency 0660 system system' \
    '/sys/bus/iio/devices/iio:device* in_magn_sampling_frequency 0660 system system' \
    > "$_sensor_ueventd_tmp/ueventd.dessert-sensors.rc"; then
    log "hook: IIO permissions NOT fixed (cannot stage sampling-frequency rules)"
    return 1
  fi
  if ! mount -t tmpfs -o mode=0755,nosuid,nodev tmpfs "$_sensor_ueventd_dir"; then
    log "hook: IIO permissions NOT fixed (cannot mount vendor ueventd overlay)"
    return 1
  fi
  if ! cp -a "$_sensor_ueventd_tmp/." "$_sensor_ueventd_dir/"; then
    log "hook: IIO permissions NOT fixed (cannot populate vendor ueventd overlay)"
    umount "$_sensor_ueventd_dir" || log "hook: ERROR: cannot restore vendor ueventd directory"
    return 1
  fi
  log "hook: IIO accel/gyro sampling-frequency ueventd rules installed"
}

dessert_enable_latitude7320_sensors() {
  DESSERT_SENSOR_HAL_SELECTED=0
  DESSERT_SENSOR_ROTATION_POLICY_SELECTED=0
  _sensor_root=${NEWROOT:-/new}
  _sensor_sysfs=${SYSFS:-/sys}
  _sensor_hal_name=android.hardware.sensors@2.1-trogdor-subhal.so
  _sensor_hal_path=/vendor/lib64/$_sensor_hal_name
  # Signed static RRO (config_supportAutoRotation=true) from usb/display/, built by tools/build_rotation_policy_overlay.sh.
  # A stick's older dessert/sensors/ copy is the unsigned aapt2 build Android never registered and is not used.
  _sensor_policy_name=dessert-latitude7320-rotation-policy.apk
  _sensor_policy_source=$G/display/$_sensor_policy_name
  _sensor_policy_target=$_sensor_root/vendor/overlay/$_sensor_policy_name
  _sensor_vendor=$_sensor_root/vendor
  _sensor_hals=$_sensor_vendor/etc/sensors/hals.conf
  _sensor_source=$G/sensors/$_sensor_hal_name

  if [ "${SENSOR_HAL:-0}" != 1 ]; then
    log "hook: experimental Latitude 7320 Sensors HAL disabled (SENSOR_HAL=0)"
    return 0
  fi
  if [ ! -f "$G/sensor_vendor_overlay.sh" ]; then
    log "hook: experimental Latitude 7320 Sensors HAL unavailable (missing vendor overlay helper)"
    return 0
  fi
  . "$G/sensor_vendor_overlay.sh"
  if ! dessert_sensor_hal_device "$_sensor_sysfs"; then
    log "hook: Sensors HAL not selected ($DESSERT_SENSOR_HAL_REASON)"
    return 0
  fi
  log "hook: Sensors HAL candidate: $DESSERT_SENSOR_HAL_REASON"
  if [ ! -s "$_sensor_source" ]; then
    log "hook: experimental Latitude 7320 Sensors HAL unavailable (missing $_sensor_source)"
    return 0
  fi
  if [ ! -s "$_sensor_policy_source" ]; then
    log "hook: experimental Latitude 7320 Sensors HAL not selected (missing display policy overlay $_sensor_policy_source)"
    return 0
  fi
  if [ ! -d "$_sensor_vendor/lib64" ] || [ ! -f "$_sensor_hals" ] ||
     ! grep -Fq '/vendor/lib64/android.hardware.sensors@2.1-Desktop-IIO-Subhal.so' "$_sensor_hals"; then
    log "hook: experimental Latitude 7320 Sensors HAL not selected (unexpected vendor HAL layout)"
    return 0
  fi
  if grep -Fqx "$_sensor_hal_path" "$_sensor_hals"; then
    if [ -s "$_sensor_vendor/lib64/$_sensor_hal_name" ] && [ -s "$_sensor_policy_target" ]; then
      DESSERT_SENSOR_HAL_SELECTED=1
      DESSERT_SENSOR_ROTATION_POLICY_SELECTED=1
      dessert_sensor_axes "$_sensor_vendor" "$_sensor_sysfs"
      dessert_sensor_features "$_sensor_vendor" "$_sensor_sysfs"
      log "hook: experimental Latitude 7320 Sensors HAL and rotation policy already selected"
      return 0
    fi
    log "hook: experimental Latitude 7320 Sensors HAL config exists without its library or rotation policy"
    return 1
  fi

  if ! dessert_prepare_sensor_vendor_overlay; then
    return 1
  fi
  if ! cp "$_sensor_source" "$_sensor_vendor/lib64/$_sensor_hal_name" ||
     ! chmod 0644 "$_sensor_vendor/lib64/$_sensor_hal_name"; then
    log "hook: experimental Latitude 7320 Sensors HAL not selected (cannot stage library)"
    return 1
  fi
  if ! mkdir -p "$_sensor_vendor/overlay" ||
     ! cp "$_sensor_policy_source" "$_sensor_policy_target" ||
     ! chmod 0644 "$_sensor_policy_target"; then
    rm -f "$_sensor_vendor/lib64/$_sensor_hal_name" "$_sensor_policy_target"
    log "hook: experimental Latitude 7320 Sensors HAL not selected (cannot stage display policy overlay)"
    return 1
  fi
  if [ -n "$(tail -c 1 "$_sensor_hals" 2>/dev/null)" ] &&
     ! printf '\n' >> "$_sensor_hals"; then
    rm -f "$_sensor_vendor/lib64/$_sensor_hal_name" "$_sensor_policy_target"
    log "hook: experimental Latitude 7320 Sensors HAL library staged but not selected (cannot update hals.conf)"
    return 1
  fi
  if ! printf '%s\n' "$_sensor_hal_path" >> "$_sensor_hals"; then
    rm -f "$_sensor_vendor/lib64/$_sensor_hal_name" "$_sensor_policy_target"
    log "hook: experimental Latitude 7320 Sensors HAL library staged but not selected (cannot update hals.conf)"
    return 1
  fi
  DESSERT_SENSOR_HAL_SELECTED=1
  DESSERT_SENSOR_ROTATION_POLICY_SELECTED=1
  dessert_sensor_axes "$_sensor_vendor" "$_sensor_sysfs"
  dessert_sensor_features "$_sensor_vendor" "$_sensor_sysfs"
  log "hook: experimental Latitude 7320 Sensors HAL and auto-rotation resource overlay selected; range and axis mapping remain provisional"
}

# SENSOR_AXES in dessert.cfg (e.g. "y,-x,-z"; default "-x,-y,-z", the Latitude 7320's): Android's X, Y, Z from the HID
# accelerometer's axes, for a convertible whose screen rotates the wrong way. Read by the sensor HAL from the vendor overlay.
# Without it, the direction dessert_motion_find found (sensor_vendor_overlay.sh). For an accelerometer chip without a sensor hub the
# file is dessert-polled-motion and says which one too: "iio:device0 -x,-y,z". The two models proven by hand keep their axes.
# $1 = vendor, $2 = sysfs.
dessert_sensor_axes() {
  _sa_file=$1/etc/sensors/dessert-accel-axes; _sa_axes=; _sa_from=SENSOR_AXES
  rm -f "$1/etc/sensors/dessert-polled-motion" 2>/dev/null
  case "${SENSOR_AXES:-}" in
    *[!xyz,\ +-]*) log "hook: SENSOR_AXES=$SENSOR_AXES ignored (use e.g. y,-x,-z)"; return 0 ;;
    ?*) _sa_axes=$SENSOR_AXES ;;
    *) rm -f "$_sa_file" 2>/dev/null ;;
  esac
  dessert_motion_find "${2:-/sys}" || :
  case "${DESSERT_SENSOR_HAL_REASON:-}" in "Latitude 7320 Detachable"|"Surface Pro 8") DESSERT_MOTION_AXES= ;; esac
  if [ -z "$_sa_axes" ]; then _sa_axes=$DESSERT_MOTION_AXES; _sa_from=$DESSERT_MOTION_WHY; fi
  if [ "$DESSERT_MOTION_KIND" = chip ]; then
    _sa_file=$1/etc/sensors/dessert-polled-motion
    [ -n "$_sa_axes" ] || { _sa_axes=-x,-y,z; _sa_from="the usual mounting (nothing known)"; }
    _sa_text="$DESSERT_MOTION_DEVICE $_sa_axes"
  else
    [ -n "$_sa_axes" ] || return 0
    _sa_text=$_sa_axes
  fi
  if printf '%s\n' "$_sa_text" > "$_sa_file" && chmod 0644 "$_sa_file"; then
    log "hook: accelerometer axes from $_sa_from: $_sa_text"
  else
    log "hook: accelerometer axes NOT applied (cannot write $_sa_file)"
  fi
}
# Google's image declares no sensor features, so PackageManager reports no accelerometer: Settings hides the Auto-rotate
# toggle (RotationPolicy needs android.hardware.sensor.accelerometer and config_supportAutoRotation), Digital Wellbeing
# logs "Device does not support android.hardware.sensor.accelerometer", and Play filters apps that need one. Where the
# sensor HAL is selected, declares the accelerometer (the HAL is only picked for a convertible with a HID sensor hub)
# and the gyroscope, light sensor and compass when their IIO device (gyro_3d, als, magn_3d) is there, in the vendor overlay's
# etc/permissions/dessert-sensors.xml. SENSOR_FEATURES=0 in dessert.cfg leaves them undeclared.
# $1 = vendor (writable overlay), $2 = sysfs.
dessert_sensor_features() {
  _sf_file=$1/etc/permissions/dessert-sensors.xml
  if [ "${SENSOR_FEATURES:-1}" = 0 ]; then
    rm -f "$_sf_file" 2>/dev/null; log "hook: sensor features not declared (SENSOR_FEATURES=0)"; return 0
  fi
  _sf_list=android.hardware.sensor.accelerometer
  [ "${DESSERT_MOTION_GYRO:-0}" = 1 ] && _sf_list="$_sf_list android.hardware.sensor.gyroscope"
  for _sf_n in "${2:-/sys}"/bus/iio/devices/*/name; do
    case "$(cat "$_sf_n" 2>/dev/null)" in
      gyro_3d|cros-ec-gyro) case " $_sf_list " in *" android.hardware.sensor.gyroscope "*) ;; *) _sf_list="$_sf_list android.hardware.sensor.gyroscope" ;; esac ;;
      als) case " $_sf_list " in *" android.hardware.sensor.light "*) ;; *) _sf_list="$_sf_list android.hardware.sensor.light" ;; esac ;;
      magn_3d) case " $_sf_list " in *" android.hardware.sensor.compass "*) ;; *) _sf_list="$_sf_list android.hardware.sensor.compass" ;; esac ;;
    esac
  done
  if { mkdir -p "$1/etc/permissions" &&
       { echo '<?xml version="1.0" encoding="utf-8"?>'; echo '<permissions>'
         for _sf_f in $_sf_list; do echo "    <feature name=\"$_sf_f\" />"; done
         echo '</permissions>'; } > "$_sf_file.part" &&
       chmod 0644 "$_sf_file.part" && mv -f "$_sf_file.part" "$_sf_file"; }; then
    log "hook: sensor features declared ($_sf_list)"
  else
    rm -f "$_sf_file.part"; log "hook: sensor features NOT declared (cannot write $_sf_file)"
  fi
}
dessert_enable_latitude7320_sensors

# Chromebook convertibles (MrChromebox firmware; gbOS86 #168, Galaxy Chromebook 2): the ChromeOS EC's accelerometers, gyro and lid
# angle appear as cros-ec-* IIO devices (kernel #89), which Google's own Desktop IIO sub-HAL already reads. Android still has
# config_supportAutoRotation=false and no sensor features, so this stages the same signed rotation RRO as the HID path and declares
# the features. In laptop position Android keeps the user's rotation; it rotates in tablet mode (TBMC tablet switch). SENSOR_HAL=0
# in dessert.cfg turns it off with the rest of the sensor work.
dessert_enable_cros_ec_rotation() {
  [ "${DESSERT_SENSOR_HAL_SELECTED:-0}" = 1 ] && return 0
  [ "${SENSOR_HAL:-1}" = 0 ] && return 0
  [ -f "$G/sensor_vendor_overlay.sh" ] || return 0
  command -v dessert_cros_ec_convertible >/dev/null 2>&1 || . "$G/sensor_vendor_overlay.sh"
  _cer_sys=${SYSFS:-/sys}
  dessert_cros_ish_wait "$_cer_sys"
  if ! dessert_cros_ec_convertible "$_cer_sys"; then
    [ -n "$DESSERT_CROS_EC_REASON" ] && log "hook: ChromeOS EC auto-rotation not enabled ($DESSERT_CROS_EC_REASON)"
    return 0
  fi
  _cer_vendor=${NEWROOT:-/new}/vendor
  _cer_name=dessert-latitude7320-rotation-policy.apk
  _cer_src=$G/display/$_cer_name
  _cer_dst=$_cer_vendor/overlay/$_cer_name
  if [ ! -s "$_cer_src" ]; then
    log "hook: ChromeOS EC auto-rotation unavailable (missing $_cer_src)"; return 0
  fi
  dessert_prepare_sensor_vendor_overlay cros || { log "hook: ChromeOS EC auto-rotation not enabled (no writable vendor overlay)"; return 1; }
  if mkdir -p "$_cer_vendor/overlay" && cp "$_cer_src" "$_cer_dst" && chmod 0644 "$_cer_dst"; then
    DESSERT_SENSOR_ROTATION_POLICY_SELECTED=1
    dessert_sensor_features "$_cer_vendor" "$_cer_sys"
    log "hook: ChromeOS EC auto-rotation enabled ($DESSERT_CROS_EC_REASON)"
  else
    rm -f "$_cer_dst"; log "hook: ChromeOS EC auto-rotation not enabled (cannot stage $_cer_dst)"; return 1
  fi
}
dessert_enable_cros_ec_rotation

# Adaptive brightness on the Latitude 7320 (needs the sensor HAL above for its "als" light sensor, and its writable
# vendor overlay). framework-res and Google's Lapis vendor overlay set config_automatic_brightness_available=false,
# so Android opened no light sensor (boot-13: mLightSensor=null, every BrightnessEvent lux=-1.0). Adds a signed
# static overlay that sets the flag to true (usb/display/dessert-latitude7320-brightness.apk, tools/build_brightness_overlay.sh)
# and a display config with the lux curve for the built-in panel (display port 0; Google ships ports 1-10 only).
# Google's own display_port_0.xml, should a build add one, is left alone. ADAPTIVE_BRIGHTNESS=0 in dessert.cfg skips both.
# The Settings toggle (screen_brightness_mode) keeps the user's choice; Google's desktop default is on.
dessert_enable_latitude7320_brightness() {
  DESSERT_BRIGHTNESS_SELECTED=0
  _br_vendor=${NEWROOT:-/new}/vendor
  _br_apk=dessert-latitude7320-brightness.apk
  _br_apk_src=$G/display/$_br_apk
  _br_apk_dst=$_br_vendor/overlay/$_br_apk
  _br_ddc_src=$G/display/latitude7320_display_port_0.xml
  _br_ddc_dst=$_br_vendor/etc/displayconfig/display_port_0.xml
  if [ "${ADAPTIVE_BRIGHTNESS:-1}" = 0 ]; then
    log "hook: Latitude 7320 adaptive brightness disabled (ADAPTIVE_BRIGHTNESS=0)"
    return 0
  fi
  [ "${DESSERT_SENSOR_HAL_SELECTED:-0}" = 1 ] || return 0   # no HID sensor HAL: nothing to do
  # Other convertibles get the sensor HAL too: only those whose sensor hub has a light sensor ("als") get the toggle.
  _br_als=0
  for _br_n in ${SYSFS:-/sys}/bus/iio/devices/*/name; do [ "$(cat "$_br_n" 2>/dev/null)" = als ] && { _br_als=1; break; }; done
  if [ $_br_als = 0 ]; then log "hook: adaptive brightness not enabled (no HID light sensor)"; return 0; fi
  if [ ! -s "$_br_apk_src" ] || [ ! -s "$_br_ddc_src" ]; then
    log "hook: Latitude 7320 adaptive brightness unavailable (missing $_br_apk_src or $_br_ddc_src)"
    return 0
  fi
  if ! cmp -s "$_br_apk_src" "$_br_apk_dst" &&
     { ! mkdir -p "$_br_vendor/overlay" || ! cp "$_br_apk_src" "$_br_apk_dst.part" ||
       ! chmod 0644 "$_br_apk_dst.part" || ! mv -f "$_br_apk_dst.part" "$_br_apk_dst"; }; then
    rm -f "$_br_apk_dst.part"
    log "hook: Latitude 7320 adaptive brightness NOT enabled (cannot stage $_br_apk in /vendor/overlay)"
    return 1
  fi
  DESSERT_BRIGHTNESS_SELECTED=1
  if [ -e "$_br_ddc_dst" ] && ! cmp -s "$_br_ddc_src" "$_br_ddc_dst"; then
    log "hook: Latitude 7320 adaptive brightness enabled; Google's own display_port_0.xml kept (its curve applies)"
    return 0
  fi
  if ! cmp -s "$_br_ddc_src" "$_br_ddc_dst" &&
     { ! cp "$_br_ddc_src" "$_br_ddc_dst.part" || ! chmod 0644 "$_br_ddc_dst.part" ||
       ! mv -f "$_br_ddc_dst.part" "$_br_ddc_dst"; }; then
    rm -f "$_br_ddc_dst.part"
    log "hook: Latitude 7320 adaptive brightness enabled with Google's desktop curve (cannot stage display_port_0.xml)"
    return 0
  fi
  log "hook: Latitude 7320 adaptive brightness enabled (overlay $_br_apk, panel curve display_port_0.xml)"
}
dessert_enable_latitude7320_brightness

# Settings > System > Software update > "Project Dessert x86 updates": a static overlay of Google's Settings (usb/display/
# dessert-updater-settings.apk, tools/build_settings_updater_overlay.sh) turns on the "additional system update" entry Settings
# keeps for device makers and points it at the Dessert Toolbox. Only with the updater installed; SETTINGS_UPDATER=0 skips it.
# /vendor/overlay is writable when the Latitude sensor step overlaid /vendor (above); otherwise a tmpfs takes its place with
# Google's overlays bound back in (as /vendor/apex below). Runs after the sensor step: its overlayfs would hide this tmpfs.
dessert_settings_updater_entry() {
  _su_dir=${NEWROOT:-/new}/vendor/overlay
  _su_apk=dessert-updater-settings.apk
  _su_src=$G/display/$_su_apk
  [ "${SETTINGS_UPDATER:-1}" = 0 ] && { log "hook: Settings updater entry disabled (SETTINGS_UPDATER=0)"; return 0; }
  [ -s "$G/dessert86-updater.apk" ] && [ -s "$_su_src" ] || return 0
  cmp -s "$_su_src" "$_su_dir/$_su_apk" && { log "hook: Settings updater entry in place"; return 0; }
  if ! { cp "$_su_src" "$_su_dir/$_su_apk.part" 2>/dev/null && mv -f "$_su_dir/$_su_apk.part" "$_su_dir/$_su_apk"; }; then
    rm -f "$_su_dir/$_su_apk.part" 2>/dev/null
    if ! { mkdir -p /tmp/vovl && mount --bind "$_su_dir" /tmp/vovl && mount -t tmpfs -o mode=0755 tmpfs "$_su_dir"; }; then
      log "hook: Settings updater entry NOT added (cannot make /vendor/overlay writable)"; return 1
    fi
    for _su_f in /tmp/vovl/*; do
      [ -f "$_su_f" ] || continue
      touch "$_su_dir/${_su_f##*/}" && mount --bind "$_su_f" "$_su_dir/${_su_f##*/}" \
        || log "hook: Settings updater entry: could not keep Google's overlay ${_su_f##*/}"
    done
    cp "$_su_src" "$_su_dir/$_su_apk" || { log "hook: Settings updater entry NOT added (copy failed)"; return 1; }
  fi
  chmod 0644 "$_su_dir/$_su_apk"
  log "hook: Settings updater entry added (Settings > System > Software update > Project Dessert x86 updates; $_su_apk in /vendor/overlay)"
}
dessert_settings_updater_entry

# Lock-screen clock faces: Google's SystemUI loads a plugin on a user build only when its package is in
# config_pluginAllowlist, and Google's build lists only com.android.systemui, so every clock face the picker offers
# (/system_ext/priv-app/SystemUIClocks-*) was refused ("Plugin cannot be loaded in production", boot 68) and the lock
# screen kept the default clock. A static overlay of SystemUI (usb/display/dessert-systemui-clocks.apk,
# tools/build_systemui_clocks_overlay.sh) adds the 7 clock packages. LOCKSCREEN_CLOCKS=0 skips it. Same /vendor/overlay
# staging as dessert_settings_updater_entry, after it: that step may already have made the folder a writable tmpfs.
dessert_systemui_clocks_overlay() {
  _sc_dir=${NEWROOT:-/new}/vendor/overlay
  _sc_apk=dessert-systemui-clocks.apk
  _sc_src=$G/display/$_sc_apk
  [ "${LOCKSCREEN_CLOCKS:-1}" = 0 ] && { log "hook: lock-screen clock faces left to Google (LOCKSCREEN_CLOCKS=0)"; return 0; }
  [ -s "$_sc_src" ] || return 0
  cmp -s "$_sc_src" "$_sc_dir/$_sc_apk" && { log "hook: lock-screen clock overlay in place"; return 0; }
  if ! { cp "$_sc_src" "$_sc_dir/$_sc_apk.part" 2>/dev/null && mv -f "$_sc_dir/$_sc_apk.part" "$_sc_dir/$_sc_apk"; }; then
    rm -f "$_sc_dir/$_sc_apk.part" 2>/dev/null
    if ! { mkdir -p /tmp/vovl && mount --bind "$_sc_dir" /tmp/vovl && mount -t tmpfs -o mode=0755 tmpfs "$_sc_dir"; }; then
      log "hook: lock-screen clock faces NOT allowed (cannot make /vendor/overlay writable)"; return 1
    fi
    for _sc_f in /tmp/vovl/*; do
      [ -f "$_sc_f" ] || continue
      touch "$_sc_dir/${_sc_f##*/}" && mount --bind "$_sc_f" "$_sc_dir/${_sc_f##*/}" \
        || log "hook: lock-screen clock overlay: could not keep the overlay ${_sc_f##*/}"
    done
    cp "$_sc_src" "$_sc_dir/$_sc_apk" || { log "hook: lock-screen clock faces NOT allowed (copy failed)"; return 1; }
  fi
  chmod 0644 "$_sc_dir/$_sc_apk"
  log "hook: lock-screen clock faces allowed ($_sc_apk in /vendor/overlay)"
}
dessert_systemui_clocks_overlay

# Brightness floor (every panel): Google's desktop overlay lets the slider go down to 1 of 255, and its lights HAL writes
# brightness * max_brightness / 255 to the backlight, so the slider's bottom is 0 (panel off, gbOS86 issue 148) wherever
# max_brightness is under 255, and a near-black 0.4% elsewhere. A static overlay of framework-res (usb/display/
# dessert-brightness-floor.apk, tools/build_brightness_floor_overlay.sh) sets config_screenBrightnessSettingMinimumFloat=0.02
# (2.4% of max): Android prefers the float to Google's integer, so it wins over the product overlay. Screen-off still writes 0.
# BRIGHTNESS_FLOOR=0 skips it. Same /vendor/overlay staging as the steps above.
dessert_brightness_floor_overlay() {
  _bf_dir=${NEWROOT:-/new}/vendor/overlay
  _bf_apk=dessert-brightness-floor.apk
  _bf_src=$G/display/$_bf_apk
  [ "${BRIGHTNESS_FLOOR:-1}" = 0 ] && { log "hook: brightness floor left to Google (BRIGHTNESS_FLOOR=0)"; return 0; }
  [ -s "$_bf_src" ] || return 0
  cmp -s "$_bf_src" "$_bf_dir/$_bf_apk" && { log "hook: brightness floor overlay in place"; return 0; }
  if ! { cp "$_bf_src" "$_bf_dir/$_bf_apk.part" 2>/dev/null && mv -f "$_bf_dir/$_bf_apk.part" "$_bf_dir/$_bf_apk"; }; then
    rm -f "$_bf_dir/$_bf_apk.part" 2>/dev/null
    if ! { mkdir -p /tmp/vovl && mount --bind "$_bf_dir" /tmp/vovl && mount -t tmpfs -o mode=0755 tmpfs "$_bf_dir"; }; then
      log "hook: brightness floor NOT set (cannot make /vendor/overlay writable)"; return 1
    fi
    for _bf_f in /tmp/vovl/*; do
      [ -f "$_bf_f" ] || continue
      touch "$_bf_dir/${_bf_f##*/}" && mount --bind "$_bf_f" "$_bf_dir/${_bf_f##*/}" \
        || log "hook: brightness floor overlay: could not keep the overlay ${_bf_f##*/}"
    done
    cp "$_bf_src" "$_bf_dir/$_bf_apk" || { log "hook: brightness floor NOT set (copy failed)"; return 1; }
  fi
  chmod 0644 "$_bf_dir/$_bf_apk"
  log "hook: brightness floor set: slider minimum 2.4% of max_brightness ($_bf_apk in /vendor/overlay)"
}
dessert_brightness_floor_overlay

# Monitor sound (MONITOR_SOUND=1, off by default; sezo33's wish): a monitor or dock with sound (HDMI, DisplayPort) becomes the output when it
# is connected, and the speakers take over again when it is gone. Google's framework-res has config_deprioritizeHdmiAudioDefault=true:
# AudioService then gives HDMI the role "disabled" for media until somebody picks it by hand ("Strategy(1001) Device Role(2)" in audio.txt).
# USB sound devices switch by themselves already (Google's DesktopAudioVolumeService). Off by default because many monitors say they have
# sound and have no speakers. The overlay is built by tools/build_monitor_sound_overlay.sh. Same /vendor/overlay staging as the steps above.
dessert_monitor_sound_overlay() {
  _ms_dir=${NEWROOT:-/new}/vendor/overlay
  _ms_apk=dessert-monitor-sound.apk
  _ms_src=$G/display/$_ms_apk
  [ "${MONITOR_SOUND:-0}" = 1 ] || return 0
  [ -s "$_ms_src" ] || { log "hook: monitor sound NOT automatic ($_ms_apk is missing)"; return 1; }
  if ! { cp "$_ms_src" "$_ms_dir/$_ms_apk.part" 2>/dev/null && mv -f "$_ms_dir/$_ms_apk.part" "$_ms_dir/$_ms_apk"; }; then
    rm -f "$_ms_dir/$_ms_apk.part" 2>/dev/null
    if ! { mkdir -p /tmp/vovl && mount --bind "$_ms_dir" /tmp/vovl && mount -t tmpfs -o mode=0755 tmpfs "$_ms_dir"; }; then
      log "hook: monitor sound NOT automatic (cannot make /vendor/overlay writable)"; return 1
    fi
    for _ms_f in /tmp/vovl/*; do
      [ -f "$_ms_f" ] || continue
      touch "$_ms_dir/${_ms_f##*/}" && mount --bind "$_ms_f" "$_ms_dir/${_ms_f##*/}" \
        || log "hook: monitor sound overlay: could not keep the overlay ${_ms_f##*/}"
    done
    cp "$_ms_src" "$_ms_dir/$_ms_apk" || { log "hook: monitor sound NOT automatic (copy failed)"; return 1; }
  fi
  chmod 0644 "$_ms_dir/$_ms_apk"
  log "hook: monitor sound: a connected monitor with sound becomes the output ($_ms_apk in /vendor/overlay)"
}
dessert_monitor_sound_overlay

# Private Space and app cloning (tested by tools/test_user_types_overlay.sh): Google's desktop overlay
# (/product/overlay/FrameworkDesktopOverlay.apk, priority 200) sets config_user_types with the private and clone profile types
# enabled="0" ("Private Space not allowed for user UserHandle{10}"). usb/display/dessert-user-types.apk (framework-overlay/
# user-types, tools/build_user_types_overlay.sh) is the same file with both enabled. It must sit in /product/overlay with a
# higher priority (201): product overlays win over vendor ones. /product is read-only, so a tmpfs takes /product/overlay's
# place with Google's files and folders bound back in. Zygote reads static framework overlays at start, after this.
# USER_PROFILES=0 in dessert.cfg = Google's setting (both off).
dessert_user_types_overlay() {
  _ut_dir=${NEWROOT:-/new}/product/overlay
  _ut_apk=dessert-user-types.apk
  _ut_src=$G/display/$_ut_apk
  _ut_keep=${DESSERT_UT_KEEP:-/tmp/povl}
  [ "${USER_PROFILES:-1}" = 0 ] && { log "hook: Private Space and app cloning left off (USER_PROFILES=0)"; return 0; }
  [ -s "$_ut_src" ] && [ -d "$_ut_dir" ] || return 0
  cmp -s "$_ut_src" "$_ut_dir/$_ut_apk" && { log "hook: Private Space and app cloning overlay in place"; return 0; }
  if ! { cp "$_ut_src" "$_ut_dir/$_ut_apk.part" 2>/dev/null && mv -f "$_ut_dir/$_ut_apk.part" "$_ut_dir/$_ut_apk"; }; then
    rm -f "$_ut_dir/$_ut_apk.part" 2>/dev/null
    if ! { mkdir -p "$_ut_keep" && mount --bind "$_ut_dir" "$_ut_keep" && mount -t tmpfs -o mode=0755 tmpfs "$_ut_dir"; }; then
      log "hook: Private Space and app cloning NOT enabled (cannot make /product/overlay writable)"; return 1
    fi
    _ut_lost=0
    for _ut_f in "$_ut_keep"/*; do
      [ -e "$_ut_f" ] || continue
      if [ -d "$_ut_f" ]; then
        mkdir "$_ut_dir/${_ut_f##*/}" && mount --bind "$_ut_f" "$_ut_dir/${_ut_f##*/}" || _ut_lost=$((_ut_lost + 1))
      else
        touch "$_ut_dir/${_ut_f##*/}" && mount --bind "$_ut_f" "$_ut_dir/${_ut_f##*/}" || _ut_lost=$((_ut_lost + 1))
      fi
    done
    if [ "$_ut_lost" != 0 ]; then
      # Google's own overlays must all be there (FrameworkDesktopOverlay holds the whole desktop configuration): undo.
      umount -l "$_ut_dir" 2>/dev/null
      log "hook: Private Space and app cloning NOT enabled ($_ut_lost of Google's product overlays could not be kept; /product/overlay restored)"
      return 1
    fi
    cp "$_ut_src" "$_ut_dir/$_ut_apk" || { umount -l "$_ut_dir" 2>/dev/null; log "hook: Private Space and app cloning NOT enabled (copy failed)"; return 1; }
  fi
  chmod 0644 "$_ut_dir/$_ut_apk"
  log "hook: Private Space and app cloning enabled ($_ut_apk in /product/overlay, priority 201 over Google's 200)"
}
dessert_user_types_overlay

# Which input devices Android leaves alone: a changed copy of Google's /vendor/etc/excluded-input-devices.xml (InputManagerService reads it
# at start), bind-mounted from /dev (initramfs /tmp is gone after switch_root).
#   out: "Power Button". Google's laptops have their button on another chip; here it is the ACPI button. Android never saw a press of it, nor the
#        KEY_WAKEUP it sends after a sleep, so the laptop woke up and went back to sleep with the screen off (Latitude 5420, report 3cda8f87).
#        Laptops with an Intel HID power button send a press only there, never on both (keys.txt of the 5420, the 7320 and an HP Elite x2).
#   in:  IGNORE_INPUT_DEVICES="name, name" of dessert.cfg, exact names from /proc/bus/input/devices. A wireless mouse's receiver often has a
#        full keyboard interface ("2.4G Receiver" 3554:fc06 on the Latitude 7320 owner's mouse): Gboard then stays in its physical-keyboard
#        mode and shows no on-screen keyboard, whatever show_ime_with_hard_keyboard says (boots 28 and 32, 2026-11-27).
#        "Power Button" in this list brings Google's behaviour back.
dessert_ignore_input_devices() {
  _ii_dst=${NEWROOT:-/new}/vendor/etc/excluded-input-devices.xml
  _ii_dir=${DESSERT_INPUT_IGNORE_DIR:-/dev/.dessert-input}
  if [ ! -f "$_ii_dst" ] || ! grep -q '</devices>' "$_ii_dst"; then
    log "hook: input device list NOT changed (no $_ii_dst with <devices>)"; return 0
  fi
  mkdir -p "$_ii_dir" || { log "hook: input device list NOT changed (cannot create $_ii_dir)"; return 0; }
  _ii_new=$_ii_dir/excluded-input-devices.xml
  _ii_list=
  printf '%s\n' "${IGNORE_INPUT_DEVICES:-}" | tr ',' '\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | sed '/^$/d' > "$_ii_dir/names"
  while IFS= read -r _ii_n; do
    _ii_list="$_ii_list${_ii_list:+, }\"$(printf '%s' "$_ii_n" | sed 's/"/\\"/g')\""
  done < "$_ii_dir/names"
  sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g; s/"/\&quot;/g; s/.*/    <device name="&"\/>/' "$_ii_dir/names" > "$_ii_dir/entries"
  sed 's/<device name="Power Button" *\/>//' "$_ii_dst" > "$_ii_dir/google"
  awk -v f="$_ii_dir/entries" '/<\/devices>/ && !done { while ((getline l < f) > 0) print l; done = 1 } { print }' "$_ii_dir/google" > "$_ii_new"
  chmod 0644 "$_ii_new"
  if mount --bind "$_ii_new" "$_ii_dst"; then
    log "hook: input devices ignored by Android: ${_ii_list:-none}"
  else
    log "hook: input device list NOT changed (bind mount failed)"
  fi
}
dessert_ignore_input_devices

dessert_sensor_ueventd

# Google's vendor modules are built for Google's kernel and cannot be loaded by the Project Dessert x86 kernel.
# Use a tmpfs mounted directly over the vendor directory: a bind source in initramfs /tmp is removed
# by switch_root, allowing ueventd to see the incompatible modules again.
. $G/mask_vendor_modules.sh
dessert_mask_vendor_modules || true

dessert_configure_boot_debug() {
  DESSERT_LOGCAT_START=
  DESSERT_DEBUG_DIAGNOSTIC_START=
  DESSERT_GFXDIAG_START=
  DESSERT_DRM_DEBUG_STOP=
  # Tags left out of the logcat files (filterspecs, so logd and the crash buffer still have them): pixel-thermal logs every sensor
  # read at INFO (10,085 lines, 13% of boot 19's logcat), and keystore2 logs the same RKP/TEE failures (no Trusty here) at ERROR
  # (940 lines). LOGCAT_FULL=1 in dessert.cfg keeps both.
  DESSERT_LOGCAT_FILTER=' pixel-thermal:W keystore2:F'
  [ "${LOGCAT_FULL:-0}" = 1 ] && DESSERT_LOGCAT_FILTER=
  # The full logcat is wanted by the advanced debug stick and by the graphics switch (so drm_hwcomposer / SurfaceFlinger land in it).
  if [ "${DEBUG_LOGS:-0}" = 1 ] || [ "${GFX_DEBUG:-0}" = 1 ]; then
    DESSERT_LOGCAT_START='    start dessert_logcat
    start dessert_logcat_boot'
  fi
  if [ "${DEBUG_LOGS:-0}" = 1 ]; then
    DESSERT_DEBUG_DIAGNOSTIC_START='    start dessert_audiodiag
    start dessert_displaydiag
    start dessert_aidiag'
    DESSERT_DRM_DEBUG_STOP='    write /sys/module/drm/parameters/debug 0'
  fi
  # Graphics debugging (GFX_DEBUG=1, the Toolbox's "Graphics debugging" switch): the GPU frequency-ramp sampler (gfxdiag.sh ->
  # gfx-freq.txt) and, when DEBUG_LOGS has not already queued it, the display diagnostic (display.txt). It also keeps
  # drm_hwcomposer's per-frame log at the vendor level (DRMHWC_VERBOSE below), so the i915 fallback shows. For a sluggish first
  # few seconds and animation artefacts on Intel graphics (issues #125, #162).
  if [ "${GFX_DEBUG:-0}" = 1 ]; then
    DESSERT_GFXDIAG_START='    start dessert_gfxdiag'
    [ "${DEBUG_LOGS:-0}" = 1 ] || DESSERT_GFXDIAG_START="    start dessert_displaydiag
$DESSERT_GFXDIAG_START"
    DRMHWC_VERBOSE=1
  fi
}

# Thunderbolt docks at the login screen (DOCK_BEFORE_LOGIN=1, default off, lowers security until the first login): dock_login.sh.
dessert_configure_dock_login() {
  DESSERT_DOCK_START=
  [ "${DOCK_BEFORE_LOGIN:-0}" = 1 ] || return 0
  DESSERT_DOCK_START='    start dessert_dock_login'
  log "hook: DOCK_BEFORE_LOGIN=1: Thunderbolt devices allowed before the first login (less secure)"
}

# External NTFS drives (NTFS_DRIVES=ro, read-only, or rw, also writing; default off). Google's vold mounts only vfat and exfat:
# patched/vold-ntfs-ro.patch or -rw.patch (tools/patch_vold_ntfs.py) is applied to a copy in memory and bound over /system/bin/vold, only when
# the original is the exact file it was made for and the result has the expected sha256. The driver is kmod/dessert-ntfs.ko; a drive that was
# not safely removed opens read-only with rw too. Android cannot start without vold, so on any doubt Google's own stays.
dessert_ntfs() { # VOLD
  DESSERT_NTFS_RC=
  case "${NTFS_DRIVES:-0}" in ro) _nw="read-only";; rw) _nw="for reading and writing";; *) return 0;; esac
  _np=$G/patched/vold-ntfs-$NTFS_DRIVES.patch; _nt=${DESSERT_NTFS_TMP:-/tmp}/dessert_vold
  [ -f "$_np" ] && [ -f "$G/kmod/dessert-ntfs.ko" ] || { log "hook: NTFS_DRIVES=$NTFS_DRIVES but the patch or the driver is missing: NTFS drives not supported"; return 1; }
  if [ "$(sha256sum "$1" | cut -d' ' -f1)" != "$(sed -n 's/^orig //p' "$_np")" ]; then
    log "hook: NTFS_DRIVES: vold NOT patched (unexpected original, new Google build?): NTFS drives not supported"; return 1
  fi
  cp "$1" "$_nt" && chmod 755 "$_nt" && sed -n 's/^at //p' "$_np" | while read -r _no _nb; do
    printf "$_nb" | dd of="$_nt" bs=1 seek="$_no" conv=notrunc 2>/dev/null || break
  done
  if [ "$(sha256sum "$_nt" 2>/dev/null | cut -d' ' -f1)" != "$(sed -n 's/^new //p' "$_np")" ]; then
    rm -f "$_nt"; log "hook: NTFS_DRIVES: patching vold FAILED, Google's kept: NTFS drives not supported"; return 1
  fi
  if ! ${DESSERT_INSMOD:-insmod} "$G/kmod/dessert-ntfs.ko"; then
    rm -f "$_nt"; log "hook: NTFS_DRIVES: dessert-ntfs.ko load FAILED: NTFS drives not supported"; return 1
  fi
  ${DESSERT_MOUNT:-mount} --bind "$_nt" "$1" || { log "hook: NTFS_DRIVES: vold bind FAILED: NTFS drives not supported"; return 1; }
  # init starts vold in its own SELinux domain only when the file has vold's label, and the copy has none
  DESSERT_NTFS_RC='    restorecon /system/bin/vold'
  log "hook: NTFS_DRIVES=$NTFS_DRIVES: external NTFS drives open $_nw (vold patched, driver loaded)"
}

# Google's screen service ends itself when a monitor comes or goes at the wrong moment and it has no older picture to clean up: black screen, and
# Android's display starts again (Surface Laptop 3 on a dock, report bf0a9932). patched/hwc-cleanup.patch (tools/patch_hwc_cleanup.py) lets it
# go on. As with vold: a copy in memory, only of exactly the file the patch was made for. HWC_PATCH=0 in dessert.cfg keeps Google's.
# The copy needs a memory disk of its own. A file in /tmp is deleted when Android starts; the service's path then ends in " (deleted)", the
# linker no longer takes it for a program of /vendor and it does not find the graphics memory library (seen in QEMU, no picture at all).
dessert_hwc() { # HWC3-SERVICE
  DESSERT_HWC_RC=
  [ "${HWC_PATCH:-1}" = 0 ] && { log "hook: HWC_PATCH=0: Google's screen service as it is"; return 0; }
  _hp=$G/patched/hwc-cleanup.patch; _hd=${DESSERT_HWC_TMP:-/tmp}/dessert_hwc; _ht=$_hd/service
  [ -f "$_hp" ] && [ -f "$1" ] || { log "hook: screen service NOT patched (the patch or the service is missing)"; return 1; }
  if [ "$(sha256sum "$1" | cut -d' ' -f1)" != "$(sed -n 's/^orig //p' "$_hp")" ]; then
    log "hook: screen service NOT patched (unexpected original, new Google build?)"; return 1
  fi
  mkdir -p "$_hd" && ${DESSERT_MOUNT:-mount} -t tmpfs -o size=4m,mode=0755 tmpfs "$_hd" || { log "hook: screen service NOT patched (no memory disk)"; return 1; }
  cp "$1" "$_ht" && chmod 755 "$_ht" && sed -n 's/^at //p' "$_hp" | while read -r _ho _hb; do
    printf "$_hb" | dd of="$_ht" bs=1 seek="$_ho" conv=notrunc 2>/dev/null || break
  done
  if [ "$(sha256sum "$_ht" 2>/dev/null | cut -d' ' -f1)" != "$(sed -n 's/^new //p' "$_hp")" ]; then
    ${DESSERT_UMOUNT:-umount} "$_hd"; log "hook: patching the screen service FAILED, Google's kept"; return 1
  fi
  ${DESSERT_MOUNT:-mount} --bind "$_ht" "$1" || { ${DESSERT_UMOUNT:-umount} "$_hd"; log "hook: screen service bind FAILED, Google's kept"; return 1; }
  ${DESSERT_UMOUNT:-umount} "$_hd"      # the memory disk lives on under the service's own path
  # as for vold: its own SELinux domain only with its own label
  DESSERT_HWC_RC="    restorecon ${1#${NEWROOT:-/new}}"
  log "hook: screen service patched (goes on when a monitor comes or goes at the wrong moment)"
}

# The PIN page on a monitor (LOGIN_ON_MONITOR, default on; 0 = Google's behaviour). SystemUI protects the lock screen's window while the PIN,
# password or pattern page shows, and Android draws protected windows black on a monitor without copy protection (HDCP): with the lid
# closed nobody can log in (Latitude 7400 on a dock, 2026-12-25). A PC's only monitor counts as built in: not affected. patched/sysui-login.patch (tools/patch_sysui_login.py) is applied to a
# copy in memory and bound over the app, only when the original is the exact file it was made for and the result has the expected sha256.
# The cost: a screenshot or recording can then show that page. Other protected windows stay protected.
dessert_login_on_monitor() { # APK
  DESSERT_LOGIN_RC=
  # Apply exactly one verified patch to the original APK, even when both options are on.
  _variant=login
  if [ "${ROUND_MAXIMIZED:-0}" = 1 ] && [ "${WINDOW_CORNERS:-1}" != 0 ]; then
    if [ "${LOGIN_ON_MONITOR:-1}" = 0 ]; then _variant=corners; else _variant=login-corners; fi
  elif [ "${LOGIN_ON_MONITOR:-1}" = 0 ]; then
    return 0
  fi
  _lp=$G/patched/sysui-$_variant.patch; _lt=${DESSERT_LOGIN_TMP:-/tmp}/dessert_sysui.apk
  [ -f "$_lp" ] && [ -f "$1" ] || { log "hook: SystemUI $_variant: the patch or SystemUI is missing: NOT patched"; return 1; }
  if [ "$(sha256sum "$1" | cut -d' ' -f1)" != "$(sed -n 's/^orig //p' "$_lp")" ]; then
    log "hook: SystemUI $_variant: NOT patched (unexpected SystemUI, new Google build?)"; return 1
  fi
  cp "$1" "$_lt" && chmod 644 "$_lt" && sed -n 's/^at //p' "$_lp" | while read -r _lo _lb; do
    printf "$_lb" | dd of="$_lt" bs=1 seek="$_lo" conv=notrunc 2>/dev/null || break
  done
  if [ "$(sha256sum "$_lt" 2>/dev/null | cut -d' ' -f1)" != "$(sed -n 's/^new //p' "$_lp")" ]; then
    rm -f "$_lt"; log "hook: SystemUI $_variant: patching SystemUI FAILED, Google's kept: NOT patched"; return 1
  fi
  touch -r "$1" "$_lt"   # Google's date: with a new one Android would take it for another version at every start
  ${DESSERT_MOUNT:-mount} --bind "$_lt" "$1" || { rm -f "$_lt"; log "hook: SystemUI $_variant: SystemUI bind FAILED: NOT patched"; return 1; }
  # the copy has no SELinux label, and apps may read only files with SystemUI's
  DESSERT_LOGIN_RC="    restorecon ${1#${NEWROOT:-/new}}"
  log "hook: SystemUI $_variant: SystemUI patched"
}

# App Cast (phone app streaming) attestation capture, default off. APPCAST_DEBUG=1 in dessert.cfg starts
# dessert_appcast_log (its own filterspec, so DESSERT_LOGCAT_FILTER's keystore2:F does not suppress it) and
# raises the multidevice/attestation tags to VERBOSE, so the certificate-chain failure lands in
# logs/boot-$N/appcast.txt. See docs/superpowers/specs/2026-12-03-appcast-attestation-design.md.
dessert_configure_appcast_debug() {
  DESSERT_APPCAST_START=
  DESSERT_APPCAST_PROPS=
  if [ "${APPCAST_DEBUG:-0}" = 1 ]; then
    DESSERT_APPCAST_START='    start dessert_appcast_log'
    DESSERT_APPCAST_PROPS='    setprop persist.log.tag.MultideviceSync VERBOSE
    setprop persist.log.tag.Phenotype VERBOSE
    setprop persist.log.tag.keystore2 VERBOSE
    setprop persist.log.tag.RemoteProvisioning VERBOSE
    setprop persist.log.tag.IRPC VERBOSE'
  fi
}

# Camera debugging (CAMERA_DEBUG=1, the Toolbox's "Camera debugging" switch; docs/camera-debugging.md), default off: the camera's part of
# the log from the start of the boot (camera-logcat.txt) and usb/camera_debug.sh once Android is up. The log levels are not persist.*
# properties, so they are gone at the next start.
dessert_configure_camera_debug() {
  DESSERT_CAMDEBUG_LOG=
  DESSERT_CAMDEBUG_PROPS=
  DESSERT_CAMDEBUG_START=
  # tags seen on the Latitude 7320 (libcamera) and in Google's USB camera HAL
  DESSERT_CAMDEBUG_TAGS='CameraService:V CameraService_proxy:V CameraProviderManager:V CameraLatencyHistogram:V CameraManagerGlobal:V CameraDevice-JV-0:V CameraX:V Camera3-Device:V AidlCamera3-Device:V Camera2ClientBase:V CameraHardwareInterface:V cameraserver:V CXCP:V camera_hal_usb:V desktop_usb_camera_hal:V camera_hal_adapter_AidlCameraProvider:V camera_hal_adapter_AidlCameraDevice:V camera_hal_adapter_AidlCameraDeviceSession:V camera_hal_adapter_AidlCameraService:V desktop_camera_effect_ffi:V ipu6hal_feeder:V .desktop.camera:V libcamera:I'
  if [ "${CAMERA_DEBUG:-0}" = 1 ] && [ -f "$G/camera_debug.sh" ]; then
    DESSERT_CAMDEBUG_LOG='    start dessert_camera_logcat'
    DESSERT_CAMDEBUG_PROPS='    setprop log.tag.CameraX DEBUG
    setprop log.tag.CameraManagerGlobal DEBUG
    setprop log.tag.CameraService DEBUG
    setprop log.tag.CameraProviderManager DEBUG
    setprop log.tag.Camera3-Device DEBUG'
    DESSERT_CAMDEBUG_START='    start dessert_camera_debug'
    log "hook: camera debugging on (camera-debug.txt, camera-logcat.txt, camera-session-N.txt)"
  fi
}

# Google's init.lapis.rc writes its own laptop's CPU power limits on every boot ("on init": PL1 25 W and
# PL2 55 W to intel-rapl:0 and intel-rapl-mmio:0, plus a TCC offset). Dessert never runs on a Lapis: on the
# Latitude 7320 (a 7-15 W i7-1180G7) those writes landed after the RAPL drivers loaded (boot-8), and on
# 45 W laptops they would lower the limit. Copy the file without those writes so the firmware's own
# limits stay in force. $1 = source rc, $2 = filtered copy.
dessert_filter_lapis_power_limits() {
  grep -v -E '^[[:space:]]*write[[:space:]]+/sys/(class/powercap/[^[:space:]]+/constraint_[0-9]+_(power_limit_uw|time_window_us)|devices/[^[:space:]]+/tcc_offset_degree_celsius)[[:space:]]' "$1" > "$2"
}

# Monitoring-only thermal config for the Dell Latitude 7320 Detachable (usb/thermal/): the Pixel thermal
# HAL otherwise uses Google's Lapis profile, whose zones (TSR0-TSR4) do not exist here. $1 = new root,
# $2 = config file, $3 = DMI product name (tests). Installs over both paths the HAL may read.
dessert_latitude_thermal_config() {
  _tc_root=$1; _tc_cfg=$2; _tc_product=$3
  [ "$_tc_product" = "Latitude 7320 Detachable" ] || return 1
  [ -s "$_tc_cfg" ] || { log "hook: Latitude thermal config missing ($_tc_cfg)"; return 1; }
  _tc_done=0
  for _tc_dst in "$_tc_root/vendor/etc/thermal/lapis/thermal_info_config.json" "$_tc_root/vendor/etc/thermal_info_config.json"; do
    [ -f "$_tc_dst" ] && mount --bind "$_tc_cfg" "$_tc_dst" && _tc_done=$((_tc_done + 1))
  done
  [ "$_tc_done" -gt 0 ] && log "hook: Latitude 7320 thermal config installed ($_tc_done path(s))"
}

# --- thermal HAL config (tested by tools/test_power.sh) ---
# For Google's thermal service (THERMAL_HAL=0) on any laptop but the 7320: it knows only the sensors of Google's own laptops, and so no
# temperature at all here. This names the processor's own sensor, if the kernel shows it (x86_pkg_temp_thermal, see "long modaliases" in
# hwdetect.sh). NAN is "no limit": Android only shows the temperature. The processor protects itself, and 95 C is normal for it under load.
# Prints the file, or nothing and "false" without the sensor: Google's service does not start with a sensor that is not there.
# THERMAL is set by the test only.
dessert_thermal_config() {
  grep -qx x86_pkg_temp "${THERMAL:-/sys/class/thermal}"/thermal_zone*/type 2>/dev/null || return 1
  _nolimit='"NAN"'; for _level in 1 2 3 4 5 6; do _nolimit="$_nolimit, \"NAN\""; done   # one per level of Android's, from "none" to "shutdown"
  echo '{ "Sensors": [ {'
  echo '  "Name": "x86_pkg_temp", "Type": "CPU",'
  echo '  "Multiplier": 0.001, "Monitor": false,'
  echo "  \"HotThreshold\": [$_nolimit]"
  echo '} ] }'
}
# --- end thermal HAL config ---
# $1 = new root. THERMAL_CONFIG=0 in dessert.cfg keeps Google's files. Same two paths as dessert_latitude_thermal_config.
# (THERMAL_HAL is the other switch: 1 replaces Google's thermal HAL itself, dessert_temperature_service.)
dessert_generic_thermal_config() {
  [ "${THERMAL_CONFIG:-1}" = 0 ] && { log "hook: thermal HAL: Google's config kept (THERMAL_CONFIG=0)"; return 0; }
  if ! dessert_thermal_config > /tmp/thermal_info_config.json; then
    log "hook: thermal HAL: no x86_pkg_temp thermal zone (zones: $(cat /sys/class/thermal/thermal_zone*/type 2>/dev/null | tr '\n' ' ')), Google's config kept"
    return 0
  fi
  _gt_done=0
  for _gt_dst in "$1/vendor/etc/thermal/lapis/thermal_info_config.json" "$1/vendor/etc/thermal_info_config.json"; do
    [ -f "$_gt_dst" ] && mount --bind /tmp/thermal_info_config.json "$_gt_dst" && _gt_done=$((_gt_done + 1))
  done
  log "hook: thermal HAL: CPU package sensor x86_pkg_temp, report only ($_gt_done path(s))"
}
# The temperature service. Android asks one service, called IThermal/default, how warm the computer is. Google's knows only the sensors of
# Google's own laptop and searches for them thousands of times per boot. Ours (thermal/, dessert/dessert_thermal_hal) reads what
# /sys/class/thermal has. It runs unless dessert.cfg says THERMAL_HAL=0; an older dessert.cfg without that line means yes.
# Two services with the same name fight over it (boot 72), so when ours runs, Google's must not be started at all. Binding our program over
# Google's is no way out: init starts a file from the stick only when its service has a seclabel line.
#   dessert_temperature_service        puts our service into DESSERT_THERMAL_RC, for dessert.rc; empty = Google's runs
#   dessert_temperature_google_off R   R: the new root. Empties the .rc file that starts Google's
dessert_temperature_service() {
  DESSERT_THERMAL_RC=
  if [ "${THERMAL_HAL:-1}" = 0 ]; then
    log "hook: thermal HAL: Google's, as THERMAL_HAL=0 says"
  elif [ -x "$G/dessert_thermal_hal" ]; then
    set -- 'class hal' 'user system' 'group system' 'priority -10' 'seclabel u:r:hal_thermal_default:s0' \
      'interface aidl android.hardware.thermal.IThermal/default'
    DESSERT_THERMAL_RC="service dessert_thermal_hal /postinstall/dessert/dessert_thermal_hal$(printf '\n    %s' "$@")"
    log "hook: thermal HAL: ours"
  else
    log "hook: thermal HAL: Google's, because dessert/dessert_thermal_hal is missing or not executable"
  fi
}
dessert_temperature_google_off() {
  [ -z "$DESSERT_THERMAL_RC" ] && return
  # The file is called after the kind of computer: "pixel" until build 16833189, "desktop" since 17068098. So take whatever is there.
  set -- "$1"/vendor/etc/init/android.hardware.thermal-service.*.rc
  if [ ! -e "$1" ]; then log "hook: thermal HAL: Google's was not found under the name we know. If it runs, it is in the way of ours"; return; fi
  : > /tmp/nothing.rc
  for _rc; do
    if mount --bind /tmp/nothing.rc "$_rc"; then _tm="is off"; else _tm="could NOT be switched off and is in the way of ours"; fi
    log "hook: thermal HAL: Google's (${_rc##*/}) $_tm"
  done
}
# --- gps service (tested by tools/test_gps.sh and modem/qemu_test.py) ---
# GPS from the built-in WWAN modem (Dell DW5821e) through modem/ (CapivaOS pc-modemd and GNSS HAL, Apache-2.0). Google's image has
# no GNSS HAL, and its features.xml marks the GPS feature unavailable ("AL is not designed to have GPS support by default").
# Only where dessert_wwan_load (hwdetect.sh) loaded the drivers for a modem (DESSERT_WWAN_MODEM) and GPS is not 0 (dessert.cfg):
#   dessert_gps_select     sets DESSERT_GPS_RC, the dessert.rc block: dessert_modemd (root daemon that owns the modem, starts its GNSS
#                       engine, forwards NMEA on /dev/socket/pc_modemd) and dessert_gnss (the HAL, IGnss/default version 6)
#   dessert_gps_mounts R   declares the HAL in R/vendor/etc/vintf/manifest (tmpfs copy + dessert-gnss.xml: servicemanager refuses an
#                       undeclared one) and turns android.hardware.location.gps on in R/system/etc/permissions/features.xml
# Mobile data stays off (persist.sys.pc.modem.enabled false): CapivaOS gives Android the network with a platform-signed app.
DESSERT_GNSS_VINTF='<manifest version="1.0" type="device">
    <hal format="aidl">
        <name>android.hardware.gnss</name>
        <version>6</version>
        <fqname>IGnss/default</fqname>
    </hal>
</manifest>'
dessert_gps_select() {
  DESSERT_GPS_RC=
  [ "${GPS:-auto}" = 0 ] && { log "hook: gps: off (GPS=0)"; return 0; }
  [ -n "${DESSERT_WWAN_MODEM:-}" ] || return 0
  if [ ! -x "$G/modem/dessert_modemd" ] || [ ! -x "$G/modem/dessert_gnss" ]; then
    log "hook: gps: modem $DESSERT_WWAN_MODEM, but dessert/modem/dessert_modemd or dessert_gnss is missing: no GPS"; return 0
  fi
  DESSERT_GPS_RC="# GPS from the WWAN modem (modem/: CapivaOS pc-modemd and GNSS HAL). Mobile data off: nothing gives Android the network.
on post-fs-data
    setprop persist.sys.pc.modem.enabled false
service dessert_modemd /postinstall/dessert/modem/dessert_modemd
    class late_start
    user root
    group root system
    socket pc_modemd stream 0660 root system
    seclabel u:r:shell:s0
service dessert_gnss /postinstall/dessert/modem/dessert_gnss
    class hal
    user system
    group system
    seclabel u:r:hal_gnss_default:s0
    interface aidl android.hardware.gnss.IGnss/default"
  log "hook: gps: modem $DESSERT_WWAN_MODEM: dessert_modemd and the GNSS HAL queued (logcat tags pc-modemd, pc-gnss)"
}
# $1 = new root, $2 = staging folder (default /tmp/dessert-vintf). Returns 1 when the HAL could not be declared.
dessert_gps_mounts() {
  [ -n "${DESSERT_GPS_RC:-}" ] || return 0
  _gv=$1/vendor/etc/vintf/manifest; _gs=${2:-/tmp/dessert-vintf}
  if ! { rm -rf "$_gs" && mkdir -p "$_gs" && cp -a "$_gv/." "$_gs/" && echo "$DESSERT_GNSS_VINTF" > "$_gs/dessert-gnss.xml"; }; then
    log "hook: gps: GNSS HAL NOT declared (cannot stage $_gv)"; return 1
  fi
  mount -t tmpfs -o mode=0755 tmpfs "$_gv" || { log "hook: gps: GNSS HAL NOT declared (tmpfs over $_gv failed)"; return 1; }
  cp -a "$_gs/." "$_gv/" && chmod 0644 "$_gv/dessert-gnss.xml" || { umount "$_gv"; log "hook: gps: GNSS HAL NOT declared (copy failed)"; return 1; }
  _gf=$1/system/etc/permissions/features.xml; _gt=$_gs.features.xml
  if grep -q '<unavailable-feature name="android.hardware.location.gps" */>' "$_gf" 2>/dev/null; then
    sed 's|<unavailable-feature name="android.hardware.location.gps" */>|<feature name="android.hardware.location.gps" />|' "$_gf" > "$_gt" \
      && chmod 0644 "$_gt" && mount --bind "$_gt" "$_gf" && _gfm="GPS feature on" || _gfm="GPS feature NOT turned on"
  elif grep -q '<feature name="android.hardware.location.gps"' "$_gf" 2>/dev/null; then _gfm="GPS feature already on"
  else
    sed 's|</permissions>|    <feature name="android.hardware.location.gps" />\n</permissions>|' "$_gf" > "$_gt" \
      && chmod 0644 "$_gt" && mount --bind "$_gt" "$_gf" && _gfm="GPS feature added" || _gfm="GPS feature NOT added"
  fi
  log "hook: gps: IGnss/default version 6 declared (vendor vintf dessert-gnss.xml), $_gfm"
}
# --- end gps service ---
# --- no Bluetooth chip (tested by tools/test_no_bluetooth.sh) ---
# Without a Bluetooth chip Google's HAL reports a failed start and com.google.android.bluetooth aborts, again and again (hci_backend_aidl.cc
# initializationComplete; OptiPlex 3060 report 27e74f68). Android's own restriction "no_bluetooth" keeps it switched off (dessert_bluetooth_chip
# in optimize.sh). Do not take the feature android.hardware.bluetooth away instead: then there is no Bluetooth manager at all, and Google's
# SystemUI, which never checks for that, crashes when the sound panel opens (DaggerTitanGlobalRootComponent dcServiceClient, same PC).
# dessert_bt_possible SYS: 0 when there is or may be a chip: an hci device, a Bluetooth interface on USB, PCI, a serial port or SDIO, or an
# internal Wi-Fi card (its Bluetooth half can be switched off by a wireless key and be missing at startup; such laptops keep Bluetooth).
# A USB adapter plugged in later works after a restart. BLUETOOTH_CHECK=0 in dessert.cfg = always leave Bluetooth in.
dessert_bt_possible() {
  for _bp in "$1"/class/bluetooth/hci* "$1"/bus/serial/devices/* "$1"/bus/sdio/devices/*; do [ -e "$_bp" ] && return 0; done
  for _bp in "$1"/bus/usb/devices/*:*; do
    case "$(cat "$_bp/bInterfaceClass" "$_bp/bInterfaceSubClass" "$_bp/bInterfaceProtocol" 2>/dev/null | tr -d '\n')" in e001*|ff0101) return 0;; esac
  done
  for _bp in "$1"/bus/pci/devices/*; do
    case "$(cat "$_bp/class" 2>/dev/null)" in 0x0280*|0x0d11*) return 0;; esac
  done
  return 1
}
# $1 = sysfs. Prints 0 (no chip: keep Bluetooth off) or 1.
dessert_bt_chip() {
  if [ "${BLUETOOTH_CHECK:-1}" = 0 ]; then log "hook: Bluetooth check off (BLUETOOTH_CHECK=0)"; echo 1
  elif [ ! -d "$1/bus/pci/devices" ] || dessert_bt_possible "$1"; then echo 1
  else log "hook: no Bluetooth chip and no internal Wi-Fi card: Bluetooth stays switched off for this start"; echo 0; fi
}
# --- end no Bluetooth chip ---
# Dessert Linux (Linux containers, dessert-linuxd) and Dessert Linux apps were removed on 2026-12-18: Google's own Linux
# development environment (Settings > Labs) covers them. apps_install.sh uninstalls the two apps where it installed them.

# What a virtual machine leaves its processor for: every exit, what the kernel emulates for it, and its interrupts.
DESSERT_KVM_EVENTS="kvm_exit kvm_userspace_exit kvm_emulate_insn kvm_inj_exception kvm_hypercall kvm_pio kvm_mmio kvm_fast_mmio
  kvm_set_irq kvm_pic_set_irq kvm_ioapic_set_irq kvm_msi_set_irq kvm_inj_virq kvm_apic_accept_irq"
dessert_configure_kvm_trace() {
  DESSERT_KVM_TRACE_SETUP=
  DESSERT_KVM_TRACE_ON=
  DESSERT_KVM_TRACE_STOP=
  if [ "${KVM_TRACE:-0}" = 1 ]; then
    DESSERT_KVM_TRACE_SETUP='    write /sys/kernel/tracing/buffer_size_kb 8192'
    for _kv in $DESSERT_KVM_EVENTS; do DESSERT_KVM_TRACE_SETUP="$DESSERT_KVM_TRACE_SETUP
    write /sys/kernel/tracing/events/kvm/$_kv/enable 1"; done
    DESSERT_KVM_TRACE_ON='    write /sys/kernel/tracing/tracing_on 1'
    DESSERT_KVM_TRACE_STOP='    write /sys/kernel/tracing/tracing_on 0'
  fi
}

# --- graphics (tools/test_gpu_select.sh, with SYSFS= and NEWROOT= instead of /sys and /new) ---
# Everything Android shows is drawn with Vulkan, and Google's image has a single Vulkan driver: vulkan.intel.so, for Intel graphics from the
# 9th generation (Skylake) on. Its allocator for pictures, minigbm (libminigbm_gralloc.so, libgbm.so), has no idea of AMD either.
# On any other computer one of our drivers takes the place of vulkan.intel.so, so that no property needs to change:
#   radv          AMD
#   hasvk         Intel's 7th and 8th generation (tools/radv-android/build.sh with VK=intel_hasvk)
#   swiftshader   everything else: the processor draws
# together with a minigbm that also takes "amdgpu" and uses plain memory, which the processor can read (tools/patch_minigbm.py amdgpu).
# In dessert.cfg: GPU_SOFTWARE  auto, 1 = always ours, 0 = always Google's;  GPU_VULKAN  auto or the name of one of the three.
#
# Checksums of the files of Google's that may be replaced; anything else is left alone. The names of these three lines are fixed:
# tools/port_build.py and, on laptops with an older version, sysupdate.sh read them from this file to judge a new Google build.
DESSERT_GRALLOC_SHA=d48536951fd0e9643e71a5c8843e90833ce3e212e182782185470e2fbbfad673
DESSERT_LIBGBM_SHA=64a0f2537a5917822cb3f538dc74229e7ccf4ca45a30265bb97f742678ba294e
# 16833189, 17068098. This file is replaced as a whole, so a new one only has to be added.
DESSERT_VKINTEL_SHA="5c687450523ea9ed9e8d4d9cc98ef4fef6c8d592d46db4bf425ad571dc6f7c73 1fd3a1230c4bbd3815d958d305548b7dd2d74f6ad84e7dfa6f96819352dfa5b3"

# Every graphics card on a line, "card0 i915"; "none" instead of the driver when it has none yet.
dessert_gpu_cards() {
  ls "${SYSFS:-/sys}/class/drm" 2>/dev/null | grep -x 'card[0-9]*' | while read -r _card; do
    _driver=$(readlink "${SYSFS:-/sys}/class/drm/$_card/device/driver") || _driver=none
    echo "$_card ${_driver##*/}"
  done
}
# The cards that can draw. The others are the picture the firmware left behind and the kernel's pretended card.
dessert_gpu_drawing() { dessert_gpu_cards | grep -vE ' (none|simpledrm|simple-framebuffer|efifb|vesafb|vkms)$'; }
# The PCI numbers (0x9a49) of Intel's graphics, whether they have a driver or not. PCI class 03: display.
dessert_gpu_intel_ids() {
  grep -l '^0x03' "${SYSFS:-/sys}"/bus/pci/devices/*/class 2>/dev/null | while read -r _class; do
    [ "$(cat "${_class%/*}/vendor")" != 0x8086 ] || cat "${_class%/*}/device"
  done
}
# Is Intel's graphics here older than the 9th generation? By PCI number: 010-012 Sandy Bridge, 015-016 Ivy Bridge, 04 0a 0c 0d Haswell, 0f Bay
# Trail, 16 Broadwell, 22 Cherry Trail. Or by what i915 wrote into the kernel log: "... integrated display version 7.00 ...".
dessert_gpu_intel_old() {
  dessert_gpu_intel_ids | grep -qiE '^0x(01[01256]|0[4acdf]|16|22)' ||
    dmesg 2>/dev/null | grep -qiE 'integrated display version [1-8]\.'
}
# Who draws: "google REASON" or "ours REASON", or nothing as long as there is no card to judge by. Intel goes first: in a laptop with a second
# card the screen is on Intel's. xe has no old cards.
dessert_gpu_judge() {
  _drawing=$(dessert_gpu_drawing)
  case $_drawing in
    *' xe'*) echo "google Intel graphics with xe" ;;
    *) if [ -n "$(dessert_gpu_intel_ids)" ] || echo "$_drawing" | grep -q ' i915$'; then
         if dessert_gpu_intel_old; then echo "ours Intel graphics older than the 9th generation"; else echo "google Intel graphics"; fi
       elif [ -n "$_drawing" ]; then echo "ours no Intel graphics, but" $_drawing
       fi ;;
  esac
}
# Sets GPU_SW: 1 = one of our drivers. $1: seconds to wait for a card; amdgpu first loads some twenty firmware files.
dessert_gpu_choose() {
  GPU_SW=0 _waited=0
  case ${GPU_SOFTWARE:-auto} in
    [01]) GPU_SW=$GPU_SOFTWARE _judged="x GPU_SOFTWARE=$GPU_SOFTWARE" ;;
    *) until _judged=$(dessert_gpu_judge); [ -n "$_judged" ] || [ $_waited -ge $1 ]; do sleep 1; _waited=$((_waited + 1)); done
       case $_judged in ours*) GPU_SW=1 ;; '') _judged="x no card that can draw: $(dessert_gpu_cards | tr '\n' ' ')" ;; esac ;;
  esac
  [ $GPU_SW = 1 ] && _onoff=on || _onoff=off
  log "hook: software rendering: $_onoff (${_judged#* }; waited $_waited s)"
}
# dessert_gpu_replace WHAT OUR_FILE GOOGLES_FILE CHECKSUMS: puts dessert/patched/OUR_FILE over vendor/lib64/GOOGLES_FILE
dessert_gpu_replace() {
  _theirs=${NEWROOT:-/new}/vendor/lib64/$3 _sum=$(sha256sum "${NEWROOT:-/new}/vendor/lib64/$3")
  if [ ! -f "$G/patched/$2" ]; then _r="stays Google's: the stick has no dessert/patched/$2"
  elif ! echo "$4" | tr ' ' '\n' | grep -qx "${_sum%% *}"; then _r="stays Google's: a file we do not know, from a new Google build?"
  elif ! mount --bind "$G/patched/$2" "$_theirs"; then _r="stays Google's: mount failed"
  else log "hook: ${GPU_BIND_TAG:-software rendering}: $1 replaced"; return 0
  fi
  log "hook: ${GPU_BIND_TAG:-software rendering}: $1 $_r"; return 1
}
# The Vulkan drivers to try, the best one first.
dessert_gpu_vulkan() {
  case ${GPU_VULKAN:-auto} in
    swiftshader) _best= ;;
    radv|hasvk) _best=$GPU_VULKAN ;;
    *) case $(dessert_gpu_drawing) in
         *' amdgpu'*) _best=radv ;;
         *' i915'*) _best=; ! dessert_gpu_intel_old || _best=hasvk ;;
         *) _best= ;;
       esac
       [ -f "$G/patched/vulkan.$_best.so" ] || _best= ;;      # an older stick
  esac
  echo $_best swiftshader
}
# Puts our files in place and sets GPU_VK to the driver that draws. Only when that is swiftshader the desktop does without animations
# (ro.dessert.software_rendering, optimize.sh; issue 53) and the processor runs at full speed.
# Without the allocator or without a driver there would be no picture: GPU_SW=0 again. Without libgbm only camera and video suffer.
dessert_gpu_ours() {
  GPU_VK=none
  dessert_gpu_replace "libgbm (minigbm for amdgpu)" libgbm.amdgpu.so libgbm.so "$DESSERT_LIBGBM_SHA"
  for _vk in $(dessert_gpu_vulkan); do
    case $_vk in radv) _who="RADV, AMD GPU" ;; hasvk) _who="hasvk, Intel Gen 7/8 GPU" ;; *) _who="SwiftShader, CPU" ;; esac
    if dessert_gpu_replace "Vulkan driver ($_who)" vulkan.$_vk.so hw/vulkan.intel.so "$DESSERT_VKINTEL_SHA"; then GPU_VK=$_vk; break; fi
  done
  dessert_gpu_replace "gralloc (minigbm for amdgpu)" libminigbm_gralloc.amdgpu.so libminigbm_gralloc.so "$DESSERT_GRALLOC_SHA" &&
    [ $GPU_VK != none ] || GPU_SW=0
}
# AMD_VIDEO=1 in dessert.cfg: the graphics card decodes video on AMD, not the processor. Google's video service (cros-codecs) works with any
# VA-API driver but has only Intel's, iHD_drv_video.so. Mesa's for AMD (tools/radv-android/build.sh with VK=amd_video) takes the place of that
# file, for the video service alone: libva would look for radeonsi_drv_video.so, which cannot be added to Google's folder, so the service gets
# LIBVA_DRIVER_NAME. The camera service does not, and goes on as before. The service may only use the system calls on a list, or it is ended;
# Mesa needs four more. Off by default: tried with a pretended card only (tools/amd-video/). AMD_VIDEO=test: also without an AMD card.
DESSERT_VIDEO_SERVICE=android.hardware.media.c2-cros-codecs
dessert_amd_video() {
  case ${AMD_VIDEO:-0}:${GPU_VK:-none} in 1:radv|test:*) ;; *) return 0 ;; esac
  _root=${NEWROOT:-/new} _tmp=${DESSERT_VIDEO_TMP:-/tmp}
  _rc=$_root/vendor/etc/init/$DESSERT_VIDEO_SERVICE-service.rc
  _calls=$_root/vendor/etc/seccomp_policy/$DESSERT_VIDEO_SERVICE-seccomp_policy
  _intel=$_root/vendor/lib64/iHD_drv_video.so
  for _f in "$_rc" "$_calls" "$_intel" "$G/patched/radeonsi_drv_video.so"; do
    [ -f "$_f" ] || { log "hook: AMD video: off, there is no $_f"; return 0; }
  done
  if [ "$(grep -c '^service ' "$_rc")" != 1 ]; then log "hook: AMD video: off, Google's service file is not as we know it"; return 0; fi
  { cat "$_rc"; printf '\n    setenv LIBVA_DRIVER_NAME iHD\n'; } > "$_tmp/video.rc"
  { cat "$_calls"; echo; for _f in kcmp clock_nanosleep sched_setscheduler mkdirat; do grep -q "^$_f:" "$_calls" || echo "$_f: 1"; done; } > "$_tmp/video.policy"
  chmod 644 "$_tmp/video.rc" "$_tmp/video.policy"
  # the driver last: without the other two it must not be there
  if mount --bind "$_tmp/video.policy" "$_calls" && mount --bind "$_tmp/video.rc" "$_rc" && mount --bind "$G/patched/radeonsi_drv_video.so" "$_intel"; then
    log "hook: AMD video: the graphics card decodes (AMD_VIDEO=$AMD_VIDEO)"
  else
    log "hook: AMD video: could not be put in place"
  fi
}
# vulkan or gl: what apps (HWUI) and SurfaceFlinger (RenderEngine) draw with when GPU_SW=1. Skia on Vulkan needs 2 queues in the
# graphics family: SwiftShader and older RADV builds have 1, and every app then aborts ("queueCount < kRequestedQueueCount"), so
# those stay on Skia-GL through ANGLE. tools/radv-android/patch_mesa.py gives RADV 2 queues and the marker string checked here
# (idea from alesimula/project-churro and fukayatti/gbos-x86-port, both on Skia-Vulkan on Ryzen APUs). GPU_UI=gl|vulkan in
# dessert.cfg forces one (auto = vulkan only on a marked RADV). $1 = GPU_VK, $2 = the bound Vulkan driver file.
dessert_gpu_ui() {
  case "${GPU_UI:-auto}" in gl|vulkan) echo "$GPU_UI"; return 0;; esac
  if [ "$1" = radv ] && grep -a -q 'DESSERT_RADV_GFX_QUEUES=2' "$2" 2>/dev/null; then echo vulkan; else echo gl; fi
}
# Arrow Lake-H graphics (8086:7d51) on xe (hwdetect.sh, dessert_arl_opts): Google's Vulkan driver supports them, its minigbm refuses the PCI
# id. The libraries with the id added (tools/patch_minigbm.py arl) go over Google's, and the composer stays off overlay planes and the
# colour pipeline (app windows turned black under the mouse pointer). gbOS86 issue 174, LG Gram Pro 16. Sets GPU_ARL=1 when it applies.
dessert_arl_gralloc() {
  GPU_ARL=0
  [ "${GPU_SW:-0}" = 1 ] && return 0
  dessert_gpu_cards | grep -q ' xe$' || return 0
  dessert_gpu_intel_ids | grep -qx 0x7d51 && GPU_ARL=1
  [ $GPU_ARL = 1 ] || return 0
  GPU_BIND_TAG="Arrow Lake graphics"
  dessert_gpu_replace "gralloc (libminigbm_gralloc with 8086:7d51)" libminigbm_gralloc.arl.so libminigbm_gralloc.so "$DESSERT_GRALLOC_SHA" || GPU_ARL=0
  dessert_gpu_replace "libgbm (with 8086:7d51)" libgbm.arl.so libgbm.so "$DESSERT_LIBGBM_SHA"
  GPU_BIND_TAG=
}
# --- end of graphics ---

dessert_gpu_choose ${GPU_WAIT:-25}
[ $GPU_SW = 0 ] || dessert_gpu_ours
dessert_amd_video
dessert_arl_gralloc
GPU_UI_IS=gl
if [ $GPU_SW = 1 ]; then
  GPU_UI_IS=$(dessert_gpu_ui "${GPU_VK:-none}" "$G/patched/vulkan.$GPU_VK.so")
  log "hook: UI drawing: Skia on $([ "$GPU_UI_IS" = vulkan ] && echo Vulkan || echo GL) (Vulkan driver ${GPU_VK:-none}, GPU_UI=${GPU_UI:-auto})"
fi
# Does the processor stay at full speed once Android runs? Only if it draws the screen, or if the user wants it (CPU_PERFORMANCE=1).
# Used by CPURC below and, as ro.dessert.cpu_performance, by optimize.sh.
CPUPERF=0
# (hasvk: the Intel GPU draws, so Google's default stays)
if { [ "$GPU_SW" = 1 ] && [ "${GPU_VK:-}" != hasvk ]; } || [ "${CPU_PERFORMANCE:-0}" = 1 ]; then CPUPERF=1; fi
case $CPUPERF in 1) _cpuafter="full speed";; *) _cpuafter="as Google sets it";; esac
log "hook: processor once Android runs: $_cpuafter (GPU_SW=${GPU_SW:-0}, CPU_PERFORMANCE=${CPU_PERFORMANCE:-0})"

# --- main screen (tested by tools/test_main_screen.sh) ---
# /dev/dri: every graphics card gets its nodes, and the card with a screen on it becomes card0, the only one Android's composer opens.
# The firmware's plain screen (simpledrm) or a second card can have taken that name. A connected output decides, else the first card with a
# real driver. DESSERT_SYSFS_ROOT= and DESSERT_DRI= are for tests.
dessert_main_card() { # prints cardN, or nothing
  _md=${DESSERT_SYSFS_ROOT:-/sys}/class/drm
  _mc=$(grep -ls '^connected' $_md/card*-*/status | head -n 1)
  if [ -z "$_mc" ]; then
    for _ml in $_md/card*/device/driver; do
      case ${_ml#$_md/} in *-*/device/driver) continue ;; esac
      case $(basename "$(readlink "$_ml")") in i915|xe|amdgpu|radeon|nouveau) _mc=$_ml; break ;; esac
    done
  fi
  _mc=${_mc#$_md/}
  echo "${_mc%%[-/]*}"
}
dessert_drm_node() { # SYSFS_NAME NODE_NAME
  [ -e "$_mdri/$2" ] || mknod -m 666 "$_mdri/$2" c $(tr : ' ' < "${DESSERT_SYSFS_ROOT:-/sys}/class/drm/$1/dev")
}
dessert_drm_nodes() {
  _mdri=${DESSERT_DRI:-/dev/dri}
  mkdir -p "$_mdri"
  for _mn in ${DESSERT_SYSFS_ROOT:-/sys}/class/drm/*/dev; do
    [ -e "$_mn" ] || continue
    _mn=${_mn%/dev}; dessert_drm_node ${_mn##*/} ${_mn##*/}
  done
  _mn=$(dessert_main_card)
  if [ -n "$_mn" ] && [ $_mn != card0 ]; then
    rm -f "$_mdri/card0"
    dessert_drm_node $_mn card0 && log "hook: the screen is on $_mn, now also /dev/dri/card0"
  fi
  chmod 666 "$_mdri"/* 2>/dev/null
  return 0
}
# --- end main screen ---
dessert_drm_nodes

# --- NVIDIA sleep (tested by tools/test_nvidia_sleep.sh) ---
# A second, NVIDIA GPU has no Android driver, and a PCI device without a driver stays fully powered: 38.5 W instead of 19 W at idle on a
# Legion 5 Pro 16IAH7H (gbOS86 issue 178, by its reporter, the only laptop it was measured on). Its functions and the PCIe port above it
# get runtime power management, so the firmware can cut its power. Its HDMI audio function is unbound first: it holds the GPU awake and
# has nothing to play to without a GPU driver.
# Left alone: a GPU with a driver, one the firmware started the screen on (boot_vga), and any laptop where no other GPU has its driver.
# Some firmware hangs when such a GPU changes power. So the boot leaves a mark, and when the last start with it never reached the
# desktop, this stays off until NVIDIA_SLEEP=1. NVIDIA_SLEEP in dessert.cfg: auto (default), 1 = also after such a start, 0 = off.
# $1 = NVIDIA_SLEEP, $2 = the logs folder, $3 = boot number. SYSFS, DEVSND are only for the test.
dessert_nvidia_sleep() {
  _nv_pci=${SYSFS:-/sys}/bus/pci/devices; _nv_g=; _nv_ok=0
  for _nv_d in "$_nv_pci"/*; do
    case "$(cat "$_nv_d/class" 2>/dev/null)" in 0x03*) ;; *) continue;; esac
    if [ -e "$_nv_d/driver" ]; then
      _nv_drv=$(readlink "$_nv_d/driver")
      case "${_nv_drv##*/}" in i915|xe|amdgpu) _nv_ok=1;; esac
    elif [ "$(cat "$_nv_d/vendor" 2>/dev/null)" = 0x10de ]; then _nv_g="$_nv_g $_nv_d"
    fi
  done
  [ -n "$_nv_g" ] || return 0
  [ "$1" != 0 ] || { log "hook: nvidia: GPU left powered (NVIDIA_SLEEP=0)"; return 0; }
  [ $_nv_ok = 1 ] || { log "hook: nvidia: GPU left powered (no other GPU with a driver)"; return 0; }
  _nv_p=$2/boot-$(($3 - 1))
  if [ "$1" != 1 ] && { [ -f "$_nv_p/nvidia-sleep-off" ] || { [ -f "$_nv_p/nvidia-sleep-on" ] && [ ! -f "$_nv_p/boot-completed" ]; }; }; then
    : > "$2/boot-$3/nvidia-sleep-off"
    log "hook: nvidia: GPU left powered: an earlier start with it asleep did not finish (NVIDIA_SLEEP=1 tries again)"
    return 0
  fi
  for _nv_d in $_nv_g; do
    [ "$(cat "$_nv_d/boot_vga" 2>/dev/null)" != 1 ] || { log "hook: nvidia: ${_nv_d##*/} left powered (it drives the screen)"; continue; }
    : > "$2/boot-$3/nvidia-sleep-on"; sync
    for _nv_f in "${_nv_d%.*}".*; do
      case "$(cat "$_nv_f/class" 2>/dev/null)" in 0x04*)
        if [ -e "$_nv_f/driver" ]; then
          _nv_c=$(ls "$_nv_f/sound" 2>/dev/null | sed -n 's/^card\([0-9][0-9]*\)$/\1/p')
          echo "${_nv_f##*/}" > "$_nv_f/driver/unbind" 2>/dev/null
          for _nv_n in $_nv_c; do rm -f "${DEVSND:-/dev/snd}/controlC$_nv_n" "${DEVSND:-/dev/snd}"/pcmC${_nv_n}D* "${DEVSND:-/dev/snd}"/hwC${_nv_n}D*; done
        fi;;
      esac
      echo auto > "$_nv_f/power/control" 2>/dev/null
    done
    _nv_up=$(readlink -f "$_nv_d"); _nv_up=${_nv_up%/*}
    [ ! -f "$_nv_up/vendor" ] || echo auto > "$_nv_up/power/control" 2>/dev/null
    log "hook: nvidia: ${_nv_d##*/} has no driver: allowed to power off (NVIDIA_SLEEP=0 turns this off)"
  done
}
# --- end NVIDIA sleep ---
dessert_nvidia_sleep "${NVIDIA_SLEEP:-auto}" "$G/logs" "$N"

# Full CPU speed while Android boots, on every machine. Only for the boot: at boot_completed dessert.rc hands the CPUs back to Google's
# powertool (optimize.sh cpu balanced, see dessert_cpu_power there), except in software rendering or with CPU_PERFORMANCE=1 in dessert.cfg.
for _cg in /sys/devices/system/cpu/cpu*/cpufreq; do
  for _ce in scaling_governor energy_performance_preference; do
    [ -w $_cg/$_ce ] && echo performance > $_cg/$_ce 2>/dev/null
  done
done

# --- power button ---
# POWER_BUTTON in dessert.cfg: what a short press of the power button does while the screen is on. Google's desktop policy
# (config_shortPressOnPowerBehavior=6 in /product/overlay/FrameworkDesktopOverlay.apk) locks on the first press and turns the
# screen off only on the second (Latitude 7320 boot 11, 2026-12-02). PhoneWindowManager reads Settings.Global
# power_button_short_press before that resource, so no overlay is needed: 1 = go to sleep at once.
#   sleep  screen off on the first press          lock  Google's behaviour (the setting is removed)
#   auto   (default) sleep on the Latitude 7320 Detachable (a tablet: one press should turn it off), Google's elsewhere (untouched)
# Prints the settings command for the dessert_powerbtn service, or nothing.
dessert_power_button_cmd() { # $1 = POWER_BUTTON, $2 = sysfs root (tests)
  _pb=$1
  if [ "$_pb" = auto ]; then
    [ "$(cat "${2:-/sys}/class/dmi/id/product_name" 2>/dev/null)" = "Latitude 7320 Detachable" ] && _pb=sleep || return 0
  fi
  case "$_pb" in
    sleep) echo "settings put global power_button_short_press 1" ;;
    lock) echo "settings delete global power_button_short_press" ;;
    *) log "hook: POWER_BUTTON=$_pb ignored (auto, sleep or lock)" ;;
  esac
}
# --- end power button ---

# --- charge limit ---
# CHARGE_LIMIT in dessert.cfg (idea from mateusseiboth/android_device_pc_x86_64, power/ChargeLimit.cpp): stop charging at N % (50-100)
# through the kernel's charge_control_end_threshold (dell-laptop, thinkpad_acpi, asus-wmi, huawei-wmi, lg-laptop, system76, msi-ec...),
# starting again 5 % lower where the firmware has a start threshold. Google's charge-control HAL is disabled here, so nothing else sets
# it. Dell: the thresholds only count in its "Custom" charge mode, so that mode is selected; 100 selects "Standard" again. The firmware
# keeps the values (Windows sees them too); unset = leave the firmware alone. Log: stage0-dmesg.txt "hook: charge limit".
dessert_charge_limit_apply() { # $1 = limit, $2 = power_supply dir; prints how many batteries took it
  _cl_n=0
  for _cl_b in "$2"/*; do
    [ "$(cat "$_cl_b/type" 2>/dev/null)" = Battery ] || continue
    [ -e "$_cl_b/charge_control_end_threshold" ] || continue
    _cl_t=$_cl_b/charge_types
    if [ "$1" = 100 ]; then
      grep -qw Standard "$_cl_t" 2>/dev/null && echo Standard > "$_cl_t" 2>/dev/null
      echo 100 > "$_cl_b/charge_control_end_threshold" 2>/dev/null
    else
      # Start, end, start again: each firmware wants start below end, and the order that works depends on the old values.
      _cl_s=$_cl_b/charge_control_start_threshold
      [ -e "$_cl_s" ] && echo $(($1 - 5)) > "$_cl_s" 2>/dev/null
      echo "$1" > "$_cl_b/charge_control_end_threshold" 2>/dev/null
      [ -e "$_cl_s" ] && echo $(($1 - 5)) > "$_cl_s" 2>/dev/null
      grep -qw Custom "$_cl_t" 2>/dev/null && echo Custom > "$_cl_t" 2>/dev/null
    fi
    log "hook: charge limit ${_cl_b##*/}: end $(cat "$_cl_b/charge_control_end_threshold" 2>/dev/null)%, start $(cat "$_cl_b/charge_control_start_threshold" 2>/dev/null || echo -)%, mode $(cat "$_cl_t" 2>/dev/null || echo -) (CHARGE_LIMIT=$1)"
    _cl_n=$((_cl_n + 1))
  done
  echo $_cl_n
}
dessert_charge_limit() { # $1 = CHARGE_LIMIT, $2 = power_supply dir (tests), $3 = seconds to wait for the vendor driver
  _cl_ps=${2:-/sys/class/power_supply}
  [ -n "$1" ] || return 0
  case "$1" in *[!0-9]*) log "hook: charge limit: CHARGE_LIMIT=$1 ignored (a number from 50 to 100)"; return 0;; esac
  if [ "$1" -lt 50 ] || [ "$1" -gt 100 ]; then log "hook: charge limit: CHARGE_LIMIT=$1 ignored (a number from 50 to 100)"; return 0; fi
  [ "$(dessert_charge_limit_apply "$1" "$_cl_ps")" -gt 0 ] && return 0
  # The vendor driver (dell_laptop, thinkpad_acpi...) adds the threshold when it binds; coldplug may still be loading it.
  (
    _cl_w=${3:-20}
    while [ "$_cl_w" -gt 0 ]; do
      sleep 1; _cl_w=$((_cl_w - 1))
      [ "$(dessert_charge_limit_apply "$1" "$_cl_ps")" -gt 0 ] && exit 0
    done
    log "hook: charge limit: no battery with charge_control_end_threshold (this laptop's driver has no charge limit)"
  ) &
}
# --- end charge limit ---

# COLOR_DEPTH=8 or 10: no screen gets more bits per colour. The kernel's switch for it (kernel/small_changes.py, color_depth) works at the next
# mode change, and Android's first one comes after this. BPC_PARAM is for tests.
dessert_color_depth() {
  _cd=${BPC_PARAM:-/sys/module/drm/parameters/dessert_max_bpc}
  case "${COLOR_DEPTH:-auto}" in
    auto) return 0 ;;
    8|10) ;;
    *) log "hook: colour depth: COLOR_DEPTH=$COLOR_DEPTH is not auto, 8 or 10"; return 0 ;;
  esac
  if [ -e "$_cd" ] && echo "$COLOR_DEPTH" 2>/dev/null > "$_cd"; then
    log "hook: colour depth: at most $COLOR_DEPTH bits per colour on every screen"
  else
    log "hook: colour depth: this kernel has no switch for it"
  fi
}

# ULTRAWIDE_HDMI=1: 3440x1440 at 50 Hz on Intel's HDMI output (kernel/small_changes.py, ultrawide). Android asks for a monitor's modes after this.
# The switch is in the module that drives the screen, i915 or xe. ULTRAWIDE_MODULES is for tests.
dessert_ultrawide() {
  [ "${ULTRAWIDE_HDMI:-0}" = 1 ] || return 0
  _uw=0
  for _um in ${ULTRAWIDE_MODULES:-/sys/module}/i915 ${ULTRAWIDE_MODULES:-/sys/module}/xe; do
    [ -e "$_um/parameters/dessert_ultrawide" ] && echo 1 2>/dev/null > "$_um/parameters/dessert_ultrawide" && _uw=1
  done
  if [ $_uw = 1 ]; then
    log "hook: ultrawide: 3440x1440 at 50 Hz is offered over HDMI"
  else
    log "hook: ultrawide: no Intel graphics module with a switch for it"
  fi
}
dessert_charge_limit "${CHARGE_LIMIT:-}"

dessert_configure_boot_debug
dessert_configure_appcast_debug
dessert_configure_dock_login
dessert_color_depth
dessert_ultrawide
dessert_ntfs ${NEWROOT:-/new}/system/bin/vold
dessert_hwc ${NEWROOT:-/new}/vendor/bin/hw/android.hardware.composer.hwc3-service.drm
dessert_login_on_monitor ${NEWROOT:-/new}/system_ext/priv-app/SystemUITitan/SystemUITitan.apk
dessert_configure_camera_debug
dessert_configure_kvm_trace
if [ "${DEBUG_LOGS:-0}" = 1 ]; then
  # KMS-only diagnostics during initial modesets; disabled again at boot_completed.
  echo 4 > /sys/module/drm/parameters/debug && log "hook: the graphics driver logs each mode change until the start is complete"
else
  log "hook: verbose diagnostics disabled (DEBUG_LOGS=0)"
fi

# Fake ChromeOS boot disk for the boot HAL: misc + vbmeta_a/vbmeta_b with cgpt slot attributes. It runs on a RAM copy (8 MB): a read-write
# loop on the file itself kept it open for writing all boot, so the read-only remount at shutdown (stick_fat.sh) always failed with EBUSY
# and the volume stayed dirty (HANDOFF.md 2026-11-18). The boot HAL's writes are not kept, as on a freshly written stick.
# BOOTDISK_RAM=0 loops the file on the volume (the shutdown watcher then detaches it before the remount).
if [ -s $G/bootdisk.img ]; then
  _bdi=$G/bootdisk.img
  [ "${BOOTDISK_RAM:-1}" != 0 ] && mkdir -p /tmp && cp $G/bootdisk.img /tmp/bootdisk.img 2>/dev/null && _bdi=/tmp/bootdisk.img
  # The partitions appear within milliseconds; a fixed "sleep 1" cost a full second every boot (NVMe boot 30). At most 2 s.
  losetup -P /dev/loop6 $_bdi
  _w=0; while [ ! -e /sys/class/block/loop6p3 ] && [ $_w -lt 40 ]; do sleep 0.05; _w=$((_w+1)); done
  mdev -s
  node 600 /dev/block/loop6 b 7 6
  # by-name/PARTITION -> its number on the disk. Android also looks for the kernel's partitions, which nobody uses here: any one will do.
  for _bp in misc:1 vbmeta_a:2 vbmeta_b:3 boot_a:1 boot_b:1 vendor_boot_a:1 vendor_boot_b:1 init_boot_a:1 init_boot_b:1; do
    _bn=/dev/block/loop6p${_bp#*:}
    [ -e $_bn ] || mknod -m 600 $_bn b $(tr : ' ' < /sys/class/block/${_bn##*/}/dev)
    ln -sf $_bn /dev/block/by-name/${_bp%:*}
  done
  log "hook: bootdisk on loop6 ($_bdi): $(ls /sys/class/block | grep loop6p | tr '\n' ' ')"
fi

# Google's first-start assistant (SKIP_SETUP in dessert.cfg): 1, also when the line is missing, hides its folders and the desktop opens at once;
# dessert_skip_setup in dessert.rc then says that the setup is done. No Google account is asked for that way, which phone features need. 0 = it runs.
if [ "${SKIP_SETUP:-1}" = 0 ]; then
  log "hook: SKIP_SETUP=0: Google's setup assistant runs"
else
  mkdir -p /tmp/no_setup
  for _sd in /new/product/priv-app/*[Ss]etup[Ww]izard* /new/system_ext/priv-app/*[Ss]etup[Ww]izard*; do
    [ ! -d "$_sd" ] || dessert_over /tmp/no_setup "$_sd" "setup assistant hidden: ${_sd#/new}"
  done
fi

# Maker and promotional apps (tested by tools/test_oem_apps.sh). Google's image is the ASUS Googlebook's: it carries the MyASUS and
# ASUS repair stubs (product/priv-app/MyAsusStub, AsusRepairGetInfoStub), which Play then updates to the full apps, and the Play Auto
# Install marker (product/app/Preloads_*, package android.autoinstalls.config.google.desktop) that makes Play install promoted apps
# after setup (Galaxy Book4 Pro report, 2026-12-21: MyASUS does nothing on a Samsung). ASUS_APPS in dessert.cfg: auto (default) =
# only on an ASUS laptop, 1 = always, 0 = never. PROMO_APPS: 1 (default, Google's behaviour) | 0 = no automatic app installs after setup.
# Hidden folders get an empty directory bound over them, as the SetupWizard above. A MyASUS that Play had already updated stays in
# /data as an ordinary app: dessert_oem_apps uninstalls it at boot_completed (oem_apps.sh). Apps Play already installed stay.
dessert_oem_app_dirs() { # NEW_ROOT: prints "dir package" for each image app folder to hide
  _oa=${ASUS_APPS:-auto}
  if [ "$_oa" = auto ]; then
    case "$(dessert_dmi sys_vendor)" in ASUSTeK*|ASUS*) _oa=1 ;; *) _oa=0 ;; esac
  fi
  if [ "$_oa" = 0 ]; then
    for _od in "$1"/product/priv-app/MyAsusStub* "$1"/system_ext/priv-app/MyAsusStub*; do
      [ -d "$_od" ] && echo "$_od com.asus.chromebook.myasus"
    done
    for _od in "$1"/product/priv-app/AsusRepairGetInfoStub* "$1"/system_ext/priv-app/AsusRepairGetInfoStub*; do
      [ -d "$_od" ] && echo "$_od com.asus.chromebook.repairgetinfo"
    done
  fi
  if [ "${PROMO_APPS:-1}" = 0 ]; then
    for _od in "$1"/product/app/Preloads_* "$1"/system_ext/app/Preloads_*; do
      [ -d "$_od" ] && echo "$_od android.autoinstalls.config.google.desktop"
    done
  fi
  return 0
}
DESSERT_OEM_PKGS=
mkdir -p /tmp/empty_oem
dessert_oem_app_dirs /new > /tmp/dessert_oem_dirs
while read -r _od _op; do
  [ -n "$_od" ] || continue
  if mount --bind /tmp/empty_oem "$_od"; then
    log "hook: hid ${_od#/new} ($_op; ASUS_APPS=${ASUS_APPS:-auto} PROMO_APPS=${PROMO_APPS:-1})"
    DESSERT_OEM_PKGS="$DESSERT_OEM_PKGS $_op"
  else
    log "hook: could not hide ${_od#/new}"
  fi
done < /tmp/dessert_oem_dirs
DESSERT_OEM_PKGS=${DESSERT_OEM_PKGS# }

# --- update hosts ---
# Google's own system updates cannot be installed here (no partitions for them), but Play services downloads them all the same, and the setup
# assistant waits for that forever (issue 24). BLOCK_OTA=1 (default) gives the servers they come from an address that leads nowhere, in
# /system/etc/hosts. android.googleapis.com stays reachable: signing in needs it. The names are from Google's list of network
# requirements (ota.googlezip.net and the ota-cacheN caches). On Google build 16833189 Play services' SystemUpdate found a package on
# ota.googlezip.net and retried it (payload metadata only; update_engine refused it), 8 times in a 2-minute boot (7320, 2026-12-04).
if [ "${BLOCK_OTA:-1}" != 0 ] && [ -f /new/system/etc/hosts ]; then
  cp /new/system/etc/hosts /tmp/hosts
  for _oh in ota ota-cache1 ota-cache2 ota-cache3; do printf '0.0.0.0 %s.googlezip.net\n:: %s.googlezip.net\n' $_oh $_oh; done >> /tmp/hosts
  chmod 644 /tmp/hosts
  dessert_over /tmp/hosts /new/system/etc/hosts "Google's update servers blocked (BLOCK_OTA=0 allows them)"
fi
# --- end update hosts ---

# BLOCK_OTA also hides the offer itself. Google's SetupWizard (SetupWizardPrebuilt, OtaCheckTask / CompatCheckinAndUpdate; class keg
# in build 16833189) shows its "System update" step when the first human user has both Gservices values update_url and
# update_required_setup from check-in, and the downgrade-OTA check needs the same two. The hosts block above only stops the
# download, so the wizard still asked (Latitude 5300, 2026-11-30). GoogleServicesFramework's GservicesProvider keeps a local
# "override" table that wins over check-in (update URI .../override; a null value deletes an override): an empty value for both
# makes the wizard log "OtaCheckTask finished: No OTA update available or required" and go on. Play services' own SystemUpdate
# reads the same keys. Written by a root service at boot_completed (root passes the provider's WRITE_GSERVICES check), retried
# while GSF starts, and kept in GSF's database. BLOCK_OTA=0 deletes the two overrides again. Log: logs/boot-N/gservices-ota.txt.
if [ "${BLOCK_OTA:-1}" != 0 ]; then DESSERT_GSERVICES_OTA_BIND="update_url:s: --bind update_required_setup:s:"
else DESSERT_GSERVICES_OTA_BIND="update_url:n: --bind update_required_setup:n:"; fi

# "crossystem" asks a Chromebook's firmware about the computer; ours answers for a PC.
[ -f $G/crossystem ] && dessert_over $G/crossystem /new/vendor/bin/crossystem "crossystem answers for a PC"

# Tablet mode (usb/tablet_mode.sh, log tablet-mode.txt), for computers whose keyboard folds away or comes off. Their built-in keyboard stays
# listed while it cannot be reached, so Android would never show the one on the screen. Settings in dessert.cfg:
#   TABLET_MODE=0                   nothing of this
#   TABLET_KEYBOARD=ime|unbind|0    show the keyboard on the screen by Android's own setting, or by taking the driver off the built-in one
#   TABLET_POINTER=unbind|0         take the driver off the PS/2 touchpad and pointing stick meanwhile. Default unbind, but 0 on a notebook of
#                                   which only a switch says so; and never without a touchscreen
# TABLET_EXT_KEYBOARD=desktop|0: desktop mode while the cover is off and a USB/Bluetooth keyboard is typed on.
# With the 7320's rotation trial it also undoes what Google's LaptopController does to the rotation settings.
# ROTATION_OVERRIDE=1 additionally sets config.override_forced_orient (read only by DisplayRotation.configure in
# services.jar: "default" then stops meaning fixed on a PC, for every display, external monitors included).
dessert_tablet_capable() { # SYSFS: prints what makes it one, fails for an ordinary laptop or desktop
  _td=$1/class/dmi/id
  case "$(cat "$_td/sys_vendor" "$_td/product_name" 2>/dev/null | tr '\n' '|')" in
    "Dell Inc.|Latitude 7320 Detachable|"|"Microsoft Corporation|Surface Pro 8|") cat "$_td/product_name"; return 0 ;;
  esac
  _tc=$(cat "$_td/chassis_type" 2>/dev/null)
  case $_tc in 30|31|32) echo "chassis type $_tc"; return 0 ;; esac      # tablet, convertible, detachable
  # Surfaces whose Aggregator reports the cover or the screen's posture (Pro 8, Pro 9 and later, Laptop Studio 1 and 2: Linux'
  # surface_aggregator_registry.c). Their switch gets its driver only after this script, so the ACPI name of the Aggregator says it.
  for _ts in MSHW0263 MSHW0343 MSHW0510 MSHW0583 MSHW0123 MSHW0360; do
    [ ! -e "$1/bus/acpi/devices/$_ts:00" ] || { echo "SW_TABLET_MODE of the Surface Aggregator ($_ts)"; return 0; }
  done
  # The switches an input device has are bits of a hexadecimal number, lowest last. "Tablet mode" (SW_TABLET_MODE) is number 1, worth 2.
  for _ts in "$1"/class/input/input*/capabilities/sw; do
    case "$(cat "$_ts" 2>/dev/null)" in
      *[2367aAbBeEfF]) _ts=${_ts%/capabilities/sw}; echo "SW_TABLET_MODE on $(cat "$_ts/name" 2>/dev/null)"; return 0 ;;
    esac
  done
  return 1
}
dessert_tablet_mode_config() {
  DESSERT_TABLET_MODE_START=
  DESSERT_TABLET_MODE_SERVICE=
  DESSERT_ROTATION_OVERRIDE_PROP=
  _tm_sys=${SYSFS:-/sys}
  _tm_why=$(dessert_tablet_capable $_tm_sys) || return 0
  if [ "${TABLET_MODE:-1}" = 0 ]; then
    log "hook: tablet mode helper disabled (TABLET_MODE=0)"
    return 0
  fi
  if [ ! -f "$G/tablet_mode.sh" ]; then
    log "hook: tablet mode helper missing ($G/tablet_mode.sh)"
    return 0
  fi
  # Chromebooks (DMI sys_vendor Google): the folded-back keyboard is the EC's i8042 one, still typing; ime-inhibit also mutes it.
  _tm_kdef=ime
  [ "$(cat /sys/class/dmi/id/sys_vendor 2>/dev/null)" = Google ] && _tm_kdef=ime-inhibit
  case "${TABLET_KEYBOARD:-$_tm_kdef}" in
    ime|ime-inhibit|unbind|0) _tm_kbd=${TABLET_KEYBOARD:-$_tm_kdef} ;;
    *) log "hook: TABLET_KEYBOARD=$TABLET_KEYBOARD unknown, using ime"; _tm_kbd=ime ;;
  esac
  # Some notebooks' firmware says "tablet mode" by mistake. If that switch is all there is, their touchpad stays on.
  _tm_ptr=unbind; case $_tm_why in SW_TABLET_MODE*) _tm_ptr=0 ;; esac
  case ${TABLET_POINTER:-default} in
    default) ;;
    unbind|0) _tm_ptr=$TABLET_POINTER ;;
    *) log "hook: TABLET_POINTER=$TABLET_POINTER unknown, using $_tm_ptr" ;;
  esac
  case "${TABLET_EXT_KEYBOARD:-desktop}" in
    desktop|0) _tm_ext=${TABLET_EXT_KEYBOARD:-desktop} ;;
    *) log "hook: TABLET_EXT_KEYBOARD=$TABLET_EXT_KEYBOARD unknown, using desktop"; _tm_ext=desktop ;;
  esac
  _tm_rot=0
  [ "${DESSERT_SENSOR_ROTATION_POLICY_SELECTED:-0}" = 1 ] && _tm_rot=1
  if [ "$_tm_rot" = 1 ] && [ "${ROTATION_OVERRIDE:-0}" = 1 ]; then
    DESSERT_ROTATION_OVERRIDE_PROP="    setprop config.override_forced_orient true"
  fi
  DESSERT_TABLET_MODE_START="    start dessert_tablet_mode"
  DESSERT_TABLET_MODE_SERVICE="service dessert_tablet_mode /system/bin/sh /postinstall/dessert/tablet_mode.sh /postinstall/dessert/logs/boot-$N/tablet-mode.txt $_tm_rot $_tm_kbd $_tm_ptr $_tm_ext
    user root
    group root input
    seclabel u:r:shell:s0
    oneshot
    disabled"
  log "hook: tablet mode helper queued ($_tm_why; rotation=$_tm_rot keyboard=$_tm_kbd pointer=$_tm_ptr external_keyboard=$_tm_ext override_forced_orient=${ROTATION_OVERRIDE:-0})"
}

# --- virtual lid (tested by tools/test_virtual_lid.sh) ---
# Android's desktop mode asks whether the lid is open. A desktop PC has no lid, nobody answers, and Android takes that for closed: it switches
# off one of the monitors, as on a folded laptop at a desk (issue 105). So a PC without a lid gets one that is always open: Android's own
# program "uinput" makes an input device that has nothing but this switch, before the system server starts.
# VIRTUAL_LID in dessert.cfg: 1 always, 0 never, else by itself.

# Why this computer needs one; nothing if it does not
dessert_lid_reason() {
  _lid_sys=${SYSFS:-/sys}
  # The switches of an input device are a number in hex whose last bit is the lid
  if grep -qi '^B: SW=.*[13579bdf]$' "${DESSERT_INPUT_DEVICES:-/proc/bus/input/devices}" 2>/dev/null; then return; fi
  _lid_sockets=$(cd "$_lid_sys/class/drm" 2>/dev/null && ls -d card*-* 2>/dev/null | grep -v Writeback) ||
    { log "hook: virtual lid: no screen sockets, so left alone"; return; }
  # What the maker says this is (SMBIOS): 3-7 desktop or tower, 13 all-in-one, 15 and 16 small ones, 17, 23 and 24 servers, 35 mini, 36 stick.
  # That counts more than the sockets: some desktops have one for a built-in screen and no screen on it.
  _lid_type=$(cat "$_lid_sys/class/dmi/id/chassis_type" 2>/dev/null)
  case " 3 4 5 6 7 13 15 16 17 23 24 35 36 " in *" ${_lid_type:-none} "*) echo "a desktop (chassis type $_lid_type)"; return;; esac
  echo "$_lid_sockets" | grep -qE 'eDP|LVDS|DSI' || echo "no built-in screen"
}

dessert_virtual_lid_config() {
  DESSERT_VIRTUAL_LID_START= DESSERT_VIRTUAL_LID_SERVICE=
  case ${VIRTUAL_LID:-auto} in
    0) return;;
    1) _lid_why="VIRTUAL_LID=1";;
    auto) _lid_why=$(dessert_lid_reason);;
    *) log "hook: VIRTUAL_LID=$VIRTUAL_LID means nothing (1, 0 or auto): auto"; _lid_why=$(dessert_lid_reason);;
  esac
  [ -n "$_lid_why" ] || return 0
  _lid_file=${DESSERT_VIRTUAL_LID_JSON:-/dev/dessert-virtual-lid.json}      # stage0's /dev becomes Android's
  # event type 5 is a switch, switch 0 the lid; a new one is open
  if [ ! -f "${DESSERT_NEW_ROOT:-/new}/system/bin/uinput" ] || ! cat > "$_lid_file" <<'LID'
{"id": 1, "command": "register", "name": "Dessert lid", "vid": 6353, "pid": 1, "bus": "host",
 "configuration": [{"type": "UI_SET_EVBIT", "data": [5]}, {"type": "UI_SET_SWBIT", "data": [0]}]}
LID
  then
    log "hook: virtual lid: wanted ($_lid_why), but there is no uinput program or no place for its file"
    return 0
  fi 2>/dev/null
  chmod 644 "$_lid_file"
  DESSERT_VIRTUAL_LID_START="    start dessert_virtual_lid"
  # The device is there as long as uinput waits for more commands: sleep never sends one
  DESSERT_VIRTUAL_LID_SERVICE="service dessert_virtual_lid /system/bin/sh -c \"{ cat /dev/dessert-virtual-lid.json; exec sleep 2000000000; } | /system/bin/uinput - >/postinstall/dessert/logs/boot-$N/virtual-lid.txt 2>&1\"
    disabled
    user root
    group root input
    seclabel u:r:shell:s0"
  log "hook: virtual lid: $_lid_why"
}
# --- end virtual lid ---

# --- cpu limits (tested by tools/test_cpu_limits.sh) ---
# CPU_MAX_, CPU_TURBO_ and CPU_EPP_ with BATTERY or AC (dessert.cfg), for optimize.sh dessert_cpu_limits. Anything unknown counts as auto. With
# all six on auto there is no property and no service.
dessert_cpu_limits_set() { # MAX TURBO EPP -> the checked set
  case "$1" in 30|40|50|60|70|80|90) _lm=$1 ;; *) _lm=auto ;; esac
  case "$2" in off) _lt=off ;; *) _lt=auto ;; esac
  case "$3" in performance|balance_performance|balance_power|power) _le=$3 ;; *) _le=auto ;; esac
  echo "$_lm $_lt $_le"
}
dessert_cpu_limits_config() {
  DESSERT_CPU_LIMITS_RC=
  DESSERT_CPU_BATTERY=$(dessert_cpu_limits_set "${CPU_MAX_BATTERY:-}" "${CPU_TURBO_BATTERY:-}" "${CPU_EPP_BATTERY:-}")
  DESSERT_CPU_AC=$(dessert_cpu_limits_set "${CPU_MAX_AC:-}" "${CPU_TURBO_AC:-}" "${CPU_EPP_AC:-}")
  [ "$DESSERT_CPU_BATTERY/$DESSERT_CPU_AC" = "auto auto auto/auto auto auto" ] && return 0
  DESSERT_CPU_LIMITS_RC="# The user's CPU limits (optimize.sh cpu-limits), after powertool's boot-time default; waits for the charger to be plugged in or out
service dessert_cpu_limits /system/bin/sh /postinstall/dessert/optimize.sh cpu-limits watch
    user root
    group root
    seclabel u:r:shell:s0
    disabled

on property:vendor.powertool.init=1
    start dessert_cpu_limits"
  log "hook: CPU limits: battery '$DESSERT_CPU_BATTERY', plugged in '$DESSERT_CPU_AC' (max turbo EPP)"
}
dessert_cpu_limits_props() { # build.prop lines
  [ -n "${DESSERT_CPU_LIMITS_RC:-}" ] || return 0
  echo "ro.dessert.cpu_limits_battery=$DESSERT_CPU_BATTERY"
  echo "ro.dessert.cpu_limits_ac=$DESSERT_CPU_AC"
}
# --- end cpu limits ---
# --- slow disk (tested by tools/test_slow_disk.sh) ---
# On a disk that turns, Android's time limits are too short: an Acer with a 5400 rpm disk needed 7 minutes to start, Android's watchdog restarted
# the system in the middle, and Chrome was "not responding" again and again (report b8eca950, 2026-12-29). There Android gets three times as long
# (ro.hw_timeout_multiplier, which its watchdog, "not responding" and broadcasts multiply their limits with), and the BFQ scheduler lets the app in front
# read before what works in the background. The kernel calls many USB sticks turning disks too; they are as slow. SLOW_DISK=1/0 decides by hand.
dessert_slow_disk() { # DEVICE of our volume
  DESSERT_SLOW_DISK=0
  _sl=$(readlink -f "${SYSFS:-/sys}/class/block/${1##*/}" 2>/dev/null)
  [ -n "${1:-}" ] && [ -n "$_sl" ] && [ -d "$_sl" ] || return 0
  [ -f "$_sl/partition" ] && _sl=${_sl%/*}
  case "${SLOW_DISK:-auto}" in
    1) ;;
    0) return 0 ;;
    *) [ "$(cat "$_sl/queue/rotational" 2>/dev/null)" = 1 ] || return 0 ;;
  esac
  DESSERT_SLOW_DISK=1
  echo bfq > "$_sl/queue/scheduler" 2>/dev/null
  log "hook: slow disk ${_sl##*/}: Android waits three times as long, scheduler $(cat "$_sl/queue/scheduler" 2>/dev/null)"
}
dessert_slow_disk_props() { # build.prop lines
  [ "${DESSERT_SLOW_DISK:-0}" != 1 ] || echo "ro.hw_timeout_multiplier=3"
}
# --- end slow disk ---
# --- pctool (tools/pctool/dessert_pctool.c; tested by tools/test_pctool.sh) ---
# Fn keys: laptop keys the kernel does not know (brightness, microphone mute, display switch...) get their names from systemd's keyboard
# database, as on Linux desktops. In stage0, so Android already finds them when it opens the keyboard. The 7320 Detachable is left as it
# is (its keys work; dessert-volkeys.ko) unless FN_KEYS=force. FN_KEYS=0 turns it off everywhere.
dessert_fn_keys() {
  _fk=$G/installer/bin/dessert-pctool
  case "${FN_KEYS:-1}" in
    0) log "hook: Fn keys: database off (FN_KEYS=0)"; return 0 ;;
    force) ;;
    *) [ "$(cat "${SYSFS:-/sys}/class/dmi/id/product_name" 2>/dev/null)" = "Latitude 7320 Detachable" ] && return 0 ;;
  esac
  [ -x "$_fk" ] && [ -f "$G/installer/hwdb/60-keyboard.hwdb" ] || { log "hook: Fn keys: dessert-pctool or its database is missing"; return 0; }
  "$_fk" keymap "$G/installer/hwdb/60-keyboard.hwdb" 2>&1 | while read -r _fl; do log "hook: Fn keys: $_fl"; done
}
# In Android (log logs/boot-N/pctool.txt): airplane, Wi-Fi and Bluetooth keys switch Android's own setting (RADIO_KEYS=0: off), and
# PANEL_POWER_SAVING=1 turns on amdgpu's panel power saving on battery.
dessert_pctool_config() {
  DESSERT_PCTOOL_START=
  DESSERT_PCTOOL_SERVICE=
  _pt=
  [ "${RADIO_KEYS:-1}" = 0 ] || _pt="$_pt radio"
  [ "${PANEL_POWER_SAVING:-0}" = 1 ] && _pt="$_pt panel"
  [ -n "$_pt" ] || return 0
  [ -x "$G/installer/bin/dessert-pctool" ] || { log "hook: radio keys: dessert/installer/bin/dessert-pctool is missing"; return 0; }
  DESSERT_PCTOOL_START="    start dessert_pctool"
  DESSERT_PCTOOL_SERVICE="service dessert_pctool /system/bin/sh -c \"exec /postinstall/dessert/installer/bin/dessert-pctool daemon /postinstall/dessert/optimize.sh$_pt > /postinstall/dessert/logs/boot-$N/pctool.txt 2>&1\"
    user root
    group root input
    seclabel u:r:shell:s0
    disabled"
  log "hook: pctool:$_pt"
}
# --- end pctool ---

# System updater (usb/sysupdate.sh, docs/system-update.md). Two optional parts of dessert.rc:
#  - while an update is being tried (dessert/update/state says phase=trying): mark that Android was reached (stage0 then never rolls a new
#    Google build back on its own, /data may be upgraded) and, a minute after boot_completed, record the boot as good (update/boot-ok).
#  - when dessert/dessert86-updater.apk is on the volume: install the app at boot_completed, and the root service the app talks to. The app
#    sets sys.dessert86.sysupdate; the service reads the request from the app's private folder (sysupdate.sh request). Explicit seclabel
#    (init refuses a service without one); no "$" in these lines (init would read it as a property).
dessert_sysupdate_rc() {
  DESSERT_SYSUPDATE_RC=; DESSERT_SYSUPDATE_START=
  [ -f "$G/sysupdate.sh" ] || return 0
  if [ -f "$G/update/state" ] && grep -qx 'phase=trying' "$G/update/state" 2>/dev/null; then
    sed -n 's/^set=//p' "$G/update/state" > "$G/update/android-started" 2>/dev/null; sync
    DESSERT_SYSUPDATE_RC="service dessert_sysupdate_ok /postinstall/busybox sh /postinstall/dessert/sysupdate.sh boot-ok /postinstall/dessert
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled
"
    DESSERT_SYSUPDATE_START="    start dessert_sysupdate_ok"
    log "hook: sysupdate: trying set $(sed -n 's/^seq=//p' "$G/update/state") (try $(sed -n 's/^tries=//p' "$G/update/state")); boot-ok service queued"
  fi
  if [ -f "$G/dessert86-updater.apk" ]; then
    DESSERT_SYSUPDATE_RC="$DESSERT_SYSUPDATE_RC
service dessert_updater_install /postinstall/busybox sh /postinstall/dessert/sysupdate.sh install-app /postinstall/dessert $N
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

service dessert_sysupdate_req /postinstall/busybox sh /postinstall/dessert/sysupdate.sh request
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

on property:sys.dessert86.sysupdate=*
    start dessert_sysupdate_req
"
    DESSERT_SYSUPDATE_START="$DESSERT_SYSUPDATE_START
    start dessert_updater_install"
    log "hook: sysupdate: updater app service queued (dessert86-updater.apk)"
  fi
}

# --- ath11k Wi-Fi ---
# Qualcomm's Wi-Fi 6 cards (ath11k: QCA6390 in the Dell XPS 13 9310) lose the connection when they save power: access points then throw them out
# ("DISASSOC_LOW_ACK") and the key exchange times out, more so because Google's settings make them look for a better access point all the time.
# So: no sleep states of their PCIe link, no search while connected, no power save (Android switches that on again, hence every 15 s).
# WIFI_COUNTRY also goes to the driver. NEWROOT=, DESSERT_PROC_MODULES=, DESSERT_SYS_PCI= and DESSERT_TMP= are for tests.
dessert_ath11k_wifi_tuning() {
  DESSERT_ATH11K_PS_RC=
  grep -qs '^ath11k_pci ' "${DESSERT_PROC_MODULES:-/proc/modules}" || return 0
  for _ak in "${DESSERT_SYS_PCI:-/sys/bus/pci}"/drivers/ath11k_pci/*/link; do
    [ -d "$_ak" ] || continue
    for _al in "$_ak"/l1*; do [ -w "$_al" ] && echo 0 > "$_al"; done
    echo on > "${_ak%/link}/power/control"
    _ak=${_ak%/link}; log "hook: ath11k: PCIe power saving off for ${_ak##*/}"
  done
  _ac=${NEWROOT:-/new}/vendor/etc/wifi _at=${DESSERT_TMP:-/tmp}
  if [ -f "$_ac/wpa_supplicant.conf" ]; then
    sed 's/^\(android_force_roaming_enabled\|bgscan_enabled\)=1$/\1=0/' "$_ac/wpa_supplicant.conf" > "$_at/wpa_supplicant.conf"
    dessert_over "$_at/wpa_supplicant.conf" "$_ac/wpa_supplicant.conf" "ath11k: no forced roaming"
  fi
  if [ -f "$_ac/wpa_supplicant_overlay.conf" ]; then
    sed '/^bgscan=/d' "$_ac/wpa_supplicant_overlay.conf" > "$_at/wpa_supplicant_overlay.conf"
    dessert_over "$_at/wpa_supplicant_overlay.conf" "$_ac/wpa_supplicant_overlay.conf" "ath11k: no search while connected"
  fi
  _ai=/vendor/bin/iw _ar=
  case ${WIFI_COUNTRY:-} in [A-Z][A-Z]) _ar="$_ai reg set $WIFI_COUNTRY; " ;; esac
  DESSERT_ATH11K_PS_RC="service dessert_ath11k_ps /system/bin/sh -c \"${_ar}while :; do $_ai dev wlan0 set power_save off; sleep 15; done > /dev/null 2>&1\"
    user root
    group net_admin
    seclabel u:r:shell:s0
    disabled
on property:init.svc.wpa_supplicant=running
    start dessert_ath11k_ps
on property:init.svc.wpa_supplicant_mainline=running
    start dessert_ath11k_ps
on property:sys.boot_completed=1
    exec_background - root root -- /system/bin/settings put global wifi_scan_always_enabled 0"
}
# --- end ath11k Wi-Fi ---

# Bundled third-party APKs (dessert/apps/*.apk, usb/apps_install.sh): install them with pm at boot_completed when the
# folder holds any apk. Root init service (explicit seclabel; init refuses a service without one), oneshot/disabled,
# started from the on property:sys.boot_completed=1 block below. No "$" in these .rc lines (init reads it as a property).
dessert_apps_rc() {
  DESSERT_APPS_RC=; DESSERT_APPS_START=
  [ -f "$G/apps_install.sh" ] || return 0
  set -- "$G/apps"/*.apk
  [ -e "$1" ] || return 0
  DESSERT_APPS_RC="service dessert_apps_install /postinstall/busybox sh /postinstall/dessert/apps_install.sh /postinstall/dessert $N
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled
"
  DESSERT_APPS_START="    start dessert_apps_install"
  log "hook: bundled apps install service queued ($(ls "$G/apps"/*.apk 2>/dev/null | wc -l | tr -d ' ') apk)"
}

# PC Cast (pc-cast/, docs/superpowers/specs/2026-12-31-pc-cast-design.md): cast this screen to a phone and let the phone
# drive it. When dessert/pc-cast.apk and dessert/pc-cast-uinput-helper are on the volume: at boot_completed, install the
# unprivileged laptop app with pm and launch the root uinput helper it talks to (pccast_install.sh does both). Root init
# service (explicit seclabel; init refuses a service without one), oneshot/disabled, started from the on
# property:sys.boot_completed=1 block below. No "$" in these .rc lines (init reads it as a property).
dessert_pccast_rc() {
  DESSERT_PCCAST_RC=; DESSERT_PCCAST_START=
  [ -f "$G/pccast_install.sh" ] || return 0
  [ -s "$G/pc-cast.apk" ] && [ -s "$G/pc-cast-uinput-helper" ] || return 0
  [ "${PC_CAST:-0}" = 1 ] || { log "hook: pccast: off (PC_CAST=0, beta)"; return 0; }
  DESSERT_PCCAST_RC="service dessert_pccast_install /postinstall/busybox sh /postinstall/dessert/pccast_install.sh /postinstall/dessert $N
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled
"
  DESSERT_PCCAST_START="    start dessert_pccast_install"
  log "hook: PC Cast install/helper service queued (pc-cast.apk)"
}

# --- gamebar service (tools/test_gamebar.sh) ---
# Dessert Game Bar's helper (gamebar-app/, usb/gamebar_prep.sh): a process of the shell user that injects the game keys' touches
# for the installed app (apps_install.sh installs it from apps/dessert-gamebar.apk). dessert_gamebar_prep (root, oneshot) copies
# the APK to /data/dessert-gamebar/helper.apk and starts dessert_gamebar, which runs the helper from that copy and is restarted by
# init. GAMEBAR=0 in dessert.cfg: no helper (the bar still works, game keys do not). No "$" in these .rc lines.
# init starts a shell, and that the helper: Zygisk Next (a KernelSU module) takes over every app_process that init itself starts, because that is
# normally Android's zygote. It took the helper too, which then crashed every 10 seconds (report a4e76ed7, 2026-12-29).
dessert_gamebar_rc() {
  DESSERT_GAMEBAR_RC=; DESSERT_GAMEBAR_START=
  [ -f "$G/apps/dessert-gamebar.apk" ] && [ -f "$G/gamebar_prep.sh" ] || return 0
  [ "${GAMEBAR:-1}" = 0 ] && { log "hook: gamebar: helper off (GAMEBAR=0)"; return 0; }
  DESSERT_GAMEBAR_RC="service dessert_gamebar_prep /postinstall/busybox sh /postinstall/dessert/gamebar_prep.sh /postinstall/dessert $N
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

service dessert_gamebar /system/bin/sh -c \"exec /system/bin/app_process -Djava.class.path=/data/dessert-gamebar/helper.apk /system/bin --nice-name=dessert_gamebar org.dessert86.gamebar.helper.HelperMain\"
    user shell
    group shell input
    seclabel u:r:shell:s0
    disabled
"
  DESSERT_GAMEBAR_START="    start dessert_gamebar_prep"
  log "hook: gamebar helper service queued"
}
# --- end gamebar service ---

# --- icons service (tools/test_icons.sh) ---
# Icon packs (Dessert Toolbox > Settings > General > Icon pack; usb/icons.sh, usb/icon-tool.jar). The Toolbox's root service applies a pack;
# this service only waits for apps that are installed, updated or removed later. It ends at once when nobody chose a pack.
dessert_icons_rc() {
  DESSERT_ICONS_RC=; DESSERT_ICONS_START=
  [ -f "$G/icons.sh" ] && [ -f "$G/icon-tool.jar" ] || return 0
  DESSERT_ICONS_RC="service dessert_icons /postinstall/busybox sh /postinstall/dessert/icons.sh watch
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled
"
  DESSERT_ICONS_START="    start dessert_icons"
}
# --- end icons service ---

# --- Pixel Slate keyboard and sleep ---
# Match the product name reported by the Slate, even on firmware with a different board name.
dessert_pixel_slate() {
  [ "$(dessert_dmi sys_vendor)" = Google ] && [ "$(dessert_dmi product_name)" = Nocturne ]
}

# Use the Android key names from this release's Generic.kl. Keep F-keys with no equivalent.
dessert_slate_layout() {
  awk '
    BEGIN { split("158 173 372 120 224 225 164 113 114 115", key, " ") }
    { line[NR] = $0 }
    $1 == "key" && $2 ~ /^[0-9]+$/ {
      name[$2] = $3
      if ($2 >= 59 && $2 <= 68) pos[NR] = $2
    }
    END {
      for (i=1; i<=NR; i++) {
        k=pos[i]
        if (k && name[key[k-58]] != "") print "key " k " " name[key[k-58]]
        else print line[i]
      }
    }' "$1"
}

# Both deep and s2idle have failed to resume. Automatic keeps the display and lid controls usable.
dessert_slate_sleep_rc() {
  case "$1" in
    light|1) echo "    write /sys/module/printk/parameters/console_suspend Y" ;;
    *) echo "    write /sys/power/wake_lock dessert-slate-nosuspend" ;;
  esac
}
# --- end Pixel Slate keyboard and sleep ---

# --- Android's side: the volume at /postinstall and our services (dessert.rc) ---
# init's copy builtin refuses a source file that is group- or world-writable ("Skipping insecure file"), which every file on the
# FAT DESSERT partition is: until 2026-12-21 no touchpad IDC, Surface IDC or keyboard-wake layout was ever installed (reports
# bb527efb boot-10, 60821991 boot-111). dessert_init_write_rc FILE DEST prints an init "write DEST CONTENT" line instead. CONTENT
# is unquoted: init's tokenizer turns \n into a newline, "\ " into a space and \t into a tab there; '$' is doubled because init
# expands property references in builtin arguments, '"' is escaped so it does not open a quoted string. Comment and empty lines go.
dessert_init_write_rc() {
  printf '    write %s ' "$2"
  sed -e '/^[[:space:]]*#/d' -e 's/[[:space:]]*$//' -e '/^$/d' "$1" |
    sed -e 's/\\/\\\\/g' -e 's/\$/$$/g' -e 's/"/\\"/g' -e 's/ /\\ /g' -e 's/\t/\\t/g' |
    awk '{ printf "%s\\n", $0 } END { printf "\n" }'
}

dessert_touchpad_event() { # /dev/input/eventN of the touchpad vendor:product $1, or nothing. INPUTS= is for tests.
  awk -v want=$1 -F '[ =]' '/^I:/ { id = tolower($5 ":" $7); pad = 0 } /^N:/ { pad = tolower($0) ~ /touchpad|trackpad/ }
    /^H:/ && pad && id == want { for (i = 1; i <= NF; i++) if ($i ~ /^event[0-9]+$/) { print "/dev/input/" $i; exit } }' ${INPUTS:-/proc/bus/input/devices}
}

dessert_touchpads() { # vendor:product, as in the names of Android's IDC files, of each touchpad that is not on USB (bus 3). INPUTS= is for tests.
  awk -F '[ =]' '/^I:/ { bus = $3; id = tolower($5 ":" $7) }
    /^N:/ && bus != "0003" && tolower($0) ~ /touchpad|trackpad/ { print id }' ${INPUTS:-/proc/bus/input/devices} | sort -u
}

# What Android's gesture code should know about a touchpad: IDC lines for vendor:product $1, or nothing.
dessert_touchpad_lines() {
  # Without this a flick of 40 to 160 ms is lost, see dessert_idc
  [ "${TOUCHPAD_FLICK:-1}" = 0 ] || printf '%s\n' 'gestureProp.Change_Timeout = 0.02' 'gestureProp.Drumroll_Suppression_Enable = 0'
  # A resting finger never lies quite still, and the pointer trembled with it: the pointer moves only when the finger leaves a box of 1 mm.
  [ "${TOUCHPAD_STEADY:-1}" = 0 ] || printf '%s\n' 'gestureProp.Box_Width = 1.0' 'gestureProp.Box_Height = 1.0'
  case $1 in
    04f3:323b)
      # HP Elite Dragonfly Chromebook (redrix), an Elan touchpad that measures force: taps were not taken. The first two are from ChromeOS'
      # own settings for it (xorg-conf, 50-touchpad-cmt-brya.conf). The others were found on that laptop by jprorikon and A white wall: force
      # to pressure, the lightest tap, and limits so high that a firm press is neither a palm nor a jump.
      printf 'gestureProp.%s\n' 'Compute_Surface_Area_from_Pressure = 0' 'Max_Finger_Stationary_Speed = 50.0' \
        'Pressure_Calibration_Offset = 0.0' 'Pressure_Calibration_Slope = 3.1416' 'Tap_Minimum_Pressure = 10.0' 'Palm_Pressure = 20000.0' \
        'Max_Allowed_Pressure_Change_Per_Sec = 1000000.0' 'Max_Hysteresis_Pressure_Per_Sec = 1000000.0' ;;
    0002:000e)
      # Elantech touchpads on the old PS/2 connection (ThinkPad T14s Gen 1 AMD and others). They report little pressure: Linux counts a touch
      # from 10, Android a tap only from 25. And they measure a finger in steps of about 4.3 mm: four are normal, but five already were a
      # palm (limit 21.2 mm). The TrackPoint of such a laptop has the same numbers and takes no notice. Values found by CapivaOS (issue 748).
      printf 'gestureProp.%s\n' 'Tap_Minimum_Pressure = 10.0' 'Palm_Width = 29.0' ;;
  esac
}

# USB match-on-chip fingerprint sensors dessert_fp drives: Goodix 27c6:6384, 27c6:6f94 (MagicBook 14 2026) and the
# other models that speak the same protocol and learn a finger in 12 touches (as fingerprint/goodix.h; 633c = XPS 13 9350; only 6384 and 6f94 were tried),
# FocalTech 2808:a99a and 2808:6553 (Galaxy Book4) (focaltech.h); Validity/Synaptics 9x 138a:0090/0092/0097/009d, 06cb:009a (validity.h, ThinkPad T470-era; 0092 = HP);
# Synaptics Prometheus 06cb:00c4 runs dessert_fp_syna (synaptics.h); Goodix 27c6:533c (XPS 13 9310, host-side matching)
# runs dessert_fp_533c (fingerprint/gm168sec, Milan matcher); Broadcom ControlVault 3 0a5c:5843 (Latitude 5420) runs dessert_fp_cv3
# (controlvault.h; works on a 5420, report dessert86-3cda8f87).
# USBDEVS is for regression tests.
dessert_goodix_fp() {
  for d in ${USBDEVS:-/sys/bus/usb/devices}/*; do
    _gfp="$(cat "$d/idVendor" 2>/dev/null):$(cat "$d/idProduct" 2>/dev/null)"
    case "$_gfp" in
      27c6:6014|27c6:6090|27c6:6092|27c6:6094|27c6:609a|27c6:609c|27c6:60a2|27c6:60a4|27c6:60bc|27c6:60c2|\
      27c6:6304|27c6:631c|27c6:633c|27c6:634c|27c6:6382|27c6:6384|27c6:639c|27c6:63ac|27c6:63bc|27c6:63cc|\
      27c6:6496|27c6:650a|27c6:650c|27c6:6582|27c6:659a|27c6:65ba|27c6:6890|27c6:6984|27c6:6a94|\
      27c6:6f94|27c6:533c|2808:a99a|2808:6553|06cb:00c4|0a5c:5843|138a:0090|138a:0092|138a:0097|138a:009d|06cb:009a) echo "$_gfp"; return ;;
    esac
  done
}

# Android must not be able to change the dessert volume. stage0_init.sh mounts it umask=000 (every file and directory 0777) and SELinux is
# permissive, while Android runs root code from it: dessert_fp, soft_gk, the diag scripts, apex_patch.sh, and hook.sh and dessert.cfg on the next
# boot. So any app could get root. vfat permissions belong to the superblock and a vfat remount ignores uid/gid/umask (HANDOFF.md 2026-11-18),
# so they can only change in stage0_init.sh (a kernel rebuild). Here, per mount, Android gets:
#   /postinstall              the volume, read-only, nosuid, nodev (a bind remount: stage0's /dessert, which the FAT shutdown watcher and the
#                             kmsg copier use, stays writable). exec stays: dessert_fp, soft_gk and the camera tools run from it.
#   /postinstall/dessert/logs    a 64 KB tmpfs, mode 0700 root: without CAP_DAC_OVERRIDE (apps, system_server) nothing can look inside.
#   .../logs/boot-N           this boot's log directory ($L), read-write, nosuid, nodev, noexec. Every writer in Android is a root service.
# Root keeps full access to the rest in a mount namespace of its own (apps never see it writable):
#   unshare -m sh -c 'mount -o remount,bind,rw /postinstall && ...'
# POSTINSTALL_RW=1 in dessert.cfg keeps the old world-writable /postinstall (debug only: any app can then get root).
# PI = Android's /postinstall (/new/postinstall), LOGDIR = $L, N = boot number. Sets DESSERT_LOGS_PRIVATE=1 when only root can reach logs/boot-N.
# Lines start with "POSTINSTALL:" in stage0-dmesg.txt; "POSTINSTALL-RW" means apps can write something.
# The system updater's way to write the volume from Android (usb/sysupdate.sh su_stick_rw: stage, cancel, boot-ok): /dev/dessert-rw/stick,
# stage0's /dessert read-write (nosuid, nodev, noexec) inside /dev/dessert-rw, a 0700 root directory on /dev's tmpfs: apps and system_server
# (no CAP_DAC_OVERRIDE) cannot go in. The bind's own root is the FAT's umask=000 root directory, so the 0700 directory must stay above
# it, never be the mount point. /dev moves into Android with its mounts (as /dev/dessert-system-log). Without it sysupdate.sh falls back
# to a mount namespace of its own. DESSERT_DEV and DESSERT_VOL are only for tests.
dessert_root_rw() {
  _rd=${DESSERT_DEV:-/dev}/dessert-rw
  if { [ -d "$_rd" ] || mkdir -m 0700 "$_rd"; } && chown 0:0 "$_rd" && chmod 0700 "$_rd" && { [ -d "$_rd/stick" ] || mkdir "$_rd/stick"; } &&
     mount --bind "${DESSERT_VOL:-/dessert}" "$_rd/stick"; then
    mount -o remount,bind,nosuid,nodev,noexec "$_rd/stick" 2>/dev/null || log "hook: POSTINSTALL: /dev/dessert-rw/stick stays suid/dev/exec (remount failed)"
    log "hook: POSTINSTALL: the system updater writes the volume through /dev/dessert-rw/stick (root only)"
    return 0
  fi
  log "hook: POSTINSTALL: /dev/dessert-rw/stick FAILED: the system updater falls back to a mount namespace of its own"
  return 1
}

dessert_postinstall_lockdown() { # PI LOGDIR N
  DESSERT_LOGS_PRIVATE=0
  if [ "${POSTINSTALL_RW:-0}" = 1 ]; then
    log "hook: POSTINSTALL-RW: /postinstall left writable for every app (POSTINSTALL_RW=1 in dessert.cfg; any app can get root; debug only)"
    return 0
  fi
  if ! mount -o remount,bind,ro,nosuid,nodev "$1"; then
    log "hook: POSTINSTALL-RW: read-only remount of /postinstall FAILED: every app can write dessert/ (and get root)"
    return 1
  fi
  dessert_root_rw
  _pl=$1/dessert/logs/boot-$3
  if mount -t tmpfs -o mode=0700,size=64k,nosuid,nodev,noexec dessert-logs "$1/dessert/logs"; then
    if mkdir -m 0700 "$_pl" && mount --bind "$2" "$_pl"; then
      DESSERT_LOGS_PRIVATE=1
      mount -o remount,bind,nosuid,nodev,noexec "$_pl" || log "hook: POSTINSTALL: logs/boot-$3 stays exec (noexec remount failed)"
      log "hook: POSTINSTALL: /postinstall read-only for Android; logs/boot-$3 writable by root only"
      return 0
    fi
    umount "$1/dessert/logs" 2>/dev/null
  fi
  # No root-only gateway: this boot's log directory directly (on the FAT's logs/boot-N); apps can write log files, nothing else.
  if mount --bind "$2" "$_pl"; then
    mount -o remount,bind,nosuid,nodev,noexec "$_pl" 2>/dev/null
    log "hook: POSTINSTALL-RW: /postinstall read-only, but the root-only logs gateway FAILED: apps can write logs/boot-$3"
    return 0
  fi
  log "hook: POSTINSTALL: /postinstall read-only, logs/boot-$3 bind FAILED: no logcat or diag logs from Android this boot"
  return 1
}

# Log file for a service that runs as uid system (dessert_fp appends fingerprint.txt itself; it is the only non-root writer). logs/boot-N is
# root-only (above), and vfat has no per-file owner, so the service gets that one file through /dev/dessert-system-log (mode 0500, owner
# system: it can open the file, O_CREAT included, but not create others): a bind of $L/NAME. Only system and root can reach it, nothing
# else of the volume is writable for them, and the lines still land
# in logs/boot-N/NAME. /dev moves into Android with its mounts (stage0's mount --move). Prints the path to give the service: the logs path
# itself when the logs are not root-only (POSTINSTALL_RW=1 or a fallback) or when the bind fails (then the service logs to logcat only).
# DESSERT_DEV is only for tests.
dessert_system_log() { # NAME
  _sd=${DESSERT_DEV:-/dev}/dessert-system-log
  if [ "${DESSERT_LOGS_PRIVATE:-0}" = 1 ]; then
    if { [ -d "$_sd" ] || mkdir -m 0700 "$_sd"; } && : >> "$L/$1" && : >> "$_sd/$1" && mount --bind "$L/$1" "$_sd/$1" &&
       chmod 0500 "$_sd" && chown 1000:1000 "$_sd"; then
      mount -o remount,bind,nosuid,nodev,noexec "$_sd/$1" 2>/dev/null
      log "hook: POSTINSTALL: logs/boot-$N/$1 writable by system through /dev/dessert-system-log/$1"
      echo "/dev/dessert-system-log/$1"
      return 0
    fi
    log "hook: POSTINSTALL: /dev/dessert-system-log/$1 bind FAILED: that service's file log stays empty (logcat only)"
  fi
  echo "/postinstall/dessert/logs/boot-$N/$1"
}

# Keyboard wake (tested by tools/test_keyboard_wake.sh): the kernel already resumes from s2idle on a key of the built-in i8042
# keyboard (i8042 enables its wakeup when s2idle is the default), but Android's InputReader gives keys of an internal keyboard
# no wake flag (only external keyboards wake), so the laptop went straight back to sleep (gbOS86 issue 148, HP Dragonfly).
# A key layout named after the device, AT_Translated_Set_2_keyboard.kl in /data/system/devices/keylayout (searched by name
# before Generic.kl), is Google's Generic.kl with WAKE on every key except media, volume, power, sleep and brightness keys.
# KEYBOARD_WAKE=auto (default): on for laptops and desktops, off for convertibles, detachables and tablets (DMI chassis_type
# 30-32: the keyboard may be folded behind the screen); 1 always; 0 never. The touchpad is left as Google set it (it does
# not wake, "to prevent aggressive wake").
dessert_keyboard_wake_kl() { # GENERIC_KL OUT_KL
  awk '
    $1 == "key" && $2 != "usage" && NF >= 3 {
      if ($3 ~ /^(VOLUME_|MEDIA_|MUTE$|POWER$|SLEEP$|SOFT_SLEEP$|WAKEUP$|BRIGHTNESS_|CAMERA$|CALL$|ENDCALL$|HEADSETHOOK$)/) { print; next }
      w = 0; for (i = 4; i <= NF; i++) if ($i == "WAKE") w = 1
      if (w) print; else print $0 " WAKE"
      next
    }
    { print }' "$1" > "$2" && grep -q ' WAKE$' "$2"
}
dessert_keyboard_wake_wanted() { # [SYSFS_ROOT]: 0 when KEYBOARD_WAKE (auto) says no
  case "${KEYBOARD_WAKE:-auto}" in
    1) return 0 ;;
    0) return 1 ;;
  esac
  case "$(cat "${1:-/sys}/class/dmi/id/chassis_type" 2>/dev/null)" in
    30|31|32) return 1 ;;
  esac
  return 0
}

if mount --bind /dessert /new/postinstall; then
  dessert_postinstall_lockdown /new/postinstall "$L" "$N"
  mkdir /tmp/sysinit && cp -a /new/system/etc/init/. /tmp/sysinit
  # Google's services for chips that only its own laptops have; here they fail and start again for ever. Those of the security chip: gscd,
  # gscutil (waits for /dev/tpm0), udsattestation, and check_tpm_clear, which asks it whether the TPM was emptied (5 s of each start for
  # nothing, 7320 boot 51; the TPM is Windows' anyway). Of the ChromeOS controller: timberslide. And mmd, which sets up 24 GB of compressed
  # swap plus 8 GB on the disk, too much for a stick.
  for _ir in gscd gscutil udsattestation check_tpm_clear timberslide mmd; do
    [ ! -f /tmp/sysinit/$_ir.rc ] || { rm /tmp/sysinit/$_ir.rc; log "hook: Google's service $_ir left out"; }
  done
  # File encryption on /data for installs made with it (usb/data_encryption.sh); every other install: nothing
  if [ "$FROM" = nvme ] && [ -f $G/data_encryption.sh ] && . $G/data_encryption.sh; then dessert_enc_setup "$DEV" /tmp/sysinit; fi
  # RESOLUTION=WIDTHxHEIGHT in dessert.cfg: Android draws in that size and the screen scales it, so everything looks smaller or bigger.
  WMSIZE=reset; case $RESOLUTION in [1-9]*x[1-9]*) WMSIZE=$RESOLUTION ;; esac
  # The Trusty virtual machine has nothing to do here (we have our own KeyMint and Gatekeeper) and keeps one processor core busy: stopped when
  # the start is complete, unless TRUSTY_VM=1 (to look into it).
  TRUSTYSTOP="stop trusty_security_protected_vm_launcher"
  [ "${TRUSTY_VM:-0}" != 1 ] || TRUSTYSTOP="# the Trusty machine keeps running (TRUSTY_VM=1)"
  SKIPSETUP_START="    start dessert_skip_setup"
  [ "${SKIP_SETUP:-1}" != 0 ] || SKIPSETUP_START="    # Google's setup assistant runs (SKIP_SETUP=0)"
  # CPU governor/EPP after boot (dessert_cpu_power in optimize.sh): with a hardware GPU, undo the boot-time "performance" at
  # boot_completed. exec, so it is done before powertool's own boot_completed exec (vendor rc), which then sets Google's default.
  # Software rendering or CPU_PERFORMANCE=1: kept at "performance" (optimize.sh re-applies it after powertool).
  if [ "${CPUPERF:-0}" = 1 ]; then CPURC="# dessert: CPU kept at performance (software rendering or CPU_PERFORMANCE=1), see optimize.sh"
  else CPURC="exec u:r:shell:s0 root root -- /system/bin/sh /postinstall/dessert/optimize.sh cpu balanced"; fi
  # Services for single laptops: init gets "start ..." lines, or a comment. The Surface's sleep guard is a daemon and stays off others; the
  # Latitude 7320's camera bridge runs unless CAMERA=0.
  _model=$(cat "${DESSERT_DMI:-/sys/class/dmi/id}/product_name" 2>/dev/null)
  SURFACESTART="# dessert: not a Surface, and not a Latitude 7320 or its CAMERA=0"
  case $_model in
    *[Ss][Uu][Rr][Ff][Aa][Cc][Ee]*) SURFACESTART=$(printf 'start dessert_camera\n    start dessert_sleep_guard');;
    "Latitude 7320 Detachable") [ "${CAMERA:-1}" = 0 ] || SURFACESTART="start dessert_camera";;
  esac
  # Lunar and Panther Lake: the program for the Surface Laptop 7's camera also finds that of other laptops
  case $SURFACESTART in "#"*)
    [ "${CAMERA_IPU7:-auto}" = 0 ] || for _pci in "${DESSERT_PCI:-/sys/bus/pci/devices}"/*; do
      case "$(cat "$_pci/vendor" "$_pci/device" 2>/dev/null | tr '\n' :)" in 0x8086:0x645d:|0x8086:0xb05d:) ;; *) continue;; esac
      SURFACESTART="start dessert_camera"
      log "hook: IPU7 camera at ${_pci##*/}: starting dessert_camera"
      break
    done;;
  esac
  # Intel's IPU3 of the 6th to 8th generation (8086:9d32) only hands on what the camera sensor sees: device/ipu3-webcam makes pictures of it for
  # Android's USB camera HAL, in the place of the bridge above. The rotation daemon is for the one tablet it was tested on.
  CAMSTART="# dessert: no IPU3 camera" AUTOROTATESTART="# dessert: no rotation daemon" TABLETDIAGSTART=
  if [ "${CAMERA:-1}" != 0 ] && [ -x "$G/device/ipu3-webcam" ]; then
    for _pci in "${DESSERT_PCI:-/sys/bus/pci/devices}"/*; do
      case "$(cat "$_pci/vendor" "$_pci/device" 2>/dev/null | tr '\n' :)" in 0x8086:0x9d32:) ;; *) continue;; esac
      CAMSTART="start dessert_ipu3cam"
      SURFACESTART=$(printf '%s\n' "$SURFACESTART" | sed '/^ *start dessert_camera$/d')
      log "hook: IPU3 camera at ${_pci##*/}: starting dessert_ipu3cam"
      break
    done
  fi
  if [ "$_model" = "Latitude 5290 2-in-1" ] && [ "${AUTOROTATE:-tablet}" != 0 ] && [ -x "$G/device/dessert-autorotate" ] &&
     [ "$(cat "${DESSERT_DMI:-/sys/class/dmi/id}/sys_vendor" 2>/dev/null)" = "Dell Inc." ]; then AUTOROTATESTART="start dessert_autorotate"; fi
  case "$CAMSTART $AUTOROTATESTART" in *"start dessert_"*) TABLETDIAGSTART="start dessert_tabletdiag";; esac
  # MIPI cameras through Intel's public IPU6 pack (installer/bin/ipu6-intel-camera.sh; first: Galaxy Book4 Pro OV02C10): queued
  # when the pack is on the stick; the script itself checks the platform, the sensor and CAMERA_INTEL_PUBLIC, and skips the 7320.
  if [ -s "$G/ipu6pub/root.tgz" ] && [ -f "$G/installer/bin/ipu6-intel-camera.sh" ] && [ "${CAMERA_INTEL_PUBLIC:-auto}" != 0 ]; then
    INTELCAMSTART="start dessert_intelcam"
  else
    INTELCAMSTART="# dessert: no Intel public camera pack (ipu6pub/) or CAMERA_INTEL_PUBLIC=0"
  fi
  # Android takes notes about single input devices from /data/system/devices/idc/Vendor_VVVV_Product_PPPP.idc, read before it lists them.
  # - Touchpads not on USB: Android's gesture code waits 200 ms after the finger comes down before it moves the pointer, so a quick flick
  #   (40 to 160 ms) does nothing (Dell Inspiron 14 Plus 7440, issue 17). TOUCHPAD_FLICK=0 in dessert.cfg leaves that as it is.
  # - Surface: the touchpad, and the touch screen that iptsd makes on the first Surface Laptop, which would count as an external one.
  IDCRC=
  KLRC=
  if dessert_keyboard_wake_wanted && grep -q 'N: Name="AT Translated Set 2 keyboard"' /proc/bus/input/devices 2>/dev/null; then
    if dessert_keyboard_wake_kl /new/system/usr/keylayout/Generic.kl $L/AT_Translated_Set_2_keyboard.kl; then
      KLRC="    mkdir /data/system 0775 system system
    mkdir /data/system/devices 0775 system system
    mkdir /data/system/devices/keylayout 0775 system system
$(dessert_init_write_rc $L/AT_Translated_Set_2_keyboard.kl /data/system/devices/keylayout/AT_Translated_Set_2_keyboard.kl)
    chown system system /data/system/devices/keylayout/AT_Translated_Set_2_keyboard.kl
    chmod 0644 /data/system/devices/keylayout/AT_Translated_Set_2_keyboard.kl"
      log "hook: keyboard wake: a key of the built-in keyboard wakes Android from sleep (KEYBOARD_WAKE=${KEYBOARD_WAKE:-auto})"
    else
      log "hook: keyboard wake NOT set (cannot write the key layout from Generic.kl)"
    fi
  elif [ "${KEYBOARD_WAKE:-auto}" != 0 ]; then
    log "hook: keyboard wake off (KEYBOARD_WAKE=${KEYBOARD_WAKE:-auto}, chassis_type $(cat /sys/class/dmi/id/chassis_type 2>/dev/null), or no AT keyboard)"
  fi
  if [ "${KEYBOARD_WAKE:-auto}" = 0 ] || [ -z "$KLRC" ]; then
    KLRC="    rm /data/system/devices/keylayout/AT_Translated_Set_2_keyboard.kl"
  fi
  SLATE_SLEEP_RC=
  if dessert_pixel_slate; then
    SLATE_SLEEP_RC=$(dessert_slate_sleep_rc "${DEEP_SLEEP:-0}")
    _kl=Vendor_18d1_Product_5030.kl
    _dest=/data/system/devices/keylayout/$_kl
    if [ "${FN_KEYS:-1}" != 0 ] && dessert_slate_layout /new/system/usr/keylayout/Generic.kl > "$L/$_kl" && [ -s "$L/$_kl" ]; then
      KLRC="$KLRC
    mkdir /data/system 0775 system system
    mkdir /data/system/devices 0775 system system
    mkdir /data/system/devices/keylayout 0775 system system
$(dessert_init_write_rc "$L/$_kl" "$_dest")
    chown system system $_dest
    chmod 0644 $_dest"
    else
      # A layout from an earlier boot would otherwise survive turning off Extra Fn keys.
      KLRC="$KLRC
    rm $_dest"
    fi
  fi
  dessert_idc() { # FILE VVVV PPPP WHAT
    IDCRC="$IDCRC
$(dessert_init_write_rc $1 /data/system/devices/idc/Vendor_$2_Product_$3.idc)
    chown system system /data/system/devices/idc/Vendor_$2_Product_$3.idc
    chmod 0644 /data/system/devices/idc/Vendor_$2_Product_$3.idc"
    log "hook: input device $2:$3: IDC queued ($4)"
  }
  if grep -q 'Name="IPTS 1B96:0979 Touchscreen"' /proc/bus/input/devices; then
    printf '%s\n' 'touch.deviceType = touchScreen' 'touch.orientationAware = 1' 'device.internal = 1' > $L/touchscreen.idc
    dessert_idc $L/touchscreen.idc 1b96 0979 "built-in touch screen"
  fi
  DESSERT_TAPLOG_START=; _tapdev=/dev/null
  for _tp in $(dessert_touchpads); do
    # Inspiron 15 3520 (Goodix): every other tap is lost, and nobody knows why. It has no pressure, so Android's limit for that (tried on
    # 2026-12-31) does nothing. logs/boot-N/touchpad-taps.txt has Android's settings and the first movements on it, for a report.
    if [ $_tp = 27c6:0d43 ]; then
      _tapdev=$(dessert_touchpad_event $_tp)
      [ -z "$_tapdev" ] || DESSERT_TAPLOG_START="    start dessert_taplog"
    fi
    _tpl=$(dessert_touchpad_lines $_tp)
    if [ -z "$_tpl" ]; then
      # the file of an earlier start stays in /data and would go on working with the switch off
      IDCRC="$IDCRC
    rm /data/system/devices/idc/Vendor_${_tp%:*}_Product_${_tp#*:}.idc"
      log "hook: input device $_tp: Android's own touchpad settings"; continue
    fi
    printf '%s\n' 'touch.deviceType = touchPad' 'device.internal = 1' "$_tpl" > $L/touchpad-${_tp%:*}-${_tp#*:}.idc
    dessert_idc $L/touchpad-${_tp%:*}-${_tp#*:}.idc ${_tp%:*} ${_tp#*:} "touchpad, $(printf '%s\n' "$_tpl" | wc -l) settings"
  done
  if [ "${TOUCHPAD_FLICK:-1}" != 0 ]; then
    [ ! -f $G/surface/Vendor_045e_Product_0c9f.idc ] || dessert_idc $G/surface/Vendor_045e_Product_0c9f.idc 045e 0c9f "Surface touchpad"
  elif [ -f $G/surface/Vendor_045e_Product_0c9f.idc ]; then
    IDCRC="$IDCRC
    rm /data/system/devices/idc/Vendor_045e_Product_0c9f.idc"
  fi
  [ -z "$IDCRC" ] || IDCRC="    mkdir /data/system 0775 system system
    mkdir /data/system/devices 0775 system system
    mkdir /data/system/devices/idc 0775 system system$IDCRC"
  # Google's power HAL (libperfmgr) writes the GPU interrupt's CPU affinity through /dev/power/irq-by-name/xe, a link that
  # vendor's set_power_symlinks makes only for the xe driver. On i915 every write failed (1,374 "Failed to write to node" in
  # boot-5's logcat, 2026-11-22) and the media-playback IRQ hint never applied. Point the same name at i915's interrupt; the IRQ
  # number is the same kernel's after switch_root, so it is resolved here and the .rc line needs no shell.
  DESSERT_GPU_IRQ_LINK=
  if [ "${GPU_IRQ_LINK:-1}" = 1 ] && ! ls -d ${DESSERT_PROC_IRQ:-/proc/irq}/*/xe >/dev/null 2>&1; then
    for _gi in ${DESSERT_PROC_IRQ:-/proc/irq}/*/i915; do
      [ -e "$_gi" ] || break
      _gi=${_gi%/i915}; _gi=/proc/irq/${_gi##*/}
      DESSERT_GPU_IRQ_LINK="on property:init.svc.vendor.set_power_symlinks=stopped
    symlink $_gi /dev/power/irq-by-name/xe"
      log "hook: power HAL: /dev/power/irq-by-name/xe -> $_gi (i915's interrupt; vendor only links xe)"
      break
    done
  fi
  DESSERT_SENSOR_TRIAL_START=
  DESSERT_TABLET_MODE_START=
  DESSERT_TABLET_MODE_SERVICE=
  DESSERT_ROTATION_OVERRIDE_PROP=
  DESSERT_VIRTUAL_LID_START=
  DESSERT_VIRTUAL_LID_SERVICE=
  DESSERT_PCTOOL_START=
  DESSERT_PCTOOL_SERVICE=
  DESSERT_CAMERA_CAPTURE_START=
  DESSERT_CAMERA_CAPTURE_SENSOR=${CAMERA_CAPTURE_SENSOR:-ov5675}
  if [ "${CAMERA_CAPTURE_PROBE:-0}" = 1 ] && [ "${FROM:-}" = stick ] &&
     { [ "$DESSERT_CAMERA_CAPTURE_SENSOR" = ov5675 ] || [ "$DESSERT_CAMERA_CAPTURE_SENSOR" = ov8856 ]; }; then
    DESSERT_CAMERA_CAPTURE_START="    start dessert_camera_capture"
  fi
  if [ "${DESSERT_SENSOR_HAL_SELECTED:-0}" = 1 ] && [ -f "$G/sensor_trial_diag.sh" ]; then
    DESSERT_SENSOR_TRIAL_START="    start dessert_sensor_trial"
  fi
  # usb/sleepdiag.sh, log logs/boot-N/sleep.txt: what holds the system awake after a screen-off. Default = DEBUG_LOGS
  # (a diagnostic stick), SLEEP_DIAG=1 forces it on, SLEEP_DIAG=0 off.
  DESSERT_SLEEPDIAG_START=
  if [ "${SLEEP_DIAG:-${DEBUG_LOGS:-0}}" = 1 ] && [ -f "$G/sleepdiag.sh" ]; then
    DESSERT_SLEEPDIAG_START="    start dessert_sleepdiag"
    log "hook: sleep diagnostics queued (sleep.txt)"
  fi
  # usb/lockscreen_diag.sh, log logs/boot-N/lockscreen.txt: the lock-screen clock setting per user, the clock plugins and
  # SystemUI's clock state, at the start and after each change for 30 min. LOCKSCREEN_DIAG=0 = off.
  DESSERT_LOCKSCREEN_DIAG_START=
  if [ "${LOCKSCREEN_DIAG:-1}" != 0 ] && [ -f "$G/lockscreen_diag.sh" ]; then
    DESSERT_LOCKSCREEN_DIAG_START="    start dessert_lockscreen_diag"
    log "hook: lock-screen diagnostics queued (lockscreen.txt)"
  fi
  # usb/smartspace_rebind.sh, log logs/boot-N/smartspace.txt: once the person's user is current, restart user 0's SystemUI
  # once so the lock screen's Smartspace (weather) connects for that user, not headless user 0: only while the lock
  # screen is up (never right after an unlock: it would bring the lock screen back). SMARTSPACE_REBIND=0 = off.
  DESSERT_SMARTSPACE_REBIND_START=
  if [ "${SMARTSPACE_REBIND:-1}" != 0 ] && [ -f "$G/smartspace_rebind.sh" ]; then
    DESSERT_SMARTSPACE_REBIND_START="    start dessert_smartspace_rebind"
    log "hook: lock-screen weather rebind queued (smartspace.txt)"
  fi
  # usb/deep_doze.sh, log logs/boot-N/doze.txt: deep Doze while the computer sleeps, also on a charger. DEEP_DOZE=0 = off.
  DESSERT_DEEP_DOZE_START=
  if [ "${DEEP_DOZE:-1}" != 0 ] && [ -f "$G/deep_doze.sh" ]; then
    DESSERT_DEEP_DOZE_START="    start dessert_deep_doze"
    log "hook: deep Doze in sleep queued (doze.txt)"
  fi
  # usb/user_defaults.sh, log logs/boot-N/user-defaults.txt: notification sounds and the Batteries widget's permission for each new user.
  DESSERT_USER_DEFAULTS_START=
  [ ! -f "$G/user_defaults.sh" ] || DESSERT_USER_DEFAULTS_START="    start dessert_user_defaults"
  # Button key log (dessert_keylog in hwdetect.sh, logs/boot-N/keys.txt): button devices and power/volume/mute keys only. KEY_LOG=0 = off.
  DESSERT_KEYLOG_START=
  if [ "${KEY_LOG:-1}" != 0 ] && [ -f "$G/hwdetect.sh" ]; then
    DESSERT_KEYLOG_START="    start dessert_keylog"
  fi
  # Pen log (dessert_penlog in hwdetect.sh, logs/boot-N/pen.txt): one line per pen stroke, only where a pen device exists. PEN_LOG=0 = off.
  DESSERT_PENLOG_START=
  if [ "${PEN_LOG:-1}" != 0 ] && [ -f "$G/hwdetect.sh" ]; then
    DESSERT_PENLOG_START="    start dessert_penlog"
  fi
  DESSERT_POWERBTN_CMD=$(dessert_power_button_cmd "${POWER_BUTTON:-auto}")
  DESSERT_POWERBTN_START=
  if [ -n "$DESSERT_POWERBTN_CMD" ]; then
    DESSERT_POWERBTN_START="    start dessert_powerbtn"
    log "hook: power button: $DESSERT_POWERBTN_CMD (POWER_BUTTON=${POWER_BUTTON:-auto})"
  fi
  # usb/system_flags.sh, log logs/boot-N/system-flags.txt: the "System flags" options (hidden Android switches). It also takes a value away
  # again when its option is no longer set, so it runs at every start. Only letters and digits reach dessert.rc.
  DESSERT_FLAGS_ARGS= DESSERT_FLAGS_EARLY= DESSERT_FLAGS_LATE=
  if [ -f "$G/system_flags.sh" ]; then
    for _sf in "UI_BLUR=${UI_BLUR:-}" "WINDOW_CORNERS=${WINDOW_CORNERS:-}" "WINDOW_SHADOWS=${WINDOW_SHADOWS:-}" "WINDOW_LIMIT=${WINDOW_LIMIT:-}" \
        "DESK_LIMIT=${DESK_LIMIT:-}" "CLIPBOARD_CLEAR=${CLIPBOARD_CLEAR:-}"; do
      DESSERT_FLAGS_ARGS="$DESSERT_FLAGS_ARGS ${_sf%%=*}=$(printf %s "${_sf#*=}" | tr -cd 'A-Za-z0-9')"
    done
    DESSERT_FLAGS_EARLY="    start dessert_flags_early"
    DESSERT_FLAGS_LATE="    start dessert_flags_late"
    log "hook: system flags:$DESSERT_FLAGS_ARGS"
  fi
  # usb/phonehub_fix.sh + phonehub-tool.jar, log logs/boot-N/phonehub-fix.txt: Phone Hub flags/settings in /data. PHONEHUB_FIX=0 = off.
  DESSERT_PHONEHUB_START=
  if [ "${PHONEHUB_FIX:-1}" != 0 ] && [ -f "$G/phonehub_fix.sh" ] && [ -f "$G/phonehub-tool.jar" ]; then
    DESSERT_PHONEHUB_START="    start dessert_phonehub_fix"
    log "hook: phone hub settings service queued (phonehub-fix.txt)"
  fi
  dessert_tablet_mode_config
  dessert_virtual_lid_config
  dessert_fn_keys
  dessert_pctool_config
  dessert_cpu_limits_config
  dessert_sysupdate_rc
  dessert_temperature_service
  dessert_gps_select
  dessert_ath11k_wifi_tuning
  dessert_apps_rc
  dessert_pccast_rc
  dessert_gamebar_rc
  dessert_icons_rc
  FPRC=
  if [ "${FINGERPRINT:-1}" != 0 ]; then
    FPDEV=$(dessert_goodix_fp)
    # Synaptics Prometheus speaks its own protocol: the same HAL built with synaptics.h (fingerprint/build.sh).
    FPBIN=dessert_fp
    case "$FPDEV" in 06cb:00c4) FPBIN=dessert_fp_syna ;; 27c6:533c) FPBIN=dessert_fp_533c ;; 0a5c:5843) FPBIN=dessert_fp_cv3 ;; esac
    # ChromeOS fingerprint MCU (Chromebooks: cros_ec_spi + cros_ec_dev give /dev/cros_fp, kernel #98): Google's crosfp HAL needs
    # a Googlebook's Trusty FingerGuard TA and finds no sensor, so dessert_fp_cros (fingerprint/crosfp.h, from the HP Dragonfly
    # Chromebook fork) takes IFingerprint/default. Run-time MCU commands only, no firmware update. A USB sensor wins;
    # FINGERPRINT_CROSFP=0 leaves Google's HAL in place.
    DESSERT_FP_DEVPERM=
    if [ -z "$FPDEV" ] && [ "${FINGERPRINT_CROSFP:-1}" != 0 ] &&
       { [ -c /dev/cros_fp ] || [ -e "${DESSERT_CROS_FP_SYS:-/sys/class/chromeos/cros_fp}" ]; }; then
      if [ -x "$G/dessert_fp_cros" ]; then
        FPBIN=dessert_fp_cros; FPDEV="ChromeOS FPMCU /dev/cros_fp"
        # no ueventd rule for it in this image (Google's FPMCU is on USB): root 0600 otherwise
        DESSERT_FP_DEVPERM="
    chown system system /dev/cros_fp
    chmod 0660 /dev/cros_fp"
      else
        log "hook: fingerprint: /dev/cros_fp present but dessert_fp_cros missing; CrosFP left as-is"
      fi
    fi
    if [ -x "$G/$FPBIN" ]; then
      if [ -n "$FPDEV" ]; then
        # --no-dessert-install lets a live boot delete old-style (DSRT-<id>-...) sensor templates of earlier
        # live boots. Only when neither stage0 ($SYS) nor findfs now sees a DESSERTSYS install: an install
        # may still use such a template, and a disk that was slow to appear must not count as "none".
        # --installed: this boot is the NVMe install (stage0 FROM=nvme), the only boot that gets a
        # persistent /data, so the HAL may delete old-style templates of a /data that no longer exists.
        FPARGS=
        if [ "${FROM:-}" = nvme ]; then
          FPARGS=" --installed"
        elif [ -z "${SYS:-}" ] && [ -z "$(findfs LABEL=DESSERTSYS 2>/dev/null)" ]; then
          FPARGS=" --no-dessert-install"
        fi
        [ "${FINGERPRINT_REPLACE_FOREIGN:-0}" = 1 ] && FPARGS="$FPARGS --replace-foreign"
        FPLOG=$(dessert_system_log fingerprint.txt)
        case "$FPDEV" in
          138a:*|06cb:009a)
            # These Validity readers are paired with the laptop: their key is made of its model and serial number. Only root can read the serial
            # number, and the fingerprint service is not root: it gets both in a file for itself alone (validity.h VALIDITY_DMI_FILE).
            _fp_file=${DESSERT_DEV:-/dev}/dessert-fp-dmi
            _fp_id=$(cd "${DESSERT_DMI:-/sys/class/dmi/id}" 2>/dev/null && cat product_name product_serial 2>/dev/null)
            if [ "$(echo "$_fp_id" | grep -c .)" = 2 ]; then
              ( umask 077; echo "$_fp_id" > "$_fp_file" && chown 1000:1000 "$_fp_file"; chmod 400 "$_fp_file" ) 2>/dev/null
            fi
            ;;
        esac
        DESSERT_FP_WHAT="the exact USB sensor $FPDEV"; [ -n "$DESSERT_FP_DEVPERM" ] && DESSERT_FP_WHAT="the $FPDEV"
        FPRC="# Experimental match-on-chip fingerprint HAL for $DESSERT_FP_WHAT.
service dessert_fp /postinstall/dessert/$FPBIN$FPARGS --log $FPLOG
    class hal
    user system
    group system usb
    seclabel u:r:hal_fingerprint_default:s0
    interface aidl android.hardware.biometrics.fingerprint.IFingerprint/default
    disabled
    oneshot
on post-fs-data$DESSERT_FP_DEVPERM
    mkdir /data/vendor/crosfp 0770 system system
    mkdir /data/vendor/crosfp/dessert_fp 0770 system system
    start dessert_fp"
        # usb/ror_clear.sh, log logs/boot-N/ror.txt: undoes Play services' resume-on-reboot request of every boot, which
        # otherwise makes the second unlock of a boot password-only (no fingerprint).
        if [ -f "$G/ror_clear.sh" ]; then
          FPRC="$FPRC
service dessert_ror_clear /system/bin/sh /postinstall/dessert/ror_clear.sh /postinstall/dessert/logs/boot-$N/ror.txt
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled
on property:sys.boot_completed=1
    start dessert_ror_clear"
        fi
        log "hook: fingerprint: starting $FPBIN for $FPDEV${FPARGS:+ ($FPARGS)}"
      else
        log "hook: fingerprint: no supported sensor (Goodix 27c6:6384 and its family, FocalTech 2808:a99a/6553, Synaptics 06cb:00c4, Goodix 533c, ControlVault 0a5c:5843, Validity 9x); CrosFP left as-is"
      fi
    else
      log "hook: fingerprint: $FPBIN binary missing; CrosFP left as-is"
    fi
  fi
  # Debug backchannel, off by default: with RUN_SH_BACKCHANNEL=1 in dessert.cfg, a dessert/run.sh put on the volume (from another computer) is
  # moved into this boot's log directory now, and dessert_sync runs logs/boot-N/run.sh as root (output in logs/boot-N/run.log, then deletes it).
  # Only while that directory is reachable by root alone (dessert_postinstall_lockdown above): any other writer of it would get root within 5 s.
  # Only for debugging a laptop with no shell or adb; remove the line afterwards.
  DESSERT_RUN_SH=
  if [ "${RUN_SH_BACKCHANNEL:-0}" = 1 ] && [ "${DESSERT_LOGS_PRIVATE:-0}" = 1 ]; then
    DESSERT_RUN_SH="if [ -f /postinstall/dessert/logs/boot-$N/run.sh ]; then sh /postinstall/dessert/logs/boot-$N/run.sh > /postinstall/dessert/logs/boot-$N/run.log 2>&1; rm -f /postinstall/dessert/logs/boot-$N/run.sh; fi; "
    if [ -f $G/run.sh ]; then mv -f $G/run.sh $L/run.sh || log "hook: RUN_SH_BACKCHANNEL=1: cannot move dessert/run.sh into logs/boot-$N"; fi
    log "hook: RUN_SH_BACKCHANNEL=1: dessert_sync runs dessert/logs/boot-$N/run.sh as root (debug only)"
  elif [ "${RUN_SH_BACKCHANNEL:-0}" = 1 ]; then
    log "hook: RUN_SH_BACKCHANNEL=1 ignored: logs/boot-$N is not root-only this boot (see the POSTINSTALL lines)"
  elif [ -f $G/run.sh ]; then
    log "hook: dessert/run.sh present but ignored (RUN_SH_BACKCHANNEL is not 1 in dessert.cfg)"
  fi
  DESSERT_BT_CHIP=$(dessert_bt_chip /sys)
  cat > /tmp/sysinit/dessert.rc <<RC
# The system log, in files of 1 MB: the newest is logcat.txt, then logcat.txt.1 to .10. One file that stays open would not do: of what is
# written beyond about 4 MB nothing is found after switching off (the stick's file system learns the new length only when a file is closed).
service dessert_logcat /system/bin/logcat -b all -v threadtime -r 1024 -n 10 -f /postinstall/dessert/logs/boot-$N/logcat.txt$DESSERT_LOGCAT_FILTER
    user root
    group root log
    seclabel u:r:shell:s0

# The first 10 minutes on their own: logcat.txt's 11 MB ring covered only the last 5.8 h of a 6.9 h boot (boot 19), so the start,
# where most failures are, was gone. 41 files of 1 MB is room for well over 10 minutes; timeout then stops it for the rest of the boot.
service dessert_logcat_boot /system/bin/timeout 600 /system/bin/logcat -b all -v threadtime -r 1024 -n 40 -f /postinstall/dessert/logs/boot-$N/logcat-boot.txt$DESSERT_LOGCAT_FILTER
    user root
    group root log
    seclabel u:r:shell:s0
    oneshot

# Crashes on their own: a small file, that is complete even when the computer is switched off hard.
service dessert_crashlog /system/bin/logcat -b crash -v threadtime -f /postinstall/dessert/logs/boot-$N/crash.txt
    user root
    group root log
    seclabel u:r:shell:s0

# Camera debugging (started only when CAMERA_DEBUG=1, see dessert_configure_camera_debug). libcamera at INFO: its debug level is hundreds of
# lines a second and would push everything else out; camera_debug.sh keeps the newest of those per camera session. Everything else from WARN.
service dessert_camera_logcat /system/bin/logcat -b all -v threadtime -r 1024 -n 6 -f /postinstall/dessert/logs/boot-$N/camera-logcat.txt $DESSERT_CAMDEBUG_TAGS *:W
    user root
    group root log
    seclabel u:r:shell:s0
    disabled

service dessert_camera_debug /system/bin/sh /postinstall/dessert/camera_debug.sh /postinstall/dessert/logs/boot-$N/
    user root
    group root log camera
    seclabel u:r:shell:s0
    oneshot
    disabled

# App Cast attestation capture (started only when APPCAST_DEBUG=1, see dessert_configure_appcast_debug).
# Own filterspec: the key tags at VERBOSE plus everything else at INFO (so the streaming app and the
# phone-side verdict still show), independent of DESSERT_LOGCAT_FILTER which drops keystore2 to :F.
service dessert_appcast_log /system/bin/logcat -b all -v threadtime -r 1024 -n 20 -f /postinstall/dessert/logs/boot-$N/appcast.txt MultideviceSync:V Phenotype:V keystore2:V RemoteProvisioning:V IRPC:V *:I
    user root
    group root log
    seclabel u:r:shell:s0

# Logs reach the volume within 5 s, since many people simply switch the computer off.
# DESSERT_RUN_SH is empty unless RUN_SH_BACKCHANNEL=1 (see above). hook.sh expands it here, so init never sees a property reference.
service dessert_sync /system/bin/sh -c "while true; do sleep 5; ${DESSERT_RUN_SH}sync; done"
    user root
    group root
    seclabel u:r:shell:s0

# DEBUG_LOGS=1: a minute after the start, the sound cards and what Android's sound services say.
service dessert_audiodiag /system/bin/sh -c "sleep 60; cd /proc/asound; ( cat cards devices pcm; head -n 3000 card*/id card*/codec*; ls -l /dev/snd; grep '^N:' /proc/bus/input/devices; dumpsys media.audio_policy; dumpsys media.audio_flinger ) > /postinstall/dessert/logs/boot-$N/audio.txt 2>&1; sh /postinstall/dessert/audio/mixdiag.sh $N"
    user root
    group root audio
    seclabel u:r:shell:s0
    oneshot

# Sensors diagnostics, 60 s after boot: active HAL config, IIO values/access labels, service and framework enumeration.
service dessert_sensordiag /system/bin/sh /postinstall/dessert/sensordiag.sh /postinstall/dessert/logs/boot-$N/sensors.txt
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

service dessert_sleepdiag /system/bin/sh /postinstall/dessert/sleepdiag.sh /postinstall/dessert/logs/boot-$N/sleep.txt
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

service dessert_lockscreen_diag /system/bin/sh /postinstall/dessert/lockscreen_diag.sh /postinstall/dessert/logs/boot-$N/lockscreen.txt
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

service dessert_smartspace_rebind /system/bin/sh /postinstall/dessert/smartspace_rebind.sh /postinstall/dessert/logs/boot-$N/smartspace.txt
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

# Phone Hub flags and settings in Android's /data (usb/phonehub_fix.sh), polls up to 30 min for a signed-in user.
service dessert_phonehub_fix /system/bin/sh /postinstall/dessert/phonehub_fix.sh /postinstall/dessert /postinstall/dessert/logs/boot-$N/phonehub-fix.txt
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

service dessert_sensor_trial /system/bin/sh /postinstall/dessert/sensor_trial_diag.sh /postinstall/dessert/logs/boot-$N/sensor-trial.txt
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

$DESSERT_TABLET_MODE_SERVICE

$DESSERT_VIRTUAL_LID_SERVICE

$DESSERT_PCTOOL_SERVICE

$DESSERT_SYSUPDATE_RC

$DESSERT_APPS_RC

$DESSERT_PCCAST_RC

$DESSERT_GAMEBAR_RC
$DESSERT_ICONS_RC

# Gservices overrides for the SetupWizard's OTA step (BLOCK_OTA, see above): retried while GoogleServicesFramework starts.
service dessert_gservices_ota /system/bin/sh -c "for t in 1 2 3 4 5 6 7 8 9 10 11 12; do date; content update --uri content://com.google.android.gsf.gservices/override --bind $DESSERT_GSERVICES_OTA_BIND && echo ok && break; sleep 10; done > /postinstall/dessert/logs/boot-$N/gservices-ota.txt 2>&1"
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

# Capture camera probe state as soon as Android finishes booting.
service dessert_cameradiag /system/bin/sh -c ". /postinstall/dessert/hwdetect.sh; ( date; dessert_report_camera_bus_devices; dessert_report_camera_sensors; dessert_report_camera_media_graph; dessert_report_camera_debug ) > /postinstall/dessert/logs/boot-$N/camera.txt 2>&1"
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

service dessert_camera_capture /system/bin/sh /postinstall/dessert/installer/bin/camera-capture-diag.sh /postinstall/dessert/logs/boot-$N/camera-capture.txt $DESSERT_CAMERA_CAPTURE_SENSOR
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

on early-init
    # /dev/input, /dev/dri and /dev/snd were made by stage0's mdev before Android, so they carry tmpfs instead of their policy
    # labels (input_device, gpu_device, audio_device): boot-5 (2026-11-22) logged denials for touchpad-inhibitor, the composer,
    # surfaceflinger and system_server on them, hidden only by permissive mode.
    restorecon_recursive /dev/input
    restorecon_recursive /dev/dri
    restorecon_recursive /dev/snd
$DESSERT_NTFS_RC
$DESSERT_HWC_RC
$DESSERT_LOGIN_RC
    setprop sys.dessert_dri_fixed 1
$DESSERT_ROTATION_OVERRIDE_PROP
on property:sys.dessert_dri_fixed=1
    restart vendor.drm-widevine-hal
$DESSERT_GPU_IRQ_LINK

on post-fs-data
    # Before anything can be typed in Android: the text console stops taking the keys (dessert-pctool console)
    exec u:r:shell:s0 root root -- /system/bin/sh -c "/postinstall/dessert/installer/bin/dessert-pctool console > /dev/kmsg 2>&1"
$IDCRC
$KLRC
$SLATE_SLEEP_RC
on boot
    setprop persist.zygote.zygote_next.start_on_boot false
    start dessert_nativezygote
$DESSERT_VIRTUAL_LID_START
$DESSERT_FLAGS_EARLY
on property:sys.boot_completed=1
    # marker for the automatic error reports (sysupdate.sh errors): a boot without it never finished
    write /postinstall/dessert/logs/boot-$N/boot-completed 1
$DESSERT_DRM_DEBUG_STOP
$DESSERT_KVM_TRACE_STOP
    # The end of full speed for the start (CPURC in hook.sh)
    $CPURC
    $TRUSTYSTOP
$SKIPSETUP_START
    start dessert_optimize
    start dessert_powerdiag
    start dessert_sensordiag
$DESSERT_SLEEPDIAG_START
$DESSERT_LOCKSCREEN_DIAG_START
$DESSERT_SMARTSPACE_REBIND_START
$DESSERT_DEEP_DOZE_START
$DESSERT_USER_DEFAULTS_START
$DESSERT_KEYLOG_START
$DESSERT_PENLOG_START
$DESSERT_TAPLOG_START
$DESSERT_POWERBTN_START
$DESSERT_FLAGS_LATE
$DESSERT_TABLET_MODE_START
$DESSERT_PCTOOL_START
$DESSERT_SYSUPDATE_START
$DESSERT_APPS_START
$DESSERT_PCCAST_START
$DESSERT_GAMEBAR_START
$DESSERT_ICONS_START
    start dessert_gservices_ota
$DESSERT_PHONEHUB_START
$DESSERT_SENSOR_TRIAL_START
    start dessert_cameradiag
    $INTELCAMSTART
$DESSERT_CAMERA_CAPTURE_START
$DESSERT_CAMDEBUG_START
    start dessert_devname
    start dessert_talkback
    start dessert_refresh
    start dessert_wifi_resume
    start dessert_rotation_tile
    start dessert_oem_apps
    start dessert_appslab_gfx
    start dessert_iptsd
    $SURFACESTART
    $CAMSTART
    $AUTOROTATESTART
    $TABLETDIAGSTART
    start dessert_wmsize
$DESSERT_DEBUG_DIAGNOSTIC_START
$DESSERT_GFXDIAG_START
$DESSERT_DOCK_START
    start dessert_ksu

# SKIP_SETUP=1: tells Android that its setup is done, and opens the desktop.
service dessert_skip_setup /system/bin/sh /postinstall/dessert/optimize.sh setup-done
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

# Laptop power/fan mode (optimize.sh mode, dessert_power_mode): POWER_MODE in dessert.cfg. After powertool's boot-time default, and each time
# Google's power HAL moves its SoC slider (Battery Saver on/off, boosts): the script reads the slider itself.
service dessert_powermode /system/bin/sh /postinstall/dessert/optimize.sh mode
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

on property:vendor.powertool.init=1
    start dessert_powermode

on property:vendor.powerhal.socslider=*
    start dessert_powermode

$DESSERT_CPU_LIMITS_RC

service dessert_optimize /system/bin/sh /postinstall/dessert/optimize.sh
    user root
    group root
    seclabel u:r:shell:s0
    oneshot

# No Bluetooth chip (see dessert_bt_chip): Bluetooth stays off. As early as Android answers, so that its app does not start and crash first.
service dessert_bluetooth_chip /system/bin/sh /postinstall/dessert/optimize.sh bluetooth-chip $DESSERT_BT_CHIP
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled
on property:init.svc.zygote=running
    start dessert_bluetooth_chip

# An app whose compiled image on /data is damaged crashes at each start (optimize.sh app-images).
service dessert_app_images /system/bin/sh /postinstall/dessert/optimize.sh app-images
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled
on property:sys.boot_completed=1
    start dessert_app_images

# Touchpad desktop defaults (optimize.sh touchpad): again once the first real user's storage is unlocked, for a user made after boot.
service dessert_touchpad /system/bin/sh /postinstall/dessert/optimize.sh touchpad
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled
on property:sys.user.10.ce_available=true
    start dessert_touchpad

# Android's second zygote stays off, and is written down if it runs all the same (native-zygote.txt). Runs as long as Android does.
service dessert_nativezygote /system/bin/sh /postinstall/dessert/native_zygote.sh $N
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

# DEBUG_LOGS=1: what Google's AI services say, for "Gemini is not available" and the like (ai.txt).
service dessert_aidiag /system/bin/sh /postinstall/dessert/aidiag.sh /postinstall/dessert/logs/boot-$N/ai.txt
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

# KernelSU (root for chosen apps): the kernel has its part built in (kernel/small_changes.py), the other two come from dessert/ksu. Its daemon
# has to lie in /data/adb before the kernel starts it; the app that manages it can only be installed once Android runs. So this runs twice.
service dessert_ksu /system/bin/sh /postinstall/dessert/ksu/install.sh $N ${KSU_MANAGER:-1}
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

# RESOLUTION in dessert.cfg; "reset" is the screen's own size, also after another one was set before.
service dessert_wmsize /system/bin/wm size $WMSIZE
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

# CPU power and temperature, 90 s after boot: cpufreq driver/governor/EPP per policy (dessert_cpu_power in optimize.sh, then Google's
# powertool), the thermal zones and their temperatures (millidegrees C), the dessert-cpu kernel log lines, the thermal/power properties
# and what Android's thermal HAL reports. No shell variables here: init reads $ in an .rc line as a property.
service dessert_powerdiag /system/bin/sh -c "sleep 90; ( grep . /sys/devices/system/cpu/intel_pstate/status /sys/devices/system/cpu/intel_pstate/no_turbo /sys/devices/system/cpu/cpufreq/policy*/scaling_driver /sys/devices/system/cpu/cpufreq/policy*/scaling_governor /sys/devices/system/cpu/cpufreq/policy*/energy_performance_preference /sys/devices/system/cpu/cpufreq/policy*/scaling_cur_freq /sys/class/thermal/thermal_zone*/type /sys/class/thermal/thermal_zone*/temp /sys/class/platform-profile/*/name /sys/class/platform-profile/*/choices /sys/class/platform-profile/*/profile /sys/firmware/acpi/platform_profile*; dmesg | grep -E 'dessert-cpu|dessert-power|x86_pkg_temp'; getprop | grep -E 'thermal|powertool|powerhal|dessert'; dumpsys thermalservice ) > /postinstall/dessert/logs/boot-$N/power.txt 2>&1"
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

# DEBUG_LOGS=1: the state of the screens in the kernel (modes, colours, planes), the panel's own data (EDID) and Android's view of them.
service dessert_displaydiag /system/bin/sh -c "sleep 70; cd /sys/kernel/debug || exit; mount -t debugfs debugfs .; ( head -n 20000 dri/*/state dri/*/i915_display_info dri/*/i915_display_capabilities dri/*/eDP-1/*; xxd /sys/class/drm/card*-eDP-1/edid; dumpsys display; dumpsys SurfaceFlinger; dumpsys color_display; settings list system; settings list secure ) > /postinstall/dessert/logs/boot-$N/display.txt 2>&1"
    user root
    group root graphics
    seclabel u:r:shell:s0
    oneshot

# GPU warm-up / frequency diagnostics (started only when GFX_DEBUG=1, see dessert_configure_boot_debug): usb/gfxdiag.sh samples the
# Intel GPU frequency for a short window after boot and after each wake, into logs/boot-$N/gfx-freq.txt (issues #125, #162).
service dessert_gfxdiag /system/bin/sh /postinstall/dessert/gfxdiag.sh /postinstall/dessert/logs/boot-$N/gfx-freq.txt
    user root
    group root graphics
    seclabel u:r:shell:s0
    oneshot
    disabled

# Thunderbolt docks at the login screen (started only with DOCK_BEFORE_LOGIN=1): usb/dock_login.sh, log logs/boot-$N/dock-login.txt.
service dessert_dock_login /system/bin/sh /postinstall/dessert/dock_login.sh /postinstall/dessert/logs/boot-$N/dock-login.txt
    user root
    group root system log
    seclabel u:r:shell:s0
    oneshot
    disabled

# iptsd: touch screens and touchpads of Surfaces that send raw pictures of the fingers.
# The script exits when surface/iptsd is missing (it logs that) or the machine has no such touchpad; oneshot so init does not restart it.
service dessert_iptsd /system/bin/sh /postinstall/dessert/surface/iptsd-run.sh $N
    user root
    group root input
    seclabel u:r:shell:s0
    oneshot
    disabled

# The camera of laptops with Lunar or Panther Lake, first of all the Surface Laptop 7, and the camera bridge of the Latitude 7320.
service dessert_camera /system/bin/sh /postinstall/dessert/surface/surface-camera.sh $N
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

# Intel IPU6 MIPI cameras through Intel's public pack, every IPU6 laptop but the 7320 (installer/bin/ipu6-intel-camera.sh)
service dessert_intelcam /system/bin/sh /postinstall/dessert/installer/bin/ipu6-intel-camera.sh $N
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

# IPU3 camera bridge (Latitude 5290 2-in-1 and other Skylake/Kaby Lake IPU3 laptops), autorotate (5290 only), their diagnostics
service dessert_ipu3cam /system/bin/sh /postinstall/dessert/device/ipu3-camera.sh $N
    user root
    group root camera
    seclabel u:r:shell:s0
    oneshot
    disabled

service dessert_autorotate /system/bin/sh /postinstall/dessert/device/autorotate.sh $N
    user root
    group root input
    seclabel u:r:shell:s0
    oneshot
    disabled

service dessert_tabletdiag /system/bin/sh -c "sleep 75; sh /postinstall/dessert/device/diag.sh $N"
    user root
    group root input camera
    seclabel u:r:shell:s0
    oneshot
    disabled

# Surface laptops: lid, sleep and power profile.
service dessert_sleep_guard /system/bin/sh /postinstall/dessert/surface/sleep-guard.sh
    user root
    group root
    seclabel u:r:shell:s0
    disabled

# 120 Hz built-in panels: "Smooth display" on once per /data (usb/display_refresh.sh, logs/boot-N/refresh.txt). PEAK_REFRESH=0 skips it.
service dessert_refresh /system/bin/sh -c "[ '$PEAK_REFRESH' = 0 ] && exit 0; sh /postinstall/dessert/display_refresh.sh /postinstall/dessert/logs/boot-$N/refresh.txt"
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

# Slow Wi-Fi with Intel cards: reconnect after a sleep, or when the link stays slow (usb/wifi_resume.sh, logs/boot-N/wifi-resume.txt).
service dessert_wifi_resume /system/bin/sh /postinstall/dessert/wifi_resume.sh /postinstall/dessert/logs/boot-$N/wifi-resume.txt ${WIFI_RESUME:-auto}
    user root
    group root net_admin
    seclabel u:r:shell:s0
    oneshot
    disabled

# Quick Settings fixes (usb/rotation_tile.sh): no accelerometer = the Auto-rotate tile out, once per user (ROTATION_TILE=1 keeps it);
# the flashlight LED white:torch = the Dessert Toolbox's Flashlight tile enabled for every user and added once.
service dessert_rotation_tile /system/bin/sh -c "sh /postinstall/dessert/rotation_tile.sh /postinstall/dessert/logs/boot-$N/rotation-tile.txt '$ROTATION_TILE'"
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

# Apps Lab graphics on Intel (APPSLAB_NOCCS, usb/appslab_gfx.sh): INTEL_DEBUG=noccs for the Linux apps through the guest's
# /etc/ld.so.preload; keeps checking every minute (Apps Lab installs or resets its rootfs later). Log: appslab-gfx.txt.
service dessert_appslab_gfx /system/bin/sh -c "sh /postinstall/dessert/appslab_gfx.sh /postinstall/dessert/logs/boot-$N/appslab-gfx.txt '$APPSLAB_NOCCS' /postinstall/dessert/libdessert_noccs.so"
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

# Maker apps hidden above (ASUS_APPS): uninstall the copy Play had already put in /data (usb/oem_apps.sh). No package: nothing to do.
service dessert_oem_apps /system/bin/sh /postinstall/dessert/oem_apps.sh /postinstall/dessert/logs/boot-$N/oem-apps.txt $DESSERT_OEM_PKGS
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

# ACCESSIBILITY=talkback in dessert.cfg: the screen reader speaks from the first desktop on.
service dessert_talkback /system/bin/sh /postinstall/dessert/optimize.sh talkback $ACCESSIBILITY
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

# Button key log, logs/boot-N/keys.txt (dessert_keylog in hwdetect.sh): events of the button devices and the power/volume/mute keys
# of any device, never other keys. Stops after 600 lines.
service dessert_keylog /system/bin/sh -c ". /postinstall/dessert/hwdetect.sh; dessert_keylog /postinstall/dessert/logs/boot-$N/keys.txt"
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

# The first 6000 events of a touchpad whose taps get lost (DESSERT_TAPLOG_START above): only how fingers touch it, a minute or so of use.
service dessert_taplog /system/bin/sh -c "sleep 20; { dumpsys input | grep -A 70 'Touchpad Input Mapper'; echo '== events'; getevent -t -c 6000 ${_tapdev:-/dev/null}; } > /postinstall/dessert/logs/boot-$N/touchpad-taps.txt 2>&1"
    user root
    group root input
    seclabel u:r:shell:s0
    oneshot
    disabled

# Pen log, logs/boot-N/pen.txt (dessert_penlog in hwdetect.sh): the pen's axis ranges, then one summary line per stroke.
service dessert_penlog /system/bin/sh -c ". /postinstall/dessert/hwdetect.sh; dessert_penlog /postinstall/dessert/logs/boot-$N/pen.txt"
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

# Power button short press (POWER_BUTTON in dessert.cfg, dessert_power_button_cmd): Settings.Global power_button_short_press.
service dessert_powerbtn /system/bin/sh -c "sleep 5; $DESSERT_POWERBTN_CMD"
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

# Toolbox > Settings > System flags (usb/system_flags.sh): properties before SystemUI starts, the clipboard once the system is up.
service dessert_flags_early /system/bin/sh /postinstall/dessert/system_flags.sh early /postinstall/dessert/logs/boot-$N/system-flags.txt$DESSERT_FLAGS_ARGS
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled
service dessert_flags_late /system/bin/sh /postinstall/dessert/system_flags.sh late /postinstall/dessert/logs/boot-$N/system-flags.txt$DESSERT_FLAGS_ARGS
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

# Not oneshot: a forced Doze must not outlive the script that ends it (usb/deep_doze.sh).
service dessert_deep_doze /system/bin/sh /postinstall/dessert/deep_doze.sh /postinstall/dessert/logs/boot-$N/doze.txt
    user root
    group root
    seclabel u:r:shell:s0
    disabled

service dessert_user_defaults /system/bin/sh /postinstall/dessert/user_defaults.sh /data/local/tmp/dessert-user-defaults /postinstall/dessert/logs/boot-$N/user-defaults.txt
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

# "Device name" in Settings (Settings.Global.device_name): follows DEVICE_MODEL (resolved at the top of hook.sh) unless it was
# renamed in Android's Settings (usb/device_name.sh).
service dessert_devname /system/bin/sh /postinstall/dessert/device_name.sh "$DEVICE_MODEL" "$(sed -n 's/^ro.product.vendor.model=//p' /new/vendor/build.prop 2>/dev/null | tail -n 1 | tr -cd 'A-Za-z0-9 ._+-')" /data/local/tmp/dessert-device-name /postinstall/dessert/logs/boot-$N/device-name.txt
    user root
    group root
    seclabel u:r:shell:s0
    oneshot
    disabled

# Checks the screen lock's PIN (gatekeeper/), for Google's one, which needs the Trusty machine.
service dessert_soft_gk /postinstall/dessert/soft_gk
    interface aidl android.hardware.gatekeeper.IGatekeeper/default
    seclabel u:r:hal_gatekeeper_default:s0
    class hal
    user system
    group system

$DESSERT_THERMAL_RC

$DESSERT_GPS_RC

$FPRC

$DESSERT_ATH11K_PS_RC

# Google keeps keys in a small virtual machine, Trusty, which only Google's kernel can protect from the rest. Our kernel runs it as an ordinary
# one: "protected" is hidden from Android (vendor/build.prop, below), so the launcher takes it that way, whenever somebody asks for keys.
on early-init
    setprop ro.boot.hypervisor.vm.supported 1
    # Shared memory by memfd for every app. For older apps (the setup assistant is one) Android would use /dev/ashmem, whose driver is not in
    # our kernel; what they then ask of the memfd, the kernel answers (ashmem_shim).
    setprop sys.use_memfd true
    # Google's product/etc/build.prop sets remote_provisioning.{tee,strongbox}.rkp_only=1: keystore2 then fails every key
    # generation with an attestation challenge ("Trying to get IRPC name" / HARDWARE_TYPE_UNAVAILABLE: the RKP HAL is hidden
    # with Trusty). With 0 it falls back to the KeyMint's own attestation key (km_compat's software one): attested keys
    # generate, with a software-rooted chain that remote verifiers (e.g. the phone side of phone mirroring) still reject.
    setprop remote_provisioning.tee.rkp_only 0
    setprop remote_provisioning.strongbox.rkp_only 0
$DESSERT_APPCAST_PROPS
$DESSERT_CAMDEBUG_PROPS
on init && property:trusty.security_vm.enabled=1
    setprop desktop.security_vm.vm_image /system_ext/etc/vm/trusty_vm/desktop_trusty_ext_boot_signed.elf
    setprop trusty.security_vm.vm_cid 200
    setprop trusty.security_vm.nonsecure_vm_ready 1
    setprop ro.hardware.trusty_ipc_dev.gatekeeper VSOCK:200:0
    setprop storageproxyd_system.trusty_ipc_dev VSOCK:200:0

# Start Trusty before clients can connect. KVM tracing is separately opt-in because it is noisy.
on early-fs
$DESSERT_KVM_TRACE_SETUP
    # Before anybody can ask it for something: a question that comes too early is lost.
    start trusty_security_protected_vm_launcher
$DESSERT_KVM_TRACE_ON

on post-fs
$DESSERT_LOGCAT_START
    start dessert_sync
    start dessert_crashlog
on post-fs-data
$DESSERT_LOGCAT_START
$DESSERT_APPCAST_START
$DESSERT_CAMDEBUG_LOG
    start dessert_sync
    start dessert_crashlog
    start dessert_ksu
RC
  # apex_patch.sh patches libraries inside Google's APEX packages. Those are signed, so that is done to a copy, after apexd has opened the
  # packages and before the first app starts: right after the line of init.rc that waits for apexd.
  _aw='    wait_for_prop apexd.status activated'
  if [ -f $G/apex_patch.sh ] && [ "$(grep -cx "$_aw" /tmp/sysinit/hw/init.rc)" = 1 ]; then
    sed -i "s#^$_aw\$#&\n    exec u:r:shell:s0 root root -- /system/bin/sh /postinstall/dessert/apex_patch.sh#" /tmp/sysinit/hw/init.rc
    log "hook: apex_patch.sh runs once the APEX packages are open"
  else
    log "hook: apex_patch NOT installed (no apex_patch.sh, or init.rc has no single line \"$_aw\")"
  fi
  if mount -t tmpfs -o mode=0755 tmpfs /new/system/etc/init && cp -a /tmp/sysinit/. /new/system/etc/init; then
    log "hook: our services are in Android's init ($(ls /new/system/etc/init | wc -l) files); logs in dessert/logs/boot-$N"
  else
    log "hook: init overlay FAILED: Android starts without our services and logs"
  fi
else
  log "hook: bind /dessert -> /postinstall FAILED: Android starts without our services and logs"
fi

# --- vendor/build.prop ---
# Google's properties for its own laptop, with ours instead where this computer differs.
# DENSITY in dessert.cfg: how big things are drawn (Google: 260). "auto" goes by the pixels of the first screen that is on.
dessert_density() { # WIDTHxHEIGHT
  _dw=${1%%x*} _dh=${1#*x}
  if   [ $_dw -gt 2880 ]; then echo 320
  elif [ $_dw -gt 2560 ]; then echo 240
  elif [ $_dw -gt 1920 ]; then echo 220
  elif [ $_dw -gt 1600 ] && [ $_dh -ge 1200 ]; then echo 180
  elif [ $_dw -gt 1366 ]; then echo 160
  else echo 140; fi
}
case ${DENSITY:-auto} in auto)
  DENSITY=
  for _dc in $(grep -lx connected /sys/class/drm/card*-*/status 2>/dev/null); do
    _dm=$(sed -n '1s/^\([0-9]*x[0-9]*\).*/\1/p' ${_dc%status}modes)
    [ -n "$_dm" ] || continue
    DENSITY=$(dessert_density $_dm); log "hook: screen $_dm: density $DENSITY"
    break
  done ;;
esac
case "$DENSITY" in *[!0-9]*) DENSITY= ;; esac

# DEVICE_SERIAL (dessert.cfg, opt-in): ro.serialno / ro.boot.serialno, which are otherwise unknown here. auto = the laptop's DMI serial.
# Only letters and digits are kept. The serial itself is never logged (logs go into reports).
if [ "${DEVICE_SERIAL:-}" = "auto" ]; then
  DEVICE_SERIAL=$(cat /sys/class/dmi/id/product_serial 2>/dev/null)
  DEVICE_SERIAL=$(printf '%s' "$DEVICE_SERIAL" | tr -cd 'A-Za-z0-9')
  case "$DEVICE_SERIAL" in
    None|Defaultstring|DefaultString|SystemSerialNumber|TobefilledbyOEM|ToBeFilledByOEM|0|00000000) DEVICE_SERIAL="" ;;
  esac
  command -v log >/dev/null 2>&1 && { [ -n "$DEVICE_SERIAL" ] && log "hook: DEVICE_SERIAL=auto: DMI serial used (${#DEVICE_SERIAL} chars)" || log "hook: DEVICE_SERIAL=auto: no usable DMI serial"; }
else
  DEVICE_SERIAL=$(printf '%s' "${DEVICE_SERIAL:-}" | tr -cd 'A-Za-z0-9')
fi
# DROP: the lines of Google's that go. Always: "protected" virtual machines (there are none here), and wide colours and HDR: with those Android
# tells an ordinary sRGB screen that it gets BT.2020 colours, and everything looks pale (the kernel's side: i915_edp_colorspace).
DROP="^ro.surface_flinger.has_(wide_color|HDR)_display=|^ro.boot.hypervisor.protected_vm.supported="
[ "$GPU_SW" = 1 ] && DROP="$DROP|^ro.surface_flinger.supports_background_blur=|^persist.sys.sf.disable_blurs=|^ro.launcher.blur.appLaunch=|^ro.vendor.hwc.use_overlay_planes=|^vendor.hwc.drm.use_overlay_planes=|^vendor.hwc.drm.scale_with_gpu=|^vendor.hwc.drm.enable_color_pipeline=|^ro.hwui.use_vulkan=|^ro.surface_flinger.default_composition_pixel_format=|^debug.renderengine.backend=|^debug.renderengine.graphite=|^debug.renderengine.graphite_desktop_optin=|^debug.renderengine.vulkan=|^ro.hwui.render_ahead=|^ro.surface_flinger.max_frame_buffer_acquired_buffers=|^debug.sf.enable_gl_backpressure="   # blur on the CPU is far too slow
# drm_hwcomposer logs at VERBOSE on every frame on i915 ("Missing optional LOG_GAMMA_LUT property, falling back to
# GAMMA_LUT": 5,745 lines in two minutes on the Latitude 7320, the largest logcat source). WARN keeps its real warnings,
# which is what debugging the colour pipeline needs; DRMHWC_VERBOSE=1 in dessert.cfg keeps the vendor level.
[ "${DRMHWC_VERBOSE:-0}" != 1 ] && DROP="$DROP|^log.tag.drmhwc=|^persist.log.tag.drmhwc="
[ -n "$DENSITY" ] && DROP="$DROP|^ro.sf.lcd_density="
# --- Bluetooth LE link speed (tested by tools/test_bt_link.sh) ---
# Google's stack opens an LE link at 10-20 ms ("aggressive") and, once the services are known, slows it to its "relaxed" values, 30-50 ms
# (l2cble_start_conn_update, "Relaxing aggressive initial connection parameters"). A mouse that asked for its own speed too early must
# wait 30 s before it may ask again (Bluetooth Core, T_GAP(conn_param_timeout)): the pointer crawls for that long after every reconnect
# (issue 125). So "relaxed" becomes 11.25-15 ms here, the usual speed of a mouse. A device that asks for a slower link still gets it.
# Unit 1.25 ms. le_conn_params.cc puts all four values back to Google's if min > max, min < 6, or both "aggressive" values (8 and 16)
# are above the "relaxed" ones.
dessert_bt_link_props() {
  echo "bluetooth.core.le.min_connection_interval_relaxed=9"
  echo "bluetooth.core.le.max_connection_interval_relaxed=12"
}
# --- end Bluetooth LE link speed ---
# --- night light (i915) ---
# Night Light on i915 when the GPU draws (with GPU_SW=1 the block below already sets the colour pipeline off). Our kernel makes
# the pipe ignore gamma and CTM (i915_ignore_gamma.sh) and gives planes a Bypass-only COLOR_PIPELINE (i915_color_pipeline.sh),
# so Android's colour transform only reaches the screen when SurfaceFlinger draws it into the frame on the GPU. Google's vendor
# build.prop asks for the xe colour pipeline (enable_color_pipeline=true: drm_hwcomposer then tries hardware colour management,
# "Failed to commit pset ret=-22", Night Light glitches) and forces colour mode 13 (BT.2020) on an sRGB panel; and it lets
# fullscreen video go on an NV12 overlay plane that the transform never touches (the video loses the tint). Fix from
# VigneshVijayK/gbos86-nightlight-fix v2.0 (MIT, tested on an Infinix XL422 with our kernel #64). NIGHTLIGHT_FIX=0 in dessert.cfg
# keeps Google's values; HWC_OVERLAYS=1 keeps overlay planes (less GPU work for video, but no Night Light over it).
# Sets NL_I915=1 when it applies. Tested by tools/test_night_light.sh.
dessert_night_light_drop() {
  NL_I915=0; NL_OVERLAYS=0
  [ "${GPU_SW:-0}" = 1 ] && return 0
  dessert_gpu_cards 2>/dev/null | grep -q ' i915$' || return 0
  [ "${NIGHTLIGHT_FIX:-1}" = 0 ] && { log "hook: night light: Google's colour pipeline values kept (NIGHTLIGHT_FIX=0)"; return 0; }
  NL_I915=1
  DROP="$DROP|^vendor.hwc.drm.enable_color_pipeline=|^vendor.hwc.drm.force_color_mode="
  if [ "${HWC_OVERLAYS:-0}" = 1 ]; then NL_OVERLAYS=1; else DROP="$DROP|^ro.vendor.hwc.use_overlay_planes="; fi
  log "hook: night light: i915 colour pipeline off, colour mode not forced, overlay planes $([ $NL_OVERLAYS = 1 ] && echo 'kept (HWC_OVERLAYS=1: no tint over video)' || echo 'off (video drawn by the GPU, tinted)')"
}
dessert_night_light_props() {
  [ "$NL_I915" = 1 ] || return 0
  echo vendor.hwc.drm.enable_color_pipeline=false
  [ "$NL_OVERLAYS" = 1 ] || echo "ro.vendor.hwc.use_overlay_planes=false"
}
# --- end night light ---
# What changes when Google's own graphics driver is not in use (dessert_gpu_ours). GPU_VK: which one is; GPU_UI_IS: what windows are drawn with.
dessert_other_gpu_props() {
  # optimize.sh switches animations off when the processor has to draw them; RADV and hasvk draw on the graphics card (issue 53).
  case ${GPU_VK:-} in radv|hasvk) ;; *) echo ro.dessert.software_rendering=1 ;; esac
  # Blur costs the most. Then: show a picture as soon as it is there, with two of them in the queue at most.
  # default_composition_pixel_format 2 is RGBX: Intel's screens up to the 8th generation refuse a picture with transparency (RGBA), and then
  # stay black ("could not create drm fb -22"). All others take RGBX as well.
  # enable_color_pipeline: Google's screen service (drm_hwcomposer) would only use layers with the new colour settings, which amdgpu's do not
  # have yet; it then finds no screen at all (Ryzen 3 3350U, boot 6).
  cat <<PROPS
ro.surface_flinger.supports_background_blur=0
persist.sys.sf.disable_blurs=1
ro.launcher.blur.appLaunch=0
ro.surface_flinger.max_frame_buffer_acquired_buffers=2
ro.hwui.render_ahead=0
debug.sf.enable_gl_backpressure=0
debug.sf.rounded_corner_opaque_optimization=true
ro.surface_flinger.default_composition_pixel_format=2
vendor.hwc.drm.enable_color_pipeline=false
vendor.hwc.drm.use_overlay_planes=0
PROPS
  # The mouse pointer has a layer of its own on Intel. Without it every movement draws the whole screen again, which on the processor alone
  # means seconds of delay. Other cards: one layer, and scaling by the graphics driver.
  if dessert_gpu_cards | grep -qE ' (i915|xe)$'; then
    echo ro.vendor.hwc.use_overlay_planes=true
  else
    printf '%s\n' ro.vendor.hwc.use_overlay_planes=false vendor.hwc.drm.scale_with_gpu=1
  fi
  # Windows and the screen are drawn with Vulkan only by a RADV that has two queues for it: Android asks for two and apps end without (Ryzen
  # 3 3350U, more than 300 times). OpenGL (ANGLE, on the same driver) needs one, and builds fewer programs while it draws than Google's
  # Graphite, which matters on the processor.
  if [ "${GPU_UI_IS:-gl}" = vulkan ]; then
    printf '%s\n' ro.hwui.use_vulkan=true debug.renderengine.vulkan=true
  else
    printf '%s\n' ro.hwui.use_vulkan=false debug.renderengine.vulkan=false debug.renderengine.backend=skiaglthreaded \
      debug.renderengine.graphite=false debug.renderengine.graphite_desktop_optin=false
  fi
}
dessert_night_light_drop
[ "${GPU_ARL:-0}" = 1 ] && DROP="$DROP|^ro.vendor.hwc.use_overlay_planes=|^vendor.hwc.drm.use_overlay_planes=|^vendor.hwc.drm.enable_color_pipeline="
[ -n "$DEVICE_MODEL" ] && DROP="$DROP|^ro.product.(vendor.)?(model|marketname)="
[ -n "$DEVICE_SERIAL" ] && DROP="$DROP|^ro.(boot.)?serialno="
# --- monitors (tested by tools/test_monitor_settings.sh) ---
# Which sockets Google's screen program (drm_hwcomposer) takes for the built-in screen, and whether it uses more screens than that. Google
# sets neither. DISPLAY_PRIMARY: names from hwdetect.txt without "card1-", with commas. DISPLAY_EXTERNAL: 1 or 0.
HWC_PROPS=
dessert_hwc_prop() { # NAME VALUE SETTING
  DROP="$DROP|^vendor.hwc.drm.$1="
  HWC_PROPS="${HWC_PROPS}vendor.hwc.drm.$1=$2
"
  log "hook: monitors: $1=$2 ($3)"
}
case ${DISPLAY_PRIMARY:-} in
  '') ;;
  *[!A-Za-z0-9,_-]*) log "hook: monitors: DISPLAY_PRIMARY=$DISPLAY_PRIMARY is not a list like DP-1,HDMI-A-1";;
  *) dessert_hwc_prop internal_display_names "$DISPLAY_PRIMARY" DISPLAY_PRIMARY;;
esac
case ${DISPLAY_EXTERNAL:-} in
  '') ;;
  0) dessert_hwc_prop enable_external_displays false DISPLAY_EXTERNAL;;
  1) dessert_hwc_prop enable_external_displays true DISPLAY_EXTERNAL;;
  *) log "hook: monitors: DISPLAY_EXTERNAL=$DISPLAY_EXTERNAL is neither 1 nor 0";;
esac
# --- end monitors ---
dessert_slow_disk "$(awk -v g="$G/" 'index(g, $2 "/") == 1 && $1 ~ /^\/dev\// { d = $1 } END { print d }' /proc/mounts)"
{ grep -v -E "$DROP" /new/vendor/build.prop
  printf %s "$HWC_PROPS"
  printf 'ro.surface_flinger.has_%s_display=false\n' wide_color HDR
  dessert_night_light_props
  dessert_bt_link_props
  [ "${GPU_ARL:-0}" = 1 ] && printf '%s\n' ro.vendor.hwc.use_overlay_planes=true vendor.hwc.drm.use_overlay_planes=0 vendor.hwc.drm.enable_color_pipeline=false
  if [ "${DRMHWC_VERBOSE:-0}" != 1 ]; then
    printf '%slog.tag.drmhwc=WARN\n' '' persist.
  fi
  # touchpad-inhibitor polls once a second for the detachable keyboard's touchpad and logs 3 lines each time it is absent
  # (2,142 of boot-5's logcat lines, 2026-11-22, pushing real logs out of the rotated files). It must keep running: it is what
  # inhibits the touchpad when the keyboard is attached and folded. ERROR keeps its real failures.
  echo "log.tag.touchpad-inhibitor=ERROR"
  # Google's Wi-Fi HAL logs two DEBUG lines for every nl80211 event ("responseHandler called", "event len = N"): about 6,000
  # lines per boot on the Latitude 7320 (NVMe boot 16), the largest logcat source, pushing the early boot out of the rotated
  # files. INFO keeps its warnings and errors; LOGCAT_FULL=1 in dessert.cfg keeps the vendor level.
  [ "${LOGCAT_FULL:-0}" = 1 ] || echo "log.tag.android.hardware.wifi-service=INFO"
  # Read by optimize.sh (dessert_cpu_power): keep the CPU at "performance" after boot.
  if [ "${CPUPERF:-0}" = 1 ]; then echo "ro.dessert.cpu_performance=1"; fi
  # Read by optimize.sh (dessert_device_power): DEVICE_POWER_SAVING=1 lets the other parts of the laptop sleep while nobody uses them.
  [ "${DEVICE_POWER_SAVING:-0}" = 1 ] && echo "ro.dessert.device_power_saving=1"
  # Read by optimize.sh (dessert_touchpad_defaults): TOUCHPAD_DEFAULTS=0 keeps Google's touchpad defaults.
  [ "${TOUCHPAD_DEFAULTS:-1}" = 0 ] && echo "ro.dessert.touchpad_defaults=0"
  # Read by optimize.sh (dessert_quiet_shutdown): "Start screen" Dessert or black also keeps the shutdown free of text.
  [ "${LEGACY_BOOT_SCREEN:-0}" != 1 ] && echo "ro.dessert.legacy_boot_screen=0"
  # Read by optimize.sh (dessert_battery_apps): BATTERY_OPTIMIZE_GOOGLE=1 takes Chrome and the Google app off the battery allowlist.
  [ "${BATTERY_OPTIMIZE_GOOGLE:-0}" = 1 ] && echo "ro.dessert.battery_optimize_google=1"
  # Read by optimize.sh (dessert_appcast): HIDE_APPCAST=0 keeps App Cast UI entries; DISABLE_PHONEHUB=1 disables com.google.ambient.streaming.
  [ "${HIDE_APPCAST:-1}" = 0 ] && echo "ro.dessert.hide_appcast=0"
  [ "${DISABLE_PHONEHUB:-0}" = 1 ] && echo "ro.dessert.disable_phonehub=1"
  dessert_cpu_limits_props
  dessert_slow_disk_props
  case "${POWER_MODE:-auto}" in auto|off|quiet|cool|balanced|performance) echo "ro.dessert.power_mode=${POWER_MODE:-auto}" ;; *) echo "ro.dessert.power_mode=auto" ;; esac
  [ "$GPU_SW" != 1 ] || dessert_other_gpu_props
  [ -z "$DENSITY" ] || echo "ro.sf.lcd_density=$DENSITY"
  [ -z "$DEVICE_MODEL" ] || for _pm in model marketname vendor.model vendor.marketname; do echo "ro.product.$_pm=$DEVICE_MODEL"; done
  [ -z "$DEVICE_SERIAL" ] || for _pm in serialno boot.serialno; do echo "ro.$_pm=$DEVICE_SERIAL"; done
  case ${WIFI_COUNTRY:-} in [A-Z][A-Z]) echo ro.boot.wificountrycode=$WIFI_COUNTRY ;; esac
} > /tmp/vendor.build.prop
dessert_over /tmp/vendor.build.prop /new/vendor/build.prop "vendor/build.prop: density ${DENSITY:-as Google has it}, other graphics driver ${GPU_SW:-0}"
# --- end vendor/build.prop ---

# powertool's SoC slider (tested by tools/test_power.sh): its rc runs powertool at every slider move, and powertool writes
# platform-profile-0, which without Intel's slider is the laptop's own firmware profile (see dessert_soc_slider in optimize.sh).
dessert_powertool_rc() { # SRC_RC OUT_RC: the rc with that one action sent through optimize.sh
  sed 's#^\( *exec_background\) .*/vendor/bin/powertool set-soc-slider \(\${vendor\.powerhal\.socslider}\) *$#\1 u:r:shell:s0 root root -- /system/bin/sh /postinstall/dessert/optimize.sh slider \2#' "$1" > "$2" 2>/dev/null
  grep -q 'optimize\.sh slider' "$2" && ! grep -q 'powertool set-soc-slider' "$2"
}
_ptrc=/new/vendor/etc/init/powertool.rc
if [ -f "$_ptrc" ]; then
  if dessert_powertool_rc "$_ptrc" /tmp/powertool.rc && mount --bind /tmp/powertool.rc "$_ptrc"; then
    log "hook: powertool: SoC slider moves go through optimize.sh (only Intel's slider is driven)"
  else
    log "hook: powertool: rc kept (its SoC slider action was not found, or the bind failed)"
  fi
fi

# Keyboard backlight (tested by tools/test_kbd_backlight.sh): Google's IDC for the built-in keyboard points Android's keyboard
# backlight at the Chromebook EC's LED (/sys/devices/platform/GOOG0002:00/leds/chromeos::kbd_backlight). Elsewhere that path does
# not exist, so Android could never set the backlight and logged "EventHub: Can not write to file" on every key press (Latitude
# 7320, NVMe boot 14: 650 times in two minutes). dessert_kbd_backlight_idc writes a copy that points at this laptop's own
# *::kbd_backlight LED (dell::kbd_backlight here), with brightness steps that land on each of its levels: Android's levels are
# 0-255 and EventHub scales them by the LED's max_brightness (Dell: 2 levels), so Google's 0..54 would all round to off.
dessert_kbd_backlight_idc() { # SRC_IDC OUT_IDC [SYSFS_ROOT]: prints "LED_DIR MAX" when it wrote OUT_IDC
  _ks=${3:-}
  _kn=$(sed -n 's/^device\.additionalSysfsLedsNode *= *//p' "$1" 2>/dev/null | head -n 1)
  [ -n "$_kn" ] || return 1
  [ -d "$_ks$_kn" ] && return 1                       # Google's LED exists (a real Googlebook): keep its file
  for _kl in "$_ks"/sys/class/leds/*::kbd_backlight; do
    [ -e "$_kl" ] || continue
    _kd=$(readlink -f "$_kl") || continue
    _kd=${_kd#"$_ks"}
    _km=$(cat "$_kl/max_brightness" 2>/dev/null)
    case $_km in ''|*[!0-9]*|0) continue;; esac
    _kv=0; _ki=1
    while [ "$_ki" -le "$_km" ] && [ "$_ki" -le 20 ]; do
      _kv="$_kv,$(( (255 * _ki + _km - 1) / _km ))"; _ki=$((_ki + 1))
    done
    sed -e "s#^device\.additionalSysfsLedsNode *=.*#device.additionalSysfsLedsNode = $_kd#" \
        -e "s#^keyboard\.backlight\.brightnessLevels *=.*#keyboard.backlight.brightnessLevels = $_kv#" "$1" > "$2" || return 1
    echo "$_kd $_km"
    return 0
  done
  return 1
}
# The LED's brightness file is root 0644, but EventHub writes it from system_server (uid system): every write failed with
# "EventHub: Can not write to file, error: Permission denied" (7320, NVMe boot 16: 305 times; SELinux was permissive, so it is
# the file mode). Hand it to system:system 0664, as Google's init does for the Chromebook EC's LED. sysfs keeps the owner
# across switch_root, and ueventd has no rule for this LED that would reset it.
dessert_kbd_backlight_owner() { # LED_DIR [SYSFS_ROOT]
  _kf=${2:-}$1/brightness
  [ -f "$_kf" ] || return 1
  chown 1000:1000 "$_kf" && chmod 0664 "$_kf"
}
# Dell and ThinkPad firmware switches the light itself (Fn+F10, Fn+Space) and dims it when idle. Android is not told: it writes its own
# level again at every key press or touch, so the light went off at once (Latitude 7400, 2026-12-18), and each write is a firmware
# call. There the laptop keeps its light, as under Windows. The 7320 Detachable stays with Android, where it was tested.
# Every other laptop: Android only with a light sensor that the selected sensor HAL gives it. Without one it writes 0 at each key press
# (gbOS86 PR 175, issues 152, 156, 166: Vivobook X1502ZA, XPS 13 9365). A Chromebook's light (chromeos::) has no keys of its own in the
# firmware, so it always stays with Android.
dessert_kbd_light_owner() { # [SYSFS_ROOT]: laptop or android. KBD_LIGHT in dessert.cfg: auto (default) | laptop | android
  case ${KBD_LIGHT:-auto} in laptop|android) echo "$KBD_LIGHT"; return 0;; esac
  [ "$(cat "${1:-}/sys/class/dmi/id/product_name" 2>/dev/null)" = "Latitude 7320 Detachable" ] && { echo android; return 0; }
  [ -e "${1:-}/sys/class/leds/chromeos::kbd_backlight" ] && { echo android; return 0; }
  for _kl in "${1:-}/sys/class/leds/dell::kbd_backlight" "${1:-}/sys/class/leds/tpacpi::kbd_backlight"; do
    [ -e "$_kl" ] && { echo laptop; return 0; }
  done
  if [ "${DESSERT_SENSOR_HAL_SELECTED:-0}" = 1 ]; then
    for _kl in "${1:-}"/sys/bus/iio/devices/*/name; do [ "$(cat "$_kl" 2>/dev/null)" = als ] && { echo android; return 0; }; done
  fi
  for _kl in "${1:-}"/sys/class/leds/*::kbd_backlight; do
    [ -e "$_kl" ] && { echo laptop; return 0; }
  done
  echo android
}
dessert_kbd_light_off_idc() { # SRC_IDC OUT_IDC: the keyboard without a backlight for Android
  sed -e '/^device\.additionalSysfsLedsNode *=/d' -e '/^keyboard\.backlight\.brightnessLevels *=/d' "$1" > "$2"
}
_kbi=/new/vendor/usr/idc/AT_Translated_Set_2_keyboard.idc
if [ -f "$_kbi" ] && [ "$(dessert_kbd_light_owner)" = laptop ]; then
  dessert_kbd_light_off_idc "$_kbi" /tmp/AT_Translated_Set_2_keyboard.idc && mount --bind /tmp/AT_Translated_Set_2_keyboard.idc "$_kbi" \
    && log "hook: keyboard backlight: the laptop's own (KBD_LIGHT=${KBD_LIGHT:-auto}); Android does not touch it" \
    || log "hook: keyboard backlight: bind of the keyboard IDC FAILED"
elif [ -f "$_kbi" ]; then
  if _kbl=$(dessert_kbd_backlight_idc "$_kbi" /tmp/AT_Translated_Set_2_keyboard.idc); then
    mount --bind /tmp/AT_Translated_Set_2_keyboard.idc "$_kbi" \
      && log "hook: keyboard backlight: Android now drives ${_kbl% *} (max_brightness ${_kbl##* }) instead of the Chromebook EC's LED" \
      || log "hook: keyboard backlight: bind of the keyboard IDC FAILED"
    dessert_kbd_backlight_owner "${_kbl% *}" \
      && log "hook: keyboard backlight: ${_kbl% *}/brightness is now system:system 0664" \
      || log "hook: keyboard backlight: could not hand ${_kbl% *}/brightness to system (Android cannot set it)"
  else
    log "hook: keyboard backlight: Google's IDC kept (its LED exists, or no *::kbd_backlight LED: $(ls /sys/class/leds 2>/dev/null | tr '\n' ' '))"
  fi
fi
# --- native bridge (ARM apps) ---
# Google's image runs ARM-only apps through a native bridge and has two: Intel's Houdini (libhoudini.so, the image's
# default) and Google's Berberis (libndk_translation.so, activated by berberis_arm_or_arm64.rc). On AMD CPUs Houdini fails
# to initialize (0x00010002), breaking every arm64-only app such as SettingsIntelligence (Settings search), so auto picks
# Berberis there. NATIVE_BRIDGE in dessert.cfg: auto (default), houdini, ndk or berberis (try the other one when an ARM app fails;
# Houdini's freezes in some arm64 games on Intel are fixed by libnb below; Berberis remains the other choice).
dessert_native_bridge_pick() {
  case ${NATIVE_BRIDGE:-auto} in
    houdini|libhoudini.so) echo houdini;;
    ndk|berberis|libndk_translation.so) echo ndk;;   # berberis: the name main's first version of this option used
    *) if grep -q 'AuthenticAMD' "${CPUINFO:-/proc/cpuinfo}" 2>/dev/null; then echo ndk; else echo houdini; fi;;
  esac
}
# libnb (tools/libnb, SGNight/libnb, Apache-2.0): a shim that ART loads as the bridge. It loads Google's unmodified
# libhoudini.so, fixes 7 bytes of it in memory (each checked first, so another Houdini build is left alone) and forwards
# every call: 3 bytes end Houdini's workspace deadlock (ARM64 games freeze with "App isn't responding" or never draw a frame),
# 4 skip its GenuineIntel checks (inert on Intel; on AMD they let Houdini start at all). LIBNB=0 in dessert.cfg = plain Houdini.
# ART loads the bridge by name from the system linker namespace, so libnb.so goes into /system_ext/lib64 (an overlay; one on
# /system/lib64 would hide the libraries bound there by early_patch.sh). Its tmpfs is under /dev, which stage0 carries into
# the new root (a source in initramfs /tmp is deleted by switch_root). $1 = /new.
dessert_libnb_stage() {
  [ "${LIBNB:-1}" = 0 ] && { log "hook: native bridge: libnb off (LIBNB=0 in dessert.cfg), Houdini runs unpatched"; return 1; }
  [ -s "${G:-/dessert}/libnb.so" ] || { log "hook: native bridge: libnb.so missing in dessert/, Houdini runs unpatched"; return 1; }
  [ -d "$1/system_ext/lib64" ] || { log "hook: native bridge: no /system_ext/lib64 for libnb.so, Houdini runs unpatched"; return 1; }
  _ln_tmp=${LIBNB_TMP:-/dev/.dessert-libnb}
  if ! { mkdir -p "$_ln_tmp" && mount -t tmpfs -o size=4m,mode=0755 tmpfs "$_ln_tmp"; }; then
    log "hook: native bridge: cannot make $_ln_tmp, Houdini runs unpatched"; return 1
  fi
  if ! { cp "$G/libnb.so" "$_ln_tmp/libnb.so" && chmod 0644 "$_ln_tmp/libnb.so" &&
         mount -t overlay overlay -o "lowerdir=$_ln_tmp:$1/system_ext/lib64" "$1/system_ext/lib64"; }; then
    umount "$_ln_tmp" 2>/dev/null; log "hook: native bridge: libnb overlay on /system_ext/lib64 failed, Houdini runs unpatched"; return 1
  fi
  # Arm64 executables (binfmt_misc -> /system/bin/houdini64): Google's init.houdini.rc registers them on the property value
  # libhoudini.so, which no longer matches. /system/etc/init is the tmpfs copy made above, so its trigger is renamed in place.
  # houdini64 links libhoudini.so itself, so that path keeps running Houdini unpatched (games use the app path above).
  _ln_rc=$1/system/etc/init/init.houdini.rc
  if [ -f "$_ln_rc" ] && grep -q '^on property:ro\.dalvik\.vm\.native\.bridge=libhoudini\.so$' "$_ln_rc"; then
    sed 's/^on property:ro\.dalvik\.vm\.native\.bridge=libhoudini\.so$/on property:ro.dalvik.vm.native.bridge=libnb.so/' "$_ln_rc" > "$_ln_tmp/rc" \
      && cat "$_ln_tmp/rc" 2>/dev/null > "$_ln_rc" || log "hook: native bridge: init.houdini.rc not writable, ARM64 executables (not apps) will not run"
    rm -f "$_ln_tmp/rc"
  fi
  log "hook: native bridge: libnb.so $(sha256sum "$G/libnb.so" | cut -c1-12) staged in /system_ext/lib64 (logcat tag libnb shows the 7 patch checks)"
  return 0
}
# Optional: another Berberis. dessert/berberis17.tar.gz (the user's own copy of the files from Google's Android 17 emulator image; they are
# Google's, so never in this repo or an update; layout in docs/arm-translation.md) replaces the image's one while Berberis is the bridge.
# From gbOS86 PR #172 (fixed ARM64 game crashes on an ASUS ExpertBook P1403CVA; not tried by us). All or nothing: an incomplete bundle or a
# failed mount leaves the image's Berberis. $1 = /new. The tmpfs is under /dev for the same reason as libnb's.
#
# $1 = cpuinfo template, $2 = /sys/.../cpu/present ("0-3,6"). Prints the first CPU's block once per CPU of this machine.
dessert_berberis_cpuinfo() {
  awk -v list="$(cat "$2" 2>/dev/null)" '
    /^processor[ \t]*:/ { if (seen++) exit; next }
    seen && NF { body = body $0 "\n" }
    END {
      if (body == "" || list !~ /^[0-9]+(-[0-9]+)?(,[0-9]+(-[0-9]+)?)*$/) exit 1
      n = split(list, r, ",")
      for (i = 1; i <= n; i++) { m = split(r[i], e, "-"); for (c = e[1] + 0; c <= e[m] + 0; c++) printf "processor\t: %d\n%s\n", c, body }
    }' "$1"
}
dessert_berberis_stage() {
  _bb_tar=${G:-/dessert}/berberis17.tar.gz
  [ -s "$_bb_tar" ] || return 1
  _bb_tmp=${BERBERIS_TMP:-/dev/.dessert-berberis}; _bb_done=
  _bb_no() {
    for _bb_m in $_bb_done; do umount "$_bb_m" 2>/dev/null; done
    log "hook: native bridge: berberis17.tar.gz NOT used ($1), the image's own Berberis stays"; return 1
  }
  if ! { mkdir -p "$_bb_tmp" && mount -t tmpfs -o size=768m,mode=0755 tmpfs "$_bb_tmp"; }; then _bb_no "cannot make $_bb_tmp"; return 1; fi
  _bb_done=$_bb_tmp
  tar -xzf "$_bb_tar" -C "$_bb_tmp" 2>/dev/null || { _bb_no "cannot unpack it"; return 1; }
  _bb_run=ndk_translation_program_runner_binfmt_misc_arm64
  for _bb_f in lib64/libndk_translation.so lib64/libberberis_exec_region.so lib64_arm64/libc.so bin_arm64/app_process64 bin_arm64/linker64 bin/$_bb_run etc/cpuinfo.arm64.txt; do
    [ -f "$_bb_tmp/$_bb_f" ] && [ ! -L "$_bb_tmp/$_bb_f" ] && [ -s "$_bb_tmp/$_bb_f" ] || { _bb_no "$_bb_f is missing in it"; return 1; }
  done
  for _bb_f in lib64/libndk_translation.so lib64/libberberis_exec_region.so lib64/berberis/arm64 bin/$_bb_run etc/berberis/cpuinfo.arm64.txt build.prop; do
    [ -e "$1/system/$_bb_f" ] || { _bb_no "this Google build has no /system/$_bb_f"; return 1; }
  done
  # /system/bin gets a read-only overlay: the program runner, berberis/arm64/ and arm64/ (which the image does not have)
  _bb_bin=$_bb_tmp/system_bin
  if ! { mkdir -p "$_bb_bin/berberis/arm64" "$_bb_bin/arm64" &&
         cp "$_bb_tmp/bin_arm64/app_process64" "$_bb_tmp/bin_arm64/linker64" "$_bb_bin/berberis/arm64/" &&
         cp "$_bb_tmp/bin_arm64/app_process64" "$_bb_tmp/bin_arm64/linker64" "$_bb_bin/arm64/" && cp "$_bb_tmp/bin/$_bb_run" "$_bb_bin/" &&
         chmod -R a+rX,go-w "$_bb_tmp/lib64" "$_bb_tmp/lib64_arm64" "$_bb_bin" && chmod 0755 "$_bb_bin/$_bb_run" "$_bb_bin"/arm64/* "$_bb_bin"/berberis/arm64/* &&
         dessert_berberis_cpuinfo "$_bb_tmp/etc/cpuinfo.arm64.txt" "${SYSFS:-/sys}/devices/system/cpu/present" > "$_bb_tmp/cpuinfo" &&
         { cat "$1/system/build.prop" && printf '\nro.berberis.flags=accurate-sigsegv\nberberis.mode=heavy-optimize\n'; } > "$_bb_tmp/build.prop" &&
         chmod 0644 "$_bb_tmp/cpuinfo" "$_bb_tmp/build.prop"; }; then _bb_no "cannot prepare its files"; return 1; fi
  for _bb_f in lib64/libndk_translation.so:lib64/libndk_translation.so lib64/libberberis_exec_region.so:lib64/libberberis_exec_region.so \
               lib64_arm64:lib64/berberis/arm64 cpuinfo:etc/berberis/cpuinfo.arm64.txt build.prop:build.prop; do
    mount --bind "$_bb_tmp/${_bb_f%%:*}" "$1/system/${_bb_f#*:}" || { _bb_no "cannot mount ${_bb_f#*:}"; return 1; }
    _bb_done="$1/system/${_bb_f#*:} $_bb_done"
  done
  mount -t overlay overlay -o "lowerdir=$_bb_bin:$1/system/bin" "$1/system/bin" || { _bb_no "overlay on /system/bin failed"; return 1; }
  log "hook: native bridge: Berberis from dessert/berberis17.tar.gz $(sha256sum "$_bb_tar" | cut -c1-12) in place ($(grep -c '^processor' "$_bb_tmp/cpuinfo") CPUs)"
  return 0
}
# Google's build 17068098 has two parts of Berberis that do not fit together: libndk_translation.so wants a table that its ARM64 helper
# library lacks, and stops every app whose ARM library has a JNI_OnLoad ("jni_trampolines.cc:319: CHECK failed", issue 117). berberis_vdso.so
# is a helper library of our own with that table (tools/berberis-vdso). Only for a pair with exactly this fault: a user's own Berberis or a
# later Google build that fits together keeps its own. $1 = /new.
dessert_berberis_vdso() {
  _bv=$1/system/lib64/berberis/arm64/libnative_bridge_vdso.so; _bv_sym=native_bridge_jni_trampolines
  [ -f "$_bv" ] && grep -q "$_bv_sym" "$1/system/lib64/libndk_translation.so" 2>/dev/null && ! grep -q "$_bv_sym" "$_bv" || return 0
  if [ ! -s "${G:-/dessert}/berberis_vdso.so" ]; then log "hook: native bridge: berberis_vdso.so missing in dessert/, most ARM apps will crash"; return 1; fi
  if mount --bind "${G:-/dessert}/berberis_vdso.so" "$_bv"; then log "hook: native bridge: Berberis got its missing JNI table (berberis_vdso.so)"
  else log "hook: native bridge: cannot mount berberis_vdso.so, most ARM apps will crash"; return 1; fi
}
# $1 = root of the mounted Android partitions (/new). Rewrites ro.dalvik.vm.native.bridge in the prop files that name another
# bridge (bind-mounted copies; the erofs images are untouched).
dessert_native_bridge_apply() {
  _nb_want=$(dessert_native_bridge_pick)
  case "$_nb_want" in ndk) _nb_lib=libndk_translation.so;; *) _nb_lib=libhoudini.so;; esac
  if [ ! -f "$1/system/lib64/$_nb_lib" ] && [ ! -f "$1/vendor/lib64/$_nb_lib" ]; then
    log "hook: native bridge: $_nb_lib not in this image, left as it is (NATIVE_BRIDGE=${NATIVE_BRIDGE:-auto})"
    return 1
  fi
  [ "$_nb_lib" = libhoudini.so ] && dessert_libnb_stage "$1" && _nb_lib=libnb.so
  [ "$_nb_lib" = libndk_translation.so ] && { dessert_berberis_stage "$1"; dessert_berberis_vdso "$1"; }
  _nb_i=0
  for _nb_f in "$1/system/build.prop" "$1/system/etc/prop.default" "$1/system_ext/etc/build.prop" "$1/product/etc/build.prop" "$1/vendor/default.prop" "$1/vendor/build.prop" "$1/odm/etc/build.prop"; do
    [ -f "$_nb_f" ] && grep -Eq '^ro\.dalvik\.vm\.native\.bridge=(libhoudini|libndk_translation|libnb)\.so$' "$_nb_f" 2>/dev/null || continue
    grep -q "^ro\.dalvik\.vm\.native\.bridge=$_nb_lib\$" "$_nb_f" && continue
    _nb_i=$((_nb_i + 1))
    sed -E "s/^ro\.dalvik\.vm\.native\.bridge=(libhoudini|libndk_translation|libnb)\.so$/ro.dalvik.vm.native.bridge=$_nb_lib/" "$_nb_f" > "${TMPDIR:-/tmp}/nb_prop_${_nb_i}.prop" \
      && mount --bind "${TMPDIR:-/tmp}/nb_prop_${_nb_i}.prop" "$_nb_f" \
      && log "hook: native bridge: switched to $_nb_lib in ${_nb_f#$1} (NATIVE_BRIDGE=${NATIVE_BRIDGE:-auto})"
  done
  [ "$_nb_i" = 0 ] && log "hook: native bridge: $_nb_lib (already named in the prop files; NATIVE_BRIDGE=${NATIVE_BRIDGE:-auto})"
  return 0
}
# --- end native bridge ---
dessert_native_bridge_apply /new
# --- grow data (tested by tools/test_grow_data.sh) ---
# A persistent (looper) stick written with Rufus/Etcher/dd keeps the image's DESSERT_DATA size, so most of a bigger stick is unused.
# Before stage0 mounts /data (hook.sh runs first), grow DESSERT_DATA to the end of the disk and resize its ext4 (offline).
# Only on a USB disk (never the internal NVMe/eMMC/SATA), only when DESSERT_DATA is the last partition and at least 1 GiB is free
# after it. /data here is plain ext4 (stage0 mounts it, no metadata encryption), so this also works after the first start.
# Idea from Project Churro (tools/grow-data.sh, run by hand there); our own code. DATA_GROW=0 in dessert.cfg turns it off.
# Tools: sfdisk, partx, e2fsck, resize2fs from dessert/installer (tools/fetch_installer_tools.sh). DESSERT_SYSFS_ROOT=, X= are for tests.
dessert_grow_data() {
  [ "${DATA_GROW:-auto}" = 0 ] && return 0
  _gs=${DESSERT_SYSFS_ROOT:-/sys}
  _gx=${X:-$G/installer/lib/ld-musl-x86_64.so.1 --library-path $G/installer/lib $G/installer/bin}
  _gd=$(basename "$(readlink -f "$_gs/class/block/$(basename "$DEV")/.." 2>/dev/null)" 2>/dev/null)
  [ -n "$_gd" ] && [ -e "$_gs/class/block/$_gd/size" ] || return 0
  case "$(readlink -f "$_gs/class/block/$_gd" 2>/dev/null)" in */usb*) ;; *) return 0;; esac
  _gp=; _gend=0
  for _q in "$_gs"/class/block/"$_gd"/*/partition; do
    [ -e "$_q" ] || continue; _q=${_q%/partition}
    _e=$(( $(cat "$_q/start") + $(cat "$_q/size") ))
    [ "$_e" -gt "$_gend" ] && _gend=$_e
    grep -qx "PARTNAME=DESSERT_DATA" "$_q/uevent" 2>/dev/null && { _gp=${_q##*/}; _gpe=$_e; _gn=$(cat "$_q/partition"); }
  done
  [ -n "$_gp" ] || return 0
  [ "$_gpe" = "$_gend" ] || { log "grow data: DESSERT_DATA ($_gp) is not the last partition on $_gd, left as it is"; return 0; }
  # free 512-byte sectors after it, less the 33 of the backup GPT
  _gfree=$(( $(cat "$_gs/class/block/$_gd/size") - _gend - 33 ))
  [ "$_gfree" -ge 2097152 ] || return 0
  for _t in sfdisk partx e2fsck resize2fs; do
    [ -n "${X:-}" ] || [ -x "$G/installer/bin/$_t" ] || { log "grow data: $_gd has $((_gfree / 2048)) MiB free after DESSERT_DATA but dessert/installer/bin/$_t is missing"; return 1; }
  done
  log "grow data: $_gp on USB disk $_gd: $((_gfree / 2048)) MiB free after it, growing"
  # the image's backup GPT sits where the image ended: move it to the disk's end first, then grow partition N to the end
  $_gx/sfdisk --relocate gpt-bak-std "/dev/$_gd" >> $L/grow-data.txt 2>&1
  echo ", +" | $_gx/sfdisk --no-reread --no-tell-kernel -N "$_gn" "/dev/$_gd" >> $L/grow-data.txt 2>&1 \
    || { log "grow data: sfdisk FAILED (grow-data.txt), $_gp left as it was"; return 1; }
  $_gx/partx -u -n "$_gn" "/dev/$_gd" >> $L/grow-data.txt 2>&1 || log "grow data: partx -u FAILED (the kernel sees the old size until a restart)"
  $_gx/e2fsck -f -p "/dev/$_gp" >> $L/grow-data.txt 2>&1
  _grc=$?
  [ "$_grc" -le 1 ] || { log "grow data: e2fsck rc=$_grc, ext4 not resized (grow-data.txt)"; return 1; }
  if $_gx/resize2fs "/dev/$_gp" >> $L/grow-data.txt 2>&1; then
    log "grow data: $_gp now $(( $(cat "$_gs/class/block/$_gp/size" 2>/dev/null || echo 0) / 2048 )) MiB, ext4 resized"
  else
    log "grow data: resize2fs FAILED (grow-data.txt): the partition is bigger, the ext4 is not; the next start tries again"
    return 1
  fi
}
# --- end grow data ---
[ "${FROM:-}" = nvme ] && dessert_grow_data
# Cameras without Google's graphics driver. It decodes JPEG pictures of USB cameras on Intel's graphics, and stops when there are none; it also
# passes them through effects (VcEffects, CropRotate) that need Vulkan 1.2, and the camera does not open (error -38). So: both off.
if [ $GPU_SW = 1 ]; then
  _cc=/new/vendor/etc/camera
  if [ -f $_cc/internal_usb_camera_info.txtpb ]; then
    sed 's/\(use_hardware_jpeg_decoder\): true/\1: false/' $_cc/internal_usb_camera_info.txtpb > /tmp/usb_camera_info.txtpb
    dessert_over /tmp/usb_camera_info.txtpb $_cc/internal_usb_camera_info.txtpb "USB camera: pictures decoded by the processor"
  fi
  echo '{ "stream_manipulators": [] }' > /tmp/effect_config_usb.json
  dessert_over /tmp/effect_config_usb.json $_cc/effect_config_usb.json "USB camera: no effects"
fi
# --- built-in webcam as front camera (tested by tools/test_webcam_front.sh) ---
# Google's USB camera HAL takes facing and lens data from internal_usb_camera_info.txtpb by USB id. It lists the 10 webcams of Google's own
# laptops; every other webcam becomes LENS_FACING_EXTERNAL (read from the HAL's code, build 17068098), and apps that ask for a front camera
# find none. So add an entry for this laptop's built-in webcam (idea: kesali/googlebook-os-builder, MSI Modern 15 B7M; our own code).
# The HAL allows one camera per facing (a second one is refused, whichever comes first stays) and uses only MJPG and YUYV, so nothing is
# added when a listed webcam or one of our camera bridges is the front camera already, or when it is not clear which camera that is.
# WEBCAM_FRONT=0 in dessert.cfg skips it. SYSFS= is for the test.
#
# $1 = a USB device's sysfs folder. Prints "WIDTH HEIGHT FUNCTIONS": the largest MJPG/YUYV frame, and how many of its cameras (a Windows
# Hello module has colour and infrared under one USB id) offer MJPG or YUYV.
dessert_uvc_frames() {
  od -An -v -tu1 "$1/descriptors" 2>/dev/null | awk '
    { for (i = 1; i <= NF; i++) b[n++] = $i + 0 }
    END {
      for (o = 0; o + 2 < n && b[o] >= 3; o += b[o]) {
        if (o + b[o] > n) break
        if (b[o+1] == 4) { video = (b[o+5] == 14); stream = (video && b[o+6] == 2); if (video && b[o+6] == 1 && b[o+3] == 0) f++; ok = 0; continue }
        if (b[o+1] != 36 || !stream) continue
        if (b[o+2] == 6) ok = 1                                                                             # VS_FORMAT_MJPEG
        else if (b[o+2] == 4) ok = (b[o+5] == 89 && b[o+6] == 85 && b[o+7] == 89 && b[o+8] == 50)            # VS_FORMAT_UNCOMPRESSED: YUY2
        else if (b[o+2] == 16) ok = 0                                                                       # frame based (H.264)
        else if ((b[o+2] == 5 || b[o+2] == 7) && ok) {
          fw = b[o+5] + 256 * b[o+6]; fh = b[o+7] + 256 * b[o+8]; use[f] = 1
          if (fw * fh > w * h) { w = fw; h = fh }
        }
      }
      for (i in use) c++
      print w + 0, h + 0, c + 0
    }'
}
# $1 = Google's table. Prints "VID:PID WIDTH HEIGHT NAME" of the webcam to add, or "- REASON".
dessert_webcam_pick() {
  _wp_sys=${SYSFS:-/sys}; _wp_fixed=; _wp_maybe=; _wp_skip=
  case "$(cat "$_wp_sys/class/dmi/id/product_name" 2>/dev/null)" in
    "Latitude 7320 Detachable"|"Surface Pro 8"|*"Surface Laptop"*"7th Edition"*) echo "- this model's front camera comes from a camera bridge"; return;;
  esac
  for _wp_d in "$_wp_sys"/bus/pci/devices/*; do
    [ "$(cat "$_wp_d/vendor" 2>/dev/null):$(cat "$_wp_d/device" 2>/dev/null)" = 0x8086:0x9d32 ] && { echo "- this laptop's cameras come from the IPU3 camera bridge"; return; }
  done
  # no "fixed"/"removable" from the firmware (removable = unknown): only on a portable or all-in-one, and only on the laptop's own ports
  case "$(cat "$_wp_sys/class/dmi/id/chassis_type" 2>/dev/null)" in 8|9|10|11|13|14|30|31|32) _wp_portable=1;; *) _wp_portable=0;; esac
  for _wp_d in "$_wp_sys"/bus/usb/devices/*; do
    cat "$_wp_d"/*:*/bInterfaceClass 2>/dev/null | grep -qi '^0e' || continue
    _wp_id=$(cat "$_wp_d/idVendor" 2>/dev/null):$(cat "$_wp_d/idProduct" 2>/dev/null)
    case "$_wp_id" in [0-9a-f][0-9a-f][0-9a-f][0-9a-f]:[0-9a-f][0-9a-f][0-9a-f][0-9a-f]) ;; *) continue;; esac
    grep -q "^ *key: *\"$_wp_id\"" "$1" && { echo "- $_wp_id is in Google's table"; return; }
    _wp_name=$(cat "$_wp_d/product" 2>/dev/null | tr -cd 'A-Za-z0-9 ._-' | cut -c1-40)
    case "$(cat "$_wp_d/removable" 2>/dev/null)" in
      fixed) _wp_tier=fixed;;
      removable) _wp_skip="$_wp_skip $_wp_id plugged in;"; continue;;
      *) case "$_wp_portable${_wp_d##*/}" in 0*|*.*) _wp_skip="$_wp_skip $_wp_id not known to be built in;"; continue;; esac; _wp_tier=maybe;;
    esac
    set -- "$1" $(dessert_uvc_frames "$_wp_d")
    # under 640x480: an infrared camera, or nothing the HAL can use
    if [ "$2" -lt 640 ] || [ "$3" -lt 480 ]; then _wp_skip="$_wp_skip $_wp_id no usable picture ($2x$3);"; continue; fi
    if [ "$4" -gt 1 ]; then _wp_skip="$_wp_skip $_wp_id has $4 cameras under one USB id;"; continue; fi
    case "$_wp_name" in *[Rr]ear*|*REAR*|*[Ww]orld*) _wp_skip="$_wp_skip $_wp_id is a rear camera;"; continue;; esac
    if [ $_wp_tier = fixed ]; then _wp_fixed="$_wp_fixed$_wp_id $2 $3 $_wp_name
"; else _wp_maybe="$_wp_maybe$_wp_id $2 $3 $_wp_name
"; fi
  done
  [ -n "$_wp_fixed" ] || _wp_fixed=$_wp_maybe
  # infrared (Windows Hello) cameras with their own USB id are small: when any camera is 1280 wide or more, only those count
  printf '%s' "$_wp_fixed" | awk -v skip="$_wp_skip" '
    { line[NR] = $0; wide[NR] = ($2 >= 1280); w += wide[NR]; if (tolower($0) ~ /front/) { fr = $0; nf++ } }
    END {
      for (i = 1; i <= NR; i++) if (!w || wide[i]) { last = line[i]; c++; split(line[i], a, " "); ids = ids " " a[1] }
      if (c == 1) print last
      else if (c > 1 && nf == 1) print fr
      else if (c > 1) print "- cannot tell which is the front camera:" ids
      else print "- " (skip == "" ? "no built-in USB webcam" : "left as it is:" skip)
    }'
}
# $1 = VID:PID, $2 $3 = largest frame, $4 = name. One table entry; the lens data is a typical laptop webcam (about 73 degrees wide).
dessert_webcam_entry() {
  awk -v id="$1" -v w="$2" -v h="$3" -v name="$4" 'BEGIN {
    printf "camera_modules {\n  key: \"%s\" # Dessert: built-in webcam of this laptop (%s)\n  value {\n", id, name
    printf "    lens_info {\n      available_focal_lengths: 1.83\n      minimum_focus_distance: 0.30\n      optimal_focus_distance: 0.5\n      available_apertures: 2.0\n    }\n"
    printf "    sensor_info {\n      physical_size {\n        width: 2.7\n        height: %.4f\n      }\n", 2.7 * h / w
    printf "      pixel_array_size {\n        width: %d\n        height: %d\n      }\n", w, h
    printf "      active_array {\n        left: 0\n        top: 0\n        right: %d\n        bottom: %d\n      }\n    }\n", w, h
    printf "    facing: FACING_FRONT\n  }\n}\n" }'
}
dessert_webcam_front() {
  _wf_t=${NEWROOT:-/new}/vendor/etc/camera/internal_usb_camera_info.txtpb
  [ "${WEBCAM_FRONT:-1}" = 0 ] && { log "hook: webcam: left to Google's table (WEBCAM_FRONT=0)"; return 0; }
  [ -f "$_wf_t" ] || return 0
  _wf_p=$(dessert_webcam_pick "$_wf_t")
  case "$_wf_p" in "- "*|"") log "hook: webcam: nothing added to Google's table: ${_wf_p#- }"; return 0;; esac
  _wf_c=${TMPDIR:-/tmp}/webcam_front.txtpb
  set -- $_wf_p; _wf_id=$1; _wf_w=$2; _wf_h=$3; shift 3
  if { cat "$_wf_t" && echo && dessert_webcam_entry "$_wf_id" "$_wf_w" "$_wf_h" "$*"; } > "$_wf_c" && chmod 0644 "$_wf_c" && mount --bind "$_wf_c" "$_wf_t"; then
    log "hook: webcam: $_wf_id ($*, ${_wf_w}x$_wf_h) is the front camera now (it was not in Google's table)"
  else
    log "hook: webcam: $_wf_id ($*) NOT added to Google's table, Android will call it external"
  fi
}
# Google's list of video sizes says 1080p for camera 0. With a webcam that has no such picture the HAL refuses the recording and the video
# is black (ThinkPad X13 Yoga Gen 2, 1280x720; found by R3g1nald_C0pp3r). So 1080p goes when the largest picture of the laptop's own webcams
# is between 1280x720 and that. A plugged-in webcam does not count, and nothing changes while one of the built-in ones has 1080p.
# WEBCAM_1080P=1 in dessert.cfg keeps Google's list.
#
# Prints "WIDTH HEIGHT" of the largest picture of the built-in webcams, "0 0" without one.
dessert_webcam_largest() {
  _wl_sys=${SYSFS:-/sys}; _wl_w=0; _wl_h=0
  case "$(cat "$_wl_sys/class/dmi/id/chassis_type" 2>/dev/null)" in 8|9|10|11|13|14|30|31|32) _wl_portable=1;; *) _wl_portable=0;; esac
  for _wl_d in "$_wl_sys"/bus/usb/devices/*; do
    cat "$_wl_d"/*:*/bInterfaceClass 2>/dev/null | grep -qi '^0e' || continue
    case "$(cat "$_wl_d/removable" 2>/dev/null)" in
      fixed) ;;
      removable) continue;;
      *) case "$_wl_portable${_wl_d##*/}" in 0*|*.*) continue;; esac;;
    esac
    set -- $(dessert_uvc_frames "$_wl_d")
    [ $(($1 * $2)) -gt $((_wl_w * _wl_h)) ] && { _wl_w=$1; _wl_h=$2; }
  done
  echo "$_wl_w $_wl_h"
}
dessert_webcam_sizes() { # $1 = what dessert_webcam_pick says
  _ws_e=${NEWROOT:-/new}/vendor/etc; _ws_t=${TMPDIR:-/tmp}
  [ "${WEBCAM_1080P:-0}" = 1 ] && { log "hook: webcam: Google's video sizes kept (WEBCAM_1080P=1)"; return 0; }
  case "$1" in *"camera bridge"*) return 0;; esac
  set -- $(dessert_webcam_largest)
  [ "$1" -ge 1280 ] && [ "$2" -ge 720 ] || return 0
  [ "$1" -ge 1920 ] && [ "$2" -ge 1080 ] && return 0
  for _ws_f in "$_ws_e"/media_profiles*.xml; do
    grep -q 'quality="1080p"' "$_ws_f" 2>/dev/null && grep -q 'quality="720p"' "$_ws_f" || continue
    _ws_c=$_ws_t/webcam_${_ws_f##*/}
    sed '/<EncoderProfile quality="\(timelapse\)\{0,1\}1080p"/,/<\/EncoderProfile>/d' "$_ws_f" > "$_ws_c" && chmod 0644 "$_ws_c" &&
      grep -q '</MediaSettings>' "$_ws_c" && dessert_over "$_ws_c" "$_ws_f" "webcam: no 1080p video, its largest picture is $1x$2 (${_ws_f##*/})"
  done
  for _ws_f in "$_ws_e"/data/hal_configs/camera_*.xml; do
    grep -q '<p1080-support>PRESENT<' "$_ws_f" 2>/dev/null || continue
    _ws_c=$_ws_t/webcam_${_ws_f##*/}
    sed 's/<p1080-support>PRESENT</<p1080-support>NOT_PRESENT</' "$_ws_f" > "$_ws_c" && chmod 0644 "$_ws_c" &&
      dessert_over "$_ws_c" "$_ws_f" "webcam: no 1080p video (${_ws_f##*/})"
  done
  return 0
}
# --- end built-in webcam as front camera ---
dessert_webcam_front
dessert_webcam_sizes "$(dessert_webcam_pick /dev/null)"
# --- camera effects accelerator (tested by tools/test_firmware_lockdown.sh) ---
# Google's video-call effects (background blur, portrait relight, face retouch: VcEffects) run their LiteRT models on the NPU
# ("*_litert_accelerator": "Npu"), which only Googlebooks (Intel Meteor Lake and newer, /dev/accel) have; the Latitude 7320's
# camera HAL loads exactly that config (boot 51). Without an NPU the compile fails, SetEffect stalls and the camera HAL aborts on
# every open while an effect stays on (alesimula/project-churro, Lenovo LOQ 15AHP9). Without an NPU, use LiteRT's CPU path (the
# face detector's already). $1 = config file, $2 = output; returns 1 when nothing names the NPU.
dessert_effects_on_cpu() {
  grep -q '_litert_accelerator": *"Npu"' "$1" 2>/dev/null || return 1
  sed -E 's/(_litert_accelerator": *)"Npu"/\1"Cpu"/g' "$1" > "$2"
}
# Google's effect library picks its config by camera type: effect_config_usb.json for the USB HAL, effect_config_mipi.json for
# the legacy-wrapper (libcamera) provider, which our built-in cameras use with CAMERA_LIBCAMERA. Google's image ships only the USB
# one, so the libcamera cameras got no effects at all (provider.rs "Config file not found", stream_manipulators: [], NVMe boot 16:
# blur FULL set, nothing done). Add a MIPI config that is a copy of the effective USB one (CPU and GPU_SW rewrites included):
# tmpfs over the read-only folder, everything copied back. $1 = camera config folder, $2 = staging folder.
# Returns 1 when there is nothing to do, 2 on failure (the folder is left as it was).
dessert_effects_mipi() {
  [ -f "$1/effect_config_usb.json" ] && [ ! -e "$1/effect_config_mipi.json" ] || return 1
  rm -rf "$2" && mkdir -p "$2" && cp -a "$1/." "$2/" && cp "$2/effect_config_usb.json" "$2/effect_config_mipi.json" || return 2
  mount -t tmpfs -o mode=0755 tmpfs "$1" || return 2
  cp -a "$2/." "$1/" || { umount "$1"; return 2; }
}
# --- end camera effects accelerator ---
if ls /dev/accel/accel* >/dev/null 2>&1; then
  log "hook: camera effects: NPU present ($(ls /dev/accel | tr '\n' ' ')), Google's accelerator kept"
else
  for _ec in /new/vendor/etc/camera/effect_config*.json; do
    [ -f "$_ec" ] || continue
    _eo=/tmp/${_ec##*/}.cpu
    dessert_effects_on_cpu "$_ec" "$_eo" && mount --bind "$_eo" "$_ec" \
      && log "hook: camera effects: ${_ec##*/} on the CPU (no NPU): $(grep -c '"Cpu"' "$_eo") models"
  done
fi
dessert_effects_mipi /new/vendor/etc/camera /tmp/vcam; case $? in
  0) log "hook: camera effects: effect_config_mipi.json added for the libcamera cameras ($(ls /new/vendor/etc/camera | wc -l) entries)" ;;
  2) log "hook: camera effects: effect_config_mipi.json NOT added (copy or mount failed)" ;;
esac
# --- what needs Google's security chip or the Trusty machine ---
# Two services want to start the Trusty machine, under the same number; the one that starts it when it is asked for keys is enough.
_tl=/new/system_ext/etc/init/desktop-trusty_security_vm_launcher.rc
sed 's/^ *start trusty_security_vm_launcher$/    # &/' $_tl > /tmp/vm_launcher.rc
dessert_over /tmp/vm_launcher.rc $_tl "Trusty starts on demand only"
# Its KeyMint asks the security chip and then waits for ever. libkm_compat, Google's KeyMint in software for old devices, takes its place for
# every level once patched (patched/MANIFEST) and once Trusty's one is no longer announced (system_ext_manifest.xml).
dessert_bind_patches
[ -f $G/system_ext_manifest.xml ] && dessert_over $G/system_ext_manifest.xml /new/system_ext/etc/vintf/manifest.xml "Trusty's KeyMint no longer announced"
# StrongBox is the chip's own KeyMint, a package in /vendor/apex: keystore2 ends, and Android with it, when it does not answer.
dessert_open_dir /new/vendor/apex com.android.hardware.keymint.strongbox.desktop.apex \
  && log "hook: StrongBox left out" || log "hook: FAILED: StrongBox could not be left out"
# Weaver (keeps the screen lock's secret) and Secretkeeper (that of virtual machines) live in Trusty too. While they are announced, the lock
# settings wait for Weaver until Android's watchdog ends the system, and the Linux terminal never starts. Android does without either.
_vm=/new/vendor/etc/vintf/manifest
dessert_undeclare $_vm/android.hardware.weaver-service.android-desktop.xml "Weaver no longer announced"
dessert_undeclare $_vm/android.hardware.security.secretkeeper.trusty.xml "Secretkeeper no longer announced"
dessert_off /new/vendor/etc/init/android.hardware.security.secretkeeper.trusty.desktop.rc "Secretkeeper not started"
# Leave com.google.android.snapshot.xml (ISnapshot, IAqueduct) and com.android.desktop.video_chat.xml (IVideoChatManager)
# alone: system_server implements all three (desktop-services.jar: SnapshotSystemService, DesktopVideoChatManager) and
# servicemanager refuses to register an undeclared VINTF service. Hiding them (2026-11-17 to 11-22) made system_server's
# publish fail ("VINTF declaration error", BOOT FAILURE starting DesktopVideoChatManager), so dras and
# storage_metrics_service waited for them for the whole uptime, and the camera HAL's video-chat client lost its manager.
# Their "Waited one second" lines until system_server is up (~70 s after the HALs start) are expected.
LR=/new/vendor/etc/init/init.lapis.rc
if [ "${KEEP_LAPIS_POWER_LIMITS:-0}" != 1 ] && [ -f "$LR" ] && dessert_filter_lapis_power_limits "$LR" /tmp/init.lapis.rc &&
   ! cmp -s "$LR" /tmp/init.lapis.rc && mount --bind /tmp/init.lapis.rc "$LR"; then
  log "hook: Lapis CPU power-limit writes removed from init.lapis.rc (firmware limits kept)"
fi
dessert_latitude_thermal_config /new "$G/thermal/latitude7320_thermal_info_config.json" \
  "$(cat /sys/class/dmi/id/product_name 2>/dev/null)" || dessert_generic_thermal_config /new
dessert_temperature_google_off /new
dessert_gps_mounts /new
# Gatekeeper checks the PIN. Trusty's never answers, so setting one hangs. Ours (dessert_soft_gk) answers under the same name; without it there is
# no screen lock, and Android has to know.
dessert_off /new/vendor/etc/init/android.hardware.gatekeeper-service.trusty.rc "Trusty's Gatekeeper not started"
[ -x $G/soft_gk ] || dessert_undeclare /new/vendor/etc/vintf/manifest/android.hardware.gatekeeper-service.trusty.xml "no soft_gk: no screen lock with PIN"
# Vold's generic USB rule must not see the DESSERT stick: its fsck_msdos can "repair" the FAT while
# stage0 has it mounted. Hide only that disk's sysfs block node before Android coldplugs devices;
# this leaves other USB disks visible to vold. If we cannot identify and hide the boot disk,
# fail closed by removing the generic rule.
dessert_hide_boot_usb_from_vold() {
  gh_dev=${1:-}
  [ -n "$gh_dev" ] || return 0
  gh_name=${gh_dev##*/}
  gh_sys=$(readlink -f "/sys/class/block/$gh_name" 2>/dev/null) || {
    log "hook: cannot resolve DESSERT stick block device $gh_dev; keeping vold USB rule disabled"
    return 1
  }
  [ -d "$gh_sys" ] || {
    log "hook: DESSERT stick sysfs path missing for $gh_dev; keeping vold USB rule disabled"
    return 1
  }
  [ -f "$gh_sys/partition" ] && gh_sys=${gh_sys%/*}
  case $gh_sys in
    */usb*) ;;
    *)
      log "hook: DESSERT stick is not on a USB sysfs path ($gh_sys); keeping vold USB rule disabled"
      return 1
      ;;
  esac
  [ -d "$gh_sys" ] || {
    log "hook: DESSERT stick parent disk sysfs path missing ($gh_sys); keeping vold USB rule disabled"
    return 1
  }
  mkdir -p /dev/dessert-vold-exclude || {
    log "hook: cannot create vold exclusion mount source; keeping vold USB rule disabled"
    return 1
  }
  if mount --bind /dev/dessert-vold-exclude "$gh_sys"; then
    log "hook: DESSERT stick block device hidden from Android vold ($gh_sys)"
    return 0
  fi
  log "hook: cannot hide DESSERT stick block device from vold; keeping vold USB rule disabled"
  return 1
}
# The disk vold must not see: the DESSERT stick, or else the mounted volume itself when it is on USB. The persistent stick is
# labelled DESSERTSYS like an NVMe install, so STICK is empty there and, before this, vold kept its USB rule for it: after unlock
# it found public:8,2 and its fsck_msdos rewrote the FAT under the mounted volume. Chains of files written that boot became
# "free" clusters, reused by later files (boot-13: every logcat file "cluster chain length is 0", kmsg.log ending in another
# file's data; HANDOFF.md 2026-11-24). An internal (non-USB) volume prints nothing: vold's USB rule never matches it.
dessert_vold_boot_disk() { # STICK DEV
  if [ -n "${1:-}" ]; then echo "$1"; return 0; fi
  [ -n "${2:-}" ] || return 0
  gv_sys=$(readlink -f "/sys/class/block/${2##*/}" 2>/dev/null) || return 0
  case $gv_sys in */usb*) echo "$2";; esac
  return 0
}
# $1 = fstab, $2 = 1 keeps vold's USB rule (the DESSERT stick is hidden from it), $3 = 1 when the machine has a built-in eMMC disk.
# Google's fstab also gives vold a second NVMe drive (nvme[1-9]: a Googlebook's expansion slot) and every MMC host (SD slot and
# eMMC). On a PC those are internal disks (Windows, data), which vold would mount read-write or offer to format: the NVMe rule always
# goes, the MMC one when an eMMC disk is present (SD card readers keep working on other machines). Idea from alesimula/project-churro.
dessert_stage0_fstab_overlay() {
  _fo_mmc='/^[^#]*mmc_host[^[:space:]]*[[:space:]].*voldmanaged=/d'
  [ "${3:-0}" = 1 ] || _fo_mmc='/^#dessert-never-matches#/d'
  if [ "${2:-0}" = 1 ]; then
    sed \
      -e '/^[^#]*\/nvme\/nvme\[1-9\][^[:space:]]*[[:space:]].*voldmanaged=/d' \
      -e "$_fo_mmc" \
      -e 's#^/dev/block/by-name/userdata[[:space:]][[:space:]]*#LABEL=dessert-data-mounted-by-stage0 #' "$1"
  else
    sed \
      -e '/voldmanaged=usb/d' \
      -e '/^[^#]*\/nvme\/nvme\[1-9\][^[:space:]]*[[:space:]].*voldmanaged=/d' \
      -e "$_fo_mmc" \
      -e 's#^/dev/block/by-name/userdata[[:space:]][[:space:]]*#LABEL=dessert-data-mounted-by-stage0 #' "$1"
  fi
}
# 1 when a built-in eMMC disk is present (an MMC card of type "MMC"; SD cards say "SD"). SYS= is only for tests.
dessert_has_emmc() {
  for _he in "${SYS:-/sys}"/bus/mmc/devices/*/type; do
    [ "$(cat "$_he" 2>/dev/null)" = MMC ] && { echo 1; return 0; }
  done
  echo 0
}
F=/new/vendor/etc/fstab.android-desktop
VOLD_USB_OK=0
VOLD_BOOT_DISK=$(dessert_vold_boot_disk "${STICK:-}" "${DEV:-}")
if dessert_hide_boot_usb_from_vold "$VOLD_BOOT_DISK"; then VOLD_USB_OK=1; fi
FSTAB_OVERLAY_OK=0
DESSERT_EMMC=$(dessert_has_emmc)
if dessert_stage0_fstab_overlay "$F" "$VOLD_USB_OK" "$DESSERT_EMMC" > /tmp/fstab.android-desktop; then
  log "hook: vold: second-NVMe rule removed$([ "$DESSERT_EMMC" = 1 ] && echo ', MMC rule removed (built-in eMMC disk present)' || echo ', MMC/SD rule kept (no eMMC disk)')"
  if grep -q '^LABEL=dessert-data-mounted-by-stage0 /data ' /tmp/fstab.android-desktop; then
    log "hook: duplicate userdata wait skipped (stage0 already mounted /data)"
  else
    log "hook: userdata wait skip NOT applied (fstab entry changed)"
  fi
  if mount --bind /tmp/fstab.android-desktop "$F"; then
    FSTAB_OVERLAY_OK=1
    if [ "$VOLD_USB_OK" = 1 ] && grep -q 'voldmanaged=usb' /tmp/fstab.android-desktop; then
      if [ -n "$VOLD_BOOT_DISK" ]; then
        log "hook: boot disk $VOLD_BOOT_DISK excluded from vold; vold USB rule retained for external storage"
      else
        log "hook: no DESSERT USB stick to exclude; vold USB rule retained"
      fi
    else
      log "hook: vold USB rule removed from fstab (DESSERT stick exclusion unavailable)"
    fi
  else
    log "hook: fstab overlay FAILED"
  fi
else
  log "hook: fstab overlay generation FAILED"
fi
if [ "$VOLD_USB_OK" != 1 ] && [ "$FSTAB_OVERLAY_OK" != 1 ]; then
  log "FATAL: neither DESSERT USB masking nor fstab exclusion succeeded; stopping before Android"
  # why_screen: in stage0 since kernel #132
  command -v why_screen > /dev/null && why_screen "the USB stick's file system could not be protected, so Dessert stopped before Android could damage it" "turn the computer off and start again."
  while :; do shell "USB storage safety could not be established; power off or reboot"; done
fi
# --- audio card selection (tested by tools/test_audio_config.sh) ---
# Google's sound service (dras) plays on the card whose short name (id) its settings give, and Google's settings are for its own laptop. Ours are
# in dessert/audio: dessert-hda-pch fits the usual Intel card, id PCH; for others gen_config.sh writes a set from what the card has.
dessert_audio_card() { # the line of /proc/asound/cards of the built-in sound. ASOUND= is for tests.
  _as=${ASOUND:-/proc/asound}
  # AVS exposes the Slate's microphone, speakers and HDMI as three separate cards.
  if dessert_pixel_slate; then
    _speaker=$(grep -i '^[ ]*[0-9][0-9]* .*max98373' "$_as/cards" 2>/dev/null | head -n 1)
    if [ -n "$_speaker" ]; then echo "$_speaker"; return 0; fi
  fi
  # Graphics cards bring sound cards for their monitors, often as the first one. A card with a codec that is not for HDMI or DisplayPort is
  # the right one. Newer kinds (SOF, SoundWire) have no codec files: then go by the names.
  for _ac in "$_as"/card[0-9]*; do
    grep -hs '^Codec:' "$_ac"/codec#* | grep -qviE 'hdmi|displayport' || continue
    grep "^ *${_ac##*/card} \[" "$_as/cards"; return 0
  done
  grep '\]: ' "$_as/cards" 2>/dev/null | grep -viE 'hdmi|nvidia|radeon|HDA ATI' | head -n 1
}
dessert_audio_names() { # takes CARD apart: " 0 [PCH            ]: HDA-Intel - HDA Intel PCH" -> CNO=0, CID=PCH, CNAME="HDA Intel PCH"
  CNO= CID= CNAME=
  case $CARD in *\[*\]:*) ;; *) return 1 ;; esac
  CID=${CARD%%]*}; CNO=$(echo ${CID%%"["*}); CID=$(echo ${CID#*"["})
  case $CARD in *" - "*) CNAME=${CARD##* - } ;; esac
}
# After a re-probe: wait up to 3 s for the card of PCI device $1, complete (its codec and a playback PCM), and print its line. The probe
# goes on in the background after "bind" returns; until then only the microphone card of an AMD laptop is there, and taking "the first
# card" left the IdeaPad 5 Pro 14ACN6 without sound (report d5e1f2bf: chosen 6 ms too early). SND_SYS= is only for the test.
dessert_audio_wait() {
  _as=${ASOUND:-/proc/asound}; _w=0
  while [ "$_w" -lt 30 ]; do
    for _d in ${SND_SYS:-/sys/class/sound}/card[0-9]*; do
      _dv=$(readlink -f "$_d/device" 2>/dev/null); [ "${_dv##*/}" = "$1" ] || continue
      _n=${_d##*/card}
      grep -q '^Codec:' $_as/card$_n/codec#* 2>/dev/null || continue
      grep -q "^0*$_n-[0-9]*:.* : playback [1-9]" $_as/pcm 2>/dev/null || continue
      grep "^ *$_n \[" $_as/cards && return 0
    done
    sleep 0.1; _w=$((_w + 1))
  done
  return 1
}
# dras takes letters and digits only. "Generic_1" is what an AMD laptop's card is called when the one for its monitors came first and is "Generic":
# take the drivers off both, and give the built-in one its driver back first. The monitors' sound stays off, there is no use for it here.
dessert_audio_rename() {
  _ah=/sys/bus/pci/drivers/snd_hda_intel _abad=
  for _ac in /proc/asound/card[0-9]*; do
    [ ${_ac##*/card} != $CNO ] && grep -hs '^Codec:' $_ac/codec#* | grep -qiE 'hdmi|displayport' && { _abad=$(readlink -f /sys/class/sound/${_ac##*/}/device); break; }
  done
  MDEV=$(readlink -f /sys/class/sound/card$CNO/device); MDEV=${MDEV##*/} _abad=${_abad##*/}
  if [ -z "$_abad" ] || [ ! -e $_ah/$MDEV ] || [ ! -e $_ah/$_abad ]; then
    log "hook: sound card $CID: no second card to take the name from; monitors or speakers may stay silent"
    return 0
  fi
  echo $_abad > $_ah/unbind; echo $MDEV > $_ah/unbind; echo $MDEV > $_ah/bind
  CARD=$(dessert_audio_wait "$MDEV") || { CARD=$(dessert_audio_card); log "hook: audio card $MDEV did not come back within 3 s; using '$CARD'"; }
  dessert_audio_names
  # The cards have new numbers, and with them /dev/snd (nobody makes these files between stage0 and Android).
  mkdir -p /dev/snd; rm -f /dev/snd/*
  for _an in /sys/class/sound/*/dev; do
    _ad=${_an%/dev}; node 660 /dev/snd/${_ad##*/} c $(tr : ' ' < $_an) || log "hook: /dev/snd/${_ad##*/} could not be made"
  done
  log "hook: sound for monitors is off; the built-in card is now '$CARD'"
}
# --- end audio card selection ---
# --- speaker profile (tested by tools/test_audio_config.sh) ---
# SPEAKER_PROFILE in dessert.cfg: speaker EQ + 3-band compressor that Google's audio HAL (dras) runs from <card dir>/dsp.ini
# (ChromeOS CRAS format; profiles in usb/audio/dsp, the Latitude's written by tools/gen_speaker_dsp.py). Windows does the same
# with Waves/Realtek effects; Google's Dolby needs DSP firmware our topologies lack.
#   auto (default)  balanced on the Latitude 7320 Detachable and the Surface Laptop 3 (one stereo output, thin without the tuning Windows
#                   has); elsewhere whatever is there
#   flat            no dsp.ini          balanced | bass | vocal | movie | music   that profile: the laptop's own, or laptop_*.ini
# $1 = SPEAKER_PROFILE, $2 = $G/audio, $3 = the card's config dir, $4 = DMI product name. Prints one line for the log.
dessert_speaker_dsp() {
  case "$4" in
    "Latitude 7320 Detachable") _sp_pre=latitude_7320_; _sp_def=balanced ;;
    *"Surface Laptop"*"7th Edition"*) _sp_pre=dsp_; _sp_def=keep ;;
    "Surface Laptop 3") _sp_pre=laptop_; _sp_def=balanced ;;
    *) _sp_pre=laptop_; _sp_def=keep ;;
  esac
  _sp=${1:-auto}; [ "$_sp" = auto ] && _sp=$_sp_def
  case "$_sp" in
    keep) [ -f "$3/dsp.ini" ] && echo "speaker profile: dsp.ini kept"; return 0 ;;
    flat) rm -f "$3/dsp.ini"; echo "speaker profile flat (no dsp.ini)"; return 0 ;;
    balanced|bass|vocal|movie|music) ;;
    *) echo "speaker profile '$_sp' unknown (auto, flat, balanced, bass, vocal, movie, music): nothing changed"; return 0 ;;
  esac
  [ -f "$2/dsp/$_sp_pre$_sp.ini" ] || _sp_pre=laptop_
  [ -f "$2/dsp/$_sp_pre$_sp.ini" ] || { echo "speaker profile $_sp: $2/dsp/$_sp_pre$_sp.ini missing, nothing changed"; return 0; }
  cp "$2/dsp/$_sp_pre$_sp.ini" "$3/dsp.ini" && chmod 0644 "$3/dsp.ini" && echo "speaker profile $_sp ($_sp_pre$_sp.ini)"
}
# --- end speaker profile ---
CARD=$(dessert_audio_card)
if [ ! -f $G/audio/dessert-hda-pch/audio_config.xml ]; then
  log "hook: no dessert/audio: Google's sound settings stay"
elif ! dessert_audio_names; then
  log "hook: no sound card found: Google's sound settings stay"
else
  case $CID in *[!A-Za-z0-9]*) dessert_audio_rename ;; esac
  # The settings are put together in /tmp and copied from there: /tmp is gone once Android runs.
  AC=dessert-hda-pch; [ "$CID" = PCH ] || AC=dessert-gen
  _aw=/tmp/dessert-audio; mkdir -p $_aw/$AC
  _aplain() { # our usual set, under the name of this card
    cp -r $G/audio/dessert-hda-pch/. $_aw/$AC/
    sed "s/dessert-hda-pch/$AC/; s/<soundcard>PCH/<soundcard>$CID/" $G/audio/audio_default.xml > $_aw/audio_default.xml
  }
  if [ $AC = dessert-gen ]; then
    if AMSG=$(sh $G/audio/gen_config.sh $G/audio/dessert-hda-pch $G/audio/audio_default.xml $_aw $AC "$CID" "$CNAME" 2>&1); then
      log "hook: audio $AMSG"
      cp $_aw/$AC/audio_config.xml $L/audio_config.generated.xml
    else
      log "hook: audio gen_config.sh failed (${AMSG:-no output}): the usual settings under this card's name"
      _aplain; sed -i "s/HDA Intel PCH/$CNAME/g; s/PCH/$CID/g" $_aw/$AC/*.xml
    fi
    # Laptops whose card names alone do not identify the routing.
    _al=
    if dessert_pixel_slate && echo "$CNAME" | grep -qi max98373; then
      _al=pixel_slate
    elif [ "$CID" = sofsoundwire ]; then
      if grep -qi 'Surface Laptop.*7th Edition' /sys/class/dmi/id/product_name; then _al=surface_laptop_7
      elif grep -qi 'Latitude 7320 Detachable' /sys/class/dmi/id/product_name; then _al=latitude_7320; fi
    fi 2>/dev/null
    if [ -n "$_al" ]; then
      if AMSG=$(sh $G/audio/laptop.sh $G/audio/laptop_$_al.txt $G/audio/dessert-hda-pch $_aw/$AC "$CID" "$CNAME" 2>&1); then log "hook: audio: the settings for $_al"
      else log "hook: audio: laptop.sh failed for $_al ($AMSG): the settings from the card's own names stay"; fi
    fi
    # A Cirrus CS42L43 (01fa:4243) connects nothing by itself, so its paths come from a file of ours. In some laptops it only passes the sound on
    # to two CS35L56 amplifiers, which it has as SPI devices.
    if [ "$CID" = sofsoundwire ] && ls -d /sys/bus/soundwire/devices/sdw:*:01fa:4243:*/driver >/dev/null 2>&1; then
      _cs=mixer_paths_sdw_cs42l43; [ ! -e /sys/bus/spi/devices/spi-cs35l56-left ] || _cs=${_cs}_bridge
      if cp $G/audio/$_cs.xml $_aw/$AC/mixer_paths.xml; then log "hook: audio: Cirrus CS42L43, paths from $_cs.xml"; fi
    fi
  else
    _aplain
    # This card's own loudest volume (a codec may have other steps, issues 31 and 32) and its own sockets (issue 88: a desktop with one for
    # headphones and one for a microphone had no sound at all).
    VMSG=$(sh $G/audio/volmax.sh /proc/asound/card$CNO $_aw/$AC/mixer_paths.xml); log "hook: audio $VMSG"
    JMSG=$(sh $G/audio/jacks.sh $_aw/$AC/audio_config.xml "$CNAME") && log "hook: audio $JMSG"
  fi
  SPMSG=$(dessert_speaker_dsp "${SPEAKER_PROFILE:-auto}" $G/audio /tmp/dessert-audio/$AC "$(cat /sys/class/dmi/id/product_name 2>/dev/null)")
  [ -z "$SPMSG" ] || log "hook: audio $SPMSG"
  if dessert_open_dir /new/vendor/etc/audio && cp -r $_aw/$AC /new/vendor/etc/audio/; then
    dessert_over $_aw/audio_default.xml /new/vendor/etc/data/hal_configs/audio_default.xml "audio config $AC (card id $CID, name ${CNAME:-none}) active"
  else
    log "hook: FAILED: sound settings"
  fi
fi

# --- services that have nothing to do on a PC ---
# apgetty: a console on a serial port that is not there. The others talk to the ChromeOS controller.
dessert_off /new/system_ext/etc/init/apgetty.rc "apgetty not started"
for _so in hal_desktop_charge_control_default suspend_notification_service suspend_diagnostics; do
  dessert_off /new/vendor/etc/init/$_so.rc "$_so not started"
done
# --- pstore release (tested by tools/test_firmware_lockdown.sh) ---
# efi_pstore keeps every oops/panic record in the firmware's EFI variable store (NVRAM) until someone deletes it; nothing did,
# so records piled up across crashes, and a full NVRAM upsets some firmware (no boot entries saved, settings lost). stage0 copies
# them to logs/boot-N/pstore-prev; once each one is there with the same size, delete it from /sys/fs/pstore (= from NVRAM).
# A record that was not copied stays. $1 = pstore dir, $2 = copy dir. Prints "kept deleted".
dessert_pstore_release() {
  _pr_k=0; _pr_d=0
  for _pr_f in "$1"/*; do
    [ -f "$_pr_f" ] || continue
    if [ -f "$2/${_pr_f##*/}" ] && [ "$(wc -c < "$_pr_f")" = "$(wc -c < "$2/${_pr_f##*/}")" ] && rm -f "$_pr_f" 2>/dev/null \
       && [ ! -e "$_pr_f" ]; then _pr_d=$((_pr_d + 1)); else _pr_k=$((_pr_k + 1)); fi
  done
  echo "$_pr_k $_pr_d"
}
# --- end pstore release ---
if grep -q ' /sys/fs/pstore pstore ' /proc/mounts 2>/dev/null; then
  read -r _pr_kept _pr_del <<EOF
$(dessert_pstore_release /sys/fs/pstore "$L/pstore-prev")
EOF
  [ "$_pr_kept$_pr_del" = 00 ] || log "hook: pstore: $_pr_del crash record(s) copied to pstore-prev and deleted from EFI NVRAM, $_pr_kept kept"
fi
# --- suspend watchdog (tested by tools/test_firmware_lockdown.sh) ---
# The kernel has CONFIG_DPM_WATCHDOG (warning at 60 s, panic at 120 s; 10/25 s up to kernel #90) but not DPM_WATCHDOG_ENABLED, so it never fired. On, a
# driver that hangs in suspend or resume gets a stack trace in dmesg at 60 s and a panic at 120 s; efi_pstore keeps the panic,
# and the next boot copies it to logs/boot-N/pstore-prev, which names the driver. Before, such a hang was a silent freeze
# (boot 41, 2026-12-05, after a wake). With panic=0 the laptop still stays frozen after the panic: hold the power button.
# Idea from CapivaOS (android_device_pc_x86_64 aa10d53). SUSPEND_WATCHDOG=0 in dessert.cfg = off.
# $1 = the parameter file, $2 = SUSPEND_WATCHDOG. Prints what the kernel reports afterwards (Y/N), or "missing".
dessert_suspend_watchdog() {
  [ -e "$1" ] || { echo missing; return 0; }
  if [ "$2" = 0 ]; then echo N > "$1" 2>/dev/null; else echo Y > "$1" 2>/dev/null; fi
  cat "$1" 2>/dev/null
}
# --- end suspend watchdog ---
log "hook: suspend watchdog: $(dessert_suspend_watchdog /sys/module/pm/parameters/dpm_watchdog_enabled "${SUSPEND_WATCHDOG:-1}")"

# --- deep sleep (tested by tools/test_deep_sleep.sh) ---
# DEEP_SLEEP in dessert.cfg (default 0): 1 = sleep in ACPI S3 ("deep": only the memory stays powered) where the firmware has it, instead of the
# kernel's own choice, usually s2idle. It can save battery on a laptop that never reaches the deepest idle state in s2idle, but many recent
# firmwares no longer test S3 and may not wake. 0 leaves the kernel's choice, but for laptops known to fail in S3 (below).
# $1 = the mode file, $2 = DEEP_SLEEP. Prints the result.
dessert_deep_sleep() {
  _ds=$(cat "$1" 2>/dev/null)
  [ -n "$_ds" ] || { echo "no sleep modes"; return 0; }
  # A laptop whose firmware makes S3 the kernel's choice, but does not wake from it properly (ThinkPad X13 Yoga Gen 2: no Bluetooth
  # afterwards, found by R3g1nald_C0pp3r). s2idle is always there.
  # Their tests there: S3 aborts, kills Bluetooth and can stay black; s2idle slept 92 minutes for 1 % of the battery.
  if [ "$2" = 0 ] && [ "$(cat "${DESSERT_DMI:-/sys/class/dmi/id}/product_version" 2>/dev/null)" = "ThinkPad X13 Yoga Gen 2" ]; then
    echo s2idle > "$1" 2>/dev/null; echo "$(cat "$1" 2>/dev/null) (this model does not wake properly from deep sleep)"
    return 0
  fi
  if [ "$2" = light ]; then
    echo s2idle > "$1" 2>/dev/null; echo "$(cat "$1" 2>/dev/null) (DEEP_SLEEP=light)"
    return 0
  fi
  [ "$2" = 1 ] || { echo "$_ds"; return 0; }
  case " $_ds " in
    *" deep "*|*" [deep] "*) echo deep > "$1" 2>/dev/null; echo "$(cat "$1" 2>/dev/null) (DEEP_SLEEP=1)";;
    *) echo "$_ds (DEEP_SLEEP=1, but deep sleep is not supported by this laptop)";;
  esac
}
# --- end deep sleep ---
log "hook: sleep mode: $(dessert_deep_sleep /sys/power/mem_sleep "${DEEP_SLEEP:-0}")"
# --- ctrl-alt-del (tested by tools/test_firmware_lockdown.sh) ---
# SAFETY: our kernel has a VT (fbcon, speakup), and the VT keyboard handler turns Ctrl+Alt+Del into kernel_restart() at once: no
# Android shutdown, no sync, so /data, the logs on the FAT stick and DESSERTSYS can be left half-written. Googlebook kernels have no
# VT, so Google's userspace never had to block it. Shown on kernel #78 in QEMU (2026-12-17: "reboot: Restarting system" 2 s after the
# key). With kernel.ctrl-alt-del = 0 the kernel only sends SIGINT to PID 1, which Android's init ignores. Idea from
# alesimula/project-churro (kmod/patches/6.18/vt-no-ctrl-alt-del.patch); a sysctl here instead, so no kernel rebuild.
# CAD_REBOOT=1 in dessert.cfg keeps the instant reboot. $1 = the sysctl file, $2 = CAD_REBOOT. Prints the value afterwards, or "missing".
dessert_cad_off() {
  [ -e "$1" ] || { echo missing; return 0; }
  if [ "$2" = 1 ]; then echo 1 > "$1" 2>/dev/null; else echo 0 > "$1" 2>/dev/null; fi
  cat "$1" 2>/dev/null
}
# --- end ctrl-alt-del ---
log "hook: Ctrl+Alt+Del instant reboot: $(dessert_cad_off /proc/sys/kernel/ctrl-alt-del "${CAD_REBOOT:-0}") (0 = off)"
# --- max map count (tested by tools/test_firmware_lockdown.sh) ---
# Heavy games (Mesa + Scudo) abort with "internal map failure" at the kernel's default of 65530 memory maps (CapivaOS 2a18c47,
# their #465). Fedora and SteamOS use 1048576; it only matters to a process that needs that many maps. Only ever raised, never
# lowered. $1 = the sysctl file, $2 = the wanted value. Prints the value afterwards, or "missing".
dessert_max_map_count() {
  [ -e "$1" ] || { echo missing; return 0; }
  _mm=$(cat "$1" 2>/dev/null)
  case "$_mm" in ''|*[!0-9]*) _mm=0;; esac
  [ "$_mm" -lt "$2" ] && echo "$2" > "$1" 2>/dev/null
  cat "$1" 2>/dev/null
}
# --- end max map count ---
log "hook: vm.max_map_count: $(dessert_max_map_count /proc/sys/vm/max_map_count 1048576)"
# --- firmware lockdown (tested by tools/test_firmware_lockdown.sh) ---
# SAFETY: Googlebooks update their own firmware from Android without asking. fwupd starts at every boot ("on boot": the fwupd-binder
# daemon plus fwupd_blocking_update) with the public LVFS remote enabled and ApprovalRequired=false: on a PC it can match and flash
# the BIOS (UEFI capsule), NVMe SSD, dock and USB-hub firmware (Dell publishes Latitude firmware there). The 7320's boot 51 ran
# fwupdmgr every boot, and the VPD executor ran flashrom against the laptop's SPI flash (it failed only because this kernel has no
# /dev/mem and no SPI-flash driver). futility-executor is the coreboot updater HAL. Idea from alesimula/project-churro
# (features/firmware-lockdown), deliberately without a switch to turn it back on. Kept: the VPD executor service itself
# (system_server's DesktopRepairModeService waits for it and the watchdog would kill system_server); with vpd/flashrom unusable
# every call fails, which system_server already catches. Every tool is bound to /dev/null: exec fails with EACCES.
# $1 = new root. Prints one line per thing done.
dessert_firmware_lockdown() {
  _fl_n=0
  for _fl_rc in fwupd futility-executor fwtool; do
    [ -f "$1/vendor/etc/init/$_fl_rc.rc" ] && mount --bind /tmp/empty.rc "$1/vendor/etc/init/$_fl_rc.rc" \
      && echo "service $_fl_rc.rc hidden"
  done
  _fl_x=$1/vendor/etc/vintf/manifest/vendor.google.desktop.futility-executor.xml
  [ -f "$_fl_x" ] && echo '<manifest version="9.0" type="device"/>' > /tmp/futility-executor.xml \
    && mount --bind /tmp/futility-executor.xml "$_fl_x" && echo "futility-executor VINTF declaration hidden"
  for _fl_b in flashrom futility vpd fwtool elogtool fwupdmgr fwupd-binder fwupd_blocking_update fw-updater-wrapper; do
    [ -f "$1/vendor/bin/$_fl_b" ] && mount --bind /dev/null "$1/vendor/bin/$_fl_b" && _fl_n=$((_fl_n + 1))
  done
  echo "$_fl_n firmware tools made unusable"
}
# --- end firmware lockdown ---
: > /tmp/empty.rc
dessert_firmware_lockdown /new | while read -r _fl_l; do log "hook: firmware lockdown: $_fl_l"; done
log "hook: virtual machines: $(cd /dev; ls -d kvm vhost* 2>/dev/null | tr '\n' ' ')"

# KVM trace -> kvmtrace.txt is opt-in; it can write tens of megabytes while Trusty starts.
if [ "${KVM_TRACE:-0}" = 1 ]; then
  T=/tmp/tracing; mkdir -p "$T"
  if mount -t tracefs tracefs "$T"; then
    E=$T/events/kvm
    echo 8192 > "$T/buffer_size_kb"
    for ev in $DESSERT_KVM_EVENTS; do
      [ -d "$E/$ev" ] && echo 1 > "$E/$ev/enable"
    done
    ( exec 4<"$T/trace_pipe"; /dessert/busybox dd bs=4096 count=8000 iflag=fullblock <&4 >> "$L/kvmtrace.txt" 2>/dev/null ) &
    log "hook: KVM trace in kvmtrace.txt"
  else
    log "hook: no KVM trace: tracefs does not mount"
  fi
else
  log "hook: KVM tracing disabled (KVM_TRACE=0)"
fi

# SELinux blocking, only with SELINUX_ENFORCE=1 (selinux_enforce.sh). Last: it changes the init files written above.
if [ -f "$G/selinux_enforce.sh" ]; then
  . "$G/selinux_enforce.sh"
  dessert_selinux_enforce /new
elif [ "${SELINUX_ENFORCE:-0}" = 1 ]; then log "hook: selinux: blocking NOT on: selinux_enforce.sh missing"
fi
