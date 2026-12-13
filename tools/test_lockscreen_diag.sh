#!/bin/sh
# Host test for usb/lockscreen_diag.sh: stub am, pm, settings, dumpsys and logcat on PATH.
#   tools/test_lockscreen_diag.sh
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail() { echo "test_lockscreen_diag: FAIL: $*" >&2; [ -f "$T/out" ] && cat "$T/out" >&2; exit 1; }
mkdir -p "$T/bin"

# settings: user 10's value changes after the second poll (the person picks a clock); user 0 stays unset.
echo 0 > "$T/polls"
cat > "$T/bin/settings" <<EOF
#!/bin/sh
# settings get --user U secure KEY
[ "\$1 \$2 \$4 \$5" = "get --user secure lock_screen_custom_clock_face" ] || { echo "bad settings call: \$*" >&2; exit 1; }
if [ "\$3" = 10 ]; then
  n=\$(cat "$T/polls"); echo \$((n + 1)) > "$T/polls"
  if [ "\$n" -ge 2 ]; then echo '{"clockId":"METRO","_applied_timestamp":1}'; else echo null; fi
else
  echo null
fi
EOF
cat > "$T/bin/am" <<'EOF'
#!/bin/sh
[ "$1" = get-current-user ] && echo 10
EOF
cat > "$T/bin/pm" <<'EOF'
#!/bin/sh
case "$*" in
  "list users") printf 'Users:\n\tUserInfo{0:System:c13} running\n\tUserInfo{10:Owner:c13} running\n';;
  "list packages --user 0 com.android.systemui.clocks") echo package:com.android.systemui.clocks.metro;;
  "list packages --user 10 com.android.systemui.clocks") printf 'package:com.android.systemui.clocks.metro\npackage:com.android.systemui.clocks.growth\n';;
  "list packages -d --user 0 com.android.systemui.clocks") :;;
  "list packages -d --user 10 com.android.systemui.clocks") :;;
  *) echo "bad pm call: $*" >&2; exit 1;;
esac
EOF
cat > "$T/bin/dumpsys" <<'EOF'
#!/bin/sh
[ "$*" = "activity service com.android.systemui" ] || { echo "bad dumpsys call: $*" >&2; exit 1; }
printf 'SERVICE com.android.systemui/.SystemUIService\n  ClockRegistry: currentClockId=DEFAULT\n  unrelated line\n'
EOF
cat > "$T/bin/logcat" <<'EOF'
#!/bin/sh
printf '12-12 10:00:00.000 I/ClockRegistry( 900): Clock Id conflict on load: METRO\n12-12 10:00:00.001 I/Other( 900): noise\n'
EOF
chmod +x "$T/bin/"*

PATH=$T/bin:$PATH DESSERT_LS_POLL=0 DESSERT_LS_LOOPS=4 DESSERT_LS_SETTLE=0 sh "$ROOT/usb/lockscreen_diag.sh" "$T/out"

grep -q 'snapshot (start)' "$T/out" || fail "no start snapshot"
grep -q 'current user: 10' "$T/out" || fail "current user not logged"
grep -q 'UserInfo{10:Owner' "$T/out" || fail "user list not logged"
grep -q 'user 0 clock setting: null' "$T/out" || fail "user 0 value not logged"
grep -q 'user 10 clock setting: null' "$T/out" || fail "user 10 start value not logged"
grep -q 'user 0 clock plugins: com.android.systemui.clocks.metro$' "$T/out" || fail "user 0 plugins not logged"
grep -q 'user 10 clock plugins: com.android.systemui.clocks.metro com.android.systemui.clocks.growth$' "$T/out" || fail "user 10 plugins not logged"
grep -q 'ClockRegistry: currentClockId=DEFAULT' "$T/out" || fail "SystemUI clock lines not logged"
grep -q 'unrelated line' "$T/out" && fail "unfiltered dumpsys line logged"
grep -q 'Clock Id conflict on load: METRO' "$T/out" || fail "logcat clock line not logged"
grep -q 'noise' "$T/out" && fail "unfiltered logcat line logged"
grep -q 'user 10 clock setting changed: null -> {"clockId":"METRO"' "$T/out" || fail "change not logged"
[ "$(grep -c 'snapshot (' "$T/out")" = 2 ] || fail "expected 2 snapshots (start + one change)"
grep -q 'snapshot (after user 10 change)' "$T/out" || fail "no snapshot after the change"
grep -q 'stopped after 4 polls' "$T/out" || fail "no stop line"

# wiring
grep -q 'service dessert_lockscreen_diag /system/bin/sh /postinstall/dessert/lockscreen_diag.sh /postinstall/dessert/logs/boot-$N/lockscreen.txt' "$ROOT/usb/hook.sh" || fail "hook service"
grep -q '^\$DESSERT_LOCKSCREEN_DIAG_START$' "$ROOT/usb/hook.sh" || fail "hook start line"
grep -q 'LOCKSCREEN_DIAG:-1}" != 0 ]' "$ROOT/usb/hook.sh" || fail "LOCKSCREEN_DIAG switch (default on)"
sed -n '/^service dessert_lockscreen_diag/,/^$/p' "$ROOT/usb/hook.sh" | grep -q 'seclabel u:r:shell:s0' || fail "seclabel"
for f in usb/install.sh tools/deploy_stick.sh tools/make_dessert86_image.sh tools/install_dualboot.sh; do
  grep -q 'lockscreen_diag.sh' "$ROOT/$f" || fail "lockscreen_diag.sh missing from $f"
done
sh -n "$ROOT/usb/lockscreen_diag.sh"
# Android's /system/bin/sh is mksh: a "|" inside a ${var%pattern} is alternation there (boot 28)
! grep -nE '\$\{[A-Za-z_][A-Za-z0-9_]*(%%?|##?)[^}]*\|' "$ROOT/usb/lockscreen_diag.sh" || fail "a | inside a \${...} pattern (mksh alternation)"
echo LOCKSCREEN_DIAG_TEST_PASS
