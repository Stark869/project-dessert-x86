#!/bin/sh
# Shell unit test of the ARM native-bridge choice in usb/hook.sh (NATIVE_BRIDGE=auto|houdini|ndk, LIBNB), on a fake /new tree.
#   sh tools/test_native_bridge.sh
# Pulls the block between "# --- native bridge" and "# --- end native bridge ---" out of hook.sh, so what is tested is what boots.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/nbridge.XXXXXX"); trap 'rm -rf "$T"' EXIT
sed -n '/^# --- native bridge/,/^# --- end native bridge ---/p' "$HERE/../usb/hook.sh" > "$T/block.sh"
[ -s "$T/block.sh" ] || { echo "FAIL: marker block not found in hook.sh"; exit 1; }
fails=0
log() { echo "$*" >> "$T/log"; }
# mount --bind SRC DST: copy instead, so the result can be read back. tmpfs: nothing to do. overlay: copy the upper lowerdir's
# files into the target (what the merged directory would show). MOUNT_FAIL=overlay makes the overlay fail.
mount() {
  case "$1 $2 ${3:-}" in
    "--bind "*) cp "$2" "$3";;
    "-t tmpfs "*) return 0;;
    "-t overlay "*) [ "${MOUNT_FAIL:-}" = overlay ] && return 1
       _lo=$(echo "$5" | sed 's/^lowerdir=//; s/:.*//'); cp "$_lo"/* "$6"/; echo "overlay $6" >> "$T/mounts";;
    *) return 1;;
  esac
}
umount() { :; }
G=$T/g; mkdir -p "$G"; LIBNB_TMP=$T/libnbtmp
TMPDIR=$T/tmp; mkdir -p "$TMPDIR"
. "$T/block.sh"

# $1 = cpu vendor, $2 = prop value in system/build.prop, $3 = libs present (space separated)
mk() {
  rm -rf "$T/new" "$T/log" "$T/mounts" "$LIBNB_TMP"; mkdir -p "$T/new/system/lib64" "$T/new/vendor" "$T/new/system_ext/lib64" "$T/new/system/etc/init"
  printf '# Enable native bridge\non early-init\n    mount binfmt_misc binfmt_misc /proc/sys/fs/binfmt_misc\n\non property:ro.dalvik.vm.native.bridge=libhoudini.so\n    copy /etc/houdini/binfmt_misc/arm64_exe /proc/sys/fs/binfmt_misc/register\n' > "$T/new/system/etc/init/init.houdini.rc"
  echo "vendor_id	: $1" > "$T/cpuinfo"; CPUINFO=$T/cpuinfo
  printf 'ro.foo=1\nro.dalvik.vm.native.bridge=%s\nro.bar=2\n' "$2" > "$T/new/system/build.prop"
  for l in $3; do : > "$T/new/system/lib64/$l"; done
}
check() { if eval "$2"; then echo "ok - $1"; else echo "FAIL: $1"; sed 's/^/  log: /' "$T/log" 2>/dev/null; fails=$((fails+1)); fi; }
prop() { grep '^ro.dalvik.vm.native.bridge=' "$T/new/system/build.prop" | cut -d= -f2; }
both="libhoudini.so libndk_translation.so"

unset NATIVE_BRIDGE
mk GenuineIntel libhoudini.so "$both"; dessert_native_bridge_apply "$T/new"
check "auto on Intel keeps Houdini" '[ "$(prop)" = libhoudini.so ]'
mk AuthenticAMD libhoudini.so "$both"; dessert_native_bridge_apply "$T/new"
check "auto on AMD switches to Berberis" '[ "$(prop)" = libndk_translation.so ] && grep -q "switched to libndk_translation.so in /system/build.prop" "$T/log"'
check "other prop lines are kept" 'grep -q "^ro.foo=1$" "$T/new/system/build.prop" && grep -q "^ro.bar=2$" "$T/new/system/build.prop"'
NATIVE_BRIDGE=ndk
mk GenuineIntel libhoudini.so "$both"; dessert_native_bridge_apply "$T/new"
check "NATIVE_BRIDGE=ndk on Intel switches to Berberis" '[ "$(prop)" = libndk_translation.so ]'
NATIVE_BRIDGE=houdini
mk AuthenticAMD libhoudini.so "$both"; dessert_native_bridge_apply "$T/new"
check "NATIVE_BRIDGE=houdini on AMD keeps Houdini" '[ "$(prop)" = libhoudini.so ]'
mk GenuineIntel libndk_translation.so "$both"; dessert_native_bridge_apply "$T/new"
check "NATIVE_BRIDGE=houdini switches an image whose default is Berberis" '[ "$(prop)" = libhoudini.so ]'
NATIVE_BRIDGE=ndk
mk AuthenticAMD libhoudini.so libhoudini.so; dessert_native_bridge_apply "$T/new"
check "a missing library is never switched to" '[ "$(prop)" = libhoudini.so ] && grep -q "not in this image" "$T/log"'
NATIVE_BRIDGE=bogus
mk AuthenticAMD libhoudini.so "$both"; dessert_native_bridge_apply "$T/new"
check "an unknown value acts as auto" '[ "$(prop)" = libndk_translation.so ]'


# libnb (dessert/libnb.so present): Houdini is loaded through it
echo ELF > "$G/libnb.so"; unset NATIVE_BRIDGE LIBNB MOUNT_FAIL
rc() { grep '^on property:ro.dalvik.vm.native.bridge=' "$T/new/system/etc/init/init.houdini.rc" | cut -d= -f2; }
mk GenuineIntel libhoudini.so "$both"; dessert_native_bridge_apply "$T/new"
check "auto on Intel with libnb.so: bridge is libnb.so" '[ "$(prop)" = libnb.so ]'
check "libnb.so is overlaid into /system_ext/lib64" 'cmp -s "$G/libnb.so" "$T/new/system_ext/lib64/libnb.so" && grep -q "overlay $T/new/system_ext/lib64" "$T/mounts"'
check "Houdini binfmt rc follows the new bridge name" '[ "$(rc)" = libnb.so ] && grep -q "copy /etc/houdini/binfmt_misc/arm64_exe" "$T/new/system/etc/init/init.houdini.rc"'
check "libnb staging is logged" 'grep -q "libnb.so .* staged in /system_ext/lib64" "$T/log"'
mk AuthenticAMD libhoudini.so "$both"; dessert_native_bridge_apply "$T/new"
check "auto on AMD still picks Berberis, no libnb" '[ "$(prop)" = libndk_translation.so ] && [ ! -f "$T/new/system_ext/lib64/libnb.so" ] && [ "$(rc)" = libhoudini.so ]'
NATIVE_BRIDGE=houdini
mk AuthenticAMD libhoudini.so "$both"; dessert_native_bridge_apply "$T/new"
check "NATIVE_BRIDGE=houdini on AMD uses libnb" '[ "$(prop)" = libnb.so ]'
mk GenuineIntel libndk_translation.so "$both"; dessert_native_bridge_apply "$T/new"
check "an image whose default is Berberis switches to libnb" '[ "$(prop)" = libnb.so ]'
unset NATIVE_BRIDGE; LIBNB=0
mk GenuineIntel libhoudini.so "$both"; dessert_native_bridge_apply "$T/new"
check "LIBNB=0 keeps plain Houdini" '[ "$(prop)" = libhoudini.so ] && [ ! -f "$T/new/system_ext/lib64/libnb.so" ] && [ "$(rc)" = libhoudini.so ] && grep -q "LIBNB=0" "$T/log"'
unset LIBNB; MOUNT_FAIL=overlay
mk GenuineIntel libhoudini.so "$both"; dessert_native_bridge_apply "$T/new"
check "a failed overlay falls back to plain Houdini" '[ "$(prop)" = libhoudini.so ] && [ "$(rc)" = libhoudini.so ] && grep -q "overlay on /system_ext/lib64 failed" "$T/log"'
unset MOUNT_FAIL
mk GenuineIntel libhoudini.so libndk_translation.so; dessert_native_bridge_apply "$T/new"
check "no libhoudini.so in the image: nothing staged" '[ "$(prop)" = libhoudini.so ] && [ ! -f "$T/new/system_ext/lib64/libnb.so" ]'
mk GenuineIntel libnb.so "$both"; dessert_native_bridge_apply "$T/new"
check "a prop already naming libnb.so stays" '[ "$(prop)" = libnb.so ]'
printf 'ro.dalvik.vm.native.bridge=0\n' > "$T/new/system/build.prop"; dessert_native_bridge_apply "$T/new"
check "a bridge switched off (=0) is never switched on" '[ "$(prop)" = 0 ]'

[ "$fails" = 0 ] && echo NATIVE_BRIDGE_TEST_PASS || { echo "$fails check(s) failed"; exit 1; }
