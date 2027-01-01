#!/system/bin/sh
# PC Cast boot task (started by hook.sh's dessert_pccast_install init service at boot_completed, as root). Two jobs:
#   1. Install/update the PC Cast laptop app (pc-cast.apk) with pm, only when the installed one has other bytes.
#   2. Make the root uinput helper runnable and launch it (it listens on /dev/socket/pccast for the app's touches).
# Mirrors usb/apps_install.sh / usb/sysupdate.sh "install-app". The app itself is unprivileged; injection happens only
# in the helper, which this script (root) starts.
#   pccast_install.sh G [BOOTN]
G=${1:-/postinstall/dessert}
N=${2:-0}
LOG=$G/logs/boot-$N/pccast.txt
mkdir -p "$G/logs/boot-$N" 2>/dev/null
exec >>"$LOG" 2>&1
echo "=== pccast_install $(date) ==="

APK=$G/pc-cast.apk
PKG=org.dessert86.pccast
HELPER_SRC=$G/pc-cast-uinput-helper
HELPER=/data/local/tmp/pc-cast-uinput-helper
sum() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
installed() { _p=$({ pm path $PKG || pm path --user 10 $PKG; } 2>/dev/null | sed -n 's/^package://p' | head -1); [ -n "$_p" ] && sum "$_p"; }

# 1. app
new=$(sum "$APK")
[ -n "$new" ] || { echo "no pc-cast.apk"; exit 0; }
if [ "$(installed)" = "$new" ]; then echo "pc-cast.apk unchanged"
else
  echo "installing pc-cast.apk ($new)"
  pm install -r -g "$APK" || echo "pm install failed"
fi

# 2. helper: it taps for whoever it listens to, so it gets the app id of PC Cast, and only if the app installed is the very file above.
#    Then this script becomes the helper: init kills whatever the service started as soon as the script ends.
[ -s "$HELPER_SRC" ] || { echo "no helper binary"; exit 0; }
[ "$(installed)" = "$new" ] || { echo "the installed $PKG is not our pc-cast.apk: no touch control"; exit 0; }
id=$(pm list packages -U $PKG | sed -n "s/^package:$PKG uid:\([0-9]*\).*/\1/p")
[ -n "$id" ] || { echo "no app id for $PKG: no touch control"; exit 0; }
rm -f "$HELPER"; cp "$HELPER_SRC" "$HELPER" && chmod 0755 "$HELPER"
echo "=== pccast_install done, starting the helper for app id $((id % 100000)) ==="
exec "$HELPER" $((id % 100000))
