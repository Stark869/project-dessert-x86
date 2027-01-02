#!/bin/sh
# Makes an image of Project Dessert x86 for a USB stick, or installs it next to the system of this computer.
#
#   ./build.sh                 asks what to make
#   ./build.sh --standard      dist/Dessert86-DATE.img: the installer; Android can also be tried from it, without saving anything
#   ./build.sh --looper        dist/Dessert86-looper-DATE.img: an installation on the stick (--data-size GB: its first size, 8)
#   ./build.sh --auto          the same, with the settings that suit this computer
#   ./build.sh --dualboot --target DISK    onto a disk of this computer, into its free space
#         [--data-size GB, 64] [--allow-internal] [--allow-root] [--reformat]: see tools/install_dualboot.sh
#   ./build.sh --dry-run ...   says what is missing here and how large it is, and stops
#   ./build.sh -y ...          no questions; --standard if nothing else is asked for
#
# The first run downloads what is not in git: six partitions of Google's system, and drivers, firmware and graphics drivers from this
# project's releases. Whatever is there already and is right is used again, so an interrupted run can simply be repeated.
# Linux or macOS, with docker, python3, curl, tar and xz, and 35 GB of free space.
#
# DESSERT_SENSOR_BUILD_INPUTS=DIR [DESSERT_SENSOR_BUILD_CLANG=...]: also build the motion sensor part of the Latitude 7320. DIR is
# build/sensor-hal-inputs/INPUTS if that is there; empty: do not.
set -e
cd "${0%/*}" 2>/dev/null || cd .

say() { printf '\n== %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
sha() { { sha256sum "$1" 2>/dev/null || shasum -a 256 "$1"; } | cut -d' ' -f1; }

# ---- what to make
KIND= YES=0 DRY=0 HOST= TARGET_DISK= DATA_GB= DISK_OPTIONS=
while [ $# -gt 0 ]; do
  _opt=$1; shift
  case $_opt in
    --data-size|--target) [ $# -gt 0 ] || die "$_opt needs a value"; _opt=$_opt=$1; shift;;
  esac
  case $_opt in
    -h|--help) awk 'NR > 1 { if (!/^#/) exit; sub(/^# ?/, ""); print }' "${0##*/}"; exit 0;;
    -y|--yes) YES=1;;
    --dry-run) DRY=1;;
    --standard) KIND=standard;;
    --looper|--loopback) KIND=looper;;
    --dualboot|--dual-boot) KIND=dualboot;;
    -a|--auto|--host) HOST=1;;
    --no-auto|--generic) HOST=0;;
    --target=*) TARGET_DISK=${_opt#*=};;
    --data-size=*) DATA_GB=${_opt#*=};;
    --allow-internal|--allow-root|--reformat) DISK_OPTIONS="$DISK_OPTIONS $_opt";;
    *) die "$_opt is not an option of this script (--help lists them)";;
  esac
done

. tools/detect_hardware.sh
detect_host_hardware

ask() { printf '%s ' "$1"; read -r REPLY || REPLY=; }   # QUESTION -> REPLY
ask_size() {
  ask 'Space for apps and data, in GB (it grows to the size of the stick) [8]:'
  case $REPLY in
    '') ;;
    *[!0-9]*|0*) echo 'That is not a number of GB, so it will be 8.';;
    *) DATA_GB=$REPLY;;
  esac
}
ask_disk() {
  ask "Which disk? For example /dev/sda or /dev/nvme0n1${DETECTED_TARGET_DISK:+ [$DETECTED_TARGET_DISK]}:"
  TARGET_DISK=${REPLY:-$DETECTED_TARGET_DISK}
}

if [ -z "$KIND" ]; then
  if [ "$HOST" = 1 ]; then
    KIND=looper; [ -z "$TARGET_DISK" ] || KIND=dualboot
  elif [ $YES = 1 ]; then
    KIND=standard HOST=0
  else
    print_hardware_report
    cat <<'MENU'

What do you want to make?
  1) A stick that is an installation, with the settings for this computer
  2) An installation on a disk of this computer, with the settings for it
  3) A stick with the installer, for any computer
  4) A stick that is an installation, for any computer
  5) An installation on a disk of this computer, with the usual settings
MENU
    ask 'Your choice [1]:'
    case $REPLY in
      2) KIND=dualboot HOST=1; ask_disk;;
      3) KIND=standard HOST=0;;
      4) KIND=looper HOST=0; ask_size;;
      5) KIND=dualboot HOST=0; ask_disk;;
      ''|1) KIND=looper HOST=1; ask_size;;
      *) die "there is no choice $REPLY";;
    esac
  fi
fi
if [ $KIND = dualboot ]; then
  [ "$(uname -s)" = Linux ] || die "--dualboot needs Linux: it uses Linux' programs for partitions"
  [ -n "$TARGET_DISK" ] || die "--dualboot needs --target DISK, for example --target /dev/sda"
fi
[ "$HOST" != 1 ] || [ "${DETECTED_CPU_AVX2:-1}" = 1 ] ||
  printf '\nWARNING: Google'"'"'s system cannot start on this computer: its processor (%s) has no AVX2.\n' "$DETECTED_CPU_NAME"

# ---- where it comes from. tools/build_windows.py and tools/publish_system_update.sh read these lines too
REL=https://github.com/Stark869/project-dessert-x86/releases/download/modules-k144   # r50 = usb/modules of kernel #144 (6.18.70-dessert-whl)
MODS=dessert86-modules-6.18.70-dessert-whl-r50.tar.xz;            MODS_SHA=57741059fc782873c4901c9f545186548c20045eb881e5438492405059a5799a
# Firmware r8 = r7 + the sensor hub firmware of Dell, HP and Lenovo laptops with Lunar and Panther Lake (usb/firmware/intel/ish).
REL_FW=https://github.com/Stark869/project-dessert-x86/releases/download/firmware-r8
FW=dessert86-firmware-9a2a3333-sof2026.09.2-r8.tar.xz;      FW_SHA=3143401b43f9117e204b7da33c0eb71e5c9214f39623f3c32ff85a667778d71e
# Intel IPU6 camera firmware (not in the firmware tarball above): same pin as tools/fetch_firmware.py and check_camera_payload.sh.
CAM_FW_URL=https://raw.githubusercontent.com/intel/ipu6-camera-bins/30e87664829782811a765b0ca9eea3a878a7ff29/lib/firmware/intel/ipu/ipu6_fw.bin
CAM_FW_SHA=70cbe88d075dc03938a94a897912409c5fdd56dc987b3db2a9a2a867bb2f5f99
# Root for apps: KernelSU's app and helper. Only the app from KernelSU's own releases: the kernel checks who signed it
REL_KSU=https://github.com/tiann/KernelSU/releases/download/v3.3.2
KSU_APK=KernelSU_v3.3.2_32767-release.apk;                  KSU_APK_SHA=6ec8cf9be90b88328e9298702b43be42c1d12f8843c34dddf8de6bee38115790
KSUD=ksud-x86_64-linux-android;                             KSUD_SHA=efe250dcf0bd2db4b49dcc376bfed343f1a0116d047a8ec621ee782f5a5651c1
# The Dessert Toolbox app (updater-app/, signed with the project's key, so only the maintainer can build it): without it an install gets no
# updates. A usb/dessert86-updater.apk built here (updater-app/build.sh) is used as it is; a new app version = a new dessert-toolbox-rN release
# and these pins (tools/publish_system_update.sh warns when the app it publishes is not the pinned one).
REL_TOOLBOX=https://github.com/Stark869/project-dessert-x86/releases/download/dessert-toolbox-r8
TOOLBOX_APK=dessert-toolbox-3.1-r8.apk;                         TOOLBOX_SHA=e13d9a41f7068a879094aea5561e0041a41bc4766c5438172ce63d31a6ba8970
# Intel's public IPU6 camera pack (tools/ipu6hal/build_public_pack.sh: Intel's HAL, libraries and tuning from Intel's public repositories,
# redistributable): usb/ipu6pub/ gets its root.tgz and licences, for MIPI cameras on IPU6 laptops other than the 7320
# (installer/bin/ipu6-intel-camera.sh). Optional: without it those cameras stay off.
REL_CAMPACK=https://github.com/Stark869/project-dessert-x86/releases/download/camera-pack-7ccab62-30e8766
CAMPACK=dessert-ipu6-camera-pack-7ccab62-30e8766.tar;           CAMPACK_SHA=25167d73927f877bfa871663fd7f6021f092df9aec5332552ea333a59d4fc97a
# SwiftShader (tools/swiftshader-android/build.sh): lets the processor draw where there is no graphics driver that works
# patched/vulkan.swiftshader.NOTICE.txt: source and licences. Without that file the driver is an older one, from before our own release
REL_SWR=https://github.com/Stark869/project-dessert-x86/releases/download/swiftshader-r1
SWR=dessert86-swiftshader-r1.tar.xz;                       SWR_SHA=da0dab0b6a239dc0e395719a978a4c6ec2f94e983c435793d3f087c7d1209f99
# RADV (Mesa's AMD Vulkan driver) as an Android Vulkan HAL (tools/radv-android/build.sh, patch_mesa.py), Mesa 26.3.3: on AMD laptops hook.sh
# binds it instead of SwiftShader, so the GPU draws (GPU_VULKAN=swiftshader goes back). patched/vulkan.radv.NOTICE.txt: source and licence.
# With it patched/radeonsi_drv_video.so (VK=amd_video), which lets the graphics card decode video (AMD_VIDEO=1 in dessert.cfg).
REL_RADV=https://github.com/Stark869/project-dessert-x86/releases/download/radv-r4
RADV=dessert86-radv-r4.tar.xz;                             RADV_SHA=d49b41d56c89248d3b39e1fe8848c54016c52aa08872af5b4b4ee4c9088e720a
# hasvk (Mesa's Vulkan driver for 4th/5th gen Intel graphics, Haswell and Broadwell; VK=intel_hasvk tools/radv-android/build.sh): hook.sh binds it
# instead of SwiftShader there, so the GPU draws (GPU_VULKAN=swiftshader goes back). patched/vulkan.hasvk.NOTICE.txt: source, credits, licence.
REL_HASVK=https://github.com/Stark869/project-dessert-x86/releases/download/hasvk-r2
HASVK=dessert86-hasvk-r2.tar.xz;                           HASVK_SHA=3153b3d3fa7dea13bb7af939f68e71f677c6b53fab6707442f6a0a9ffa3c4ab9

# Google's system: lapis/BUILD says which one (porting.md)
. lapis/BUILD; GOOGLE=$URL
PARTS="system_a vendor_a product_a system_ext_a system_dlkm_a vendor_dlkm_a"

# ---- what is here already
# Drivers only fit the kernel they were built with. Their folder has its name; on some builds with a + at the end.
KREL=$(sh tools/kernel_release.sh usb/out/BOOTX64.EFI)
have_mods() {
  [ -n "$KREL" ] || return 1
  for _name in "${KREL%+}" "${KREL%+}+"; do
    [ ! -f "usb/modules/lib/modules/$_name/kernel/drivers/iio/accel/hid-sensor-accel-3d.ko" ] || return 0
  done
  return 1
}
have_swr() { [ -f usb/patched/vulkan.swiftshader.so ] && [ -f usb/patched/vulkan.swiftshader.NOTICE.txt ]; }
have_fw() { [ -f usb/firmware/ath11k/QCA6698AQ/hw2.1/amss.bin ]; }     # new in this set, so that an older one is replaced
have_radv() { [ -f usb/patched/vulkan.radv.so ] && grep -a -q 'DESSERT_RADV_UNPACK=1' usb/patched/vulkan.radv.so && [ -f usb/patched/radeonsi_drv_video.so ]; }
have_hasvk() { [ -f usb/patched/vulkan.hasvk.so ] && grep -a -q 'DESSERT_HASVK=2' usb/patched/vulkan.hasvk.so; }
have_ksu() { [ -f usb/ksu/manager.apk ] && [ -f usb/ksu/ksud ]; }
have_parts() {
  [ ! -f build/super.img ] || [ ! -f build/super.layout ] || return 0
  # The sizes are enough to notice the partitions of another Google build
  for p in $PARTS; do
    _want=$(awk -v f="$p.img" '$3 == f { print $2 }' lapis/parts.sha256)
    [ -s "lapis/parts/$p.img" ] && [ "$(($(wc -c < "lapis/parts/$p.img")))" = "$_want" ] || return 1
  done
}
fetch() { # url dest sha  (sha "parts-checked": no file checksum; only for recovery.zip, whose partitions are checked after extraction)
  mkdir -p "${2%/*}"
  case "$3" in parts-checked) ;; *[!0-9a-f]*|'') die "internal: no sha256 for $1";; esac
  # Here from an earlier run, or put here by hand
  if [ "$3" != parts-checked ] && [ -s "$2" ] && [ "$(sha "$2")" = "$3" ]; then
    say "    $2 already here"
    return 0
  fi
  if [ "$3" = parts-checked ] && [ -s "$2" ]; then
    _len=$(curl -sIL --max-time 30 "$1" | tr -d '\r' | awk 'tolower($1) == "content-length:" { l = $2 } END { print l }')
    if [ -n "$_len" ] && [ "$(wc -c < "$2" | tr -d ' ')" = "$_len" ]; then
      say "    $2 already here (complete; its partitions are checked after extraction)"
      return 0
    fi
  fi
  # An interrupted download goes on where it stopped, also in the next run. HTTP/1.1 because HTTP/2 breaks off on some mobile networks
  curl --fail --location --http1.1 --continue-at - --retry 8 --retry-delay 5 --retry-all-errors -o "$2" "$1" ||
    die "$1 could not be downloaded. Run this again: it goes on where it stopped"
  [ "$3" != parts-checked ] || return 0
  [ "$(sha "$2")" = "$3" ] || { rm -f "$2"; die "checksum mismatch: $1 is not the file it should be. It is deleted; run this again"; }
}

# optional ADDRESS FILE SHA256 FOLDER WHAT-HAPPENS-WITHOUT: a part an image can do without
optional() {
  if ( fetch "$1/$2" "build/dl/$2" "$3" ) && tar -xJf "build/dl/$2" -C "$4"; then return 0; fi
  printf '\nWARNING: %s is not in this image: %s\n' "$2" "$5"
}

for _tool in python3 curl tar xz; do command -v $_tool >/dev/null || die "$_tool is not installed"; done
if [ $DRY = 0 ] && { [ $KIND != dualboot ] || [ ! -x kernel/out/busybox ]; }; then
  docker info >/dev/null 2>&1 || die "docker is not installed or not running. On Linux, ./build-linux.sh makes the image without it"
fi

NEED=
need() { NEED="$NEED
  - $*"; }
have_parts || need "Google's system: $GOOGLE (7.7 GB, from Google)"
[ -x kernel/out/busybox ] || need "busybox (1 MB, from Debian, with docker)"
have_mods || need "$MODS: drivers (14 MB)"
have_fw || need "$FW: firmware (98 MB)"
[ -f usb/firmware/intel/ipu/ipu6_fw.bin ] || need "ipu6_fw.bin: camera firmware (1 MB, from Intel on GitHub)"
have_swr || need "$SWR: drawing without a graphics driver (6 MB)"
have_radv || need "$RADV: graphics and video driver for AMD (4 MB)"
have_hasvk || need "$HASVK: graphics driver for 4th and 5th gen Intel (4 MB)"
have_ksu || need "$KSU_APK and $KSUD: root for apps (21 MB, from KernelSU on GitHub)"
[ -s usb/ipu6pub/root.tgz ] || need "$CAMPACK: Intel's camera software (30 MB)"
[ -s usb/dessert86-updater.apk ] || need "$TOOLBOX_APK: the Dessert Toolbox app (0.4 MB)"
if [ -n "$NEED" ]; then
  printf '\nTo be downloaded, from this project on GitHub if nothing else is said:%s\n\n' "$NEED"
else
  say "nothing has to be downloaded"
fi

# Latitude 7320 sensor sub-HAL (accelerometer, gyroscope, light sensor: auto-rotation and adaptive brightness).
# Its prepared inputs (NDK sysroot, VNDK/multi-HAL headers, vendor libs; HANDOFF 2026-11-17) stay in the ignored
# build/sensor-hal-inputs/; they are used by default when present. DESSERT_SENSOR_BUILD_INPUTS= (empty) skips it.
if [ -z "${DESSERT_SENSOR_BUILD_INPUTS+set}" ] && [ -d build/sensor-hal-inputs/INPUTS/ndk ]; then
  DESSERT_SENSOR_BUILD_INPUTS=$PWD/build/sensor-hal-inputs/INPUTS
fi
if [ -n "${DESSERT_SENSOR_BUILD_INPUTS:-}" ]; then
  echo "Experimental Sensors sub-HAL: will build; boot hook selects it only on the exact Latitude 7320 DMI."
else
  echo "Experimental Sensors sub-HAL: not included (set DESSERT_SENSOR_BUILD_INPUTS to the prepared compact build inputs)."
fi
echo "Goodix fingerprint HAL: will build from the local Android image and be enabled only for USB 27c6:6384 (set FINGERPRINT=0 to opt out at boot)."
# Latitude 7320 cameras (IPU6 bridge, DMI-gated, so other laptops are unaffected): on in images built here.
# usb/dessert.cfg keeps CAMERA_BRIDGE=0; DESSERT_IPU6_CAMERA_BRIDGE=0 ./build.sh builds without it.
DESSERT_IPU6_CAMERA_BRIDGE=${DESSERT_IPU6_CAMERA_BRIDGE:-1}
if [ "$DESSERT_IPU6_CAMERA_BRIDGE" = 1 ]; then
  echo "Latitude 7320 cameras: on (DESSERT_IPU6_CAMERA_BRIDGE=0 to leave them off); calibration $( [ -d usb/camera ] && echo "from usb/camera/" || echo "missing (generic colour; copy dessert/camera/ from a working stick into usb/camera/)")."
else echo "Latitude 7320 cameras: off (DESSERT_IPU6_CAMERA_BRIDGE=0)."; fi

_free=$(($(df -kP . | awk 'END { print $4 }') / 1000000))
[ $_free -ge 36 ] || printf '\nWARNING: there are %s GB of free space here, and it takes about 35.\n' $_free
if [ $DRY = 1 ]; then echo "(dry run: nothing was changed)"; exit 0; fi
if [ -n "$NEED" ] && [ $YES = 0 ]; then
  ask 'Go on? [y/N]'
  case $REPLY in [yY]|[yY]es) ;; *) exit 1;; esac
fi

# ---- get it
say "1/4 Google's system"
if ! have_parts; then
  # What is checked is each extracted partition, against lapis/parts.sha256 (tools/pin_parts.sh, made when porting; a build ported
  # from Google's delta OTA has no recovery.zip checksum). lapis/recovery.zip.sha256, when it holds one, is checked as well.
  grep -q "^# Google build $BUILD_ID:" lapis/parts.sha256 2>/dev/null || die "lapis/parts.sha256 is not for Google build $BUILD_ID (tools/pin_parts.sh, porting.md)"
  ZSHA=$(cut -d' ' -f1 lapis/recovery.zip.sha256 2>/dev/null | grep -E '^[0-9a-f]{64}$' || true)
  fetch "$GOOGLE" lapis/recovery.zip "${ZSHA:-parts-checked}"
  rm -rf lapis/parts
  python3 tools/fetch_google_parts.py lapis/recovery.zip lapis/parts $PARTS || die "no partitions could be read from lapis/recovery.zip"
  if ! sh tools/pin_parts.sh lapis/parts --check; then
    rm -rf lapis/parts; rm -f lapis/recovery.zip
    die "Google's recovery image does not hold the partitions this version of Project Dessert x86 was made for (lapis/parts.sha256): deleted it; run again, and report it if it happens again"
  fi
  [ "${KEEP_ZIP:-0}" = 1 ] || rm -f lapis/recovery.zip
fi

say "2/4 busybox"
[ -x kernel/out/busybox ] || sh tools/fetch_busybox.sh

say "3/4 drivers, firmware and programs"
if ! have_mods; then
  fetch "$REL/$MODS" "build/dl/$MODS" "$MODS_SHA"
  rm -rf usb/modules
  tar -xJf "build/dl/$MODS" -C usb
  have_mods || die "$MODS has the drivers of $(ls usb/modules/lib/modules), but the kernel here is ${KREL:-unknown}. kernel/build_kernel.sh builds both"
fi
if ! have_fw; then
  fetch "$REL_FW/$FW" "build/dl/$FW" "$FW_SHA"
  tar -xJf "build/dl/$FW" -C usb
fi
[ -f usb/firmware/intel/ipu/ipu6_fw.bin ] || fetch "$CAM_FW_URL" usb/firmware/intel/ipu/ipu6_fw.bin "$CAM_FW_SHA"
have_swr || optional "$REL_SWR" "$SWR" "$SWR_SHA" usb "without a graphics driver there is no picture. Intel from the 6th gen on has one"
have_radv || optional "$REL_RADV" "$RADV" "$RADV_SHA" usb "on AMD the processor draws, which is slow"
have_hasvk || optional "$REL_HASVK" "$HASVK" "$HASVK_SHA" usb "on 4th and 5th gen Intel the processor draws, which is slow"
if ! have_ksu; then
  fetch "$REL_KSU/$KSU_APK" usb/ksu/manager.apk "$KSU_APK_SHA"
  fetch "$REL_KSU/$KSUD" usb/ksu/ksud "$KSUD_SHA"
  chmod 755 usb/ksu/ksud
fi
if [ ! -s usb/dessert86-updater.apk ]; then
  fetch "$REL_TOOLBOX/$TOOLBOX_APK" usb/dessert86-updater.apk "$TOOLBOX_SHA"
elif [ "$(sha usb/dessert86-updater.apk)" = "$TOOLBOX_SHA" ]; then say "    Dessert Toolbox app: present"
else say "    Dessert Toolbox app: present (a local build, not the pinned $TOOLBOX_APK)"; fi
if [ ! -s usb/ipu6pub/root.tgz ]; then
  if ( fetch "$REL_CAMPACK/$CAMPACK" "build/dl/$CAMPACK" "$CAMPACK_SHA" ) && mkdir -p usb/ipu6pub &&
     tar -xf "build/dl/$CAMPACK" -C usb/ipu6pub root.tgz README.txt LICENSE.ipu6-camera-bins LICENSE.ipu6-camera-hal; then
    say "    Intel public camera pack: unpacked to usb/ipu6pub"
  else rm -rf usb/ipu6pub; printf '\nWARNING: no Intel public camera pack in this image; MIPI cameras on IPU6 laptops other than the 7320 stay off.\n'; fi
else say "    Intel public camera pack: present"; fi
# After the downloads: on a fresh checkout usb/modules and the IPU6 firmware only exist from here on.
(
  CAMERA_CONFIG=$(mktemp)
  trap 'rm -f "$CAMERA_CONFIG"' EXIT HUP INT TERM
  python3 tools/extract_ikconfig.py usb/out/BOOTX64.EFI > "$CAMERA_CONFIG" ||
    die "could not extract the current kernel config; rebuild it with kernel/build_kernel.sh"
  sh tools/check_camera_payload.sh "$CAMERA_CONFIG" "$KREL" usb
)

SENSOR_PAYLOAD=
if [ -n "${DESSERT_SENSOR_BUILD_INPUTS:-}" ]; then
  say "Building experimental Latitude 7320 Sensors sub-HAL"
  SENSOR_PAYLOAD="$PWD/build/sensor-experimental/android.hardware.sensors@2.1-trogdor-subhal.so"
  sh sensors/trogdor/image_payload.sh build-docker "$DESSERT_SENSOR_BUILD_INPUTS" "$SENSOR_PAYLOAD" "${DESSERT_SENSOR_BUILD_CLANG:-}"
fi

# The fingerprint HAL is committed (usb/dessert_fp*), like in build.cmd and the published updates. It is rebuilt only where the
# maintainer's toolchain is (docker images dessert-erofs and dessert-kbuild, clang in the dessert-ksrc volume); a fresh checkout has none
# of them, and requiring them stopped every first build here (2026-12-24).
if sh fingerprint/build_image.sh --check >/dev/null 2>&1; then
  say "Building the fingerprint HAL"
  sh fingerprint/build_image.sh lapis/parts
else
  for f in dessert_fp dessert_fp_syna dessert_fp_cros dessert_fp_cv3 dessert_fp_533c; do
    [ -s "usb/$f" ] || die "usb/$f is missing: restore it with: git checkout -- usb/$f"
  done
  say "Fingerprint HAL: the committed usb/dessert_fp* (no rebuild toolchain here, none needed)"
fi

# ---- make it
_auto=; [ "$HOST" != 1 ] || _auto=--auto
if [ $KIND = dualboot ]; then
  say "4/4 installing onto $TARGET_DISK"
  sudo env DESSERT_IPU6_CAMERA_BRIDGE="$DESSERT_IPU6_CAMERA_BRIDGE" DESSERT_SENSOR_PAYLOAD="$SENSOR_PAYLOAD" sh tools/install_dualboot.sh \
    --target "$TARGET_DISK" --data-size "${DATA_GB:-64}G" $DISK_OPTIONS $_auto
else
  say "4/4 the image"
  DESSERT_IPU6_CAMERA_BRIDGE="$DESSERT_IPU6_CAMERA_BRIDGE" DESSERT_SENSOR_PAYLOAD="$SENSOR_PAYLOAD" sh tools/make_dessert86_image.sh \
    --type $KIND --data-size "${DATA_GB:-8}" $_auto
  printf '\nIt is ready. Write the image in dist/ to a stick (Rufus in DD mode, balenaEtcher or dd) and start the computer from it.\n'
fi
