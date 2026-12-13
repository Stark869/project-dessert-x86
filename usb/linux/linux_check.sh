#!/system/bin/sh
# Dessert Linux boot check (hook.sh's dessert_linux_check service, at boot_completed, root, shell domain).
# dessert-linuxd trusts the app installed as org.dessert86.linux by its package name (Google's platform key is not ours),
# so it is started only when that app is byte for byte the stick's dessert/apps/dessert-linux.apk: Android copies an
# installed APK unchanged, and refuses an update signed with another key, so an app of someone else under the
# name never matches. Waits for apps_install.sh first (it installs or updates the APK at the same moment).
# Writes logs/boot-N/linux.txt.
#   linux_check.sh [G] [BOOTN]
# Tests: tools/test_linux_check.sh (LX_ROOT = a fake / for packages.list and the socket, LX_WAIT = polls).

G=${1:-/postinstall/dessert}
N=${2:-0}
R=${LX_ROOT:-}
WAIT=${LX_WAIT:-120}
PKG=org.dessert86.linux
LOG=$G/logs/boot-$N/linux.txt

say() { echo "$*" >> "$LOG" 2>/dev/null; }
WPKG=org.dessert86.wayland
hash_of() { sha256sum "$1" 2>/dev/null | cut -c1-64; }

mkdir -p "$G/logs/boot-$N" 2>/dev/null
say "linux_check: $(date 2>/dev/null) boot $N"

# apps_install.sh: wait until it has run (at most WAIT polls of 2 s).
i=0
state=$(getprop init.svc.dessert_apps_install)
while [ "$state" = running ] && [ "$i" -lt "$WAIT" ]; do
  sleep 2
  i=$((i + 1))
  state=$(getprop init.svc.dessert_apps_install)
done
say "apps install: ${state:-not run} (after $i polls)"

# Each app the stick carries must be installed as exactly that APK: the terminal always, the compositor when its
# APK is there (hook.sh then names it a client of the daemon).
problem=
for pair in "$PKG:dessert-linux.apk" "$WPKG:dessert-wayland.apk"; do
  pkg=${pair%%:*}; apk=$G/apps/${pair#*:}
  [ "$pkg" = "$PKG" ] || [ -s "$apk" ] || continue
  want=$(hash_of "$apk")
  path=$(pm path "$pkg" 2>/dev/null | sed -n 's/^package://p' | head -n 1)
  have=
  [ -n "$path" ] && have=$(hash_of "$path")
  say "stick ${apk##*/} $want"
  say "installed $pkg: ${path:-none} ${have:-}"
  if [ -z "$path" ]; then
    problem=${problem:-"$pkg is not installed (see apps-install.txt)"}
  elif [ -z "$want" ] || [ "$have" != "$want" ]; then
    problem=${problem:-"the installed $pkg differs from the stick's APK (another app under the name, or an install that failed)"}
  fi
done

if [ "$state" = running ]; then
  say "dessert-linuxd NOT started: the apps install is still running after $i polls"
elif [ -n "$problem" ]; then
  say "dessert-linuxd NOT started: $problem"
else
  setprop sys.dessert86.linux start
  say "dessert-linuxd start requested"
fi

# The X11 bundle (Xwayland, Mesa, XKB data ... for every container, linux/build_x11_bundle.sh): DESSERTSYS is FAT (no
# links, modes or case), so the stick carries it as linux/x11-bundle.tar.gz and it is unpacked into /data/linux once
# per archive (stamp .dessert-sha256). A new one is unpacked beside the old and swapped in; a broken one leaves the old.
XA=$G/linux/x11-bundle.tar.gz
XB=$R/data/linux/x11-bundle
if [ -s "$XA" ]; then
  xh=$(hash_of "$XA")
  if [ -n "$xh" ] && [ "$(cat "$XB/.dessert-sha256" 2>/dev/null)" = "$xh" ]; then
    say "x11 bundle: up to date ($xh)"
  else
    rm -rf "$XB.new" "$XB.old"
    if mkdir -p "$XB.new" && tar -xzf "$XA" -C "$XB.new" 2>> "$LOG" && echo "$xh" > "$XB.new/.dessert-sha256"; then
      [ -d "$XB" ] && mv "$XB" "$XB.old"
      mv "$XB.new" "$XB" && rm -rf "$XB.old"
      say "x11 bundle: unpacked ($xh, $(du -sk "$XB" 2>/dev/null | cut -f1) KB)"
    else
      rm -rf "$XB.new"
      say "x11 bundle: NOT unpacked (broken archive or no room): containers keep the previous one, if any"
    fi
  fi
fi

sleep 5
say "--- state"
say "packages.list: $(grep -E "^($PKG|$WPKG) " "$R/data/system/packages.list" 2>/dev/null | cut -d' ' -f1-2 | tr '\n' ' ')"
say "init.svc.dessert_linuxd: $(getprop init.svc.dessert_linuxd)"
pid=$(pidof dessert-linuxd 2>/dev/null)
say "dessert-linuxd pid ${pid:-none}"
say "socket: $(ls -l "$R/dev/socket/dessert-linuxd" 2>&1)"
say "/data/linux: $(ls "$R/data/linux" 2>&1 | tr '\n' ' ')"
# The compositor's GPU self-test (linux/compositor-app/native/android/gpu_probe.cc): do Linux apps' GPU buffers reach
# the screen without a copy on this machine? Its receiver needs DUMP (root has it); a fresh install is "stopped", so
# the broadcast includes stopped packages (flag 32). Waits up to WAIT/8 s for its result line.
say "--- gpu (dessert-wayland self-test)"
if [ -z "$problem" ] && [ -s "$G/apps/dessert-wayland.apk" ]; then
  am broadcast --user 0 -f 32 -n "$WPKG/org.lineageos.pcwayland.GpuProbeReceiver" > /dev/null 2>&1
  j=0
  while [ "$j" -lt $((WAIT / 8)) ] && ! logcat -d -s dessert-gpu 2>/dev/null | grep -q 'result:'; do
    sleep 1
    j=$((j + 1))
  done
  logcat -d -s dessert-gpu -v brief 2>/dev/null | grep 'dessert-gpu' | tail -n 40 >> "$LOG" 2>/dev/null
  logcat -d -s dessert-gpu 2>/dev/null | grep -q 'result:' || say "gpu self-test: no result after $j s"
  # The gralloc / mapper explain a refusal in the same process's log (it rotates away within minutes at boot).
  gpid=$(logcat -d -s dessert-gpu -v brief 2>/dev/null | sed -n 's/^[A-Z]\/dessert-gpu( *\([0-9][0-9]*\)).*/\1/p' | tail -n 1)
  if [ -n "$gpid" ]; then
    say "--- gpu self-test process $gpid (other lines)"
    logcat -d --pid="$gpid" -v brief 2>/dev/null | grep -v -e 'dessert-gpu' -e '^-----' | tail -n 60 >> "$LOG" 2>/dev/null
  fi
else
  say "gpu self-test: skipped (no compositor, or the apps did not check out)"
fi
say "--- kmsg (dessert-linuxd)"
dmesg 2>/dev/null | grep 'dessert-linuxd' | tail -n 40 >> "$LOG" 2>/dev/null
say "--- logcat (the app's crashes)"
logcat -d -b crash -b main -b system -v threadtime 2>/dev/null | grep -E "(AndroidRuntime|FATAL|Process .* has died|ANR in).*$PKG|dessert-linuxd" | grep -v 'avc: ' | tail -n 60 >> "$LOG" 2>/dev/null
exit 0
