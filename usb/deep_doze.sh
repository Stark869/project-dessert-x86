#!/system/bin/sh
# Fewer wake-ups in sleep. Android's deep Doze lets apps wake the computer only in a few short windows, but it never starts on a charger
# and takes minutes on battery. This starts it at once when a person puts the computer to sleep (lid, power key, sleep key; reason 2 in
# power_screen_state), and ends it with the first sign of the screen coming on. Not when the screen only timed out (3): somebody may be
# waiting for a download. Android's windows for mail, updates and the like stay, and alarm clocks ring.
#   deep_doze.sh LOG
# dessert_deep_doze in hook.sh, from boot_completed. A forced Doze does not end by itself, so init starts this again if it dies, and it
# begins with the end of an old one. DEEP_DOZE=0 in dessert.cfg = off. Test: tools/test_deep_doze.sh (DESSERT_DOZE_LOOPS, DESSERT_DOZE_WAIT).
LOG=${1:-/dev/null}
LOOPS=${DESSERT_DOZE_LOOPS:-0}
say() { echo "$(date '+%F %T') $*" >> "$LOG"; }
forced=0; n=0; loop=0

doze_on() {
  [ "$forced" = 0 ] || return 0
  forced=1
  r=$(cmd deviceidle force-idle deep 2>&1)
  n=$((n + 1))
  [ "$n" -gt 200 ] || say "put to sleep: $r"
}
doze_off() {
  [ "$forced" = 1 ] || return 0
  # The Doze service hears of the screen a little later than the log. Ended before that, Doze would go on until somebody unlocks the screen.
  i=0
  while [ "$1" = woken ] && [ "$(cmd deviceidle get screen 2>/dev/null)" = false ] && [ "$i" -lt 50 ]; do
    i=$((i + 1)); sleep "${DESSERT_DOZE_LOOK:-0.2}"
  done
  i=0
  until cmd deviceidle unforce > /dev/null 2>&1; do
    i=$((i + 1))
    [ "$i" -lt 30 ] || { say "Doze could not be ended, starting again"; exit 1; }
    sleep 1
  done
  forced=0
  [ "$n" -gt 200 ] || say "awake: Doze ended"
}

say "start"
while :; do
  forced=1; doze_off
  # -T 1: the last event, then every new one as it comes
  logcat -b events -v raw -T 1 -s screen_toggled power_screen_state 2>/dev/null | {
    while read -r line; do
      case "$line" in
        '[0,2,'*) doze_on ;;
        1|'[1,'*) doze_off woken ;;
      esac
    done
  }
  # the log ended: the next round ends Doze, never leave it on without anybody listening
  loop=$((loop + 1))
  [ "$LOOPS" = 0 ] || [ "$loop" -lt "$LOOPS" ] || { forced=1; doze_off; break; }
  sleep "${DESSERT_DOZE_WAIT:-5}"
done
