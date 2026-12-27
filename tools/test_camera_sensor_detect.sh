#!/bin/sh
# Shell unit test of the camera sensor report (usb/hwdetect.sh, between "camera sensor detect" markers) on simulated
# laptops: platform from the IPU's PCI id, sensors from ACPI I2C devices + kernel #78's real modules.alias, facing from the
# firmware's _PLD panel, Intel's tuning from usb/installer/ipu6hal/intel-sensors.txt. Prints CAMERA_SENSOR_DETECT_TEST_PASS.
set -u
HERE=$(cd "$(dirname "$0")" && pwd); U=$HERE/../usb
T=$(mktemp -d "${TMPDIR:-/tmp}/camdetect.XXXXXX"); trap 'rm -rf "$T"' EXIT
n=0; fails=0
ok()  { n=$((n+1)); echo "ok   $1"; }
bad() { n=$((n+1)); fails=$((fails+1)); echo "FAIL $1"; }
sed -n '/^# --- camera sensor detect/,/^# --- end camera sensor detect ---/p' "$U/hwdetect.sh" > "$T/f.sh"
[ -s "$T/f.sh" ] || { echo "FAIL: no camera sensor detect block"; exit 1; }
. "$T/f.sh"
DESSERT_SYSFS_ROOT=$T/sys; DESSERT_IPU6_INDEX=$U/installer/ipu6hal/intel-sensors.txt
DESSERT_MODALIAS=$(ls "$U"/modules/lib/modules/*/modules.alias 2>/dev/null | head -n 1)
[ -f "${DESSERT_MODALIAS:-}" ] || { echo "FAIL: no usb/modules modules.alias"; exit 1; }
[ -s "$DESSERT_IPU6_INDEX" ] || { echo "FAIL: no $DESSERT_IPU6_INDEX"; exit 1; }

reset() { rm -rf "$T/sys"; mkdir -p "$T/sys/bus/pci/devices" "$T/sys/bus/i2c/devices" "$T/sys/class/video4linux" "$T/sys/drv"
  pci 0000:00:14.3 a0f0; }   # Wi-Fi, on every laptop
pci() { d=$T/sys/bus/pci/devices/$1; mkdir -p "$d"; echo 0x8086 > "$d/vendor"; echo "0x$2" > "$d/device"
  [ -n "${3:-}" ] && { mkdir -p "$T/sys/drv/$3"; ln -s "$T/sys/drv/$3" "$d/driver"; }; return 0; }
# sensor ACPI_ID BOUND_DRIVER(or -) PANEL(or -) ENTITY(or -)
nsub=0
sensor() { d=$T/sys/bus/i2c/devices/i2c-$1:00; mkdir -p "$d"
  [ "$2" != - ] && { mkdir -p "$T/sys/drv/$2"; ln -s "$T/sys/drv/$2" "$d/driver"; }
  [ "$3" != - ] && { mkdir -p "$d/physical_location"; echo "$3" > "$d/physical_location/panel"; }
  if [ "$4" != - ]; then v=$T/sys/class/video4linux/v4l-subdev$nsub; nsub=$((nsub+1)); mkdir -p "$v"; echo "$4" > "$v/name"; ln -s "$d" "$v/device"; fi
  return 0; }
report() { dessert_report_camera_sensors > "$T/out" 2>&1; }
has() { grep -qF -- "$1" "$T/out"; }

# 1. No camera unit (an AMD laptop, or no MIPI cameras): one line, no error.
reset; report
has "no Intel IPU6/IPU7 camera unit on PCI" && ok "no IPU: says so (USB webcams need none)" || bad "no ipu: $(cat "$T/out")"

# 2. Alder Lake-P laptop, OV02C10 front with the firmware saying front.
reset; pci 0000:00:05.0 465d intel-ipu6; sensor OVTI02C1 ov02c10 front "ov02c10 3-0036"; report
has "platform: Alder Lake-P (8086:465d, 0000:00:05.0, driver intel-ipu6): Intel config folder ipu6ep" && ok "Alder Lake-P: ipu6ep" || bad "adl: $(cat "$T/out")"
has "sensor 1: ov02c10 (ACPI OVTI02C1)" && has "kernel driver: ov02c10, bound: ov02c10" && has 'media entity: "ov02c10 3-0036"' \
  && ok "OV02C10: driver from modules.alias, bound, media entity" || bad "ov02c10: $(cat "$T/out")"
has "facing: front (firmware _PLD panel: front)" && ok "facing from _PLD" || bad "facing: $(cat "$T/out")"
has "Intel tuning: ipu6ep/sensors/ov02c10-uf.xml, module tunings OV02C10_1BG203N3_ADL,OV02C10_1SG204N3_ADL,OV02C10_CIFME14_ADL (the HAL picks" \
  && ok "OV02C10 on Alder Lake: Intel's three module tunings" || bad "tuning: $(cat "$T/out")"
has "coverage: Intel tuning for 1 of 1 sensor(s) on ipu6ep" && has "availableSensors for libcamhal_profile.xml: ov02c10-uf-0,ov02c10-uf-1," \
  && ok "coverage line and the HAL's availableSensors (all 8 ports)" || bad "coverage: $(cat "$T/out")"
[ "$(grep availableSensors "$T/out" | tr ',' '\n' | wc -l)" = 8 ] && ok "8 port entries for one sensor" || bad "ports: $(grep availableSensors "$T/out")"

# 3. Meteor Lake: OV08X40 world-facing with a _PLD of back -> Intel only has -uf for it: used, said so.
reset; pci 0000:00:05.0 7d19 intel-ipu6; sensor OVTI08F4 ov08x40 back "ov08x40 2-0036"; sensor OVTI01A0 ov01a10 front "ov01a10 3-0036"; report
has "Meteor Lake" && has "Intel config folder ipu6epmtl" && ok "Meteor Lake: ipu6epmtl" || bad "mtl: $(cat "$T/out")"
has "facing: rear (firmware _PLD panel: back)" && has "ipu6epmtl/sensors/ov08x40-uf.xml" && ok "rear sensor with only a -uf profile: that one" || bad "ov08x40: $(cat "$T/out")"
has "ipu6epmtl/sensors/ov01a10-uf.xml, module tunings ov01a_1BG101N3_MTL,ov01a_CJFLE21_MTL" && ok "OV01A10 on Meteor Lake: MTL module tunings" || bad "ov01a10: $(cat "$T/out")"
has "coverage: Intel tuning for 2 of 2 sensor(s) on ipu6epmtl" && ok "two sensors covered" || bad "mtl coverage: $(cat "$T/out")"

# 4. OV13B10 with no _PLD: Intel has both -uf and -wf -> user-facing, flagged.
reset; pci 0000:00:05.0 a75d intel-ipu6; sensor OVTI13B1 ov13b10 - "ov13b10 2-0010"; report
has "Raptor Lake" && has "facing: unknown (both profiles: user-facing used) (firmware _PLD panel: none)" && ok "no _PLD, both profiles: flagged" || bad "ov13b10: $(cat "$T/out")"
# HI-556 with no _PLD: Intel has only -uf -> front (guess).
reset; pci 0000:00:05.0 465d intel-ipu6; sensor INT3537 hi556 - "hi556 3-0020"; report
has "sensor 1: hi556 (ACPI INT3537)" && has "facing: front (guess)" && has "ipu6ep/sensors/hi556-uf.xml" && ok "Hi-556 (INT3537): front (guess), Intel's tuning" || bad "hi556: $(cat "$T/out")"

# 5. The sensor's driver did not bind (INT3472 power controller failed, say): still listed, with the reason to look at.
reset; pci 0000:00:05.0 465d intel-ipu6; sensor OVTI02C1 - front -; report
has "kernel driver: ov02c10, bound: no (driver missing" && has "media entity: none (no subdev yet)" && has "Intel tuning: ipu6ep/sensors/ov02c10-uf.xml" \
  && ok "unbound sensor: driver it needs, no entity, tuning still reported" || bad "unbound: $(cat "$T/out")"

# 6. The 7320 (Tiger Lake, OVTI5678 front by ov5675, OVTI8856 rear): Intel's public Tiger Lake config has neither.
reset; pci 0000:00:05.0 9a19 intel-ipu6; sensor OVTI5678 ov5675 front "ov5675 1-0036"; sensor OVTI8856 ov8856 back "ov8856 2-0036"; report
has "Tiger Lake" && has "Intel config folder ipu6" && ok "Tiger Lake: ipu6" || bad "tgl: $(cat "$T/out")"
has "Intel tuning: none for ov5675 on ipu6 (Intel has it for: ipu6epmtl)" && has "Intel tuning: none for ov8856 on ipu6 (Intel has it for: ipu6ep)" \
  && ok "7320: no public Tiger Lake tuning, names the platforms that have it" || bad "7320: $(cat "$T/out")"
has "coverage: Intel tuning for 0 of 2 sensor(s) on ipu6" && ! has availableSensors && ok "7320: 0 of 2, no availableSensors line" || bad "7320 cov: $(cat "$T/out")"

# 7. Not cameras: touchpads and the like on ACPI I2C are left out; a VCM (lens motor) node too.
reset; pci 0000:00:05.0 465d intel-ipu6; sensor ELAN0001 i2c_hid_acpi - -; sensor SYNA2BA6 i2c_hid_acpi - -; sensor OVTI02C1 ov02c10 front -
mkdir -p "$T/sys/bus/i2c/devices/i2c-OVTI02C1:00-VCM"; report
[ "$(grep -c '^sensor ' "$T/out")" = 1 ] && ! has ELAN && ! has VCM && ok "touchpads and the VCM node are not sensors" || bad "filter: $(cat "$T/out")"

# 8. Jasper Lake and Lunar Lake: said plainly that there is no pack.
reset; pci 0000:00:05.0 4e19 intel-ipu6; report; has "no Jasper Lake build" && ok "Jasper Lake: no pack, said so" || bad "jsl: $(cat "$T/out")"
reset; pci 0000:00:05.0 645d; report; has "IPU7 (Lunar/Panther Lake)" && has "driver none" && ok "Lunar Lake: IPU7, not in this pack" || bad "lnl: $(cat "$T/out")"

# 9. Records (for the camera launcher): one per sensor, 9 fields.
reset; pci 0000:00:05.0 465d intel-ipu6; sensor OVTI02C1 ov02c10 front "ov02c10 3-0036"
[ "$(dessert_camera_sensors)" = "ov02c10|OVTI02C1|ov02c10|ov02c10|ov02c10 3-0036|front|front|ov02c10-uf|OV02C10_1BG203N3_ADL,OV02C10_1SG204N3_ADL,OV02C10_CIFME14_ADL" ] \
  && ok "dessert_camera_sensors record" || bad "record: $(dessert_camera_sensors)"

# 10. Wiring: the boot camera report runs it; the index is current and lists Intel's common laptop sensors.
grep -q 'dessert_report_camera_bus_devices; dessert_report_camera_sensors;' "$U/hook.sh" && ok "hook.sh: camera.txt includes the sensor report" || bad "hook.sh wiring"
for s in "ipu6ep ov02c10-uf" "ipu6ep hi556-uf" "ipu6epmtl ov08x40-uf" "ipu6epmtl ov02e10-uf" "ipu6ep ov2740-uf" "ipu6ep ov13b10-wf"; do
  grep -q "^$s " "$DESSERT_IPU6_INDEX" || bad "index lacks $s"; done; ok "index lists the common laptop sensors"
if [ -d "$HERE/../build/intel/ipu6-camera-hal/config" ]; then
  python3 "$HERE/ipu6hal/make_sensor_index.py" "$HERE/../build/intel/ipu6-camera-hal" | cmp -s - "$DESSERT_IPU6_INDEX" \
    && ok "index matches the HAL checkout (make_sensor_index.py)" || bad "intel-sensors.txt is stale: rerun tools/ipu6hal/make_sensor_index.py"
fi
echo "$n checks, $fails failed"; [ $fails = 0 ] && echo CAMERA_SENSOR_DETECT_TEST_PASS || exit 1
