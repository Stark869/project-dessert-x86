#!/bin/sh
# hook.sh dessert_nvidia_sleep (a second NVIDIA GPU without a driver may power off), on a fake /sys. Prints NVIDIA_SLEEP_TEST_PASS.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd); H=$ROOT/usb/hook.sh
T=$(mktemp -d "${TMPDIR:-/tmp}/nvsleep.XXXXXX"); trap 'rm -rf "$T"' EXIT
sed -n '/^# --- NVIDIA sleep/,/^# --- end NVIDIA sleep ---/p' "$H" > "$T/fn.sh"; [ -s "$T/fn.sh" ] || { echo "FAIL: block not found"; exit 1; }
FAILS=0; check() { if eval "$2"; then echo "ok - $1"; else echo "FAIL: $1"; FAILS=$((FAILS + 1)); fi; }
log() { echo "$*" >> "$T/log"; }
. "$T/fn.sh"
dev() { # PATH VENDOR CLASS DRIVER|-
  mkdir -p "$1/power"; echo "$2" > "$1/vendor"; echo "$3" > "$1/class"; echo on > "$1/power/control"
  [ "$4" = - ] || { mkdir -p "$T/drv/$4"; : > "$T/drv/$4/unbind"; ln -s "$T/drv/$4" "$1/driver"; }
  ln -s "$1" "$SYSFS/bus/pci/devices/${1##*/}"
}
mk() { # IGPU_DRIVER NVIDIA_DRIVER: a hybrid laptop
  rm -rf "$T/sys" "$T/drv" "$T/snd" "$T/logs" "$T/log"; SYSFS=$T/sys; DEVSND=$T/snd; mkdir -p "$SYSFS/bus/pci/devices" "$DEVSND"
  mkdir -p "$T/logs/boot-1" "$T/logs/boot-2" "$T/logs/boot-3"; : > "$T/log"
  R=$SYSFS/devices/pci0000:00; UP=$R/0000:00:01.0
  dev "$R/0000:00:02.0" 0x8086 0x030000 "$1"; dev "$UP" 0x8086 0x060400 pcieport
  NV=$UP/0000:01:00.0; dev "$NV" 0x10de 0x030000 "$2"; echo 0 > "$NV/boot_vga"
  AU=$UP/0000:01:00.1; dev "$AU" 0x10de 0x040300 snd_hda_intel; mkdir -p "$AU/sound/card1"
  dev "$R/0000:00:1f.3" 0x8086 0x040300 snd_hda_intel_pch
  : > "$DEVSND/controlC0"; : > "$DEVSND/controlC1"; : > "$DEVSND/pcmC1D3p"; : > "$DEVSND/hwC1D0"
}
pc() { cat "$1/power/control"; }
untouched() { [ "$(pc $NV)$(pc $AU)$(pc $UP)" = ononon ] && [ ! -s "$T/drv/snd_hda_intel/unbind" ] && [ -e "$DEVSND/controlC1" ] && [ ! -e "$T/logs/boot-2/nvidia-sleep-on" ]; }
mk i915 -; dessert_nvidia_sleep auto "$T/logs" 2
check "GPU, its audio and the port above may sleep" "[ \$(pc $NV)\$(pc $AU)\$(pc $UP) = autoautoauto ]"
check "the NVIDIA audio function is unbound, by its address" "grep -qx '0000:01:00.1' '$T/drv/snd_hda_intel/unbind'"
check "its sound nodes go, the laptop's own stay" "[ \"\$(ls $DEVSND)\" = controlC0 ]"
check "the Intel GPU and sound card are not touched" "[ \$(pc $R/0000:00:02.0)\$(pc $R/0000:00:1f.3) = onon ] && [ ! -s '$T/drv/snd_hda_intel_pch/unbind' ]"
check "the boot is marked" "[ -f '$T/logs/boot-2/nvidia-sleep-on' ]"
: > "$T/logs/boot-2/boot-completed"; echo on > "$NV/power/control"; dessert_nvidia_sleep auto "$T/logs" 3
check "after a finished start it runs again" "[ \$(pc $NV) = auto ]"
mk i915 -; : > "$T/logs/boot-1/nvidia-sleep-on"; dessert_nvidia_sleep auto "$T/logs" 2
check "after a start that did not finish: off" "untouched && [ -f '$T/logs/boot-2/nvidia-sleep-off' ]"
: > "$T/logs/boot-2/boot-completed"; dessert_nvidia_sleep auto "$T/logs" 3
check "and it stays off on later starts" "[ \$(pc $NV) = on ] && [ -f '$T/logs/boot-3/nvidia-sleep-off' ]"
dessert_nvidia_sleep 1 "$T/logs" 3; check "NVIDIA_SLEEP=1 tries again" "[ \$(pc $NV) = auto ]"
mk i915 -; dessert_nvidia_sleep 0 "$T/logs" 2; check "NVIDIA_SLEEP=0: untouched" untouched
mk i915 -; echo 1 > "$NV/boot_vga"; dessert_nvidia_sleep auto "$T/logs" 2; check "the NVIDIA GPU that drives the screen: untouched" untouched
mk - -; dessert_nvidia_sleep auto "$T/logs" 2; check "no other GPU with a driver: untouched" untouched
mk i915 nouveau; dessert_nvidia_sleep auto "$T/logs" 2; check "NVIDIA GPU with a driver: untouched, nothing logged" "untouched && [ ! -s '$T/log' ]"
mk amdgpu -; dessert_nvidia_sleep auto "$T/logs" 2; check "AMD + NVIDIA laptop" "[ \$(pc $NV) = auto ]"
check "dessert.cfg documents NVIDIA_SLEEP" "grep -q '^#NVIDIA_SLEEP=0' '$ROOT/usb/dessert.cfg'"
[ $FAILS = 0 ] && { echo NVIDIA_SLEEP_TEST_PASS; exit 0; }
echo "$FAILS FAILED"; exit 1
