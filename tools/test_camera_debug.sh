#!/bin/sh
# usb/camera_debug.sh (Toolbox > Boot options > Diagnostics > Camera debugging) on made-up laptops, and the part of hook.sh that starts it.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"
cat > "$T/bin/dumpsys" <<'X'
#!/bin/sh
echo "dumpsys $*" >> "$CALLS"; case "$*" in *-m*) exit 0;; esac
cat "$CASE/dump" 2>/dev/null
X
cat > "$T/bin/logcat" <<'X'
#!/bin/sh
case "$*" in *" -d "*|"-d "*) echo "D libcamera: newest debug line"; exit 0;; esac
cat "$CASE/log" 2>/dev/null
X
cat > "$T/bin/getprop" <<'X'
#!/bin/sh
echo "[init.svc.vendor.camera-provider-usb]: [running]"
X
for c in ps dmesg mount umount; do printf '#!/bin/sh\nexit %s\n' "$([ $c = mount ] && echo 1 || echo 0)" > "$T/bin/$c"; done
chmod +x "$T/bin/"*
fail() { echo "FAIL: $*"; sed -n 1,60p "$C/log_out/camera-debug.txt" 2>/dev/null; exit 1; }

newcase() { # NAME: a laptop with no camera at all
  C=$T/$1; mkdir -p "$C/g/installer/bin" "$C/log_out" "$C/dev" "$C/tombs" "$C/mark" "$C/sys/class/dmi/id" "$C/sys/class/video4linux" "$C/sys/bus/usb/devices" \
    "$C/sys/bus/i2c/devices" "$C/sys/bus/pci/devices" "$C/sys/firmware/acpi/tables" "$C/sys/kernel/tracing/instances" "$C/dev/dma_heap"
  : > "$C/dev/dma_heap/system"
  echo "Maker" > "$C/sys/class/dmi/id/sys_vendor"; echo "Laptop $1" > "$C/sys/class/dmi/id/product_name"
  printf 'camera_modules {\n  key: "0408:4052" # Quanta\n}\n' > "$C/table.txtpb"
  cp "$ROOT/usb/hwdetect.sh" "$C/g/"; : > "$C/log"; : > "$C/modules"; : > "$C/irqs"; : > "$C/index"
  printf 'Number of camera devices: 0\n' > "$C/dump"
  printf '#!/bin/sh\nfor a in "$@"; do d=$a; done\necho "probe $*" >> "$CALLS"; exit $(cat "$CASE/probe_rc" 2>/dev/null || echo 0)\n' > "$C/g/installer/bin/camera-v4l2-probe"
  printf '#!/bin/sh\necho "graph $1"\n' > "$C/g/installer/bin/camera-media-graph"; chmod +x "$C/g/installer/bin/"*
}
usbcam() { # VID PID REMOVABLE
  _u=$C/sys/devices/usb1/1-6; mkdir -p "$_u/1-6:1.0/video4linux/video0" "$_u/1-6:1.0/video4linux/video1" "$C/sys/bus/usb/drivers/uvcvideo"
  echo "$1" > "$_u/idVendor"; echo "$2" > "$_u/idProduct"; echo "HD Webcam" > "$_u/product"; echo "$3" > "$_u/removable"; printf 'desc' > "$_u/descriptors"
  echo 0e > "$_u/1-6:1.0/bInterfaceClass"; ln -s "$C/sys/bus/usb/drivers/uvcvideo" "$_u/1-6:1.0/driver"; ln -s "$_u" "$C/sys/bus/usb/devices/1-6"
  for n in 0 1; do
    d=$_u/1-6:1.0/video4linux/video$n; echo $n > "$d/index"; echo "HD Webcam" > "$d/name"; echo 0 > "$d/dev_debug"; ln -s "$_u/1-6:1.0" "$d/device"
    ln -s "$d" "$C/sys/class/video4linux/video$n"; : > "$C/dev/video$n"
  done
}
run() {
  export CASE=$C CALLS=$C/calls; : > "$CALLS"
  PATH="$T/bin:$PATH" DESSERT_SYSFS_ROOT=$C/sys DESSERT_IPU6_INDEX=$C/index DESSERT_MODALIAS=$C/alias DESSERT_CAMERA_TMPDIR=$C CAMDBG_G=$C/g CAMDBG_DEV=$C/dev \
    CAMDBG_TABLE=$C/table.txtpb CAMDBG_TOMBS=$C/tombs CAMDBG_BOOTMARK=$C/mark CAMDBG_MODULES=$C/modules CAMDBG_IRQS=$C/irqs CAMDBG_SETTLE=0 CAMDBG_OPEN_WAIT=0 \
    CAMDBG_WATCHES=1 CAMDBG_RETRY=0 ${SH_UNDER_TEST:-sh} "$ROOT/usb/camera_debug.sh" "$C/log_out" > "$C/stdout" 2>&1 || fail "exit code ($(tail -n 3 "$C/stdout"))"
  O=$C/log_out/camera-debug.txt
  [ -s "$O" ] && [ ! -e "$O.part" ] || fail "no camera-debug.txt"
  head -n 1 "$O" | grep -q '^RESULT model: Maker Laptop' || fail "the RESULT lines must come first"
  ! grep -nE 'not found|[Ss]yntax error|bad (number|substitution)|integer expression|unexpected operator' "$O" "$C/stdout" || fail "shell error"
}
has() { grep -q -- "$1" "$O" || fail "$C: missing: $1"; }
hasnt() { ! grep -q -- "$1" "$O" || fail "$C: must not say: $1"; }

# 1. no camera
newcase none; run
has 'RESULT kernel: 0 USB camera(s), 0 MIPI sensor(s)'; has 'RESULT problem: the kernel sees no camera'; hasnt 'crash(es)'
[ ! -e "$C/log_out/acpi-DSDT.txt" ] || fail "ACPI tables only with an Intel camera unit"

# 2. an ordinary built-in webcam: frames, not in Google's table, Android calls it external
newcase unlisted; usbcam 04f2 b6dd fixed; printf 'Number of camera devices: 1\n  Facing: External\n' > "$C/dump"; run
has 'RESULT kernel: 1 USB camera(s)'; has 'RESULT Android: 1 camera(s), facing: External'; has 'RESULT likely problem: the built-in webcam 04f2:b6dd (HD Webcam)'
hasnt 'RESULT problem'; has 'video0|04f2:b6dd|HD Webcam|fixed|unlisted'
[ "$(grep -c '^probe ' "$CALLS")" = 1 ] && grep -q "probe --grab 15 $C/dev/video0" "$CALLS" || fail "one frame test, not on the metadata node"
[ "$(cat "$C/sys/class/video4linux/video0/dev_debug")" = 3 ] || fail "V4L2 debug not switched on"

# 3. a webcam Google lists, frames but no camera in Android, and its HAL crashed this boot (an older crash does not count)
newcase hal; usbcam 0408 4052 fixed
printf 'old\n>>> /vendor/bin/hw/android.hardware.camera.provider <<<\n' > "$C/tombs/tombstone_00"; touch -d '2 days ago' "$C/tombs/tombstone_00"; touch -d '1 hour ago' "$C/mark"
printf 'new\n>>> /vendor/bin/hw/android.hardware.camera.provider <<<\n' > "$C/tombs/tombstone_01"; printf '>>> com.android.chrome <<<\n' > "$C/tombs/tombstone_02"; run
hasnt 'likely problem'; has 'RESULT problem: the USB camera gives frames but Android lists no camera'; has 'RESULT problem: 1 camera crash(es)'; has 'tombstone_01'; hasnt 'tombstone_00'

# 4. no frames; and a camera an app already uses is not a fault
newcase noframes; usbcam 0408 4052 fixed; echo 3 > "$C/probe_rc"; run; has 'RESULT problem: video0 gives no frames even without Android'
newcase busy; usbcam 0408 4052 fixed; echo 4 > "$C/probe_rc"; printf 'Number of camera devices: 1\n  Facing: Front\n' > "$C/dump"; run; has 'in use by an app'; hasnt 'RESULT problem'

newcase noheap; usbcam 0408 4052 fixed; mv "$C/dev/dma_heap/system" "$C/dev/dma_heap/other"; run; has 'RESULT problem: no /dev/dma_heap/system'

# 5. MIPI sensors on an IPU3 laptop: one without a driver, one working without a path to Android; the ACPI tables; CAMERA_ACPI_DUMP=0
for dump in 1 0; do
  newcase mipi$dump; mkdir -p "$C/sys/bus/pci/devices/0000:00:14.3" "$C/sys/bus/i2c/devices/i2c-INT3479:00" "$C/sys/bus/i2c/devices/i2c-INT3477:00" "$C/sys/bus/i2c/drivers/ov5670"
  echo 0x8086 > "$C/sys/bus/pci/devices/0000:00:14.3/vendor"; echo 0x9d32 > "$C/sys/bus/pci/devices/0000:00:14.3/device"
  ln -s "$C/sys/bus/i2c/drivers/ov5670" "$C/sys/bus/i2c/devices/i2c-INT3479:00/driver"
  printf 'alias acpi*:INT3479:* ov5670\nalias acpi*:INT3477:* ov8858\n' > "$C/alias"
  for t in DSDT SSDT1 MSDM; do echo $t > "$C/sys/firmware/acpi/tables/$t"; done; : > "$C/dev/media0"
  [ $dump = 1 ] || echo CAMERA_ACPI_DUMP=0 > "$C/g/dessert.cfg"
  run
  has '2 MIPI sensor(s) of which 1 have a driver'; has 'RESULT problem: sensor ov8858 (INT3477) has no driver bound'; has 'nothing hands their picture to Android'; has "graph $C/dev/media0"
  [ ! -e "$C/log_out/acpi-MSDM.txt" ] || fail "MSDM (the Windows key) must never be saved"
  if [ $dump = 1 ]; then [ -s "$C/log_out/acpi-DSDT.txt" ] && [ -s "$C/log_out/acpi-SSDT1.txt" ] || fail "ACPI tables missing"
  else [ ! -e "$C/log_out/acpi-DSDT.txt" ] || fail "CAMERA_ACPI_DUMP=0 ignored"; fi
done

# 6. sessions: one file per use, closed ones get the libcamera tail, at most 6; a close without an open is ignored
newcase sess; usbcam 0408 4052 fixed
{ echo 'I/CameraService( 83): disconnect: Disconnected client for camera 9 for PID 1'
  for i in 1 2 3 4 5 6 7 8; do
    echo "I/CameraService( 83): CameraService::connect call (PID $i \"com.app\", camera ID 0) and Camera API version 2"
    echo "I/CameraService( 83): disconnect: Disconnected client for camera 0 for PID $i"; done; } > "$C/log"
run
[ "$(ls "$C/log_out" | grep -c '^camera-session-')" = 6 ] || fail "6 session files expected"
for i in 1 6; do f=$C/log_out/camera-session-$i.txt
  grep -q "camera opened: .*PID $i " "$f" && [ "$(grep -c 'camera closed' "$f")" = 1 ] && grep -q 'newest debug line' "$f" || fail "session $i"; done

# hook.sh: nothing when off; services, levels and start points when on
log() { :; }; G=$T/hg; mkdir -p "$G"
sed -n '/^dessert_configure_camera_debug() {$/,/^}$/p' "$ROOT/usb/hook.sh" > "$T/fn"; [ -s "$T/fn" ] || fail "hook.sh function not found"; . "$T/fn"
CAMERA_DEBUG=1 dessert_configure_camera_debug; [ -z "$DESSERT_CAMDEBUG_LOG$DESSERT_CAMDEBUG_PROPS$DESSERT_CAMDEBUG_START" ] || fail "started without camera_debug.sh"
touch "$G/camera_debug.sh"
for v in '' 0; do CAMERA_DEBUG=$v; dessert_configure_camera_debug; [ -z "$DESSERT_CAMDEBUG_LOG$DESSERT_CAMDEBUG_PROPS$DESSERT_CAMDEBUG_START" ] || fail "on with CAMERA_DEBUG='$v'"; done
CAMERA_DEBUG=1; dessert_configure_camera_debug
[ "$DESSERT_CAMDEBUG_LOG" = '    start dessert_camera_logcat' ] && [ "$DESSERT_CAMDEBUG_START" = '    start dessert_camera_debug' ] || fail "not started"
! echo "$DESSERT_CAMDEBUG_PROPS" | grep -q persist || fail "log levels must not outlive the boot"
case "$DESSERT_CAMDEBUG_TAGS" in *\\*|*"
"*) fail "the tag list must be one plain line";; esac
grep -qx 'dessert_configure_camera_debug' "$ROOT/usb/hook.sh" || fail "hook.sh never calls the function"
awk '/^on early-init$/{b=1} /^on post-fs-data$/{b=2} /^on property:sys.boot_completed=1$/{b=3} /^service /{b=0}
  b==1&&/^\$DESSERT_CAMDEBUG_PROPS$/{p=1} b==2&&/^\$DESSERT_CAMDEBUG_LOG$/{l=1} b==3&&/^\$DESSERT_CAMDEBUG_START$/{s=1} END{exit !(p&&l&&s)}' "$ROOT/usb/hook.sh" || fail "start points"
for s in dessert_camera_logcat dessert_camera_debug; do
  sed -n "/^service $s /,/^\$/p" "$ROOT/usb/hook.sh" > "$T/svc"; grep -q 'seclabel u:r:shell:s0' "$T/svc" && grep -q '^    disabled$' "$T/svc" || fail "service $s"; done
awk '/^#@option /{on=($2=="CAMERA_DEBUG")} on' "$ROOT/usb/dessert.cfg" | grep -qx '#@default 0' || fail "the switch must be off by default"
for f in usb/install.sh tools/deploy_stick.sh tools/build_windows.py tools/install_dualboot.sh tools/make_dessert86_image.sh; do
  grep -q 'camera_debug\.sh' "$ROOT/$f" || fail "camera_debug.sh missing from $f"; done
P=$ROOT/usb/installer/bin/camera-v4l2-probe
[ -x "$P" ] || fail "camera-v4l2-probe missing"; "$P" /dev/null >/dev/null 2>&1 && fail "the probe must refuse /dev/null" || [ $? = 1 ] || fail "probe exit code"
sh -n "$ROOT/usb/camera_debug.sh"; sh -n "$ROOT/usb/hook.sh"
! grep -nE '\$\{[A-Za-z_][A-Za-z0-9_]*(%%?|##?)[^}]*\|' "$ROOT/usb/camera_debug.sh" || fail "a | inside a \${...} pattern (mksh alternation)"
echo CAMERA_DEBUG_TEST_PASS
