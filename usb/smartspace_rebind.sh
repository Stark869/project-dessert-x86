#!/system/bin/sh
# Lock-screen weather (Smartspace) for the person's user. Google's image runs SystemUI in headless user 0, and its
# LockscreenSmartspaceController connects once, at SystemUI's start, to the Smartspace service of the user current
# then: user 0, whose Google services have no weather ("UISurface lockscreen with targets# 0", boots 68 and 70; the
# person's user 10 gets "targets# 1 (types=[1])", the weather, which only the wallpaper picker's preview shows).
# Once user 10 is current and its Google services run, restart user 0's SystemUI once: it starts again (persistent)
# and connects for user 10. A restarted SystemUI always opens on the lock screen, so it is restarted only while the
# lock screen is already up: at once when the screen is also off, else once it has stayed locked for LOCKED_WAIT
# seconds (not while someone types their PIN). Never while unlocked: boot 7 of update 99 (2026-12-16) restarted it
# 11 s after the first unlock and the lock screen came back. A secured user's Google services only start after that
# first unlock, so in practice this waits for the next lock (screen timeout, lid, power key). State: the last
# wm_set_keyguard_shown event ([display,showing,aod,goingAway,...]) and screen_toggled in the events log. Same idea as n0white/gbos-x86 222854c. hook.sh's dessert_smartspace_rebind, at
# boot_completed, root, shell domain. SMARTSPACE_REBIND=0 in dessert.cfg = off. Log: logs/boot-N/smartspace.txt.
#   smartspace_rebind.sh LOG
# Tests: tools/test_smartspace_rebind.sh (DESSERT_SS_POLL / DESSERT_SS_LOOPS / DESSERT_SS_SETTLE shorten the waits, DESSERT_SS_KILL a stub).
LOG=${1:-/dev/null}
POLL=${DESSERT_SS_POLL:-2}
LOOPS=${DESSERT_SS_LOOPS:-150}
SETTLE=${DESSERT_SS_SETTLE:-10}
LOCK_POLL=${DESSERT_SS_LOCK_POLL:-15}
LOCKED_WAIT=${DESSERT_SS_LOCKED_WAIT:-60}
KILL=${DESSERT_SS_KILL:-kill}
say() { echo "$(date +%T 2>/dev/null) $*" >> "$LOG"; }

say "smartspace_rebind: start"
# "off" (locked, screen off), "on" (locked, screen on) or "unlocked ..." from the events log.
lock_state() {
  logcat -d -b events -s wm_set_keyguard_shown screen_toggled 2>/dev/null | awk '
    /wm_set_keyguard_shown/ { v = $0; sub(/.*\[/, "", v); split(v, f, ","); kg = f[2]; away = f[4] }
    /screen_toggled/ { sc = $NF }
    END { if (kg == "1" && away == "0") print (sc == "0" ? "off" : "on"); else print "unlocked (showing=" kg " goingAway=" away " screen=" sc ")" }'
}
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
# 3a. Wait for the lock screen (no limit: the weather appears from the first lock on). Read once more right before the
# restart: an unlock in between wins, and the wait starts over.
st=$(lock_state); say "lock screen: $st; waiting for a lock before restarting SystemUI"
on=0
while :; do
  case "$st" in
    off) ready=1 ;;
    on) on=$((on + LOCK_POLL)); [ "$on" -ge "$LOCKED_WAIT" ] && ready=1 || ready=0 ;;
    *) on=0; ready=0 ;;
  esac
  if [ "$ready" = 1 ]; then
    st=$(lock_state)
    case "$st" in off|on) break ;; *) say "unlocked just before the restart ($st): waiting again"; on=0 ;; esac
  fi
  sleep "$LOCK_POLL"; st=$(lock_state)
done
say "locked (screen $st): restarting"
# 3b. User 0's SystemUI only (the lock screen's); user U's own SystemUI is the picker's and stays.
pid=$(ps -A -o PID,USER,NAME 2>/dev/null | awk '$3 == "com.android.systemui" && $2 ~ /^u0_/ { print $1; exit }')
[ -n "$pid" ] || { say "no user-0 SystemUI process: nothing to do"; exit 0; }
$KILL "$pid" 2>/dev/null && say "restarted user-0 SystemUI (pid $pid)" || { say "kill $pid failed"; exit 0; }
# 3c. The launcher. SystemUI's restart makes the person's launcher tear down and recreate its TouchInteractionService inside
# the same process, and Google's AllAppsActionManager then leaves the Win key registered to the destroyed instance: the key
# no longer opens All apps until the launcher restarts (TIS onDestroy/onCreate in the same launcher pid at the second of the
# SystemUI restart, boots 5 and 7 of 2026-12-16; root cause: TangYani2024/Android17-GooglebookOS-WinKey-AllApps-Fix). So once
# SystemUI is back, restart that launcher too if its TIS was destroyed; it comes back at once, behind the lock screen.
sleep "$SETTLE"
lp=$(ps -A -o PID,USER,NAME 2>/dev/null | awk -v u="u${U}_" '$3 == "com.google.android.apps.nexuslauncher" && index($2, u) == 1 { print $1; exit }')
if [ -z "$lp" ]; then
  say "launcher of user $U not running: left alone"
elif logcat -d -v threadtime -s TouchInteractionService 2>/dev/null | awk -v p="$lp" '$3 == p && /onDestroy: user=/ { f = 1 } END { exit !f }'; then
  $KILL "$lp" 2>/dev/null && say "restarted the launcher (pid $lp): its TouchInteractionService was recreated (Win key fix)" || say "kill launcher $lp failed"
else
  say "launcher (pid $lp) kept its TouchInteractionService: left alone"
fi
# 4. Evidence: the new process's Smartspace session and what reached the lock screen.
sleep $((SETTLE * 6))
say "after: SystemUI $(ps -A -o PID,USER,NAME 2>/dev/null | awk '$3 == "com.android.systemui" { printf "%s/%s ", $1, $2 }')"
logcat -d -s AiAiEcho LockscreenSmartspaceController 2>/dev/null \
  | grep -E 'UISurface lockscreen with targets#|smartspace session for lockscreen' | tail -n 8 >> "$LOG"
say done
exit 0
