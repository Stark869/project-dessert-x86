#!/system/bin/sh
# The Auto-rotate tile in Quick Settings does nothing on a laptop without an accelerometer (gbOS86 #80, Galaxy Book4 Pro).
# Google's tile does not check for a sensor, so take "rotation" out of each user's saved tile list (secure sysui_qs_tiles), once per
# user: it can be added back with the pencil and then stays. Left alone: tablets, convertibles and detachables (DMI chassis_type 30-32,
# even when their sensor is not supported yet) and any laptop with an accelerometer. ROTATION_TILE=1 in dessert.cfg keeps the tile.
# Usage: rotation_tile.sh LOG [ROTATION_TILE]. Run by the hook's dessert_rotation_tile service at boot_completed; tested by tools/test_rotation_tile.sh.
#
# Flashlight (HP Elite x2 1012 G2, kernel/dessert_torch, HANDOFF.md 2026-12-21): where the LED white:torch exists, enable the Dessert
# Toolbox's Flashlight tile for every user, on every start (component state is per user: the app's own receiver ran only for user 0,
# while the desktop is user 10, so the tile never showed in update 202612211137), and put it first in each user's tile list once
# (after that the user may move or remove it and it stays that way).
LOG=${1:-/dev/null}
ROTATION_TILE=${2:-}
SYS=${DESSERT_SYSFS_ROOT:-/sys}
MARK=${DESSERT_ROTATION_MARK:-/data/local/tmp/.dessert_rotation_tile}   # one line per user already done
TORCH_MARK=${DESSERT_TORCH_MARK:-/data/local/tmp/.dessert_torch_tile}   # the same, for the Flashlight tile
TORCH_TILE='custom(org.dessert86.updater/.FlashlightTile)'
exec >> "$LOG" 2>&1
echo "$(date) rotation_tile"
users() { cmd user list 2>/dev/null | sed -n 's/.*UserInfo{\([0-9]*\):.*/\1/p'; }

rotation() {
  [ "$ROTATION_TILE" = 1 ] && { echo "ROTATION_TILE=1: Auto-rotate tile kept"; return 0; }
  case "$(cat "$SYS/class/dmi/id/chassis_type" 2>/dev/null)" in
    30|31|32) echo "tablet or convertible: tile kept"; return 0 ;;
  esac
  for n in "$SYS"/bus/iio/devices/*/name; do
    case "$(cat "$n" 2>/dev/null)" in *accel*) echo "accelerometer $(cat "$n"): tile kept"; return 0 ;; esac
    [ -e "${n%/name}/in_accel_x_raw" ] && { echo "accelerometer $(cat "$n"): tile kept"; return 0; }
  done
  for u in $(users); do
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
}

flashlight() {
  [ -e "$SYS/class/leds/white:torch/brightness" ] || return 0
  pm path org.dessert86.updater >/dev/null 2>&1 || { echo "flashlight: Dessert Toolbox not installed, no tile"; return 0; }
  for u in $(users); do
    pm enable --user "$u" org.dessert86.updater/.FlashlightTile >/dev/null 2>&1 \
      && echo "user $u: Flashlight tile enabled" || { echo "user $u: could not enable the Flashlight tile"; continue; }
    grep -qx "$u" "$TORCH_MARK" 2>/dev/null && continue
    cur=$(settings --user "$u" get secure sysui_qs_tiles 2>/dev/null)
    case ",$cur," in
      ,,|,null,) echo "user $u: no saved tile list yet, Flashlight added next boot"; continue ;;
      *",$TORCH_TILE,"*) echo "user $u: Flashlight tile already listed" ;;
      *) if settings --user "$u" put secure sysui_qs_tiles "$TORCH_TILE,$cur"; then echo "user $u: Flashlight tile added"
         else echo "user $u: could not save the tile list"; continue; fi ;;
    esac
    echo "$u" >> "$TORCH_MARK"
  done
}

rotation
flashlight
exit 0
