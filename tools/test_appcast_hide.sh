#!/bin/sh
# usb/optimize.sh dessert_appcast (App Cast UI entries: HIDE_APPCAST, DISABLE_PHONEHUB)
# with stub getprop/pm/am. Prints APPCAST_HIDE_TEST_PASS.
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
case "$1" in
  ro.dessert.hide_appcast) cat "$STUB/hide_appcast" 2>/dev/null ;;
  ro.dessert.disable_phonehub) cat "$STUB/disable_phonehub" 2>/dev/null ;;
esac
S
cat > "$T/bin/pm" <<'S'
#!/bin/sh
echo "pm $*" >> "$STUB/calls"
S
cat > "$T/bin/am" <<'S'
#!/bin/sh
echo "am $*" >> "$STUB/calls"
S
chmod +x "$T/bin/"*

run() {
  : > "$T/calls"
  STUB=$T PATH=$T/bin:$PATH APPCAST_MARKS="$T/marks" sh "$ROOT/usb/optimize.sh" appcast
}

# 1. Default
rm -f "$T/hide_appcast" "$T/disable_phonehub"
run
check "default: hides all 3 App Cast activities for user 10" "grep -qx 'pm disable --user 10 com.google.ambient.streaming/.multidevicesync.appcast.receiver.launcher.RemoteAppsLauncherActivity' '$T/calls' && grep -qx 'pm disable --user 10 com.google.ambient.streaming/.multidevicesync.appcast.receiver.launcher.AppCastTrampolineActivity' '$T/calls' && grep -qx 'pm disable --user 10 com.google.ambient.streaming/.multidevicesync.appcast.receiver.RemoteAppListActivity' '$T/calls'"
check "default: keeps com.google.ambient.streaming package enabled" "! grep -q 'pm disable-user.*com.google.ambient.streaming' '$T/calls'"

check "the ASUS apps are left to hook.sh (ASUS_APPS)" "! grep -q 'com.asus' '$T/calls'"

# 2. HIDE_APPCAST=0 keeps App Cast UI entries
echo 0 > "$T/hide_appcast"
run
check "HIDE_APPCAST=0: does not disable App Cast activities" "! grep -q 'disable.*com.google.ambient.streaming' '$T/calls'"
check "HIDE_APPCAST=0 after a hidden boot: enables the 3 activities again" "[ \$(grep -c '^pm enable --user 10 com.google.ambient.streaming/' '$T/calls') = 3 ]"
run
check "HIDE_APPCAST=0, next boot: nothing left to undo" "! grep -q 'com.google.ambient.streaming' '$T/calls'"

# 3. DISABLE_PHONEHUB=1 disables com.google.ambient.streaming completely
rm -f "$T/hide_appcast"
echo 1 > "$T/disable_phonehub"
run
check "DISABLE_PHONEHUB=1: force-stops and disables com.google.ambient.streaming for user 0 and 10" "grep -qx 'am force-stop com.google.ambient.streaming' '$T/calls' && grep -qx 'pm disable-user --user 0 com.google.ambient.streaming' '$T/calls' && grep -qx 'pm disable-user --user 10 com.google.ambient.streaming' '$T/calls'"
check "DISABLE_PHONEHUB=1: skips individual component disable" "! grep -q '^pm disable --user 10 ' '$T/calls'"
rm -f "$T/disable_phonehub"
run
check "DISABLE_PHONEHUB back to 0: enables the package for user 0 and 10" "grep -qx 'pm enable --user 0 com.google.ambient.streaming' '$T/calls' && grep -qx 'pm enable --user 10 com.google.ambient.streaming' '$T/calls'"
run
check "DISABLE_PHONEHUB=0, next boot: the package is left alone" "! grep -Eq '^pm (enable|disable-user) .*com.google.ambient.streaming\$' '$T/calls'"

# 4. Static wiring checks
check "optimize.sh invokes dessert_appcast at boot" "grep -qx 'dessert_appcast' '$ROOT/usb/optimize.sh'"
check "hook.sh passes ro.dessert.hide_appcast=0 and ro.dessert.disable_phonehub=1" "grep -q 'ro.dessert.hide_appcast=0' '$ROOT/usb/hook.sh' && grep -q 'ro.dessert.disable_phonehub=1' '$ROOT/usb/hook.sh'"
check "dessert.cfg documents HIDE_APPCAST=1 and DISABLE_PHONEHUB=0" "grep -q '^#HIDE_APPCAST=1' '$ROOT/usb/dessert.cfg' && grep -q '^#DISABLE_PHONEHUB=0' '$ROOT/usb/dessert.cfg'"

[ "$FAILS" = 0 ] && { echo APPCAST_HIDE_TEST_PASS; exit 0; }
echo "$FAILS FAILED"; exit 1
