#!/bin/sh
# usb/optimize.sh dessert_battery_apps (battery state of Chrome and the Google app, BATTERY_OPTIMIZE_GOOGLE) with stub
# getprop/cmd/dumpsys. Prints BATTERY_APPS_TEST_PASS.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
FAILS=0
ok() { echo "ok - $1"; }
bad() { echo "FAIL: $1"; FAILS=$((FAILS + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
mkdir -p "$T/bin"
cat > "$T/bin/getprop" <<'S'
#!/bin/sh
[ "$1" = ro.dessert.battery_optimize_google ] && cat "$STUB/opt" 2>/dev/null
S
cat > "$T/bin/cmd" <<'S'
#!/bin/sh
echo "RUN_ANY_IN_BACKGROUND: allow"
S
cat > "$T/bin/dumpsys" <<'S'
#!/bin/sh
echo "dumpsys $*" >> "$STUB/calls"
S
chmod +x "$T/bin/"*
printf 'system-excidle,com.android.vending,10071\nuser,com.android.chrome,10120\nsystem,com.google.android.gms,10090\n' > "$T/list"
run() { : > "$T/calls"; : > "$T/kmsg"; STUB=$T PATH=$T/bin:$PATH DEVICEIDLE="cat $T/list" KMSG=$T/kmsg sh "$ROOT/usb/optimize.sh" battery-apps; }
run
check "one kmsg line per app" "[ \$(grep -c '^dessert-battery:' '$T/kmsg') = 2 ]"
check "Chrome: user allowlist and appops logged" "grep -q 'dessert-battery: com.android.chrome allowlist=user appops=\[RUN_ANY_IN_BACKGROUND: allow\]\$' '$T/kmsg'"
check "Google app: not allowlisted" "grep -q 'com.google.android.googlequicksearchbox allowlist=none' '$T/kmsg'"
check "default: nothing changed" "[ ! -s '$T/calls' ]"
echo 1 > "$T/opt"; run
check "BATTERY_OPTIMIZE_GOOGLE=1: Chrome taken off the user allowlist" "grep -qx 'dumpsys deviceidle whitelist -com.android.chrome' '$T/calls' && grep -q 'chrome .*action: removed-user' '$T/kmsg'"
check "BATTERY_OPTIMIZE_GOOGLE=1: an app on no allowlist is left alone" "! grep -q googlequicksearchbox '$T/calls' && grep -q 'nothing-to-do' '$T/kmsg'"
printf 'system,com.google.android.googlequicksearchbox,10130\n' > "$T/list"; run
check "BATTERY_OPTIMIZE_GOOGLE=1: system allowlist entry removed with sys-whitelist" "grep -qx 'dumpsys deviceidle sys-whitelist -com.google.android.googlequicksearchbox' '$T/calls'"
check "Vending and GMS are never touched" "! grep -q -e vending -e gms '$T/calls'"
check "optimize.sh runs it at boot" "grep -qx 'dessert_battery_apps' '$ROOT/usb/optimize.sh'"
check "hook.sh passes BATTERY_OPTIMIZE_GOOGLE as a property" "grep -q 'ro.dessert.battery_optimize_google=1' '$ROOT/usb/hook.sh'"
check "dessert.cfg documents it (off by default)" "grep -q '^#BATTERY_OPTIMIZE_GOOGLE=1' '$ROOT/usb/dessert.cfg'"
[ $FAILS = 0 ] && { echo BATTERY_APPS_TEST_PASS; exit 0; }
echo "$FAILS FAILED"; exit 1
