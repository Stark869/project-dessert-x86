#!/system/bin/sh
# Android's "Device name" (Settings.Global.device_name: Settings > About, Bluetooth, Quick Share) follows DEVICE_MODEL from
# dessert.cfg; hook.sh resolves DEVICE_MODEL=auto (the default) to this PC's maker and model. Run by the dessert_devname service:
#   device_name.sh NAME GOOGLE_NAME STATE_FILE LOG
# A name typed in Android's Settings wins. The name is set only while the current one is empty, Google's own (GOOGLE_NAME, e.g.
# "ASUS Googlebook 14"), or the one this script set last time (kept in STATE_FILE).
name=$1; google=$2; state=$3; out=${4:-/dev/null}
[ -n "$name" ] || exit 0
exec >> "$out" 2>&1
sleep "${DESSERT_DEVNAME_WAIT:-15}"
i=0
while ! cur=$(settings get global device_name 2>/dev/null); do
  i=$((i + 1)); [ $i -lt 30 ] || { echo "device name: settings did not answer"; exit 1; }
  sleep 2
done
last=$(cat "$state" 2>/dev/null)
case "$cur" in
  "$name") echo "device name: $name (already set)"; echo "$name" > "$state"; exit 0 ;;
  ''|null|"$google"|"$last") ;;
  *) echo "device name: '$cur' was set in Android's Settings, kept (DEVICE_MODEL gives '$name')"; exit 0 ;;
esac
settings put global device_name "$name" && echo "$name" > "$state" && echo "device name: $name (was '$cur')"
