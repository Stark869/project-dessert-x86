#!/bin/sh
# usb/rotation_tile.sh with fake cmd/settings/sysfs: on a laptop without an accelerometer the Auto-rotate tile leaves each user's
# Quick Settings once; a tile the user adds back stays, and tablets, convertibles and laptops with an accelerometer are untouched.
#   tools/test_rotation_tile.sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail() { echo "test_rotation_tile: FAIL: $*" >&2; [ ! -f "$T/log" ] || cat "$T/log" >&2; exit 1; }
mkdir -p "$T/bin"
cat > "$T/bin/cmd" <<'CMD'
#!/bin/sh
printf 'Users:\n\tUserInfo{0:Owner:c13} running\n\tUserInfo{10:Me:c13} running\n'
CMD
cat > "$T/bin/settings" <<'SET'
#!/bin/sh
[ "$1 $4 $5" = "--user secure sysui_qs_tiles" ] || { echo "unexpected: $*" >> "$T/bad"; exit 1; }
case $3 in get) cat "$T/set/$2" 2>/dev/null || echo null ;; put) echo "$6" > "$T/set/$2" ;; esac
SET
chmod +x "$T/bin/cmd" "$T/bin/settings"
export T PATH="$T/bin:$PATH"
SHARE='custom(com.google.android.gms/.nearby.sharing.SharingTileService)'
new() { # CHASSIS [IIO_NAME...]: a fresh laptop
  rm -rf "$T/set" "$T/sys" "$T/mark" "$T/log"; mkdir -p "$T/set" "$T/sys/class/dmi/id" "$T/sys/bus/iio/devices"
  echo "$1" > "$T/sys/class/dmi/id/chassis_type"; shift; i=0
  for d in "$@"; do mkdir -p "$T/sys/bus/iio/devices/iio:device$i"; echo "$d" > "$T/sys/bus/iio/devices/iio:device$i/name"; i=$((i+1)); done
}
go() { DESSERT_SYSFS_ROOT="$T/sys" DESSERT_ROTATION_MARK="$T/mark" sh "$ROOT/usb/rotation_tile.sh" "$T/log"; }
is() { [ "$(cat "$T/set/$1")" = "$2" ] || fail "$3: user $1 has $(cat "$T/set/$1")"; }

[ -f "$ROOT/usb/rotation_tile.sh" ] || fail "usb/rotation_tile.sh missing"
new 10 als
echo "wifi,bt,rotation,$SHARE,dark" > "$T/set/0"; echo "rotation,wifi" > "$T/set/10"; go
is 0 "wifi,bt,$SHARE,dark" "tile in the middle"; is 10 wifi "tile first"
echo "wifi,rotation" > "$T/set/10"; go
is 10 "wifi,rotation" "a tile the user added back was removed"

new 10; echo "wifi,custom(com.x/.rotation),rotation" > "$T/set/0"; go
is 0 "wifi,custom(com.x/.rotation)" "tile last, another app's tile kept"
# user 10 had no saved list yet (first start, before SystemUI wrote it): tried again on the next start
echo "wifi,rotation" > "$T/set/10"; go; is 10 wifi "list that appeared later"

new 10; echo rotation > "$T/set/0"; go; is 0 rotation "the only tile (an empty list means Google's default)"

for c in "31 als" "10 accel_3d" "10 cros-ec-accel" "10 bmc150_accel"; do
  new $c; echo "wifi,rotation" > "$T/set/0"; go; is 0 "wifi,rotation" "chassis/sensor $c"
done
[ ! -e "$T/bad" ] || fail "$(cat "$T/bad")"

sed -n '/^service dessert_rotation_tile /,/^$/p' "$ROOT/usb/hook.sh" > "$T/rc"
grep -q "ROTATION_TILE' = 1 .*rotation_tile\.sh /postinstall/dessert/logs/boot-\$N/rotation-tile\.txt" "$T/rc" || fail "hook.sh has no dessert_rotation_tile service"
grep -qx '    seclabel u:r:shell:s0' "$T/rc" || fail "service without a seclabel"
grep -qx '    start dessert_rotation_tile' "$ROOT/usb/hook.sh" || fail "the service is never started"
for f in tools/build_windows.py tools/deploy_stick.sh tools/install_dualboot.sh tools/make_dessert86_image.sh usb/install.sh; do
  grep -q 'rotation_tile\.sh' "$ROOT/$f" || fail "$f does not copy rotation_tile.sh"
done
grep -q '^#ROTATION_TILE=1' "$ROOT/usb/dessert.cfg" || fail "ROTATION_TILE is not in dessert.cfg"
echo ROTATION_TILE_TEST_PASS
