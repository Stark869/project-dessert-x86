#!/bin/sh
# Puts an image for a USB stick together from what build.sh has fetched and built.
#   tools/make_dessert86_image.sh [--type standard|looper] [--data-size GB] [--auto] [FOLDER]      (FOLDER: dist/)
#
#   standard  EFI 256 MiB, DESSERT 6 GiB (FAT32): the installer. MODE stays as it is in usb/dessert.cfg
#   looper    DESSERT_EFI 512 MiB, DESSERTSYS 12 GiB (FAT32), DESSERT_META 64 MiB, DESSERT_DATA (ext4): what usb/install.sh makes on
#             a disk, with MODE=boot. DESSERTSYS has room for a second super.img, for updates; DESSERT_DATA grows at the first start
#
# --auto takes the settings that suit this computer (tools/detect_hardware.sh). Other wishes come from the environment:
#   DESSERT_CFG_SET="NAME=value ..."   settings in this image's dessert.cfg, the last word
#   DESSERT_DEBUG_LOGS=1               everything in the logs
#   DESSERT_ENCRYPT_DATA=1             looper: with file encryption (usb/data_encryption.sh)
#   DESSERT_USB_SOURCE=FOLDER          instead of usb/
#   SECURE_BOOT_STICK=0, REFIND_THEME=NAME, DESSERT_SENSOR_PAYLOAD=FILE, DESSERT_IPU6_CAMERA_BRIDGE=1: see below
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT=$ROOT/dist TYPE=standard DATA_GB=8 HOST=0
while [ $# -gt 0 ]; do
  case $1 in
    --type|--data-size) [ $# -gt 1 ] || { echo "$1 needs a value" >&2; exit 1; }; _opt=$1=$2; shift;;
    *) _opt=$1;;
  esac
  shift
  case $_opt in
    --type=looper|--type=loopback|looper|loopback) TYPE=looper;;
    --type=standard|standard) TYPE=standard;;
    --data-size=*[!0-9]*|--data-size=|--data-size=0*) echo "$_opt: a number of GB is needed" >&2; exit 1;;
    --data-size=*) DATA_GB=${_opt#*=};;
    -a|--auto|--host) HOST=1;;
    -*) echo "$_opt is not an option of this script" >&2; exit 1;;
    *) OUT=$_opt;;
  esac
done
mkdir -p "$OUT"; OUT=$(cd "$OUT" && pwd)

U=${DESSERT_USB_SOURCE:-$ROOT/usb}
(
  CAMERA_CONFIG=$(mktemp)
  trap 'rm -f "$CAMERA_CONFIG"' EXIT HUP INT TERM
  python3 "$ROOT/tools/extract_ikconfig.py" "$U/out/BOOTX64.EFI" > "$CAMERA_CONFIG" ||
    { echo "camera payload: cannot read the kernel config; rebuild with kernel/build_kernel.sh" >&2; exit 1; }
  sh "$ROOT/tools/check_camera_payload.sh" "$CAMERA_CONFIG" "$(sh "$ROOT/tools/kernel_release.sh" "$U/out/BOOTX64.EFI")" "$U"
)
NAME=Dessert86-$(date +%Y%m%d); [ $TYPE = standard ] || NAME=Dessert86-looper-$(date +%Y%m%d)
# Two folders with what goes on the EFI partition and on the one for the system
STAGE=$OUT/$NAME.stage
rm -rf "$STAGE"
G=$STAGE/dessert/dessert
mkdir -p "$STAGE/efi/EFI/BOOT" "$STAGE/dessert/EFI/BOOT" "$G/logs"

sh "$ROOT/tools/system_image.sh" "$G" "$U"

echo "== files ($TYPE)"
# Secure Boot (docs/secure-boot.md): the stick's EFI partition boots Fedora's Microsoft-signed shim as EFI/BOOT/BOOTX64.EFI, and shim
# starts the kernel (grubx64.efi, signed with the Dessert MOK) after checking it; with Secure Boot off shim just starts it. mmx64.efi
# is MokManager, where the owner enrols DESSERT_MOK.cer once. The DESSERT copy of the kernel stays BOOTX64.EFI. SECURE_BOOT_STICK=0:
# the kernel alone, as before.
SBD=$U/secureboot; [ -f "$SBD/shimx64.efi" ] || SBD=$ROOT/usb/secureboot
if [ "${SECURE_BOOT_STICK:-1}" = 1 ] && [ -f "$SBD/shimx64.efi" ] && [ -f "$SBD/mmx64.efi" ] && [ -f "$SBD/DESSERT_MOK.cer" ]; then
  sh "$ROOT/tools/secureboot/sign_kernel.sh" --check "$U/out/BOOTX64.EFI" \
    || echo "WARNING: the kernel is not signed with the Dessert MOK: this stick starts only with Secure Boot off" >&2
  cp "$SBD/shimx64.efi" "$STAGE/efi/EFI/BOOT/BOOTX64.EFI"
  cp "$U/out/BOOTX64.EFI" "$STAGE/efi/EFI/BOOT/grubx64.efi"
  cp "$SBD/mmx64.efi" "$SBD/DESSERT_MOK.cer" "$STAGE/efi/EFI/BOOT/"
  cp "$SBD/DESSERT_MOK.cer" "$STAGE/efi/"
  # install.sh lays the same chain on the internal EFI partition when Secure Boot is on
  mkdir -p "$G/secureboot"; cp "$SBD/shimx64.efi" "$SBD/mmx64.efi" "$SBD/DESSERT_MOK.cer" "$G/secureboot/"
  echo "   Secure Boot: shim 16.1 -> grubx64.efi (kernel) on the EFI partition"
else
  cp "$U/out/BOOTX64.EFI" "$STAGE/efi/EFI/BOOT/BOOTX64.EFI"
fi
cp "$U/out/BOOTX64.EFI" "$STAGE/dessert/EFI/BOOT/BOOTX64.EFI"
for f in hook.sh stick_fat.sh optimize.sh aidiag.sh native_zygote.sh early_patch.sh sensor_vendor_overlay.sh sensor_trial_diag.sh lockscreen_diag.sh device_name.sh deep_doze.sh user_defaults.sh smartspace_rebind.sh tablet_mode.sh hwdetect.sh sensordiag.sh sleepdiag.sh mask_vendor_modules.sh install.sh apex_patch.sh dessert.cfg crossystem bootdisk.img libkm_compat.so libnb.so berberis_vdso.so system_ext_manifest.xml soft_gk dessert_fp dessert_fp_syna dessert_fp_533c dessert_fp_cros dessert_fp_cv3 sysupdate.sh sysupdate.pub report.pub dessert86-updater.apk pc-cast.apk pc-cast-uinput-helper pccast_install.sh apps_install.sh phonehub_fix.sh phonehub-tool.jar ror_clear.sh display_refresh.sh wifi_resume.sh rotation_tile.sh oem_apps.sh data_checkpoint.sh data_encryption.sh appslab_gfx.sh libdessert_noccs.so system_flags.sh camera_debug.sh gfxdiag.sh dock_login.sh gamebar_prep.sh icons.sh icon-tool.jar selinux_enforce.sh selinux_enforce.cil Setup-Boot-Menu.bat Restart-to-Dessert86.bat Install-rEFInd-Theme.bat dessert_thermal_hal google-ota.pub port_anchors.txt; do
  [ -f "$U/$f" ] && cp "$U/$f" "$G/$f"
done
# Without the Dessert Toolbox app the install never gets an update (Galaxy Book4 Pro, 2026-12-20: built without it). build.sh downloads it.
[ -s "$G/dessert86-updater.apk" ] || { echo "missing $U/dessert86-updater.apk: the Dessert Toolbox app (./build.sh downloads it; maintainers: updater-app/build.sh)" >&2; exit 1; }
# the tagged dessert.cfg as shipped, for the Updater app's boot options (copied before the image-only edits of dessert.cfg below)
cp "$U/dessert.cfg" "$G/dessert.cfg.default"
if [ -n "${DESSERT_SENSOR_PAYLOAD:-}" ]; then
  sh "$ROOT/sensors/trogdor/image_payload.sh" stage "$DESSERT_SENSOR_PAYLOAD" "$G"
elif [ -d "$U/sensors" ]; then      # a tree that an update was made of has it already
  cp -R "$U/sensors" "$G/sensors"; echo "   sensor driver: included"
fi
for _w in Setup-Boot-Menu.bat Restart-to-Dessert86.bat Install-rEFInd-Theme.bat; do [ -f "$U/$_w" ] && cp "$U/$_w" "$STAGE/dessert/$_w"; done
if [ -d "$U/refind" ]; then
  cp -r "$U/refind" "$STAGE/dessert/"
  sh "$ROOT/tools/secureboot/sign_kernel.sh" --check "$U/refind/refind_x64.efi" \
    || echo "WARNING: rEFInd is not signed with the Dessert MOK: the Windows startup menu works only with Secure Boot off" >&2
fi
# rEFInd theme (usb/refind-theme/<name>/theme.conf; dessert-m3 is ours and tracked, others gitignored; REFIND_THEME=<name> picks one): goes into refind/themes/, and the image's refind.conf
# gets the include line and the theme's Windows and Dessert icons (what Install-rEFInd-Theme.bat does on a laptop).
RT=$U/refind-theme; [ -d "$RT" ] || RT=$ROOT/usb/refind-theme
_th=$RT/${REFIND_THEME:-dessert-m3}; [ -f "$_th/theme.conf" ] || { _th=$(ls -d "$RT"/*/ 2>/dev/null | head -1); _th=${_th%/}; }
if [ -d "$STAGE/dessert/refind" ] && [ -n "$_th" ] && [ -f "$_th/theme.conf" ]; then
  _tn=$(basename "$_th"); _rc=$STAGE/dessert/refind/refind.conf
  mkdir -p "$STAGE/dessert/refind/themes"; cp -r "$_th" "$STAGE/dessert/refind/themes/"
  _id=icons; [ -d "$_th/icons128" ] && _id=icons128
  _win=; for _i in os_win11 os_win os_win8 os_windows; do [ -f "$_th/$_id/$_i.png" ] && { _win=$_i; break; }; done
  _ds=; for _i in os_dessert86 os_android os_chrome; do [ -f "$_th/$_id/$_i.png" ] && { _ds=$_i; break; }; done
  # No sed -i and no \| here: the sed of macOS has neither (its -i takes the next word as a file ending).
  _to="\\\\EFI\\\\refind\\\\themes\\\\$_tn\\\\$_id\\\\"
  { printf 'include themes/%s/theme.conf\n\n' "$_tn"
    sed -E -e "${_win:+s#^( *icon +).*[\\\\]os_win[^\\\\]*[.]png *\$#\\1$_to$_win.png#}" \
           -e "${_ds:+s#^( *icon +).*[\\\\]os_(chrome|android|dessert86)[.]png *\$#\\1$_to$_ds.png#}" "$_rc"; } > "$_rc.new"
  mv "$_rc.new" "$_rc"
  echo "   rEFInd theme: $_tn (icons: ${_win:-default} ${_ds:-default})"
else
  echo "   rEFInd theme: none (no usb/refind-theme/<name>/theme.conf)"
fi
# install.sh copies $G/refind to \EFI\dessert86\refind on a dual boot, next to Setup-Boot-Menu.bat.
[ -d "$STAGE/dessert/refind" ] && cp -r "$STAGE/dessert/refind" "$G/"
for d in firmware patched audio installer kmod modules surface ksu thermal display modem device; do cp -R "$U/$d" "$G/$d"; done
# Stage0 screen reader (Speakup + espeakup, usb/a11y/, filled by tools/fetch_a11y_tools.sh): only used when booting the stick.
[ -d "$U/a11y/bin" ] && cp -R "$U/a11y" "$G/a11y"
# Bundled third-party APKs (usb/apps/*.apk, installed by hook.sh at boot_completed): optional.
if [ -d "$U/apps" ]; then cp -R "$U/apps" "$G/apps"; echo "   bundled apps included ($(ls "$U/apps"/*.apk 2>/dev/null | wc -l | tr -d ' ') apk)"; fi
# Camera calibration (colour matrices and lens shading extracted from the Windows tuning files with
# tools/extract_aiqb_ccm.py): proprietary, so never in git. Put it in usb/camera/ (gitignored) to include it;
# without it both cameras work, with generic colour.
if [ -d "$U/camera" ]; then cp -R "$U/camera" "$G/camera"; echo "   camera calibration: included ($(ls "$U/camera" | wc -l | tr -d ' ') files)"
else echo "   camera calibration: not included (no usb/camera/; generic camera colour)"; fi
# Latitude 7320 Intel camera HAL (ipu6hal/: intel-ipu6-psys.ko, root.tgz from the IPU6 HAL pack): proprietary, never in git.
# A staged usb tree (DESSERT_USB_SOURCE) with ipu6hal/ gets it on the stick; install.sh copies it when present.
# Intel's public IPU6 camera pack (build.sh fetches it; redistributable, also in update sets): ipu6pub/.
if [ -s "$U/ipu6pub/root.tgz" ]; then cp -R "$U/ipu6pub" "$G/ipu6pub"; echo "   Intel public camera pack: included (ipu6pub/)"; fi
if [ -d "$U/ipu6hal" ]; then cp -R "$U/ipu6hal" "$G/ipu6hal"; echo "   Intel camera HAL: included (ipu6hal/: $(ls "$U/ipu6hal" | tr '\n' ' '))"; fi
# The staged stick's kernel-bound payloads (module tree, kmod/, the camera pack's PSYS driver) must all be this kernel's.
sh "$ROOT/tools/check_kernel_payloads.sh" "$U/out/BOOTX64.EFI" "$G" || { echo "ERROR: modules on the image do not belong to its kernel (above)" >&2; exit 1; }
sh "$ROOT/tools/module_names.sh" "$G/modules"

# usb/dessert.cfg stays as it is: only the image's copy is changed
if [ $TYPE = looper ]; then _mode=boot; else _mode=$(sed -n 's/^MODE=//p' "$G/dessert.cfg"); fi
case $_mode in boot|ask|install) ;; *) _mode=install;; esac
sed -i.bak "s/^MODE=.*/MODE=$_mode/" "$G/dessert.cfg"; rm -f "$G/dessert.cfg.bak"
grep -qx "MODE=$_mode" "$G/dessert.cfg" || { echo "dessert.cfg has no MODE= line" >&2; exit 1; }

dessert_enable_image_debug_logs() {
  _debug_config=$1
  [ "${DESSERT_DEBUG_LOGS:-0}" = 1 ] || return 0
  if grep -q '^DEBUG_LOGS=' "$_debug_config"; then
    sed -i.bak -e 's/^DEBUG_LOGS=.*/DEBUG_LOGS=1/' "$_debug_config"
    rm -f "$_debug_config.bak"
  else
    printf '\nDEBUG_LOGS=1\n' >> "$_debug_config"
  fi
  grep -q '^DEBUG_LOGS=1$' "$_debug_config" || { echo "failed to enable DEBUG_LOGS in $_debug_config"; exit 1; }
}
# Full logcat and verbose diagnostics are opt-in for a specific image; keep the source config unchanged.
dessert_enable_image_debug_logs "$G/dessert.cfg"

# Build a deliberately opt-in Latitude 7320 camera/fingerprint diagnostic image without changing usb/dessert.cfg.
if [ "${DESSERT_IPU6_CAMERA_BRIDGE:-0}" = 1 ]; then
  for payload in \
      "$G/installer/bin/ipu6-camera-bridge.sh" \
      "$G/installer/bin/ipu6-loopback" \
      "$G/kmod/v4l2loopback.ko" \
      "$G/surface/fake_uvc_desc.bin" \
      "$G/surface/latitude_fake_uvc_desc.bin" \
      "$G/surface/latitude_rear_fake_uvc_desc.bin"; do
    [ -s "$payload" ] || { echo "missing IPU6 bridge test payload: $payload" >&2; exit 1; }
  done
  for setting in CAMERA_BRIDGE FINGERPRINT; do
    case "$setting" in
      CAMERA_BRIDGE) value=1 ;;
      FINGERPRINT) value=1 ;;
    esac
    if grep -q "^${setting}=" "$G/dessert.cfg"; then
      sed -i.bak "s/^${setting}=.*/${setting}=${value}/" "$G/dessert.cfg"
      rm -f "$G/dessert.cfg.bak"
    else
      printf '\n%s=%s\n' "$setting" "$value" >> "$G/dessert.cfg"
    fi
    grep -q "^${setting}=${value}$" "$G/dessert.cfg" ||
      { echo "failed to set ${setting}=${value} for bridge test image" >&2; exit 1; }
  done
fi

# Add sensor sampling only to an explicitly requested test image; leave usb/dessert.cfg unchanged.
if [ "${DESSERT_SENSOR_CONTINUOUS_PROBE:-0}" = 1 ]; then
  sh "$ROOT/sensors/trogdor/image_payload.sh" enable-continuous-probe "$G/dessert.cfg"
elif [ "${DESSERT_SENSOR_MOTION_PROBE:-0}" = 1 ]; then
  sh "$ROOT/sensors/trogdor/image_payload.sh" enable-motion-probe "$G/dessert.cfg"
fi

if [ $HOST = 1 ]; then
  . "$ROOT/tools/detect_hardware.sh"
  detect_host_hardware
  echo "   settings for this computer: $DETECTED_DEVICE_MODEL"
  apply_hardware_config "$G/dessert.cfg"
fi

# DESSERT_CFG_SET="KEY=value KEY2=value2": settings for this image only, applied last (usb/dessert.cfg is unchanged).
# Keys are upper-case dessert.cfg names; values may not contain spaces or shell/sed specials.
dessert_image_cfg_set() {
  _cfg=$1; shift
  for _kv in "$@"; do
    _k=${_kv%%=*}; _v=${_kv#*=}
    case "$_kv" in *=*) ;; *) echo "DESSERT_CFG_SET: '$_kv' is not KEY=value" >&2; exit 1;; esac
    case "$_k" in ''|*[!A-Z0-9_]*) echo "DESSERT_CFG_SET: bad key '$_k'" >&2; exit 1;; esac
    case "$_v" in *[!A-Za-z0-9._,:+-]*) echo "DESSERT_CFG_SET: bad value for $_k: '$_v'" >&2; exit 1;; esac
    if grep -q "^${_k}=" "$_cfg"; then
      sed -i.bak "s/^${_k}=.*/${_k}=${_v}/" "$_cfg" && rm -f "$_cfg.bak"
    else
      printf '\n# Set for this image (DESSERT_CFG_SET)\n%s=%s\n' "$_k" "$_v" >> "$_cfg"
    fi
    grep -qx "${_k}=${_v}" "$_cfg" || { echo "DESSERT_CFG_SET: failed to set ${_k}=${_v}" >&2; exit 1; }
    echo "   dessert.cfg: ${_k}=${_v} (DESSERT_CFG_SET)"
  done
}
# shellcheck disable=SC2086
[ -z "${DESSERT_CFG_SET:-}" ] || dessert_image_cfg_set "$G/dessert.cfg" $DESSERT_CFG_SET

cp "$ROOT/kernel/out/busybox" "$STAGE/dessert/busybox"

{
  echo 'Project Dessert x86: Googlebook OS on ordinary laptops'
  echo
  if [ $TYPE = looper ]; then
    echo 'This stick is an installation. Start the computer from it: apps, accounts and settings stay on the stick.'
  else
    echo 'Start the computer from this stick (often with F12 or F9 when the maker'"'"'s logo is there) and choose what to do.'
  fi
  echo
  echo 'dessert/dessert.cfg      the settings'
  echo 'dessert/logs/boot-N/     what happened at each start. hwdetect.txt says which hardware was found'
} > "$STAGE/dessert/README.txt"
du -sh "$G/super.img" "$STAGE/dessert"

# One line per partition: label, MiB, FAT or ext4, the folder that goes in or ext4 features, and its name in the partition table
if [ $TYPE = looper ]; then
  _features=verity; [ "${DESSERT_ENCRYPT_DATA:-0}" != 1 ] || _features=verity,encrypt
  cat <<PARTITIONS
DESSERT_EFI  512 efi $STAGE/efi DESSERT_EFI
DESSERTSYS 12288 fat $STAGE/dessert DESSERTSYS
DESSERT_META 64 ext4 - DESSERT_META
DESSERT_DATA $((DATA_GB * 1024)) ext4 $_features DESSERT_DATA
PARTITIONS
else
  cat <<PARTITIONS
EFI 256 efi $STAGE/efi Project Dessert x86 EFI
DESSERT 6144 fat $STAGE/dessert Project Dessert x86
PARTITIONS
fi | sed "s,$STAGE,$NAME.stage," > "$OUT/$NAME.parts"

echo "== the image, in docker"
IMG=$NAME.img
cat > "$OUT/$NAME.sh" <<'IN_DOCKER'
set -e
apk add -q coreutils dosfstools e2fsprogs mtools sfdisk
cd /o
rm -f "$1.img"
{ echo 'label: gpt'; _at=1; while read -r _label _size _kind _what _title; do
    case $_kind in
      efi) _type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B;;
      fat) _type=EBD0A0A2-B9E5-4433-87C0-68B6B72699C7;;
      ext4) _type=0FC63DAF-8483-4772-8E79-3D69D8477DE4;;
    esac
    echo "start=$((_at * 2048)), size=$((_size * 2048)), type=$_type, name=\"$_title\""
    _at=$((_at + _size))
  done < "$1.parts"; echo $((_at + 1)) > "$1.size"; } > "$1.table"
truncate -s "$(cat "$1.size")M" "$1.img"          # 1 MiB in front and behind for the partition table and its copy
sfdisk -q "$1.img" < "$1.table"
_at=1
while read -r _label _size _kind _what _title; do
  rm -f "$1.fs"; truncate -s "${_size}M" "$1.fs"
  case $_kind in
    efi|fat)
      mkfs.fat -F 32 -n "$_label" "$1.fs" > /dev/null
      if [ $_kind = efi ]; then mcopy -s -i "$1.fs" "$_what/EFI" ::/; else mcopy -s -i "$1.fs" "$_what"/* ::/; fi;;
    ext4)
      # nodiscard: the file stays as small as what is in it
      if [ "$_what" = - ]; then mke2fs -q -F -t ext4 -E nodiscard -L "$_label" "$1.fs"
      else mke2fs -q -F -t ext4 -E nodiscard -m 0 -O "$_what" -L "$_label" "$1.fs"; fi;;
  esac
  dd if="$1.fs" of="$1.img" bs=1M seek=$_at conv=sparse,notrunc status=none
  [ $_kind != fat ] || mdir -i "$1.img@@${_at}M" ::/dessert | head -n 25
  _at=$((_at + _size))
done < "$1.parts"
rm -f "$1.fs" "$1.table" "$1.size"
sfdisk -l "$1.img"
IN_DOCKER
Z=; if [ "$(getenforce 2>/dev/null)" = Enforcing ]; then case $OUT in "$ROOT"/*) Z=:z;; esac; fi   # SELinux on this computer
docker run --rm --platform linux/amd64 -v "$OUT:/o$Z" alpine:latest sh "/o/$NAME.sh" "$NAME"
rm -rf "$STAGE" "$OUT/$NAME.parts" "$OUT/$NAME.sh"

cd "$OUT"
{ sha256sum "$IMG" 2>/dev/null || shasum -a 256 "$IMG"; } > "$IMG.sha256"
cat "$IMG.sha256"
echo "$OUT/$IMG: $(ls -lh "$IMG" | awk '{ print $5 }'), of which $(du -h "$IMG" | cut -f1) are in use"
