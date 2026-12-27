#!/bin/sh
# Who draws: the part of usb/hook.sh between "# --- software rendering for GPUs" and "# --- end software rendering ---", with a pretended /sys and
# /new, and the lines of vendor/build.prop that go with it.
# Run: sh tools/test_gpu_select.sh
set -u
HOOK=$(cd "$(dirname "$0")/.." && pwd)/usb/hook.sh
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
failed=0 checks=0
is() { # WHAT WANTED GOT
  checks=$((checks + 1))
  if [ "$2" = "$3" ]; then echo "ok   $1: $3"; return; fi
  echo "FAIL $1: \"$3\" instead of \"$2\""; failed=$((failed + 1))
  [ ! -s "$T/log" ] || sed 's/^/     /' "$T/log"
}
part() { sed -n "/$1/,/$2/p" "$HOOK" > "$T/$3"; [ -s "$T/$3" ] || { echo "FAIL not found in hook.sh: $1"; exit 1; }; }
part '^# --- software rendering for GPUs' '^# --- end software rendering ---' gpu.sh
part '^CPUPERF=0$' '^if .*CPUPERF=1; fi$' cpu.sh
part '^DROP=' '^} > \/tmp\/vendor.build.prop' prop.sh
sed -i "s,/new/vendor/build.prop,$T/google.prop,g; s,/tmp/vendor.build.prop,$T/our.prop,g" "$T/prop.sh"

# What the part uses of the system. Google's files have the checksums hook.sh knows, unless NEW_BUILD names one of them.
VK_1=5c687450523ea9ed9e8d4d9cc98ef4fef6c8d592d46db4bf425ad571dc6f7c73
VK_2=1fd3a1230c4bbd3815d958d305548b7dd2d74f6ad84e7dfa6f96819352dfa5b3      # Google's build 17068098
log() { echo "$*" >> "$T/log"; }
sleep() { :; }
mount() { echo "$*" >> "$T/mounts"; [ "${NO_MOUNT:-0}" = 0 ]; }
sha256sum() {
  case $1 in
    */"${NEW_BUILD:-none}") echo "0000  $1" ;;
    */libminigbm_gralloc.so) echo "d48536951fd0e9643e71a5c8843e90833ce3e212e182782185470e2fbbfad673  $1" ;;
    */libgbm.so) echo "64a0f2537a5917822cb3f538dc74229e7ccf4ca45a30265bb97f742678ba294e  $1" ;;
    */vulkan.intel.so) echo "${VK:-$VK_1}  $1" ;;
    *) command sha256sum "$@" ;;
  esac
}
G=$T/stick NEWROOT=$T/new
mkdir -p "$G/patched" "$NEWROOT/vendor/lib64/hw"
touch "$NEWROOT/vendor/lib64/libgbm.so" "$NEWROOT/vendor/lib64/libminigbm_gralloc.so" "$NEWROOT/vendor/lib64/hw/vulkan.intel.so"
. "$T/gpu.sh"

chip() { case $1 in      # vendor class device, as in /sys/bus/pci/devices
  intel) echo 0x8086 0x030000 0x9a49 ;; haswell) echo 0x8086 0x030000 0x0416 ;; broadwell) echo 0x8086 0x030000 0x1616 ;;
  arrowlake) echo 0x8086 0x030000 0x7d51 ;; lunarlake) echo 0x8086 0x030000 0x64a0 ;;
  amd) echo 0x1002 0x030000 0x1638 ;; nvidia) echo 0x10de 0x030200 0x1f91 ;;
esac; }
computer() { # "CHIP..." "DRIVER...", the driver of card0, card1 ...
  rm -rf "$T/sys" "$T/log" "$T/mounts"; SYSFS=$T/sys; mkdir -p "$SYSFS/class/drm" "$SYSFS/bus/pci/devices"
  i=0
  for c in $1; do
    p=$SYSFS/bus/pci/devices/0000:0$i:00.0; mkdir -p "$p"; i=$((i + 1))
    chip $c | { read -r v k d; echo $v > "$p/vendor"; echo $k > "$p/class"; echo $d > "$p/device"; }
  done
  i=0
  for d in $2; do
    mkdir -p "$SYSFS/drivers/$d" "$SYSFS/class/drm/card$i/device" "$SYSFS/class/drm/card$i-eDP-1"
    ln -s "$SYSFS/drivers/$d" "$SYSFS/class/drm/card$i/device/driver"; i=$((i + 1))
  done
}
on_stick() { rm -f "$G"/patched/*; for f in $*; do echo x > "$G/patched/$f"; done; }

echo "--- is Google's graphics driver of use? 1 = no"
while IFS='|' read -r wanted chips drivers setting; do
  computer "$chips" "$drivers"; GPU_SOFTWARE=${setting:-auto} GPU_SW=x
  dessert_gpu_decide 3
  is "${chips:-no chip}, driver ${drivers:-none}${setting:+, GPU_SOFTWARE=$setting}" $wanted "$GPU_SW"
done <<'LIST'
0|intel|i915
0|intel|xe
0|intel|simpledrm
1|haswell|i915
1|broadwell|i915
1|broadwell|simpledrm
0|intel amd|i915 amdgpu
1|amd|amdgpu
1|amd|simpledrm amdgpu
0|amd|simpledrm
0|amd|
1|nvidia|nouveau
0||vkms
1|intel|i915|1
0|amd|amdgpu|0
LIST

echo "--- which of Google's files are replaced (gralloc gbm vulkan), and is it still software rendering after that?"
swap() { # WHAT WANTED
  rm -f "$T/log" "$T/mounts"; touch "$T/mounts"; GPU_SW=1; dessert_gpu_enable
  is "$1" "$2" "$(for f in libminigbm_gralloc.so lib64/libgbm.so vulkan.intel.so; do grep -q "$f" "$T/mounts" && printf '1 ' || printf '0 '; done; echo $GPU_SW)"
}
computer nvidia nouveau
ALL="libgbm.amdgpu.so libminigbm_gralloc.amdgpu.so vulkan.swiftshader.so"
on_stick; swap "an old stick without our files" "0 0 0 0"
on_stick $ALL; swap "all there" "1 1 1 1"
VK=$VK_2; swap "Google's second driver we know" "1 1 1 1"; VK=
NEW_BUILD=vulkan.intel.so; swap "new Google build, other driver" "1 1 0 0"
NEW_BUILD=libminigbm_gralloc.so; swap "new Google build, other gralloc" "0 1 1 0"
NEW_BUILD=libgbm.so; swap "new Google build, other libgbm: works without" "1 0 1 1"; NEW_BUILD=
NO_MOUNT=1; swap "the files cannot be put in place" "1 1 1 0"; NO_MOUNT=0
on_stick libgbm.amdgpu.so libminigbm_gralloc.amdgpu.so; swap "no SwiftShader" "1 1 0 0"

echo "--- the driver that takes its place: in fact, and as GPU_VK says"
while IFS='|' read -r wanted chips drivers files setting build; do
  computer "$chips" "$drivers"; touch "$T/mounts"; on_stick $ALL $(for f in $files; do echo vulkan.$f.so; done)
  GPU_VULKAN=${setting:-auto} NEW_BUILD=${build:-} GPU_SW=1 GPU_VK=
  dessert_gpu_enable
  got=$(sed -n 's,.*/patched/vulkan\.\([a-z]*\)\.so .*,\1,p' "$T/mounts")
  is "$chips, driver $drivers, there is${files:+ $files and} swiftshader${setting:+, GPU_VULKAN=$setting}${build:+, new Google build}" "$wanted $wanted" "${got:-none} $GPU_VK"
done <<'LIST'
swiftshader|amd|amdgpu|
radv|amd|amdgpu|radv
radv|amd|amdgpu|radv hasvk
swiftshader|amd|amdgpu|radv|swiftshader
radv|amd|amdgpu|radv|radv
none|amd|amdgpu|radv||vulkan.intel.so
swiftshader|nvidia|nouveau|radv
swiftshader|haswell|i915|radv
hasvk|haswell|i915|radv hasvk
hasvk|broadwell|i915|radv hasvk
swiftshader|broadwell|simpledrm|radv hasvk
swiftshader|intel|i915|radv hasvk
hasvk|intel|i915|radv hasvk|hasvk
swiftshader|haswell|i915|radv hasvk|swiftshader
none|haswell|i915|radv hasvk||vulkan.intel.so
LIST
GPU_VULKAN=auto NEW_BUILD=

echo "--- full speed for the processor when it does the drawing"
for c in "1 swiftshader 1" "1 hasvk 0" "1 radv 1" "0 - 0"; do
  set -- $c; is "GPU_SW=$1, $2" $3 "$(GPU_SW=$1 GPU_VK=${2#-} CPU_PERFORMANCE=0; . "$T/cpu.sh"; echo $CPUPERF)"
done

echo "--- Vulkan or OpenGL for the desktop"
echo "... DESSERT_RADV_GFX_QUEUES=2 ..." > "$T/two-queues.so"; echo "..." > "$T/one-queue.so"
for c in "vulkan radv two-queues auto" "gl radv one-queue auto" "gl radv missing auto" "gl swiftshader two-queues auto" "gl hasvk two-queues auto" \
         "gl radv two-queues gl" "vulkan radv one-queue vulkan"; do
  set -- $c; is "$2 with $3, GPU_UI=$4" $1 "$(GPU_UI=$4; dessert_gpu_ui $2 "$T/$3.so")"
done

echo "--- vendor/build.prop"
prop() { # LINES_OF_GOOGLE'S: ours, with the GPU_... settings of now
  printf '%s\n' "$@" > "$T/google.prop"; rm -f "$T/our.prop"
  (DENSITY= DEVICE_MODEL= DEVICE_SERIAL=; . "$T/prop.sh") 2>/dev/null
}
value() { sed -n "s/^$1=//p" "$T/our.prop" | tr '\n' ' '; }      # all of them, if there is more than one
COLOUR=vendor.hwc.drm.enable_color_pipeline
GOOGLE="$COLOUR=true ro.hwui.use_vulkan=true vendor.hwc.use_log_gamma_lut=true debug.renderengine.backend=skiaglthreaded"
computer amd amdgpu; GPU_ARL=0
GPU_SW=1 GPU_UI_IS=gl; prop $GOOGLE
is "AMD: no colour pipeline, amdgpu refuses it" "false " "$(value $COLOUR)"
is "AMD, OpenGL: apps" "false " "$(value ro.hwui.use_vulkan)"
is "AMD, OpenGL: SurfaceFlinger" "skiaglthreaded " "$(value debug.renderengine.backend)"
is "AMD: pixels without alpha tricks, no overlays" "2 0 " "$(value ro.surface_flinger.default_composition_pixel_format)$(value vendor.hwc.drm.use_overlay_planes)"
GPU_UI_IS=vulkan; prop $GOOGLE
is "AMD, Vulkan: apps and SurfaceFlinger" "true true " "$(value ro.hwui.use_vulkan)$(value debug.renderengine.vulkan)"
is "AMD, Vulkan: SurfaceFlinger chooses the rest" "" "$(value debug.renderengine.backend)$(value debug.renderengine.graphite)"
computer intel i915; GPU_SW=0 GPU_UI_IS=; prop $GOOGLE
is "Intel: apps as Google has it" "true " "$(value ro.hwui.use_vulkan)"
is "Intel: pixels as Google has it" "" "$(value ro.surface_flinger.default_composition_pixel_format)"
is "Intel, i915: no colour pipeline, for Night Light" "false " "$(value $COLOUR)"
NIGHTLIGHT_FIX=0; prop $GOOGLE; unset NIGHTLIGHT_FIX
is "Intel, i915, NIGHTLIGHT_FIX=0: as Google has it" "true " "$(value $COLOUR)"

echo "--- Arrow Lake: two files of its own"
arl() { rm -f "$T/mounts"; touch "$T/mounts"; dessert_arl_gralloc; echo "$GPU_ARL $(grep -c '\.arl\.so' "$T/mounts")" > "$T/arl"; }
on_stick libminigbm_gralloc.arl.so libgbm.arl.so
computer arrowlake i915; arl; is "with i915" "0 0" "$(cat "$T/arl")"
computer lunarlake xe; arl; is "Lunar Lake" "0 0" "$(cat "$T/arl")"
computer arrowlake xe; GPU_SW=1; arl; is "software rendering" "0 0" "$(cat "$T/arl")"; GPU_SW=0
NEW_BUILD=libminigbm_gralloc.so; arl; is "new Google build" "0" "$(cut -d' ' -f1 "$T/arl")"; NEW_BUILD=
rm -f "$T/log"; arl; is "Arrow Lake with xe" "1 2" "$(cat "$T/arl")"
is "... and the log says so" 1 "$(grep -c 'Arrow Lake graphics: gralloc .* replaced' "$T/log")"
prop ro.vendor.hwc.use_overlay_planes=false $COLOUR=true
is "... overlays and colours" "true 0 false " "$(value ro.vendor.hwc.use_overlay_planes)$(value vendor.hwc.drm.use_overlay_planes)$(value $COLOUR)"

if [ $failed = 0 ]; then echo "GPU_SELECT_TEST_PASS ($checks checks)"; else echo "$failed of $checks failed"; exit 1; fi
