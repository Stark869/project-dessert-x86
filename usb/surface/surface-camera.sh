#!/system/bin/sh
# surface-camera.sh -- the front camera of the Surface Laptop 7 (Intel) as a USB webcam (service dessert_camera in hook.sh).
#
# surface-webcam develops the sensor's raw pictures and writes them to a v4l2loopback device, /dev/video42. Android's service for USB webcams
# only takes a camera that looks like one in /sys: a "device" of a USB interface with the driver uvcvideo, and the USB descriptors of the
# device, which say what picture sizes there are. A loopback device has neither, so a copy of its folder that has them is put over it.
#
# Tests: tools/test_surface_camera.sh, with ROOT as a made-up /.
model=$(cat ${ROOT:-}/sys/class/dmi/id/product_name 2>/dev/null)
case $model in
  'Latitude 7320 Detachable'|'Surface Pro 8')     # these have a program of their own, off unless CAMERA_BRIDGE=1
    . ${ROOT:-}/postinstall/dessert/dessert.cfg
    [ "${CAMERA_BRIDGE:-0}" = 1 ] && exec /system/bin/sh ${ROOT:-}/postinstall/dessert/installer/bin/ipu6-camera-bridge.sh "$1"
    exit 0;;
  *[Ss][Uu][Rr][Ff][Aa][Cc][Ee]*) ;;
  *) exit 0;;
esac
[ -e ${ROOT:-}/dev/media0 ] || exit 0             # no camera interface, or its driver found no sensor

DESSERT=${ROOT:-}/postinstall/dessert
CAMERA=${ROOT:-}/dev/video42
echo "surface-camera: $model, $(date)"

[ -e $CAMERA ] || insmod $DESSERT/kmod/v4l2loopback.ko video_nr=42 card_label="Surface Webcam" exclusive_caps=1
[ -e $CAMERA ] || { echo "surface-camera: no $CAMERA, v4l2loopback did not load"; exit 1; }
for device in ${ROOT:-}/dev/video* ${ROOT:-}/dev/media* ${ROOT:-}/dev/v4l-subdev*; do
  [ -e $device ] || continue
  chown cameraserver:camera $device; chmod 666 $device; chcon u:object_r:video_device:s0 $device
done

# usb/                    the USB device: descriptors
# usb/interface/          uevent, descriptors
# usb/interface/video42/  a copy of the real folder; device -> the interface
REAL=${ROOT:-}/sys/devices/virtual/video4linux/video42
USB=${ROOT:-}/data/local/tmp/fake_sys/usb
if [ -d $REAL ] && ! grep -q " /sys/devices/virtual/video4linux/video42 " ${ROOT:-}/proc/mounts; then
  mkdir -p $USB/interface/video42
  for file in $REAL/*; do [ -f $file ] && cat $file > $USB/interface/video42/${file##*/}; done 2>/dev/null
  ln -sfn $USB/interface $USB/interface/video42/device
  cp $DESSERT/surface/fake_uvc_desc.bin $USB/descriptors
  cp $DESSERT/surface/fake_uvc_desc.bin $USB/interface/descriptors
  cat > $USB/interface/uevent <<EOF
DRIVER=uvcvideo
PRODUCT=408/4052/100
TYPE=239/2/1
INTERFACE=14/1/0
MODALIAS=usb:v0408p4052d0100dcEFdsc02dp01ic0Eisc01ip00in00
EOF
  chmod -R a+rX ${USB%/*} ${USB%/fake_sys/*}
  mount -o bind $USB/interface/video42 $REAL || echo "surface-camera: cannot put the USB look over $REAL"
fi

if ! pidof surface-webcam > /dev/null; then
  nohup $DESSERT/surface/surface-webcam ${ROOT:-}/dev/media0 ${ROOT:-}/dev/video0 $CAMERA > ${ROOT:-}/data/local/tmp/surface-webcam.log 2>&1 &
  sleep 1                                         # it has to write a first picture before anybody can read
fi

# Android looked for cameras before this one was there
killall -9 android.hardware.camera.provider-usb-service.android-desktop cameraserver 2>/dev/null
echo "surface-camera: started"
