#!/bin/sh
# make_dessert86_image.sh: build a flashable Project Dessert x86 USB image.
#
# Supported modes:
#   standard: ~6.3 GiB GPT image (live USB installer, MODE=ask)
#     p1 EFI       256 MiB FAT32  EFI/BOOT/BOOTX64.EFI
#     p2 DESSERT        6 GiB FAT32  /dessert: super.img, installer, patches
#
#   looper: persistent GPT image matching install.sh layout (MODE=boot)
#     p1 DESSERT_EFI  512 MiB FAT32  EFI/BOOT/BOOTX64.EFI
#     p2 DESSERTSYS    12 GiB FAT32  /dessert: super.img, patches, MODE=boot (12 GiB as install.sh: room for a second super.img
#                                  when the Updater app stages a new Google build, HANDOFF 2026-12-04)
#     p3 DESSERT_META  64 MiB ext4   Android /metadata
#     p4 DESSERT_DATA   N GiB ext4   Android /data (sparse, expands up to N GiB)
#
# Usage:
#   sh tools/make_dessert86_image.sh [--type standard|looper] [--data-size N_GB] [--auto] [OUT_DIR]
#   DESSERT_DEBUG_LOGS=1 enables full logcat and verbose startup diagnostics in the image.
#   DESSERT_ENCRYPT_DATA=1 (looper): /data with Android's file encryption (usb/data_encryption.sh)
#   DESSERT_CFG_SET="CAMERA_LIBCAMERA=both DEBUG_LOGS=1" sets dessert.cfg keys in this image only (applied last).
#   DESSERT_USB_SOURCE=/path/to/usb uses a separately staged USB payload tree.
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT="$ROOT/dist"
BUILD_TYPE="standard"
DATA_GB=8   # GB; /data grows to fill the stick at its first boot (hook.sh, DATA_GROW)
AUTO_TAILOR=0

# Argument parsing
while [ $# -gt 0 ]; do
  case "$1" in
    --type=*) BUILD_TYPE="${1#*=}";;
    --type) shift; BUILD_TYPE="$1";;
    --data-size=*) DATA_GB="${1#*=}";;
    --data-size) shift; DATA_GB="$1";;
    -a|--auto|--host) AUTO_TAILOR=1;;
    standard|looper|loopback)
      case "$1" in loopback) BUILD_TYPE="looper";; *) BUILD_TYPE="$1";; esac
      ;;
    *)
      if [ -d "$1" ] || [ ! -e "$1" ]; then OUT="$1"; fi
      ;;
  esac
  shift
done

case "$BUILD_TYPE" in
  looper|loopback) BUILD_TYPE="looper";;
  *) BUILD_TYPE="standard";;
esac

U=${DESSERT_USB_SOURCE:-$ROOT/usb}
P=$ROOT/lapis/parts
(
  CAMERA_CONFIG=$(mktemp)
  trap 'rm -f "$CAMERA_CONFIG"' EXIT HUP INT TERM
  KREL=$(grep -a -m1 -o '[0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*-dessert-whl+\{0,1\} (' "$U/out/BOOTX64.EFI" 2>/dev/null | sed 's/ ($//')
  python3 "$ROOT/tools/extract_ikconfig.py" "$U/out/BOOTX64.EFI" > "$CAMERA_CONFIG" ||
    { echo "camera payload: cannot read the kernel config; rebuild with kernel/build_kernel.sh" >&2; exit 1; }
  sh "$ROOT/tools/check_camera_payload.sh" "$CAMERA_CONFIG" "$KREL" "$U"
)
if [ "$BUILD_TYPE" = "looper" ]; then
  NAME="Dessert86-looper-$(date +%Y%m%d)"
else
  NAME="Dessert86-$(date +%Y%m%d)"
fi
STAGE="$OUT/$NAME.stage"
mkdir -p "$OUT"; rm -rf "$STAGE"; mkdir -p "$STAGE/efi/EFI/BOOT" "$STAGE/dessert/EFI/BOOT" "$STAGE/dessert/dessert"

# 1. System: super.img from Google's partitions or pre-built build/super.img
if [ -f "$ROOT/build/super.img" ] && [ -f "$ROOT/build/super.layout" ]; then
  echo "== super.img (reusing pre-built image from build/)"
  cp "$ROOT/build/super.img" "$STAGE/dessert/dessert/super.img"
  cp "$ROOT/build/super.layout" "$STAGE/dessert/dessert/super.layout"
elif [ -f "$ROOT/dist/super.img" ] && [ -f "$ROOT/dist/super.layout" ]; then
  echo "== super.img (reusing pre-built image from dist/)"
  cp "$ROOT/dist/super.img" "$STAGE/dessert/dessert/super.img"
  cp "$ROOT/dist/super.layout" "$STAGE/dessert/dessert/super.layout"
else
  for n in system_a vendor_a product_a system_ext_a system_dlkm_a vendor_dlkm_a; do
    [ -f "$P/$n.img" ] || { echo "missing $P/$n.img"; exit 1; }
  done
  echo "== super.img"
  python3 "$U/make_super.py" "$STAGE/dessert/dessert/super.img" "$STAGE/dessert/dessert/super.layout" \
    system_a="$P/system_a.img" vendor_a="$P/vendor_a.img" product_a="$P/product_a.img" \
    system_ext_a="$P/system_ext_a.img" system_dlkm_a="$P/system_dlkm_a.img" vendor_dlkm_a="$P/vendor_dlkm_a.img"
fi

# 2. Everything else stage0/hook/install expect on the stick
echo "== assembling files ($BUILD_TYPE mode)"
# Secure Boot (docs/secure-boot.md): the stick's EFI partition boots Fedora's Microsoft-signed shim as EFI/BOOT/BOOTX64.EFI, and shim
# starts the kernel (grubx64.efi, signed with the Dessert MOK) after checking it; with Secure Boot off shim just starts it. mmx64.efi
# is MokManager, where the owner enrols DESSERT_MOK.cer once. The DESSERT copy of the kernel stays BOOTX64.EFI. SECURE_BOOT_STICK=0:
# the kernel alone, as before.
SBD=$U/secureboot; [ -f "$SBD/shimx64.efi" ] || SBD=$ROOT/usb/secureboot
G="$STAGE/dessert/dessert"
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
for f in hook.sh stick_fat.sh optimize.sh aidiag.sh native_zygote.sh early_patch.sh sensor_vendor_overlay.sh sensor_trial_diag.sh lockscreen_diag.sh device_name.sh smartspace_rebind.sh tablet_mode.sh hwdetect.sh sensordiag.sh sleepdiag.sh mask_vendor_modules.sh install.sh apex_patch.sh dessert.cfg crossystem bootdisk.img libkm_compat.so libnb.so system_ext_manifest.xml soft_gk dessert_fp dessert_fp_syna dessert_fp_533c dessert_fp_cros sysupdate.sh sysupdate.pub report.pub dessert86-updater.apk apps_install.sh phonehub_fix.sh phonehub-tool.jar ror_clear.sh display_refresh.sh wifi_resume.sh rotation_tile.sh oem_apps.sh data_checkpoint.sh data_encryption.sh appslab_gfx.sh libdessert_noccs.so system_flags.sh camera_debug.sh gfxdiag.sh dock_login.sh gamebar_prep.sh selinux_enforce.sh selinux_enforce.cil Setup-Boot-Menu.bat Restart-to-Dessert86.bat Install-rEFInd-Theme.bat dessert_thermal_hal; do
  [ -f "$U/$f" ] && cp "$U/$f" "$G/$f"
done
# Without the Dessert Toolbox app the install never gets an update (Galaxy Book4 Pro, 2026-12-20: built without it). build.sh downloads it.
[ -s "$G/dessert86-updater.apk" ] || { echo "missing $U/dessert86-updater.apk: the Dessert Toolbox app (./build.sh downloads it; maintainers: updater-app/build.sh)" >&2; exit 1; }
# the tagged dessert.cfg as shipped, for the Updater app's boot options (copied before the image-only edits of dessert.cfg below)
cp "$U/dessert.cfg" "$G/dessert.cfg.default"
if [ -n "${DESSERT_SENSOR_PAYLOAD:-}" ]; then
  sh "$ROOT/sensors/trogdor/image_payload.sh" stage "$DESSERT_SENSOR_PAYLOAD" "$G"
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
  { printf 'include themes/%s/theme.conf\n\n' "$_tn"; cat "$_rc"; } > "$_rc.new"
  _ip="\\\\EFI\\\\refind\\\\themes\\\\$_tn\\\\$_id\\\\"
  [ -n "$_win" ] && sed -i "s#^\( *icon  *\).*\\\\os_win[^\\\\]*\.png *\$#\1$_ip$_win.png#" "$_rc.new"
  [ -n "$_ds" ] && sed -i "s#^\( *icon  *\).*\\\\os_\(chrome\|android\|dessert86\)\.png *\$#\1$_ip$_ds.png#" "$_rc.new"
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
# Ensure both '+' and non-'+' versions exist on the FAT32 image filesystem
for _m in "$G/modules/lib/modules/"*-dessert-whl+; do
  if [ -d "$_m" ]; then
    _base="${_m%+}"
    [ ! -d "$_base" ] && cp -a "$_m" "$_base" 2>/dev/null || true
  fi
done
for _m in "$G/modules/lib/modules/"*-dessert-whl; do
  if [ -d "$_m" ]; then
    _plus="${_m}+"
    [ ! -d "$_plus" ] && cp -a "$_m" "$_plus" 2>/dev/null || true
  fi
done
mkdir -p "$G/logs"

# Configure boot mode
if [ "$BUILD_TYPE" = "looper" ]; then
  # looper mode sets MODE=boot so Android starts immediately with persistent storage
  sed -i.bak -e 's/^MODE=.*/MODE=boot/' "$G/dessert.cfg" && rm -f "$G/dessert.cfg.bak"
  grep -q '^MODE=boot$' "$G/dessert.cfg" || { echo "failed to set MODE=boot in $G/dessert.cfg"; exit 1; }
else
  # standard installer mode: defaults to MODE=install (direct to clean installer menu) or MODE=ask
  if ! grep -q '^MODE=\(ask\|install\)$' "$G/dessert.cfg"; then
    sed -i.bak -e 's/^MODE=.*/MODE=install/' "$G/dessert.cfg" && rm -f "$G/dessert.cfg.bak"
  fi
fi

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

# Apply hardware auto-tailoring if enabled
if [ "$AUTO_TAILOR" = 1 ]; then
  if [ -f "$ROOT/tools/detect_hardware.sh" ]; then
    . "$ROOT/tools/detect_hardware.sh"
    detect_host_hardware
    echo "== tailoring image configuration for host hardware: $DETECTED_DEVICE_MODEL"
    apply_hardware_config "$G/dessert.cfg"
  fi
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

if [ "$BUILD_TYPE" = "looper" ]; then
  cat > "$STAGE/dessert/README.txt" <<EOF
Project Dessert x86: Persistent image (looper mode).
Pre-configured with persistent ext4 /metadata and /data (${DATA_GB} GB sparse userdata partition).
Boots directly into Android (MODE=boot).
Settings: dessert/dessert.cfg. Logs: dessert/logs/boot-N/.
EOF
else
  cat > "$STAGE/dessert/README.txt" <<'EOF'
Project Dessert x86: Googlebook OS on x86 laptops (Intel 6th gen+; boot-time hardware detection; tested: Dell Latitude 5300, i5-8365U).
Boot this USB (F12 at the Dell logo) for the Project Dessert x86 menu:
  1) live from USB   2) install or update on the internal SSD   3) boot the installed system
Settings: dessert/dessert.cfg (MODE, DENSITY, RESOLUTION, HWDETECT ...). Logs: dessert/logs/boot-N/ (hwdetect.txt = what was detected).
EOF
fi
du -sh "$STAGE/dessert/dessert/super.img" "$STAGE/dessert"

# 3. Assemble the GPT image (partitions created as files, then placed at their GPT offsets)
echo "== image assembly in docker"
IMG="$OUT/$NAME.img"
Z=; if [ "$(getenforce 2>/dev/null)" = Enforcing ]; then case $OUT in "$ROOT"/*) Z=:z;; esac; fi

DATA_FEATURES=; [ "${DESSERT_ENCRYPT_DATA:-0}" = 1 ] && DATA_FEATURES=,encrypt
if [ "$BUILD_TYPE" = "looper" ]; then
  # Looper layout: matching install.sh
  docker run --rm --platform linux/amd64 -v "$OUT":/o$Z alpine:latest sh -c '
  set -e
  apk add -q mtools dosfstools sfdisk coreutils e2fsprogs >/dev/null
  cd /o; S='"$NAME"'.stage
  EFI_MB=512; SYS_MB=12288; META_MB=64; DATA_MB='"$(( DATA_GB * 1024 ))"'
  rm -f p1.fat p2.fat p3.ext4 p4.ext4

  # Build FAT32 partitions
  truncate -s ${EFI_MB}M p1.fat
  mkfs.fat -F 32 -n DESSERT_EFI p1.fat >/dev/null
  mcopy -s -i p1.fat $S/efi/EFI ::/

  truncate -s ${SYS_MB}M p2.fat
  mkfs.fat -F 32 -n DESSERTSYS p2.fat >/dev/null
  mcopy -s -i p2.fat $S/dessert/* ::/

  # Build ext4 partitions (-E nodiscard keeps sparse allocation)
  truncate -s ${META_MB}M p3.ext4
  mke2fs -F -q -t ext4 -E nodiscard -L DESSERT_META p3.ext4

  truncate -s ${DATA_MB}M p4.ext4
  mke2fs -F -q -t ext4 -E nodiscard -m 0 -O verity'"$DATA_FEATURES"' -L DESSERT_DATA p4.ext4

  # Total size with GPT header and secondary backup table at end
  TOTAL_MB=$(( 1 + EFI_MB + SYS_MB + META_MB + DATA_MB + 1 ))
  rm -f '"$NAME"'.img
  truncate -s ${TOTAL_MB}M '"$NAME"'.img

  P1_SEC=$(( EFI_MB * 2048 ))
  P2_SEC=$(( SYS_MB * 2048 ))
  P3_SEC=$(( META_MB * 2048 ))
  P4_SEC=$(( DATA_MB * 2048 ))

  printf "label: gpt\nstart=2048, size=$P1_SEC, type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B, name=\"DESSERT_EFI\"\nsize=$P2_SEC, type=EBD0A0A2-B9E5-4433-87C0-68B6B72699C7, name=\"DESSERTSYS\"\nsize=$P3_SEC, type=0FC63DAF-8483-4772-8E79-3D69D8477DE4, name=\"DESSERT_META\"\nsize=$P4_SEC, type=0FC63DAF-8483-4772-8E79-3D69D8477DE4, name=\"DESSERT_DATA\"\n" | sfdisk -q '"$NAME"'.img

  SEEK1=1
  SEEK2=$(( SEEK1 + EFI_MB ))
  SEEK3=$(( SEEK2 + SYS_MB ))
  SEEK4=$(( SEEK3 + META_MB ))

  dd if=p1.fat of='"$NAME"'.img bs=1M seek=$SEEK1 conv=notrunc,sparse status=none
  dd if=p2.fat of='"$NAME"'.img bs=1M seek=$SEEK2 conv=notrunc,sparse status=none
  dd if=p3.ext4 of='"$NAME"'.img bs=1M seek=$SEEK3 conv=notrunc,sparse status=none
  dd if=p4.ext4 of='"$NAME"'.img bs=1M seek=$SEEK4 conv=notrunc,sparse status=none

  rm -f p1.fat p2.fat p3.ext4 p4.ext4
  sfdisk -l '"$NAME"'.img | tail -6
  mdir -i '"$NAME"'.img@@$(( 1048576 * SEEK2 )) ::/dessert | head -25'
else
  # Standard live/installer layout
  docker run --rm --platform linux/amd64 -v "$OUT":/o$Z alpine:latest sh -c '
  set -e
  apk add -q mtools dosfstools sfdisk coreutils >/dev/null
  cd /o; S='"$NAME"'.stage
  EFI_MB=256; DESSERT_MB=6144
  rm -f p1.fat p2.fat
  truncate -s ${EFI_MB}M p1.fat;  mkfs.fat -F 32 -n EFI  p1.fat >/dev/null; mcopy -s -i p1.fat $S/efi/EFI ::/
  truncate -s ${DESSERT_MB}M p2.fat; mkfs.fat -F 32 -n DESSERT p2.fat >/dev/null; mcopy -s -i p2.fat $S/dessert/* ::/
  rm -f '"$NAME"'.img; truncate -s $(( (EFI_MB + DESSERT_MB + 2) * 1048576 )) '"$NAME"'.img
  printf "label: gpt\nstart=2048, size=$((EFI_MB*2048)), type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B, name=\"Project Dessert x86 EFI\"\nsize=$((DESSERT_MB*2048)), type=EBD0A0A2-B9E5-4433-87C0-68B6B72699C7, name=\"Project Dessert x86\"\n" | sfdisk -q '"$NAME"'.img
  dd if=p1.fat of='"$NAME"'.img bs=1M seek=1 conv=notrunc,sparse status=none
  dd if=p2.fat of='"$NAME"'.img bs=1M seek=$((1 + EFI_MB)) conv=notrunc,sparse status=none
  rm -f p1.fat p2.fat
  sfdisk -l '"$NAME"'.img | tail -3
  mdir -i '"$NAME"'.img@@$((1048576*(1+EFI_MB))) ::/dessert | head -25'
fi

rm -rf "$STAGE"
# sha256sum (Linux, where shasum may be missing); shasum -a 256 elsewhere (macOS). Same output format.
if command -v sha256sum >/dev/null 2>&1; then SHA256="sha256sum"; else SHA256="shasum -a 256"; fi
(cd "$OUT" && $SHA256 "$NAME.img" > "$NAME.img.sha256" && cat "$NAME.img.sha256")
echo "Logical size:  $(ls -lh "$IMG" | awk '{print $5}')"
echo "Physical size: $(du -sh "$IMG" | awk '{print $1}') (sparse image)"
ls -la "$IMG"
echo "Write $IMG to target drive with balenaEtcher, Rufus, or: sudo dd if=$IMG of=/dev/rdiskN bs=4m"
