#!/bin/sh
# usb/display_refresh.sh with fake dumpsys/cmd/settings: 120 Hz panel -> peak_refresh_rate set once per user, a user's
# own value kept, 60 Hz panel untouched, marker stops later runs.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"
cat > "$T/bin/dumpsys" <<'X'
#!/bin/sh
echo '  DisplayDeviceInfo{"HDMI": uniqueId="x", 1920 x 1080, modeId 1, supportedModes [{id=1, width=1920, height=1080, fps=144.0}], flags FLAG_ALLOWED_TO_BE_DEFAULT_DISPLAY, touch EXTERNAL, type EXTERNAL}'
if [ "${OLDFMT:-}" ]; then
echo "  DisplayDeviceInfo{\"Built-in Screen\": uniqueId=\"local:1\", 2880 x 1800, modeId 1, supportedModes [{id=1, width=2880, height=1800, fps=60.000004}$EXTRA], flags FLAG_DEFAULT_DISPLAY, FLAG_ROTATES_WITH_CONTENT}"
else
# Android 16 (Googlebook, 7320 boot 2026-12-18): no FLAG_DEFAULT_DISPLAY, the built-in screen is `type INTERNAL`.
echo "  DisplayDeviceInfo{\"Built-in Screen\": uniqueId=\"local:1\", 2880 x 1800, modeId 1, supportedRefreshRates [60.000004], supportedModes [{id=1, width=2880, height=1800, fps=60.000004, vsync=60.000004, alternativeRefreshRates=[]}$EXTRA], flags FLAG_ALLOWED_TO_BE_DEFAULT_DISPLAY, FLAG_ROTATES_WITH_CONTENT, touch INTERNAL, rotation 0, type INTERNAL, address StablePhysical{id=1, port=0}}"
fi
X
cat > "$T/bin/cmd" <<'X'
#!/bin/sh
printf 'Users:\n\tUserInfo{0:Owner:c13} running\n\tUserInfo{10:Me:c13} running\n'
X
cat > "$T/bin/settings" <<'X'
#!/bin/sh
u=$2; op=$3; key=$5
case $op in get) cat "$SET/$u.$key" 2>/dev/null || echo null ;; put) echo "$6" > "$SET/$u.$key" ;; esac
X
cat > "$T/bin/sleep" <<'X'
#!/bin/sh
exit 0
X
chmod +x "$T/bin/"*
export PATH="$T/bin:$PATH" SET="$T/set" DESSERT_REFRESH_MARK="$T/mark"
fail() { echo "FAIL: $*"; cat "$T/log"; exit 1; }
mkdir -p "$T/set"; echo 90.0 > "$T/set/10.peak_refresh_rate"
EXTRA=', {id=2, width=2880, height=1800, fps=120.00001}' sh "$ROOT/usb/display_refresh.sh" "$T/log"
[ "$(cat "$T/set/0.peak_refresh_rate")" = 120.0 ] || fail "user 0 not set to 120"
[ "$(cat "$T/set/10.peak_refresh_rate")" = 90.0 ] || fail "user 10's own value overwritten"
grep -q 'highest mode 120 Hz' "$T/log" || fail "HDMI 144 Hz or wrong display used"
echo 60.0 > "$T/set/0.peak_refresh_rate"
EXTRA=', {id=2, fps=120.0}' sh "$ROOT/usb/display_refresh.sh" "$T/log"
[ "$(cat "$T/set/0.peak_refresh_rate")" = 60.0 ] || fail "second run changed the user's Settings choice"
rm -rf "$T/set" "$T/mark"; mkdir -p "$T/set"
EXTRA= sh "$ROOT/usb/display_refresh.sh" "$T/log"
[ ! -e "$T/set/0.peak_refresh_rate" ] || fail "60 Hz panel got a peak rate"
grep -q '60 Hz class panel' "$T/log" || fail "60 Hz not logged"
rm -rf "$T/set" "$T/mark"; mkdir -p "$T/set"
OLDFMT=1 EXTRA=', {id=2, width=2880, height=1800, fps=120.00001}' sh "$ROOT/usb/display_refresh.sh" "$T/log"
[ "$(cat "$T/set/0.peak_refresh_rate")" = 120.0 ] || fail "older dumpsys format (FLAG_DEFAULT_DISPLAY) not read"
sh -n "$ROOT/usb/display_refresh.sh"
grep -q 'start dessert_refresh' "$ROOT/usb/hook.sh" || fail "hook does not start dessert_refresh"
echo DISPLAY_REFRESH_TEST_PASS
