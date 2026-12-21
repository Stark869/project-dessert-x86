#!/system/bin/sh
# The Auto-rotate tile in Quick Settings does nothing on a laptop without an accelerometer (gbOS86 #80, Galaxy Book4 Pro).
# Google's tile does not check for a sensor, so take "rotation" out of each user's saved tile list (secure sysui_qs_tiles), once per
# user: it can be added back with the pencil and then stays. Left alone: tablets, convertibles and detachables (DMI chassis_type 30-32,
# even when their sensor is not supported yet) and any laptop with an accelerometer. ROTATION_TILE=1 in dessert.cfg keeps the tile.
# Usage: rotation_tile.sh LOG. Run by the hook's dessert_rotation_tile service at boot_completed; tested by tools/test_rotation_tile.sh.
LOG=${1:-/dev/null}
SYS=${DESSERT_SYSFS_ROOT:-/sys}
MARK=${DESSERT_ROTATION_MARK:-/data/local/tmp/.dessert_rotation_tile}   # one line per user already done
exec >> "$LOG" 2>&1
echo "$(date) rotation_tile"
case "$(cat "$SYS/class/dmi/id/chassis_type" 2>/dev/null)" in
  30|31|32) echo "tablet or convertible: tile kept"; exit 0 ;;
esac
for n in "$SYS"/bus/iio/devices/*/name; do
  case "$(cat "$n" 2>/dev/null)" in *accel*) echo "accelerometer $(cat "$n"): tile kept"; exit 0 ;; esac
done
for u in $(cmd user list 2>/dev/null | sed -n 's/.*UserInfo{\([0-9]*\):.*/\1/p'); do
  grep -qx "$u" "$MARK" 2>/dev/null && continue
  cur=$(settings --user "$u" get secure sysui_qs_tiles 2>/dev/null)
  case "$cur" in
    ''|null) echo "user $u: no saved tile list yet (tried again next boot)"; continue ;;
    rotation) echo "user $u: Auto-rotate is the only tile, kept" ;;   # an empty list would bring Google's default back
    *) new=$(echo ",$cur," | sed 's/,rotation,/,/; s/^,//; s/,$//')
       if [ "$new" = "$cur" ]; then echo "user $u: no Auto-rotate tile"
       elif settings --user "$u" put secure sysui_qs_tiles "$new"; then echo "user $u: Auto-rotate tile removed"
       else echo "user $u: could not save the tile list"; continue; fi ;;
  esac
  echo "$u" >> "$MARK"
done
exit 0
