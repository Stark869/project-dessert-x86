#!/bin/sh
# Host test for NTFS_DRIVES (external NTFS drives): hook.sh dessert_ntfs, usb/patched/vold-ntfs-{ro,rw}.patch and the wiring, on a
# stand-in for vold. With Google's vold as $1 (or in $DESSERT_VOLD) the real patch is applied and checked too. Prints NTFS_DRIVES_TEST_PASS.
# The whole thing with a real NTFS disk: tools/qemu_ntfs_test.py.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd); H=$ROOT/usb/hook.sh; C=$ROOT/usb/dessert.cfg; P=$ROOT/usb/patched
T=$(mktemp -d "${TMPDIR:-/tmp}/ntfs.XXXXXX"); trap 'rm -rf "$T"' EXIT
FAILS=0; check() { if eval "$2"; then echo "ok - $1"; else echo "FAIL: $1"; [ -f "$T/log" ] && sed 's/^/   | /' "$T/log"; FAILS=$((FAILS + 1)); fi; }
part() { sed -n '/^dessert_ntfs() {/,/^}$/p' "$H"; }
hash() { sha256sum "$1" | cut -d' ' -f1; }
printf '#!/bin/sh\necho insmod "$@" >> %s/calls; [ ! -e %s/nomod ]\n' "$T" "$T" > "$T/insmod"
printf '#!/bin/sh\necho mount "$@" >> %s/calls\ncp "$2" "$3"\n' "$T" > "$T/mount"; chmod +x "$T/insmod" "$T/mount"
mk() { rm -rf "$T/g" "$T/tmp" "$T/log" "$T/calls" "$T/nomod"; mkdir -p "$T/g/patched" "$T/g/kmod" "$T/tmp"; : > "$T/g/kmod/dessert-ntfs.ko"; : > "$T/calls"
  printf 'abcdefghijklmnopqrstuvwxyz' > "$T/vold"; cp "$T/vold" "$T/want"; printf 'X\000%%Y' | dd of="$T/want" bs=1 seek=4 conv=notrunc 2>/dev/null
  printf '# test\norig %s\nnew %s\nat 4 \\130\\000\\045\\131\n' "$(hash "$T/vold")" "$(hash "$T/want")" > "$T/g/patched/vold-ntfs-ro.patch"; cp "$T/g/patched/vold-ntfs-ro.patch" "$T/g/patched/vold-ntfs-rw.patch"; }
run() { (G=$T/g; DESSERT_NTFS_TMP=$T/tmp; DESSERT_INSMOD=$T/insmod; DESSERT_MOUNT=$T/mount; log() { echo "$*" >> "$T/log"; }; eval "$(part)"
  [ -z "$1" ] || NTFS_DRIVES=$1; dessert_ntfs "$T/vold"; printf '%s' "$DESSERT_NTFS_RC" > "$T/rc"); }
same() { [ "$(cat "$T/vold")" = abcdefghijklmnopqrstuvwxyz ] && [ ! -s "$T/rc" ] && ! grep -q '^mount' "$T/calls"; }

mk; run ''; check "off by default: vold untouched, nothing loaded" "same && [ ! -s '$T/calls' ]"
mk; run 0; check "off with 0" "same && [ ! -s '$T/calls' ]"
mk; run 1; check "off with a value it does not know" "same && [ ! -s '$T/calls' ]"
mk; run ro; check "on: the patched copy is bound" "cmp -s '$T/vold' '$T/want' && grep -q '^mount --bind' '$T/calls' && grep -q 'open read-only' '$T/log'"
check "read-only uses the read-only patch" "! grep -q writing '$T/log'"
check "on: the driver is loaded before vold is replaced" "[ \"\$(cut -d' ' -f1 '$T/calls' | tr '\n' ' ')\" = 'insmod mount ' ]"
check "on: vold gets its SELinux label before init starts it" "[ \"\$(cat '$T/rc')\" = '    restorecon /system/bin/vold' ]"
mk; rm "$T/g/patched/vold-ntfs-ro.patch"; run rw; check "read and write uses its own patch" "cmp -s '$T/vold' '$T/want' && grep -q 'reading and writing' '$T/log'"
mk; printf z >> "$T/vold"; cp "$T/vold" "$T/v0"; run ro; check "another Google build: vold untouched, and the log says so" "cmp -s '$T/vold' '$T/v0' && [ ! -s '$T/calls' ] && grep -q 'NOT patched' '$T/log'"
mk; sed -i 's/^at 4/at 5/' "$T/g/patched/vold-ntfs-ro.patch"; run ro; check "a result that is not the expected one is never used" "same && grep -q FAILED '$T/log' && [ ! -e '$T/tmp/dessert_vold' ]"
mk; : > "$T/nomod"; run ro; check "the driver does not load: Google's vold stays" "same && grep -q 'load FAILED' '$T/log'"
mk; rm "$T/g/kmod/dessert-ntfs.ko"; run ro; check "no driver on the disk: Google's vold stays" "same && grep -q missing '$T/log'"

V=${1:-${DESSERT_VOLD:-}}
if [ -n "$V" ]; then
  mkdir "$T/again"; python3 -I "$ROOT/tools/patch_vold_ntfs.py" "$V" "$T/again" > /dev/null
  for m in ro rw; do
    mk; cp "$P/vold-ntfs-$m.patch" "$T/g/patched/"; cp "$V" "$T/vold"; run $m; check "Google's vold: the shipped $m patch applies" "[ \$(hash '$T/vold') = \$(sed -n 's/^new //p' '$P/vold-ntfs-$m.patch') ]"
    cp "$T/vold" "$T/v.$m"; check "the shipped $m patch is what tools/patch_vold_ntfs.py makes" "cmp -s '$P/vold-ntfs-$m.patch' '$T/again/vold-ntfs-$m.patch'"
  done
  check "the two differ only in the byte that allows writing" "[ \$(cmp -l '$T/v.ro' '$T/v.rw' | wc -l) = 1 ]"
else echo "skip - no vold given: the real patch is not applied here"; fi

check "the driver is in kmod, listed for the kernel, and has the read-only type" "grep -q ' kmod/dessert-ntfs.ko\$' '$ROOT/usb/kmod/kmod.kernel' && tr '\0' '\n' < '$ROOT/usb/kmod/dessert-ntfs.ko' | grep -qx 'alias=fs-ntfs'"
check "the driver is built with our three patches" "grep -q 'git apply -p1 --verbose /k/no-repair.patch /k/one-owner.patch /k/marked-until-ejected.patch' '$ROOT/tools/build_ntfs.sh' && grep -aq 'volume is dirty: not opened for writing' '$ROOT/usb/kmod/dessert-ntfs.ko'"
check "hook: called, and its line is in on early-init" "grep -q '^dessert_ntfs \${NEWROOT:-/new}/system/bin/vold\$' '$H' && sed -n '/^on early-init/,/^\$/p' '$H' | grep -qx '\$DESSERT_NTFS_RC'"
check "build_kmods.sh rebuilds it for a new kernel" "grep -q build_ntfs.sh '$ROOT/tools/build_kmods.sh'"
opt() { sed -n '/^#@option NTFS_DRIVES$/,/^#NTFS/p' "$C"; }
check "dessert.cfg: off by default, read-only and writing are separate choices" "opt | grep -qx '#@default 0' && opt | grep -qx '#@values 0=Off | ro=Read-only | rw=Read and write' && ! grep -q '^NTFS_DRIVES' '$C'"
check "dessert.cfg: writing comes with a warning" "opt | grep -q '^#@help Warning for Read and write:.*damage'"
check "sh -n" "sh -n '$H' && sh -n '$ROOT/tools/build_ntfs.sh'"
[ $FAILS = 0 ] && { echo NTFS_DRIVES_TEST_PASS; exit 0; }
echo "$FAILS FAILED"; exit 1
