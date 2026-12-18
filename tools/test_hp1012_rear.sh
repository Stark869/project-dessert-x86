#!/bin/sh
# HP Elite x2 1012 G2 rear camera: the PMIC drivers are loaded first (clock, regulator, GPIO) on that model only, CAMERA_REAR=0 switches the
# rear camera off in both modules before coldplug, and kernel/hp1012_rear_camera.py is part of the kernel build, after ipu_bridge_skip.py.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
log() { echo "$*" >> "$T/log"; }
modprobe() { echo "$*" >> "$T/req"; }
: > "$T/log"; : > "$T/req"
. "$ROOT/usb/hwdetect.sh"
DESSERT_SYSFS_ROOT=$T/sys; mkdir -p "$T/sys/class/dmi/id"
dmi() { echo "$1" > "$T/sys/class/dmi/id/sys_vendor"; echo "$2" > "$T/sys/class/dmi/id/product_name"; }

dmi HP "HP Elite x2 1012 G1"; DESSERT_TPS_REQ=0; dessert_load_tps68470_children
[ ! -s "$T/req" ] || fail "PMIC drivers forced on another HP"
CAMERA_REAR=0; [ -z "$(dessert_hp1012_rear_opts)" ] || fail "options written on another HP"

dmi HP "HP Elite x2 1012 G2"; dessert_load_tps68470_children
[ "$(tr '\n' ' ' < "$T/req")" = "-q clk-tps68470 -q tps68470-regulator -q gpio-tps68470 " ] || fail "PMIC driver order: $(cat "$T/req")"
[ "$(dessert_hp1012_rear_opts | tr '\n' ' ')" = "options ipu_bridge rear=0 options intel_skl_int3472_tps68470 rear=0 " ] || fail "CAMERA_REAR=0 ignored"
CAMERA_REAR=1; [ -z "$(dessert_hp1012_rear_opts)" ] || fail "options written with CAMERA_REAR=1"
unset CAMERA_REAR; [ -z "$(dessert_hp1012_rear_opts)" ] || fail "options written by default"

sed -n '/^dessert_modopts()/,/^}/p' "$ROOT/usb/hwdetect.sh" | awk '/dessert_hp1012_rear_opts >>/ { t = NR } /\[ -n "\$MODOPTS" \] \|\|/ { m = NR }
  END { exit !(t && m && t < m) }' || fail "dessert_modopts does not write the options before MODOPTS"
awk '/^python3 .*\/ipu_bridge_skip.py/ { a = NR } /^python3 .*\/hp1012_rear_camera.py/ { b = NR } END { exit !(a && b > a) }' \
  "$ROOT/kernel/build_kernel.sh" || fail "build_kernel.sh does not run hp1012_rear_camera.py after ipu_bridge_skip.py"
echo "hp1012_rear: ok"
