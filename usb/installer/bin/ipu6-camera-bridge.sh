#!/system/bin/sh
# Latitude 7320 Detachable IPU6 camera bridges: front OV5678 (ov5675 driver) on /dev/video64 and
# rear OV8856 on /dev/video65. Each sensor has its own ipu6-loopback process that converts raw
# frames to YUYV (1920x1080 by default, CAMERA_SIZE) on a v4l2loopback device, exposed to Android's USB camera HAL through a
# fake UVC sysfs identity. The front is required; the rear is optional (CAMERA_REAR=0 in dessert.cfg
# turns it off) and starts only once the front streams, so a rear failure never costs the front.
# CAMERA_LIBCAMERA=1: the rear bridge feeds the Dessert libcamera plugin (dessert_ipu6.so, Google's
# libcamera HAL) over a frame channel instead, which serves any stream size the app asks for.
set -u

BOOT_ID=$(echo "${1:-}" | grep -x '[0-9][0-9]*') || BOOT_ID=unknown
LOGDIR=/postinstall/dessert/logs/boot-$BOOT_ID
mkdir -p "$LOGDIR" || exit 1
LOG=$LOGDIR/camera-bridge-setup.txt
exec >> "$LOG" 2>&1
LOOPBACK_LABEL=DESSERT_IPU6_Camera
REAR_LABEL=DESSERT_IPU6_Rear_Camera
# Rear USB identity (pid.codes test id, never a real camera). The front keeps Quanta 0408:4052,
# which Google's internal_usb_camera_info.txtpb lists as FACING_FRONT; the rear entry is added below.
REAR_USB_VID=1209
REAR_USB_PID=0001
CAMERA_INFO=/vendor/etc/camera/internal_usb_camera_info.txtpb
echo "=== Latitude 7320 IPU6 camera bridge $(date) ==="

FRONT_OPTIONS=       # by itself the bridge takes the Latitude's sensor
case $(cat /sys/class/dmi/id/product_name 2>/dev/null) in
    "Latitude 7320 Detachable") REAR_SENSOR=ov8856 ;;
    "Surface Pro 8") FRONT_OPTIONS="--sensor ov5693"; REAR_SENSOR=ov13858 ;;
    *) echo "Neither a Latitude 7320 Detachable nor a Surface Pro 8: nothing to do"; exit 0 ;;
esac

# dessert.cfg is read for a few keys only (sourcing it would let its names clash with this script's).
# DESSERT_CAMERA_USB_FALLBACK=1 (set when this script restarts itself after the libcamera cameras
# failed, see below): CAMERA_LIBCAMERA reads as 0 for the rest of the boot.
cfg() {
    if [ "$1" = CAMERA_LIBCAMERA ] && [ "${DESSERT_CAMERA_USB_FALLBACK:-0}" = 1 ]; then
        echo 0
        return 0
    fi
    sed -n "s/^$1=//p" /postinstall/dessert/dessert.cfg 2>/dev/null | tail -n 1 | tr -d '\r'
}

# Output size: 1920x1080 by default; CAMERA_SIZE=1280x720 or 640x480 in dessert.cfg (bridge builds in
# installer/bin/<size>/, that size's descriptors and loopback bounds). It must be one of CameraX's
# video qualities (SD 640x480, HD 1280x720, FHD 1920x1080): Google's camera app crashed (boot-18)
# or stalled (boot-17) with 1280x960. Bridge, loopback bounds and descriptors must agree: the HAL
# takes the size v4l2loopback lists.
# --- output size (tools/test_ipu6_camera_bridge.sh runs this block) ---
SURFACE=/postinstall/dessert/surface
case "$(cfg CAMERA_SIZE)" in
    640x480) OUT_W=640 OUT_H=480 SIZE_DIR=/640x480 DESC_SUFFIX=-640x480 ;;
    1280x720) OUT_W=1280 OUT_H=720 SIZE_DIR=/1280x720 DESC_SUFFIX=-1280x720 ;;
    ''|1920x1080) OUT_W=1920 OUT_H=1080 SIZE_DIR= DESC_SUFFIX= ;;
    *) echo "WARNING: CAMERA_SIZE=$(cfg CAMERA_SIZE) is not 1920x1080, 1280x720 or 640x480; using 1920x1080"
       OUT_W=1920 OUT_H=1080 SIZE_DIR= DESC_SUFFIX= ;;
esac
FRONT_DESC=$SURFACE/latitude_fake_uvc_desc$DESC_SUFFIX.bin
REAR_DESC=$SURFACE/latitude_rear_fake_uvc_desc$DESC_SUFFIX.bin
# --- end of output size ---
echo "camera output: ${OUT_W}x${OUT_H}"
if [ ! -s "$FRONT_DESC" ] && [ "$(cfg CAMERA_LIBCAMERA)" != both ]; then
    echo "ERROR: missing UVC descriptor $FRONT_DESC"
    exit 1
fi
REAR=1
[ "$(cfg CAMERA_REAR)" = 0 ] && REAR=0
# CAMERA_LIBCAMERA=1 or both: the rear is the libcamera camera "camera1" (dessert_ipu6.so), fed by its
# bridge over the frame channel (LC_REAR); =test: the test camera (dessert_test.so) takes its place.
# Either way the USB rear is not exposed: Google's adapter publishes the libcamera camera as public
# ID 1 (device@1.0/legacy/1), and CameraService then rejected the USB rear (device@1.0/usb/1, "ID 1
# is already in use") on boot-17.
LC_REAR=0
LC_MODE=$(cfg CAMERA_LIBCAMERA)
if [ "$REAR" = 1 ] && { [ "$LC_MODE" = 1 ] || [ "$LC_MODE" = both ] || [ "$LC_MODE" = test ]; }; then
    REAR=0
    [ "$LC_MODE" = test ] || LC_REAR=1
    echo "rear USB camera: off while CAMERA_LIBCAMERA=$(cfg CAMERA_LIBCAMERA) (its ID would clash with the libcamera camera)"
fi
rotation() {  # rotation KEY: 180 or 0
    turn=$(cfg "$1")
    case $turn in
        180) echo 180; return ;;
        ''|0) ;;
        *) echo "WARNING: $1=$turn: a camera can be turned by 180 or 0, taking 0" >&2 ;;
    esac
    echo 0
}
REAR_ROTATION=$(rotation CAMERA_REAR_ROTATION)
[ "$(rotation CAMERA_FRONT_ROTATION)" = 0 ] || FRONT_OPTIONS="$FRONT_OPTIONS --rotate 180"
if [ "$REAR" = 1 ] && [ ! -s "$REAR_DESC" ]; then
    echo "WARNING: missing rear UVC descriptor $REAR_DESC; rear camera off"
    REAR=0
fi
echo "rear camera: $([ "$REAR" = 1 ] && echo "on, rotation $REAR_ROTATION" ||
    { [ "$LC_REAR" = 1 ] && echo "libcamera (dessert_ipu6.so), rotation $REAR_ROTATION"; } || echo off)"
# CAMERA_LIBCAMERA=both: the front is the libcamera camera "camera0" too, so no camera is left on
# the USB HAL: v4l2loopback is not loaded and no UVC identity is made. Both bridges are the 4:3
# 1920x1440 builds (the plugin crops and scales to each stream; CAMERA_SIZE does not apply). If the
# plugin cannot be used this boot (the crash guard below), the script restarts itself on the USB
# route (DESSERT_CAMERA_USB_FALLBACK=1), so the cameras never stay gone.
# --- libcamera front (tools/test_ipu6_camera_bridge.sh runs this block) ---
LC_FRONT=0
FRONT_OUT=/dev/video64
if [ "$(cfg CAMERA_LIBCAMERA)" = both ]; then
    LC_FRONT=1
    FRONT_OUT=channel:camera0
    SIZE_DIR=/1920x1440
    echo "front camera: libcamera (dessert_ipu6.so, frame channel $FRONT_OUT); v4l2loopback not used"
fi
# --- end of libcamera front ---
# CAMERA_INTEL_HAL=front|rear|both: that libcamera camera is fed by Intel's IPU6 HAL (Intel's ISP
# with the Windows tuning) instead of ipu6-loopback: dessert/ipu6hal/ipu6hal-camera.sh, started with the
# bridge's arguments, runs tools/ipu6hal's ipu6hal_feeder on the same frame channel. That folder is
# stick-only (its root.tgz carries the proprietary Windows tuning; never in an update set). Needs the
# libcamera route for that camera (CAMERA_LIBCAMERA=both for the front, 1 or both for the rear). A
# camera whose Intel HAL start fails, or that runs out of restarts, goes back to ipu6-loopback for
# the rest of the boot, after its CSI2 links are released (Intel's HAL leaves them enabled and
# ipu6-loopback refuses a linked CSI2: no camera on boots 31-40).
# --- Intel HAL cameras (tools/test_ipu6_camera_bridge.sh runs this block) ---
INTEL_DIR=${DESSERT_IPU6HAL_DIR:-/postinstall/dessert/ipu6hal}
INTEL_HAL=$INTEL_DIR/ipu6hal-camera.sh
# The wrapper and the feeder (our own code) also ship in update sets, in installer/ipu6hal/: that copy is newer than the
# pack's, so it is used, with root.tgz taken from the pack (DESSERT_IPU6HAL_PACK) and the PSYS driver from dessert/kmod
# when that copy was built for the running kernel (update sets carry it), else from the pack.
INTEL_SHIPPED=${DESSERT_IPU6HAL_SHIPPED:-/postinstall/dessert/installer/ipu6hal}
if [ -s "$INTEL_SHIPPED/ipu6hal-camera.sh" ] && [ -s "$INTEL_DIR/root.tgz" ]; then
    INTEL_HAL=$INTEL_SHIPPED/ipu6hal-camera.sh
    export DESSERT_IPU6HAL_PACK=$INTEL_DIR
fi
INTEL_FRONT=0
INTEL_REAR=0
case "$(cfg CAMERA_INTEL_HAL)" in
    ''|0) ;;
    front) INTEL_FRONT=1 ;;
    rear) INTEL_REAR=1 ;;
    both) INTEL_FRONT=1 INTEL_REAR=1 ;;
    *) echo "WARNING: CAMERA_INTEL_HAL=$(cfg CAMERA_INTEL_HAL) is not front, rear or both; Intel HAL off" ;;
esac
if [ "$INTEL_FRONT" = 1 ] && [ "$LC_FRONT" != 1 ]; then
    echo "WARNING: CAMERA_INTEL_HAL front needs CAMERA_LIBCAMERA=both; front on ipu6-loopback"
    INTEL_FRONT=0
fi
if [ "$INTEL_REAR" = 1 ] && [ "$LC_REAR" != 1 ]; then
    echo "WARNING: CAMERA_INTEL_HAL rear needs CAMERA_LIBCAMERA=1 or both; rear on ipu6-loopback"
    INTEL_REAR=0
fi
if [ "$INTEL_FRONT$INTEL_REAR" != 00 ] && { [ ! -x "$INTEL_HAL" ] || [ ! -s "$INTEL_DIR/root.tgz" ]; }; then
    echo "WARNING: CAMERA_INTEL_HAL set but $INTEL_DIR lacks ipu6hal-camera.sh or root.tgz; Intel HAL off"
    INTEL_FRONT=0
    INTEL_REAR=0
fi
[ "$INTEL_FRONT$INTEL_REAR" = 00 ] ||
    echo "Intel IPU6 HAL: front $([ "$INTEL_FRONT" = 1 ] && echo on || echo off), rear $([ "$INTEL_REAR" = 1 ] && echo on || echo off) ($INTEL_DIR)"
# --- end of Intel HAL cameras ---
# Idle stop: each bridge stops its sensor stream after this many seconds without a consumer
# (the ISYS refuses system suspend while a stream is open) and restarts it when an app streams.
# The bridge stays running meanwhile; only a failed stop or restart exits (status 4, see the supervisor).
# CAMERA_IDLE_STOP=0 keeps both sensors streaming as before; CAMERA_IDLE_STOP=15 is the bridge's own default.
# Off unless set: on boot-13 (2026-11-19) the first idle stop hit "stream stop/close time out" in the ISYS and
# the bridge never streamed again, so no app could open a camera. Until a restart works on hardware, empty or
# invalid values mean 0 (never stop; system suspend stays blocked while the cameras stream).
IDLE_STOP=$(cfg CAMERA_IDLE_STOP)
case "$IDLE_STOP" in
    '') IDLE_STOP=0; echo "camera idle stop: off (set CAMERA_IDLE_STOP=15 in dessert.cfg to test it)" ;;
    *[!0-9]*) echo "WARNING: CAMERA_IDLE_STOP=$IDLE_STOP is not a number of seconds; idle stop off"; IDLE_STOP=0 ;;
    *) echo "camera idle stop: $IDLE_STOP s (0 = never)" ;;
esac
export IPU6_IDLE_STOP="$IDLE_STOP"
# CAMERA_RAW_DUMP=N in dessert.cfg: each bridge saves up to N raw frames, about one second into an app's
# session, with the picture it made from it and its state, into this boot's log directory
# (raw-<sensor>-<n>.{raw,yuyv,txt}, ~10-16 MB each; tools/ipu6_raw_render.c reads them). Off by default.
RAW_DUMP=$(cfg CAMERA_RAW_DUMP)
case "$RAW_DUMP" in
    ''|0) ;;
    *[!0-9]*) echo "WARNING: CAMERA_RAW_DUMP=$RAW_DUMP is not a number; no raw dumps" ;;
    *) export IPU6_RAW_DUMP_DIR="$LOGDIR" IPU6_RAW_DUMP_MAX="$RAW_DUMP"
       echo "camera raw dumps: up to $RAW_DUMP per camera into $LOGDIR" ;;
esac

if [ "$LC_FRONT" != 1 ]; then
    if [ ! -e /dev/video64 ]; then
        # One module load creates both devices; the bounds are module-wide. Min = max = OUT_W x OUT_H (the
        # bridge's OUT_WIDTH x OUT_HEIGHT): the HAL takes the largest size v4l2loopback lists, so it
        # must list only the one the bridge produces (the module's list has 1280x960 since 2026-11-20;
        # with an older module nothing would match).
        if [ "$REAR" = 1 ]; then
            set -- video_nr=64,65 "card_label=$LOOPBACK_LABEL,$REAR_LABEL" exclusive_caps=1,1
        else
            set -- video_nr=64 "card_label=$LOOPBACK_LABEL" exclusive_caps=1
        fi
        insmod /postinstall/dessert/kmod/v4l2loopback.ko "$@" \
            min_width=$OUT_W max_width=$OUT_W min_height=$OUT_H max_height=$OUT_H || {
            status=$?
            echo "ERROR: v4l2loopback insmod failed (status $status)"
            exit "$status"
        }
    fi
    for setting in min_width:$OUT_W max_width:$OUT_W min_height:$OUT_H max_height:$OUT_H; do
        parameter=${setting%:*}
        expected=${setting#*:}
        actual=$(cat "/sys/module/v4l2loopback/parameters/$parameter" 2>/dev/null) || {
            echo "ERROR: cannot verify v4l2loopback $parameter"
            exit 1
        }
        if [ "$actual" != "$expected" ]; then
            echo "ERROR: v4l2loopback $parameter is $actual, expected $expected"
            exit 1
        fi
    done
    i=0
    while [ ! -e /dev/video64 ] && [ "$i" -lt 10 ]; do
        sleep 1
        i=$((i + 1))
    done
    if [ ! -e /dev/video64 ]; then
        echo "ERROR: /dev/video64 was not created after loading v4l2loopback"
        grep '^v4l2loopback ' /proc/modules || echo "v4l2loopback is not listed in /proc/modules"
        ls /sys/class/video4linux 2>&1
        exit 1
    fi
    LOOPBACK_SYS=/sys/devices/virtual/video4linux/video64
    if [ ! -r "$LOOPBACK_SYS/name" ]; then
        echo "ERROR: /dev/video64 exists but $LOOPBACK_SYS/name is unavailable"
        exit 1
    fi
    ACTUAL_LABEL=$(cat "$LOOPBACK_SYS/name")
    if [ "$ACTUAL_LABEL" != "$LOOPBACK_LABEL" ]; then
        echo "ERROR: loopback label mismatch: got '$ACTUAL_LABEL', expected '$LOOPBACK_LABEL'"
        exit 1
    fi
    REAR_SYS=/sys/devices/virtual/video4linux/video65
    if [ "$REAR" = 1 ]; then
        # The module may predate this boot's service start (loaded with one device): then no rear.
        if [ ! -e /dev/video65 ] || [ ! -r "$REAR_SYS/name" ]; then
            echo "WARNING: /dev/video65 missing (v4l2loopback loaded without it); rear camera off"
            REAR=0
        elif [ "$(cat "$REAR_SYS/name")" != "$REAR_LABEL" ]; then
            echo "WARNING: /dev/video65 is '$(cat "$REAR_SYS/name")', not '$REAR_LABEL'; rear camera off"
            REAR=0
        fi
    fi
fi

prepare_node() {  # prepare_node NR
    chmod 666 "/dev/video$1"
    chown cameraserver:camera "/dev/video$1" 2>/dev/null || true
    chcon u:object_r:video_device:s0 "/dev/video$1" 2>/dev/null || true
}

# uvc_uevent VID PID: what the kernel says of a USB camera. It writes the numbers without zeros in front in one place, and with four digits
# in capitals in the other.
uvc_uevent() {
    printf 'DRIVER=uvcvideo\nPRODUCT=%x/%x/100\nTYPE=239/2/1\nINTERFACE=14/1/0\n' "0x$1" "0x$2"
    printf 'MODALIAS=usb:v%04Xp%04Xd0100dcEFdsc02dp01ic0Eisc01ip00in00\n' "0x$1" "0x$2"
}

# expose_uvc NR DESCRIPTOR FOLDER VID PID: Android's USB camera HAL asks sysfs which USB device a video node belongs to. videoNR belongs to
# none, so it is shown a copy of its sysfs folder, made in FOLDER, that does. 2: no copy could be made; 1: it could not be shown.
expose_uvc() {
    shown=/sys/devices/virtual/video4linux/video$1
    interface=$3/usb_dev/intf copy=$3/usb_dev/intf/video4linux/video$1
    mkdir -p "$copy" && cp "$2" "$3/descriptors" || return 2
    uvc_uevent "$4" "$5" > "$interface/uevent" || return 2
    find "$shown/" -maxdepth 1 -type f -exec cp -f {} "$copy/" \; 2>/dev/null
    ln -sfn "$interface" "$copy/device"
    ln -sfn "$3/descriptors" "$3/usb_dev/descriptors"
    ln -sfn "$3/descriptors" "$interface/descriptors"
    chmod 755 /data/local/tmp "$3" "$3/usb_dev" "$interface" "$interface/video4linux" "$copy"
    chmod 644 "$3/descriptors" "$interface/uevent"
    grep -q "$shown" /proc/mounts || mount -o bind "$copy" "$shown" && return 0
    echo "WARNING: video$1 cannot be shown as a USB camera"
    return 1
}

# The HAL has a list of built-in cameras by USB number, with the side they are on. Google's has only front cameras: the rear one is added to a
# copy, which takes its place. The numbers are from the sensor's tuning file (OV8856_0BA801T3, record 13: 2.83 mm, 1.12 um per pixel); the
# aperture is a guess.
add_rear_facing() {
    ! grep -q " $CAMERA_INFO " /proc/mounts || return 0       # done before
    if grep -q "\"$REAR_USB_VID:$REAR_USB_PID\"" "$CAMERA_INFO" 2>/dev/null; then return 0; fi
    list=$REAR_FAKE/internal_usb_camera_info.txtpb
    if cat "$CAMERA_INFO" - > "$list" <<'EOF' && chmod 644 "$list"
camera_modules {
  key: "1209:0001" # Dessert: Latitude 7320 Detachable rear OV8856 (0BA801T3) via ipu6-loopback
  value {
    lens_info {
      available_focal_lengths: 2.83
      minimum_focus_distance: 0.30
      optimal_focus_distance: 1.5
      available_apertures: 2.0
    }
    sensor_info {
      physical_size {
        width: 3.6736
        height: 2.7597
      }
      pixel_array_size {
        width: 3280
        height: 2464
      }
      active_array {
        left: 0
        top: 0
        right: 3280
        bottom: 2464
      }
    }
    facing: FACING_BACK
  }
}
EOF
    then
        chcon u:object_r:vendor_configs_file:s0 "$list" 2>/dev/null || true
        if mount -o bind "$list" "$CAMERA_INFO"; then
            echo "rear camera $REAR_USB_VID:$REAR_USB_PID: Android knows that it is at the back"
            return 0
        fi
    fi
    echo "WARNING: $CAMERA_INFO cannot be changed; Android will take the rear camera for an external one"
    return 1
}

# libcamera plugins: Google's vendor image has a libcamera-based camera HAL (service
# vendor.camera-provider-2-7-legacy-wrapper, ICameraProvider/legacy/0) that loads every .so in
# /vendor/lib64/libcamera/pipeline as a pipeline handler; on this laptop it finds no camera. Our
# plugins (installer/lib/libcamera-pipeline, tools/build_libcamera_dessert.sh) are added through a
# copy of that directory (Google's own plugins included) bind-mounted over it, then the service
# is restarted. Step 1 is dessert_test.so, an external test camera with moving colour bars.
# Off unless dessert.cfg sets CAMERA_LIBCAMERA=1: on boot-16 (2026-11-20) dessert_test.so's EXTERNAL camera
# reported PRESENT while the legacy wrapper was still in setCallbacks, the wrapper crashed
# (HandleCameraDeviceStatusChange, null pointer) 23 times in 2 minutes, and no app could open the USB
# cameras meanwhile. Until the plugin is fixed, the vendor directory is left alone by default.
# Since 2026-11-20 there are two plugins and one is added: CAMERA_LIBCAMERA=1 dessert_ipu6.so (the real
# rear camera), CAMERA_LIBCAMERA=test dessert_test.so (colour bars). Both are INTERNAL "camera1".
LIBCAMERA_PIPE=/vendor/lib64/libcamera/pipeline
LIBCAMERA_PLUGINS=/postinstall/dessert/installer/lib/libcamera-pipeline
LIBCAMERA_COPY=/data/local/tmp/dessert-libcamera-pipeline
LIBCAMERA_SERVICE=vendor.camera-provider-2-7-legacy-wrapper
LIBCAMERA_PROCESS=android.hardware.camera.provider@2.7-service-legacy-wrapper
LIBCAMERA_SETTLE_S=3	# seconds after the restart before the first look
LIBCAMERA_WATCH_S=8	# then the same pid must still run this much later
# libcamera_service_stable: 0 when the restarted service runs and keeps one pid (a crash loop
# restarts it every ~5 s with a new pid, as on boot-16).
libcamera_service_stable() {
    sleep "$LIBCAMERA_SETTLE_S"
    first=$(pidof "$LIBCAMERA_PROCESS" 2>/dev/null)
    [ -n "$first" ] || return 1
    sleep "$LIBCAMERA_WATCH_S"
    [ "$(pidof "$LIBCAMERA_PROCESS" 2>/dev/null)" = "$first" ]
}
add_libcamera_plugins() {
    case "$(cfg CAMERA_LIBCAMERA)" in
        1|both) set -- "$LIBCAMERA_PLUGINS"/dessert_ipu6.so ;;
        test) set -- "$LIBCAMERA_PLUGINS"/dessert_test.so ;;
        *)
            echo "libcamera plugins: off (CAMERA_LIBCAMERA=1 in dessert.cfg for the libcamera rear camera, =both for both cameras, =test for the test camera)"
            return 0 ;;
    esac
    if [ ! -f "$1" ]; then
        echo "WARNING: libcamera plugin $1 missing"
        return 1
    fi
    if [ ! -d "$LIBCAMERA_PIPE" ]; then
        echo "WARNING: $LIBCAMERA_PIPE missing; libcamera plugins not added"
        return 1
    fi
    if grep -q " $LIBCAMERA_PIPE " /proc/mounts; then
        echo "libcamera plugins: $LIBCAMERA_PIPE already replaced"
    else
        rm -rf "$LIBCAMERA_COPY"
        mkdir -p "$LIBCAMERA_COPY" || return 1
        cp -p "$LIBCAMERA_PIPE"/* "$LIBCAMERA_COPY"/ 2>/dev/null || true
        cp "$@" "$LIBCAMERA_COPY"/ || return 1
        chmod 755 "$LIBCAMERA_COPY"
        chmod 644 "$LIBCAMERA_COPY"/*
        dir_label=$(ls -Zd "$LIBCAMERA_PIPE" 2>/dev/null | awk '{print $1}')
        file_label=$(ls -Z "$LIBCAMERA_PIPE" 2>/dev/null | awk 'NF > 1 {print $1; exit}')
        [ -n "$dir_label" ] && chcon "$dir_label" "$LIBCAMERA_COPY" 2>/dev/null
        [ -n "$file_label" ] && chcon "$file_label" "$LIBCAMERA_COPY"/* 2>/dev/null
        mount -o bind "$LIBCAMERA_COPY" "$LIBCAMERA_PIPE" || {
            echo "WARNING: could not bind-mount $LIBCAMERA_PIPE; libcamera plugins not added"
            return 1
        }
        echo "libcamera plugins: $(ls "$LIBCAMERA_PIPE" | tr '\n' ' ')(labels ${dir_label:-?} / ${file_label:-?})"
    fi
    stop "$LIBCAMERA_SERVICE" 2>/dev/null
    start "$LIBCAMERA_SERVICE" 2>/dev/null
    echo "libcamera plugins: restarted $LIBCAMERA_SERVICE"
    # A plugin that crashes the service must not keep it (and cameraserver, waiting on it)
    # down: remove the overlay and start the service as the image ships it.
    if libcamera_service_stable; then
        echo "libcamera plugins: $LIBCAMERA_SERVICE stable (pid $(pidof "$LIBCAMERA_PROCESS"))"
        return 0
    fi
    echo "WARNING: $LIBCAMERA_SERVICE crashed or restarted with the plugins; removing them for this boot"
    stop "$LIBCAMERA_SERVICE" 2>/dev/null
    umount "$LIBCAMERA_PIPE" 2>/dev/null || umount -l "$LIBCAMERA_PIPE" 2>/dev/null
    start "$LIBCAMERA_SERVICE" 2>/dev/null
    if grep -q " $LIBCAMERA_PIPE " /proc/mounts; then
        echo "WARNING: $LIBCAMERA_PIPE is still overlaid"
    else
        echo "libcamera plugins: removed; $LIBCAMERA_SERVICE restarted without them"
    fi
    return 1
}

# wait_active LOGFILE PID: 0 once the bridge logs that it streams, 1 if it exits or times out.
wait_active() {
    i=0
    while [ "$i" -lt 15 ]; do
        if grep -q '^bridge active:' "$1" 2>/dev/null; then
            return 0
        fi
        kill -0 "$2" 2>/dev/null || return 1
        sleep 1
        i=$((i + 1))
    done
    return 1
}

if [ "$LC_FRONT" != 1 ]; then
    prepare_node 64
    FAKE_DIR=/data/local/tmp/ipu6-camera-fake
    expose_uvc 64 "$FRONT_DESC" "$FAKE_DIR" 0408 4052
    [ "$?" = 2 ] && exit 1
fi

# OV5678_WINDOWS_ISP=1 in dessert.cfg: the front sensor gets the Windows driver's
# 0x5000/0x3d8c/0x3d8d values when its bridge starts streaming (A/B test, see
# docs/ov5678-windows-vs-linux.md). The rebuilt ov5675.ko provides the parameter and logs
# the values in effect ("dessert: Windows ISP values") in the kernel log.
WINISP=/sys/module/ov5675/parameters/dessert_windows_isp
if [ "$(cfg OV5678_WINDOWS_ISP)" = 1 ]; then
    if [ -w "$WINISP" ] && echo Y > "$WINISP"; then
        echo "OV5678 Windows ISP values: on"
    else
        echo "WARNING: OV5678_WINDOWS_ISP=1 but $WINISP is not writable (old ov5675.ko?)"
    fi
elif [ -e "$WINISP" ]; then
    echo N > "$WINISP" 2>/dev/null || true
    echo "OV5678 Windows ISP values: off"
fi

BRIDGE_CPU=/postinstall/dessert/installer/bin$SIZE_DIR/ipu6-loopback
BRIDGE_GPU=/postinstall/dessert/installer/bin$SIZE_DIR/vulkan/ipu6-loopback
if [ ! -x "$BRIDGE_CPU" ]; then
    echo "ERROR: missing IPU6 loopback bridge binary"
    exit 1
fi
# Converter: the Android-native build does the per-pixel work on the GPU (Vulkan compute; same
# picture as the CPU converter). It is used only when it starts and finds a Vulkan GPU
# (--probe-gpu); CAMERA_GPU=0 in dessert.cfg keeps the static CPU build. A GPU bridge that fails to
# start, or exits later, is replaced by the CPU build (start_bridge below, and the supervisor).
# --- converter choice (tools/test_ipu6_camera_bridge.sh runs this block) ---
BRIDGE=$BRIDGE_CPU
probe=
if [ "$(cfg CAMERA_GPU)" = 0 ]; then
    echo "camera converter: CPU (CAMERA_GPU=0)"
elif [ ! -x "$BRIDGE_GPU" ]; then
    echo "camera converter: CPU (no GPU build at $BRIDGE_GPU)"
elif probe=$(timeout 10 "$BRIDGE_GPU" --probe-gpu 2>&1); then
    BRIDGE=$BRIDGE_GPU
    echo "camera converter: GPU ($(echo "$probe" | tail -n 1))"
    echo "$probe" | sed 's/^/  probe: /'
else
    echo "camera converter: CPU (GPU build unusable: $(echo "$probe" | tail -n 1))"
    echo "$probe" | sed 's/^/  probe: /'
fi
# --- end of converter choice ---
# Optional colour matrices and lens shading extracted from each module's Windows tuning file
# (tools/extract_aiqb_ccm.py): ov5678_* (front) and ov8856_* (rear). Proprietary data: only ever
# on the stick, never in git.
CAL=/postinstall/dessert/camera
[ -d "$CAL" ] || CAL=
if pgrep -f '/ipu6-loopback ' >/dev/null 2>&1; then
    echo "ERROR: bridge is already running outside this init service"
    exit 1
fi
FRONT_LOOP=$BRIDGE
if [ "$INTEL_FRONT$INTEL_REAR" != 00 ] && ! "$INTEL_HAL" --prepare; then
    echo "WARNING: Intel IPU6 HAL root not ready; both cameras on ipu6-loopback"
    INTEL_FRONT=0
    INTEL_REAR=0
fi
if [ "$INTEL_FRONT" = 1 ]; then
    "$INTEL_HAL" /dev/media0 "$FRONT_OUT" > "$LOGDIR/camera-bridge-runtime.txt" 2>&1 &
    BRIDGE_PID=$!
    echo "Started front Intel HAL camera pid=$BRIDGE_PID ($INTEL_HAL)"
    if wait_active "$LOGDIR/camera-bridge-runtime.txt" "$BRIDGE_PID"; then
        BRIDGE=$INTEL_HAL
    else
        echo "WARNING: front Intel HAL camera did not start; front on ipu6-loopback"
        tail -n 5 "$LOGDIR/camera-bridge-runtime.txt" 2>/dev/null
        kill "$BRIDGE_PID" 2>/dev/null || true
        wait "$BRIDGE_PID" 2>/dev/null || true
        "$INTEL_HAL" --release-links ov5675
        INTEL_FRONT=0
    fi
fi
if [ "$INTEL_FRONT" != 1 ]; then
    "$BRIDGE" $FRONT_OPTIONS /dev/media0 "$FRONT_OUT" ${CAL:+"$CAL"} \
        >> "$LOGDIR/camera-bridge-runtime.txt" 2>&1 &
    BRIDGE_PID=$!
    echo "Started bridge pid=$BRIDGE_PID ($BRIDGE)"
fi

if [ "$INTEL_FRONT" != 1 ] && ! wait_active "$LOGDIR/camera-bridge-runtime.txt" "$BRIDGE_PID" && [ "$BRIDGE" = "$BRIDGE_GPU" ]; then
    echo "WARNING: GPU bridge did not reach streaming state; using the CPU converter"
    kill "$BRIDGE_PID" 2>/dev/null || true
    wait "$BRIDGE_PID" 2>/dev/null || true
    BRIDGE=$BRIDGE_CPU
    "$BRIDGE" $FRONT_OPTIONS /dev/media0 "$FRONT_OUT" ${CAL:+"$CAL"} \
        >> "$LOGDIR/camera-bridge-runtime.txt" 2>&1 &
    BRIDGE_PID=$!
    echo "Started bridge pid=$BRIDGE_PID ($BRIDGE)"
    wait_active "$LOGDIR/camera-bridge-runtime.txt" "$BRIDGE_PID" || BRIDGE_PID=
fi
if [ -z "$BRIDGE_PID" ] || ! kill -0 "$BRIDGE_PID" 2>/dev/null; then
    echo "ERROR: IPU6 loopback bridge did not reach streaming state"
    [ -n "$BRIDGE_PID" ] && kill "$BRIDGE_PID" 2>/dev/null || true
    exit 1
fi

# Rear: second sensor on its own CSI2 port and ISYS capture node, streamed concurrently with the
# front. Its sysfs identity and facing entry are only added once it streams, so a failed rear
# never shows up in Android as a camera without frames.
REAR_PID_RUN=
REAR_FAKE=/data/local/tmp/ipu6-camera-fake-rear
REAR_LOG=$LOGDIR/camera-bridge-rear-runtime.txt
# The rear's bridge build and output: as the front's (v4l2loopback /dev/video65), or for the
# libcamera rear the 4:3 1920x1440 builds (installer/bin/1920x1440/, whatever CAMERA_SIZE says: the
# plugin crops and scales to each stream) with the output "channel:camera1". GPU when the front
# runs on the GPU.
# --- rear bridge choice (tools/test_ipu6_camera_bridge.sh runs this block) ---
REAR_BRIDGE_CPU=$BRIDGE_CPU
REAR_BRIDGE_GPU=$BRIDGE_GPU
REAR_OUT=/dev/video65
if [ "$LC_REAR" = 1 ]; then
    REAR_BRIDGE_CPU=/postinstall/dessert/installer/bin/1920x1440/ipu6-loopback
    REAR_BRIDGE_GPU=/postinstall/dessert/installer/bin/1920x1440/vulkan/ipu6-loopback
    REAR_OUT=channel:camera1
    if [ ! -x "$REAR_BRIDGE_CPU" ]; then
        echo "WARNING: missing $REAR_BRIDGE_CPU; libcamera rear camera off"
        LC_REAR=0
    fi
fi
REAR_BRIDGE=$REAR_BRIDGE_CPU
# (FRONT_LOOP: the front's own bridge choice, also when the front runs on Intel's HAL)
if { [ "$BRIDGE" = "$BRIDGE_GPU" ] || [ "${FRONT_LOOP:-}" = "$BRIDGE_GPU" ]; } && [ -x "$REAR_BRIDGE_GPU" ]; then
    REAR_BRIDGE=$REAR_BRIDGE_GPU
fi
REAR_LOOP=$REAR_BRIDGE
if [ "${INTEL_REAR:-0}" = 1 ] && [ "$LC_REAR" = 1 ]; then
    REAR_BRIDGE=$INTEL_HAL
fi
# --- end of rear bridge choice ---
if [ "$REAR" = 1 ] || [ "$LC_REAR" = 1 ]; then
    [ "$REAR" = 1 ] && prepare_node 65
    "$REAR_BRIDGE" --sensor "$REAR_SENSOR" --rotate "$REAR_ROTATION" /dev/media0 "$REAR_OUT" ${CAL:+"$CAL"} \
        > "$REAR_LOG" 2>&1 &
    REAR_PID_RUN=$!
    echo "Started rear bridge pid=$REAR_PID_RUN ($REAR_BRIDGE, output $REAR_OUT)"
    if [ "$REAR_BRIDGE" = "${INTEL_HAL:-}" ] && ! wait_active "$REAR_LOG" "$REAR_PID_RUN"; then
        echo "WARNING: rear Intel HAL camera did not start; rear on ipu6-loopback"
        tail -n 5 "$REAR_LOG" 2>/dev/null
        kill "$REAR_PID_RUN" 2>/dev/null || true
        wait "$REAR_PID_RUN" 2>/dev/null || true
        "$INTEL_HAL" --release-links ov8856
        REAR_BRIDGE=$REAR_LOOP
        "$REAR_BRIDGE" --sensor "$REAR_SENSOR" --rotate "$REAR_ROTATION" /dev/media0 "$REAR_OUT" ${CAL:+"$CAL"} \
            >> "$REAR_LOG" 2>&1 &
        REAR_PID_RUN=$!
        echo "Started rear bridge pid=$REAR_PID_RUN ($REAR_BRIDGE, output $REAR_OUT)"
    fi
    if wait_active "$REAR_LOG" "$REAR_PID_RUN" &&
       { [ "$LC_REAR" = 1 ] || expose_uvc 65 "$REAR_DESC" "$REAR_FAKE" "$REAR_USB_VID" "$REAR_USB_PID"; }; then
        [ "$LC_REAR" = 1 ] || add_rear_facing || true
        echo "Rear bridge ready$([ "$LC_REAR" = 1 ] && echo " (libcamera frame channel $REAR_OUT)")"
    else
        echo "WARNING: rear bridge did not reach streaming state; front camera only"
        tail -n 5 "$REAR_LOG" 2>/dev/null
        kill "$REAR_PID_RUN" 2>/dev/null || true
        wait "$REAR_PID_RUN" 2>/dev/null || true
        REAR_PID_RUN=
    fi
fi

# Rescan the new virtual UVC device after its node and sysfs identity exist.
# With both cameras on libcamera, a plugin that cannot be used would leave no camera at all: stop
# the bridges and run this script again on the USB route (the loopback was never loaded, so it
# starts clean). With the rear only, the front is unaffected and the rear is off for this boot.
if ! add_libcamera_plugins && [ "$LC_FRONT" = 1 ]; then
    echo "WARNING: libcamera cameras unusable this boot; restarting the bridges on the USB route"
    for pid in $BRIDGE_PID $REAR_PID_RUN; do
        kill "$pid" 2>/dev/null
        wait "$pid" 2>/dev/null
    done
    DESSERT_CAMERA_USB_FALLBACK=1 exec /system/bin/sh "$0" "$BOOT_ID"
fi
# They only look for cameras when they start; init starts them again
killall -9 android.hardware.camera.provider-usb-service.android-desktop cameraserver 2>/dev/null || true
echo "Bridge ready; supervising pid=$BRIDGE_PID${REAR_PID_RUN:+ and rear pid=$REAR_PID_RUN}"

# Supervise both bridges. A bridge exits when it gets no good IPU6 frame for 10 s (or on a
# hard error, or when a restart after an idle stop fails); it is then restarted, at most
# BRIDGE_RESTARTS times per sensor, 5 s after its exit, appending to its runtime log. A bridge
# that ran for BRIDGE_HEALTHY_S before exiting gets its restarts back: with idle stops a bridge
# runs for days and starts its sensor many times, so only failures in a row count. Idle stops
# themselves never exit. A bridge whose idle stop or restart failed (a step blocked for 12 s, the
# restart failed, or no frame came 5 s after it) exits with status 4: it is restarted at once
# (without using up a restart) with --idle-stop 0, so that camera streams without idle stops
# for the rest of the boot. The loopback nodes and their sysfs identities stay, and one bridge
# dying never stops the other. The script ends (for init) only when the front bridge has used
# up its restarts and the rear is gone too.
BRIDGE_RESTARTS=3
BRIDGE_HEALTHY_S=300
FRONT_RESTARTS=0
REAR_RESTARTS=0
FRONT_SINCE=$(date +%s)
REAR_SINCE=$FRONT_SINCE
EXIT_IDLE_FAILED=4
FRONT_IDLE_STOP=$IDLE_STOP
REAR_IDLE_STOP=$IDLE_STOP
start_front() {
    "$BRIDGE" $FRONT_OPTIONS --idle-stop "$FRONT_IDLE_STOP" /dev/media0 "$FRONT_OUT" ${CAL:+"$CAL"} \
        >> "$LOGDIR/camera-bridge-runtime.txt" 2>&1 &
    BRIDGE_PID=$!
    FRONT_SINCE=$(date +%s)
}
start_rear() {
    "$REAR_BRIDGE" --sensor "$REAR_SENSOR" --rotate "$REAR_ROTATION" --idle-stop "$REAR_IDLE_STOP" /dev/media0 "$REAR_OUT" ${CAL:+"$CAL"} \
        >> "$REAR_LOG" 2>&1 &
    REAR_PID_RUN=$!
    REAR_SINCE=$(date +%s)
}
# ran_long SINCE: true when the bridge started at SINCE has run for BRIDGE_HEALTHY_S or more.
ran_long() {
    [ $(( $(date +%s) - $1 )) -ge "$BRIDGE_HEALTHY_S" ]
}
status=0
while [ -n "$BRIDGE_PID$REAR_PID_RUN" ]; do
    sleep 2
    if [ -n "$BRIDGE_PID" ] && ! kill -0 "$BRIDGE_PID" 2>/dev/null; then
        wait "$BRIDGE_PID"
        status=$?
        echo "$(date +%T) front bridge pid=$BRIDGE_PID exited with status $status"
        BRIDGE_PID=
        if ran_long "$FRONT_SINCE"; then
            FRONT_RESTARTS=0
        fi
        if [ "$BRIDGE" = "$BRIDGE_GPU" ]; then
            BRIDGE=$BRIDGE_CPU
            echo "$(date +%T) GPU bridge exited; restarts use the CPU converter"
        fi
        if [ "$BRIDGE" = "${INTEL_HAL:-}" ] && [ "$FRONT_RESTARTS" -ge "$BRIDGE_RESTARTS" ]; then
            "$INTEL_HAL" --release-links ov5675
            BRIDGE=$BRIDGE_CPU
            FRONT_RESTARTS=0
            echo "$(date +%T) front Intel HAL camera out of restarts; front on ipu6-loopback (CPU) for this boot"
        fi
        if [ "$status" = "$EXIT_IDLE_FAILED" ] && [ "$FRONT_IDLE_STOP" != 0 ]; then
            FRONT_IDLE_STOP=0
            start_front
            echo "$(date +%T) front idle stop failed; restarted front bridge pid=$BRIDGE_PID with idle stop off for this boot"
        elif [ "$FRONT_RESTARTS" -lt "$BRIDGE_RESTARTS" ]; then
            FRONT_RESTARTS=$((FRONT_RESTARTS + 1))
            sleep 5
            start_front
            echo "$(date +%T) restarted front bridge pid=$BRIDGE_PID ($FRONT_RESTARTS of $BRIDGE_RESTARTS)"
        else
            echo "ERROR: front bridge out of restarts"
        fi
    fi
    if [ -n "$REAR_PID_RUN" ] && ! kill -0 "$REAR_PID_RUN" 2>/dev/null; then
        wait "$REAR_PID_RUN"
        rear_status=$?
        echo "$(date +%T) rear bridge pid=$REAR_PID_RUN exited with status $rear_status"
        REAR_PID_RUN=
        if ran_long "$REAR_SINCE"; then
            REAR_RESTARTS=0
        fi
        if [ "$REAR_BRIDGE" = "$REAR_BRIDGE_GPU" ]; then
            REAR_BRIDGE=$REAR_BRIDGE_CPU
            echo "$(date +%T) rear GPU bridge exited; restarts use the CPU converter"
        fi
        if [ "$REAR_BRIDGE" = "${INTEL_HAL:-}" ] && [ "$REAR_RESTARTS" -ge "$BRIDGE_RESTARTS" ]; then
            "$INTEL_HAL" --release-links ov8856
            REAR_BRIDGE=$REAR_BRIDGE_CPU
            REAR_RESTARTS=0
            echo "$(date +%T) rear Intel HAL camera out of restarts; rear on ipu6-loopback (CPU) for this boot"
        fi
        if [ "$rear_status" = "$EXIT_IDLE_FAILED" ] && [ "$REAR_IDLE_STOP" != 0 ]; then
            REAR_IDLE_STOP=0
            start_rear
            echo "$(date +%T) rear idle stop failed; restarted rear bridge pid=$REAR_PID_RUN with idle stop off for this boot"
        elif [ "$REAR_RESTARTS" -lt "$BRIDGE_RESTARTS" ]; then
            REAR_RESTARTS=$((REAR_RESTARTS + 1))
            sleep 5
            start_rear
            echo "$(date +%T) restarted rear bridge pid=$REAR_PID_RUN ($REAR_RESTARTS of $BRIDGE_RESTARTS)"
        else
            echo "WARNING: rear bridge out of restarts"
        fi
    fi
done
echo "ERROR: no IPU6 loopback bridge left running (front status $status)"
exit "$status"
