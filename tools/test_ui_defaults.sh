#!/bin/sh
# Window blur and animation defaults: dessert_skip_setup (hook.sh) must not touch them; optimize.sh turns them off only while the CPU
# composites (ro.dessert.software_rendering=1), and on a hardware GPU restores Google's defaults once (persist.dessert.anim_restored).
set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
HOOK=$ROOT/usb/hook.sh
OPT=$ROOT/usb/optimize.sh
T=$(mktemp -d "${TMPDIR:-/tmp}/ui-defaults.XXXXXX")
trap 'rm -rf "$T"' EXIT
LOG=$T/calls

sleep() { :; }
settings() { printf 'settings %s\n' "$*" >> "$LOG"; }
cmd() { printf 'cmd %s\n' "$*" >> "$LOG"; }
setprop() { printf 'setprop %s\n' "$*" >> "$LOG"; }
am() { :; }
getprop() { case "$1" in ro.dessert.software_rendering) echo "$SW";; persist.dessert.anim_restored) echo "$RESTORED";; esac; }
UI_RE='^settings put global (disable_window_blurs|window_animation_scale|transition_animation_scale|animator_duration_scale) |^cmd window disable-blur |^setprop persist.sys.sf.disable_blurs '

touch() { : > "$1"; }

# 1. setup done (service dessert_skip_setup): both users, and blur and animations left alone
part() { sed -n "/^# --- $1 (tested/,/^# --- end $1 ---/p" "$OPT"; }
SETUP=$(part "setup done and screen reader" | sed '/^if \[/,$d')
[ -n "$SETUP" ] || { echo "FAIL: setup part not found in optimize.sh"; exit 1; }
eval "$SETUP"
grep -q '^service dessert_skip_setup .*/optimize.sh setup-done$' "$HOOK" && grep -q '^service dessert_talkback .*/optimize.sh talkback \$ACCESSIBILITY$' "$HOOK" || { echo "FAIL: services in hook.sh"; exit 1; }
: > "$LOG"; dessert_setup_done
! grep -Eq "$UI_RE" "$LOG" || { echo "FAIL: dessert_setup_done changes blur/animation settings"; exit 1; }
CASE=setup
expect() { grep -Fx "$1" "$LOG" >/dev/null || { echo "FAIL ($CASE): missing: $1"; exit 1; }; }
for l in "settings put --user 0 secure user_setup_complete 1" "settings put --user 10 secure user_setup_complete 1" "settings put global device_provisioned 1" \
         "settings put global auto_system_update 0" "setprop ro.setupwizard.mode DISABLED"; do expect "$l"; done
# the screen reader: only when asked for, and once for each /data
CASE=talkback; DESSERT_TALKBACK_MARK=$T/mark
: > "$LOG"; dessert_talkback ""; [ ! -s "$LOG" ] && [ ! -e "$T/mark" ] || { echo "FAIL: screen reader on without ACCESSIBILITY"; exit 1; }
dessert_talkback talkback
for u in 0 10; do expect "settings put --user $u secure accessibility_enabled 1"
  expect "settings put --user $u secure enabled_accessibility_services com.google.android.marvin.talkback/com.google.android.marvin.talkback.TalkBackService"; done
: > "$LOG"; dessert_talkback talkback; [ ! -s "$LOG" ] || { echo "FAIL: screen reader switched on again"; exit 1; }


SEC=$(part "animations and blur")
[ -n "$SEC" ] || { echo "FAIL: animations part not found in optimize.sh"; exit 1; }
# 2. software rendering: blur and animations off
CASE=software; SW=1; RESTORED=; : > "$LOG"; eval "$SEC"
for l in "settings put global disable_window_blurs 1" "cmd window disable-blur 1" "settings put global window_animation_scale 0" \
         "settings put global transition_animation_scale 0" "settings put global animator_duration_scale 0"; do expect "$l"; done

# 3. hardware GPU, first boot after the 2026-11-04 builds: Google's defaults restored once
CASE=hardware-repair; SW=0; RESTORED=; : > "$LOG"; eval "$SEC"
for l in "settings put global disable_window_blurs 0" "cmd window disable-blur 0" "settings put global window_animation_scale 1" \
         "settings put global transition_animation_scale 1" "settings put global animator_duration_scale 1" \
         "setprop persist.dessert.anim_restored 1"; do expect "$l"; done

# 4. hardware GPU, already repaired: the user's own settings are left alone
CASE=hardware-restored; SW=0; RESTORED=1; : > "$LOG"; eval "$SEC"
! grep -Eq "$UI_RE" "$LOG" || { echo "FAIL ($CASE): settings changed on a repaired install"; exit 1; }

echo "UI_DEFAULTS_TEST_PASS"
