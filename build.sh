#!/bin/sh
# Project Dessert x86: one-command build.
#   ./build.sh                     -> interactive menu (auto-tailored for this device, standard, looper, or dualboot)
#   ./build.sh --auto              -> dist/Dessert86-looper-YYYYMMDD.img (auto-detected host hardware profile, MODE=boot)
#   ./build.sh --standard          -> dist/Dessert86-YYYYMMDD.img (live USB installer, MODE=ask)
#   ./build.sh --looper            -> dist/Dessert86-looper-YYYYMMDD.img (persistent /data, MODE=boot)
#   ./build.sh --looper --data-size 32   (default 8: /data grows to fill the stick at its first boot)
#   ./build.sh --dualboot --target /dev/sda -> install directly to disk alongside existing Windows/Linux
#   ./build.sh -y                  don't ask before downloading (uses standard if not specified)
#   ./build.sh --dry-run           show what would be downloaded and built, change nothing
#   DESSERT_SENSOR_BUILD_INPUTS=... DESSERT_SENSOR_BUILD_CLANG=... ./build.sh  (default: build/sensor-hal-inputs/INPUTS if present)
#                                  also build the experimental Latitude 7320 Sensors sub-HAL
#
# What it does (each step is skipped when its result already exists, so re-running is cheap and resumable):
#   1. Google's OS: downloads Google's public Googlebook recovery image (7.7 GB) and extracts only the six partitions
#      Project Dessert x86 needs (about 8 GB, streamed, so the 19 GB disk image inside is never written to disk).
#   2. busybox (Debian busybox-static, ~1 MB) via docker.
#   3. Kernel modules (14 MB), firmware (70 MB) and the SwiftShader software Vulkan driver (AMD GPUs; 6 MB) built from this
#      repo's sources, from the GitHub release.
#   4. Assembles the flashable image with tools/make_dessert86_image.sh (the kernel, patched libraries and installer
#      tools are already in this repository).
# Needs: macOS or Linux, docker (running), python3, curl, tar, xz, ~35 GB free disk.
set -e
cd "$(dirname "$0")"

YES=0
DRY=0
BUILD_TYPE=""
DATA_GB=                       # /data in GB: looper default 8 (it grows to fill the stick at first boot), dualboot 64
AUTO_TAILOR=""

# Parse command line options
while [ $# -gt 0 ]; do
  case "$1" in
    -y|--yes) YES=1;;
    --dry-run) DRY=1;;
    -a|--auto|--host) AUTO_TAILOR=1;;
    --no-auto|--generic) AUTO_TAILOR=0;;
    --standard) BUILD_TYPE="standard";;
    --looper|--loopback) BUILD_TYPE="looper";;
    --dualboot|--dual-boot) BUILD_TYPE="dualboot";;
    --target) shift; TARGET_DISK="$1";;
    --target=*) TARGET_DISK="${1#*=}";;
    --allow-internal) EXTRA_FLAGS="$EXTRA_FLAGS --allow-internal";;
    --allow-root) EXTRA_FLAGS="$EXTRA_FLAGS --allow-root";;
    --reformat) EXTRA_FLAGS="$EXTRA_FLAGS --reformat";;
    --data-size) shift; DATA_GB="$1";;
    --data-size=*) DATA_GB="${1#*=}";;
    -h|--help) sed -n '2,18p' "$0"; exit 0;;
    *) echo "Unknown option: $1"; exit 1;;
  esac
  shift
done

# Hardware detection helper
if [ -f "tools/detect_hardware.sh" ]; then
  . tools/detect_hardware.sh
  detect_host_hardware
fi

# Pre-flight CPU architecture compatibility check
if [ "${DETECTED_CPU_AVX2:-1}" = 0 ]; then
  printf '\n\033[1;33m[!] WARNING: Host CPU (%s) lacks AVX2 instruction support.\033[0m\n' "${DETECTED_CPU_NAME:-Unknown}"
  printf '    Google userspace (AOSP 15/16 linker64/init) strictly requires AVX2 (Haswell 4th Gen / Skylake 6th Gen+ or AMD Zen).\n'
  printf '    An image built on/for this CPU will trigger SIGILL (exitcode 4) during init boot.\n\n'
fi

# Resolve build type when --auto is passed without explicit type
if [ "$AUTO_TAILOR" = 1 ] && [ -z "$BUILD_TYPE" ]; then
  if [ -n "$TARGET_DISK" ]; then
    BUILD_TYPE="dualboot"
  else
    BUILD_TYPE="looper"
  fi
fi

# Interactive selection if build type is not pre-set via flags
if [ -z "$BUILD_TYPE" ]; then
  if [ $YES = 1 ]; then
    BUILD_TYPE="standard"
    AUTO_TAILOR=0
  else
    printf '\n================ Project Dessert x86 Host Hardware Profile ================\n'
    printf '  Device Model:  %s\n' "${DETECTED_DEVICE_MODEL:-Unknown Device}"
    printf '  CPU:           %s\n' "${DETECTED_CPU_NAME:-Unknown CPU}"
    if [ "$DETECTED_CPU_AVX2" = 1 ]; then
      printf '  CPU Features:  AVX=yes, AVX2=yes (Compatible with Project Dessert x86)\n'
    elif [ "$DETECTED_CPU_AVX" = 1 ]; then
      printf '  CPU Features:  AVX=yes, AVX2=NO [WARNING: AVX2 missing; init will panic]\n'
    else
      printf '  CPU Features:  AVX=NO,  AVX2=NO [WARNING: Legacy CPU; init cannot boot]\n'
    fi
    printf '  GPU:           %s (%s)\n' "${DETECTED_GPU_NAME:-Unknown}" "${DETECTED_GPU_VENDOR:-Unknown}"
    printf '  GPU Config:    GPU_SOFTWARE=%s, GPU_VULKAN=%s, LOAD_I915=%s\n' \
      "${DETECTED_GPU_SW}" "${DETECTED_GPU_VK}" "${DETECTED_LOAD_I915}"
    if [ -n "$DETECTED_RESOLUTION" ]; then
      printf '  Display:       %s (Optimal UI Density: %s DPI)\n' "$DETECTED_RESOLUTION" "$DETECTED_DENSITY"
    else
      printf '  Display:       No active display detected (using default %s DPI)\n' "$DETECTED_DENSITY"
    fi
    if [ -n "$DETECTED_TARGET_DISK" ]; then
      printf '  Storage:       %s (internal disk)\n' "$DETECTED_TARGET_DISK"
    fi
    printf '===============================================================\n'

    echo "  1) Auto-tailored persistent image for this device (MODE=boot) [Default]"
    echo "  2) Auto-tailored dual-boot install onto ${DETECTED_TARGET_DISK:-target disk}"
    echo "  3) Standard generic live USB installer (MODE=ask)"
    echo "  4) Generic loopback persistent image (MODE=boot)"
    echo "  5) Generic dual-boot direct install alongside Windows/Linux"
    printf 'Choose target [1-5, default: 1]: '
    read -r ans
    case "$ans" in
      ""|1|auto|host)
        BUILD_TYPE="looper"
        AUTO_TAILOR=1
        printf 'Enter userdata (/data) size in GB (grows to fill the stick at first boot) [default: 8]: '
        read -r user_sz
        case "$user_sz" in
          ''|*[!0-9]*) [ -n "$user_sz" ] && echo "Invalid number; using default 8 GB." ;;
          *) [ "$user_sz" -gt 0 ] && DATA_GB="$user_sz" ;;
        esac
        ;;
      2|auto-dualboot)
        BUILD_TYPE="dualboot"
        AUTO_TAILOR=1
        if [ -n "$DETECTED_TARGET_DISK" ]; then
          printf 'Target drive device [default: %s]: ' "$DETECTED_TARGET_DISK"
          read -r user_disk
          TARGET_DISK="${user_disk:-$DETECTED_TARGET_DISK}"
        else
          printf 'Enter target drive device (e.g. /dev/sda, /dev/nvme0n1): '
          read -r TARGET_DISK
        fi
        ;;
      3|standard)
        BUILD_TYPE="standard"
        AUTO_TAILOR=0
        ;;
      4|looper|loopback)
        BUILD_TYPE="looper"
        AUTO_TAILOR=0
        printf 'Enter userdata (/data) size in GB (grows to fill the stick at first boot) [default: 8]: '
        read -r user_sz
        case "$user_sz" in
          ''|*[!0-9]*) [ -n "$user_sz" ] && echo "Invalid number; using default 8 GB." ;;
          *) [ "$user_sz" -gt 0 ] && DATA_GB="$user_sz" ;;
        esac
        ;;
      5|dualboot|dual-boot)
        BUILD_TYPE="dualboot"
        AUTO_TAILOR=0
        printf 'Enter target drive device (e.g. /dev/sda, /dev/sdb): '
        read -r TARGET_DISK
        ;;
      *)
        BUILD_TYPE="looper"
        AUTO_TAILOR=1
        ;;
    esac
  fi
fi

REL=https://github.com/Stark869/project-dessert-x86/releases/download/modules-k122   # r27 = usb/modules of kernel #122 (6.18.70-dessert-whl)
MODS=dessert86-modules-6.18.70-dessert-whl-r27.tar.xz;            MODS_SHA=5180cdc33fb51dc77bd7305a29dcae5c0b50462a28675b20a1810771df07a671
# Firmware r5 = r4 + Intel camera/audio firmware for kernel #80 (docs/kernel-driver-audit-2026-12-17.md). SwiftShader is still
# the earlier upstream file (sha256 unchanged).
REL_FW=https://github.com/Stark869/project-dessert-x86/releases/download/firmware-r5
FW=dessert86-firmware-12dfe670-sof2026.09.2-r5.tar.xz;      FW_SHA=afc871fdcab971ef04f40d29bfb386987a773373e96d90e1a309b3a079be7329
# Intel IPU6 camera firmware (not in the firmware tarball above): same pin as tools/fetch_firmware.py and check_camera_payload.sh.
CAM_FW_URL=https://raw.githubusercontent.com/intel/ipu6-camera-bins/30e87664829782811a765b0ca9eea3a878a7ff29/lib/firmware/intel/ipu/ipu6_fw.bin
CAM_FW_SHA=70cbe88d075dc03938a94a897912409c5fdd56dc987b3db2a9a2a867bb2f5f99
# KernelSU's userspace (the kernel part is built into the kernel, see kernel/kernelsu/): the manager app and the daemon.
# The kernel only accepts a manager APK with the official signing certificate, so the release APK is used, not a Play Store copy.
REL_KSU=https://github.com/tiann/KernelSU/releases/download/v3.3.2
KSU_APK=KernelSU_v3.3.2_32767-release.apk;                  KSU_APK_SHA=6ec8cf9be90b88328e9298702b43be42c1d12f8843c34dddf8de6bee38115790
KSUD=ksud-x86_64-linux-android;                             KSUD_SHA=efe250dcf0bd2db4b49dcc376bfed343f1a0116d047a8ec621ee782f5a5651c1
# The Dessert Toolbox app (updater-app/, signed with the project's key, so only the maintainer can build it): without it an install gets no
# updates. A usb/dessert86-updater.apk built here (updater-app/build.sh) is used as it is; a new app version = a new dessert-toolbox-rN release
# and these pins (tools/publish_system_update.sh warns when the app it publishes is not the pinned one).
REL_TOOLBOX=https://github.com/Stark869/project-dessert-x86/releases/download/dessert-toolbox-r4
TOOLBOX_APK=dessert-toolbox-2.2.1-r4.apk;                         TOOLBOX_SHA=915ebbf6d3cbe4e5b814b31606bf92ead83a0cab195ae883c748845928af37dc
# Intel's public IPU6 camera pack (tools/ipu6hal/build_public_pack.sh: Intel's HAL, libraries and tuning from Intel's public repositories,
# redistributable): usb/ipu6pub/ gets its root.tgz and licences, for MIPI cameras on IPU6 laptops other than the 7320
# (installer/bin/ipu6-intel-camera.sh). Optional: without it those cameras stay off.
REL_CAMPACK=https://github.com/Stark869/project-dessert-x86/releases/download/camera-pack-7ccab62-30e8766
CAMPACK=dessert-ipu6-camera-pack-7ccab62-30e8766.tar;           CAMPACK_SHA=25167d73927f877bfa871663fd7f6021f092df9aec5332552ea333a59d4fc97a
# SwiftShader as an Android Vulkan HAL (tools/swiftshader-android/build.sh): hook.sh binds it over Google's Intel Vulkan driver on
# laptops without an Intel GPU (AMD, NVIDIA) or on older Intel laptops (Gen <= 8 Broadwell/Haswell) lacking hardware Vulkan in Google's image.
REL_SWR=https://github.com/linuxkid473/gbos-x86/releases/download/v38
SWR=gbos86-swr-r1.tar.xz;                                  SWR_SHA=7faaa84e3453523ae80d3792983e13d88324e6ce66367a93260e53541147f66a
# RADV (Mesa's AMD Vulkan driver) as an Android Vulkan HAL (tools/radv-android/build.sh, patch_mesa.py at 624f4f0): on AMD laptops hook.sh
# binds it instead of SwiftShader, so the GPU draws (GPU_VULKAN=swiftshader goes back). patched/vulkan.radv.NOTICE.txt: source and licence.
REL_RADV=https://github.com/Stark869/project-dessert-x86/releases/download/radv-r1
RADV=dessert86-radv-r1.tar.xz;                             RADV_SHA=12cc47d4dfa539e02383e51dc2715753b6bf1c7caf3b8a5fffa5eab6cb302393
# hasvk (Mesa's Vulkan driver for 4th/5th gen Intel graphics, Haswell and Broadwell; VK=intel_hasvk tools/radv-android/build.sh): hook.sh binds it
# instead of SwiftShader there, so the GPU draws (GPU_VULKAN=swiftshader goes back). patched/vulkan.hasvk.NOTICE.txt: source, credits, licence.
REL_HASVK=https://github.com/Stark869/project-dessert-x86/releases/download/hasvk-r1
HASVK=dessert86-hasvk-r1.tar.xz;                           HASVK_SHA=a67add474958d08ba22ca88c5f2ef2a9156205d4e5974453f291a87216049983
# The Google build comes from lapis/BUILD (one place to change when moving to a new build: see porting.md)
. lapis/BUILD; GOOGLE=$URL
PARTS="system_a vendor_a product_a system_ext_a system_dlkm_a vendor_dlkm_a"

say() { printf '\n== %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }
# The module tree has to be the one built with usb/out/BOOTX64.EFI: its directory is named after the kernel's release (usb/hwdetect.sh binds
# dessert/modules/lib/modules/$(uname -r)) and a tree from another build is rejected by the kernel (module signature, symbol CRCs).
KREL=$(grep -a -m1 -o '[0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*-dessert-whl+\{0,1\} (' usb/out/BOOTX64.EFI 2>/dev/null | sed 's/ ($//')
have_mods() {
  [ -n "$KREL" ] && {
    [ -f "usb/modules/lib/modules/$KREL/kernel/drivers/iio/accel/hid-sensor-accel-3d.ko" ] || \
    [ -f "usb/modules/lib/modules/${KREL}+/kernel/drivers/iio/accel/hid-sensor-accel-3d.ko" ] || \
    [ -f "usb/modules/lib/modules/${KREL%+}/kernel/drivers/iio/accel/hid-sensor-accel-3d.ko" ]
  }
}
have_swr() { [ -f usb/patched/vulkan.swiftshader.so ]; }
have_radv() { [ -f usb/patched/vulkan.radv.so ] && grep -a -q 'DESSERT_RADV_GFX_QUEUES=2' usb/patched/vulkan.radv.so; }
have_hasvk() { [ -f usb/patched/vulkan.hasvk.so ] && grep -a -q 'DESSERT_HASVK=1' usb/patched/vulkan.hasvk.so; }
have_ksu() { [ -f usb/ksu/manager.apk ] && [ -f usb/ksu/ksud ]; }
have_parts() {
  [ -f build/super.img ] && [ -f build/super.layout ] && return 0
  # sizes against lapis/parts.sha256 (cheap): partitions of another Google build (an older checkout) are extracted again
  for p in $PARTS; do
    [ -s lapis/parts/$p.img ] || return 1
    [ "$(wc -c < lapis/parts/$p.img | tr -d ' ')" = "$(awk -v f="$p.img" '$3 == f { print $2 }' lapis/parts.sha256)" ] || return 1
  done
}
fetch() { # url dest sha  (sha "parts-checked": no file checksum; only for recovery.zip, whose partitions are checked after extraction)
  mkdir -p "$(dirname "$2")"
  case "$3" in parts-checked) ;; *[!0-9a-f]*|'') die "internal: no sha256 for $1";; esac
  # Already on disk and verified (an earlier run, or a hand-run curl after a dropped connection): don't download again.
  if [ "$3" != parts-checked ] && [ -s "$2" ] && [ "$(sha "$2")" = "$3" ]; then
    say "    $2 already here (sha256 ok, not downloaded again)"
    return 0
  fi
  if [ "$3" = parts-checked ] && [ -s "$2" ]; then
    _len=$(curl -sIL --max-time 30 "$1" | tr -d '\r' | awk 'tolower($1) == "content-length:" { l = $2 } END { print l }')
    if [ -n "$_len" ] && [ "$(wc -c < "$2" | tr -d ' ')" = "$_len" ]; then
      say "    $2 already here (complete; its partitions are checked after extraction)"
      return 0
    fi
  fi
  # --http1.1: mobile/hotspot links drop HTTP/2 streams mid-transfer (curl 92, "stream was not closed cleanly").
  # --retry-all-errors: also retry the resets and partial-transfer errors, not just the 5xx family.
  # A failed download keeps the partial file, so re-running resumes instead of starting over.
  curl -fL --http1.1 --retry 8 --retry-all-errors --retry-delay 5 -C - -o "$2" "$1" \
    || die "download failed: $1 (partial $2 kept: run again to resume)"
  [ "$3" = parts-checked ] || [ "$(sha "$2")" = "$3" ] || { rm -f "$2"; die "checksum mismatch for $1 (file deleted, run again)"; }
}

for c in python3 curl tar xz; do command -v $c >/dev/null 2>&1 || die "missing '$c'"; done
if [ ! -x kernel/out/busybox ]; then
  command -v docker >/dev/null 2>&1 || die "missing 'docker' (needed to extract busybox)"
  docker info >/dev/null 2>&1 || die "docker is installed but not running"
fi

NEED=""
have_parts || NEED="$NEED\n  - Google's recovery image: $GOOGLE (7.7 GB, from dl.google.com)"
[ -x kernel/out/busybox ] || NEED="$NEED\n  - busybox-static from Debian via docker (about 1 MB)"
have_mods || NEED="$NEED\n  - $MODS (14 MB, from this project's GitHub release)"
[ -f usb/firmware/intel/vsc/ivsc_fw.bin ] || NEED="$NEED\n  - $FW (88 MB, from this project's GitHub release)"
[ -f usb/firmware/intel/ipu/ipu6_fw.bin ] || NEED="$NEED\n  - Intel IPU6 camera firmware (ipu6_fw.bin, 1 MB, from Intel's ipu6-camera-bins on GitHub)"
have_swr || NEED="$NEED\n  - $SWR (software GPU driver for AMD graphics, 6 MB, from this project's GitHub release)"
have_radv || NEED="$NEED\n  - $RADV (AMD Vulkan driver, RADV, 3 MB, from this project's GitHub release)"
have_hasvk || NEED="$NEED\n  - $HASVK (Vulkan driver for 4th/5th gen Intel graphics, hasvk, 4 MB, from this project's GitHub release)"
have_ksu || NEED="$NEED\n  - $KSU_APK + $KSUD (21 MB, from the KernelSU release on GitHub)"
[ -s usb/ipu6pub/root.tgz ] || NEED="$NEED\n  - $CAMPACK (Intel's public IPU6 camera pack, 30 MB, from this project's GitHub release)"
[ -s usb/dessert86-updater.apk ] || NEED="$NEED\n  - $TOOLBOX_APK (the Dessert Toolbox app, 0.4 MB, from this project's GitHub release)"
if [ -z "$NEED" ]; then say "everything is already downloaded"; else
  printf 'This will download:%b\n' "$NEED"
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

FREE_KB=$(df -k . | awk 'NR==2{print $4}'); [ "$FREE_KB" -gt 36000000 ] || printf '\nWARNING: only %d GB free here; about 35 GB are needed.\n' $((FREE_KB / 1000000))
[ $DRY = 1 ] && { echo "(dry run: nothing changed)"; exit 0; }
if [ -n "$NEED" ] && [ $YES = 0 ]; then printf '\nContinue? [y/N] '; read -r a; case $a in y|Y|yes) ;; *) exit 1;; esac; fi

if ! have_parts; then
  say "1/4 Google's OS image"
  # What is checked is each extracted partition, against lapis/parts.sha256 (tools/pin_parts.sh, made when porting; a build ported
  # from Google's delta OTA has no recovery.zip checksum). lapis/recovery.zip.sha256, when it holds one, is checked as well.
  grep -q "^# Google build $BUILD_ID:" lapis/parts.sha256 2>/dev/null || die "lapis/parts.sha256 is not for Google build $BUILD_ID (tools/pin_parts.sh, porting.md)"
  ZSHA=$(cut -d' ' -f1 lapis/recovery.zip.sha256 2>/dev/null | grep -E '^[0-9a-f]{64}$' || true)
  fetch "$GOOGLE" lapis/recovery.zip "${ZSHA:-parts-checked}"
  rm -rf lapis/parts
  python3 tools/fetch_google_parts.py lapis/recovery.zip lapis/parts $PARTS || die "extracting the partitions from lapis/recovery.zip failed"
  if ! sh tools/pin_parts.sh lapis/parts --check; then
    rm -rf lapis/parts; rm -f lapis/recovery.zip
    die "Google's recovery image does not hold the partitions this version of Project Dessert x86 was made for (lapis/parts.sha256): deleted it; run again, and report it if it happens again"
  fi
  [ "${KEEP_ZIP:-0}" = 1 ] || rm -f lapis/recovery.zip
else say "1/4 Google's OS image: already extracted"; fi

if [ ! -x kernel/out/busybox ]; then say "2/4 busybox"; sh tools/fetch_busybox.sh; else say "2/4 busybox: present"; fi

if ! have_mods; then
  say "3/4 kernel modules and firmware"
  fetch "$REL/$MODS" "build/dl/$MODS" "$MODS_SHA"; rm -rf usb/modules; tar -xJf "build/dl/$MODS" -C usb
  if [ -n "$KREL" ]; then
    if [ -d "usb/modules/lib/modules/${KREL}+" ] && [ ! -d "usb/modules/lib/modules/$KREL" ]; then
      cp -a "usb/modules/lib/modules/${KREL}+" "usb/modules/lib/modules/$KREL" 2>/dev/null || ln -sf "${KREL}+" "usb/modules/lib/modules/$KREL" 2>/dev/null || true
    elif [ -d "usb/modules/lib/modules/${KREL%+}" ] && [ ! -d "usb/modules/lib/modules/$KREL" ]; then
      cp -a "usb/modules/lib/modules/${KREL%+}" "usb/modules/lib/modules/$KREL" 2>/dev/null || ln -sf "${KREL%+}" "usb/modules/lib/modules/$KREL" 2>/dev/null || true
    fi
  fi
  have_mods || die "the module tree in $MODS is not for this kernel (${KREL:-unknown}): usb/modules/lib/modules/ holds $(ls usb/modules/lib/modules 2>/dev/null | tr '\n' ' '). Build it with kernel/build_kernel.sh"
else say "3/4 kernel modules: present"; fi
if [ ! -f usb/firmware/intel/vsc/ivsc_fw.bin ]; then   # r5's newest file: a checkout with r4 gets r5
  fetch "$REL_FW/$FW" "build/dl/$FW" "$FW_SHA"; tar -xJf "build/dl/$FW" -C usb
else say "    firmware: present"; fi
if ! have_swr; then
  # Only AMD laptops need it: a failed download is a warning, not the end of the build (Intel images are complete without it).
  if ( fetch "$REL_SWR/$SWR" "build/dl/$SWR" "$SWR_SHA" ) && tar -xJf "build/dl/$SWR" -C usb; then :
  else printf '\nWARNING: no software GPU driver in this image; it will not render on AMD graphics (Intel laptops are unaffected).\n'; fi
else say "    software GPU driver (SwiftShader): present"; fi
if ! have_radv; then
  # Only AMD laptops need it: a failed download is a warning (they fall back to SwiftShader, the CPU draws).
  if ( fetch "$REL_RADV/$RADV" "build/dl/$RADV" "$RADV_SHA" ) && tar -xJf "build/dl/$RADV" -C usb; then :
  else printf '\nWARNING: no AMD Vulkan driver (RADV) in this image; AMD laptops will draw on the CPU (SwiftShader).\n'; fi
else say "    AMD Vulkan driver (RADV): present"; fi
if ! have_hasvk; then
  # Only 4th/5th gen Intel laptops need it: a failed download is a warning (they fall back to SwiftShader, the CPU draws).
  if ( fetch "$REL_HASVK/$HASVK" "build/dl/$HASVK" "$HASVK_SHA" ) && tar -xJf "build/dl/$HASVK" -C usb; then :
  else printf '\nWARNING: no Vulkan driver for 4th/5th gen Intel graphics (hasvk) in this image; those laptops will draw on the CPU (SwiftShader).\n'; fi
else say "    Vulkan driver for 4th/5th gen Intel (hasvk): present"; fi
if ! have_ksu; then
  # KernelSU's userspace: the manager app (the kernel only accepts the official signature) and the daemon.
  mkdir -p usb/ksu
  fetch "$REL_KSU/$KSU_APK" "usb/ksu/manager.apk" "$KSU_APK_SHA"
  fetch "$REL_KSU/$KSUD" "usb/ksu/ksud" "$KSUD_SHA"
  chmod 755 usb/ksu/ksud
else say "    KernelSU manager + ksud: present"; fi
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
if [ ! -f usb/firmware/intel/ipu/ipu6_fw.bin ]; then
  fetch "$CAM_FW_URL" usb/firmware/intel/ipu/ipu6_fw.bin "$CAM_FW_SHA"
else say "    IPU6 camera firmware: present"; fi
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
  for f in dessert_fp dessert_fp_syna dessert_fp_cros dessert_fp_533c; do
    [ -s "usb/$f" ] || die "usb/$f is missing: restore it with: git checkout -- usb/$f"
  done
  say "Fingerprint HAL: the committed usb/dessert_fp* (no rebuild toolchain here, none needed)"
fi

if [ "$BUILD_TYPE" = "dualboot" ]; then
  [ -n "$TARGET_DISK" ] || die "Target disk required for dualboot. Pass --target /dev/sdX"
  say "4/4 installing Project Dessert x86 in dual-boot mode onto $TARGET_DISK"
  [ $DRY -eq 1 ] && EXTRA_FLAGS="$EXTRA_FLAGS --dry-run"
  [ "$AUTO_TAILOR" = 1 ] && EXTRA_FLAGS="$EXTRA_FLAGS --auto"
  [ "$(uname -s)" = Linux ] || die "--dualboot partitions a disk with Linux tools (sgdisk, lsblk): run it from Linux"
  sudo env DESSERT_IPU6_CAMERA_BRIDGE="$DESSERT_IPU6_CAMERA_BRIDGE" DESSERT_SENSOR_PAYLOAD="$SENSOR_PAYLOAD" sh tools/install_dualboot.sh --target "$TARGET_DISK" --data-size "${DATA_GB:-64}G" $EXTRA_FLAGS
else
  say "4/4 building the image ($BUILD_TYPE)"
  MAKE_FLAGS="--type $BUILD_TYPE --data-size ${DATA_GB:-8}"
  [ "$AUTO_TAILOR" = 1 ] && MAKE_FLAGS="$MAKE_FLAGS --auto"
  DESSERT_IPU6_CAMERA_BRIDGE="$DESSERT_IPU6_CAMERA_BRIDGE" DESSERT_SENSOR_PAYLOAD="$SENSOR_PAYLOAD" sh tools/make_dessert86_image.sh $MAKE_FLAGS
  echo
  echo "Done. Flash the .img in dist/ to a USB stick or target drive (balenaEtcher, Rufus, or dd), then boot it."
fi
