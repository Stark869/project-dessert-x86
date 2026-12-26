#!/bin/bash
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"
# usb/surface/surface-camera.sh on a made-up Surface: folders instead of /sys, /dev and /data, and scripts instead of the commands.
#   tools/test_surface_camera.sh          (SHELL_UNDER_TEST=mksh for Android's kind of shell)
set -u
HERE=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT=$HERE/usb/surface/surface-camera.sh
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
failed=0
is() { if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: '$2' instead of '$3'"; failed=1; fi; }

R=$T/root
D=$R/postinstall/dessert
V=$R/sys/devices/virtual/video4linux/video42
mkdir -p "$T/bin"; export T R
for name in insmod mount killall chown chcon nohup; do printf '#!/bin/sh\necho "%s $*" >> $T/calls\n' $name > "$T/bin/$name"; done
echo '[ -e $T/no-module ] || : > $R/dev/video42' >> "$T/bin/insmod"
printf '#!/bin/sh\n[ -e $T/running ]\n' > "$T/bin/pidof"
printf '#!/bin/sh\n:\n' > "$T/bin/sleep"
chmod +x "$T"/bin/*; export PATH=$T/bin:$PATH
new() { # new MODEL
  rm -rf "$R" "$T/calls" "$T/no-module" "$T/running"; : > "$T/calls"
  mkdir -p "$R"/{dev,proc,sys/class/dmi/id,data/local/tmp} "$D"/{surface,kmod,installer/bin} "$V"
  echo "$1" > "$R/sys/class/dmi/id/product_name"; : > "$R/proc/mounts"; : > "$D/dessert.cfg"
  : > "$R/dev/media0"; : > "$R/dev/video0"; : > "$R/dev/v4l-subdev0"
  echo "Surface Webcam" > "$V/name"; echo 81:42 > "$V/dev"
  cp "$HERE/usb/surface/fake_uvc_desc.bin" "$D/surface/"
}
go() { ROOT=$R ${SHELL_UNDER_TEST:-sh} "$SCRIPT" 7 > "$T/out" 2>&1; }
calls() { cut -d' ' -f1 "$T/calls" | sort -u | xargs; }

new "Latitude 7400"; go; is "another laptop: nothing happens" "$?$(cat "$T/calls" "$T/out")" 0
new "Surface Laptop, 7th Edition"; rm "$R/dev/media0"; go; is "no camera interface: nothing happens" "$?$(cat "$T/calls" "$T/out")" 0
for model in "Surface Pro 8" "Latitude 7320 Detachable"; do
  new "$model"; go; is "$model: left to its own program" "$?$(cat "$T/calls" "$T/out")" 0
done

new "Surface Laptop, 7th Edition"; go
is "it ends well" "$? $(tail -1 "$T/out")" "0 surface-camera: started"
is "the loopback device" "$(grep insmod "$T/calls")" "insmod $D/kmod/v4l2loopback.ko video_nr=42 card_label=Surface Webcam exclusive_caps=1"
is "the devices belong to the camera service" "$(grep -c '^chown cameraserver:camera' "$T/calls") $(stat -c %a "$R/dev/video42")" "4 666"
set -- $(grep '^mount' "$T/calls"); from=${4:-none}
is "the copy is put over the real folder" "$2 $3 ${5:-}" "-o bind $V"
is "the copy says the same" "$(cat "$from/name" "$from/dev" | xargs)" "Surface Webcam 81:42"
# what Android's service for USB webcams follows: video42/device is the interface, its driver, and the descriptors there and above
is "it looks like a USB webcam" "$(grep DRIVER "$from/device/uevent")" DRIVER=uvcvideo
cmp -s "$from/device/descriptors" "$D/surface/fake_uvc_desc.bin" && cmp -s "$from/device/../descriptors" "$D/surface/fake_uvc_desc.bin"
is "with its descriptors" $? 0
is "the program is started" "$(grep '^nohup' "$T/calls")" "nohup $D/surface/surface-webcam $R/dev/media0 $R/dev/video0 $R/dev/video42"
is "the camera services start again, last" "$(tail -1 "$T/calls")" "killall -9 android.hardware.camera.provider-usb-service.android-desktop cameraserver"

echo "x /sys/devices/virtual/video4linux/video42 ext4 rw 0 0" > "$R/proc/mounts"; : > "$T/running"; : > "$T/calls"; go
is "a second time: no second module, mount or program" "$(calls)" "chcon chown killall"

new "Surface Laptop, 7th Edition"; : > "$T/no-module"; go
is "no loopback device: it says so and stops" "$? $(grep -c 'did not load' "$T/out") $(calls)" "1 1 insmod"

[ $failed = 0 ] && echo SURFACE_CAMERA_TEST_PASS || echo SURFACE_CAMERA_TEST_FAIL
exit $failed
