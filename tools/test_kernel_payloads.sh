#!/bin/sh
# tools/check_kernel_payloads.sh on made-up sets: a fake bzImage (the version string behind the 0x20E pointer), a module
# tree with its build id, out-of-tree modules with a vermagic and the PSYS .kernel stamp.
#   sh tools/test_kernel_payloads.sh        Prints KERNEL_PAYLOADS_TEST_PASS.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
C=$ROOT/tools/check_kernel_payloads.sh
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT HUP INT TERM
fails=0; n=0
ok()  { n=$((n+1)); echo "ok   $1"; }
bad() { n=$((n+1)); fails=$((fails+1)); echo "FAIL $1"; }
REL=6.18.21-dessert-whl

kernel() { # FILE BUILDNUMBER: 0x20E holds 0x0400 - 0x200 = 0x200 + offset 0x200 -> string at 0x400
  python3 -c "
import sys
d = bytearray(4096)
d[0x20E:0x210] = (0x400 - 0x200).to_bytes(2, 'little')
s = b'$REL (root@test) #$2 SMP PREEMPT Tue Dec 15 11:32:39 UTC 2026\0'
d[0x400:0x400 + len(s)] = s
open('$1', 'wb').write(d)"
}
ko() { printf 'junk\0vermagic=%s SMP preempt mod_unload modversions \0more\0' "$2" > "$1"; }
stick() { # DIR KERNEL STAMP KO_VERMAGIC [KMOD_MANIFEST_KERNEL] -> a dessert/ folder for that kernel
  rm -rf "$1"; mkdir -p "$1/modules/lib/modules/$REL" "$1/kmod/wwan"
  echo dep > "$1/modules/lib/modules/$REL/modules.dep"; echo k > "$1/modules/lib/modules/$REL/a.ko"
  sh "$ROOT/kernel/module_build_id.sh" "$2" "$1/modules/lib/modules/$REL" > "$1/modules/lib/modules/$REL/dessert-build-id"
  ko "$1/kmod/v4l2loopback.ko" "$4"; ko "$1/kmod/wwan/option.ko" "$4"; ko "$1/kmod/intel-ipu6-psys.ko" "$4"
  echo "$3" > "$1/kmod/intel-ipu6-psys.ko.kernel"
  { echo "${5:-$3}"; (cd "$1" && sha256sum kmod/intel-ipu6-psys.ko kmod/v4l2loopback.ko kmod/wwan/option.ko); } > "$1/kmod/kmod.kernel"
}
kernel "$T/k76" 76; kernel "$T/k74" 74

stick "$T/s" "$T/k76" "$REL #76" "$REL"
out=$(sh "$C" "$T/k76" "$T/s" 2>&1) && ok "matching set passes: $out" || bad "matching set: $out"

out=$(sh "$C" "$T/k74" "$T/s" 2>&1); rc=$?
[ $rc = 1 ] && echo "$out" | grep -q 'dessert-build-id differs' && echo "$out" | grep -q "says '$REL #76', the kernel is '$REL #74'" \
  && ok "the kernel #76 set with kernel #74: module tree and stamp refused" || bad "old kernel: rc=$rc $out"

stick "$T/s" "$T/k76" "$REL #74" "$REL"
out=$(sh "$C" "$T/k76" "$T/s" 2>&1); rc=$?
[ $rc = 1 ] && echo "$out" | grep -q "intel-ipu6-psys.ko.kernel says '$REL #74'" \
  && ok "the #76 regression: a PSYS stamp for #74 next to kernel #76 is refused" || bad "stale stamp: rc=$rc $out"

stick "$T/s" "$T/k76" "$REL #76" "6.18.0-other"
out=$(sh "$C" "$T/k76" "$T/s" 2>&1); rc=$?
[ $rc = 1 ] && [ "$(echo "$out" | grep -c 'vermagic')" = 3 ] && ok "out-of-tree modules for another release refused (all 3, wwan/ too)" || bad "vermagic: rc=$rc $out"

stick "$T/s" "$T/k76" "$REL #76" "$REL"; rm "$T/s/kmod/intel-ipu6-psys.ko"
out=$(sh "$C" "$T/k76" "$T/s" 2>&1); rc=$?
[ $rc = 1 ] && echo "$out" | grep -q 'has no intel-ipu6-psys.ko next to it' && ok "a stamp without its module refused" || bad "lone stamp: rc=$rc $out"

stick "$T/s" "$T/k76" "$REL #76" "$REL"; mv "$T/s/modules/lib/modules/$REL" "$T/s/modules/lib/modules/6.18.0-other"
out=$(sh "$C" "$T/k76" "$T/s" 2>&1); rc=$?
[ $rc = 1 ] && echo "$out" | grep -q "no modules/lib/modules/$REL/" && ok "module tree for another release refused" || bad "tree release: rc=$rc $out"

stick "$T/s" "$T/k76" "$REL #76" "$REL"; mkdir -p "$T/s/ipu6hal"
ko "$T/s/ipu6hal/intel-ipu6-psys.ko" "$REL"; echo "$REL #74" > "$T/s/ipu6hal/intel-ipu6-psys.ko.kernel"
out=$(sh "$C" "$T/k76" "$T/s" 2>&1); rc=$?
[ $rc = 1 ] && echo "$out" | grep -q "ipu6hal/intel-ipu6-psys.ko.kernel says '$REL #74'" && ok "an image's stale camera pack refused" || bad "pack: rc=$rc $out"

# The #78 case: right release name and vermagic, but a module that build_kmods.sh did not check for this kernel build.
stick "$T/s" "$T/k76" "$REL #76" "$REL"; ko "$T/s/kmod/v4l2loopback.ko" "$REL"; echo older >> "$T/s/kmod/v4l2loopback.ko"
out=$(sh "$C" "$T/k76" "$T/s" 2>&1); rc=$?
[ $rc = 1 ] && echo "$out" | grep -q 'kmod/v4l2loopback.ko is not the module tools/build_kmods.sh checked' \
  && ok "a stale module with the right vermagic is refused (not in kmod.kernel)" || bad "stale same-release module: rc=$rc $out"
stick "$T/s" "$T/k76" "$REL #76" "$REL" "$REL #74"
out=$(sh "$C" "$T/k76" "$T/s" 2>&1); rc=$?
[ $rc = 1 ] && echo "$out" | grep -q "kmod.kernel was written for '$REL #74'" && ok "kmod.kernel for another build refused" || bad "manifest kernel: rc=$rc $out"
stick "$T/s" "$T/k76" "$REL #76" "$REL"; rm "$T/s/kmod/kmod.kernel"
out=$(sh "$C" "$T/k76" "$T/s" 2>&1); rc=$?
[ $rc = 1 ] && echo "$out" | grep -q 'kmod/kmod.kernel is missing' && ok "kmod/ without kmod.kernel refused" || bad "no manifest: rc=$rc $out"

# List mode (make_system_update): sources anywhere, paths as in the set.
stick "$T/s" "$T/k76" "$REL #76" "$REL"; rm -rf "$T/s/ipu6hal"
(cd "$T/s" && find modules kmod -type f | while read -r p; do printf '%s\t%s\n' "$p" "$T/s/$p"; done; printf 'hook.sh\t/dev/null\n') > "$T/list"
out=$(sh "$C" "$T/k76" < "$T/list" 2>&1) && ok "set list on stdin passes" || bad "list: $out"
out=$(sh "$C" "$T/k74" < "$T/list" 2>&1) && bad "list with the wrong kernel passed" || ok "set list with the wrong kernel refused"

# The real tree: usb/ as committed must match usb/out/BOOTX64.EFI (skipped when usb/modules is not built here).
if [ -d "$ROOT/usb/modules/lib/modules" ]; then
  out=$(sh "$C" "$ROOT/usb/out/BOOTX64.EFI" "$ROOT/usb" 2>&1) && ok "usb/: $out" || bad "usb/ does not match its kernel: $out"
fi
grep -q 'check_kernel_payloads.sh' "$ROOT/tools/make_system_update.sh" && ok "make_system_update runs the check" || bad "make_system_update does not run it"
grep -q 'check_kernel_payloads.sh' "$ROOT/tools/make_dessert86_image.sh" && ok "the image build runs the check" || bad "image build does not run it"
grep -q -- '--no-kernel-check is only for test sets (--src)' "$ROOT/tools/make_system_update.sh" && ok "the check can be skipped only for test sets (--src)" || bad "--no-kernel-check not limited to --src"
grep -q 'grep -q "invalid for" /tmp/config.err; then .*exit 1' "$ROOT/kernel/build_in_container.sh" && ok "the kernel build stops on a config value the kernel refuses" || bad "refused config values not caught"
grep -q 'tools/build_kmods.sh' "$ROOT/kernel/build_kernel.sh" && ok "the kernel build rebuilds and checks every kmod module" || bad "build_kernel.sh does not run build_kmods.sh"
grep -q 'build_ipu6_psys.sh' "$ROOT/tools/build_kmods.sh" && grep -q 'build_volkeys.sh' "$ROOT/tools/build_kmods.sh" && grep -q 'build_v4l2loopback.sh' "$ROOT/tools/build_kmods.sh" \
  && grep -q 'dessert_wwan/build.sh' "$ROOT/tools/build_kmods.sh" && ok "build_kmods rebuilds PSYS, volume keys, v4l2loopback and wwan" || bad "build_kmods misses a module"

echo "$n checks, $fails failed"
[ $fails = 0 ] && echo KERNEL_PAYLOADS_TEST_PASS || exit 1
