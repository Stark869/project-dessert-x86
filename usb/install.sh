# Project Dessert x86 installer/updater for the laptop's internal disk: NVMe, eMMC or SATA (M.2 SATA / 2.5"). Sourced by stage0 for menu choice 2 (or dessert.cfg
# MODE=install), after the stick is mounted at /dessert ($G=/dessert/dessert, log dir $L, stick partition $DEV) and drivers loaded.
#
# ERASES THE WHOLE TARGET DISK and lays it out as:
#   p1 DESSERT_EFI   512 MiB FAT32, EFI system partition: EFI/BOOT/BOOTX64.EFI (this kernel + stage0)
#   p2 DESSERTSYS     12 GiB FAT32: dessert/ as on the stick (super.img, hook.sh, firmware, ...)
#   p3 DESSERT_META   64 MiB ext4: Android /metadata
#   p4 DESSERT_DATA   rest   ext4: Android /data
# Nothing is written until the disk's serial number is typed (eMMC: the MMC serial, or its CID if that is empty or zero; SATA: the drive's serial). Every copied file is checked with
# sha256 after being read back from the disk. Never returns: powers off or waits on failure.

I=$G/installer
tool() { $I/lib/ld-musl-x86_64.so.1 --library-path $I/lib $I/bin/"$@"; }
# fat_off poweroff|reboot: leave the stick's FAT clean first (usb/stick_fat.sh: stop stage0's kmsg copier, sync, remount /dessert read-only;
# without it every power-off from here left the volume dirty). Nothing reaches the stick's logs after this.
fat_off() { [ -f $G/stick_fat.sh ] && . $G/stick_fat.sh && dessert_fat_release "$DEV" /dessert "$L"; "$1" -f; }
# The same read-only FAT check as a normal boot (hook.sh does not run in install mode): logs/boot-N/fat-check.txt, and a stick that is
# dirty only because of an earlier power-off gets its flag cleared, otherwise fat_off's read-only remount cannot make it clean.
[ -f $G/stick_fat.sh ] && . $G/stick_fat.sh && dessert_fat_boot_check "$DEV" /dessert "$L"
TTY=/dev/tty1
SPEECH=0; [ -f /a11y/active ] && SPEECH=1   # stage0's screen reader (usb/a11y/) is running: keep the text short and speakable
say() {
  # Rulers like "=====" are read out character by character; leave them out when it speaks (they stay in the log).
  case "$*" in ======*) [ $SPEECH = 1 ] || echo "$*" > $TTY;; *) echo "$*" > $TTY;; esac
  _uptime_s=$(cut -d. -f1 /proc/uptime 2>/dev/null || echo 0)
  echo "[${_uptime_s}s] $*" >> $L/install.log
}
halt_here() {
  say ""
  say "$1"
  ask "Press Enter to reboot (or turn off power now): "
  sync
  fat_off reboot
}
# save_logs MOUNTED_DESSERT_DIR [BOOTS]: copy the installed system's last BOOTS (default 3) boot-N log dirs to
# this boot's log dir on the stick (dessert/logs/boot-N/nvme-logs). A file FAT can't read in full (cluster chain
# cut short by a power-off) is copied with dd conv=noerror,sync instead of failing; the tail is then NULs.
save_logs() {
  mkdir -p $L/nvme-logs
  for b in $(ls $1/logs | sort -t- -k2 -n | tail -n ${2:-3}); do
    say "  $b"
    (cd $1/logs && find $b -type d) | while read d; do mkdir -p $L/nvme-logs/$d; done
    (cd $1/logs && find $b -type f) | while read f; do
      cp $1/logs/$f $L/nvme-logs/$f 2>/dev/null || dd if=$1/logs/$f of=$L/nvme-logs/$f bs=4k conv=noerror,sync 2>/dev/null
    done
  done
  sync
}
die() { halt_here "INSTALL FAILED: $*  (log: dessert/logs/boot-$N/install.log on the stick)"; }
# confirm_disk PROMPT [yes]: returns only when the disk's serial number was typed exactly (with "yes": or yes/y). A typo asks again instead
# of restarting: with Secure Boot turned off that restart ends in Windows asking for its BitLocker key (issue 171). An empty line, "no" or
# "cancel" stops with nothing written. dessert_install_confirm= on the kernel command line (QEMU tests only) gets one try.
confirm_disk() {
  CONFIRM=$(sed -n 's/.*dessert_install_confirm=\([^ ]*\).*/\1/p' /proc/cmdline)
  while :; do
    if [ -n "$CONFIRM" ]; then
      REPLY=$CONFIRM; say "(confirmation taken from the kernel command line: $REPLY)"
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
ask() { printf '%s' "$1" > $TTY; read -r REPLY < $TTY; echo "$1$REPLY" >> $L/install.log; }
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
# check SOURCE COPY: byte-for-byte compare (the page cache is dropped before verifying, so this re-reads the copy from the disk). Much
# faster than hashing both files with busybox's software sha256 (that took minutes for the 5 GB system image).
check() { cmp -s "$1" "$2" || die "verify failed: $2"; echo "ok $2" >> $L/install.log; }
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

# Big items (system image, firmware, modules) are skipped on update when nothing about them changed since the last VERIFIED copy.
# A "stamp" is a hash of an item's file names, sizes and modification times on the stick. It is saved on the SSD (dessert/.stamps/) only
# after the copy was verified, so the next update compares two short strings instead of reading ~5.5 GB twice and re-copying ~400 MB.
# Replacing an item on the stick changes its file times, so a stale stamp cannot hide a real change. UPDATE_FULL=1 in dessert.cfg, or a
# missing stamp, forces the full compare, copy and verify.
STAMPED="super.img firmware modules"
stamp_of() { _l=$(find "$G/$1" -type f -exec stat -c '%n %s %Y' {} + 2>/dev/null | sort); [ -n "$_l" ] || return 1; printf '%s\n' "$_l" | sha256sum | cut -d' ' -f1; }
# Stamps are only trusted while the installed set is the one they were saved for (.stamps/set = sha256 of its system.manifest, written
# by sysupdate.sh stamp-set): a system update made without the stick changes system.manifest (and deletes .stamps), so a stale stamp can
# never pair the stick's scripts with the update's super.img. super.img is never skipped when a file tied to its Google build differs
# (M1_PAIR_CHANGED, from sysupdate.sh menu1-check).
stamp_same() {
  [ -z "$UPDATE_FULL" ] && [ "${M1_STAMPS_TRUSTED:-0}" = 1 ] || return 1
  [ "$1" = super.img ] && [ "${M1_PAIR_CHANGED:-1}" != 0 ] && return 1
  [ -f /mnt/nsys/dessert/.stamps/$1 ] && _s=$(stamp_of $1) && [ "$(cat /mnt/nsys/dessert/.stamps/$1)" = "$_s" ]
}
stamp_save() { _s=$(stamp_of $1) && mkdir -p /mnt/nsys/dessert/.stamps && printf '%s\n' "$_s" > /mnt/nsys/dessert/.stamps/$1; }
# The system set (usb/sysupdate.sh, docs/system-update.md): after a copy, the installed system.manifest is the stick's only when it matches
# the stick's files; an update's leftovers (state, backups, kernel copy) are dropped; then the stamps are tied to that set.
m1_finish() {
  [ -f $G/sysupdate.sh ] && sh $G/sysupdate.sh menu1-finish $G /mnt/nsys/dessert >> $L/install.log 2>&1
  for i in $STAMPED; do stamp_save $i || say "  (could not save the update stamp for $i; the next update will do a full compare)"; done
  [ -f $G/sysupdate.sh ] && sh $G/sysupdate.sh stamp-set /mnt/nsys/dessert >> $L/install.log 2>&1
  return 0
}
is_skipped() { case " $SKIP " in *" $1 "*) return 0;; esac; return 1; }

# Write the installed system's dessert.cfg from the stick's: it boots normally. [DIR] = the installed dessert folder (tests).
# The laptop's own settings are replaced. When they differ, the previous file is kept as dessert.cfg.before-update: the Updater app
# (Settings > Experimental > Boot options) offers to set its options back (sysupdate.sh cfg-restore). A second Update with the same stick
# keeps that copy, because the laptop's file then equals the new one.
write_installed_cfg() {
  _wd=${1:-/mnt/nsys/dessert}
  { grep -v -e '^MODE=' -e '^ACTION=' $G/dessert.cfg; echo 'MODE=boot'; } > "$_wd/dessert.cfg.part"
  if [ -f "$_wd/dessert.cfg" ] && ! cmp -s "$_wd/dessert.cfg.part" "$_wd/dessert.cfg"; then
    cp "$_wd/dessert.cfg" "$_wd/dessert.cfg.before-update" && say "  dessert.cfg: the laptop's boot options were kept (Dessert Toolbox > Settings > Experimental can restore them)" \
      || say "  could not save the previous dessert.cfg"
  fi
  mv -f "$_wd/dessert.cfg.part" "$_wd/dessert.cfg"
}

# Suppress kernel console printk mirroring so log messages are not echoed on screen
echo "1 1 1 1" > /proc/sys/kernel/printk 2>/dev/null || true
dmesg -n 1 2>/dev/null || true
chvt 1 2>/dev/null
clear > $TTY 2>/dev/null
say "=============================================================="
say " Project Dessert x86 installer"
say "=============================================================="

# Everything this needs must be on the stick before anything is touched.
STICKDISK=$(basename $(readlink -f /sys/class/block/${DEV##*/}/..))
# Only the stick's own partitions: a label lookup over every disk found the laptop's DESSERT_EFI on a stick without a GPT (MBR), and an Update
# then copied the laptop's own kernel back instead of the stick's (QEMU, 2026-12-20). GPT type first, then the MBR type ef, then the FAT
# label EFI or DESSERT_EFI on the stick, then its first partition.
EFIPART=$(tool sfdisk -d /dev/$STICKDISK 2>/dev/null | awk 'toupper($0) ~ /TYPE=C12A7328-F81F-11D2-BA4B-00A0C93EC93B/ {print $1; exit}')
[ -b "$EFIPART" ] || EFIPART=$(tool sfdisk -d /dev/$STICKDISK 2>/dev/null | awk 'tolower($0) ~ /type= *ef($|[ ,])/ {print $1; exit}')
if [ ! -b "$EFIPART" ]; then
  for _sp in $(ls /sys/class/block/$STICKDISK | grep "^${STICKDISK}p\?[0-9][0-9]*$"); do
    case "$(tool blkid -o value -s LABEL /dev/$_sp 2>/dev/null)" in EFI|DESSERT_EFI) EFIPART=/dev/$_sp; break;; esac
  done
fi
[ -b "$EFIPART" ] || EFIPART=/dev/$(ls /sys/class/block/$STICKDISK | grep -m1 "^${STICKDISK}p\?1$")
echo "stick EFI partition: $EFIPART (stick $STICKDISK)" >> $L/install.log
mkdir -p /mnt/stickefi && mount -t vfat -o ro $EFIPART /mnt/stickefi 2>/dev/null \
  || die "cannot mount the stick's EFI partition ($EFIPART)"
KERNEL=""
# A stick made with the Secure Boot chain (docs/secure-boot.md) boots shim as EFI/BOOT/BOOTX64.EFI and the kernel is grubx64.efi next to it.
for k in /mnt/stickefi/EFI/dessert/BOOTX64.EFI /mnt/stickefi/EFI/dessert86/grubx64.efi /mnt/stickefi/EFI/dessert86/BOOTX64.EFI \
         /mnt/stickefi/EFI/BOOT/grubx64.efi /mnt/stickefi/EFI/BOOT/BOOTX64.EFI /dessert/EFI/BOOT/BOOTX64.EFI $G/../EFI/BOOT/BOOTX64.EFI; do
  [ -f "$k" ] || continue
  [ -f "$G/secureboot/shimx64.efi" ] && cmp -s "$k" "$G/secureboot/shimx64.efi" && continue   # shim, not the kernel
  KERNEL="$k" && break
done
[ -f "$KERNEL" ] || die "missing EFI/BOOT/BOOTX64.EFI on the stick's EFI partition"
# Cache the kernel in RAM and unmount the EFI partition so it does not keep the target disk busy
mkdir -p /tmp && cp "$KERNEL" /tmp/BOOTX64.EFI && KERNEL=/tmp/BOOTX64.EFI
umount /mnt/stickefi 2>/dev/null || true
FILES="super.img super.layout hook.sh stick_fat.sh optimize.sh aidiag.sh native_zygote.sh early_patch.sh sensor_vendor_overlay.sh sensor_trial_diag.sh lockscreen_diag.sh device_name.sh smartspace_rebind.sh tablet_mode.sh hwdetect.sh sensordiag.sh sleepdiag.sh mask_vendor_modules.sh apex_patch.sh crossystem bootdisk.img libkm_compat.so libnb.so berberis_vdso.so system_ext_manifest.xml soft_gk sysupdate.sh sysupdate.pub report.pub apps_install.sh phonehub_fix.sh phonehub-tool.jar ror_clear.sh display_refresh.sh wifi_resume.sh rotation_tile.sh oem_apps.sh appslab_gfx.sh libdessert_noccs.so system_flags.sh camera_debug.sh gfxdiag.sh dock_login.sh gamebar_prep.sh selinux_enforce.sh selinux_enforce.cil"
[ -f "$G/dessert_fp" ] && FILES="$FILES dessert_fp"
[ -f "$G/dessert_fp_syna" ] && FILES="$FILES dessert_fp_syna"
[ -f "$G/dessert_fp_533c" ] && FILES="$FILES dessert_fp_533c"
[ -f "$G/dessert_fp_cros" ] && FILES="$FILES dessert_fp_cros"
[ -f "$G/dessert_fp_cv3" ] && FILES="$FILES dessert_fp_cv3"
# The open thermal HAL (thermal/build.sh, THERMAL_HAL=1 in dessert.cfg): optional, a build product that is not in git.
[ -f "$G/dessert_thermal_hal" ] && FILES="$FILES dessert_thermal_hal"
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
for f in $FILES; do [ -f $G/$f ] || die "missing dessert/$f on the stick"; done
for d in $DIRS; do [ -d $G/$d ] || die "missing dessert/$d/ on the stick"; done
tool sfdisk --version > /dev/null 2>&1 || die "partitioning tools in dessert/installer/ don't run"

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

# ACTION=update in dessert.cfg: don't erase anything. Save the installed system's last 3 boots of logs
# to this boot's log dir on the stick, then bring its dessert/ files and kernel up to the stick's.
# DESSERT_DATA and DESSERT_META (apps, accounts, settings) are not touched.
# The EFI partition of the internal disk that holds $1 (DESSERTSYS). The stick's own EFI partition is also labelled EFI, so a label lookup
# can return the wrong one: take the EFI system partition (GPT type) from the same disk, labels only as a fallback.
internal_efi() {
  [ -b "$1" ] || return 0
  _d=/dev/$(basename "$(readlink -f /sys/class/block/$(basename $1)/..)")
  _e=$(tool sfdisk -d $_d 2>/dev/null | awk 'toupper($0) ~ /TYPE=C12A7328-F81F-11D2-BA4B-00A0C93EC93B/ {print $1; exit}')
  [ -n "$_e" ] || _e=$(findfs LABEL=DESSERT_EFI 2>/dev/null)
  [ -n "$_e" ] || _e=$(findfs LABEL=EFI 2>/dev/null)
  [ -n "$_e" ] || _e=$(findfs LABEL=SYSTEM 2>/dev/null)
  [ -n "$_e" ] || _e=$(findfs LABEL=ESP 2>/dev/null)
  [ -n "$_e" ] || _e=$(findfs LABEL=SYSTEM_DRV 2>/dev/null)
  echo "$_e"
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
if [ -z "$ACTION" ] && [ -n "$NSYS" ] && [ -n "$NDATA" ]; then
  # An install exists: never erase it just because the stick was left in. Ask.
  say "Found an existing Project Dessert x86 install on the internal disk."
  say "  1) Update it: keep apps, accounts and settings; save its logs to this stick"
  say "  2) Reinstall: ERASE the disk and install from scratch"
  say "  3) Only save its logs to this stick (nothing on the disk is changed)"
  say "  anything else: cancel"
  ask "choice> "
  case "$REPLY" in 1) ACTION=update;; 2) ACTION=install;; 3) ACTION=logs;; *) halt_here "Cancelled. Nothing was written.";; esac
fi
# ACTION=logs (menu choice 3, or ACTION=logs in dessert.cfg): read-only on the internal disk, takes seconds.
# LOG_BOOTS in dessert.cfg = how many of the installed system's last boots to copy (default 3).
if [ "$ACTION" = logs ]; then
  [ -n "$NSYS" ] || die "no dessert install on the internal disk (DESSERTSYS not found)"
  mkdir -p /mnt/nsys
  mount -t vfat -o ro $NSYS /mnt/nsys || die "mount DESSERTSYS failed"
  [ -d /mnt/nsys/dessert/logs ] || die "the installed system has no dessert/logs"
  say "Saving the installed system's last ${LOG_BOOTS:-3} boots of logs to the stick (dessert/logs/boot-$N/nvme-logs) ..."
  save_logs /mnt/nsys/dessert ${LOG_BOOTS:-3}
  umount /mnt/nsys; sync
  say ""
  say "Logs saved. Remove the USB stick and turn the laptop back on."
  log "install: logs saved"; sync
  ask "Press Enter to power off. "
  fat_off poweroff
fi
if [ "${ACTION:-install}" = update ]; then
  NSYS=$(findfs LABEL=DESSERTSYS 2>/dev/null)
  NEFI=$(internal_efi $NSYS)
  [ -n "$NSYS" ] && [ -n "$NEFI" ] || die "no dessert install on the internal disk (DESSERTSYS/EFI not found)"
  mkdir -p /mnt/nsys /mnt/nefi
  mount -t vfat -o noatime $NSYS /mnt/nsys || die "mount DESSERTSYS failed"
  mount -t vfat $NEFI /mnt/nefi || die "mount EFI failed"
  # A dual-boot install keeps its kernel in the machine's own EFI partition as EFI/dessert86/BOOTX64.EFI. An EFI partition that is not ours
  # (not labelled DESSERT_EFI) without that file is some other OS's: never write to it.
  # An update that replaced the kernel in place (no room for two on a small ESP) and lost power can leave EFI/dessert86 without it.
  SHARED_EFI=0; [ -f /mnt/nefi/EFI/dessert86/BOOTX64.EFI ] || [ -d /mnt/nefi/EFI/dessert86 ] && SHARED_EFI=1
  [ "$NEFI" = "$(findfs LABEL=DESSERT_EFI 2>/dev/null)" ] || [ $SHARED_EFI = 1 ] || die "$NEFI is not a Project Dessert x86 EFI partition (no EFI/dessert86/BOOTX64.EFI); nothing was changed"
  say "Saving the installed system's logs to the stick (dessert/logs/boot-$N/nvme-logs) ..."
  save_logs /mnt/nsys/dessert 3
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
  say "Updating the installed system (data is not touched) ..."
  SKIP=""
  for f in $FILES; do
    case " $STAMPED " in *" $f "*) if stamp_same $f; then SKIP="$SKIP $f"; say "  $f unchanged, skipped"; continue; fi;; esac
    cmp -s $G/$f /mnt/nsys/dessert/$f && continue
    [ "$f" = super.img ] && super_check_stick
    say "  $f"; cp $G/$f /mnt/nsys/dessert/$f || die "copy $f failed"
  done
  for d in $DIRS; do
    case " $STAMPED " in *" $d "*) if stamp_same $d; then SKIP="$SKIP $d"; say "  $d/ unchanged, skipped"; continue; fi;; esac
    say "  $d/"; rm -rf /mnt/nsys/dessert/$d; (cd "$G" && tar -cf - "$d") | (cd /mnt/nsys/dessert && tar -xf -) || cp -r "$G/$d" /mnt/nsys/dessert/ || die "copy $d/ failed"
  done
  KDIR=EFI/BOOT; [ $SHARED_EFI = 1 ] && KDIR=EFI/dessert86
  # An install that has the shim chain keeps it (it also boots with Secure Boot off), unless SECURE_BOOT=0.
  UPD_CHAIN=$SB_CHAIN; [ "${SECURE_BOOT:-auto}" != 0 ] && efi_chain $KDIR && UPD_CHAIN=1
  if [ $UPD_CHAIN = 1 ] && [ $SB_CHAIN = 0 ]; then
    [ -f $SBDIR/shimx64.efi ] && [ -f $SBDIR/mmx64.efi ] && [ -f $SBDIR/DESSERT_MOK.cer ] || die "the installed system boots through shim (Secure Boot), but this stick has no dessert/secureboot/"
  fi
  rm -f /mnt/nefi/$KDIR/BOOTX64.NEW /mnt/nefi/$KDIR/grubx64.NEW
  efi_put_boot $KDIR $UPD_CHAIN
  if [ $SHARED_EFI = 1 ]; then
    # Windows-side boot menu helpers (Setup-Boot-Menu.bat installs rEFInd from the refind folder next to it).
    for _w in Setup-Boot-Menu.bat Restart-to-Dessert86.bat Install-rEFInd-Theme.bat; do
      [ -f "$G/$_w" ] && ! cmp -s "$G/$_w" /mnt/nefi/EFI/dessert86/$_w && cp "$G/$_w" /mnt/nefi/EFI/dessert86/ 2>/dev/null || true
    done
    rm -f /mnt/nefi/EFI/dessert86/Add-Dessert-to-Windows-BootMenu.bat /mnt/nefi/EFI/dessert86/dessert86ldr.efi
    [ -d "$G/refind" ] && cp -r "$G/refind" /mnt/nefi/EFI/dessert86/ 2>/dev/null || true
  fi
  # Settings such as DENSITY follow the stick; the installed copy always boots normally.
  write_installed_cfg
  sync; echo 3 > /proc/sys/vm/drop_caches
  say "Verifying ..."
  efi_check_boot $KDIR $UPD_CHAIN
  for f in $FILES; do is_skipped $f || check $G/$f /mnt/nsys/dessert/$f; done
  for d in $DIRS; do is_skipped $d && continue; (cd $G && find $d -type f) | while read f; do check $G/$f /mnt/nsys/dessert/$f; done || exit 1; done || die "verify failed"
  m1_finish
  umount /mnt/nefi /mnt/nsys /mnt/stickefi 2>/dev/null || true; sync
  say ""
  say "Update done. Remove the USB stick and turn the laptop back on."
  log "install: update complete"; sync
  ask "Press Enter to power off. "
  fat_off poweroff
fi

# Target: an internal disk, never the stick: an NVMe namespace, eMMC or a SATA disk. eMMC needs its host controller driver (sdhci-pci). The
# kernel's initramfs has it from kernel #33 on; older kernels only have it in the stick's module tree, so bind that tree and load it from there.
# The SATA/AHCI driver and the SCSI disk driver are built into the kernel.
if ! ls /sys/block | grep -q '^mmcblk'; then
  KVER=$(uname -r)
  KMOD="$G/modules/lib/modules/$KVER"
  [ -d "$KMOD" ] || KMOD="$G/modules/lib/modules/${KVER}+"
  [ -d "$KMOD" ] || KMOD="$G/modules/lib/modules/${KVER%+}"
  [ -f "$KMOD/modules.dep" ] && ! mountpoint -q /lib/modules 2>/dev/null && mount --bind "$G/modules/lib/modules" /lib/modules 2>/dev/null
  modprobe -q sdhci-pci 2>/dev/null && log "install: sdhci-pci loaded"
fi
# A disk is SATA when libata owns it: its sysfs path runs through an ataN port. A USB stick, a USB-SATA bridge, a card reader or a
# virtual disk is also an sdX, but its path goes through usb / virtio / ..., so it is never a target.
is_sata() { case "$(readlink -f /sys/block/$1 2>/dev/null)" in */ata[0-9]*/host*) return 0;; esac; return 1; }
# Candidates: nvmeXnY, and mmcblkN whose device type is MMC (eMMC). SD cards and card readers are never targets; the eMMC's own
# mmcblkNbootX / mmcblkNrpmb nodes are not matched. The stick's disk is never a candidate.
fast_disks() {
  for n in $(ls /sys/block | grep -E '^(nvme[0-9]+n[0-9]+|mmcblk[0-9]+)$'); do
    [ "$n" = "$STICKDISK" ] && continue
    case $n in mmcblk*) [ "$(cat /sys/block/$n/device/type 2>/dev/null)" = MMC ] || continue;; esac
    echo $n
  done
}
sata_disks() {
  for n in $(ls /sys/block | grep -E '^sd[a-z]+$'); do
    [ "$n" = "$STICKDISK" ] && continue
    is_sata $n && echo $n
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
    mmcblk*) [ "$(cat /sys/block/$STICKDISK/device/type 2>/dev/null)" = MMC ];;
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
# eMMC and SATA take a moment to enumerate (driver load, link-up, IDENTIFY).
for i in 1 2 3 4 5 6 7 8 9 10; do mdev -s; [ -n "$(internal_disks)" ] && break; sleep 1; done
set -- $(internal_disks)
[ $# -ge 1 ] || no_internal_disk
if [ -n "$INSTALL_DISK" ]; then   # dessert.cfg INSTALL_DISK=mmcblk0 chooses when there is more than one
  case " $(internal_disks) " in *" $INSTALL_DISK "*) set -- $INSTALL_DISK;; *) die "INSTALL_DISK=$INSTALL_DISK is not one of the available disks ($(internal_disks))";; esac
elif [ $# -gt 1 ]; then
  say ""
  say "Available disks for installation:"
  _idx=1
  for _d in $*; do
    _sz=$(( $(cat /sys/block/$_d/size 2>/dev/null || echo 0) * 512 / 1000000000 ))
    _lbl=$(cat /sys/block/$_d/device/model 2>/dev/null || cat /sys/block/$_d/device/name 2>/dev/null || echo "$_d")
    say "  $_idx) /dev/$_d (${_sz} GB - $(echo $_lbl | sed 's/^ *//; s/ *$//'))"
    _idx=$((_idx + 1))
  done
  ask "Choose target disk [1-$#, default: 1]: "
  _sel=${REPLY:-1}
  case "$_sel" in *[!0-9]*) _sel=1;; esac
  if [ "$_sel" -ge 1 ] && [ "$_sel" -le $# ]; then
    set -- $(eval echo \${$_sel})
  else
    set -- $1
  fi
fi
T=$1; TD=/dev/$T
CTRL=/sys/block/$T/device
case $T in
  mmcblk*)
    KIND=eMMC
    MODEL="$(cat $CTRL/name 2>/dev/null | sed 's/ *$//') (eMMC, manufacturer id $(cat $CTRL/manfid 2>/dev/null))"
    SERIAL=$(cat $CTRL/serial 2>/dev/null | sed 's/^ *//; s/ *$//')
    case "$SERIAL" in ''|0|0x0|0x00000000) SERIAL=$(cat $CTRL/cid 2>/dev/null | sed 's/ //g');; esac;;
  sd*)
    KIND=SATA
    case "$(readlink -f /sys/block/$T 2>/dev/null)" in *"/usb"*) KIND=USB;; esac
    MODEL="$(cat $CTRL/vendor 2>/dev/null | sed 's/ *$//') $(cat $CTRL/model 2>/dev/null | sed 's/ *$//')"
    # Try SCSI page 0x80 (SATA), then WWID, then parent USB device serial, then lsblk/udevadm, then disk PTUUID
    SERIAL=$(tail -c +5 $CTRL/vpd_pg80 2>/dev/null | tr -d '\000' | tr -c '[:print:]' ' ' | sed 's/^ *//; s/ *$//')
    if [ -z "$SERIAL" ]; then
      WWID=$(cat $CTRL/wwid 2>/dev/null | sed 's/^ *//; s/ *$//')
      case "$WWID" in
        t10.ATA*)
          _r=$(printf '%s' "${WWID#t10.ATA}" | sed 's/^ *//; s/ *$//')
          SERIAL=$(printf '%s' "$_r" | awk '{print $NF}')
          MODEL="ATA $(printf '%s' "$_r" | sed 's/ *[^ ]*$//')"
          ;;
        *) SERIAL=$WWID;;
      esac
    fi
    # If still empty (USB flash drive or bridge), check parent USB device serial:
    if [ -z "$SERIAL" ]; then
      for _sfile in "$CTRL/../../serial" "$CTRL/../../../serial" "$CTRL/../../../../serial"; do
        if [ -f "$_sfile" ]; then
          SERIAL=$(cat "$_sfile" 2>/dev/null | sed 's/^ *//; s/ *$//')
          [ -n "$SERIAL" ] && break
        fi
      done
    fi
    # If still empty, check disk partition table UUID:
    if [ -z "$SERIAL" ]; then
      SERIAL=$(tool blkid -s PTUUID -o value /dev/$T 2>/dev/null || true)
    fi
    [ -n "$SERIAL" ] || SERIAL=$(cat /sys/block/$T/device/uevent 2>/dev/null | grep -i serial | head -1 | cut -d= -f2)
    [ -n "$SERIAL" ] || SERIAL="DISK-$T"
    ;;
  *)
    KIND=NVMe
    MODEL=$(cat $CTRL/model 2>/dev/null | sed 's/ *$//'); SERIAL=$(cat $CTRL/serial 2>/dev/null | sed 's/^ *//; s/ *$//');;
esac
SIZE=$(( $(cat /sys/block/$T/size) * 512 )); GB=$(( SIZE / 1000000000 ))
[ -n "$SERIAL" ] || die "cannot read the serial number of $T"
[ $GB -ge 24 ] || die "$T is only ${GB} GB; need at least 24 GB"

say "=============================================================="
say " Target Disk: $TD ($KIND)"
say "   Model:  $MODEL"
say "   Serial: $SERIAL"
[ $SPEECH = 1 ] && say "   Serial, one character at a time: $(printf '%s' "$SERIAL" | sed 's/./&, /g')"
say "   Size:   ${GB} GB"
say "=============================================================="

CURRENT_PARTS=$(ls /sys/block/$T | grep "^${T}p\?[0-9]")
INSTALL_MODE=clean
free_mb=0
if [ -n "$CURRENT_PARTS" ]; then
  say ""
  say "Current Partitions on $TD:"
  part_sectors=0
  for p in $CURRENT_PARTS; do
    sz_sec=$(cat /sys/block/$T/$p/size 2>/dev/null || echo 0)
    part_sectors=$(( part_sectors + sz_sec ))
    sz_mb=$(( sz_sec / 2048 ))
    if [ $sz_mb -ge 1024 ]; then
      sz_str="$(( sz_mb / 1024 )) GB"
    else
      sz_str="${sz_mb} MB"
    fi
    info=$(tool blkid /dev/$p 2>/dev/null)
    lbl=$(echo "$info" | sed -n 's/.*LABEL="\([^"]*\)".*/\1/p')
    fst=$(echo "$info" | sed -n 's/.*TYPE="\([^"]*\)".*/\1/p')
    extra=""
    [ -n "$fst" ] && extra="[$fst]"
    [ -n "$lbl" ] && extra="$extra \"$lbl\""
    say "  • /dev/$p : $sz_str $extra"
  done

  # Calculate unallocated free space
  tot_sec=$(cat /sys/block/$T/size 2>/dev/null || echo 0)
  free_sec=$(( tot_sec - part_sectors ))
  if [ $free_sec -gt 0 ]; then
    free_mb=$(( free_sec / 2048 ))
    if [ $free_mb -ge 1024 ]; then
      free_str="$(( free_mb / 1024 )) GB"
    else
      free_str="${free_mb} MB"
    fi
    say ""
    say "  • [Unallocated Free Space]: about $free_str (Ready for Project Dessert x86)"
  fi
  say "--------------------------------------------------------------"
  say ""
  say "Choose Installation Mode:"
  say "  1) Dual-Boot (Recommended): Keep existing OS; install into free space"
  say "  2) Full clean install: ERASE ENTIRE DISK (Windows, Linux, all partitions)"
  say "  3) Start Live Desktop (Test Project Dessert x86 in RAM without saving)"
  say "  anything else: Cancel and exit"
  say ""
  # DESSERT_INSTALL_MODE=dualboot|clean in dessert.cfg answers this question (unattended and QEMU tests); the serial is asked either way.
  case "$DESSERT_INSTALL_MODE" in dualboot|clean) REPLY=$DESSERT_INSTALL_MODE; say "(mode taken from dessert.cfg: $REPLY)";; *) ask "choice [1/2/3]> ";; esac
  case "$REPLY" in
    1|dualboot|dual-boot) INSTALL_MODE=dualboot;;
    2|clean|erase) INSTALL_MODE=clean;;
    3|live)
      say ""
      say "Configuring one-time Live Desktop boot..."
      sed -i 's/^MODE=.*/MODE=live/' $G/dessert.cfg 2>/dev/null || true
      sync
      say "Rebooting into Project Dessert x86 Live Desktop..."
      sleep 2
      fat_off reboot
      ;;
    *) halt_here "Cancelled. Nothing was written to $TD.";;
  esac
fi

if [ "$INSTALL_MODE" = clean ]; then
  if [ "$T" = "$STICKDISK" ]; then
    halt_here "Cannot clean-erase the installer media ($TD). To install Project Dessert x86 onto this drive, choose option 1 (Dual-Boot) to install into free space."
  fi
  say ""
  say "EVERYTHING ON THIS DISK WILL BE ERASED (Windows, files, all partitions)."
  say "To continue, type the serial number exactly as shown (${#SERIAL} characters, capital letters matter):"
  say "  $SERIAL"
  say "An empty line cancels."
  confirm_disk "serial> "
  ask_encryption

  # Keep the old install's recent logs (best effort) before they're erased.
  if [ -n "$NSYS" ] && mkdir -p /mnt/oldsys && mount -t vfat -o ro $NSYS /mnt/oldsys 2>/dev/null; then
    mkdir -p $L/nvme-logs
    for b in $(ls /mnt/oldsys/dessert/logs 2>/dev/null | sort -t- -k2 -n | tail -3); do cp -r /mnt/oldsys/dessert/logs/$b $L/nvme-logs/ 2>/dev/null; done
    say "Saved the old install's logs to dessert/logs/boot-$N/nvme-logs on the stick."
    umount /mnt/oldsys
  fi

  say ""
  say "Erasing and partitioning $TD ..."
  for p in $(ls /sys/block/$T | grep "^${T}p\?[0-9]"); do umount /dev/$p 2>/dev/null; done
  # Clear old signatures at both ends (the backup GPT lives at the end).
  dd if=/dev/zero of=$TD bs=1M count=16 conv=fsync 2>/dev/null
  dd if=/dev/zero of=$TD bs=1M count=16 seek=$(( SIZE / 1048576 - 16 )) conv=fsync 2>/dev/null
  tool sfdisk --wipe always --wipe-partitions always $TD >> $L/install.log 2>&1 <<EOF || die "sfdisk failed"
label: gpt
size=512MiB, type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B, name="DESSERT_EFI"
size=12GiB, type=EBD0A0A2-B9E5-4433-87C0-68B6B72699C7, name="DESSERTSYS", attrs="GUID:63"
size=64MiB, type=0FC63DAF-8483-4772-8E79-3D69D8477DE4, name="DESSERT_META"
type=0FC63DAF-8483-4772-8E79-3D69D8477DE4, name="DESSERT_DATA"
EOF
  blockdev --rereadpt $TD 2>/dev/null; sleep 2; mdev -s
  case $T in *[0-9]) P=${TD}p;; *) P=$TD;; esac   # nvme0n1p1, mmcblk0p1, sda1
  for i in 1 2 3 4; do [ -b $P$i ] || { sleep 2; mdev -s; }; [ -b $P$i ] || die "partition $P$i did not appear"; done
  tool sfdisk -l $TD >> $L/install.log 2>&1

  say "Formatting ..."
  tool mkfs.fat -F 32 -n DESSERT_EFI ${P}1 >> $L/install.log 2>&1 || die "mkfs DESSERT_EFI failed"
  tool mkfs.fat -F 32 -n DESSERTSYS ${P}2 >> $L/install.log 2>&1 || die "mkfs DESSERTSYS failed"
  NODISCARD=; [ -n "$CONFIRM" ] && NODISCARD="-E nodiscard"
  tool mke2fs -F -q -t ext4 $NODISCARD -L DESSERT_META ${P}3 >> $L/install.log 2>&1 || die "mkfs DESSERT_META failed"
  tool mke2fs -F -q -t ext4 $NODISCARD -L DESSERT_DATA -m 0 -O $DATA_FEATURES ${P}4 >> $L/install.log 2>&1 || die "mkfs DESSERT_DATA failed"
  tool e2fsck -fn ${P}3 >> $L/install.log 2>&1 || die "fsck DESSERT_META failed"
  tool e2fsck -fn ${P}4 >> $L/install.log 2>&1 || die "fsck DESSERT_DATA failed"
  TARGET_EFI=${P}1
  TARGET_SYS=${P}2
else
  # Dual-boot: add DESSERTSYS + DESSERT_DATA in the disk's free space and put the kernel in the existing EFI system partition under EFI/dessert86/.
  # Nothing that exists is erased, reformatted or overwritten; everything is checked BEFORE the first write.
  say ""
  say "Dual-boot on $TD (existing partitions are kept) ..."
  [ -z "$(findfs LABEL=DESSERTSYS 2>/dev/null)$(findfs LABEL=DESSERT_DATA 2>/dev/null)" ] \
    || die "a Project Dessert x86 install already exists on this machine: choose Update (keeps your data) or a full clean install, never a second dual-boot"
  tool sfdisk -d $TD 2>/dev/null | grep -q '^label: gpt' || die "dual-boot needs a GPT disk; $TD is not"
  # The EFI system partition: GPT type first (Windows labels it "SYSTEM", "ESP", "EFI" or nothing), the usual labels as a fallback.
  TARGET_EFI=$(tool sfdisk -d $TD 2>/dev/null | awk 'toupper($0) ~ /TYPE=C12A7328-F81F-11D2-BA4B-00A0C93EC93B/ {print $1; exit}')
  [ -n "$TARGET_EFI" ] || TARGET_EFI=$(findfs LABEL=EFI 2>/dev/null)
  [ -n "$TARGET_EFI" ] || TARGET_EFI=$(findfs LABEL=SYSTEM 2>/dev/null)
  [ -n "$TARGET_EFI" ] || TARGET_EFI=$(findfs LABEL=ESP 2>/dev/null)
  [ -n "$TARGET_EFI" ] || TARGET_EFI=$(findfs LABEL=SYSTEM_DRV 2>/dev/null)
  [ -n "$TARGET_EFI" ] && [ -b "$TARGET_EFI" ] || die "no EFI system partition found on $TD"
  mkdir -p /mnt/nefi
  mount -t vfat -o ro $TARGET_EFI /mnt/nefi || die "cannot mount the EFI system partition $TARGET_EFI"
  efi_free_kb=$(df -k /mnt/nefi | awk 'NR==2{print $4}')
  # A previous install's EFI/dessert86 (a removed install leaves it, and Windows' 100 MB ESP cannot hold a second kernel) is
  # overwritten below: its space counts as free. Laptop 2026-12-15: 19 MB free + the old 33 MB kernel.
  efi_old_kb=$(du -sk /mnt/nefi/EFI/dessert86 2>/dev/null | awk '{print $1}'); umount /mnt/nefi
  [ "${efi_old_kb:-0}" -gt 0 ] && say "  EFI/dessert86 from an earlier install ($(( efi_old_kb / 1024 )) MB) will be replaced."
  efi_free_kb=$(( ${efi_free_kb:-0} + ${efi_old_kb:-0} ))
  [ "$efi_free_kb" -ge 45000 ] || die "the EFI system partition $TARGET_EFI has only $(( efi_free_kb / 1024 )) MB free; the kernel needs 40 MB"
  [ $free_mb -ge 21000 ] || die "only about $(( free_mb / 1024 )) GB of unallocated space on $TD; dual-boot needs 21 GB (12 GB system + 8 GB data at least). Shrink a partition in Windows/Linux first."

  say "This will add two partitions in the unallocated space (about $(( free_mb / 1024 )) GB): DESSERTSYS (12 GiB) and DESSERT_DATA (the rest)."
  say "Nothing existing is erased or reformatted. The kernel goes to $TARGET_EFI as EFI/dessert86/BOOTX64.EFI (no other file there is touched)."
  say "To continue, type the serial number ($SERIAL) or 'yes' to proceed. An empty line cancels."
  confirm_disk "confirm> " yes
  ask_encryption

  # attrs GUID:63 on DESSERTSYS = "no drive letter" for a basic data partition: Windows leaves it unmounted, so it never writes
  # System Volume Information to it or offers to repair it (the old lab install hid it by hand; Dessert NVMe boot-1 2026-12-15 had it as D:).
  tool sfdisk --force --no-reread --append $TD >> $L/install.log 2>&1 <<EOF || die "sfdisk failed to add the partitions (see install.log); the disk's existing partitions were not changed"
size=12GiB, type=EBD0A0A2-B9E5-4433-87C0-68B6B72699C7, name="DESSERTSYS", attrs="GUID:63"
type=0FC63DAF-8483-4772-8E79-3D69D8477DE4, name="DESSERT_DATA"
EOF
  tool partx -u $TD 2>/dev/null || partprobe $TD 2>/dev/null || blockdev --rereadpt $TD 2>/dev/null || true
  sleep 2; mdev -s
  for i in 1 2 3 4 5 6 7 8 9 10; do
    # The new partitions have no filesystem yet, so look them up by GPT name.
    PT=$(tool sfdisk -d $TD 2>/dev/null)
    TARGET_SYS=$(echo "$PT" | awk '/name="DESSERTSYS"/ {print $1; exit}'); TARGET_DATA=$(echo "$PT" | awk '/name="DESSERT_DATA"/ {print $1; exit}')
    # Ensure block device nodes exist
    for _tgt in "$TARGET_SYS" "$TARGET_DATA"; do
      [ -n "$_tgt" ] || continue
      _pname="${_tgt##*/}"
      if [ ! -b "$_tgt" ] && [ -f "/sys/block/$T/$_pname/dev" ]; then
        _mm=$(cat "/sys/block/$T/$_pname/dev" 2>/dev/null)
        [ -n "$_mm" ] && mknod "$_tgt" b ${_mm%:*} ${_mm#*:} 2>/dev/null || true
      fi
    done
    [ -b "$TARGET_SYS" ] && [ -b "$TARGET_DATA" ] && break
    tool partx -u $TD 2>/dev/null || partprobe $TD 2>/dev/null || true
    sleep 2; mdev -s
  done
  [ -n "$TARGET_SYS" ] && [ -b "$TARGET_SYS" ] || die "DESSERTSYS partition did not appear on $TD"
  [ -n "$TARGET_DATA" ] && [ -b "$TARGET_DATA" ] || die "DESSERT_DATA partition did not appear on $TD"

  say "Formatting the new partitions DESSERTSYS ($TARGET_SYS) and DESSERT_DATA ($TARGET_DATA) ..."
  tool mkfs.fat -F 32 -n DESSERTSYS $TARGET_SYS >> $L/install.log 2>&1 || die "mkfs DESSERTSYS failed"
  NODISCARD=; [ -n "$CONFIRM" ] && NODISCARD="-E nodiscard"   # QEMU tests only (see the clean install)
  tool mke2fs -F -q -t ext4 $NODISCARD -L DESSERT_DATA -m 0 -O $DATA_FEATURES $TARGET_DATA >> $L/install.log 2>&1 || die "mkfs DESSERT_DATA failed"
  tool e2fsck -fn $TARGET_DATA >> $L/install.log 2>&1 || die "fsck DESSERT_DATA failed"
fi

# Copy, then check every file against the source after dropping the page cache.
mkdir -p /mnt/nefi /mnt/nsys
mount -t vfat $TARGET_EFI /mnt/nefi || die "mount EFI failed"
mount -t vfat -o noatime $TARGET_SYS /mnt/nsys || die "mount DESSERTSYS failed"
mkdir -p /mnt/nsys/dessert/logs
[ "$INSTALL_MODE" = dualboot ] || mkdir -p /mnt/nefi/EFI/BOOT

# If physical DESSERT_META is absent (dualboot), create loopback metadata.img inside DESSERTSYS
if [ -z "$(findfs LABEL=DESSERT_META 2>/dev/null)" ] && [ ! -f /mnt/nsys/dessert/metadata.img ]; then
  say "Creating loopback metadata.img (64 MB ext4) inside DESSERTSYS..."
  dd if=/dev/zero of=/mnt/nsys/dessert/metadata.img bs=1M count=64 2>/dev/null
  tool mke2fs -F -q -t ext4 -L DESSERT_META /mnt/nsys/dessert/metadata.img >> $L/install.log 2>&1
fi

copy_large_file() {
  _src="$1"; _dst="$2"; _label="$3"
  _tot=$(stat -c %s "$_src" 2>/dev/null || echo 0)
  _tot_mb=$(( _tot / 1048576 ))
  [ $_tot_mb -eq 0 ] && _tot_mb=1
  dd if="$_src" of="$_dst" bs=4M conv=fsync 2>/dev/null &
  _pid=$!
  _lastq=
  while kill -0 $_pid 2>/dev/null; do
    _cur=$(stat -c %s "$_dst" 2>/dev/null || echo 0)
    _pct=$(( _cur * 100 / _tot ))
    _cur_mb=$(( _cur / 1048576 ))
    if [ $SPEECH = 1 ]; then   # screen reader: one short line per 10 percent instead of a redrawn bar
      [ "$((_pct / 10))" != "$_lastq" ] && { _lastq=$((_pct / 10)); echo "  $_label: $((_lastq * 10)) percent" > $TTY; }
      sleep 1; continue
    fi
    _bars=$(( _pct / 4 ))
    _spaces=$(( 25 - _bars ))
    _pbar=""
    _i=0; while [ $_i -lt $_bars ]; do _pbar="${_pbar}="; _i=$((_i+1)); done
    [ $_bars -lt 25 ] && _pbar="${_pbar}>" && _spaces=$((_spaces - 1))
    _i=0; while [ $_i -lt $_spaces ]; do _pbar="${_pbar} "; _i=$((_i+1)); done
    printf "\r  %s: [%s] %3d%% (%d/%d MB)" "$_label" "$_pbar" "$_pct" "$_cur_mb" "$_tot_mb" > $TTY
    sleep 1
  done
  wait $_pid || die "copy $_label failed"
  if [ $SPEECH = 1 ]; then echo "  $_label: done" > $TTY
  else printf "\r  %s: [=========================] 100%% (%d/%d MB) - OK\n" "$_label" "$_tot_mb" "$_tot_mb" > $TTY; fi
  echo "$_label: copied successfully" >> $L/install.log
}

say "Copying the kernel ..."
if [ "$INSTALL_MODE" = dualboot ]; then
  mkdir -p /mnt/nefi/EFI/dessert86
  # an earlier install's kernel (and shim chain): its space was counted as free above
  rm -f /mnt/nefi/EFI/dessert86/BOOTX64.EFI /mnt/nefi/EFI/dessert86/grubx64.efi /mnt/nefi/EFI/dessert86/mmx64.efi
  efi_put_boot EFI/dessert86 $SB_CHAIN
  for _w in Setup-Boot-Menu.bat Restart-to-Dessert86.bat Install-rEFInd-Theme.bat; do [ -f "$G/$_w" ] && cp "$G/$_w" /mnt/nefi/EFI/dessert86/ 2>/dev/null || true; done
  [ -d "$G/refind" ] && cp -r "$G/refind" /mnt/nefi/EFI/dessert86/ 2>/dev/null || true
fi
# The fallback path EFI/BOOT/BOOTX64.EFI belongs to the machine's other OS on a shared EFI partition: only a clean install owns it.
if [ "$INSTALL_MODE" = clean ]; then
  efi_put_boot EFI/BOOT $SB_CHAIN
fi

say "Copying system image (super.img) ..."
super_check_stick
copy_large_file "$G/super.img" "/mnt/nsys/dessert/super.img" "System Image"

say "Copying system configuration and scripts ..."
for f in $FILES; do
  [ "$f" = "super.img" ] && continue
  cp $G/$f /mnt/nsys/dessert/$f || die "copy $f failed"
done

say "Copying hardware drivers and firmware ..."
_tot_kb=$(du -sk $G/firmware $G/modules $G/ksu $G/patched $G/installer $G/kmod $G/audio $G/surface 2>/dev/null | awk '{s+=$1} END {print s}')
[ -z "$_tot_kb" ] || [ "$_tot_kb" -le 0 ] && _tot_kb=1
_tot_mb=$(( _tot_kb / 1024 ))
[ $_tot_mb -le 0 ] && _tot_mb=1

_start_used=$(df -k /mnt/nsys 2>/dev/null | awk 'NR>1 {print $3}')
[ -z "$_start_used" ] && _start_used=0

( (cd "$G" && tar -cf - $DIRS) | (cd /mnt/nsys/dessert && tar -xf -) ) &
_pid=$!
_lastq=
while kill -0 $_pid 2>/dev/null; do
  _cur_used=$(df -k /mnt/nsys 2>/dev/null | awk 'NR>1 {print $3}')
  _copied_kb=$(( _cur_used - _start_used ))
  [ $_copied_kb -lt 0 ] && _copied_kb=0
  _cur_mb=$(( _copied_kb / 1024 ))
  [ $_cur_mb -gt $_tot_mb ] && _cur_mb=$_tot_mb
  _pct=$(( _cur_mb * 100 / _tot_mb ))
  if [ $SPEECH = 1 ]; then
    [ "$((_pct / 10))" != "$_lastq" ] && { _lastq=$((_pct / 10)); echo "  Drivers: $((_lastq * 10)) percent" > $TTY; }
    sleep 1; continue
  fi
  _bars=$(( _pct / 4 ))
  _spaces=$(( 25 - _bars ))
  _pbar=""
  _i=0; while [ $_i -lt $_bars ]; do _pbar="${_pbar}="; _i=$((_i+1)); done
  [ $_bars -lt 25 ] && _pbar="${_pbar}>" && _spaces=$((_spaces - 1))
  _i=0; while [ $_i -lt $_spaces ]; do _pbar="${_pbar} "; _i=$((_i+1)); done
  printf "\r  Drivers: [%s] %3d%% (%d/%d MB)" "$_pbar" "$_pct" "$_cur_mb" "$_tot_mb" > $TTY
  sleep 1
done
wait $_pid || {
  say "Fallback to copying directory by directory..."
  for d in $DIRS; do cp -r "$G/$d" /mnt/nsys/dessert/ || die "copy $d/ failed"; done
}
if [ $SPEECH = 1 ]; then echo "  Drivers: done" > $TTY
else printf "\r  Drivers: [=========================] 100%% (%d/%d MB) - OK\n" "$_tot_mb" "$_tot_mb" > $TTY; fi
echo "Drivers: copied successfully" >> $L/install.log

cp /dessert/busybox /mnt/nsys/busybox 2>/dev/null
# The installed system boots normally and can't re-run the installer.
write_installed_cfg
sync; echo 3 > /proc/sys/vm/drop_caches

say "Verifying installation integrity ..."
if [ "$INSTALL_MODE" = dualboot ]; then efi_check_boot EFI/dessert86 $SB_CHAIN; else efi_check_boot EFI/BOOT $SB_CHAIN; fi
for f in $FILES; do
  if [ "$f" = "super.img" ]; then
    _sz_src=$(stat -c %s "$G/super.img" 2>/dev/null || echo 0)
    _sz_dst=$(stat -c %s "/mnt/nsys/dessert/super.img" 2>/dev/null || echo 0)
    [ "$_sz_src" = "$_sz_dst" ] || die "verify failed: super.img size mismatch ($_sz_dst != $_sz_src)"
    cmp -n 33554432 "$G/super.img" "/mnt/nsys/dessert/super.img" || die "verify failed: super.img header"
    # A stick image that matched its manifest is compared in full, so the copy is known to be the listed image too.
    if [ $SUPER_OK = 1 ]; then check "$G/super.img" "/mnt/nsys/dessert/super.img"; else echo "ok super.img" >> $L/install.log; fi
  else
    check $G/$f /mnt/nsys/dessert/$f
  fi
done

for d in $DIRS; do
  _cnt_src=$(find "$G/$d" -type f | wc -l)
  _cnt_dst=$(find "/mnt/nsys/dessert/$d" -type f | wc -l)
  [ "$_cnt_src" = "$_cnt_dst" ] || die "verify failed: $d file count mismatch"
  echo "ok $d ($_cnt_dst files)" >> $L/install.log
done
m1_finish
say "Verification passed!"

# Register Googlebook OS in motherboard UEFI NVRAM if efivarfs is supported
if [ -d /sys/firmware/efi ]; then
  mkdir -p /sys/firmware/efi/efivars 2>/dev/null || true
  modprobe -q efivarfs 2>/dev/null || true
  mount -t efivarfs efivarfs /sys/firmware/efi/efivars 2>/dev/null || true
  if [ -f "$I/bin/efibootmgr" ] && grep -q efivarfs /proc/mounts 2>/dev/null; then
    _efi_disk=$(echo "$TARGET_EFI" | sed -E 's/p?[0-9]+$//')
    _efi_part=$(echo "$TARGET_EFI" | grep -o '[0-9]*$')
    _loader='\EFI\dessert86\BOOTX64.EFI'
    [ "$INSTALL_MODE" = clean ] && _loader='\EFI\BOOT\BOOTX64.EFI'
    say "Registering 'Googlebook OS (Project Dessert x86)' in motherboard UEFI NVRAM..."
    tool efibootmgr -c -d "$_efi_disk" -p "$_efi_part" -L "Googlebook OS (Project Dessert x86)" -l "$_loader" >> $L/install.log 2>&1 || true
  else
    echo "efivarfs not supported by kernel; skipping NVRAM registration (GRUB handles dual boot)" >> $L/install.log 2>/dev/null || true
  fi
fi

# Add dual-boot menuentry to any Linux partition with GRUB found on the target disk
if [ "$INSTALL_MODE" = dualboot ]; then
  _esp_uuid=$(tool blkid $TARGET_EFI 2>/dev/null | sed -n 's/.*UUID="\([^"]*\)".*/\1/p')
  [ -z "$_esp_uuid" ] && _esp_uuid=$(tool blkid -s UUID -o value $TARGET_EFI 2>/dev/null || true)
  if [ -z "$_esp_uuid" ]; then
    for _u in $(ls /dev/disk/by-uuid 2>/dev/null); do
      if [ "$(readlink -f /dev/disk/by-uuid/$_u 2>/dev/null)" = "$TARGET_EFI" ]; then
        _esp_uuid="$_u"; break
      fi
    done
  fi
  for _p in $(ls /sys/block/$T | grep "^${T}p\?[0-9]"); do
    case "/dev/$_p" in "$TARGET_SYS"|"$TARGET_DATA"|"$TARGET_EFI") continue;; esac
    _mroot=$(mktemp -d)
    if mount /dev/$_p "$_mroot" 2>/dev/null || mount -t ext4 /dev/$_p "$_mroot" 2>/dev/null; then
      # With the shim chain BOOTX64.EFI is shim: GRUB starts the kernel (grubx64.efi) itself, checked through shim like its own kernels.
      _gk=BOOTX64.EFI; [ $SB_CHAIN = 1 ] && _gk=grubx64.efi
      _grub_entry="
# Googlebook OS (Project Dessert x86) Persistent
menuentry \"Googlebook OS (Project Dessert x86)\" --class android --class os {
    insmod part_gpt
    insmod fat
    search --no-floppy --fs-uuid --set=root $_esp_uuid
    linux /EFI/dessert86/$_gk ibt=off i8042.nopnp androidboot.setupwizard.mode=DISABLED usbcore.autosuspend=-1
}"
      _added=0
      _custom_sourced=0
      # 1. Prefer custom.cfg if grub.cfg sources it (standard on Ubuntu/Debian via 41_custom)
      # This prevents duplicate entries while keeping the entry persistent across update-grub.
      for _gdir in "$_mroot/boot/grub" "$_mroot/boot/grub2" "$_mroot/grub" "$_mroot/grub2"; do
        if [ -d "$_gdir" ] && [ -f "$_gdir/grub.cfg" ]; then
          if grep -q "custom\.cfg" "$_gdir/grub.cfg" 2>/dev/null; then
            _custom_sourced=1
            if ! grep -q "Googlebook OS (Project Dessert x86)" "$_gdir/custom.cfg" 2>/dev/null; then
              printf "%s\n" "$_grub_entry" >> "$_gdir/custom.cfg"
              _added=1
            fi
          fi
        fi
      done
      # 2. Fallback for distros where grub.cfg does not source custom.cfg
      if [ $_custom_sourced -eq 0 ]; then
        if [ -f "$_mroot/etc/grub.d/40_custom" ]; then
          if ! grep -q "Googlebook OS (Project Dessert x86)" "$_mroot/etc/grub.d/40_custom" 2>/dev/null; then
            printf "%s\n" "$_grub_entry" >> "$_mroot/etc/grub.d/40_custom"
            _added=1
          fi
        fi
        for _gdir in "$_mroot/boot/grub" "$_mroot/boot/grub2" "$_mroot/grub" "$_mroot/grub2"; do
          if [ -d "$_gdir" ] && [ -f "$_gdir/grub.cfg" ]; then
            if ! grep -q "Googlebook OS (Project Dessert x86)" "$_gdir/grub.cfg" 2>/dev/null; then
              printf "%s\n" "$_grub_entry" >> "$_gdir/grub.cfg"
              _added=1
            fi
          fi
        done
      fi
      if [ $_added = 1 ]; then
        say "Added Project Dessert x86 dual-boot menu entry to GRUB on /dev/$_p."
      fi
      sync
      umount "$_mroot" 2>/dev/null || true
      rmdir "$_mroot" 2>/dev/null || true
    else
      rmdir "$_mroot" 2>/dev/null || true
    fi
  done
fi

umount /mnt/nefi /mnt/nsys /mnt/stickefi 2>/dev/null || true; sync

say ""
say "=============================================================="
if [ "$INSTALL_MODE" = dualboot ]; then
  say " Project Dessert x86 is successfully installed on $TD alongside existing OS!"
  say " You can now boot 'Googlebook OS (Project Dessert x86)' from GRUB or UEFI (F12)."
else
  say " Project Dessert x86 is successfully installed on $TD!"
  say " Press your boot key (F12 / F9 / Esc) at the logo to select Project Dessert x86."
fi
say "=============================================================="
log "install: complete"; sync
say ""
say "What would you like to do next?"
say "  1) Reboot into Project Dessert x86 now [Default in 30 seconds]"
say "  2) Power off system"
say ""
# Flush any stale keystrokes (e.g. Enter pressed in previous confirmation)
while read -t 1 -r _junk < $TTY 2>/dev/null; do :; done
printf 'Choose [1/2, default: 1]: ' > $TTY
REPLY=
read -t 30 -r REPLY < $TTY 2>/dev/null || REPLY=1
[ -z "$REPLY" ] && REPLY=1
echo "choice: $REPLY" >> $L/install.log
case "$REPLY" in
  2|poweroff|off)
    say "Powering off..."
    sync; sleep 1
    fat_off poweroff
    ;;
  *)
    say "Rebooting into Project Dessert x86..."
    sync; sleep 2
    fat_off reboot
    ;;
esac
