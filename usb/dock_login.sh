#!/system/bin/sh
# Thunderbolt docks at the login screen (DOCK_BEFORE_LOGIN=1 in dessert.cfg, default off; service dessert_dock_login in hook.sh).
# Google's Usb4Policy (in system_server) cuts every Thunderbolt/USB4 device off from PCIe when Android starts and allows them only at the
# first login after that. A dock's own USB controller is behind PCIe, so its keyboard and mouse are dead at the login screen: a closed laptop
# on a dock can not be logged in to (Latitude 7400 + WD19TBS, report bb527efb, 2026-12-23).
# This allows every attached device until that first login, then ends, and Google's rules hold again: a device plugged in while the
# screen is locked later on stays blocked. LESS SECURE: until the login anyone at the laptop can attach a device that reads or
# changes its memory; only the IOMMU (iommu_dma_protection=1 in the log) limits that.
# The login is Usb4Policy's own log line. Should a later Google build word it differently, the time limit ends this.
# Android's shell is mksh: no "|" inside ${...} patterns here.
#   dock_login.sh LOG
OUT=${1:-/postinstall/dessert/logs/dock-login.txt}
TB=${DESSERT_SYSFS_ROOT:-/sys}/bus/thunderbolt/devices
POLL=${DESSERT_DOCK_POLL:-2}		# seconds between looks
MAX=${DESSERT_DOCK_MAX:-1800}		# seconds until it gives up waiting for a login
LINE='Authorizing all external PCI devices'
say() { echo "$(date '+%H:%M:%S') $*" >> "$OUT"; }
now() { _u=; read -r _u _ < /proc/uptime; echo "${_u%%.*}"; }

if [ ! -d "$TB" ]; then say "no Thunderbolt or USB4 here, nothing to do"; exit 0; fi
say "DOCK_BEFORE_LOGIN=1: Thunderbolt devices are allowed until the first login (less secure)"
for d in "$TB"/domain*; do
  [ -e "$d/security" ] && say "${d##*/}: security=$(cat "$d/security" 2>/dev/null) iommu_dma_protection=$(cat "$d/iommu_dma_protection" 2>/dev/null)"
done

SEEN=${DESSERT_DOCK_TMP:-/data/local/tmp}/dessert-dock-login.$$
: > "$SEEN" || { say "can not write $SEEN: stopped, nothing allowed"; exit 1; }
logcat -b main,system -m 1 -e "$LINE" Usb4Policy:I '*:S' > "$SEEN" 2>/dev/null &
LC=$!
trap 'kill $LC 2>/dev/null; rm -f "$SEEN"' EXIT
sleep 1		# logcat first shows what is already in the log: a login before this start

end=$(( $(now) + MAX )); fails=0
while :; do
  if grep -q "$LINE" "$SEEN"; then say "first login: Google's own rules from here on"; break; fi
  if [ "$(now)" -ge "$end" ]; then say "time limit: no login seen in $MAX s, no new devices are allowed any more"; break; fi
  for d in "$TB"/*-*; do
    case "${d##*/}" in *-0) continue;; esac		# the laptop's own controller
    [ "$(cat "$d/authorized" 2>/dev/null)" = 0 ] || continue
    if echo 1 2>/dev/null > "$d/authorized"; then
      say "allowed ${d##*/} ($(cat "$d/vendor_name" 2>/dev/null) $(cat "$d/device_name" 2>/dev/null))"
    else
      fails=$((fails + 1)); [ $fails -gt 5 ] || say "could not allow ${d##*/}"
    fi
  done
  sleep "$POLL"
done
exit 0
