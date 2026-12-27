#!/system/bin/sh
# 120 Hz panels (gbOS86 #163, Lunar Lake Yoga 7; Surface Pro 8/9, many 2023+ laptops): Android leaves peak_refresh_rate unset
# here, so the built-in screen stays at 60 Hz until "Force peak refresh rate" in developer options. Once per /data, when the
# built-in display offers a mode of 90 Hz or more, turn on "Smooth display" (peak_refresh_rate = its highest rate) for every
# user. Later changes in Settings > Display are the user's and are kept. PEAK_REFRESH=0 in dessert.cfg skips it.
# Usage: display_refresh.sh <log file>. Run by the hook's dessert_refresh service at boot_completed.
LOG=${1:-/dev/null}
MARK=${DESSERT_REFRESH_MARK:-/data/local/tmp/.dessert_peak_refresh}
exec >> "$LOG" 2>&1
echo "$(date) display_refresh"
[ -e "$MARK" ] && { echo "already set once ($(cat "$MARK" 2>/dev/null)); Settings decide"; exit 0; }

# Highest fps of the built-in display's supported modes, from its DisplayDeviceInfo line. Android 16 marks it
# `type INTERNAL` and no longer prints FLAG_DEFAULT_DISPLAY (FLAG_ALLOWED_TO_BE_DEFAULT_DISPLAY instead, which an
# external screen in desktop mode can carry too); older builds: FLAG_DEFAULT_DISPLAY.
dr_max_fps() {
  dumpsys display 2>/dev/null | grep 'DisplayDeviceInfo' | grep -E 'type INTERNAL|FLAG_DEFAULT_DISPLAY' | head -1 |
    grep -o 'fps=[0-9.]*' | sed 's/fps=//; s/\..*//' | sort -n | tail -1
}
i=0; MAX=
while [ $i -lt 30 ]; do MAX=$(dr_max_fps); [ -n "$MAX" ] && break; sleep 2; i=$((i+1)); done
echo "built-in display: highest mode ${MAX:-unknown} Hz"
case "$MAX" in ''|*[!0-9]*) echo "no mode list; nothing done (tried again next boot)"; exit 0 ;; esac
if [ "$MAX" -lt 90 ]; then echo "60 Hz class panel; nothing to do"; echo "none ($MAX Hz)" > "$MARK"; exit 0; fi
for u in $(cmd user list 2>/dev/null | sed -n 's/.*UserInfo{\([0-9]*\):.*/\1/p'); do
  cur=$(settings --user "$u" get system peak_refresh_rate 2>/dev/null)
  case "$cur" in ''|null) settings --user "$u" put system peak_refresh_rate "$MAX.0" && echo "user $u: peak_refresh_rate $MAX.0 (Smooth display on)" ;;
    *) echo "user $u: peak_refresh_rate already $cur, kept" ;; esac
done
echo "$MAX Hz" > "$MARK"
