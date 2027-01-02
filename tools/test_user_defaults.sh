#!/bin/sh
# usb/user_defaults.sh with stub settings and pm: each desktop user gets notification sounds when nothing is set and the Batteries widget's
# permission once; what somebody chose stays. Prints USER_DEFAULTS_TEST_PASS.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd); T=$(mktemp -d); trap 'rm -rf "$T"' EXIT INT TERM; export T
fail() { echo "test_user_defaults: FAIL: $*" >&2; cat "$T/calls" "$T/log" >&2; exit 1; }
mkdir "$T/bin" "$T/set"
cat > "$T/bin/settings" <<'S'
#!/bin/sh
case $3 in
  get) cat "$T/set/$2-$5" 2>/dev/null || echo null ;;
  put) echo "$6" > "$T/set/$2-$5"; echo "put $2 $4 $5 $6" >> "$T/calls" ;;
esac
S
cat > "$T/bin/pm" <<'S'
#!/bin/sh
case $1 in
  list) [ -s "$T/late" ] && { sed -i 1d "$T/late"; exit 1; }; printf 'Users:\n\tUserInfo{0:System User:811} running\n\tUserInfo{10:User:412} running\n\tUserInfo{11:Ana: B:412}\n' ;;
  grant) [ ! -e "$T/nogrant" ] || exit 1; echo "grant $3 $4 $5" >> "$T/calls" ;;
esac
S
chmod +x "$T/bin/"*
run() { : > "$T/calls"; PATH=$T/bin:$PATH DESSERT_DEFAULTS_WAIT=0 ${SH:-sh} "$ROOT/usb/user_defaults.sh" "$T/state" "$T/log"; }
P='com.google.android.settings.intelligence android.permission.BLUETOOTH_CONNECT'
echo 0 > "$T/set/11-notification_sound_enabled"; echo x > "$T/late"; : > "$T/nogrant"; run
[ "$(cat "$T/calls")" = 'put 10 system notification_sound_enabled 1' ] || fail "sound: only for the user without the setting"
[ ! -s "$T/state" ] || fail "a permission that was not given must be tried again"
rm "$T/nogrant"; run
[ "$(cat "$T/calls")" = "grant 10 $P
grant 11 $P" ] || fail "permission for both, sound not again"
echo 0 > "$T/set/10-notification_sound_enabled"; run
[ ! -s "$T/calls" ] || fail "a third start changes nothing, and sounds switched off stay off"
H=$ROOT/usb/hook.sh
sed -n '/^service dessert_user_defaults/,/^$/p' "$H" | grep -q 'seclabel u:r:shell:s0' || fail "no seclabel"
grep -q '^\$DESSERT_USER_DEFAULTS_START$' "$H" || fail "not started"
echo USER_DEFAULTS_TEST_PASS
