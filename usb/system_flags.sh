#!/system/bin/sh
# Dessert Toolbox > Settings > System flags: hidden Android switches, set from the options in dessert.cfg (group "System flags").
#   system_flags.sh early LOG KEY=VALUE...   at "on boot", before SystemUI and the launcher read the properties
#   system_flags.sh late  LOG KEY=VALUE...   at boot_completed: what needs the settings service (device_config)
# An empty value means the option is not set. The default of every option is Google's own behaviour, and it is reached by taking our value
# away, not by writing a copy of Google's. Only a value this script set itself is taken away (marker persist.dessert.flag.<key>), so a
# value somebody set by hand in a root shell stays until the option is used.
# Checked in the code of Google's build CL3B.260622.301.R2 (SystemUITitan, NexusLauncherRelease, services.jar): each value is read AND used.
# Not offered: persist.wm.debug.wallpaper_dim_amount (SystemUI reads it and drops the result) and
# persist.wm.debug.show_home_behind_desktop (FrameworkDesktopOverlay already turns it on).
MODE=${1:-}; LOG=${2:-/dev/null}
[ $# -ge 2 ] && shift 2
say() { echo "$(date +%T 2>/dev/null) $MODE: $*" >> "$LOG" 2>/dev/null; }

opt() { # KEY ARGS...: the value given for KEY
  _ok=$1; shift
  for _oa in "$@"; do case "$_oa" in "$_ok="*) echo "${_oa#*=}"; return 0;; esac; done
}
marked() { [ "$(getprop "persist.dessert.flag.$1")" = 1 ]; }
mark() { setprop "persist.dessert.flag.$1" "$2"; }

flag_prop() { # KEY PROPERTY VALUE: VALUE empty = Google's default
  if [ -n "$3" ]; then
    if setprop "$2" "$3"; then mark "$1" 1; say "$1: $2=$3"; else say "$1: setprop $2 $3 failed"; fi
  elif marked "$1"; then
    if setprop "$2" ""; then mark "$1" ""; say "$1: $2 cleared (Google's default)"; else say "$1: clearing $2 failed"; fi
  fi
}
switch_off() { # VALUE OFF-VALUE: what the property gets when the switch is off; nothing when on or not set
  case "$1" in 0) echo "$2";; ''|1) ;; *) say "value '$1' ignored (0 or 1)";; esac
}
number() { # VALUE CHOICES...: VALUE when it is one of the choices, nothing for auto or not set
  _nv=$1; shift
  case "$_nv" in ''|auto) return 0;; esac
  for _nc in "$@"; do [ "$_nc" = "$_nv" ] && { echo "$_nv"; return 0; }; done
  say "value '$_nv' ignored (auto, $*)"
}

early() {
  flag_prop blur persist.sysui.disableBlur "$(switch_off "$(opt UI_BLUR "$@")" true)"
  flag_prop corners persist.wm.debug.desktop_use_rounded_corners "$(switch_off "$(opt WINDOW_CORNERS "$@")" false)"
  flag_prop shadows persist.wm.debug.desktop_use_window_shadows "$(switch_off "$(opt WINDOW_SHADOWS "$@")" false)"
  flag_prop windows persist.wm.debug.desktop_max_task_limit "$(number "$(opt WINDOW_LIMIT "$@")" 4 6 8 12)"
  flag_prop desks persist.wm.debug.desktop_max_desk_limit "$(number "$(opt DESK_LIMIT "$@")" 2 6 8)"
}

# The clipboard: ClipboardService reads the DeviceConfig namespace "clipboard" at every copy. An override stays when Google's servers sync
# their own values, and clear_override gives those back.
clip() { # enabled|timeout VALUE: VALUE empty = take our override away
  _ck=auto_clear_$1
  if [ -n "$2" ]; then device_config override clipboard "$_ck" "$2"; else device_config clear_override clipboard "$_ck"; fi >> "$LOG" 2>&1
}
late() {
  _cc=$(opt CLIPBOARD_CLEAR "$@")
  case "$_cc" in
    5min) clip enabled "" && clip timeout 300000;;
    never) clip timeout "" && clip enabled false;;
    ''|auto) marked clipboard || return 0; clip enabled "" && clip timeout "";;
    *) say "CLIPBOARD_CLEAR=$_cc ignored (auto, 5min or never)"; return 0;;
  esac || { say "clipboard: device_config failed"; return 1; }
  case "$_cc" in ''|auto) mark clipboard ""; say "clipboard: Google's default";; *) mark clipboard 1; say "clipboard: $_cc";; esac
}

case "$MODE" in
  early) early "$@";;
  late) late "$@";;
  *) echo "usage: system_flags.sh early|late LOG KEY=VALUE..." >&2; exit 2;;
esac
