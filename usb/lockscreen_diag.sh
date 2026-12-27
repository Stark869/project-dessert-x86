#!/system/bin/sh
# Lock-screen clock diagnostics (log logs/boot-N/lockscreen.txt). hook.sh starts it (service dessert_lockscreen_diag) at
# boot_completed; LOCKSCREEN_DIAG=0 in dessert.cfg turns it off.
#   lockscreen_diag.sh LOG
# The clock picked in Settings > Wallpaper & style > Lock screen shows in the picker's preview but not on the lock screen
# (Latitude 7320, 2026-12-12; also issue #143 on main). SystemUI runs in the headless system user 0, the person is user 10.
# SystemUI's ClockRegistry reads Settings.Secure lock_screen_custom_clock_face for the current user, and the clock faces
# are plugin apps (com.android.systemui.clocks.*). This records the current user, both users' values, which clock
# plugins each user has, SystemUI's clock lines (dumpsys) and the clock lines in logcat: once at the start, then again
# DESSERT_LS_SETTLE s after either user's value changes (polled every DESSERT_LS_POLL s for DESSERT_LS_LOOPS polls, 30 min).
# Android's shell is mksh.

LS_OUT=${1:-/postinstall/dessert/logs/lockscreen.txt}
LS_POLL=${DESSERT_LS_POLL:-15}
LS_LOOPS=${DESSERT_LS_LOOPS:-120}
LS_SETTLE=${DESSERT_LS_SETTLE:-5}
LS_KEY=lock_screen_custom_clock_face

ls_log() { echo "$(date '+%H:%M:%S') $*" >> "$LS_OUT"; }

ls_value() { settings get --user "$1" secure "$LS_KEY" 2>/dev/null; }

ls_plugins() {
  pm list packages $2 --user "$1" com.android.systemui.clocks 2>/dev/null | sed 's/^package://' | tr '\n' ' ' | sed 's/ *$//'
}

ls_snapshot() {
  ls_log "snapshot ($1)"
  ls_log "current user: $(am get-current-user 2>/dev/null)"
  pm list users 2>/dev/null | sed 's/^/    /' >> "$LS_OUT"
  for _u in 0 10; do
    ls_log "user $_u clock setting: $(ls_value $_u)"
    ls_log "user $_u clock plugins: $(ls_plugins $_u)"
    _d=$(ls_plugins $_u -d)
    [ -n "$_d" ] && ls_log "user $_u clock plugins DISABLED: $_d"
  done
  ls_log "SystemUI clock lines (dumpsys activity service com.android.systemui):"
  dumpsys activity service com.android.systemui 2>/dev/null | grep -i -E 'clock|plugin' | head -n 200 >> "$LS_OUT"
  ls_log "logcat clock lines:"
  logcat -d -v threadtime -b main,system 2>/dev/null |
    grep -i -E 'ClockRegistry|KeyguardClock|ClockEventController|clock_face|PLUGIN_CLOCK|PluginInstance|PluginActionManager|PluginManager' |
    tail -n 100 >> "$LS_OUT"
}

ls_log "lockscreen_diag started (poll ${LS_POLL}s, ${LS_LOOPS} polls)"
ls_snapshot start
_v0=$(ls_value 0); _v10=$(ls_value 10)
_i=0
while [ "$_i" -lt "$LS_LOOPS" ]; do
  sleep "$LS_POLL"
  _i=$((_i + 1))
  _n0=$(ls_value 0); _n10=$(ls_value 10)
  _who=
  if [ "$_n0" != "$_v0" ]; then ls_log "user 0 clock setting changed: $_v0 -> $_n0"; _who="user 0"; fi
  if [ "$_n10" != "$_v10" ]; then ls_log "user 10 clock setting changed: $_v10 -> $_n10"; _who="${_who:+$_who and }user 10"; fi
  _v0=$_n0; _v10=$_n10
  if [ -n "$_who" ]; then
    sleep "$LS_SETTLE"
    ls_snapshot "after $_who change"
  fi
done
ls_log "stopped after $_i polls"
