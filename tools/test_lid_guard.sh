#!/bin/sh
# hwdetect.sh dessert_lid_guard_load (when dessert-lid-guard.ko is loaded) and the module's build wiring. The module itself:
# kernel/isa_emu_test/run_lid_guard_qemu.py. Prints LID_GUARD_LOAD_TEST_PASS.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
FAILS=0
ok() { echo "ok - $1"; }
bad() { echo "FAIL: $1"; FAILS=$((FAILS + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
sed -n '/^dessert_lid_guard_load() {$/,/^}$/p' "$ROOT/usb/hwdetect.sh" > "$T/fn.sh"
mkdir -p "$T/sys/class/dmi/id" "$T/g/kmod"; : > "$T/g/kmod/dessert-lid-guard.ko"
printf 'N: Name="Lid Switch"\nP: Phys=PNP0C0D/button/input0\n' > "$T/lid"
printf 'N: Name="Power Button"\nP: Phys=LNXPWRBN/button/input0\n' > "$T/nolid"
fake_insmod() { echo "insmod $*" >> "$T/calls"; }
run() { # chassis devices [VAR=value ...]
  echo "$1" > "$T/sys/class/dmi/id/chassis_type"; : > "$T/calls"; : > "$T/log"
  _dev=$2; shift 2
  ( for a in "$@"; do eval "$a"; done
    log() { echo "$*" >> "$T/log"; }; G=$T/g; DESSERT_SYSFS_ROOT=$T/sys; DESSERT_INPUT_DEVICES=$T/$_dev; DESSERT_INSMOD=fake_insmod
    . "$T/fn.sh"; dessert_lid_guard_load )
}
run 10 lid;            check "laptop with a lid: loaded, no _LID re-check" "grep -qx 'insmod $T/g/kmod/dessert-lid-guard.ko' '$T/calls'"
run 31 lid;            check "convertible: loaded" "grep -q insmod '$T/calls'"
run 32 lid;            check "detachable (Latitude 7320): not loaded" "[ ! -s '$T/calls' ] && grep -q 'tablet/detachable' '$T/log'"
run 30 lid;            check "tablet: not loaded" "[ ! -s '$T/calls' ]"
run 32 lid LID_GUARD=1; check "LID_GUARD=1 loads it on a detachable" "grep -q insmod '$T/calls'"
run 10 lid LID_GUARD=0; check "LID_GUARD=0: not loaded" "[ ! -s '$T/calls' ]"
run 3 nolid;           check "desktop without an ACPI lid: not loaded" "[ ! -s '$T/calls' ]"
run 10 lid LID_RECHECK=1; check "LID_RECHECK=1 passes recheck_lid=1" "grep -q 'recheck_lid=1' '$T/calls'"
check "hook.sh calls it after hwdetect" "grep -qx '  dessert_lid_guard_load' '$ROOT/usb/hook.sh'"
check "build_kmods.sh builds it" "grep -q build_lid_guard.sh '$ROOT/tools/build_kmods.sh'"
check "the module is in usb/kmod and in kmod.kernel" "[ -s '$ROOT/usb/kmod/dessert-lid-guard.ko' ] && grep -q 'kmod/dessert-lid-guard.ko' '$ROOT/usb/kmod/kmod.kernel'"
check "recheck_lid is off by default in the source" "grep -q '^static bool recheck_lid;' '$ROOT/kernel/dessert_lid_guard/dessert-lid-guard.c'"
check "dessert.cfg documents LID_GUARD and LID_RECHECK" "grep -q LID_GUARD '$ROOT/usb/dessert.cfg' && grep -q LID_RECHECK '$ROOT/usb/dessert.cfg'"
[ $FAILS = 0 ] && { echo LID_GUARD_LOAD_TEST_PASS; exit 0; }
echo "$FAILS FAILED"; exit 1
