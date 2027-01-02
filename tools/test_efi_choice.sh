#!/bin/sh
# Which EFI partition? A disk can have several (Linux beside Windows, a maker's own). On loop devices with real partition tables and FATs:
# usb/sysupdate.sh's su_efi_mount must take the one with our kernel, usb/install.sh's esp_of too, and installed_part must never answer with
# the stick. Needs docker with --privileged. Prints EFI_CHOICE_TEST_PASS.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd); W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
sed -n '/^su_esps() {/,/^su_efi_umount() {/p' "$ROOT/usb/sysupdate.sh" > "$W/su.sh"
{ sed -n '/^disk_kind() {/,/^}/p; /^internal_disks() {/,/^}/p; /^is_kernel() {/p; /^ESP_TYPE=/p; /^parts_of() {/p; /^esps_of() {/p; /^esp_of() {/,/^}/p; /^label_of() {/p; /^installed_part() {/,/^}/p; /^gp_disk() {/p' "$ROOT/usb/install.sh"; } > "$W/in.sh"
cat > "$W/run.sh" <<'EOS'
set -u
G=/w/g; I=/i; U=/w/u; mkdir -p $G $U; ln -sfn /i $G/installer; bad=0
tool() { $I/lib/ld-musl-x86_64.so.1 --library-path $I/lib $I/bin/"$@"; }
is() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: '$3', wanted '$2'"; bad=1; fi; }
su_log() { echo "LOG $*"; }; su_st() { sed -n "s/^$1=//p" $U/state 2>/dev/null; [ -s $U/state ]; }
. /w/su.sh; . /w/in.sh
ESP=C12A7328-F81F-11D2-BA4B-00A0C93EC93B LIN=0FC63DAF-8483-4772-8E79-3D69D8477DE4
LOOPS=
disk() { # NAME LINE...: a disk on a loop device, its path in $D
  _f=/w/$1.img; shift; truncate -s 400M $_f; { echo "label: gpt"; for l; do echo "$l"; done; } | tool sfdisk -q $_f
  D=$(losetup -f); losetup -P $D $_f; LOOPS="$LOOPS $D"; sleep 0.5; mdev -s
}
put() { mount -t vfat $1 /mnt/x && mkdir -p /mnt/x/$(dirname $2) && { dd if=/dev/zero bs=514 count=1; printf HdrS; } 2>/dev/null > /mnt/x/$2; umount /mnt/x; }
mkdir -p /mnt/x
disk a "size=40MiB, type=$ESP" "size=100MiB, type=$ESP" "size=100MiB, type=$ESP" "size=40MiB, type=$LIN, name=\"DESSERTSYS\""
A=$D; n=1; for l in SYSTEM BIG OTHER DESSERTSYS; do tool mkfs.fat -F 32 -n $l ${A}p$n > /dev/null 2>&1; n=$((n + 1)); done
put ${A}p1 EFI/Microsoft/Boot/bootmgfw.efi; put ${A}p1 EFI/BOOT/BOOTX64.EFI
SU_DEV=${A}p4; try() { if su_efi_mount; then echo "$(awk '$2 == "/mnt/su-efi" { print $1 }' /proc/mounts) $KREL/$KFILE"; else echo "none: $SU_ERR"; fi; su_efi_umount; }
is "update: nobody has our kernel" "none: no Project Dessert x86 kernel" "$(try | cut -c1-35)"
is "nothing stays mounted" "" "$(grep su-efi /proc/mounts)"
is "new dual-boot: the first with room" ${A}p2 "$(esp_of ${A##*/} 45000)"
is "no need of room: the first" ${A}p1 "$(esp_of ${A##*/})"
put ${A}p3 EFI/dessert86/BOOTX64.EFI
is "update: our kernel on the third" "${A}p3 EFI/dessert86/BOOTX64.EFI" "$(try)"
is "installer: our kernel on the third" ${A}p3 "$(esp_of ${A##*/} 45000)"
mount -t vfat ${A}p3 /mnt/x; rm /mnt/x/EFI/dessert86/BOOTX64.EFI; umount /mnt/x; : > $U/kernel.prev; echo efi=EFI/dessert86 > $U/state
is "update cut short while the kernel was written" "${A}p3 EFI/dessert86/BOOTX64.EFI" "$(try)"
rm $U/state $U/kernel.prev; tool fatlabel ${A}p2 DESSERT_EFI > /dev/null 2>&1; put ${A}p2 EFI/BOOT/BOOTX64.EFI
is "our own partition, second in the table" "${A}p2 EFI/BOOT/BOOTX64.EFI" "$(try)"
is "installer: the same" ${A}p2 "$(esp_of ${A##*/})"
mount -t vfat ${A}p2 /mnt/su-efi; is "left mounted by something else before" "${A}p2 EFI/BOOT/BOOTX64.EFI" "$(try)"
disk b "size=40MiB, type=$ESP, name=\"EFI\"" "size=100MiB, type=$LIN, name=\"DESSERTSYS\""
tool mkfs.fat -F 32 -n DESSERTSYS ${D}p2 > /dev/null 2>&1; B=$D
is "one EFI partition" ${B}p1 "$(esp_of ${B##*/} 45000)"
internal_disks() { :; }     # loop devices are no built-in disks
STICKDISK=${A##*/}; is "started from the first disk" ${B}p2 "$(installed_part DESSERTSYS)"
STICKDISK=${B##*/}; is "started from the second disk" ${A}p4 "$(installed_part DESSERTSYS)"
STICKDISK=none; is "the disk asked first" ${B}p2 "$(installed_part DESSERTSYS ${B##*/})"
is "no such label" "" "$(installed_part DESSERT_DATA)"
{ dd if=/dev/zero bs=514 count=1; printf HdrS; } 2>/dev/null > /w/k; is_kernel /w/k && ! is_kernel /i/bin/sfdisk; is "a kernel and something else" 0 $?
for l in $LOOPS; do losetup -d $l; done
[ $bad = 0 ] && echo EFI_CHOICE_TEST_PASS
EOS
# the container's own /dev: mdev would reset the permissions of every device of this computer
docker run --rm --privileged -v "$W:/w" -v "$ROOT/usb/installer:/i:ro" busybox:1.37 sh -c "sh /w/run.sh; rc=\$?; chown -R $(id -u) /w; exit \$rc"
