# Installs Project Dessert x86 on the computer's own disk (NVMe, eMMC or SATA), updates what is there, or fetches its logs.
# stage0 sources this instead of starting Android (menu, or MODE=install in dessert.cfg). It never comes back: it ends in a restart or switches
# the computer off. From stage0: G (the dessert folder on the stick), L and N (this start's logs), DEV (the stick's partition), log.
#
# A disk of its own gets four partitions; next to another system only DESSERTSYS and DESSERT_DATA are added, in unused space:
#   DESSERT_EFI    512 MiB  FAT32  the kernel, which has stage0 inside: EFI/BOOT/BOOTX64.EFI
#   DESSERTSYS      12 GiB  FAT32  dessert/, the same files as on the stick
#   DESSERT_META    64 MiB  ext4   Android's /metadata (next to another system: a file on DESSERTSYS)
#   DESSERT_DATA  the rest  ext4   Android's /data
# Rules: no USB stick is ever a target; before anything is erased the disk's serial number has to be typed; and every file is read
# back from the disk and compared.

I=$G/installer
tool() { # partitioning programs, which bring their own C library
  $I/lib/ld-musl-x86_64.so.1 --library-path $I/lib $I/bin/"$@"
}
# fat_off poweroff|reboot: leave the stick's FAT clean first (usb/stick_fat.sh: stop stage0's kmsg copier, sync, remount /dessert read-only;
# without it every power-off from here left the volume dirty). Nothing reaches the stick's logs after this.
fat_off() { [ -f $G/stick_fat.sh ] && . $G/stick_fat.sh && dessert_fat_release "$DEV" /dessert "$L"; "$1" -f; }
# The same read-only FAT check as a normal boot (hook.sh does not run in install mode): logs/boot-N/fat-check.txt, and a stick that is
# dirty only because of an earlier power-off gets its flag cleared, otherwise fat_off's read-only remount cannot make it clean.
[ -f $G/stick_fat.sh ] && . $G/stick_fat.sh && dessert_fat_boot_check "$DEV" /dessert "$L"
TTY=/dev/tty1
SPEECH=0; if [ -f /a11y/active ]; then SPEECH=1; fi     # the screen reader is on: short texts, no drawings
say() { # on the screen and, with the seconds since the start, in install.log
  echo "[$(cut -d. -f1 /proc/uptime)s] $*" >> $L/install.log
  case $SPEECH$1 in 1====*) ;; *) echo "$*" > $TTY ;; esac      # it would read a line of "=" one by one
}
halt_here() {
  say ""; say "$1"
  ask "Press Enter to restart, or switch the computer off now: "
  sync
  fat_off reboot
}
die() { halt_here "INSTALL FAILED: $*  (log: dessert/logs/boot-$N/install.log on the stick)"; }
# The newest BOOTS starts of the installed system. After a hard power-off FAT may know less of a log than its size says: dd fills what
# cannot be read with zeros, where cp would give up.
save_logs() { # ITS_DESSERT_FOLDER [BOOTS]
  mkdir -p $L/nvme-logs
  for b in $(ls "$1/logs" | grep '^boot-[0-9]' | sort -t- -k2n | tail -n ${2:-3}); do
    say "  $b"
    (cd "$1/logs" && find "$b" -type d) | (cd $L/nvme-logs && while read -r _ld; do mkdir -p "$_ld"; done)
    (cd "$1/logs" && find "$b" -type f) | while read -r _lf; do
      cp "$1/logs/$_lf" "$L/nvme-logs/$_lf" 2>/dev/null || dd bs=4k conv=noerror,sync if="$1/logs/$_lf" of="$L/nvme-logs/$_lf" 2>/dev/null
    done
  done
  sync
}
# How far a long copy is. progress LABEL DONE TOTAL (in MB): a bar, or for the screen reader a word at each tenth.
progress() {
  _pp=$(( $2 * 100 / ($3 > 0 ? $3 : 1) )); [ $_pp -le 100 ] || _pp=100
  if [ $SPEECH = 1 ]; then
    [ "$1$((_pp / 10))" = "$_pold" ] || echo "  $1: $((_pp / 10 * 10)) percent" > $TTY
    _pold=$1$((_pp / 10))
  else
    printf '\r  %s: [%-25s] %3d%% (%d of %d MB)' "$1" "$(printf '%*s' $((_pp / 4)) '' | tr ' ' '#')" $_pp $2 $3 > $TTY
  fi
}
follow() { # PID LABEL TOTAL_MB COMMAND: shows progress until PID ends, whose result it returns; COMMAND prints the MB there are so far
  while kill -0 $1 2>/dev/null; do progress "$2" $($4) $3; sleep 1; done
  wait $1 || return 1
  progress "$2" $3 $3; echo > $TTY
  echo "$2: copied" >> $L/install.log
}
# confirm_disk PROMPT [yes]: returns only when the disk's serial number was typed exactly (with "yes": or yes/y). A typo asks again instead
# of restarting: with Secure Boot turned off that restart ends in Windows asking for its BitLocker key (issue 171). An empty line, "no" or
# "cancel" stops with nothing written. dessert_install_confirm= on the kernel command line (QEMU tests only) gets one try.
confirm_disk() {
  CONFIRM=$(grep -o 'dessert_install_confirm=[^ ]*' /proc/cmdline | cut -d= -f2-)
  while :; do
    if [ -n "$CONFIRM" ]; then REPLY=$CONFIRM; say "(serial number from the kernel command line: $REPLY)"
    else
      ask "$1"
    fi
    [ "$REPLY" = "$SERIAL" ] && return 0
    if [ "${2:-}" = yes ]; then case "$REPLY" in [yY]|[yY][eE][sS]) return 0;; esac; fi
    case "$REPLY" in ''|[nN]|[nN][oO]|[cC][aA][nN][cC][eE][lL]) CONFIRM=cancelled;; esac
    [ -z "$CONFIRM" ] || halt_here "Cancelled. Nothing was written to $TD."
    if [ "$(printf '%s' "$REPLY" | tr 'a-z' 'A-Z')" = "$(printf '%s' "$SERIAL" | tr 'a-z' 'A-Z')" ]; then
      say "Almost: capital and small letters must match too."
    elif [ ${#REPLY} -ne ${#SERIAL} ]; then
      say "That does not match: you typed ${#REPLY} characters, the serial number has ${#SERIAL}."
    else
      say "That does not match the serial number."
    fi
    say "Nothing was written. Type it again: $SERIAL"
    say "(press Enter on an empty line to cancel)"
  done
}
ask() { # QUESTION: the answer is in REPLY
  printf %s "$1" > $TTY
  read -r REPLY < $TTY
  echo "$1$REPLY" >> $L/install.log
}
# >>> ask_encryption (tools/test_data_encryption.sh runs this block)
# New installs only (both ways of installing): Android's file encryption on /data (data_encryption.sh, docs/data-encryption.md). Off unless the
# person types ENCRYPT; DATA_FEATURES then makes DESSERT_DATA with ext4's "encrypt" feature, the only switch there is. Update never asks: an
# existing /data can not be turned into an encrypted one. No stable_inodes: resize2fs could not shrink DESSERT_DATA any more (grow_dessertsys).
DATA_FEATURES=verity
ask_encryption() {
  [ -f "$G/data_encryption.sh" ] || return 0
  say ""
  say "Encrypt your apps and files? (beta, optional)"
  say "  With it, someone who takes the disk out can't open your files without your screen lock password."
  say "  - Only as strong as that password: use a long one. A short PIN can be guessed; with no screen lock there is little protection."
  say "  - Forgotten password = files lost. Nobody can recover them."
  say "  - It can only be chosen now. Changing it later means installing again, which erases your apps and files."
  if [ -n "$CONFIRM" ]; then
    REPLY=$(sed -n 's/.*dessert_install_encrypt=\([^ ]*\).*/\1/p' /proc/cmdline); say "(answer taken from the kernel command line: ${REPLY:-none})"   # QEMU tests only
  else
    ask "Type ENCRYPT to turn it on, or press Enter for a normal install: "
  fi
  case "$REPLY" in
    [eE][nN][cC][rR][yY][pP][tT]) DATA_FEATURES=verity,encrypt; say "Encryption: ON. Set a long screen lock password when Android asks.";;
    *) DATA_FEATURES=verity; say "Encryption: off (normal install).";;
  esac
  log "install: data encryption: $DATA_FEATURES"
}
# <<< ask_encryption
# Compared byte by byte: quicker than two checksums with busybox. What is in memory is dropped before (reread), so the disk itself is read.
check() { # OURS COPY
  if cmp -s "$1" "$2"; then echo "ok $2" >> $L/install.log; else die "verify failed: $2"; fi
}
reread() { sync; echo 3 > /proc/sys/vm/drop_caches; }
check_dir() { # NAME of a folder in dessert/
  (cd $G && find "$1" -type f) > /tmp/files
  while read -r _cf <&3; do check "$G/$_cf" "/mnt/nsys/dessert/$_cf"; done 3< /tmp/files
}
# super_check_stick: the stick's super.img against the sha256 its system.manifest lists, before it is copied. A damaged stick (Latitude
# 5300, 2026-11-30: 507 MiB of zeroed blocks inside super.img) passed the size and header checks and the NVMe got the damage. Sets
# SUPER_OK=1 when the hash matched. No manifest, or a manifest listing another size (stale, e.g. deploy_stick.sh --over-set): logged,
# not checked. Same size but another hash: damage or a stale manifest, so it asks instead of refusing.
SUPER_OK=0
super_check_stick() {
  _sw=$(awk '$1 == "f" && $4 == "super.img" { print $2 " " $3; exit }' $G/system.manifest 2>/dev/null)
  _sz=$(stat -c %s $G/super.img 2>/dev/null || echo 0)
  if [ -z "$_sw" ]; then echo "super.img: not in a system.manifest, checked by size and header only" >> $L/install.log; return 0; fi
  if [ "${_sw#* }" != "$_sz" ]; then
    echo "super.img: system.manifest lists ${_sw#* } bytes, the stick has $_sz (stale manifest), not hash-checked" >> $L/install.log; return 0
  fi
  say "  Checking the stick's system image (sha256, about a minute) ..."
  _sg=$(sha256sum $G/super.img | cut -d' ' -f1)
  if [ "$_sg" = "${_sw% *}" ]; then SUPER_OK=1; echo "ok super.img sha256 $_sg (stick, matches system.manifest)" >> $L/install.log; return 0; fi
  say ""
  say "The stick's system image does not match its system.manifest:"
  say "  sha256 $_sg"
  say "  listed ${_sw% *}"
  say "The stick is probably damaged (write it again), or system.manifest is out of date."
  ask "Type CONTINUE to copy it anyway, anything else cancels: "
  [ "$REPLY" = CONTINUE ] || halt_here "Cancelled. The system image was not copied."
}

# An update need not read the three big items when they are what it copied last time. Its mark for that (dessert/.stamps/ITEM on the disk) is a
# checksum of names, sizes and times of the item's files on the stick, written after the copy was compared. Another file on the stick has
# another time, so a real change is never missed. UPDATE_FULL=1 in dessert.cfg: compare and copy everything.
STAMPED="super.img firmware modules"
stamp_of() { # ITEM
  _st=$(cd $G && find "$1" -type f -exec stat -c '%Y %s %n' {} + 2>/dev/null | sort -k3)
  [ -n "$_st" ] && echo "$_st" | sha256sum | cut -c1-64
}
# Stamps are only trusted while the installed set is the one they were saved for (.stamps/set = sha256 of its system.manifest, written
# by sysupdate.sh stamp-set): a system update made without the stick changes system.manifest (and deletes .stamps), so a stale stamp can
# never pair the stick's scripts with the update's super.img. super.img is never skipped when a file tied to its Google build differs
# (M1_PAIR_CHANGED, from sysupdate.sh menu1-check).
stamp_same() {
  [ -z "$UPDATE_FULL" ] && [ "${M1_STAMPS_TRUSTED:-0}" = 1 ] || return 1
  [ "$1" = super.img ] && [ "${M1_PAIR_CHANGED:-1}" != 0 ] && return 1
  [ -f /mnt/nsys/dessert/.stamps/$1 ] && _s=$(stamp_of $1) && [ "$(cat /mnt/nsys/dessert/.stamps/$1)" = "$_s" ]
}
stamp_save() { mkdir -p /mnt/nsys/dessert/.stamps; _s=$(stamp_of $1) && echo "$_s" > /mnt/nsys/dessert/.stamps/$1; }
# The system set (usb/sysupdate.sh, docs/system-update.md): after a copy, the installed system.manifest is the stick's only when it matches
# the stick's files; an update's leftovers (state, backups, kernel copy) are dropped; then the stamps are tied to that set.
m1_finish() {
  [ -f $G/sysupdate.sh ] && sh $G/sysupdate.sh menu1-finish $G /mnt/nsys/dessert >> $L/install.log 2>&1
  for _si in $STAMPED; do stamp_save $_si || say "  (no mark for $_si could be written: the next update compares all of it)"; done
  [ -f $G/sysupdate.sh ] && sh $G/sysupdate.sh stamp-set /mnt/nsys/dessert >> $L/install.log 2>&1
  return 0
}

# Write the installed system's dessert.cfg from the stick's: it boots normally. [DIR] = the installed dessert folder (tests).
# The laptop's own settings are replaced. When they differ, the previous file is kept as dessert.cfg.before-update: the Updater app
# (Settings > Experimental > Boot options) offers to set its options back (sysupdate.sh cfg-restore). A second Update with the same stick
# keeps that copy, because the laptop's file then equals the new one.
write_installed_cfg() {
  _wd=${1:-/mnt/nsys/dessert}
  { sed '/^MODE=/d; /^ACTION=/d' $G/dessert.cfg; echo MODE=boot; } > "$_wd/dessert.cfg.part"
  if [ -f "$_wd/dessert.cfg" ] && ! cmp -s "$_wd/dessert.cfg.part" "$_wd/dessert.cfg"; then
    cp "$_wd/dessert.cfg" "$_wd/dessert.cfg.before-update" && say "  dessert.cfg: the laptop's boot options were kept (Dessert Toolbox > Settings > Experimental can restore them)" \
      || say "  could not save the previous dessert.cfg"
  fi
  mv -f "$_wd/dessert.cfg.part" "$_wd/dessert.cfg"
}

# The kernel's messages would write into our text.
dmesg -n 1; echo 1 1 1 1 > /proc/sys/kernel/printk
chvt 1 2>/dev/null
printf '\033[2J\033[H' > $TTY
say "=============================================================="
say " Project Dessert x86 installer"
say "=============================================================="

# --- partitions ---
ESP_TYPE=C12A7328-F81F-11D2-BA4B-00A0C93EC93B     # "EFI system partition" in a GPT
parts_of() { ls /sys/block/$1 | grep "^$1p\{0,1\}[0-9]"; }      # DISK (sda, nvme0n1): the names of its partitions
esp_of() { tool sfdisk -d /dev/$1 2>/dev/null | grep -i "type=$ESP_TYPE" | head -n 1 | cut -d' ' -f1; }
# /dev/PARTITION [TYPE, UUID]. The stick's blkid (busybox) knows no options: it always prints DEVICE: LABEL="..." UUID="..." TYPE="...".
label_of() { tool blkid $1 2>/dev/null | sed -n "s/.* ${2:-LABEL}=\"\([^\"]*\)\".*/\1/p"; }

# --- the stick: the kernel and all files have to be there before anything is written ---
STICKDISK=$(readlink -f /sys/class/block/${DEV##*/}/..); STICKDISK=${STICKDISK##*/}
# Only the stick's own partitions: a label lookup over every disk found the laptop's DESSERT_EFI on a stick without a GPT (MBR), and an Update
# then copied the laptop's own kernel back instead of the stick's (QEMU, 2026-12-20). GPT type first, then the MBR type ef, then the FAT
# label EFI or DESSERT_EFI on the stick, then its first partition.
EFIPART=$(esp_of $STICKDISK)
[ -b "$EFIPART" ] || EFIPART=$(tool sfdisk -d /dev/$STICKDISK 2>/dev/null | awk 'tolower($0) ~ /type= *ef($|[ ,])/ {print $1; exit}')
if [ ! -b "$EFIPART" ]; then
  for _sp in $(ls /sys/class/block/$STICKDISK | grep "^${STICKDISK}p\?[0-9][0-9]*$"); do
    case "$(label_of /dev/$_sp)" in EFI|DESSERT_EFI) EFIPART=/dev/$_sp; break;; esac
  done
fi
[ -b "$EFIPART" ] || EFIPART=/dev/$(parts_of $STICKDISK | head -n 1)
echo "stick EFI partition: $EFIPART (stick $STICKDISK)" >> $L/install.log
mkdir -p /mnt/stickefi
mount -t vfat -o ro $EFIPART /mnt/stickefi 2>/dev/null || die "the stick's EFI partition ($EFIPART) cannot be read"
KERNEL=""
# A stick made with the Secure Boot chain (docs/secure-boot.md) boots shim as EFI/BOOT/BOOTX64.EFI and the kernel is grubx64.efi next to it.
for k in /mnt/stickefi/EFI/dessert/BOOTX64.EFI /mnt/stickefi/EFI/dessert86/grubx64.efi /mnt/stickefi/EFI/dessert86/BOOTX64.EFI \
         /mnt/stickefi/EFI/BOOT/grubx64.efi /mnt/stickefi/EFI/BOOT/BOOTX64.EFI /dessert/EFI/BOOT/BOOTX64.EFI $G/../EFI/BOOT/BOOTX64.EFI; do
  [ -f "$k" ] || continue
  [ -f "$G/secureboot/shimx64.efi" ] && cmp -s "$k" "$G/secureboot/shimx64.efi" && continue   # shim, not the kernel
  KERNEL="$k" && break
done
[ -f "$KERNEL" ] || die "no kernel (EFI/BOOT/BOOTX64.EFI) on the stick's EFI partition"
cp "$KERNEL" /tmp/kernel.efi || die "the stick's kernel cannot be read"
KERNEL=/tmp/kernel.efi
umount /mnt/stickefi
FILES="super.img super.layout hook.sh stick_fat.sh optimize.sh aidiag.sh native_zygote.sh early_patch.sh sensor_vendor_overlay.sh sensor_trial_diag.sh lockscreen_diag.sh device_name.sh smartspace_rebind.sh tablet_mode.sh hwdetect.sh sensordiag.sh sleepdiag.sh mask_vendor_modules.sh apex_patch.sh crossystem bootdisk.img libkm_compat.so libnb.so berberis_vdso.so system_ext_manifest.xml soft_gk sysupdate.sh sysupdate.pub report.pub apps_install.sh phonehub_fix.sh phonehub-tool.jar ror_clear.sh display_refresh.sh wifi_resume.sh rotation_tile.sh oem_apps.sh appslab_gfx.sh libdessert_noccs.so system_flags.sh camera_debug.sh gfxdiag.sh dock_login.sh gamebar_prep.sh selinux_enforce.sh selinux_enforce.cil"
[ -f "$G/dessert_fp" ] && FILES="$FILES dessert_fp"
[ -f "$G/dessert_fp_syna" ] && FILES="$FILES dessert_fp_syna"
[ -f "$G/dessert_fp_533c" ] && FILES="$FILES dessert_fp_533c"
[ -f "$G/dessert_fp_cros" ] && FILES="$FILES dessert_fp_cros"
[ -f "$G/dessert_fp_cv3" ] && FILES="$FILES dessert_fp_cv3"
# Our temperature service (thermal/), a program that is built and not in git.
[ ! -f $G/dessert_thermal_hal ] || FILES="$FILES dessert_thermal_hal"
# The Dessert Toolbox app (updater-app/, docs/system-update.md): optional, installed by hook.sh at boot when present.
[ -f "$G/dessert86-updater.apk" ] && FILES="$FILES dessert86-updater.apk"
# The tagged dessert.cfg the Updater app's boot options read (deploy_stick.sh / make_dessert86_image.sh put it on the stick; sets carry it).
[ -f "$G/dessert.cfg.default" ] && FILES="$FILES dessert.cfg.default"
# The /data checkpoint while an update is tried (hook.sh, DATA_CHECKPOINT; its tool is installer/bin/dessert-bowrestore).
[ -f "$G/data_checkpoint.sh" ] && FILES="$FILES data_checkpoint.sh"
# Android's file encryption on /data for installs made with it (hook.sh sources it; without it such an install cannot open its files).
[ -f "$G/data_encryption.sh" ] && FILES="$FILES data_encryption.sh"
# Google's OTA key (tools/google_ota_key.sh): sysupdate.sh google-proof checks Google's update payloads against it.
[ -f "$G/google-ota.pub" ] && FILES="$FILES google-ota.pub"
# What sysupdate.sh port-check expects of a Google build (anchors of hook.sh and friends).
[ -f "$G/port_anchors.txt" ] && FILES="$FILES port_anchors.txt"
# The user's own Berberis (hook.sh dessert_berberis_stage, docs/arm-translation.md): optional, never shipped by the project.
[ -f "$G/berberis17.tar.gz" ] && FILES="$FILES berberis17.tar.gz"
DIRS="firmware patched audio installer kmod modules surface ksu"
# Optional, used at boot when present: sensors/, camera/ (calibration extracted from the Windows tuning files,
# stick only, never in git: read by installer/bin/ipu6-camera-bridge.sh), thermal/ (hook.sh's Latitude 7320
# thermal config), display/ (hook.sh's Latitude 7320 adaptive-brightness overlay and panel curve). Without camera/
# and thermal/ an installed system silently booted without them. ipu6hal/ (Latitude 7320 images: Intel's IPU6 HAL for
# CAMERA_INTEL_HAL, read by installer/bin/ipu6-camera-bridge.sh): never part of a system update, so the install is its only way there.
for d in sensors camera thermal display apps ipu6hal ipu6pub modem device; do [ ! -d "$G/$d" ] || DIRS="$DIRS $d"; done
for f in $FILES; do [ -f "$G/$f" ] || die "the stick has no dessert/$f"; done
for d in $DIRS; do [ -d "$G/$d" ] || die "the stick has no folder dessert/$d"; done
tool sfdisk -v > /dev/null 2>&1 || die "the partitioning programs (dessert/installer) do not run"

# Secure Boot (docs/secure-boot.md). dessert/secureboot/ on the stick holds Fedora's Microsoft-signed shim (shimx64.efi), its MokManager
# (mmx64.efi) and the project's certificate (DESSERT_MOK.cer). When the firmware has Secure Boot on, the kernel's EFI folder gets the shim
# chain: BOOTX64.EFI = shim, grubx64.efi = this kernel (signed with the Dessert MOK; shim starts it), mmx64.efi, DESSERT_MOK.cer. The boot
# entries keep pointing at BOOTX64.EFI. With Secure Boot off the kernel stays BOOTX64.EFI as before. SECURE_BOOT=1 in dessert.cfg always
# installs the chain, SECURE_BOOT=0 never. The enrolled key lives in the firmware (MokList), so an install never has to enrol it again.
SBDIR=$G/secureboot
sb_firmware_on() {
  [ -d /sys/firmware/efi ] || return 1
  grep -q efivarfs /proc/mounts 2>/dev/null || { mkdir -p /sys/firmware/efi/efivars; modprobe -q efivarfs 2>/dev/null; mount -t efivarfs efivarfs /sys/firmware/efi/efivars 2>/dev/null; }
  _sbv=/sys/firmware/efi/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c
  if [ -f $_sbv ]; then [ "$(od -An -tu1 -j4 -N1 $_sbv 2>/dev/null | tr -d ' ')" = 1 ]; return; fi
  dmesg 2>/dev/null | grep -q "Secure boot enabled"
}
SB_CHAIN=0
case "${SECURE_BOOT:-auto}" in 1) SB_CHAIN=1;; 0) ;; *) sb_firmware_on && SB_CHAIN=1;; esac
if [ $SB_CHAIN = 1 ]; then
  [ -f $SBDIR/shimx64.efi ] && [ -f $SBDIR/mmx64.efi ] && [ -f $SBDIR/DESSERT_MOK.cer ] \
    || die "Secure Boot is on, but dessert/secureboot/ on the stick has no shim (shimx64.efi, mmx64.efi, DESSERT_MOK.cer)"
  echo "secure boot: on (SECURE_BOOT=${SECURE_BOOT:-auto}): the shim chain is installed" >> $L/install.log
fi
# efi_chain DIR: does the installed EFI folder /mnt/nefi/DIR already hold the shim chain? (the same test as sysupdate.sh su_kfile)
efi_chain() { [ -f /mnt/nefi/$1/grubx64.efi ] || [ -f /mnt/nefi/$1/mmx64.efi ]; }
# efi_put_boot DIR CHAIN: this kernel (and with CHAIN=1 the shim chain) into /mnt/nefi/DIR; only changed files are written.
efi_put_boot() {
  _ed=/mnt/nefi/$1; mkdir -p $_ed
  if [ "$2" = 1 ]; then
    if ! cmp -s $KERNEL $_ed/grubx64.efi; then
      # a plain install's kernel is BOOTX64.EFI: removed first, Windows' 100 MB EFI partition has no room for two kernels
      cmp -s $SBDIR/shimx64.efi $_ed/BOOTX64.EFI || rm -f $_ed/BOOTX64.EFI
      rm -f $_ed/grubx64.efi $_ed/grubx64.NEW $_ed/BOOTX64.NEW
      say "  kernel ($1/grubx64.efi, started by shim)"; cp $KERNEL $_ed/grubx64.efi || die "copy kernel failed"
    fi
    for _sf in shimx64.efi:BOOTX64.EFI mmx64.efi:mmx64.efi DESSERT_MOK.cer:DESSERT_MOK.cer; do
      cmp -s $SBDIR/${_sf%%:*} $_ed/${_sf#*:} || { say "  ${_sf#*:} (Secure Boot)"; cp $SBDIR/${_sf%%:*} $_ed/${_sf#*:} || die "copy ${_sf#*:} failed"; }
    done
  else
    # no shim files may stay next to a plain kernel: sysupdate.sh would take grubx64.efi for the kernel
    rm -f $_ed/grubx64.efi $_ed/grubx64.NEW $_ed/mmx64.efi
    cmp -s $KERNEL $_ed/BOOTX64.EFI || { say "  kernel ($1/BOOTX64.EFI)"; cp $KERNEL $_ed/BOOTX64.EFI || die "copy kernel failed"; }
  fi
}
efi_check_boot() { # DIR CHAIN
  if [ "$2" = 1 ]; then
    check $KERNEL /mnt/nefi/$1/grubx64.efi; check $SBDIR/shimx64.efi /mnt/nefi/$1/BOOTX64.EFI; check $SBDIR/mmx64.efi /mnt/nefi/$1/mmx64.efi
  else check $KERNEL /mnt/nefi/$1/BOOTX64.EFI; fi
}

# --- what is installed already ---
# The EFI partition that goes with a DESSERTSYS: the one on the same disk. By its label only when that disk has none, for the stick has one
# called "EFI" as well; the update looks into it before it writes anything.
internal_efi() { # /dev/PARTITION
  [ -b "$1" ] || return 0
  _id=$(gp_disk $1); _ie=$(esp_of ${_id##*/})
  for _il in DESSERT_EFI EFI SYSTEM ESP SYSTEM_DRV; do [ -n "$_ie" ] || _ie=$(findfs LABEL=$_il 2>/dev/null); done
  echo "$_ie"
}
# For Windows, next to our kernel: the boot menu (rEFInd) and the .bat files that set it up or restart into Dessert.
put_windows_tools() {
  _we=/mnt/nefi/EFI/dessert86
  rm -f $_we/Add-Dessert-to-Windows-BootMenu.bat $_we/dessert86ldr.efi       # earlier ones
  for _wt in Setup-Boot-Menu.bat Restart-to-Dessert86.bat Install-rEFInd-Theme.bat; do
    [ ! -f "$G/$_wt" ] || cmp -s "$G/$_wt" "$_we/$_wt" || cp "$G/$_wt" $_we/ || say "  ($_wt could not be copied)"
  done
  [ ! -d "$G/refind" ] || cp -r "$G/refind" $_we/ || say "  (refind could not be copied)"
}
# >>> grow_dessertsys (tools/test_grow_dessertsys.sh runs this block on loop devices)
# Installs made before 2026-12-05 have an 8 GiB DESSERTSYS. The Updater app needs a new Google build's super.img (~3.6 GiB) next to the
# current one, which 8 GiB cannot hold, so Update (menu 1) offers to move DESSERTSYS to a new 12 GiB partition: DESSERT_DATA's ext4 gives
# 12 GiB from its end (resize2fs; apps and data stay, nothing is moved to a new place on the disk), the new partition is made in that
# space (label DESSERTNEW while it fills), every file is copied and compared, then the labels swap (old: DESSERTOLD, new: DESSERTSYS) and the
# old partition is removed (its 8 GiB become unallocated; on a dual-boot laptop Windows Disk Management can add them to C:).
# GROW_DESSERTSYS=0 in dessert.cfg never asks. A power cut at any step is finished by grow_resume at the next stick start.
GROW_PART=25165824   # 12 GiB in 512-byte sectors
gp_sys() { cat /sys/class/block/$(basename $1)/$2 2>/dev/null; }
gp_disk() { echo /dev/$(basename "$(readlink -f /sys/class/block/$(basename $1)/..)"); }
gp_find() { tool sfdisk -d $1 2>/dev/null | grep -E "start= *$2," | cut -d' ' -f1; }   # partition node starting at sector $2
# partx -u updates the partitions the kernel knows, -a adds new ones (blockdev --rereadpt fails while the disk's EFI is mounted).
# stage0's /dev is a tmpfs filled by mdev, which never fixes a node whose minor number changed when the kernel re-read the table
# (sfdisk does that when nothing on the disk is mounted): drop this disk's partition nodes and let mdev make them again.
gp_rescan() {
  tool partx -u $1 >/dev/null 2>&1; tool partx -a $1 >/dev/null 2>&1; sleep 2
  case $1 in *[0-9]) rm -f ${1}p[0-9]*;; *) rm -f ${1}[0-9]*;; esac
  mdev -s 2>/dev/null
}
gp_delete() { # partition node: remove it from the GPT (its contents stay on the disk, unallocated)
  _gd=$(gp_disk $1); _gn=$(gp_sys $1 partition)
  [ -n "$_gn" ] && tool sfdisk --force --no-reread --delete $_gd $_gn >> $L/install.log 2>&1 && tool partx -d --nr $_gn $_gd >/dev/null 2>&1
  gp_rescan $_gd
}
grow_resume() {
  _o=$(findfs LABEL=DESSERTOLD 2>/dev/null); _n=$(findfs LABEL=DESSERTNEW 2>/dev/null); _s=$(findfs LABEL=DESSERTSYS 2>/dev/null)
  [ -n "$_o$_n" ] || return 0
  if [ -z "$_s" ] && [ -n "$_n" ] && [ -n "$_o" ]; then
    # DESSERTNEW was complete and checked before the old one became DESSERTOLD
    say "Finishing the DESSERTSYS move an earlier Update started ..."
    tool fatlabel $_n DESSERTSYS >> $L/install.log 2>&1 || die "could not label $_n DESSERTSYS"
    _s=$_n; _n=
  fi
  [ -n "$_s" ] && [ -n "$_o" ] && { gp_delete $_o; log "grow: removed the old DESSERTSYS ($_o)"; }
  [ -z "$_s" ] && [ -n "$_o" ] && [ -z "$_n" ] && { tool fatlabel $_o DESSERTSYS >> $L/install.log 2>&1; log "grow: DESSERTOLD relabelled DESSERTSYS (no new copy)"; }
  return 0
}
# $1 = DESSERTSYS node (mounted rw at /mnt/nsys by the caller). Sets NSYS to the new partition when it grew; always leaves /mnt/nsys mounted rw.
grow_dessertsys() {
  _ss=$(gp_sys $1 size); [ -n "$_ss" ] || return 0
  [ $_ss -lt $(( GROW_PART - 2097152 )) ] || return 0          # already about 12 GiB
  _gib=$(( _ss / 2097152 ))
  [ "${GROW_DESSERTSYS:-1}" = 0 ] && { say "  DESSERTSYS is $_gib GiB (GROW_DESSERTSYS=0: not grown)"; return 0; }
  _d=$(gp_disk $1); _data=$(findfs LABEL=DESSERT_DATA 2>/dev/null)
  [ -n "$_data" ] && [ "$(gp_disk $_data)" = "$_d" ] || { say "  DESSERTSYS is $_gib GiB; no DESSERT_DATA on the same disk to take room from: not grown"; return 0; }
  _dn=$(gp_sys $_data partition); _ds=$(gp_sys $_data start); _dz=$(gp_sys $_data size)
  # room already made by an Update that lost power: a 12 GiB partition named DESSERTSYS that is not $1, or free space right after DESSERT_DATA
  _new=$(tool sfdisk -d $_d 2>/dev/null | grep 'name="DESSERTSYS"' | grep -E "size= *$GROW_PART," | cut -d' ' -f1 | grep -vx "$1" | head -n 1)
  _next=$(tool sfdisk -d $_d 2>/dev/null | sed -n 's/.*start= *\([0-9]*\),.*/\1/p' | awk -v e=$(( _ds + _dz )) '$1 >= e' | sort -n | head -n 1)
  [ -n "$_next" ] || _next=$(( $(cat /sys/block/$(basename $_d)/size) - 2048 ))
  _gap=$(( _next - _ds - _dz ))
  say ""
  say "This laptop's Dessert system partition (DESSERTSYS) is $_gib GiB. Dessert Toolbox needs 12 GiB to install new Google builds."
  say "The stick can grow it now: Android's data partition gives 12 GiB from its end (apps, accounts and settings stay), a new"
  say "12 GiB DESSERTSYS is made there and every file is copied and checked. About 5 to 15 minutes. Keep the charger plugged in."
  for _ps in ${GROW_PSU:-/sys/class/power_supply}/*; do
    [ "$(cat $_ps/type 2>/dev/null)" = Battery ] && [ "$(cat $_ps/status 2>/dev/null)" = Discharging ] && { say "  The laptop runs on battery: not grown now (plug in the charger and run Update again)."; return 0; }
  done
  _c=$(sed -n 's/.*dessert_grow_confirm=\([^ ]*\).*/\1/p' /proc/cmdline)   # QEMU / loop-device tests only
  if [ -n "$_c" ]; then REPLY=$_c; say "(answer taken from the kernel command line: $REPLY)"; else ask "Type GROW to grow it (anything else: update without growing): "; fi
  [ "$REPLY" = GROW ] || { say "  not grown"; return 0; }
  umount /mnt/nsys || die "cannot unmount DESSERTSYS"
  if [ -z "$_new" ] && [ $_gap -lt $GROW_PART ]; then
    say "  checking DESSERT_DATA (e2fsck) ..."
    tool e2fsck -fp $_data >> $L/install.log 2>&1; [ $? -lt 4 ] || { mount -t vfat -o noatime $1 /mnt/nsys; say "  DESSERT_DATA has errors e2fsck cannot fix by itself: not grown"; return 0; }
    _bs=$(tool blkid -p -o export $_data 2>/dev/null | sed -n 's/^BLOCK_SIZE=//p'); [ -n "$_bs" ] || _bs=4096
    _min=$(tool resize2fs -P $_data 2>/dev/null | sed -n 's/.*minimum size of the filesystem: *//p')
    _nz=$(( (_dz - GROW_PART) / 2048 * 2048 ))
    if [ -z "$_min" ] || [ $(( _min * _bs / 512 + 8388608 )) -gt $_nz ]; then
      mount -t vfat -o noatime $1 /mnt/nsys; say "  DESSERT_DATA needs 16 GiB free (12 GiB for DESSERTSYS + 4 GiB to spare): not grown"; return 0
    fi
    say "  shrinking DESSERT_DATA by 12 GiB (resize2fs: do not turn the laptop off) ..."
    tool resize2fs $_data $(( _nz / 2 ))K >> $L/install.log 2>&1 || die "resize2fs failed (install.log); DESSERTSYS is unchanged, run e2fsck on DESSERT_DATA before using it"
    tool e2fsck -fn $_data >> $L/install.log 2>&1 || die "DESSERT_DATA fails e2fsck after resize2fs (install.log)"
    echo ", $_nz" | tool sfdisk --force --no-reread -N $_dn $_d >> $L/install.log 2>&1 || die "sfdisk could not shrink the DESSERT_DATA partition (its ext4 already fits: run Update again)"
    gp_rescan $_d
    _dz=$_nz
  fi
  if [ -z "$_new" ]; then
    _ns=$(( (_ds + _dz + 2047) / 2048 * 2048 ))
    echo "start=$_ns, size=$GROW_PART, type=EBD0A0A2-B9E5-4433-87C0-68B6B72699C7, name=\"DESSERTSYS\"" \
      | tool sfdisk --force --no-reread --append $_d >> $L/install.log 2>&1 || die "sfdisk could not add the new DESSERTSYS partition (install.log)"
    gp_rescan $_d
    _new=$(gp_find $_d $_ns)
  fi
  for _i in 1 2 3 4 5; do [ -n "$_new" ] && [ -b "$_new" ] && break; gp_rescan $_d; _new=$(gp_find $_d $_ns); done
  [ -n "$_new" ] && [ -b "$_new" ] || die "the new DESSERTSYS partition did not appear"
  _at=$(tool sfdisk --part-attrs $_d $(gp_sys $1 partition) 2>/dev/null)
  [ -n "$_at" ] && tool sfdisk --part-attrs $_d $(gp_sys $_new partition) "$_at" >> $L/install.log 2>&1 && gp_rescan $_d
  say "  copying DESSERTSYS to the new 12 GiB partition ($_new) ..."
  tool mkfs.fat -F 32 -n DESSERTNEW $_new >> $L/install.log 2>&1 || die "mkfs.fat $_new failed"
  mkdir -p /mnt/gsys
  mount -t vfat -o ro $1 /mnt/nsys || die "mount DESSERTSYS failed"
  mount -t vfat -o noatime $_new /mnt/gsys || die "mount the new DESSERTSYS failed"
  cp -a /mnt/nsys/. /mnt/gsys/ >> $L/install.log 2>&1 || log "grow: cp reported errors (checked below)"
  # every file must match, except unreadable old logs (FAT damage); this stick already saved the last 3 boots' logs
  (cd /mnt/nsys && find . -type f) | while read -r _f; do
    cmp -s "/mnt/nsys/$_f" "/mnt/gsys/$_f" && continue
    case "$_f" in ./dessert/logs/*) echo "grow: log not copied: $_f" >> $L/install.log;; *) echo "grow: differs: $_f" >> $L/install.log; exit 1;; esac
  done || die "the copy on the new partition differs (install.log); the old DESSERTSYS is unchanged and still in use"
  sync; umount /mnt/gsys /mnt/nsys
  tool fatlabel $1 DESSERTOLD >> $L/install.log 2>&1 || die "could not relabel the old DESSERTSYS"
  tool fatlabel $_new DESSERTSYS >> $L/install.log 2>&1 || die "could not label the new DESSERTSYS (run Update again: it finishes the switch)"
  gp_delete $1
  NSYS=$_new
  mount -t vfat -o noatime $NSYS /mnt/nsys || die "mount the new DESSERTSYS failed"
  say "  DESSERTSYS is now 12 GiB ($NSYS). The old $_gib GiB are unallocated space."
  log "grow: DESSERTSYS moved to $NSYS (12 GiB); DESSERT_DATA $_data now $(( _dz / 2048 )) MiB"
}
# <<< grow_dessertsys
grow_resume
NSYS=$(findfs LABEL=DESSERTSYS 2>/dev/null)
NEFI=$(internal_efi $NSYS)
NDATA=$(findfs LABEL=DESSERT_DATA 2>/dev/null)
if [ -n "$NSYS" ] && [ -n "$NDATA" ] && [ -z "$ACTION" ]; then
  say "Project Dessert x86 is already installed on this computer."
  say "  1) Update it. Apps, accounts and settings stay; its logs are copied to this stick"
  say "  2) Install it again: ERASES the disk"
  say "  3) Only copy its logs to this stick; the disk stays as it is"
  say "  anything else: cancel"
  ask "choice> "
  case $REPLY in 1) ACTION=update ;; 2) ACTION=install ;; 3) ACTION=logs ;; *) halt_here "Cancelled. Nothing was written." ;; esac
fi
finished() { # WORD_FOR_THE_LOG TEXT
  umount /mnt/nefi /mnt/nsys 2>/dev/null
  say ""; say "$2 Remove the USB stick and switch the computer on again."
  log "install: $1"; sync
  ask "Press Enter to switch it off. "
  fat_off poweroff
}
mkdir -p /mnt/nsys /mnt/nefi
# Logs only, a matter of seconds. LOG_BOOTS in dessert.cfg: how many starts (3).
if [ "$ACTION" = logs ]; then
  [ -n "$NSYS" ] || die "Project Dessert x86 is not installed here (no DESSERTSYS)"
  mount -t vfat -o ro $NSYS /mnt/nsys || die "DESSERTSYS ($NSYS) cannot be read"
  [ -d /mnt/nsys/dessert/logs ] || die "the installed system has no logs"
  say "Copying the logs of its last ${LOG_BOOTS:-3} starts to the stick (dessert/logs/boot-$N/nvme-logs) ..."
  save_logs /mnt/nsys/dessert ${LOG_BOOTS:-3}
  finished "logs saved" "Logs saved."
fi
# Update: the stick's files and kernel for the installed ones. DESSERT_DATA and DESSERT_META are not touched.
if [ "$ACTION" = update ]; then
  [ -n "$NSYS" ] && [ -n "$NEFI" ] || die "Project Dessert x86 is not installed here (no DESSERTSYS, or no EFI partition)"
  mount -t vfat -o noatime $NSYS /mnt/nsys || die "DESSERTSYS ($NSYS) cannot be opened"
  mount -t vfat $NEFI /mnt/nefi || die "the EFI partition ($NEFI) cannot be opened"
  # Next to another system our kernel is in that system's EFI partition, in the folder EFI/dessert86 (which may be empty: an update that was
  # interrupted there). An EFI partition that has neither that folder nor our label is somebody else's.
  SHARED_EFI=0; [ ! -d /mnt/nefi/EFI/dessert86 ] || SHARED_EFI=1
  [ $SHARED_EFI = 1 ] || [ "$(label_of $NEFI)" = DESSERT_EFI ] || die "$NEFI is not a Project Dessert x86 EFI partition (no EFI/dessert86); nothing was changed"
  say "Copying the installed system's logs to the stick (dessert/logs/boot-$N/nvme-logs) ..."
  save_logs /mnt/nsys/dessert
  # Which system sets: the stick's and the installed one (seq, Google build, commit). Refuse an older Google build over a newer one:
  # Android's /data was upgraded by the newer build and may not start on the older (a Reinstall wipes it).
  M1_STAMPS_TRUSTED=0; M1_PAIR_CHANGED=1
  if [ -f $G/sysupdate.sh ]; then
    sh $G/sysupdate.sh menu1-check $G /mnt/nsys/dessert > /tmp/menu1-check 2>> $L/install.log
    cat /tmp/menu1-check >> $L/install.log
    m1() { sed -n "s/^$1=//p" /tmp/menu1-check | head -n 1; }
    M1_STAMPS_TRUSTED=$(m1 stamps_trusted); M1_PAIR_CHANGED=$(m1 pairing_changed)
    say "  installed: Google build $(m1 nvme_build), $(m1 nvme_set)"
    say "  stick:     Google build $(m1 stick_build), $(m1 stick_set)"
    [ "$(m1 update_pending)" = 1 ] && say "  A system update made without the stick is pending on the laptop; the stick's system replaces it."
    [ "$(m1 inbox)" != 0 ] && say "  Note: an update is waiting in update.inbox on the laptop; it is checked at the next start."
    if [ "$(m1 downgrade)" = 1 ]; then
      say ""
      say "The stick has an OLDER Google build ($(m1 stick_build)) than the laptop ($(m1 nvme_build))."
      say "Android's data was upgraded by the newer build and may not start on the older one. Reinstall (menu 2) is the safe way back."
      ask "Type DOWNGRADE to install the older build anyway, anything else cancels: "
      [ "$REPLY" = DOWNGRADE ] || { umount /mnt/nefi /mnt/nsys 2>/dev/null; halt_here "Cancelled. Nothing was changed."; }
    fi
  fi
  grow_dessertsys $NSYS
  say "Updating the installed system (apps and data are not touched) ..."
  TODO=      # what has to be compared afterwards
  for f in $FILES $DIRS; do
    case " $STAMPED " in *" $f "*) if stamp_same $f; then say "  $f unchanged, skipped"; continue; fi ;; esac
    TODO="$TODO $f"
    if [ -d "$G/$f" ]; then
      say "  $f/"
      rm -rf "/mnt/nsys/dessert/${f:?}"
      cp -r "$G/$f" /mnt/nsys/dessert/ || die "$f/ could not be copied"
    elif ! cmp -s "$G/$f" "/mnt/nsys/dessert/$f"; then
      [ "$f" != super.img ] || super_check_stick
      say "  $f"
      cp "$G/$f" "/mnt/nsys/dessert/$f" || die "$f could not be copied"
    fi
  done
  KDIR=EFI/BOOT; [ $SHARED_EFI = 1 ] && KDIR=EFI/dessert86
  # An install that has the shim chain keeps it (it also boots with Secure Boot off), unless SECURE_BOOT=0.
  UPD_CHAIN=$SB_CHAIN; [ "${SECURE_BOOT:-auto}" != 0 ] && efi_chain $KDIR && UPD_CHAIN=1
  if [ $UPD_CHAIN = 1 ] && [ $SB_CHAIN = 0 ]; then
    [ -f $SBDIR/shimx64.efi ] && [ -f $SBDIR/mmx64.efi ] && [ -f $SBDIR/DESSERT_MOK.cer ] || die "the installed system boots through shim (Secure Boot), but this stick has no dessert/secureboot/"
  fi
  rm -f /mnt/nefi/$KDIR/BOOTX64.NEW /mnt/nefi/$KDIR/grubx64.NEW
  efi_put_boot $KDIR $UPD_CHAIN
  if [ $SHARED_EFI = 1 ]; then put_windows_tools; fi
  write_installed_cfg
  reread
  say "Verifying ..."
  efi_check_boot $KDIR $UPD_CHAIN
  for f in $TODO; do if [ -d "$G/$f" ]; then check_dir $f; else check "$G/$f" "/mnt/nsys/dessert/$f"; fi; done
  m1_finish
  finished "update complete" "Update done."
fi

# --- which disk ---
# The driver for eMMC is a module; those for NVMe and SATA are inside the kernel.
if ! ls /sys/block | grep -q ^mmcblk; then
  [ -f "$G/modules/lib/modules/$(uname -r)/modules.dep" ] && ! mountpoint -q /lib/modules && mount --bind "$G/modules/lib/modules" /lib/modules
  modprobe -q sdhci-pci && log "install: sdhci-pci loaded"
fi
# A disk is SATA when libata owns it: its sysfs path runs through an ataN port. A USB stick, a USB-SATA bridge, a card reader or a
# virtual disk is also an sdX, but its path goes through usb / virtio / ..., so it is never a target.
is_sata() { case "$(readlink -f /sys/block/$1 2>/dev/null)" in */ata[0-9]*/host*) return 0;; esac; return 1; }
# NVMe (nvme0c0n1 is only a second way to nvme0n1), and of the mmcblkN those that are soldered in (type MMC): cards in a reader have type SD.
is_emmc() { [ "$(cat /sys/block/$1/device/type 2>/dev/null)" = MMC ]; }
fast_disks() {
  for n in $(ls /sys/block); do
    case $n in $STICKDISK|*boot[0-9]|*rpmb|nvme*c*) ;; nvme*n*) echo $n ;; mmcblk*) is_emmc $n && echo $n ;; esac
  done
}
sata_disks() {
  for n in $(ls /sys/block); do
    case $n in $STICKDISK) ;; sd*) is_sata $n && echo $n ;; esac
  done
}
# NVMe and eMMC first, then SATA: Enter in the menu takes the first one. INSTALL_DISK=sda in dessert.cfg picks one without the menu.
# The stick is only a candidate when it is itself an internal disk (Dessert started from a partition of the laptop's own disk). A USB stick
# used to be listed too: with no internal disk visible (RAID/RST mode), or not visible YET (the wait below ended at once, the stick was
# always there), it became the target without a question and the dual boot landed on the stick (Discord, 2026-12-24).
stick_is_internal() {
  case "$(readlink -f /sys/block/$STICKDISK 2>/dev/null)" in */usb[0-9]*) return 1;; esac
  case $STICKDISK in
    nvme*) return 0;;
    mmcblk*) is_emmc $STICKDISK ;;
    *) is_sata $STICKDISK;;
  esac
}
internal_disks() {
  _all="$(fast_disks) $(sata_disks)"
  stick_is_internal && _all="$_all $STICKDISK"
  echo $_all
}
# no_internal_disk: say why there is nothing to install to, instead of taking the stick. A PCI storage controller of class RAID (0104) is
# Intel RST/VMD or another RAID mode set in the BIOS.
no_internal_disk() {
  say ""
  say "No internal disk found: this laptop's NVMe, eMMC or SATA disk is not visible. The USB stick is never used as the target."
  if grep -q '^0x0104' /sys/bus/pci/devices/*/class 2>/dev/null; then
    say "The disk controller is in RAID mode (Intel RST/VMD), which can hide the disk. The BIOS setting is usually called"
    say "SATA/NVMe Operation, Storage or VMD; the installer needs AHCI/NVMe."
    say "Do NOT just change it: Windows may stop starting. Look up 'switch to AHCI without reinstalling Windows' first,"
    say "and have your BitLocker recovery key ready."
  else
    say "Check that the BIOS shows the disk and that its storage mode is AHCI/NVMe, not RAID."
  fi
  say "For help, send a photo of this screen and the stick's dessert/logs/boot-$N folder."
  die "no internal NVMe, eMMC or SATA disk found (block devices: $(echo $(ls /sys/block | grep -vE '^(loop|ram|zram|dm-)')))"
}
# They may take some seconds to show up.
_tries=0
while [ -z "$(internal_disks)" ] && [ $_tries -lt 10 ]; do sleep 1; mdev -s; _tries=$((_tries + 1)); done
DISKS=$(internal_disks)
[ -n "$DISKS" ] || no_internal_disk
T=${DISKS%% *}
if [ -n "$INSTALL_DISK" ]; then      # dessert.cfg chooses
  case " $DISKS " in *" $INSTALL_DISK "*) T=$INSTALL_DISK ;; *) die "INSTALL_DISK=$INSTALL_DISK is not one of this computer's disks ($DISKS)" ;; esac
elif [ "$T" != "$DISKS" ]; then
  say ""; say "Available disks for installation:"
  _count=0
  for _d in $DISKS; do
    _count=$((_count + 1))
    say "  $_count) /dev/$_d ($(( $(cat /sys/block/$_d/size) / 1953125 )) GB - $(echo $(cat /sys/block/$_d/device/model /sys/block/$_d/device/name 2>/dev/null | head -n 1)))"
  done
  while :; do
    ask "Choose target disk [1-$_count, default: 1]: "
    _pick=$(echo $DISKS | cut -d' ' -f"$(echo "${REPLY:-1}" | grep -x '[1-9][0-9]*' || echo 99)")
    [ -z "$_pick" ] || break
    say "Please type a number from 1 to $_count."
  done
  T=$_pick
fi
TD=/dev/$T
P=$TD; case $T in *[0-9]) P=${TD}p ;; esac      # its partitions: nvme0n1p1, mmcblk0p1, sda1

# --- its name and serial number ---
about() { echo $(cat /sys/block/$T/device/$1 2>/dev/null | tr -d '\000'); }      # without the spaces around it
MODEL=$(about model); SERIAL=$(about serial)
case $T in
  nvme*) KIND=NVMe ;;
  mmcblk*)
    KIND=eMMC; MODEL="$(about name) (eMMC, manufacturer id $(about manfid))"
    [ -n "$(echo "$SERIAL" | sed 's/^0x//' | tr -d 0)" ] || SERIAL=$(about cid | tr -d ' ') ;;      # some makers leave it at zero
  *)
    KIND=SATA; MODEL="$(about vendor) $MODEL"
    # Page 80h of the drive's own data: four bytes, then the number. Or the last word of what the kernel makes of it ("t10.ATA model number").
    SERIAL=$(echo $(tail -c +5 /sys/block/$T/device/vpd_pg80 2>/dev/null | tr -cd '[:print:]'))
    [ -n "$SERIAL" ] || { SERIAL=$(about wwid); SERIAL=${SERIAL##* }; }
    [ -n "$SERIAL" ] || SERIAL=DISK-$T ;;
esac
SIZE=$(( $(cat /sys/block/$T/size) * 512 )); GB=$((SIZE / 1000000000))
[ -n "$SERIAL" ] || die "the serial number of $T cannot be read"
[ $GB -ge 24 ] || die "$T has only $GB GB; at least 24 GB are needed"

say "=============================================================="
say " Target Disk: $TD ($KIND)"
say "   Model:  $MODEL"
say "   Serial: $SERIAL"
if [ $SPEECH = 1 ]; then say "   Serial, one character at a time: $(echo "$SERIAL" | sed 's/./&, /g')"; fi
say "   Size:   $GB GB"
say "=============================================================="

# --- how: next to what is there, or the whole disk ---
size_text() { if [ $1 -ge 1024 ]; then echo "$(($1 / 1024)) GB"; else echo "$1 MB"; fi; }      # MB
INSTALL_MODE=clean
if [ -n "$(parts_of $T)" ]; then
  say ""; say "Current partitions on $TD:"
  free_mb=$((SIZE / 1048576))
  for p in $(parts_of $T); do
    _mb=$(( $(cat /sys/block/$T/$p/size) / 2048 )); free_mb=$((free_mb - _mb))
    _type=$(label_of /dev/$p TYPE); _name=$(label_of /dev/$p)
    say "  /dev/$p: $(size_text $_mb)${_type:+ [$_type]}${_name:+ \"$_name\"}"
  done
  [ $free_mb -le 0 ] || say "  [Unallocated Free Space]: about $(size_text $free_mb)"
  say "--------------------------------------------------------------"
  say ""
  say "Choose Installation Mode:"
  say "  1) Dual-Boot (recommended): keep what is there, install into the unallocated space"
  say "  2) Full clean install: ERASE THE WHOLE DISK (Windows, Linux, all partitions)"
  say "  3) Do not install: start Project Dessert x86 from the stick to try it"
  say "  anything else: cancel"
  say ""
  # DESSERT_INSTALL_MODE=dualboot|clean in dessert.cfg is an answer to this question only (tests); the serial number is asked for all the same.
  case $DESSERT_INSTALL_MODE in
    dualboot|clean) REPLY=$DESSERT_INSTALL_MODE; say "(mode taken from dessert.cfg: $REPLY)" ;;
    *) ask "choice [1/2/3]> " ;;
  esac
  case $REPLY in
    1|dualboot) INSTALL_MODE=dualboot ;;
    2|clean) ;;
    3) # stage0 takes MODE=live back after one start
      sed -i 's/^MODE=.*/MODE=live/' $G/dessert.cfg
      say "Starting again, from the stick ..."; sync; sleep 2
      fat_off reboot ;;
    *) halt_here "Cancelled. Nothing was written to $TD." ;;
  esac
fi

format() { # fat|ext4 LABEL PARTITION
  if [ $1 = fat ]; then tool mkfs.fat -F 32 -n $2 $3; else
    _fo=; [ $2 != DESSERT_DATA ] || _fo="-m 0 -O $DATA_FEATURES"
    [ -z "$CONFIRM" ] || _fo="$_fo -E nodiscard"       # tests: a virtual disk would grow
    tool mke2fs -q -F -t ext4 -L $2 $_fo $3 && tool e2fsck -fn $3
  fi >> $L/install.log 2>&1 || die "$3 could not be formatted ($2)"
}
SYS_LINE='size=12GiB, type=EBD0A0A2-B9E5-4433-87C0-68B6B72699C7, name="DESSERTSYS", attrs="GUID:63"'      # attribute 63: Windows gives it no letter
LINUX_TYPE=0FC63DAF-8483-4772-8E79-3D69D8477DE4
if [ $INSTALL_MODE = clean ]; then
  [ "$T" != "$STICKDISK" ] || halt_here "$TD is what this installer was started from and cannot be erased. Choose Dual-Boot to install into its unallocated space."
  say ""
  say "EVERYTHING ON THIS DISK WILL BE ERASED (Windows, files, all partitions)."
  say "To continue, type the serial number exactly as shown (${#SERIAL} characters, capital letters matter):"
  say "  $SERIAL"
  say "An empty line cancels."
  confirm_disk "serial> "
  ask_encryption

  # The logs of the installation that goes, if there is one.
  if [ -n "$NSYS" ] && mount -t vfat -o ro $NSYS /mnt/nsys 2>/dev/null; then
    say "Copying the old installation's logs to the stick ..."
    [ ! -d /mnt/nsys/dessert/logs ] || save_logs /mnt/nsys/dessert
    umount /mnt/nsys
  fi

  say ""; say "Erasing and partitioning $TD ..."
  for p in $(parts_of $T); do umount /dev/$p 2>/dev/null; done
  # What other systems left at the start and at the end (the second copy of a GPT is there) must not be found again.
  for _at in 0 $((SIZE / 1048576 - 16)); do dd if=/dev/zero of=$TD bs=1M count=16 seek=$_at conv=fsync 2>/dev/null; done
  tool sfdisk --wipe always --wipe-partitions always $TD >> $L/install.log 2>&1 <<PARTITIONS || die "$TD could not be partitioned"
label: gpt
size=512MiB, type=$ESP_TYPE, name="DESSERT_EFI"
$SYS_LINE
size=64MiB, type=$LINUX_TYPE, name="DESSERT_META"
type=$LINUX_TYPE, name="DESSERT_DATA"
PARTITIONS
  blockdev --rereadpt $TD 2>/dev/null
  _tries=0
  until [ -b ${P}1 ] && [ -b ${P}2 ] && [ -b ${P}3 ] && [ -b ${P}4 ]; do
    [ $_tries -lt 5 ] || die "the new partitions of $TD did not appear"
    sleep 2; mdev -s; _tries=$((_tries + 1))
  done
  tool sfdisk -l $TD >> $L/install.log 2>&1
  say "Formatting ..."
  TARGET_EFI=${P}1 TARGET_SYS=${P}2 TARGET_DATA=${P}4
  format fat DESSERT_EFI $TARGET_EFI; format fat DESSERTSYS $TARGET_SYS; format ext4 DESSERT_META ${P}3; format ext4 DESSERT_DATA $TARGET_DATA
  KDIR=EFI/BOOT
else
  # Next to another system: two partitions in unused space, and our kernel in the EFI partition that is there. First everything that could
  # stand in the way, then the question, then the first write.
  say ""; say "Dual-boot on $TD (existing partitions are kept) ..."
  [ -z "$NSYS$NDATA" ] || die "never a second dual-boot: Project Dessert x86 is here already. Choose Update, which keeps your data, or a full clean install"
  tool sfdisk -d $TD 2>/dev/null | grep -q '^label: gpt' || die "dual-boot needs a disk with a GPT; $TD has none"
  TARGET_EFI=$(esp_of $T)
  [ -b "$TARGET_EFI" ] || for p in $(parts_of $T); do case $(label_of /dev/$p) in EFI|SYSTEM|ESP|SYSTEM_DRV) TARGET_EFI=/dev/$p; break ;; esac; done
  [ -b "$TARGET_EFI" ] || die "no EFI system partition found on $TD"
  mount -t vfat -o ro $TARGET_EFI /mnt/nefi || die "the EFI system partition $TARGET_EFI cannot be read"
  # Windows makes it 100 MB. The kernel of an earlier installation goes before the new one comes, so its space counts as free.
  _free=$(df -k /mnt/nefi | awk 'NR == 2 { print $4 }'); _old=$(du -sk /mnt/nefi/EFI/dessert86 2>/dev/null | cut -f1)
  umount /mnt/nefi
  [ -z "$_old" ] || say "  EFI/dessert86 from an earlier installation ($((_old / 1024)) MB) will be replaced."
  _free=$((_free + ${_old:-0}))
  [ $_free -ge 45000 ] || die "the EFI system partition $TARGET_EFI has only $((_free / 1024)) MB free; the kernel needs 40 MB"
  [ $free_mb -ge 21000 ] || die "only about $((free_mb / 1024)) GB of $TD are unallocated; dual-boot needs 21 GB (12 GB for the system, 8 GB or more for data). Make a partition smaller in Windows or Linux first."

  say "Two partitions will be added in the unallocated space (about $((free_mb / 1024)) GB): DESSERTSYS (12 GiB) and DESSERT_DATA (the rest)."
  say "Nothing that exists is erased or formatted. The kernel goes to $TARGET_EFI, into a folder of its own: EFI/dessert86."
  say "To continue, type the serial number ($SERIAL) or 'yes'. An empty line cancels."
  confirm_disk "confirm> " yes
  ask_encryption

  tool sfdisk --force --no-reread --append $TD >> $L/install.log 2>&1 <<PARTITIONS || die "the two partitions could not be added (see install.log); the existing ones were not changed"
$SYS_LINE
type=$LINUX_TYPE, name="DESSERT_DATA"
PARTITIONS
  # They have no label yet, only a name in the partition table.
  part_named() { tool sfdisk -d $TD 2>/dev/null | grep "name=\"$1\"" | head -n 1 | cut -d' ' -f1; }
  TARGET_SYS=$(part_named DESSERTSYS); TARGET_DATA=$(part_named DESSERT_DATA)
  _tries=0
  until gp_rescan $TD; [ -b "$TARGET_SYS" ] && [ -b "$TARGET_DATA" ]; do
    [ $_tries -lt 10 ] || die "the new partitions did not appear on $TD"
    _tries=$((_tries + 1))
  done
  say "Formatting the new partitions $TARGET_SYS (DESSERTSYS) and $TARGET_DATA (DESSERT_DATA) ..."
  format fat DESSERTSYS $TARGET_SYS; format ext4 DESSERT_DATA $TARGET_DATA
  KDIR=EFI/dessert86
fi

# --- copy ---
mount -t vfat $TARGET_EFI /mnt/nefi || die "the EFI partition ($TARGET_EFI) cannot be opened"
mount -t vfat -o noatime $TARGET_SYS /mnt/nsys || die "DESSERTSYS ($TARGET_SYS) cannot be opened"
NEW=/mnt/nsys/dessert; mkdir -p $NEW/logs
if [ $INSTALL_MODE = dualboot ]; then
  dd if=/dev/zero of=$NEW/metadata.img bs=1M count=64 2>/dev/null
  format ext4 DESSERT_META $NEW/metadata.img
  rm -f /mnt/nefi/$KDIR/BOOTX64.EFI /mnt/nefi/$KDIR/grubx64.efi /mnt/nefi/$KDIR/mmx64.efi
fi
say "Copying the kernel ..."
efi_put_boot $KDIR $SB_CHAIN
[ $INSTALL_MODE = clean ] || put_windows_tools
super_check_stick
say "Copying the system ..."
dd if=$G/super.img of=$NEW/super.img bs=4M conv=fsync 2>/dev/null &
super_mb() { echo $(( $(stat -c %s $NEW/super.img 2>/dev/null || echo 0) / 1048576 )); }
follow $! "System image" $(( $(stat -c %s $G/super.img) / 1048576 )) super_mb || die "super.img could not be copied"
for f in $FILES; do
  [ $f = super.img ] || cp "$G/$f" $NEW/ || die "$f could not be copied"
done
cp /dessert/busybox /mnt/nsys/busybox 2>/dev/null
used_mb() { echo $(( $(df -k /mnt/nsys | awk 'END { print $(NF - 3) }') / 1024 - _before )); }
_before=0; _before=$(used_mb)
(cd $G && for d in $DIRS; do cp -r "$d" $NEW/ || exit 1; done) 2>> $L/install.log &
follow $! "Drivers" $(cd $G && du -sk $DIRS | awk '{ kb += $1 } END { print int(kb / 1024) }') used_mb || die "the drivers could not be copied (install.log)"
write_installed_cfg

say "Verifying (every file is read back) ..."
reread
efi_check_boot $KDIR $SB_CHAIN
for f in $FILES; do check "$G/$f" "$NEW/$f"; done
for d in $DIRS; do check_dir $d; done
m1_finish
say "Every file is right."

# --- boot menus ---
TITLE="Googlebook OS (Project Dessert x86)"
# The firmware's own. Many show new entries only after a restart, and some not at all; the disk's fallback, EFI/BOOT, works without.
if [ -d /sys/firmware/efi ] && [ -f $I/bin/efibootmgr ]; then
  sb_firmware_on      # for efivarfs, which it mounts
  if tool efibootmgr -c -d $TD -p ${TARGET_EFI#$P} -L "$TITLE" -l "\\$(echo $KDIR | tr / '\\')\\BOOTX64.EFI" >> $L/install.log 2>&1; then
    say "Added to the computer's boot menu: $TITLE"
  else
    echo "no entry in the firmware's boot menu (see above)" >> $L/install.log
  fi
fi
# GRUB, if there is a Linux on the disk. Its own list of extra entries is custom.cfg, which most grub.cfg read and nobody overwrites. Where that
# is not so, the entry goes to where the list is made from (40_custom), and into grub.cfg until that is made anew.
grub_add() { # FILE
  [ -f "$1" ] && grep -qF "$TITLE" "$1" && return 1
  cat >> "$1" <<ENTRY

menuentry "$TITLE" --class android --class os {
    insmod part_gpt
    insmod fat
    search --no-floppy --fs-uuid --set=root $(label_of $TARGET_EFI UUID)
    linux /$KDIR/$_gk ibt=off i8042.nopnp androidboot.setupwizard.mode=DISABLED usbcore.autosuspend=-1
}
ENTRY
}
if [ $INSTALL_MODE = dualboot ]; then
  _gk=BOOTX64.EFI; [ $SB_CHAIN = 0 ] || _gk=grubx64.efi      # with Secure Boot the first one is shim, and GRUB starts the kernel itself
  mkdir -p /mnt/linux
  for p in $(parts_of $T); do
    case /dev/$p in $TARGET_SYS|$TARGET_DATA|$TARGET_EFI) continue ;; esac
    case $(label_of /dev/$p TYPE) in ext[234]|btrfs|xfs|f2fs) ;; *) continue ;; esac
    mount -o ro /dev/$p /mnt/linux 2>/dev/null || continue
    for _gd in boot/grub boot/grub2 grub grub2; do
      _gd=/mnt/linux/$_gd; [ -f $_gd/grub.cfg ] || continue
      mount -o remount,rw /mnt/linux || break
      if grep -q 'custom\.cfg' $_gd/grub.cfg; then
        grub_add $_gd/custom.cfg
      else
        [ ! -f /mnt/linux/etc/grub.d/40_custom ] || grub_add /mnt/linux/etc/grub.d/40_custom
        grub_add $_gd/grub.cfg
      fi && say "Added to the boot menu of the Linux on /dev/$p (GRUB): $TITLE"
    done
    umount /mnt/linux
  done
fi
umount /mnt/nefi /mnt/nsys; sync

say ""
say "=============================================================="
if [ $INSTALL_MODE = dualboot ]; then
  say " Project Dessert x86 is successfully installed on $TD alongside the existing system."
  say " To start it, choose '$TITLE' in GRUB or in the computer's boot menu (often F12)."
else
  say " Project Dessert x86 is successfully installed on $TD!"
  say " If something else starts, choose '$TITLE' in the computer's boot menu (often F12, F9 or Esc)."
fi
say "=============================================================="
log "install: complete"; sync
say ""
say "  1) Restart into Project Dessert x86 (by itself after 30 seconds)"
say "  2) Switch the computer off"
while read -r -t 1 _early < $TTY; do :; done      # keys pressed while it was copying are no answer
printf 'choice [1]: ' > $TTY
REPLY=; read -r -t 30 REPLY < $TTY
echo "choice: ${REPLY:-1}" >> $L/install.log
if [ "$REPLY" = 2 ]; then say "Switching off ..."; sleep 1; fat_off poweroff; fi
say "Restarting. Remove the USB stick now ..."; sleep 2
fat_off reboot
