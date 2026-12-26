#!/bin/sh
# hook.sh's "built-in webcam as front camera" block on fake USB devices (real UVC descriptor layouts), no root, no mounts.
#   sh tools/test_webcam_front.sh      prints WEBCAM_FRONT_TEST_PASS
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
HOOK=${HOOK:-$ROOT/usb/hook.sh}
T=$(mktemp -d "${TMPDIR:-/tmp}/webcam.XXXXXX") || exit 1
trap 'rm -rf "${T:?}"' EXIT
fails=0; n=0; K=0
ok() { n=$((n + 1)); echo "ok - $1"; }
bad() { n=$((n + 1)); fails=$((fails + 1)); echo "FAIL: $1"; sed 's/^/  log: /' "$R/log" 2>/dev/null; }
sed -n '/^# --- built-in webcam as front camera/,/^# --- end built-in webcam as front camera ---/p' "$HOOK" > "$T/block.sh"
[ -s "$T/block.sh" ] || { echo "FAIL: marker block not found in hook.sh"; exit 1; }
log() { echo "$*" >> "$R/log"; }
mount() { [ "${MOUNT_FAIL:-0}" = 0 ] && cp "$2" "$3"; }
TMPDIR=$T
. "$T/block.sh"

cat > "$T/desc.py" <<'PY'
# desc.py OUT VID:PID FUNCTION...   FUNCTION = FORMAT:WxH[,WxH...][+FORMAT:...]  (mjpg yuyv grey h264): one camera's USB descriptors
import struct, sys
GUID = {'yuyv': b'YUY2', 'grey': b'L8  '}
TAIL = bytes.fromhex('00001000800000aa00389b71')
def intf(num, alt, sub): return bytes([9, 4, num, alt, 1, 14, sub, 0, 0])
vid, pid = (int(x, 16) for x in sys.argv[2].split(':'))
out = struct.pack('<BBHBBBBHHHBBBB', 18, 1, 0x200, 0xef, 2, 1, 64, vid, pid, 1, 1, 2, 0, 1)
body, num = b'', 0
for f in sys.argv[3:]:
    body += bytes([8, 11, num, 2, 14, 3, 0, 0]) + intf(num, 0, 1) + bytes([13, 36, 1, 0, 1, 0, 0, 0, 0, 0, 0, 1, num + 1])
    body += intf(num + 1, 0, 2)
    for i, fmt in enumerate(f.split('+'), 1):
        name, sizes = fmt.split(':')
        sizes = [tuple(map(int, s.split('x'))) for s in sizes.split(',')]
        if name == 'mjpg':
            body += bytes([11, 36, 6, i, len(sizes), 1, 1, 0, 0, 0, 0]); ft = 7
        elif name == 'h264':
            body += bytes([28, 36, 16, i, len(sizes)]) + b'H264' + TAIL + bytes([16, 1, 0, 0, 0, 0, 0]); ft = 17
        else:
            body += bytes([27, 36, 4, i, len(sizes)]) + GUID[name] + TAIL + bytes([16, 1, 0, 0, 0, 0]); ft = 5
        for j, (w, h) in enumerate(sizes, 1):
            body += bytes([30, 36, ft, j, 0]) + struct.pack('<HHIIIIBI', w, h, 1, 1, w * h * 2, 333333, 1, 333333)
    body += intf(num + 1, 1, 2) + bytes([7, 5, 0x81, 5, 0, 4, 1]); num += 2
body += bytes([9, 4, num, 0, 0, 255, 0, 0, 0])
out += struct.pack('<BBHBBBBB', 9, 2, 9 + len(body), num + 1, 1, 0, 0x80, 250) + body
open(sys.argv[1], 'wb').write(out)
PY
cam() { # PORT VID:PID REMOVABLE NAME FUNCTION...
  _d=$SYSFS/bus/usb/devices/$1; mkdir -p "$_d/$1:1.0"
  echo "${2%:*}" > "$_d/idVendor"; echo "${2#*:}" > "$_d/idProduct"; echo "$3" > "$_d/removable"; echo "$4" > "$_d/product"; echo 0e > "$_d/$1:1.0/bInterfaceClass"
  _i=$2; shift 4; python3 -I "$T/desc.py" "$_d/descriptors" "$_i" "$@"
}
fresh() { # CHASSIS PRODUCT: a new laptop in its own folder
  K=$((K + 1)); R=$T/case$K; SYSFS=$R/sys; NEWROOT=$R/new; TABLE=$NEWROOT/vendor/etc/camera/internal_usb_camera_info.txtpb
  mkdir -p "$SYSFS/class/dmi/id" "$SYSFS/bus/pci/devices/0000:00:14.0" "$SYSFS/bus/usb/devices/1-9/1-9:1.0" "${TABLE%/*}"
  echo "$1" > "$SYSFS/class/dmi/id/chassis_type"; echo "$2" > "$SYSFS/class/dmi/id/product_name"
  echo 0x8086 > "$SYSFS/bus/pci/devices/0000:00:14.0/vendor"; echo 0x9d2f > "$SYSFS/bus/pci/devices/0000:00:14.0/device"
  echo e0 > "$SYSFS/bus/usb/devices/1-9/1-9:1.0/bInterfaceClass"   # Bluetooth, not a camera
  printf 'use_hardware_jpeg_decoder: true\ncamera_modules {\n  key: "0408:4052" # Quanta YHVA-5\n  value {\n    facing: FACING_FRONT\n  }\n}' > "$TABLE"
  cp "$TABLE" "$R/table.orig"
}
added() { # NAME VID:PID WxH
  dessert_webcam_front
  if [ "$(grep -c FACING_FRONT "$TABLE")" = 2 ] && grep -q "^  key: \"$2\"" "$TABLE" && grep -q "^        right: ${3%x*}\$" "$TABLE" &&
     grep -q "^        bottom: ${3#*x}\$" "$TABLE" && [ "$(tr -cd '{' < "$TABLE" | wc -c)" = "$(tr -cd '}' < "$TABLE" | wc -c)" ] &&
     grep -q "webcam: $2 .*is the front camera now" "$R/log"; then ok "$1"; else bad "$1"; fi
}
kept() { # NAME LOGTEXT
  dessert_webcam_front
  if cmp -s "$TABLE" "$R/table.orig" && grep -q -- "$2" "$R/log"; then ok "$1"; else bad "$1"; fi
}
C=mjpg:1920x1080,1280x720,640x480+yuyv:640x480

fresh 10 "Modern 15 B7M"; cam 1-6 30c9:0042 fixed "HD Webcam" $C
added "built-in webcam that is not in the table becomes the front camera" 30c9:0042 1920x1080
head -c "$(wc -c < "$R/table.orig")" "$TABLE" > "$R/head"; cmp -s "$R/head" "$R/table.orig" && ok "Google's own entries are unchanged" || bad "Google's entries changed"
grep -q 'height: 1.5188' "$TABLE" && ok "sensor height follows the picture's shape" || bad "physical size"
fresh 10 X; cam 1-6 0408:4052 fixed "Quanta" $C
kept "a listed webcam: nothing to do" "0408:4052 is in Google's table"
fresh 10 X; cam 1-6 30c9:0042 fixed Cam $C; cam 1-7 0408:4052 fixed Quanta $C
kept "an unlisted one beside a listed one: never two front cameras" "is in Google's table"
fresh 10 X; cam 1-2 046d:0825 removable "Logitech" $C
kept "a plugged-in webcam stays external" "046d:0825 plugged in"
fresh 10 X; cam 1-2 046d:0825 removable "Logitech" $C; cam 1-6 30c9:0042 fixed Cam $C
added "plugged-in and built-in webcam: the built-in one" 30c9:0042 1920x1080
fresh 10 X; cam 1-6 30c9:0042 unknown Cam $C
added "laptop whose firmware does not say fixed" 30c9:0042 1920x1080
fresh 10 X; cam 1-2.3 046d:0825 unknown Logi $C
kept "the same behind a hub (dock, monitor): not touched" "not known to be built in"
fresh 3 X; cam 1-6 046d:0825 unknown Logi $C
kept "desktop PC: not touched" "not known to be built in"
fresh 10 X; cam 1-2 046d:0825 unknown Logi $C; cam 1-6 30c9:0042 fixed Cam $C
added "one fixed, one unknown: the fixed one" 30c9:0042 1920x1080
fresh 10 X; cam 1-2 046d:0825 unknown Logi $C; cam 1-6 30c9:0042 unknown Cam $C
kept "two that could be it: not touched" "cannot tell which is the front camera: 046d:0825 30c9:0042"
fresh 31 X; cam 1-5 0bda:5555 fixed "USB Camera Front" $C; cam 1-6 0bda:5556 fixed "USB Camera" mjpg:3264x2448
added "tablet with two cameras, one named front" 0bda:5555 1920x1080
fresh 31 X; cam 1-5 0bda:5555 fixed "UVC" $C; cam 1-6 0bda:5556 fixed "Rear Camera" mjpg:3264x2448
added "tablet with two cameras, one named rear" 0bda:5555 1920x1080
fresh 10 X; cam 1-6 13d3:56eb fixed "IR Camera" mjpg:640x480; cam 1-7 13d3:56ea fixed "HD Camera" $C
added "infrared camera with its own id is not chosen" 13d3:56ea 1920x1080
fresh 10 X; cam 1-6 04f2:b6d0 fixed "Integrated Camera" $C grey:640x360
added "colour and infrared under one id, infrared grey (the HAL cannot use it)" 04f2:b6d0 1920x1080
fresh 10 X; cam 1-6 04f2:b6d0 fixed "Integrated Camera" $C yuyv:640x360
kept "the same, but the HAL could take the infrared picture for the front camera: not touched" "has 2 cameras under one USB id"
fresh 10 X; cam 1-6 04f2:b6d0 fixed "Old VGA" yuyv:640x480,320x240
added "640x480 webcam without MJPG" 04f2:b6d0 640x480
fresh 10 X; cam 1-6 04f2:b6d0 fixed "IR" yuyv:340x340
kept "only a 340x340 infrared camera: not touched" "no usable picture (340x340)"
fresh 10 X; cam 1-6 04f2:b6d0 fixed "Cam" h264:3840x2160+mjpg:1280x720
added "H.264 sizes do not count (the HAL cannot use them)" 04f2:b6d0 1280x720
fresh 10 X; cam 1-6 04f2:b6d0 fixed 'Bad" } name { $(touch '"$T"'/pwned) `id`' $C
added "a strange product name cannot break the table" 04f2:b6d0 1920x1080
[ ! -e "$T/pwned" ] && ok "and runs nothing" || bad "product name executed"
fresh 10 X; cam 1-6 04f2:b6d0 fixed Cam $C; printf '%s' 'Cam\n}\n"x' > "$SYSFS/bus/usb/devices/1-6/product"
added "nor can a backslash-n in it (awk would make it a new line)" 04f2:b6d0 1920x1080
fresh 10 X; cam 1-6 04f2:b6d0 fixed Cam $C; printf 'Cam\n} "x"\n' > "$SYSFS/bus/usb/devices/1-6/product"
added "nor a real line break" 04f2:b6d0 1920x1080
fresh 10 X; cam 1-6 04f2:b6d0 fixed Cam $C; D=$SYSFS/bus/usb/devices/1-6/descriptors; head -c 60 "$D" > "$R/cut"; cp "$R/cut" "$D"
kept "cut-off descriptors: not touched" "no usable picture (0x0)"
fresh 10 X; cam 1-6 04f2:b6d0 fixed Cam $C; : > "$SYSFS/bus/usb/devices/1-6/descriptors"
kept "no descriptors: not touched" "no usable picture (0x0)"
fresh 10 X
kept "no webcam" "no built-in USB webcam"
fresh 32 "Latitude 7320 Detachable"; cam 1-6 30c9:0042 fixed Cam $C
kept "Latitude 7320 Detachable: its bridge has the front camera" "camera bridge"
fresh 32 "Surface Pro 8"; cam 1-6 30c9:0042 fixed Cam $C
kept "Surface: the same" "camera bridge"
fresh 32 "X"; cam 1-6 30c9:0042 fixed Cam $C; echo 0x9d32 > "$SYSFS/bus/pci/devices/0000:00:14.0/device"
kept "IPU3 laptop: the same" "IPU3 camera bridge"
fresh 10 X; cam 1-6 30c9:0042 fixed Cam $C; WEBCAM_FRONT=0
kept "WEBCAM_FRONT=0" "WEBCAM_FRONT=0"; unset WEBCAM_FRONT
fresh 10 X; cam 1-6 30c9:0042 fixed Cam $C; MOUNT_FAIL=1
kept "a failed mount is reported, Google's table stays" "NOT added"; MOUNT_FAIL=0
fresh 10 X; cam 1-6 30c9:0042 fixed Cam $C; mv "$TABLE" "$R/moved"; dessert_webcam_front
[ ! -e "$TABLE" ] && [ ! -e "$R/log" ] && ok "image without the table: nothing happens" || bad "missing table"

grep -qx dessert_webcam_front "$HOOK" && ok "hook.sh calls it" || bad "hook.sh never calls dessert_webcam_front"
[ "$(grep -nx dessert_webcam_front "$HOOK" | cut -d: -f1)" -gt "$(grep -n 'USB camera: pictures decoded by the processor' "$HOOK" | cut -d: -f1)" ] \
  && ok "after the non-Intel copy of the table (so both changes stay)" || bad "order with the JPEG decoder change"
[ "$fails" = 0 ] && { echo "WEBCAM_FRONT_TEST_PASS ($n checks)"; exit 0; }
echo "$fails of $n FAILED"; exit 1
