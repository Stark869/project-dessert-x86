#!/system/bin/sh
# ipu3-camera.sh BOOT -- make webcams out of the cameras of an IPU3 laptop (Skylake, Kaby Lake). Service dessert_ipu3cam, usb/hook.sh.
#
# For each camera: one ipu3-webcam (kernel/ipu3cam) that turns its raw frames into a picture, one v4l2loopback device from /dev/video42 on
# that the picture is written to, and files that make Android's USB camera HAL believe a USB webcam is behind it. Front cameras come
# first: apps that do not ask take the first one. Everything is written to logs/boot-N/ipu3-camera.txt.
G=/postinstall/dessert
HERE=${0%/*}; [ -d "$HERE" ] || HERE=$G/device
L=$G/logs/boot-${1:-0}; [ -d "$L" ] || L=/data/local/tmp
WEBCAM=$HERE/ipu3-webcam
USB=/data/local/tmp/fake_sys_ipu3
FIRST=42

exec >> "$L/ipu3-camera.txt" 2>&1
echo "=== ipu3-camera $(date)"
finish() { echo "$*"; exit 0; }

[ ! -f $G/dessert.cfg ] || eval "$(grep -E '^CAMERA[A-Za-z0-9_]*=[A-Za-z0-9_.-]*$' $G/dessert.cfg)"
[ "$CAMERA" != 0 ] || finish "switched off (CAMERA=0 in dessert.cfg)"
[ -x "$WEBCAM" ] || finish "$WEBCAM is missing"

# look_for_cameras SECONDS: CAMERAS = one line for each camera whose parts all have a driver, as ipu3-webcam --probe prints it
look_for_cameras() {
  _left=$1
  while CAMERAS=$("$WEBCAM" --probe 2>/dev/null); [ -z "$CAMERAS" ] && [ "$_left" -gt 0 ]; do
    sleep 1; _left=$((_left - 1))
  done
}

# A sensor whose driver came before the driver of its power chip was given up on: let the drivers try again.
SENSORS='INT3477=ov8858 INT3479=ov5670 INT347A=ov8865 INT347E=ov7251 INT33BE=ov5693 OVTI='
retry_drivers() {
  RETRIED=
  for _entry in $SENSORS; do
    _driver=${_entry#*=}
    for _dev in /sys/bus/i2c/devices/i2c-${_entry%%=*}*; do
      _name=${_dev##*/}
      [ -e "$_dev" ] && [ ! -e "$_dev/driver" ] && [ "${_name%-VCM}" = "$_name" ] || continue     # -VCM: the lens
      RETRIED=1
      _to=/sys/bus/i2c/drivers_probe
      if [ -n "$_driver" ]; then
        modprobe -q "$_driver" 2>/dev/null
        [ ! -e "/sys/bus/i2c/drivers/$_driver/bind" ] || _to=/sys/bus/i2c/drivers/$_driver/bind
      fi
      if echo "$_name" > "$_to"; then echo "$_name had no driver: tried again"; else echo "$_name still has no driver (${_driver:-unknown})"; fi
    done
  done
}

# A TPS68470 camera PMIC with no driver means the kernel has no board data for this laptop ("No board-data found for
# this model"): nothing can power the sensors. Save the ACPI tables that describe the camera wiring (DSDT and SSDTs, as
# hex text: the report skips binary files and subfolders) so board data can be written (kernel/dell5290_camera). Once
# per boot folder; never other tables (MSDM holds the Windows product key). CAMERA_ACPI_DUMP=0 in dessert.cfg = off.
ipu3_acpi_dump() {
  [ "${CAMERA_ACPI_DUMP:-1}" = 0 ] && return 0
  _pmic=
  for _d in ${IPU3_SYS:-/sys}/bus/i2c/devices/i2c-INT3472:*; do [ -e "$_d" ] && [ ! -e "$_d/driver" ] && _pmic=${_d##*/}; done
  [ -n "$_pmic" ] || return 0
  ls $L/acpi-DSDT.txt >/dev/null 2>&1 && return 0
  _n=0
  for _t in ${IPU3_SYS:-/sys}/firmware/acpi/tables/DSDT ${IPU3_SYS:-/sys}/firmware/acpi/tables/SSDT*; do
    [ -r "$_t" ] || continue
    od -An -v -tx1 "$_t" > "$L/acpi-${_t##*/}.txt" 2>/dev/null && _n=$((_n + 1))
  done
  echo "$_pmic (TPS68470) has no driver: $_n ACPI table(s) saved as acpi-DSDT.txt, acpi-SSDT*.txt for its board data"
}

# is_rear LINE (of --probe): what the firmware says, or else what kind of sensor it is
is_rear() {
  case "$1" in
    *orientation=0*) return 1;;
    *orientation=1*) return 0;;
    ov8858*|ov8865*|ov13858*) return 0;;
  esac
  return 1
}

# loopback COUNT LABELS NUMBERS ONES
loopback() {
  # one that is there with too few devices (Surface script, an earlier start) has to go
  if grep -q '^v4l2loopback ' /proc/modules && [ ! -e /dev/video$((FIRST + $1 - 1)) ]; then rmmod v4l2loopback; fi
  for _ko in $G/kmod/v4l2loopback.ko $HERE/v4l2loopback.ko $G/surface/v4l2loopback.ko; do
    grep -q '^v4l2loopback ' /proc/modules && return 0
    [ -f "$_ko" ] || continue
    insmod "$_ko" devices=$1 video_nr=$3 exclusive_caps=$4 card_label="$2" && echo "$_ko: $1 device(s) from /dev/video$FIRST on"
  done
  grep -q '^v4l2loopback ' /proc/modules
}

# usb_webcam NUMBER PRODUCT front|back NAME: what the HAL reads about /dev/videoNUMBER in /sys. It follows .../device from there to the USB
# interface, and one folder up to the USB device, so there is a folder for each of them.
usb_webcam() {
  _video=/sys/devices/virtual/video4linux/video$1
  _usb=$USB/video$1/usb_dev
  _node=$_usb/intf/video4linux/video$1
  [ -d $_video ] || { echo "video$1 is missing"; return 1; }
  mkdir -p $_node $_usb/physical_location
  for _f in $_video/*; do [ ! -f "$_f" ] || cat "$_f" > "$_node/${_f##*/}"; done 2>/dev/null
  rm -f $_node/device; ln -s $_usb/intf $_node/device

  while read -r _f _text; do echo "$_text" > $_usb/$_f; done <<EOF
idVendor 0408
idProduct $2
manufacturer Built-in
product $4
removable fixed
physical_location/panel $3
physical_location/lid yes
physical_location/dock no
physical_location/vertical_position center
physical_location/horizontal_position center
EOF
  _upper=$(echo $2 | tr a-f A-F)
  cat > $_usb/intf/uevent <<EOF
DRIVER=uvcvideo
PRODUCT=408/${2#0}/100
TYPE=239/2/1
INTERFACE=14/1/0
MODALIAS=usb:v0408p${_upper}d0100dcEFdsc02dp01ic0Eisc01ip00in00
EOF
  # the sizes and formats of a webcam, with this product number (bytes 10 and 11, the lower one first)
  _template=$G/surface/fake_uvc_desc.bin
  if [ -f $_template ]; then
    { head -c 10 $_template; printf "\\$(printf %o 0x${2#??})\\$(printf %o 0x${2%??})"; tail -c +13 $_template; } > $_usb/descriptors
    ln -sf ../descriptors $_usb/intf/descriptors
  fi
  chmod -R a+rX $USB/video$1
  grep -q " $_video " /proc/mounts || mount -o bind $_node $_video
  echo "video$1: USB webcam 0408:$2, $3, $4"
}

# Lamps flicker with the mains. Where it has 60 Hz: most of the Americas, and a few countries in Asia.
mains() {
  case "$(getprop persist.sys.timezone)" in
    America/Argentina*|America/Buenos_Aires|America/Montevideo|America/Santiago|America/Asuncion|America/La_Paz) echo 50;;
    America/Cayenne|America/Guyana|America/Paramaribo|America/Nuuk|America/Godthab) echo 50;;
    America/*|US/*|Canada/*|Pacific/Honolulu|Asia/Manila|Asia/Riyadh|Asia/Seoul|Asia/Taipei) echo 60;;
    *) echo 50;;
  esac
}

# run_webcam LOG ARGUMENTS...: for ever; it ends when a camera disappears or something unexpected happens
run_webcam() {
  _log=$1; shift
  while :; do
    "$WEBCAM" "$@" >> "$_log" 2>&1
    echo "ipu3-webcam ended ($?), again in 3 seconds" >> "$_log"
    sleep 3
  done
}

# A sensor that streams but stays black at full exposure and gain (the bridge logs "mean R/G/B 0-2 ... sw 8.00") has a covered lens or
# no analog power. Save the camera's GPIO, pad, regulator and clock state once, while it still streams. CAMERA_POWER_LOG=0 = off.
ipu3_power_log() {
  [ -e $L/camera-power.txt ] && return 0
  # saved inside the loop, at once: the next log line can be 10 s away, after the camera app has closed
  tail -n +1 -f "$1" 2>/dev/null | while read -r _l; do
    case "$_l" in
      *"frames "[0-9][0-9]*": mean R/G/B "[0-2]/[0-2]/[0-2]" "*" sw 8.00 "*) ipu3_power_state $2 > $L/camera-power.txt 2>&1
        echo "$2: black picture at full gain, power state saved as camera-power.txt"; break;;
    esac
  done
}
ipu3_power_state() {
  _d=${IPU3_DBG:-/data/local/tmp/ipu3dbg}
  [ -n "$IPU3_DBG" ] || { mkdir -p $_d && mount -t debugfs none $_d; }
  echo "=== $1 streams black at full gain: camera power state"
  for _f in ${IPU3_SYS:-/sys}/bus/i2c/devices/i2c-INT34*/power/runtime_status ${IPU3_SYS:-/sys}/class/leds/*privacy*/brightness; do
    [ -r "$_f" ] && echo "$_f: $(cat "$_f")"
  done
  echo "== gpio"; grep -E '^gpiochip|INT34|avdd|dvdd|reset|powerdown|clk-enable|privacy' $_d/gpio
  echo "== regulators"; cat $_d/regulator/regulator_summary
  echo "== clocks"; grep -iE 'enable|INT34' $_d/clk/clk_summary
  for _f in $_d/pinctrl/*/pins; do [ -r "$_f" ] && { echo "== pads ${_f#$_d/pinctrl/}"; cat "$_f"; }; done
  [ -n "$IPU3_DBG" ] || { umount $_d && rmdir $_d; }
}

# --- start ---

look_for_cameras 20
retry_drivers
[ -z "$RETRIED" ] || look_for_cameras 10
echo "drivers:"
for _d in /sys/bus/i2c/devices/i2c-INT347* /sys/bus/i2c/devices/i2c-INT33BE*; do
  [ ! -e "$_d" ] || echo "  ${_d##*/}: $(basename "$(readlink "$_d/driver")" 2>/dev/null)"
done
echo "cameras:"; echo "${CAMERAS:-  none}"
ipu3_acpi_dump
[ -n "$CAMERAS" ] || finish "no camera with a driver for every part, see hwdetect.txt, '== mipi cameras'"

# front cameras first
ORDERED=$(for _side in front rear; do
  echo "$CAMERAS" | while read -r _line; do
    if is_rear "$_line"; then _is=rear; else _is=front; fi
    [ $_is != $_side ] || echo "$_line"
  done
done)
COUNT=0 NAMES= NUMBERS= ONES=
while read -r _sensor _; do
  NAMES=$NAMES,Camera_$((COUNT + 1))_$_sensor NUMBERS=$NUMBERS,$((FIRST + COUNT)) ONES=$ONES,1
  COUNT=$((COUNT + 1))
done <<EOF
$ORDERED
EOF
loopback $COUNT ${NAMES#,} ${NUMBERS#,} ${ONES#,} || finish "ERROR: v4l2loopback is not loaded"
sleep 1

for _node in /dev/video* /dev/media* /dev/v4l-subdev*; do
  [ -e "$_node" ] || continue
  chown cameraserver:camera "$_node"; chmod 0666 "$_node"; chcon u:object_r:video_device:s0 "$_node"
done 2>/dev/null
rm -rf $USB
mkdir -p $USB; chmod 0755 $USB /data/local/tmp

FLICKER=${CAMERA_FLICKER:-$(mains)}
echo "lamps flicker with $FLICKER Hz"
_n=0 FRONT=0 REAR=0
while read -r _sensor _rest; do
  if is_rear "$_sensor $_rest"; then _panel=back _name=rear _same=$REAR REAR=$((REAR + 1)); else _panel=front _name=front _same=$FRONT FRONT=$((FRONT + 1)); fi
  [ $_same = 0 ] || _name=$_name$_same
  usb_webcam $((FIRST + _n)) $(printf %04x $((0x4052 + _n))) $_panel "Built-in $_name camera ($_sensor)"
  eval "_turn=\${CAMERA_ROTATE_$_sensor:-auto} _mirror=\${CAMERA_MIRROR_$_sensor}"
  [ "$_mirror" = 1 ] && _mirror=--mirror || _mirror=
  set -- --sensor $_sensor --out /dev/video$((FIRST + _n)) --name $_name --rotate $_turn --flicker $FLICKER --debug-dir $L $_mirror
  echo "$_name: ipu3-webcam $*"
  run_webcam $L/camera-$_name.txt "$@" &
  _n=$((_n + 1))
done <<EOF
$ORDERED
EOF

if [ "$CAMERA_POWER_LOG" != 0 ]; then
  for _c in $([ $FRONT = 0 ] || echo front; [ $REAR = 0 ] || echo rear); do
    touch $L/camera-$_c.txt
    ipu3_power_log $L/camera-$_c.txt $_c &
  done
fi

# Android looked for cameras before these were there. Init starts both again.
sleep 2
for _hal in $(ps -A -o NAME 2>/dev/null | grep '^android\.hardware\.camera\.provider' | sort -u); do
  killall $_hal && echo "$_hal starts again"
done
killall cameraserver 2>/dev/null
echo "=== ipu3-camera: $COUNT camera(s)"
wait
