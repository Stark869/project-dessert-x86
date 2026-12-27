#!/bin/sh
# HP Elite x2 1012 G2 flashlight (HANDOFF.md 2026-12-21), host part: dessert_torch_load (usb/hwdetect.sh) loads dessert/kmod/dessert-torch.ko on
# that model only and makes white:torch's brightness writable, hook.sh calls it, build_kmods.sh builds it, and the app's Flashlight tile is
# disabled in the manifest (BootReceiver enables it where the LED exists). The driver itself: kernel/ipu_bridge_test/run_torch_qemu.py.
# Prints TORCH_HOST_TEST_PASS.   sh tools/test_torch.sh  (also: busybox sh tools/test_torch.sh)
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/torch.XXXXXX"); trap 'rm -rf "$T"' EXIT
fails=0
ok()  { echo "ok   $1"; }
bad() { fails=$((fails+1)); echo "FAIL $1"; }
. "$ROOT/usb/hwdetect.sh"
log() { echo "$*" >> "$T/log"; }
DESSERT_SYSFS_ROOT=$T/sys; mkdir -p "$T/sys/class/dmi/id" "$T/sys/class/leds/white:torch"
G=$T/g; mkdir -p "$G/kmod"; : > "$G/kmod/dessert-torch.ko"
fake_insmod() { echo "$*" >> "$T/insmod"; [ -z "${FAKE_INSMOD_FAIL:-}" ]; }
DESSERT_INSMOD=fake_insmod
dmi() { echo "$1" > "$T/sys/class/dmi/id/sys_vendor"; echo "$2" > "$T/sys/class/dmi/id/product_name"; }
run() { rm -f "$T/insmod"; : > "$T/log"; : > "$T/sys/class/leds/white:torch/brightness"; chmod 0644 "$T/sys/class/leds/white:torch/brightness"; dessert_torch_load; }
mode() { ls -l "$T/sys/class/leds/white:torch/brightness" | cut -c1-10; }

dmi HP "HP Elite x2 1012 G2"; run
[ "$(cat "$T/insmod" 2>/dev/null)" = "$G/kmod/dessert-torch.ko" ] && grep -q 'dessert-torch loaded' "$T/log" && ok "HP Elite x2 1012 G2: loaded" || bad "HP Elite x2 1012 G2: not loaded"
[ "$(mode)" = "-rw-rw-rw-" ] && ok "brightness writable for the tile" || bad "brightness mode $(mode)"
dmi HP "HP Elite x2 1012 G1"; run
[ ! -f "$T/insmod" ] && [ "$(mode)" = "-rw-r--r--" ] && ok "other HP model: not loaded" || bad "loaded on another HP model"
dmi "Dell Inc." "Latitude 7320 Detachable"; run
[ ! -f "$T/insmod" ] && ok "other vendor: not loaded" || bad "loaded on a Dell"
dmi HP "HP Elite x2 1012 G2"; FAKE_INSMOD_FAIL=1; run; unset FAKE_INSMOD_FAIL
grep -q 'dessert-torch load FAILED' "$T/log" && [ "$(mode)" = "-rw-r--r--" ] && ok "load failure logged, nothing opened" || bad "load failure not handled"
rm "$G/kmod/dessert-torch.ko"; run
[ ! -f "$T/insmod" ] && grep -q 'dessert-torch.ko missing' "$T/log" && ok "missing module logged" || bad "missing module not handled"

grep -q '^  dessert_torch_load$' "$ROOT/usb/hook.sh" && ok "hook.sh calls it" || bad "hook.sh does not call dessert_torch_load"
grep -q 'build_torch.sh' "$ROOT/tools/build_kmods.sh" && ok "build_kmods.sh builds it" || bad "build_kmods.sh does not build dessert-torch"
M=$ROOT/updater-app/AndroidManifest.xml
sed -n '/android:name=".FlashlightTile"/,/<\/service>/p' "$M" > "$T/tile"
grep -q 'android:enabled="false"' "$T/tile" && grep -q 'BIND_QUICK_SETTINGS_TILE' "$T/tile" && grep -q 'action.QS_TILE' "$T/tile" &&
  ok "tile: disabled by default, only SystemUI binds it" || bad "tile manifest entry"
grep -q 'FlashlightTile.sync(c)' "$ROOT/updater-app/src/org/dessert86/updater/BootReceiver.java" && ok "BootReceiver enables the tile" || bad "BootReceiver does not sync the tile"
grep -q '"/sys/class/leds/white:torch"' "$ROOT/updater-app/src/org/dessert86/updater/FlashlightTile.java" && ok "tile uses white:torch" || bad "tile LED path"

[ "$fails" = 0 ] && echo TORCH_HOST_TEST_PASS || { echo TORCH_HOST_TEST_FAIL; exit 1; }
