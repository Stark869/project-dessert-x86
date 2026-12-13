#!/system/bin/sh
# Lock-screen weather (Smartspace) for the person's user. Google's image runs SystemUI in headless user 0, and its
# LockscreenSmartspaceController connects once, at SystemUI's start, to the Smartspace service of the user current
# then: user 0, whose Google services have no weather ("UISurface lockscreen with targets# 0", boots 68 and 70; the
# person's user 10 gets "targets# 1 (types=[1])", the weather, which only the wallpaper picker's preview shows).
# Once user 10 is current and its Google services run, restart user 0's SystemUI once: it starts again (persistent)
# and connects for user 10. Same idea as n0white/project-dessert-x86 222854c. hook.sh's dessert_smartspace_rebind, at
# boot_completed, root, shell domain. SMARTSPACE_REBIND=0 in dessert.cfg = off. Log: logs/boot-N/smartspace.txt.
#   smartspace_rebind.sh LOG
# Tests: tools/test_smartspace_rebind.sh (DESSERT_SS_POLL / DESSERT_SS_LOOPS / DESSERT_SS_SETTLE shorten the waits, DESSERT_SS_KILL a stub).
LOG=${1:-/dev/null}
POLL=${DESSERT_SS_POLL:-2}
LOOPS=${DESSERT_SS_LOOPS:-150}
SETTLE=${DESSERT_SS_SETTLE:-10}
KILL=${DESSERT_SS_KILL:-kill}
say() { echo "$(date +%T 2>/dev/null) $*" >> "$LOG"; }

say "smartspace_rebind: start"
# 1. The person's user becomes current (it is 0 until the switch at boot).
i=0; U=$(am get-current-user 2>/dev/null)
while [ "${U:-0}" = 0 ] && [ "$i" -lt "$LOOPS" ]; do
  sleep "$POLL"; i=$((i + 1)); U=$(am get-current-user 2>/dev/null)
done
[ "${U:-0}" = 0 ] && { say "current user stays 0: nothing to do"; exit 0; }
say "current user $U"
# 2. Its Google services (Android System Intelligence, the Smartspace service) are running.
i=0
while ! logcat -d -b events -b main -b system 2>/dev/null | grep -q "Start proc [0-9]*:com.google.android.as/u$U" && [ "$i" -lt "$LOOPS" ]; do
  sleep "$POLL"; i=$((i + 1))
done
[ "$i" -ge "$LOOPS" ] && say "no com.google.android.as for user $U seen; restarting anyway"
sleep "$SETTLE"
say "before: $(logcat -d -s AiAiEcho 2>/dev/null | grep 'UISurface lockscreen with targets#' | tail -n 3 | tr '\n' '|')"
# 3. User 0's SystemUI only (the lock screen's); user U's own SystemUI is the picker's and stays.
pid=$(ps -A -o PID,USER,NAME 2>/dev/null | awk '$3 == "com.android.systemui" && $2 ~ /^u0_/ { print $1; exit }')
[ -n "$pid" ] || { say "no user-0 SystemUI process: nothing to do"; exit 0; }
$KILL "$pid" 2>/dev/null && say "restarted user-0 SystemUI (pid $pid)" || { say "kill $pid failed"; exit 0; }
# 4. Evidence: the new process's Smartspace session and what reached the lock screen.
sleep $((SETTLE * 6))
say "after: SystemUI $(ps -A -o PID,USER,NAME 2>/dev/null | awk '$3 == "com.android.systemui" { printf "%s/%s ", $1, $2 }')"
logcat -d -s AiAiEcho LockscreenSmartspaceController 2>/dev/null \
  | grep -E 'UISurface lockscreen with targets#|smartspace session for lockscreen' | tail -n 8 >> "$LOG"
say done
exit 0
