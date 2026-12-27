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
# Lock-screen state: one letter per call from $KG (U unlocked, F locked + screen off, O locked + screen on); the last repeats.
case "$*" in *TouchInteractionService*)
  # $TIS: "destroy" = the launcher (9015) tore its TIS down and recreated it (boot 7 of 2026-12-16); "other" = only another pid did
  case "${TIS:-none}" in
    destroy) echo "12-16 08:45:23.466  9015  9015 D TouchInteractionService: onCreate: user=10 instance=41339422"
             echo "12-16 08:45:42.785  9015  9015 D TouchInteractionService: onDestroy: user=10 instance=41339422"
             echo "12-16 08:45:42.937  9015  9015 D TouchInteractionService: onCreate: user=10 instance=163233848" ;;
    other) echo "12-16 08:30:00.000  7001  7001 D TouchInteractionService: onDestroy: user=10 instance=1" ;;
  esac
  exit 0 ;;
esac
case "$*" in *wm_set_keyguard_shown*)
  n=$(cat "$STUB/kg.n" 2>/dev/null || echo 0); n=$((n + 1)); echo $n > "$STUB/kg.n"
  c=$(printf '%s' "${KG:-F}" | cut -c"$n"); [ -n "$c" ] || c=$(printf '%s' "${KG:-F}" | rev | cut -c1)
  echo "$c" >> "$STUB/kg.seen"
  case "$c" in
    U) echo "12-16 08:45:31.092  5439  6108 I wm_set_keyguard_shown: [0,1,0,1,0,keyguardGoingAway]"
       echo "12-16 08:45:31.532  5439  5664 I wm_set_keyguard_shown: [0,0,0,1,0,setKeyguardShown]"
       echo "12-16 08:45:14.304  5439  5564 I screen_toggled: 1" ;;
    F) echo "12-16 08:50:00.000  5439  5564 I screen_toggled: 0"
       echo "12-16 08:50:00.100  5439  5550 I wm_set_keyguard_shown: [0,1,0,0,0,setKeyguardShown]" ;;
    O) echo "12-16 08:50:00.000  5439  5564 I screen_toggled: 1"
       echo "12-16 08:50:00.100  5439  5550 I wm_set_keyguard_shown: [0,1,0,0,0,setKeyguardShown]" ;;
  esac
  exit 0 ;;
esac
echo "12-12 18:57:59.583  4114  4171 I ActivityManager: Start proc 7879:com.google.android.as/u10p122 for bound-service"
echo "12-12 18:57:55.144  5824  6000 I AiAiEcho: #postPredictionTargets: Sending updates to UISurface lockscreen with targets# 0 (types=[])"
S
cat > "$T/bin/ps" <<'S'
#!/bin/sh
echo "  PID USER     NAME"
echo " 7343 u10_a192 com.android.systemui"
echo " 4696 u0_a192  com.android.systemui"
echo " 5824 u0_a122  com.google.android.as"
echo " 9015 u10_a188 com.google.android.apps.nexuslauncher"
S
cat > "$T/bin/kill" <<'S'
#!/bin/sh
echo "$*" >> "$STUB/killed"
S
chmod +x "$T/bin/"*
run() { rm -f "$T/out" "$T/killed" "$T/am.n" "$T/kg.n" "$T/kg.seen"; STUB=$T PATH=$T/bin:$PATH DESSERT_SS_POLL=0 DESSERT_SS_LOOPS=5 DESSERT_SS_SETTLE=0 \
  DESSERT_SS_LOCK_POLL=0 DESSERT_SS_LOCKED_WAIT=0 DESSERT_SS_KILL=$T/bin/kill "$@" sh "$ROOT/usb/smartspace_rebind.sh" "$T/out"; }
seen() { tr -d '\n' < "$T/kg.seen" 2>/dev/null; }
# The person's user becomes current: user 0's SystemUI (4696) alone is restarted, once.
run env
[ "$(cat "$T/killed" 2>/dev/null)" = 4696 ] || fail "killed '$(cat "$T/killed" 2>/dev/null)', want 4696 only"
grep -q 'current user 10' "$T/out" || fail "no current user line"
grep -q 'restarted user-0 SystemUI (pid 4696)' "$T/out" || fail "no restart line"
grep -q 'targets# 0' "$T/out" || fail "no before/after evidence"
# Boot 7 of update 99: the person had unlocked 11 s before the restart and the lock screen came back. Now: unlocked ->
# no restart; it waits, and restarts once the screen is off and locked (the events from that boot's logcat).
run env KG=UUUUF
[ "$(cat "$T/killed" 2>/dev/null)" = 4696 ] || fail "UUUUF: killed '$(cat "$T/killed" 2>/dev/null)'"
[ "$(seen)" = UUUUFF ] || fail "UUUUF: restarted before the lock (states read: $(seen))"
grep -q 'lock screen: unlocked (showing=0 goingAway=1 screen=1); waiting' "$T/out" && grep -q 'locked (screen off): restarting' "$T/out" || fail "UUUUF log"
# Never locked again this boot: never restarted (the wait has no limit; cut it here).
rm -f "$T/killed"; STUB=$T PATH=$T/bin:$PATH KG=U DESSERT_SS_POLL=0 DESSERT_SS_LOOPS=5 DESSERT_SS_SETTLE=0 DESSERT_SS_LOCK_POLL=0 \
  DESSERT_SS_KILL=$T/bin/kill timeout 3 sh "$ROOT/usb/smartspace_rebind.sh" "$T/out"
[ ! -f "$T/killed" ] || fail "restarted SystemUI while unlocked"
# Locked with the screen on: only after LOCKED_WAIT seconds of it (3 polls of 1 here), not at once.
run env KG=UOOOOOOOO DESSERT_SS_LOCK_POLL=1 DESSERT_SS_LOCKED_WAIT=3
[ "$(cat "$T/killed" 2>/dev/null)" = 4696 ] || fail "screen on: not restarted"
case "$(seen)" in UOOOO*) ;; *) fail "screen on: restarted too early ($(seen))" ;; esac
grep -q 'locked (screen on): restarting' "$T/out" || fail "screen-on log"
# An unlock between the last poll and the restart: no restart then; it waits again and restarts at the next lock.
run env KG=UFUUF
[ "$(seen)" = UFUUFF ] && [ "$(cat "$T/killed")" = 4696 ] || fail "race: states $(seen), killed $(cat "$T/killed" 2>/dev/null)"
grep -q 'unlocked just before the restart' "$T/out" || fail "race log"
# Win key: the launcher's TIS was destroyed and recreated in the same process -> the launcher (9015) is restarted after SystemUI.
run env TIS=destroy
[ "$(tr '\n' ' ' < "$T/killed")" = "4696 9015 " ] || fail "TIS destroy: killed '$(tr '\n' ' ' < "$T/killed" 2>/dev/null)', want 4696 then 9015"
grep -q 'restarted the launcher (pid 9015)' "$T/out" || fail "no launcher restart line"
# Only another (old) pid's TIS was destroyed, or none: the launcher stays.
run env TIS=other
[ "$(cat "$T/killed")" = 4696 ] || fail "TIS other pid: killed '$(tr '\n' ' ' < "$T/killed")'"
grep -q 'launcher (pid 9015) kept its TouchInteractionService' "$T/out" || fail "no 'kept' line"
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
