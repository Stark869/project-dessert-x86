#!/bin/bash
# Apply all of Dessert's changes to an unpatched kernel tree. Runs in the dessert-kbuild image.
#
#   kernel/patch_tree.sh TREE        (../inputs/KernelSU, seen from TREE, has the KernelSU checkout)
#
# There is no "already applied": kernel/build_kernel.sh unpacks a clean tree, patches that, and then copies only the files that differ
# over the tree it builds in. So a change that was removed here is really gone, and only what changed is compiled again.
set -euo pipefail
TREE=$(cd "$1" && pwd)
K=$(cd "$(dirname "$0")" && pwd)
P=$K/isa_emu_patch
cd "$TREE"
[ ! -e .dessert-patched ] || { echo "patch_tree: $TREE is already patched, start from a clean one" >&2; exit 1; }
touch .dessert-patched

# a folder of patches: the names in its "series" file, in that order (git apply, because the image has no patch)
series() {
  local name
  grep -v '^#' "$K/$1/series" | while read -r name; do
    [ -z "$name" ] || git apply -p1 --whitespace=nowarn "$K/$1/$name" || { echo "patch_tree: $1/$name does not apply" >&2; exit 1; }
  done
  echo "patch_tree: $1 ($(grep -c '\.patch$' "$K/$1/series") patches)"
}

python3 "$P/install_isa_emu.py" .
python3 "$K/small_changes.py" .
python3 "$P/sdw_link_skip.py" .
python3 "$P/upstream_fixes.py" .
python3 "$P/qca_rome_vendor_cc.py" .
python3 "$P/bt_fixes.py" .
python3 "$P/camera_7320.py" .
series dell5290_camera                  # after camera_7320.py
series surface
python3 "$K/surface/sp8_int3472_discrete.py" drivers/platform/x86/intel/int3472/discrete.c
python3 "$K/surface/sp8_ipu_bridge.py" drivers/media/pci/intel/ipu-bridge.c
python3 "$K/surface/surface_battery_android.py" drivers/power/supply/surface_battery.c
python3 "$K/ipu_bridge_skip.py" .       # these three after every other camera change
python3 "$K/hp1012_rear_camera.py" .
python3 "$K/int3472_gpio_log.py" .
python3 "$K/tps68470_sleep.py" .        # after hp1012_rear_camera.py
series max98390
series ov02c10
series capiva                           # after upstream_fixes.py, both change intel-hid
series stable
echo "patch_tree: done"
