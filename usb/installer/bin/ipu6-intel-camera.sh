#!/system/bin/sh
# MIPI cameras on Intel IPU6 laptops other than the Latitude 7320 Detachable (its own bridge: ipu6-camera-bridge.sh), through
# Intel's public camera pack: Intel's HAL in a chroot (installer/ipu6hal/ipu6hal-camera.sh, ipu6hal_feeder) on the frame channel,
# and our libcamera plugin (dessert_ipu6.so) in Google's libcamera camera service. First laptop: Galaxy Book4 Pro 960XGK
# (Meteor Lake, OV02C10 front on CSI port 4), 2026-12-21.
#
#   ipu6-intel-camera.sh BOOT_ID        (the hook's dessert_intelcam service, at boot_completed)
#
# Needs: dessert/ipu6pub/root.tgz (the public pack's root, tools/ipu6hal/build_public_pack.sh, release camera-pack-*; build.sh
# fetches it), intel-ipu6-psys.ko for the running kernel (dessert/kmod), a bound sensor that Intel tunes on this platform
# (hwdetect.sh dessert_camera_sensors, the same check as camera.txt) and that ipu6hal-camera.sh has sizes for (SUPPORTED below).
# dessert.cfg CAMERA_INTEL_PUBLIC=0 turns it off. Log: logs/boot-N/camera-intel.txt. Tested by tools/test_ipu6_intel_camera.sh.
set -u
BOOT_ID=${1:-unknown}
case "$BOOT_ID" in ''|*[!0-9]*) BOOT_ID=unknown ;; esac
G=${DESSERT_G:-/postinstall/dessert}
LOGDIR=$G/logs/boot-$BOOT_ID
mkdir -p "$LOGDIR" 2>/dev/null
LOG=${DESSERT_INTELCAM_LOG:-$LOGDIR/camera-intel.txt}
exec >> "$LOG" 2>&1
echo "=== Intel IPU6 camera (public pack) $(date) ==="

SYS=${DESSERT_SYSFS_ROOT:-/sys}
PACK=${DESSERT_IPU6PUB_DIR:-$G/ipu6pub}
WRAP=${DESSERT_IPU6HAL_WRAP:-$G/installer/ipu6hal/ipu6hal-camera.sh}
HWDETECT=${DESSERT_HWDETECT:-$G/hwdetect.sh}
SUPPORTED="ov02c10"
cfg() { sed -n "s/^$1=//p" "$G/dessert.cfg" 2>/dev/null | tail -n 1 | tr -d '\r"'; }

case "$(cat "$SYS/class/dmi/id/product_name" 2>/dev/null)" in
  'Latitude 7320 Detachable'|*Surface*) echo "this model has its own camera bridge; not started"; exit 0 ;;
esac
case "$(cfg CAMERA_INTEL_PUBLIC)" in
  0|off|no) echo "off (CAMERA_INTEL_PUBLIC=0)"; exit 0 ;;
esac
[ -s "$PACK/root.tgz" ] || { echo "no $PACK/root.tgz (Intel's public camera pack): build.sh puts it on new sticks"; exit 0; }
[ -s "$WRAP" ] || { echo "no $WRAP"; exit 0; }

# hwdetect.sh's platform and sensor detection, the code that writes camera.txt (functions only: the script itself runs at boot).
[ -f "$HWDETECT" ] || { echo "no $HWDETECT"; exit 0; }
eval "$(awk '/^DESSERT_IPU6_INDEX_DEFAULT=/ { print } /^dessert_ipu6_platform\(\)|^dessert_camera_sensors\(\)/ { f = 1 } f { print } f && /^}/ { f = 0 }' "$HWDETECT")"
export DESSERT_IPU6_INDEX=${DESSERT_IPU6_INDEX:-$G/installer/ipu6hal/intel-sensors.txt}
PLAT=$(dessert_ipu6_platform) || { echo "no Intel IPU6 on PCI"; exit 0; }
set -- $PLAT
PLATFORM=$1
case "$PLATFORM" in
  ipu6|ipu6ep|ipu6epmtl) ;;
  *) echo "platform $PLATFORM ($PLAT): not in Intel's IPU6 pack"; exit 0 ;;
esac
echo "platform: $PLAT"

# The first bound sensor with Intel tuning on this platform and sizes in ipu6hal-camera.sh. Front = camera0, rear = camera1
# (Google's camera_hal.yaml; the plugin names them so).
SENSOR= CHANNEL=
REC=$(dessert_camera_sensors)
OLDIFS=$IFS
IFS='
'
for r in $REC; do
  IFS='|' read -r s acpi drv bound ent panel facing profile tunings <<EOF
$r
EOF
  echo "sensor $s ($acpi): bound ${bound}, entity ${ent}, facing ${facing}, Intel profile ${profile}"
  [ -n "$SENSOR" ] && continue
  [ "$bound" != no ] && [ "$profile" != - ] || continue
  case " $SUPPORTED " in *" $s "*) ;; *) echo "  no output sizes for $s in ipu6hal-camera.sh yet: not started"; continue ;; esac
  SENSOR=$s
  case "$facing" in rear*) CHANNEL=camera1 ;; *) CHANNEL=camera0 ;; esac
done
IFS=$OLDIFS
[ -n "$SENSOR" ] || { echo "no sensor to start"; exit 0; }
echo "starting $SENSOR on channel $CHANNEL with Intel config $PLATFORM"

export DESSERT_IPU6HAL_PACK=$PACK IPU6HAL_PLATFORM=$PLATFORM
[ -n "${DESSERT_INTELCAM_DRYRUN:-}" ] && { echo "dry run: $WRAP --sensor $SENSOR /dev/media0 channel:$CHANNEL"; exit 0; }
sh "$WRAP" --prepare || { echo "Intel HAL root or PSYS driver not ready; no camera"; exit 1; }

# Google's libcamera service loads the plugins in this folder; the plugin publishes a camera only when its frame channel already
# listens, so it is added (and the service restarted) after the feeder's "bridge active:" line. A crash loop removes it again.
PIPE=/vendor/lib64/libcamera/pipeline
PLUGIN=$G/installer/lib/libcamera-pipeline/dessert_ipu6.so
COPY=/data/local/tmp/dessert-libcamera-pipeline
SERVICE=vendor.camera-provider-2-7-legacy-wrapper
PROCESS=android.hardware.camera.provider@2.7-service-legacy-wrapper
add_plugin() {
  [ -f "$PLUGIN" ] || { echo "no $PLUGIN"; return 1; }
  if ! grep -q " $PIPE " /proc/mounts; then
    rm -rf "$COPY" && mkdir -p "$COPY" || return 1
    cp -p "$PIPE"/* "$COPY"/ 2>/dev/null
    cp "$PLUGIN" "$COPY"/ || return 1
    chmod 755 "$COPY"; chmod 644 "$COPY"/*
    dl=$(ls -Zd "$PIPE" 2>/dev/null | awk '{print $1}'); fl=$(ls -Z "$PIPE" 2>/dev/null | awk 'NF > 1 {print $1; exit}')
    [ -n "$dl" ] && chcon "$dl" "$COPY" 2>/dev/null
    [ -n "$fl" ] && chcon "$fl" "$COPY"/* 2>/dev/null
    mount -o bind "$COPY" "$PIPE" || { echo "cannot bind $PIPE"; return 1; }
  fi
  stop "$SERVICE"; start "$SERVICE"
  sleep 3; p1=$(pidof "$PROCESS"); sleep 8; p2=$(pidof "$PROCESS")
  if [ -n "$p1" ] && [ "$p1" = "$p2" ]; then echo "libcamera plugin added, $SERVICE stable (pid $p1)"; return 0; fi
  echo "WARNING: $SERVICE restarted or crashed with the plugin; removing it for this boot"
  stop "$SERVICE"; umount "$PIPE" 2>/dev/null; start "$SERVICE"
  return 1
}

FLOG=$LOGDIR/camera-intel-feeder.txt
tries=0 plugged=0
while [ $tries -lt 5 ]; do
  tries=$((tries + 1))
  : > "$FLOG"
  sh "$WRAP" --sensor "$SENSOR" /dev/media0 "channel:$CHANNEL" >> "$FLOG" 2>&1 &
  pid=$!
  i=0
  while [ $i -lt 30 ] && kill -0 "$pid" 2>/dev/null && ! grep -q 'bridge active:' "$FLOG"; do sleep 1; i=$((i + 1)); done
  if grep -q 'bridge active:' "$FLOG"; then
    echo "start $tries: $(grep -m1 'bridge active:' "$FLOG")"
    if [ $plugged = 0 ]; then add_plugin && plugged=1 || { kill "$pid" 2>/dev/null; exit 1; }; fi
    wait "$pid"; rc=$?
    echo "feeder exited ($rc); last lines:"; tail -n 5 "$FLOG"
    cat "$FLOG" >> "$LOGDIR/camera-intel-feeder-old.txt" 2>/dev/null
  else
    kill "$pid" 2>/dev/null
    echo "start $tries: no 'bridge active:' in 30 s; feeder log:"; tail -n 15 "$FLOG"
    cat "$FLOG" >> "$LOGDIR/camera-intel-feeder-old.txt" 2>/dev/null
  fi
  sleep $((tries * 3))
done
echo "gave up after $tries starts"
exit 1
