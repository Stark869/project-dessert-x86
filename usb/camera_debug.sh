#!/system/bin/sh
# Camera debugging (CAMERA_DEBUG=1; Dessert Toolbox > Settings > Boot options > Diagnostics > Camera debugging). docs/camera-debugging.md
#   camera_debug.sh LOGDIR      started by hook.sh (service dessert_camera_debug) at boot_completed, runs until shutdown
# Writes text files only, never a picture, so the Toolbox's bug report takes them along:
#   camera-debug.txt       start here: the RESULT lines, then everything the kernel and Android know about the cameras
#   camera-session-N.txt   the state while an app had the camera open (the first 6 times): Android, power, sensor bus errors
#   camera-logcat.txt*     the camera parts of Android's log (service dessert_camera_logcat, from the start of the boot)
#   acpi-*.txt             the firmware tables that describe MIPI camera wiring (DSDT, SSDT only: MSDM holds the Windows key)
# Nothing it sets outlives the boot: kernel debug switches and log levels are runtime values.
L=${1:-/data/local/tmp}; L=${L%/}
G=${CAMDBG_G:-/postinstall/dessert}
SYS=${DESSERT_SYSFS_ROOT:-/sys}
DEV=${CAMDBG_DEV:-/dev}
TABLE=${CAMDBG_TABLE:-/vendor/etc/camera/internal_usb_camera_info.txtpb}
TOMBS=${CAMDBG_TOMBS:-/data/tombstones}
BOOTMARK=${CAMDBG_BOOTMARK:-/dev/__properties__}
SETTLE=${CAMDBG_SETTLE:-45}      # seconds: the IPU3/IPU6 bridges start at boot_completed too and restart the camera HAL
OPEN_WAIT=${CAMDBG_OPEN_WAIT:-4} # seconds after an app opens the camera: exposure has settled, a failing open has failed
MAX_SESSIONS=6
OUT=$L/camera-debug.txt
T=
[ -f "$G/hwdetect.sh" ] && . "$G/hwdetect.sh"

rd() { cat "$1" 2>/dev/null; }
drv() { readlink "$1/driver" 2>/dev/null | sed 's#.*/##'; }

# ---------------------------------------------------------------- switches
cd_switches() {
  echo "== kernel debug switches"
  # this kernel has no dynamic debug; these work without it and write to the kernel log (kmsg.log)
  for _n in "$SYS"/class/video4linux/*/dev_debug; do
    [ -w "$_n" ] && echo 3 > "$_n" 2>/dev/null && echo "$_n=3 (every V4L2 call with its arguments, not the per-frame ones)"
  done
  for _p in uvcvideo/parameters/trace=3855 videobuf2_common/parameters/debug=1 videobuf2_v4l2/parameters/debug=1; do
    _f=$SYS/module/${_p%%=*}
    [ -w "$_f" ] && echo "${_p#*=}" > "$_f" 2>/dev/null && echo "$_f=${_p#*=}"
  done
  # A private trace buffer: failed I2C transfers (a sensor that does not answer), regulators and GPIOs (its power-up sequence)
  for _t in "$SYS/kernel/tracing" "$SYS/kernel/debug/tracing"; do
    [ -d "$_t/instances" ] || continue
    mkdir "$_t/instances/dessert_camera" 2>/dev/null
    [ -d "$_t/instances/dessert_camera" ] || continue
    T=$_t/instances/dessert_camera
    echo 512 > "$T/buffer_size_kb" 2>/dev/null
    if echo 'ret < 0' > "$T/events/i2c/i2c_result/filter" 2>/dev/null; then echo 1 > "$T/events/i2c/i2c_result/enable"; fi
    for _e in regulator gpio; do [ -w "$T/events/$_e/enable" ] && echo 1 > "$T/events/$_e/enable"; done
    echo 1 > "$T/tracing_on" 2>/dev/null
    echo "trace: $T"
    break
  done
  [ -n "$T" ] || echo "trace: not available"
}

# ---------------------------------------------------------------- what the kernel has
# One line per USB video device: node|vid:pid|product|fixed or removable|listed or unlisted
cd_usb_cams() {
  _seen=' '
  for _v in "$SYS"/class/video4linux/video*; do
    [ -e "$_v/device" ] || continue
    _if=$(readlink -f "$_v/device" 2>/dev/null); _ud=${_if%/*}
    [ "$(drv "$_v/device")" = uvcvideo ] && [ -r "$_ud/idVendor" ] || continue
    [ "$(rd "$_v/index")" = 0 ] || continue   # (index 1 is the metadata node of the same camera)
    case "$_seen" in *" $_if "*) continue;; esac
    _seen="$_seen$_if "
    _id=$(rd "$_ud/idVendor"):$(rd "$_ud/idProduct")
    if grep -qi "key: *\"$_id\"" "$TABLE" 2>/dev/null; then _l=listed; else _l=unlisted; fi
    echo "${_v##*/}|$_id|$(rd "$_ud/product" | tr -d '|')|$(rd "$_ud/removable")|$_l"
  done
}
cd_usb_report() {
  echo "== USB cameras (node|id|name|fixed = built in|in Google's table of built-in webcams?)"
  echo "$USBCAMS"
  for _d in "$SYS"/bus/usb/devices/*; do
    ls -d "$_d"/*:*/bInterfaceClass >/dev/null 2>&1 || continue
    cat "$_d"/*:*/bInterfaceClass 2>/dev/null | grep -qi '^0e' || continue
    echo "-- ${_d##*/} $(rd "$_d/idVendor"):$(rd "$_d/idProduct") speed=$(rd "$_d/speed") power=$(rd "$_d/power/runtime_status")/$(rd "$_d/power/control")"
    for _i in "$_d"/*:*; do [ -e "$_i" ] && echo "   ${_i##*:} class=$(rd "$_i/bInterfaceClass") driver=$(drv "$_i")"; done
    echo "   descriptors:"; od -An -v -tx1 "$_d/descriptors" 2>/dev/null | head -n 400
  done
}
cd_kernel_report() {
  echo "== video nodes"
  for _v in "$SYS"/class/video4linux/*; do [ -e "$_v" ] && echo "${_v##*/}: $(rd "$_v/name")"; done
  ls -lZ "$DEV"/video* "$DEV"/media* "$DEV"/v4l-subdev* 2>/dev/null
  cd_usb_report
  if command -v dessert_report_camera_sensors >/dev/null 2>&1; then
    dessert_report_camera_bus_devices; dessert_report_camera_sensors; dessert_report_camera_debug
  fi
  echo "== ACPI devices with a camera sensor id"
  for _a in "$SYS"/bus/acpi/devices/INT34* "$SYS"/bus/acpi/devices/INT33BE* "$SYS"/bus/acpi/devices/OVTI* "$SYS"/bus/acpi/devices/SONY* \
            "$SYS"/bus/acpi/devices/HIMX* "$SYS"/bus/acpi/devices/GCTI* "$SYS"/bus/acpi/devices/INTC10*; do
    [ -e "$_a" ] && echo "${_a##*/} status=$(rd "$_a/status") path=$(rd "$_a/path")"
  done
  for _m in "$DEV"/media*; do
    [ -e "$_m" ] || continue
    echo "== media graph $_m"; timeout 10 "$G/installer/bin/camera-media-graph" "$_m" 2>&1
  done
  echo "== camera modules"; grep -iE 'ipu|uvc|v4l2|videobuf|int3472|tps68470|ivsc|^(ov|hi|hm|imx|gc|og|ar0)[0-9]' "${CAMDBG_MODULES:-/proc/modules}" 2>/dev/null
  echo "== kernel messages"
  dmesg 2>/dev/null | grep -iE 'camera|uvc|ipu[3-7]|ipu-bridge|cio2|int3472|tps68470|ivsc|csi-?2|v4l|(ov|hi|hm|imx|gc|og)[0-9]{3,}' | grep -v 'VIDIOC_' | tail -n 400
}
cd_acpi_dump() {
  [ "${CAMERA_ACPI_DUMP:-1}" = 0 ] && return 0
  # only laptops with an Intel camera unit: a USB webcam is not described there
  _mipi=
  command -v dessert_ipu6_platform >/dev/null 2>&1 && dessert_ipu6_platform >/dev/null 2>&1 && _mipi=1
  for _d in "$SYS"/bus/pci/devices/*; do [ "$(rd "$_d/vendor"):$(rd "$_d/device")" = 0x8086:0x9d32 ] && _mipi=1; done
  [ -n "$_mipi" ] || return 0
  [ -e "$L/acpi-DSDT.txt" ] && return 0
  _k=0
  for _t in "$SYS"/firmware/acpi/tables/DSDT "$SYS"/firmware/acpi/tables/SSDT*; do
    [ -r "$_t" ] && od -An -v -tx1 "$_t" > "$L/acpi-${_t##*/}.txt" 2>/dev/null && _k=$((_k + 1))
  done
  echo "== ACPI: $_k table(s) saved as acpi-*.txt"
}

# ---------------------------------------------------------------- the frame test
# USB webcams only: the MIPI bridges own their sensor, and starting one from outside can hang the IPU until a restart.
cd_frame_test() {
  echo "== frame test: 15 frames from each USB camera, without Android (the camera light comes on for a moment; no picture is kept)"
  GRAB_BAD=
  for _c in $(echo "$USBCAMS" | cut -d'|' -f1); do
    timeout 40 "$G/installer/bin/camera-v4l2-probe" --grab 15 "$DEV/$_c" 2>&1; _r=$?
    case $_r in 0) ;; 4) echo "  $_c is in use by an app: not tested";; *) GRAB_BAD="$GRAB_BAD $_c"; echo "  $_c: FAILED ($_r)";; esac
  done
}

# ---------------------------------------------------------------- what Android has
cd_android_report() {
  echo "== camera services"; getprop 2>/dev/null | grep -E '^\[init\.svc.*(camera|dessert_ipu3cam)'
  ps -A -o PID,ETIME,NAME 2>/dev/null | grep -iE 'camera|ipu6-loopback|ipu3-webcam|surface-webcam'
  echo "== camera config"; ls -l "${TABLE%/*}" 2>/dev/null
  echo "== what the camera HAL needs"; ls -ldZ "$DEV/dma_heap/system" /data/vendor/camera 2>&1
  echo "== dumpsys media.camera"; echo "$DUMP" | head -n 1500
}
cd_crashes() {
  echo "== camera crashes"
  _k=0
  for _t in $(ls -t "$TOMBS"/tombstone_[0-9][0-9] 2>/dev/null); do
    [ $_k -lt 3 ] || break
    # only this boot's (init makes the marker folder at every start): older ones are kept for weeks
    [ ! -e "$BOOTMARK" ] || [ -n "$(find "$_t" -newer "$BOOTMARK" 2>/dev/null)" ] || continue
    head -n 40 "$_t" | grep -a -qE '>>> .*([Cc]amera|libcam)' || continue
    echo "-- ${_t##*/}"; head -n 120 "$_t"; _k=$((_k + 1))
  done
  CRASHES=$_k
  [ $_k = 0 ] && echo "(none this boot)"
}
cd_power() {
  echo "== power state"
  for _f in "$SYS"/bus/i2c/devices/i2c-*/power/runtime_status "$SYS"/class/leds/*privacy*/brightness; do [ -r "$_f" ] && echo "$_f: $(rd "$_f")"; done
  _m=$(mktemp -d /dev/dessert-camdbg.XXXXXX 2>/dev/null) || return 0
  if mount -t debugfs -o ro,nosuid,nodev,noexec debugfs "$_m" 2>/dev/null; then
    echo "-- gpio"; grep -E '^gpiochip|INT34|avdd|dvdd|reset|powerdown|clk-enable|privacy' "$_m/gpio" 2>/dev/null
    echo "-- regulators"; cat "$_m/regulator/regulator_summary" 2>/dev/null
    echo "-- clocks"; grep -iE 'enable|INT34|tps68470' "$_m/clk/clk_summary" 2>/dev/null
    umount "$_m"
  fi
  rmdir "$_m" 2>/dev/null
}

# ---------------------------------------------------------------- RESULT lines
cd_results() {
  _nu=$(echo "$USBCAMS" | grep -c '|'); _na=$(echo "$DUMP" | sed -n 's/^ *Number of camera devices: *\([0-9][0-9]*\).*/\1/p' | head -n 1)
  _ns=$(echo "$SENSORS" | grep -c '|'); _nb=$(echo "$SENSORS" | awk -F'|' 'NF > 3 && $4 != "no" { n++ } END { print n + 0 }')
  echo "RESULT model: $(rd "$SYS/class/dmi/id/sys_vendor") $(rd "$SYS/class/dmi/id/product_name"), kernel $(uname -v 2>/dev/null | cut -d' ' -f1)"
  echo "RESULT kernel: $_nu USB camera(s), $_ns MIPI sensor(s) of which $_nb have a driver"
  echo "RESULT Android: ${_na:-unknown (camera service does not answer)} camera(s)$(echo "$DUMP" | sed -n 's/^ *Facing: *\([A-Za-z]*\).*/ \1/p' | tr -d '\n' | sed 's/^/, facing:/; s/^, facing:$//')"
  [ $((_nu + _ns)) -gt 0 ] || echo "RESULT problem: the kernel sees no camera: switched off (BIOS, privacy switch or key), or a sensor id it does not know (ACPI list below)"
  echo "$SENSORS" | while IFS='|' read -r _s _h _mo _b _r; do
    [ "$_b" = no ] && echo "RESULT problem: sensor $_s ($_h) has no driver bound (driver missing, or its power chip did not start: see INT3472 below)"
  done
  echo "$USBCAMS" | while IFS='|' read -r _n _i _p _rm _l; do
    [ "$_l" = unlisted ] && [ "$_rm" != removable ] && \
      echo "RESULT likely problem: the built-in webcam $_i ($_p) is not in Google's table: Android may call it external, and apps that ask for a front camera find none"
  done
  for _c in $GRAB_BAD; do echo "RESULT problem: $_c gives no frames even without Android: kernel driver, USB or the camera itself"; done
  if [ "$_nu" -gt 0 ] && [ -z "$GRAB_BAD" ] && [ "${_na:-0}" = 0 ]; then echo "RESULT problem: the USB camera gives frames but Android lists no camera: the camera HAL (crashes and camera-logcat.txt)"; fi
  [ -e "$DEV/dma_heap/system" ] || echo "RESULT problem: no /dev/dma_heap/system: the camera HAL has no picture memory, every preview stays black"
  if [ "$_nb" -gt 0 ] && [ "${_na:-0}" = 0 ]; then echo "RESULT problem: MIPI sensor(s) work in the kernel but nothing hands their picture to Android on this laptop yet"; fi
  [ "${CRASHES:-0}" = 0 ] || echo "RESULT problem: $CRASHES camera crash(es) this boot"
  echo "RESULT next: open the Camera app for 20 seconds (each camera), then send a bug report from Dessert Toolbox"
}

# ---------------------------------------------------------------- while an app uses the camera
cd_irqs() { grep -iE 'ipu|xhci|int3472|i2c_designware|cio2' "${CAMDBG_IRQS:-/proc/interrupts}" 2>/dev/null | awk '{ n = 0; for (i = 2; i <= NF && $i ~ /^[0-9]+$/; i++) n += $i; printf "%s %d", $1, n; for (; i <= NF; i++) printf " %s", $i; print "" }'; }
cd_trace() { echo "== trace: failed sensor bus transfers, camera power (newest 1500)"; [ -n "$T" ] && tail -n 1500 "$T/trace" 2>/dev/null; }
cd_open() { # LOGLINE FILE
  echo "=== camera opened: $1"; [ -n "$T" ] && : > "$T/trace"
  sleep "$OPEN_WAIT"
  date; dumpsys -t 10 media.camera -m 3a >/dev/null 2>&1   # logs every change of exposure, focus and white balance into the next dump
  echo "== interrupts (count now, then 2 s later: frames arriving move the camera's line)"; cd_irqs; sleep 2; echo --; cd_irqs
  cd_power
  echo "== dumpsys media.camera"; dumpsys -t 10 media.camera 2>&1 | head -n 2500
  cd_trace
}
cd_close() { # LOGLINE
  echo "=== camera closed: $1"; date
  cd_trace
  echo "== libcamera, newest 1500 lines (debug level)"; logcat -d -v threadtime -t 1500 'libcamera:V' '*:S' 2>/dev/null
  cd_crashes
}
cd_sessions() { ls "$L"/camera-session-*.txt 2>/dev/null | wc -l | tr -d ' '; }
cd_watch() {
  logcat -b main,system -v brief -T 1 'CameraService:I' '*:S' 2>/dev/null | while read -r _line; do
    case "$_line" in
      *"CameraService::connect call"*)
        _k=$(cd_sessions); [ "$_k" -lt $MAX_SESSIONS ] || continue
        cd_open "$_line" > "$L/camera-session-$((_k + 1)).txt" 2>&1 </dev/null;;
      *"Disconnected client for camera"*)
        _k=$(cd_sessions); [ "$_k" -gt 0 ] || continue
        grep -q '^=== camera closed' "$L/camera-session-$_k.txt" 2>/dev/null || cd_close "$_line" >> "$L/camera-session-$_k.txt" 2>&1 </dev/null;;
    esac
  done
}

# ---------------------------------------------------------------- main
[ -f "$G/dessert.cfg" ] && eval "$(grep -E '^CAMERA_ACPI_DUMP=[01]$' "$G/dessert.cfg")"
W=$OUT.part
{
  echo "=== camera debugging $(date)"
  cd_switches
} > "$W" 2>&1
sleep "$SETTLE"
USBCAMS=$(cd_usb_cams)
SENSORS=; command -v dessert_camera_sensors >/dev/null 2>&1 && SENSORS=$(dessert_camera_sensors 2>/dev/null)
{ cd_frame_test; } >> "$W" 2>&1
DUMP=$(dumpsys -t 10 media.camera 2>&1)
{ cd_crashes; cd_android_report; cd_kernel_report; cd_power; cd_acpi_dump; } >> "$W" 2>&1
# the RESULT lines first: they are what a reader needs
{ cd_results; echo; cat "$W"; } > "$OUT" 2>&1 && rm -f "$W"
# logcat ends when logd restarts: start it again
_i=0
while [ $_i -lt "${CAMDBG_WATCHES:-100000}" ]; do cd_watch; _i=$((_i + 1)); sleep "${CAMDBG_RETRY:-5}"; done
