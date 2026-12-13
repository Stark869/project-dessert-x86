#!/bin/sh
# Host test for usb/smartspace_rebind.sh: stub am, logcat, ps and kill on PATH. Prints SMARTSPACE_REBIND_TEST_PASS.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail() { echo "test_smartspace_rebind: FAIL: $*" >&2; [ -f "$T/out" ] && cat "$T/out" >&2; exit 1; }
mkdir -p "$T/bin"
cat > "$T/bin/am" <<'S'
#!/bin/sh
n=$(cat "$STUB/am.n" 2>/dev/null || echo 0); n=$((n + 1)); echo $n > "$STUB/am.n"
[ "$n" -ge "${AM_SWITCH_AT:-2}" ] && echo "${AM_USER:-10}" || echo 0
S
cat > "$T/bin/logcat" <<'S'
#!/bin/sh
echo "12-12 18:57:59.583  4114  4171 I ActivityManager: Start proc 7879:com.google.android.as/u10p122 for bound-service"
echo "12-12 18:57:55.144  5824  6000 I AiAiEcho: #postPredictionTargets: Sending updates to UISurface lockscreen with targets# 0 (types=[])"
S
cat > "$T/bin/ps" <<'S'
#!/bin/sh
echo "  PID USER     NAME"
echo " 7343 u10_a192 com.android.systemui"
echo " 4696 u0_a192  com.android.systemui"
echo " 5824 u0_a122  com.google.android.as"
S
cat > "$T/bin/kill" <<'S'
#!/bin/sh
echo "$*" >> "$STUB/killed"
S
chmod +x "$T/bin/"*
run() { rm -f "$T/out" "$T/killed" "$T/am.n"; STUB=$T PATH=$T/bin:$PATH DESSERT_SS_POLL=0 DESSERT_SS_LOOPS=5 DESSERT_SS_SETTLE=0 DESSERT_SS_KILL=$T/bin/kill "$@" sh "$ROOT/usb/smartspace_rebind.sh" "$T/out"; }
# The person's user becomes current: user 0's SystemUI (4696) alone is restarted, once.
run env
[ "$(cat "$T/killed" 2>/dev/null)" = 4696 ] || fail "killed '$(cat "$T/killed" 2>/dev/null)', want 4696 only"
grep -q 'current user 10' "$T/out" || fail "no current user line"
grep -q 'restarted user-0 SystemUI (pid 4696)' "$T/out" || fail "no restart line"
grep -q 'targets# 0' "$T/out" || fail "no before/after evidence"
# The current user stays 0 (no person signed in yet): nothing is killed.
run env AM_SWITCH_AT=999
[ ! -f "$T/killed" ] || fail "killed with user 0 current"
grep -q 'current user stays 0' "$T/out" || fail "no 'stays 0' line"
# Wiring: the hook service, its switch (default on), and the copy lists.
H=$ROOT/usb/hook.sh
grep -q 'service dessert_smartspace_rebind /system/bin/sh /postinstall/dessert/smartspace_rebind.sh /postinstall/dessert/logs/boot-$N/smartspace.txt' "$H" || fail "hook service"
sed -n '/^service dessert_smartspace_rebind/,/^$/p' "$H" | grep -q 'seclabel u:r:shell:s0' || fail "seclabel"
grep -q '^\$DESSERT_SMARTSPACE_REBIND_START$' "$H" || fail "hook start line"
grep -q 'SMARTSPACE_REBIND:-1}" != 0 ]' "$H" || fail "SMARTSPACE_REBIND switch (default on)"
for f in usb/install.sh tools/deploy_stick.sh tools/make_dessert86_image.sh tools/install_dualboot.sh; do
  grep -q 'smartspace_rebind.sh' "$ROOT/$f" || fail "smartspace_rebind.sh missing from $f"
done
sh -n "$ROOT/usb/smartspace_rebind.sh" || fail "syntax"
echo SMARTSPACE_REBIND_TEST_PASS
