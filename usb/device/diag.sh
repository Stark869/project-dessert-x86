#!/system/bin/sh
# diag.sh BOOT -- what a report needs to judge cameras, rotation and tablet mode of an IPU3 2-in-1: logs/boot-N/tablet.txt.
# Service dessert_tabletdiag (usb/hook.sh), 75 seconds after the start.
G=/postinstall/dessert
L=$G/logs/boot-${1:-0}
[ -d "$L" ] || exit 0

show() { echo; echo "== $1"; shift; "$@" 2>&1; }                 # show TITLE COMMAND...
names() { for _f in "$@"; do [ ! -r "$_f" ] || echo "$_f: $(cat "$_f")"; done; }
only() { _what=$1 _lines=$2; shift 2; "$@" 2>&1 | grep -iE "$_what" | head -n "$_lines"; }       # only PATTERN LINES COMMAND...

{
  show "laptop" names /sys/class/dmi/id/sys_vendor /sys/class/dmi/id/product_name
  show "camera devices" ls -l /dev/media* /dev/v4l-subdev* /dev/video*
  show "their names" names /sys/class/video4linux/*/name
  show "camera programs" only 'camera|ipu3-webcam|surface-webcam' 40 ps -A -o PID,NAME,ARGS
  show "ipu3-webcam --probe" $G/device/ipu3-webcam --probe
  show "Android's cameras" only . 250 dumpsys media.camera
  show "sensors in the kernel" names /sys/bus/iio/devices/iio:device*/name
  show "which way up, and the tablet switch, now" $G/device/dessert-autorotate --read
  show "Android's sensors" only . 120 dumpsys sensorservice
  show "switches (SW_TABLET_MODE)" only 'add device|name:|SW_' 80 getevent -lp
  show "Android's input devices" only 'tablet|SW_|Device [0-9]+:|  Name:|Sources:' 120 dumpsys input
  show "rotation: Android's own is on" settings get system accelerometer_rotation
  show "rotation: set to" settings get system user_rotation
  show "rotation: screen" only 'rotation|orientation' 20 dumpsys window displays
} > "$L/tablet.txt"
