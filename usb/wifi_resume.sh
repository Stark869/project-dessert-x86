#!/system/bin/sh
# Wi-Fi that crawls after sleep (gbOS86 #163: Intel BE201, Yoga 7 14ILL10, ~4 Mbps after a resume until Wi-Fi is switched off and on).
# Intel's Wi-Fi 7 driver (iwlmld) keeps a bad receive rate after s2idle. Once after a real suspend, when the screen is on, this
# disconnects wlan0 (wpa_supplicant connects again by itself) and it keeps Wi-Fi power saving off while the screen is on.
# Idea: n0white/gbos-x86 7ee1211 (Surface Laptop 7, where it was tested); our own code.
# Waiting for the screen matters: Android suspends many times a night, and each reconnect costs power and drops connections.
# Usage: wifi_resume.sh LOG auto|1|0 (WIFI_RESUME in dessert.cfg): auto = only with iwlmld, 1 = any Wi-Fi driver, 0 = never.
# Run by the hook's dessert_wifi_resume service from boot_completed on. The DESSERT_* variables are for tools/test_wifi_resume.sh.
LOG=${1:-/dev/null}; MODE=${2:-auto}
IW=${DESSERT_IW:-/vendor/bin/iw}
SYS=${DESSERT_SYSFS_ROOT:-/sys}
MODS=${DESSERT_PROC_MODULES:-/proc/modules}
ROUNDS=${DESSERT_WIFI_ROUNDS:-0}   # 0 = forever
exec >> "$LOG" 2>&1
case "$MODE" in
  0) echo "off (WIFI_RESUME=0)"; exit 0 ;;
  1) ;;
  *) i=0
     while ! grep -q '^iwlmld ' "$MODS"; do
       i=$((i+1)); [ $i -gt 15 ] && { echo "not needed: the Wi-Fi driver is not iwlmld (WIFI_RESUME=1 turns it on anyway)"; exit 0; }
       sleep 2
     done ;;
esac
suspends() { cat "$SYS/power/suspend_stats/success" 2>/dev/null || echo 0; }
screen_on() { # a backlight above 0; a PC without a backlight counts as on
  _any=0
  for _b in "$SYS"/class/backlight/*/brightness; do
    [ -e "$_b" ] || continue
    _any=1; [ "$(cat "$_b" 2>/dev/null)" = 0 ] || return 0
  done
  [ $_any = 0 ]
}
echo "$(date) watching for resumes (WIFI_RESUME=$MODE)"
last=$(suspends); renew=0; r=0
while :; do
  now=$(suspends)
  [ "$now" = "$last" ] || { renew=1; last=$now; }
  if screen_on; then
    if [ $renew = 1 ]; then
      renew=0
      if "$IW" dev wlan0 link 2>/dev/null | grep -q '^Connected to'; then
        "$IW" dev wlan0 disconnect 2>/dev/null && echo "$(date) resumed (suspend $now): Wi-Fi reconnected"
        sleep 2
      fi
    fi
    "$IW" dev wlan0 get power_save 2>/dev/null | grep -q 'Power save: on' && "$IW" dev wlan0 set power_save off 2>/dev/null
  fi
  r=$((r+1)); [ "$ROUNDS" -gt 0 ] && [ $r -ge "$ROUNDS" ] && break
  sleep 10
done
exit 0
