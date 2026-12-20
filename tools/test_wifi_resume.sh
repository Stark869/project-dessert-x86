#!/bin/sh
# usb/wifi_resume.sh with a fake iw and sysfs: after a real suspend the Wi-Fi link is renewed once, when the screen is on, and
# power saving is switched off again. No suspend, no link, or a Wi-Fi driver without the problem: nothing is disconnected.
#   tools/test_wifi_resume.sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail() { echo "test_wifi_resume: FAIL: $*" >&2; [ ! -f "$T/log" ] || cat "$T/log" >&2; exit 1; }
mkdir -p "$T/bin" "$T/sys/power/suspend_stats" "$T/sys/class/backlight/intel_backlight"
# iw: $T/link = connected, $T/ps = on|off; disconnect and set are recorded. A disconnect drops the link.
cat > "$T/bin/iw" <<'IW'
#!/bin/sh
case "$*" in
  "dev wlan0 link") if [ -e "$T/link" ]; then echo "Connected to 00:11:22:33:44:55 (on wlan0)"; else echo "Not connected."; fi ;;
  "dev wlan0 disconnect") echo disconnect >> "$T/calls"; rm -f "$T/link" ;;
  "dev wlan0 get power_save") echo "Power save: $(cat "$T/ps")" ;;
  "dev wlan0 set power_save off") echo ps-off >> "$T/calls"; echo off > "$T/ps" ;;
  *) echo "unexpected: $*" >> "$T/calls" ;;
esac
IW
# Each "sleep 10" (one round of the loop) first runs the next line of $T/script: what happens to the laptop meanwhile.
cat > "$T/bin/sleep" <<'SLEEP'
#!/bin/sh
[ "$1" = 10 ] || exit 0
l=$(head -1 "$T/script"); sed -i 1d "$T/script"
[ -z "$l" ] || eval "$l"
SLEEP
chmod +x "$T/bin/iw" "$T/bin/sleep"
export T PATH="$T/bin:$PATH"
SUCC=$T/sys/power/suspend_stats/success; BL=$T/sys/class/backlight/intel_backlight/brightness
run() { # SCRIPT [WIFI_RESUME] [MODULE]: four rounds
  echo 3 > "$SUCC"; echo 400 > "$BL"; echo on > "$T/ps"; : > "$T/link"; : > "$T/calls"; rm -f "$T/log"
  printf '%s\n' "$1" > "$T/script"; echo "${3:-iwlmld} 500000 0 - Live 0x0" > "$T/modules"
  DESSERT_IW=iw DESSERT_SYSFS_ROOT="$T/sys" DESSERT_PROC_MODULES="$T/modules" DESSERT_WIFI_ROUNDS=4 \
    sh "$ROOT/usb/wifi_resume.sh" "$T/log" "${2:-auto}"
}
n() { grep -c "^$1\$" "$T/calls" || true; }

[ -f "$ROOT/usb/wifi_resume.sh" ] || fail "usb/wifi_resume.sh missing"
run ''
[ "$(n disconnect)" = 0 ] || fail "disconnected without a suspend"
[ "$(cat "$T/ps")" = off ] || fail "power saving not switched off while awake"
[ "$(n ps-off)" = 1 ] || fail "power saving set again although it was off"

run "echo 4 > $SUCC"
[ "$(n disconnect)" = 1 ] || fail "one suspend: $(n disconnect) reconnects instead of 1"
grep -q 'suspend 4' "$T/log" || fail "the reconnect is not logged"

run "echo 4 > $SUCC; rm -f $T/link"
[ "$(n disconnect)" = 0 ] || fail "disconnected although Wi-Fi was not connected"

run "echo 4 > $SUCC; echo 0 > $BL
echo 5 > $SUCC"
[ "$(n disconnect)" = 0 ] || fail "disconnected while the screen was off"
run "echo 4 > $SUCC; echo 0 > $BL
echo 5 > $SUCC
echo 400 > $BL"
[ "$(n disconnect)" = 1 ] || fail "two suspends with the screen off: $(n disconnect) reconnects instead of 1 when it came on"

run "echo 4 > $SUCC
echo on > $T/ps"
[ "$(cat "$T/ps")" = off ] || fail "power saving that came back after the resume was left on"
! grep -q unexpected "$T/calls" || fail "unexpected iw call: $(cat "$T/calls")"

# Which laptops: WIFI_RESUME=auto (iwlmld, Intel Wi-Fi 7) | 1 (any driver) | 0 (never)
run "echo 4 > $SUCC" auto iwlmvm; [ ! -s "$T/calls" ] || fail "active by default with iwlmvm"
run "echo 4 > $SUCC" 1 iwlmvm; [ "$(n disconnect)" = 1 ] || fail "WIFI_RESUME=1 ignored"
run "echo 4 > $SUCC" 0; [ ! -s "$T/calls" ] || fail "WIFI_RESUME=0 ignored"

# Wiring: the service (init refuses one without a seclabel), its start, and every list of files that go on a stick
sed -n '/^service dessert_wifi_resume /,/^$/p' "$ROOT/usb/hook.sh" > "$T/rc"
grep -q 'wifi_resume\.sh /postinstall/dessert/logs/boot-\$N/wifi-resume\.txt ' "$T/rc" || fail "hook.sh has no dessert_wifi_resume service"
grep -qx '    seclabel u:r:shell:s0' "$T/rc" || fail "service without a seclabel"
grep -qx '    start dessert_wifi_resume' "$ROOT/usb/hook.sh" || fail "the service is never started"
for f in tools/build_windows.py tools/deploy_stick.sh tools/install_dualboot.sh tools/make_dessert86_image.sh usb/install.sh; do
  grep -q 'wifi_resume\.sh' "$ROOT/$f" || fail "$f does not copy wifi_resume.sh"
done
grep -q '^#WIFI_RESUME=' "$ROOT/usb/dessert.cfg" || fail "WIFI_RESUME is not in dessert.cfg"
echo WIFI_RESUME_TEST_PASS
