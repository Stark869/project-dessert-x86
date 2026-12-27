#!/bin/sh
# Shell unit test of the Night Light step in usb/hook.sh (i915 with the GPU drawing: colour pipeline off, colour mode not
# forced, overlay planes off unless HWC_OVERLAYS=1; NIGHTLIGHT_FIX=0 keeps Google's values). Runs the marked block of hook.sh
# on Google's vendor build.prop lines, the way hook.sh writes /new/vendor/build.prop. Prints NIGHT_LIGHT_TEST_PASS.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/nightlight.XXXXXX"); trap 'rm -rf "$T"' EXIT
sed -n '/^# --- night light (i915) ---/,/^# --- end night light ---/p' "$HERE/../usb/hook.sh" > "$T/block.sh"
[ -s "$T/block.sh" ] || { echo "FAIL: marker block not found in hook.sh"; exit 1; }
grep -q '^dessert_night_light_drop$' "$HERE/../usb/hook.sh" || { echo "FAIL: hook.sh never calls dessert_night_light_drop"; exit 1; }
grep -q '^  dessert_night_light_props$' "$HERE/../usb/hook.sh" || { echo "FAIL: hook.sh never writes the Night Light props"; exit 1; }
fails=0
log() { echo "$*" >> "$T/log"; }
dessert_gpu_cards() { echo "card1 $CARD"; }
. "$T/block.sh"
# What Google's /vendor/build.prop has (build 17068098), plus a line that must survive.
cat > "$T/vendor.prop" <<'EOF'
vendor.hwc.drm.enable_color_pipeline=true
vendor.hwc.drm.force_color_mode=13
vendor.hwc.use_log_gamma_lut=true
ro.vendor.hwc.use_overlay_planes=true
ro.foo=1
EOF
run() { # CARD GPU_SW [VAR=value ...]
  CARD=$1; GPU_SW=$2; shift 2; unset NIGHTLIGHT_FIX HWC_OVERLAYS; for a in "$@"; do eval "$a"; done
  rm -f "$T/log"; DROP='^ro.boot.hypervisor.protected_vm.supported='
  dessert_night_light_drop
  { grep -v -E "$DROP" "$T/vendor.prop"; dessert_night_light_props; } > "$T/out"
}
has() { grep -qx "$1" "$T/out"; }
check() { if eval "$2"; then echo "ok - $1"; else echo "FAIL: $1"; sed 's/^/  out: /' "$T/out"; sed 's/^/  log: /' "$T/log" 2>/dev/null; fails=$((fails+1)); fi; }

run i915 0
check "i915: colour pipeline off, once" 'has vendor.hwc.drm.enable_color_pipeline=false && [ "$(grep -c "^vendor.hwc.drm.enable_color_pipeline=" "$T/out")" = 1 ]'
check "i915: colour mode 13 no longer forced" '! grep -q "^vendor.hwc.drm.force_color_mode=" "$T/out"'
check "i915: overlay planes off, once" 'has ro.vendor.hwc.use_overlay_planes=false && [ "$(grep -c "^ro.vendor.hwc.use_overlay_planes=" "$T/out")" = 1 ]'
check "i915: other lines kept" 'has ro.foo=1 && has vendor.hwc.use_log_gamma_lut=true'
check "i915: logged" 'grep -q "night light: i915 colour pipeline off.*overlay planes off" "$T/log"'
run i915 0 HWC_OVERLAYS=1
check "HWC_OVERLAYS=1 keeps Google's overlay planes" 'has ro.vendor.hwc.use_overlay_planes=true && has vendor.hwc.drm.enable_color_pipeline=false && grep -q "HWC_OVERLAYS=1" "$T/log"'
run i915 0 NIGHTLIGHT_FIX=0
check "NIGHTLIGHT_FIX=0 keeps Google's values" 'cmp -s "$T/vendor.prop" "$T/out" && grep -q "NIGHTLIGHT_FIX=0" "$T/log"'
run i915 1
check "software rendering (GPU_SW=1): untouched here" 'cmp -s "$T/vendor.prop" "$T/out"'
run xe 0
check "xe (Google's driver has real colour pipelines): untouched" 'cmp -s "$T/vendor.prop" "$T/out" && [ ! -s "$T/log" ]'
run amdgpu 0
check "amdgpu: untouched here" 'cmp -s "$T/vendor.prop" "$T/out"'

[ "$fails" = 0 ] && echo NIGHT_LIGHT_TEST_PASS || { echo "$fails check(s) failed"; exit 1; }
