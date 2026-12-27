#!/bin/sh
# test_ipu3_camera.sh [SCRIPT] -- usb/device/ipu3-camera.sh in a made-up system: a Latitude 5290 with both cameras, whose rear sensor first
# has no driver. Checks the loopback devices, the USB webcams shown to Android and how ipu3-webcam is started. KEEP=FOLDER keeps the result.
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT=${1:-$ROOT/usb/device/ipu3-camera.sh}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
FAILED=0
check() { if eval "$2"; then echo "PASS $1"; else echo "FAIL $1"; FAILED=1; fi; }

run() { # CONFIG ZONE: a new system in $T/r, the script's log in $T/r/log
  rm -rf "$T/r"; mkdir -p "$T/r" "$T/bin"; R=$T/r
  G=$R/postinstall/dessert
  mkdir -p $G/logs/boot-3 $G/device $G/kmod $G/surface $R/dev $R/proc $R/data/local/tmp $R/sys/bus/i2c/drivers/ov8858 $R/sys/bus/i2c/drivers/ov5670
  for d in INT3479:00 INT3477:00 INT3477:00-VCM; do mkdir -p $R/sys/bus/i2c/devices/i2c-$d; done
  ln -s ../../drivers/ov5670 $R/sys/bus/i2c/devices/i2c-INT3479:00/driver
  : > $R/sys/bus/i2c/drivers/ov8858/bind; : > $R/proc/modules; : > $R/proc/mounts; : > $R/dev/media0; : > $R/dev/video0; : > $R/dev/v4l-subdev0
  printf "$1" > $G/dessert.cfg; echo "$2" > $R/zone; : > $G/kmod/v4l2loopback.ko
  cp "$ROOT/usb/surface/fake_uvc_desc.bin" $G/surface/
  cat > $G/device/ipu3-webcam <<EOF
#!/bin/sh
if [ "\$1" = --probe ]; then
  grep -q INT3477 $R/sys/bus/i2c/drivers/ov8858/bind && echo "ov8858 10-0010 orientation=1 rotation=180 lens=dw9714 10-000c modes=3264x2448 nodes=a,b,c"
  echo "ov5670 10-0036 orientation=0 rotation=180 lens=- modes=2592x1944 nodes=d,e,f"
else echo "\$*" >> $R/started; exec sleep 100; fi
EOF
  cat > "$T/bin/stub" <<EOF
#!/bin/sh
echo "\${0##*/} \$*" >> $R/calls
case \${0##*/} in
  insmod) echo "v4l2loopback 1 0" > $R/proc/modules
     for a in "\$@"; do case \$a in video_nr=*) for n in \$(echo \${a#*=} | tr , ' '); do
       : > $R/dev/video\$n; mkdir -p $R/sys/devices/virtual/video4linux/video\$n
       echo 81:\$n > $R/sys/devices/virtual/video4linux/video\$n/dev; echo Camera > $R/sys/devices/virtual/video4linux/video\$n/name; done;; esac; done;;
  getprop) cat $R/zone;;
  ps) echo NAME; echo android.hardware.camera.provider-V1; echo init;;
esac
EOF
  chmod +x "$T/bin/stub" $G/device/ipu3-webcam
  for s in insmod rmmod modprobe mount chcon chown getprop ps killall sleep; do
    [ $s = sleep ] || ln -sf stub "$T/bin/$s"
  done
  sed "s#/dev/\(video\|media\|v4l\)#$R/dev/\1#g; s#/\(sys\|proc\|postinstall\|data\)/#$R&#g" "$SCRIPT" > $G/device/ipu3-camera.sh
  (cd "$T" && PATH=$T/bin:$PATH exec setsid timeout -s KILL 60 sh $G/device/ipu3-camera.sh 3) & PID=$!
  _t=0; until grep -q '^=== ipu3-camera.*camera(s)' $G/logs/boot-3/ipu3-camera.txt 2>/dev/null || ! kill -0 $PID 2>/dev/null || [ $_t = 40 ]; do sleep 0.5; _t=$((_t + 1)); done
  kill -KILL -- -$(ps -o sid= -p $PID | tr -d ' ') 2>/dev/null || kill $PID 2>/dev/null; wait $PID 2>/dev/null
  U=$R/data/local/tmp/fake_sys_ipu3
}

run 'CAMERA_ROTATE_ov8858=90\nCAMERA_MIRROR_ov5670=1\nPATH=/nowhere\n' America/New_York
LOG=$G/logs/boot-3/ipu3-camera.txt
[ -z "$KEEP" ] || { rm -rf "$KEEP"; cp -a $R "$KEEP"; }
check "the rear sensor's driver tried again, not the lens" '[ "$(cat $R/sys/bus/i2c/drivers/ov8858/bind)" = i2c-INT3477:00 ]'
check "two loopback devices, front first" 'grep -q "insmod .*devices=2 video_nr=42,43 exclusive_caps=1,1 card_label=Camera_1_ov5670,Camera_2_ov8858" $R/calls'
check "front camera started" 'grep -qE -- "--sensor ov5670 --out $R/dev/video42 --name front --rotate auto --flicker 60 --debug-dir $G/logs/boot-3 --mirror *$" $R/started'
check "rear camera started" 'grep -qE -- "--sensor ov8858 --out $R/dev/video43 --name rear --rotate 90 --flicker 60 --debug-dir $G/logs/boot-3 *$" $R/started'
check "front webcam" '[ "$(cat $U/video42/usb_dev/idVendor $U/video42/usb_dev/idProduct $U/video42/usb_dev/physical_location/panel | tr "\n" " ")" = "0408 4052 front " ]'
check "rear webcam" '[ "$(cat $U/video43/usb_dev/idProduct $U/video43/usb_dev/physical_location/panel $U/video43/usb_dev/product | tr "\n" " ")" = "4053 back Built-in rear camera (ov8858) " ]'
check "its descriptors" '[ "$(od -An -tx1 -j8 -N4 $U/video43/usb_dev/intf/descriptors | tr -d " ")" = 08045340 ] && [ $(wc -c < $U/video43/usb_dev/descriptors) = $(wc -c < "$ROOT/usb/surface/fake_uvc_desc.bin") ]'
check "its uevent" 'grep -qx "MODALIAS=usb:v0408p4053d0100dcEFdsc02dp01ic0Eisc01ip00in00" $U/video43/usb_dev/intf/uevent && grep -qx PRODUCT=408/4053/100 $U/video43/usb_dev/intf/uevent'
check "the way back from the video device" '[ -f $U/video42/usb_dev/intf/video4linux/video42/device/uevent ] && [ "$(cat $U/video42/usb_dev/intf/video4linux/video42/dev)" = 81:42 ]'
check "shown in /sys" 'grep -q "mount -o bind $U/video42/usb_dev/intf/video4linux/video42 $R/sys/devices/virtual/video4linux/video42" $R/calls'
check "Android looks again" 'grep -q "killall android.hardware.camera.provider-V1" $R/calls && grep -q "killall cameraserver" $R/calls'
run 'CAMERA=0\n' Europe/Lisbon
check "CAMERA=0" '[ ! -e $R/started ] && ! grep -q insmod $R/calls 2>/dev/null'
run '' America/Montevideo
check "50 Hz in Uruguay" 'grep -q -- "--flicker 50" $R/started'
[ $FAILED = 0 ] && echo IPU3_CAMERA_TEST_PASS || { echo IPU3_CAMERA_TEST_FAIL; exit 1; }
