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
    "--bind "*) [ "${MOUNT_FAIL:-}" = bind ] && case "$3" in */cpuinfo.arm64.txt) return 1;; esac
       if [ -d "$2" ]; then cp -r "$2/." "$3/"; else cp "$2" "$3"; fi; echo "bind $3" >> "$T/mounts";;
    "-t tmpfs "*) return 0;;
    "-t overlay "*) [ "${MOUNT_FAIL:-}" = overlay ] && return 1
       _lo=$(echo "$5" | sed 's/^lowerdir=//; s/:.*//'); cp -r "$_lo"/. "$6"/; echo "overlay $6" >> "$T/mounts";;
    *) return 1;;
  esac
}
umount() { echo "umount $1" >> "$T/mounts"; }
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

# dessert/berberis17.tar.gz (the user's own Berberis, docs/arm-translation.md)
B=$T/bundle; mkdir -p "$B/lib64" "$B/lib64_arm64" "$B/bin_arm64" "$B/bin" "$B/etc"; RUN=ndk_translation_program_runner_binfmt_misc_arm64
for f in lib64/libndk_translation.so lib64/libberberis_exec_region.so lib64_arm64/libc.so bin_arm64/app_process64 bin_arm64/linker64 bin/$RUN; do echo "NEW $f" > "$B/$f"; done
printf 'processor\t: 0\nFeatures\t: fp asimd aes\nCPU part\t: 0x802\n\nprocessor\t: 1\nFeatures\t: fp asimd aes\nCPU part\t: 0x802\n' > "$B/etc/cpuinfo.arm64.txt"
SYSFS=$T/bsys; mkdir -p "$SYSFS/devices/system/cpu"; echo 0-3,6-7 > "$SYSFS/devices/system/cpu/present"
bmk() { # a Google image with its own Berberis; each case unpacks into its own folder
  mk "$@"; BN=$((${BN:-0} + 1)); BERBERIS_TMP=$T/btmp$BN; NS=$T/new/system
  mkdir -p "$NS/lib64/berberis/arm64" "$NS/bin/berberis/arm64" "$NS/etc/berberis"
  for f in lib64/libndk_translation.so lib64/libberberis_exec_region.so lib64/berberis/arm64/libc.so bin/berberis/arm64/linker64 bin/$RUN etc/berberis/cpuinfo.arm64.txt bin/sh; do echo OLD > "$NS/$f"; done
}
old() { [ "$(cat "$NS/lib64/libndk_translation.so" "$NS/bin/$RUN" "$NS/lib64/berberis/arm64/libc.so" | sort -u)" = OLD ] && [ ! -e "$NS/bin/arm64" ] && ! grep -q berberis.flags "$NS/build.prop"; }
bundle() { tar -czf "$G/berberis17.tar.gz" -C "$B" $(cd "$B" && find . -type f ! -path "./${1:-none}"); }   # $1 = file to leave out
unset NATIVE_BRIDGE LIBNB MOUNT_FAIL
bmk AuthenticAMD libhoudini.so "$both"; dessert_native_bridge_apply "$T/new"
check "no bundle: the image's Berberis, nothing about a bundle in the log" 'old && ! grep -q berberis17 "$T/log" && [ "$(prop)" = libndk_translation.so ]'
bundle
bmk AuthenticAMD libhoudini.so "$both"; dessert_native_bridge_apply "$T/new"
check "bundle: libraries, ARM64 libraries and program runner replaced" '[ "$(cat "$NS/lib64/libndk_translation.so")" = "NEW lib64/libndk_translation.so" ] && [ "$(cat "$NS/lib64/libberberis_exec_region.so")" = "NEW lib64/libberberis_exec_region.so" ] && [ "$(cat "$NS/lib64/berberis/arm64/libc.so")" = "NEW lib64_arm64/libc.so" ] && [ "$(cat "$NS/bin/$RUN")" = "NEW bin/$RUN" ]'
check "bundle: /system/bin/arm64 added, the rest of /system/bin kept" '[ -x "$NS/bin/arm64/linker64" ] && [ -x "$NS/bin/berberis/arm64/app_process64" ] && [ "$(cat "$NS/bin/sh")" = OLD ]'
check "bundle: settings in build.prop, bridge switched, other lines kept" 'grep -qx "ro.berberis.flags=accurate-sigsegv" "$NS/build.prop" && grep -qx "berberis.mode=heavy-optimize" "$NS/build.prop" && [ "$(prop)" = libndk_translation.so ] && grep -qx ro.bar=2 "$NS/build.prop"'
check "bundle: cpuinfo lists this machine's CPUs (0-3,6-7)" '[ "$(sed -n "s/^processor.*: //p" "$NS/etc/berberis/cpuinfo.arm64.txt" | tr "\n" " ")" = "0 1 2 3 6 7 " ] && [ "$(grep -c "CPU part" "$NS/etc/berberis/cpuinfo.arm64.txt")" = 6 ]'
check "bundle: logged" 'grep -q "Berberis from dessert/berberis17.tar.gz .* in place (6 CPUs)" "$T/log"'
bmk GenuineIntel libhoudini.so "$both"; dessert_native_bridge_apply "$T/new"
check "Houdini as the bridge: the bundle is not touched" 'old && ! grep -q berberis17 "$T/log"'
for miss in lib64/libndk_translation.so lib64_arm64/libc.so bin_arm64/linker64 bin/$RUN etc/cpuinfo.arm64.txt; do
  bundle "$miss"
  bmk AuthenticAMD libhoudini.so "$both"; dessert_native_bridge_apply "$T/new"
  check "bundle without $miss: the image's Berberis, still switched" 'old && grep -q "NOT used ($miss is missing in it)" "$T/log" && [ "$(prop)" = libndk_translation.so ]'
done
echo junk > "$G/berberis17.tar.gz"
bmk AuthenticAMD libhoudini.so "$both"; dessert_native_bridge_apply "$T/new"
check "a broken file: the image's Berberis" 'old && grep -q "NOT used (cannot unpack it)" "$T/log"'
bundle
bmk AuthenticAMD libhoudini.so "$both"; echo "0-x; rm" > "$SYSFS/devices/system/cpu/present"; dessert_native_bridge_apply "$T/new"
check "an odd CPU list: the image's Berberis" 'old && grep -q "NOT used (cannot prepare its files)" "$T/log"'; echo 0-3 > "$SYSFS/devices/system/cpu/present"
bmk AuthenticAMD libhoudini.so "$both"; MOUNT_FAIL=bind; dessert_native_bridge_apply "$T/new"
check "a mount fails half way: the earlier ones are undone, newest first" '[ "$(grep ^umount "$T/mounts" | sed "s|.*/||" | tr "\n" " ")" = "arm64 libberberis_exec_region.so libndk_translation.so btmp$BN " ] && grep -q "NOT used (cannot mount" "$T/log"'
bmk AuthenticAMD libhoudini.so "$both"; MOUNT_FAIL=overlay; dessert_native_bridge_apply "$T/new"
check "the overlay fails: everything is undone" '[ "$(grep -c ^umount "$T/mounts")" = 6 ] && grep -q "overlay on /system/bin failed" "$T/log"'; unset MOUNT_FAIL
check "install.sh takes the bundle along" 'grep -q "berberis17.tar.gz\" \] && FILES" "$HERE/../usb/install.sh"'

# dessert/berberis_vdso.so: the JNI table that the image's Berberis lacks (issue 117)
rm -f "$G/berberis17.tar.gz"; unset NATIVE_BRIDGE; echo "OURS native_bridge_jni_trampolines" > "$G/berberis_vdso.so"
vmk() { # $1 = cpu vendor, $2 = what the translator wants, $3 = what Google's helper library has
  bmk "$1" libhoudini.so "$both"; V=$NS/lib64/berberis/arm64/libnative_bridge_vdso.so
  echo "GOOGLE $2" > "$NS/lib64/libndk_translation.so"; echo "GOOGLE $3" > "$V"
}
J=native_bridge_jni_trampolines
vmk AuthenticAMD $J none; dessert_native_bridge_apply "$T/new"
check "Berberis without its JNI table gets ours" 'cmp -s "$V" "$G/berberis_vdso.so" && [ "$(prop)" = libndk_translation.so ] && grep -q "got its missing JNI table" "$T/log"'
vmk GenuineIntel $J none; dessert_native_bridge_apply "$T/new"
check "Houdini as the bridge: Berberis is not touched" 'grep -q GOOGLE "$V"'
vmk AuthenticAMD $J $J; dessert_native_bridge_apply "$T/new"
check "a Berberis that has the table keeps its own" 'grep -q GOOGLE "$V"'
vmk AuthenticAMD none none; dessert_native_bridge_apply "$T/new"
check "a Berberis that does not want the table keeps its own" 'grep -q GOOGLE "$V"'
rm "$G/berberis_vdso.so"; vmk AuthenticAMD $J none; dessert_native_bridge_apply "$T/new"
check "our file missing: logged, still switched" 'grep -q "berberis_vdso.so missing" "$T/log" && [ "$(prop)" = libndk_translation.so ]'
for f in usb/install.sh tools/deploy_stick.sh tools/install_dualboot.sh tools/make_dessert86_image.sh tools/build_windows.py; do
  check "$f takes berberis_vdso.so along" 'grep -q "berberis_vdso.so" "$HERE/../$f"'
done

[ "$fails" = 0 ] && echo NATIVE_BRIDGE_TEST_PASS || { echo "$fails check(s) failed"; exit 1; }
