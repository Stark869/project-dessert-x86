#!/bin/sh
# Tests of usb/data_encryption.sh (which installs get Android's file encryption) with real ext4 superblocks in files. No root.
# Prints DATA_ENCRYPTION_TEST_PASS. The whole system: tools/qemu_encryption_test.py.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
command -v mke2fs >/dev/null 2>&1 || PATH=$PATH:/sbin:/usr/sbin
command -v mke2fs >/dev/null 2>&1 || { echo "needs mke2fs (e2fsprogs)" >&2; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT HUP INT TERM
FAILS=0
check() { if eval "$2"; then echo "ok - $1"; else echo "FAIL: $1"; FAILS=$((FAILS + 1)); fi; }
mk() { rm -f "$1"; truncate -s 32M "$1"; mke2fs -F -q -t ext4 -O "$2" -L "$3" "$1"; }
mkdir -p "$T/dev" "$T/sys/class/block" "$T/devices/nvme0n1/nvme0n1p2" "$T/devices/nvme0n1/nvme0n1p4" "$T/devices/sda/sda1"
for p in nvme0n1/nvme0n1p2 nvme0n1/nvme0n1p4 sda/sda1; do echo 1 > "$T/devices/$p/partition"; echo "PARTNAME=x" > "$T/devices/$p/uevent"; ln -s "$T/devices/$p" "$T/sys/class/block/${p##*/}"; done
ln -s "$T/devices/nvme0n1" "$T/sys/class/block/nvme0n1"; ln -s "$T/devices/sda" "$T/sys/class/block/sda"
truncate -s 1M "$T/dev/nvme0n1p2"
log() { echo "$*" >> "$T/log"; }
findfs() { [ -n "${FINDFS:-}" ] && echo "$FINDFS"; }
DESSERT_ENC_SYS=$T/sys DESSERT_ENC_DEVDIR=$T/dev
. "$ROOT/usb/data_encryption.sh"
run() { rm -rf "$T/rc"; mkdir "$T/rc"; : > "$T/log"; DESSERT_ENCRYPTED=; dessert_enc_setup /dev/nvme0n1p2 "$T/rc"; }

mk "$T/dev/nvme0n1p4" verity DESSERT_DATA; run
check "an install made before (no encrypt feature): nothing written, nothing logged" '[ "$DESSERT_ENCRYPTED" = 0 ] && [ -z "$(ls "$T/rc")" ] && [ ! -s "$T/log" ]'
mk "$T/dev/nvme0n1p4" verity,encrypt DESSERT_DATA; run
check "made with encryption: init is told, before mount_all" '[ "$DESSERT_ENCRYPTED" = 1 ] && grep -q "^on early-init" "$T/rc/dessert-encryption.rc" && grep -q "setprop ro.crypto.type file" "$T/rc/dessert-encryption.rc" && grep -q "setprop ro.crypto.state encrypted" "$T/rc/dessert-encryption.rc"'
check "the partition is only read" '! grep -q " of=" "$ROOT/usb/data_encryption.sh"'
mk "$T/dev/nvme0n1p4" verity,encrypt "x"; echo PARTNAME=DESSERT_DATA > "$T/devices/nvme0n1/nvme0n1p4/uevent"; run
check "no label, GPT name DESSERT_DATA: found like stage0 finds it" '[ "$DESSERT_ENCRYPTED" = 1 ]'
echo PARTNAME=x > "$T/devices/nvme0n1/nvme0n1p4/uevent"; mk "$T/dev/sda1" verity,encrypt DESSERT_DATA; run
check "no DESSERT_DATA on this disk or by findfs: nothing" '[ "$DESSERT_ENCRYPTED" != 1 ] && [ -z "$(ls "$T/rc")" ]'
FINDFS=$T/dev/sda1; run; FINDFS=
check "label only on another disk: found by findfs, as stage0 does" '[ "$DESSERT_ENCRYPTED" = 1 ]'
mk "$T/dev/nvme0n1p4" verity DESSERT_DATA; FINDFS=$T/dev/sda1; run; FINDFS=
check "this disk's plain /data wins over another disk's encrypted one" '[ "$DESSERT_ENCRYPTED" = 0 ] && [ -z "$(ls "$T/rc")" ]'
dd if=/dev/urandom of="$T/dev/nvme0n1p4" bs=1M count=1 2>/dev/null; echo PARTNAME=DESSERT_DATA > "$T/devices/nvme0n1/nvme0n1p4/uevent"; run
check "not ext4: nothing" '[ "$DESSERT_ENCRYPTED" = 0 ] && [ -z "$(ls "$T/rc")" ]'
check "hook.sh: installed systems only, before the init overlay is mounted" '[ "$(grep -n "dessert_enc_setup" "$ROOT/usb/hook.sh" | cut -d: -f1)" -lt "$(grep -n "mount -t tmpfs -o mode=0755 tmpfs /new/system/etc/init" "$ROOT/usb/hook.sh" | cut -d: -f1)" ] && grep "dessert_enc_setup" "$ROOT/usb/hook.sh" | grep -q "FROM\" = nvme"'
sed -n '/^# >>> ask_encryption/,/^# <<< ask_encryption/p' "$ROOT/usb/install.sh" > "$T/ask.sh"
ans() { ( G=$ROOT/usb; CONFIRM=; say() { :; }; ask() { REPLY=$ANSWER; }; . "$T/ask.sh"; ask_encryption; echo "$DATA_FEATURES" ); }
for w in "" n no y yes 1 ENCRYP "ENCRYPT now"; do ANSWER=$w; check "installer: '$w' = a normal install" '[ "$(ans)" = verity ]'; done
for w in ENCRYPT encrypt; do ANSWER=$w; check "installer: '$w' = encryption on" '[ "$(ans)" = verity,encrypt ]'; done
check "installer: a stick without data_encryption.sh never offers it" '[ "$(G=$T; . "$T/ask.sh"; ask_encryption; echo $DATA_FEATURES)" = verity ]'
check "installer: asked after both confirmations; the one mke2fs call uses the answer for DESSERT_DATA, and only there" '[ "$(grep -A1 "^  confirm_disk " "$ROOT/usb/install.sh" | grep -c "^  ask_encryption$")" = 2 ] && [ "$(grep -c "mke2fs -q" "$ROOT/usb/install.sh")" = 1 ] && grep -q "\[ .2 != DESSERT_DATA \] || _fo=\"-m 0 -O .DATA_FEATURES\"" "$ROOT/usb/install.sh"'
mk "$T/dev/shrink" verity,encrypt DESSERT_DATA; e2fsck -fy "$T/dev/shrink" >/dev/null 2>&1
check "an encrypted /data can still be shrunk (Update grows DESSERTSYS from it)" 'resize2fs "$T/dev/shrink" 24M >/dev/null 2>&1'
for f in usb/install.sh tools/deploy_stick.sh tools/build_windows.py tools/install_dualboot.sh tools/make_dessert86_image.sh; do
  check "$f ships data_encryption.sh (an encrypted install cannot open its files without it)" 'grep -v "^ *#" "$ROOT/$f" | grep -q "data_encryption\.sh"'
done
[ $FAILS = 0 ] && { echo DATA_ENCRYPTION_TEST_PASS; exit 0; }
echo "$FAILS FAILED"; exit 1
