#!/bin/sh
# Installs Project Dessert x86 onto a disk of this Linux computer, into its free space, next to what is there.
# build.sh --dualboot calls it once everything is built; usb/install.sh does the same from the stick.
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
U=$ROOT/usb

usage() {
  cat <<HELP
sudo $0 --target DISK [options]

  --target DISK        for example /dev/sda. It needs free space that belongs to no partition
  --data-size SIZE     for apps and data (64G)
  --sys-size SIZE      for the system (12G: updates need room for a second one)
  --meta-size SIZE     for Android's /metadata (64M)
  --efi-part PART      the EFI partition, if the wrong one is found
  --allow-internal     needed for a disk inside the computer
  --allow-root         needed for the disk this Linux runs from
  --reformat           erase the partitions of an installation that is there
  --auto               take the settings that suit this computer
  --dry-run            only say what would be done
HELP
}
say() { printf '\n== %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

DISK= EFI= SYS_SIZE=12G META_SIZE=64M DATA_SIZE=64G
INSIDE= ROOT_DISK= REFORMAT= HOST= DRY=
while [ $# -gt 0 ]; do
  case $1 in
    --target|--efi-part|--sys-size|--meta-size|--data-size) [ $# -gt 1 ] || die "$1 needs a value";;
  esac
  case $1 in
    --target) DISK=$2; shift;;
    --efi-part) EFI=$2; shift;;
    --sys-size) SYS_SIZE=$2; shift;;
    --meta-size) META_SIZE=$2; shift;;
    --data-size) DATA_SIZE=$2; shift;;
    --allow-internal) INSIDE=1;;
    --allow-root) ROOT_DISK=1;;
    --reformat) REFORMAT=1;;
    -a|--auto|--host) HOST=1;;
    --dry-run) DRY=1;;
    -h|--help) usage; exit 0;;
    *) die "$1 is not an option of this script (--help lists them)";;
  esac
  shift
done
# sgdisk takes a number without a letter as sectors; here it means GiB
with_unit() { case $1 in *[!0-9]*) echo "$1";; *) echo "$1"G;; esac; }
SYS_SIZE=$(with_unit "$SYS_SIZE") META_SIZE=$(with_unit "$META_SIZE") DATA_SIZE=$(with_unit "$DATA_SIZE")

[ -n "$DISK" ] || { usage >&2; exit 1; }
[ -b "$DISK" ] || die "$DISK is not a disk"
[ "$(id -u)" = 0 ] || die "only root can do this: put sudo in front"
_name=${DISK##*/}

# ---- is it a disk the user can have meant?
_root=$(findmnt -no SOURCE / 2>/dev/null || true)
if [ -z "$ROOT_DISK" ]; then
  _on=" $(lsblk -nrso NAME "$_root" 2>/dev/null | tr '\n' ' ' || true)"     # below an encrypted or LVM volume too
  case $_root in "$DISK"*) _on=" $_name ";; esac
  case $_on in *" $_name "*) die "this Linux runs from $DISK. Add --allow-root if its free space is what you want to use";; esac
fi
if [ -z "$INSIDE" ] && [ "$(cat "/sys/block/$_name/removable" 2>/dev/null)" != 1 ]; then
  case $(readlink -f "/sys/block/$_name" 2>/dev/null) in
    */usb[0-9]*) ;;
    *) die "$DISK is inside the computer. Add --allow-internal if you mean it";;
  esac
fi
say "Disk: $DISK"

# ---- what is on it. The partition table is read from the disk itself: lsblk knows labels and types only where udev runs (not in WSL)
case $_name in *[0-9]) PART=${DISK}p;; *) PART=$DISK;; esac
table() { sgdisk -p "$DISK" 2>/dev/null | awk '$1 ~ /^[0-9]+$/ && NF > 6'; }     # number start end size unit code name...
# named NAME [NUMBERS]: the first partition the table has under this name, but none of these numbers
named() {
  table | awk -v name="$1" -v not=" $2 " -v part="$PART" '
    { number = $1; $1 = $2 = $3 = $4 = $5 = $6 = ""; sub(/^ +/, "") }
    $0 == name && !index(not, " " number " ") { print part number; exit }'
}
seen() { lsblk -rn -o "NAME,$1" "$DISK" 2>/dev/null | awk -v want="$2" 'tolower($2) ~ "^(" want ")$" { print "/dev/" $1; exit }'; }
label_on() { blkid -p -s LABEL -o value "$1" 2>/dev/null || true; }

[ -n "$EFI" ] || EFI=$(seen PARTTYPE c12a7328-f81f-11d2-ba4b-00a0c93ec93b)
[ -n "$EFI" ] || EFI=$(table | awk -v part="$PART" '$6 == "EF00" { print part $1; exit }')
[ -n "$EFI" ] || EFI=$(seen LABEL 'efi|esp|system|system_drv|dessert_efi')
[ -n "$EFI" ] && [ -b "$EFI" ] || die "$DISK has no EFI partition that can be recognised. --efi-part PART says which it is"
say "EFI partition: $EFI"

# An earlier installation, or what is left of one that was interrupted before its partitions got a file system
ours() { _p=$(seen LABEL "$(echo "$1" | tr A-Z a-z)"); echo "${_p:-$(named "$1")}"; }
SYS=$(ours DESSERTSYS) META=$(ours DESSERT_META) DATA=$(ours DESSERT_DATA)
HAVE=; [ -z "$SYS" ] || [ -z "$META" ] || [ -z "$DATA" ] || HAVE=1
if [ -n "$HAVE" ]; then say "Found existing Project Dessert x86 partitions: $SYS $META $DATA"; fi

# The kernel starts from the first partition labelled DESSERTSYS that it sees, on any disk. A second one would be a trap
OTHER=
for _p in $(blkid -c /dev/null -t LABEL=DESSERTSYS -o device 2>/dev/null); do
  if [ -z "$HAVE" ] || [ "$(readlink -f "$_p")" != "$(readlink -f "$SYS")" ]; then OTHER="$OTHER $_p"; fi
done
[ -z "$OTHER" ] || die "Another filesystem is already labelled DESSERTSYS:$OTHER. With two of them the computer may start the wrong one, or none.
If it is left from an earlier attempt, delete it (GParted), or give it another name: fatlabel PARTITION OLDSYS. Nothing was written."

# ---- what has to be done, and may it be done?
FORMAT=
if [ -n "$HAVE" ]; then
  for _pair in "$SYS DESSERTSYS" "$META DESSERT_META" "$DATA DESSERT_DATA"; do
    [ -z "$REFORMAT" ] && [ "$(label_on "${_pair% *}")" = "${_pair#* }" ] || FORMAT="$FORMAT ${_pair% *}"
  done
  PLAN="This formats the Project Dessert x86 partition(s)$FORMAT: everything on them is lost. No other partition is changed."
else
  command -v sgdisk >/dev/null || die "sgdisk is not installed (package gdisk or gptfdisk)"
  PLAN="In the free space of $DISK this makes DESSERTSYS ($SYS_SIZE), DESSERT_META ($META_SIZE) and DESSERT_DATA ($DATA_SIZE).
The partitions that are there stay as they are. $EFI gets a folder EFI/dessert86, and GRUB an entry if this computer has it."
fi
if [ -n "$DRY" ]; then
  if [ -z "$HAVE" ] || [ -n "$FORMAT" ]; then echo "$PLAN"; else echo "This copies the system to $SYS again. Nothing is formatted."; fi
  echo "(dry run: nothing was changed)"
  exit 0
fi
if [ -z "$HAVE" ] || [ -n "$FORMAT" ]; then
  say "On $DISK now:"
  lsblk -o NAME,SIZE,FSTYPE,LABEL,PARTTYPENAME "$DISK" 2>/dev/null || true
  printf '\n%s\n' "$PLAN"
  SERIAL=$(lsblk -dno SERIAL "$DISK" 2>/dev/null | tr -d ' ' || true)
  SERIAL=${SERIAL:-$_name}
  printf 'If that is right, type the serial number of the disk (%s): ' "$SERIAL"
  read -r _typed || _typed=
  [ "$_typed" = "$SERIAL" ] || die "Cancelled. Nothing was written to $DISK."
fi

# ---- partitions
if [ -z "$HAVE" ]; then
  say "Making the partitions"
  _before=$(table | awk '{ printf "%s ", $1 }')
  # 0: the next free number, and the next free place
  sgdisk -n "0:0:+$SYS_SIZE" -t 0:0700 -c 0:DESSERTSYS -n "0:0:+$META_SIZE" -t 0:8300 -c 0:DESSERT_META \
    -n "0:0:+$DATA_SIZE" -t 0:8300 -c 0:DESSERT_DATA "$DISK" || die "there is not enough free space in one piece on $DISK"
  partprobe "$DISK" 2>/dev/null || sleep 2
  udevadm settle 2>/dev/null || true
  # They have no label yet, only their name in the table; a left-over partition may have the same
  SYS=$(named DESSERTSYS "$_before") META=$(named DESSERT_META "$_before") DATA=$(named DESSERT_DATA "$_before")
  [ -n "$SYS" ] && [ -n "$META" ] && [ -n "$DATA" ] || die "the new partitions are not in the table of $DISK"
  _tries=0
  until [ -b "$SYS" ] && [ -b "$META" ] && [ -b "$DATA" ]; do
    _tries=$((_tries + 1))
    [ $_tries -lt 6 ] || die "Linux does not see the new partitions $SYS $META $DATA yet. Restart the computer and run this again"
    sleep 1
  done
  FORMAT="$SYS $META $DATA"
  # Attribute 63: Windows gives it no drive letter
  sgdisk -A "${SYS#"$PART"}:set:63" "$DISK" >/dev/null 2>&1 || echo "Windows may show DESSERTSYS as a drive. Leave it alone there."
fi
say "Partitions: DESSERTSYS $SYS, DESSERT_META $META, DESSERT_DATA $DATA"
for _p in $FORMAT; do
  echo "formatting $_p"
  case $_p in
    "$SYS") mkfs.vfat -F 32 -n DESSERTSYS "$_p";;
    "$META") mkfs.ext4 -F -L DESSERT_META "$_p";;
    "$DATA") mkfs.ext4 -F -O verity -L DESSERT_DATA "$_p";;
  esac
done

# ---- files
MNT=$(mktemp -d)
trap 'umount "$MNT" 2>/dev/null || true; rmdir "$MNT" || true' EXIT
trap 'exit 1' INT TERM
mount "$SYS" "$MNT"
G=$MNT/dessert
say "Copying to $SYS"
mkdir -p "$MNT/EFI/BOOT" "$G/logs"
cp "$U/out/BOOTX64.EFI" "$MNT/EFI/BOOT/"
cp "$ROOT/kernel/out/busybox" "$MNT/busybox"
# The same files and folders usb/install.sh copies to an internal disk (tools/test_build_lists.sh keeps them in step).
for f in hook.sh stick_fat.sh optimize.sh aidiag.sh native_zygote.sh early_patch.sh sensor_vendor_overlay.sh sensor_trial_diag.sh lockscreen_diag.sh device_name.sh deep_doze.sh user_defaults.sh smartspace_rebind.sh \
         tablet_mode.sh hwdetect.sh sensordiag.sh sleepdiag.sh mask_vendor_modules.sh install.sh apex_patch.sh dessert.cfg \
         crossystem bootdisk.img libkm_compat.so libnb.so berberis_vdso.so system_ext_manifest.xml soft_gk dessert_fp dessert_fp_syna dessert_fp_533c dessert_fp_cros dessert_fp_cv3 dessert_thermal_hal google-ota.pub port_anchors.txt sysupdate.sh sysupdate.pub report.pub dessert86-updater.apk pc-cast.apk pc-cast-uinput-helper pccast_install.sh apps_install.sh phonehub_fix.sh phonehub-tool.jar ror_clear.sh display_refresh.sh wifi_resume.sh rotation_tile.sh oem_apps.sh data_checkpoint.sh data_encryption.sh appslab_gfx.sh libdessert_noccs.so system_flags.sh camera_debug.sh gfxdiag.sh dock_login.sh gamebar_prep.sh icons.sh icon-tool.jar selinux_enforce.sh selinux_enforce.cil; do
  [ ! -f "$U/$f" ] || cp "$U/$f" "$G/$f"
done
cp "$U/dessert.cfg" "$G/dessert.cfg.default"      # what the Toolbox shows as the normal values, before the changes below
for d in firmware patched audio installer kmod modules surface ksu sensors camera thermal display ipu6hal ipu6pub apps modem device; do
  [ ! -d "$U/$d" ] || { mkdir -p "$G/$d"; cp -R "$U/$d/." "$G/$d/"; }
done
# The Latitude 7320's motion sensors, if build.sh has built that part
if [ -n "${DESSERT_SENSOR_PAYLOAD:-}" ]; then sh "$ROOT/sensors/trogdor/image_payload.sh" stage "$DESSERT_SENSOR_PAYLOAD" "$G"; fi
sh "$ROOT/tools/module_names.sh" "$G/modules"
sh "$ROOT/tools/system_image.sh" "$G" "$U"

sed -i 's/^MODE=.*/MODE=boot/' "$G/dessert.cfg"
if [ "${DESSERT_IPU6_CAMERA_BRIDGE:-0}" = 1 ]; then    # the Latitude 7320's cameras
  sed -i 's/^CAMERA_BRIDGE=.*/CAMERA_BRIDGE=1/' "$G/dessert.cfg"
  grep -qx 'CAMERA_BRIDGE=1' "$G/dessert.cfg" || printf '\nCAMERA_BRIDGE=1\n' >> "$G/dessert.cfg"
fi
if [ -n "$HOST" ]; then
  . "$ROOT/tools/detect_hardware.sh"
  detect_host_hardware
  echo "settings for this computer: $DETECTED_DEVICE_MODEL"
  apply_hardware_config "$G/dessert.cfg"
fi
UUID=$(blkid -s UUID -o value "$SYS" 2>/dev/null || true)
umount "$MNT"

# ---- how to start it: the firmware's menu, and GRUB where there is one
TITLE="Googlebook OS"
mount "$EFI" "$MNT"
mkdir -p "$MNT/EFI/dessert86"
cp "$U/out/BOOTX64.EFI" "$MNT/EFI/dessert86/BOOTX64.EFI"
umount "$MNT"
if [ -d /sys/firmware/efi/efivars ] && command -v efibootmgr >/dev/null; then
  _number=$(echo "$EFI" | sed 's/.*[^0-9]//')
  efibootmgr | grep -q "$TITLE" ||
    efibootmgr --create --disk "$DISK" --part "$_number" --label "$TITLE" --loader '\EFI\dessert86\BOOTX64.EFI' >/dev/null ||
    echo "The firmware did not take an entry for its start menu."
fi
_custom=/etc/grub.d/40_custom
if [ -n "$UUID" ] && [ -f $_custom ] && command -v update-grub >/dev/null && ! grep -q "$TITLE" $_custom; then
  cat >> $_custom <<ENTRY

menuentry "$TITLE (Project Dessert x86)" --class android --class os {
    insmod part_gpt
    insmod fat
    search --no-floppy --fs-uuid --set=root $UUID
    chainloader /EFI/BOOT/BOOTX64.EFI
}
ENTRY
  update-grub || echo "GRUB's menu could not be made again: run update-grub"
fi
sync
say "Done. Restart, and choose $TITLE in GRUB or in the firmware's start menu (often F12)."
