#!/system/bin/sh
# Install the bundled third-party APKs in dessert/apps/ with pm, at boot_completed.
# hook.sh adds the dessert_apps_install init service (seclabel u:r:shell:s0, oneshot, disabled) and starts it
# on sys.boot_completed=1 when dessert/apps/ holds any *.apk. Runs as root, like the Updater app's install step.
# Each APK is (re)installed only when its sha256 differs from the last install (stamp in /data/local/tmp);
# pm needs the framework, so this must not run before boot_completed. Nothing here is a Google OS binary.
#   apps_install.sh [G] [BOOTN]      G = dessert dir (Android's view, default /postinstall/dessert); BOOTN = boot number for the log path
# Pattern mirrors sysupdate.sh cmd_install_app. No "$"-less init constraints here (this is a shell script, not an .rc).

G=${1:-/postinstall/dessert}
N=${2:-0}
APPS=$G/apps
LOG=$G/logs/boot-$N/apps-install.txt
TMP=/data/local/tmp

[ -d "$APPS" ] || exit 0
mkdir -p "$G/logs/boot-$N" 2>/dev/null
# No APKs: nothing to do.
set -- "$APPS"/*.apk
[ -e "$1" ] || exit 0

echo "apps_install: $(date 2>/dev/null) boot $N" >> "$LOG" 2>/dev/null

# Apps no longer shipped (package:stamp name). Dessert Linux and Dessert Linux apps went on 2026-12-18 (Google's own Linux
# development environment covers them, and their daemon is gone). Uninstalled only where this script installed them (its
# stamp is there), once: the stamp goes with them. The containers' files in /data/linux are the user's and stay.
RETIRED=${DESSERT_RETIRED_APPS-"org.dessert86.linux:dessert-linux org.dessert86.wayland:dessert-wayland"}
retired=
for r in $RETIRED; do
  pkg=${r%%:*}; name=${r#*:}
  stamp=$TMP/.dessert-app-$name.sha256
  [ -f "$stamp" ] || continue
  [ -f "$APPS/$name.apk" ] && continue
  o=$(pm uninstall "$pkg" 2>&1)
  echo "pm uninstall $pkg (no longer shipped): $o" >> "$LOG" 2>/dev/null
  # Gone (now or before: then pm says it failed): forget it. Still installed: try again next boot.
  [ -z "$(pm path "$pkg" 2>/dev/null)" ] && rm -f "$stamp" && retired=1
done
if [ -n "$retired" ] && [ -d /data/linux ]; then
  if [ -z "$(ls -A /data/linux 2>/dev/null)" ]; then
    rmdir /data/linux 2>/dev/null
  else
    echo "/data/linux (Linux containers of the removed Dessert Linux app) kept: $(du -sh /data/linux 2>/dev/null | cut -f1)" >> "$LOG" 2>/dev/null
  fi
fi

for apk in "$APPS"/*.apk; do
  [ -f "$apk" ] || continue
  name=${apk##*/}; name=${name%.apk}
  stamp=$TMP/.dessert-app-$name.sha256
  h=$(sha256sum "$apk" 2>/dev/null | cut -c1-64)
  [ -n "$h" ] || { echo "$name: cannot hash $apk" >> "$LOG" 2>/dev/null; continue; }
  if [ "$(cat "$stamp" 2>/dev/null)" = "$h" ]; then
    echo "$name: $h already installed" >> "$LOG" 2>/dev/null
    continue
  fi
  # Copy to app-readable tmp first: pm (as the shell/install uid) cannot always read the stick mount directly.
  cp "$apk" "$TMP/$name.apk" || { echo "$name: copy to $TMP failed" >> "$LOG" 2>/dev/null; continue; }
  o=$(pm install -r "$TMP/$name.apk" 2>&1)
  echo "pm install $name.apk ($h): $o" >> "$LOG" 2>/dev/null
  rm -f "$TMP/$name.apk"
  case "$o" in *Success*) echo "$h" > "$stamp" ;; esac
done
exit 0
