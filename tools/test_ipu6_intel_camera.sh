#!/bin/sh
# Host test for usb/installer/bin/ipu6-intel-camera.sh (dry run: detection only) and the ov02c10 case of ipu6hal-camera.sh.
# A fake sysfs like the Galaxy Book4 Pro 960XGK (Meteor Lake 8086:7d19, OVTI02C1 bound to ov02c10, panel front).
#   tools/test_ipu6_intel_camera.sh          prints IPU6_INTEL_CAMERA_TEST_PASS
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail() { echo "test_ipu6_intel_camera: FAIL: $*" >&2; [ ! -f "$T/log" ] || cat "$T/log" >&2; exit 1; }
L=$ROOT/usb/installer/bin/ipu6-intel-camera.sh
[ -f "$L" ] || fail "no $L"
sh -n "$L" || fail "syntax"

G=$T/g; S=$T/sys
mkdir -p "$G/ipu6pub" "$G/installer/ipu6hal" "$S/class/dmi/id" "$S/bus/pci/devices/0000:00:05.0" "$S/devices/i2c/i2c-OVTI02C1:00/physical_location" \
  "$S/bus/i2c/devices" "$S/class/video4linux/v4l-subdev7" "$S/drivers/ov02c10"
echo pack > "$G/ipu6pub/root.tgz"; echo wrap > "$G/installer/ipu6hal/ipu6hal-camera.sh"
cp "$ROOT/usb/installer/ipu6hal/intel-sensors.txt" "$G/installer/ipu6hal/"
cp "$ROOT/usb/hwdetect.sh" "$G/hwdetect.sh"
echo 960XGK > "$S/class/dmi/id/product_name"
echo 0x8086 > "$S/bus/pci/devices/0000:00:05.0/vendor"; echo 0x7d19 > "$S/bus/pci/devices/0000:00:05.0/device"
D=$S/devices/i2c/i2c-OVTI02C1:00
ln -s "$D" "$S/bus/i2c/devices/i2c-OVTI02C1:00"
ln -s "$S/drivers/ov02c10" "$D/driver"
echo front > "$D/physical_location/panel"
echo "ov02c10 3-0036" > "$S/class/video4linux/v4l-subdev7/name"; ln -s "$D" "$S/class/video4linux/v4l-subdev7/device"
echo 'alias acpi*:OVTI02C1:* ov02c10' > "$T/modules.alias"
: > "$G/dessert.cfg"
run() { rm -f "$T/log"; DESSERT_G=$G DESSERT_SYSFS_ROOT=$S DESSERT_MODALIAS=$T/modules.alias DESSERT_INTELCAM_LOG=$T/log DESSERT_INTELCAM_DRYRUN=1 sh "$L" 7; }

run
grep -q "platform: ipu6epmtl 0000:00:05.0 8086:7d19 Meteor Lake" "$T/log" || fail "platform not found"
grep -q "sensor ov02c10 (OVTI02C1): bound ov02c10, entity ov02c10 3-0036, facing front, Intel profile ov02c10-uf" "$T/log" || fail "sensor line"
grep -q "dry run: .*ipu6hal-camera.sh --sensor ov02c10 /dev/media0 channel:camera0" "$T/log" || fail "not started on camera0"

echo CAMERA_INTEL_PUBLIC=0 > "$G/dessert.cfg"; run; grep -q "off (CAMERA_INTEL_PUBLIC=0)" "$T/log" || fail "CAMERA_INTEL_PUBLIC=0 ignored"
: > "$G/dessert.cfg"
echo "Latitude 7320 Detachable" > "$S/class/dmi/id/product_name"; run; grep -q "its own camera bridge" "$T/log" || fail "7320 not skipped"
echo 960XGK > "$S/class/dmi/id/product_name"
rm "$D/driver"; run; grep -q "no sensor to start" "$T/log" || fail "unbound sensor started"
ln -s "$S/drivers/ov02c10" "$D/driver"
echo 0x4e19 > "$S/bus/pci/devices/0000:00:05.0/device"; run; grep -q "not in Intel's IPU6 pack" "$T/log" || fail "Jasper Lake accepted"
echo 0x7d19 > "$S/bus/pci/devices/0000:00:05.0/device"
rm "$G/ipu6pub/root.tgz"; run; grep -q "no .*ipu6pub/root.tgz" "$T/log" || fail "ran without the pack"

# ipu6hal-camera.sh: the ov02c10 case, Intel config folder from IPU6HAL_PLATFORM, no --still (none in Intel's config)
W=$ROOT/usb/installer/ipu6hal/ipu6hal-camera.sh
cmp -s "$W" "$ROOT/tools/ipu6hal/ipu6hal-camera.sh" || fail "the two ipu6hal-camera.sh copies differ"
grep -q '^    ov02c10) W=1920 H=1080 OPTS="--preview 1920x1080 --active 1928x1092" STILL= ;;' "$W" || fail "no ov02c10 case"
grep -q 'CAMERA_CFG_PATH=/etc/camera/$CFGDIR/' "$W" || fail "config folder fixed to ipu6"
grep -q '\[ -n "$STILL" \] && OPTS="$OPTS --still $STILL"' "$W" || fail "--still with an empty STILL"
# hook.sh queues the service only with the pack
grep -q 'service dessert_intelcam /system/bin/sh /postinstall/dessert/installer/bin/ipu6-intel-camera.sh $N' "$ROOT/usb/hook.sh" || fail "no service in hook.sh"
echo IPU6_INTEL_CAMERA_TEST_PASS
