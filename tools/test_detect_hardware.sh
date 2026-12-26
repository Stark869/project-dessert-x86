#!/bin/sh
# tools/detect_hardware.sh on made-up computers.   sh tools/test_detect_hardware.sh
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
failed=0
is() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: '$2' instead of '$3'"; failed=1; fi; }
# the build scripts have set -eu as well
. "$ROOT/tools/detect_hardware.sh"
SYSROOT=$T/pc
lsblk() { cat "$T/disks"; }
lspci() { :; }

pc() { # pc MAKER FAMILY VERSION NAME
  rm -rf "$T/pc"; mkdir -p "$T/pc/proc" "$T/pc/sys/class/dmi/id" "$T/pc/drivers/i915" "$T/pc/drivers/xe" "$T/pc/drivers/amdgpu" "$T/pc/drivers/nouveau"
  : > "$T/disks"
  cd "$T/pc/sys/class/dmi/id"
  echo "$1" > sys_vendor; echo "$2" > product_family; echo "$3" > product_version; echo "$4" > product_name
  cd "$ROOT"
  printf 'processor\t: 0\nmodel name\t: Intel(R) Core(TM) i5-8250U CPU @ 1.60GHz\nflags\t\t: fpu sse2 avx avx2 bmi1\n' > "$T/pc/proc/cpuinfo"
}
card() { # card NUMBER VENDOR DRIVER [SCREEN]
  drm=$T/pc/sys/class/drm; mkdir -p "$drm/card$1/device" "$drm/card$1-eDP-1" "$drm/card$1-HDMI-A-1"
  echo "$2" > "$drm/card$1/device/vendor"; ln -s "$T/pc/drivers/$3" "$drm/card$1/device/driver"
  echo disconnected > "$drm/card$1-HDMI-A-1/status"; : > "$drm/card$1-HDMI-A-1/modes"
  if [ -n "${4:-}" ]; then echo connected > "$drm/card$1-eDP-1/status"; printf '%s\n800x600\n' "$4" > "$drm/card$1-eDP-1/modes"
  else echo disconnected > "$drm/card$1-eDP-1/status"; : > "$drm/card$1-eDP-1/modes"; fi
}

model() { pc "$1" "$2" "$3" "$4"; detect_host_hardware; is "model: $5" "$DETECTED_DEVICE_MODEL" "$5"; }
model LENOVO "IdeaPad Slim 5 14IMH9" "IdeaPad Slim 5 14IMH9" 83DA "Lenovo IdeaPad Slim 5 14IMH9"
model "Dell Inc." Latitude None "Latitude 5300" "Dell Latitude 5300"
model HP "HP ENVY Laptop" "System Version" "HP ENVY Laptop 13-aq0xxx" "HP ENVY Laptop 13-aq0xxx"
model HP "103C_5335KV G=N L=CON B=HP S=PAV X=Null " Type1ProductConfigId "HP Pavilion Notebook " "HP Pavilion Notebook"
model "Microsoft Corporation" "Surface Laptop" 1.0 "Surface Laptop 7" "Microsoft Surface Laptop 7"
model "ASUSTeK COMPUTER INC." "Vivobook" 1.0 "Vivobook 15  X1504ZA" "ASUSTeK Vivobook 15 X1504ZA"
model LENOVO None "" 20XW "Lenovo 20XW"
model "Dell Inc." "" 1.0 0A5F "Dell 0A5F"
model "Default Inc." "To be filled by O.E.M." "Default string" "System Product Name" "Default PC"
rm -r "$T/pc/sys/class/dmi"; detect_host_hardware 2> /dev/null; is "model: no names at all" "$DETECTED_DEVICE_MODEL" "Generic x86 PC"

screen() { pc Dell x x x; card 0 0x8086 i915 "$1"; detect_host_hardware; is "screen $1" "$DETECTED_RESOLUTION $DETECTED_DENSITY" "$1 $2"; }
screen 1280x800 140; screen 1366x768 140; screen 1600x900 160; screen 1920x1080 180; screen 1920x1200 180; screen 2256x1504 220
screen 2560x1440 220; screen 2880x1800 240; screen 3840x2160 320
pc Dell x x x; detect_host_hardware; is "no screen" "$DETECTED_RESOLUTION $DETECTED_DENSITY" " 180"

graphics() { detect_host_hardware; is "graphics: $1" "$DETECTED_GPU_VENDOR $DETECTED_GPU_SW $DETECTED_GPU_VK $DETECTED_LOAD_I915" "$2"; }
pc Dell x x x; card 0 0x8086 i915 1920x1080; graphics "Intel" "Intel auto auto auto"; is "  name" "$DETECTED_GPU_NAME" "Intel HD/UHD Graphics"
pc Dell x x x; card 0 0x8086 xe 1920x1080; graphics "Intel with xe" "Intel auto auto auto"; is "  name" "$DETECTED_GPU_NAME" "Intel Xe Graphics / Arc"
pc Dell x x x; card 1 0x1002 amdgpu 1920x1080; graphics "AMD" "AMD auto radv auto"
pc Dell x x x; card 0 0x10de nouveau 1920x1080; graphics "NVIDIA alone" "NVIDIA 1 swiftshader auto"
pc Dell x x x; card 0 0x10de nouveau 1920x1080; card 1 0x8086 i915; graphics "a screen on NVIDIA, next to Intel" "Intel auto auto auto"
pc Dell x x x; card 0 0x8086 i915; card 1 0x1002 amdgpu 1920x1080; graphics "the one with the screen" "AMD auto radv auto"
pc Dell x x x; graphics "none" "Generic/Other auto auto auto"

pc Dell x x x; detect_host_hardware; is "processor" "$DETECTED_CPU_NAME $DETECTED_CPU_AVX $DETECTED_CPU_AVX2" "Intel(R) Core(TM) i5-8250U CPU @ 1.60GHz 1 1"
sed -i 's/ avx2//' "$T/pc/proc/cpuinfo"; detect_host_hardware; is "an older one" "$DETECTED_CPU_AVX $DETECTED_CPU_AVX2" "1 0"
is "  the report warns" "$(print_hardware_report | grep -c 'AVX2 *NO')" 1

printf 'loop0 loop \nsr0 rom sata\nzram0 disk \nsda disk usb\nnvme0n1 disk nvme\nsdb disk sata\n' > "$T/disks"; detect_host_hardware
is "disk: the first inside" "$DETECTED_TARGET_DISK" /dev/nvme0n1
printf 'sda disk usb\n' > "$T/disks"; detect_host_hardware; is "disk: never one on USB" "$DETECTED_TARGET_DISK" ""

# written into our dessert.cfg, and read back as the laptop does
pc 'Evil & Co|"$(touch '"$T"'/ran)`x`\' x x 'Book "14" & more'; card 0 0x1002 amdgpu 2560x1600; detect_host_hardware
cp "$ROOT/usb/dessert.cfg" "$T/cfg"; apply_hardware_config "$T/cfg"
( set +eu; . "$T/cfg"; is "settings are read back" "$DENSITY $RESOLUTION $GPU_SOFTWARE $GPU_VULKAN $LOAD_I915" "220 2560x1600 auto radv auto"
  case $DEVICE_MODEL in *'Book 14 & more') echo "ok   the name is read back";; *) echo "FAIL name: $DEVICE_MODEL"; exit 1;; esac; exit $failed ) || failed=1
is "a name cannot run anything" "$(ls "$T/ran" 2> /dev/null)" ""
is "only these lines changed" "$(diff "$ROOT/usb/dessert.cfg" "$T/cfg" | sed -n 's/^> \([A-Z0-9_]*\)=.*/\1/p' | sort | xargs)" \
  "$(for k in DENSITY DEVICE_MODEL GPU_SOFTWARE GPU_VULKAN LOAD_I915 RESOLUTION; do grep "^$k=" "$T/cfg" | grep -qxFf - "$ROOT/usb/dessert.cfg" || echo $k; done | xargs)"
echo "A=1" > "$T/cfg"; apply_hardware_config "$T/cfg"; is "missing lines are added" "$(wc -l < "$T/cfg")" 7

[ $failed = 0 ] && echo DETECT_HARDWARE_TEST_PASS
exit $failed
