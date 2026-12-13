#!/bin/sh
# Shell unit test of usb/linux/linux_check.sh with stubbed Android commands (getprop, setprop, pm, pidof, logcat, dmesg):
# the daemon is started only when the installed org.dessert86.linux is byte for byte the stick's APK, after the bundled
# apps install finished; logs/boot-N/linux.txt says why either way. Prints LINUX_CHECK_TEST_PASS.
set -u
HERE=$(cd "$(dirname "$0")" && pwd); S=$HERE/../usb/linux/linux_check.sh
T=$(mktemp -d "${TMPDIR:-/tmp}/lxcheck.XXXXXX"); trap 'rm -rf "$T"' EXIT
n=0; fails=0
ok()  { n=$((n+1)); echo "ok   $1"; }
bad() { n=$((n+1)); fails=$((fails+1)); echo "FAIL $1"; }
[ -f "$S" ] || { echo "FAIL: no $S"; exit 1; }
B=$T/bin; mkdir -p "$B"
# getprop: init.svc.dessert_apps_install from $T/apps_state (a file of states, one consumed per call; the last one stays)
cat > "$B/getprop" <<'STUB'
#!/bin/sh
case "$1" in
  init.svc.dessert_apps_install) f=$LXT/apps_state; s=$(head -n 1 "$f"); [ "$(wc -l < "$f")" -gt 1 ] && sed -i 1d "$f"; echo "$s" ;;
  init.svc.dessert_linuxd) cat "$LXT/daemon_state" 2>/dev/null ;;
esac
STUB
printf '#!/bin/sh\necho "setprop $*" >> "$LXT/calls"\n[ "$1 $2" = "sys.dessert86.linux start" ] && echo running > "$LXT/daemon_state"\nexit 0\n' > "$B/setprop"
# pm path PKG: $LXT/installed.apk for the terminal, $LXT/installed-wl.apk for the compositor
printf '#!/bin/sh\n[ "$1" = path ] || exit 1\ncase "$2" in org.dessert86.linux) f=$LXT/installed.apk ;; org.dessert86.wayland) f=$LXT/installed-wl.apk ;; *) exit 1 ;; esac\n[ -f "$f" ] || { echo "Error: package not found" >&2; exit 1; }\necho "package:$f"\n' > "$B/pm"
printf '#!/bin/sh\n[ -s "$LXT/daemon_state" ] && echo 4242\n' > "$B/pidof"
# logcat: the GPU self-test's lines for -s dessert-gpu, else a crash and a routine event; am: recorded
cat > "$B/logcat" <<'STUB'
#!/bin/sh
case " $* " in
  *" --pid=77 "*) echo "E/minigbm( 77): drv_bo_import failed"
                  echo "I/dessert-gpu( 77): result: dmabuf ON, 2 proven format/modifier pairs" ;;
  *" -s dessert-gpu "*) echo "I/dessert-gpu( 77): hal 5 gpu: AR24 modifier 0x100000000000002 planes 1: ok"
                     echo "I/dessert-gpu( 77): result: dmabuf ON, 2 proven format/modifier pairs" ;;
  *) echo "12-12 15:00:00.000 1 1 E AndroidRuntime: Process: org.dessert86.linux, PID: 99"
     echo "12-12 15:00:01.000 1 1 D LauncherApps: onPackageAdded 0,org.dessert86.linux" ;;
esac
STUB
printf '#!/bin/sh\necho "am $*" >> "$LXT/calls"\n' > "$B/am"
printf '#!/bin/sh\necho "[ 9.0] dessert-linuxd: x: started"\n' > "$B/dmesg"
printf '#!/bin/sh\nexit 0\n' > "$B/sleep"
chmod +x "$B"/*
G=$T/g; mkdir -p "$G/apps" "$G/logs/boot-5"; echo ours > "$G/apps/dessert-linux.apk"
R=$T/root; mkdir -p "$R/data/system" "$R/dev/socket" "$R/data/linux"
printf '%s\n' "org.dessert86.linux 10234 0 /data/user/0/org.dessert86.linux default:targetSdkVersion=35 3003" \
  "org.dessert86.wayland 10235 0 /data/user/0/org.dessert86.wayland default:targetSdkVersion=36 3003" > "$R/data/system/packages.list"
: > "$R/dev/socket/dessert-linuxd"
run() { rm -f "$T/calls" "$T/daemon_state" "$G/logs/boot-5/linux.txt"; printf '%s\n' "$@" > "$T/apps_state"
  LXT=$T PATH="$B:$PATH" LX_ROOT=$R LX_WAIT=5 sh "$S" "$G" 5 > /dev/null 2>&1; L=$G/logs/boot-5/linux.txt; }

cp "$G/apps/dessert-linux.apk" "$T/installed.apk"; run running running stopped
grep -q '^setprop sys.dessert86.linux start$' "$T/calls" && ok "same APK: daemon started" || bad "same APK: $(cat "$T/calls" 2>/dev/null)"
grep -q 'apps install: stopped' "$L" && ok "waited for the apps install to finish" || bad "no wait: $(cat "$L")"
grep -q 'org.dessert86.linux 10234' "$L" && ok "logs the app's uid (packages.list)" || bad "uid"
grep -q 'dessert-linuxd pid 4242' "$L" && ok "logs the daemon's pid" || bad "pid"
grep -q 'dessert-linuxd: x: started' "$L" && ok "logs the daemon's kmsg lines" || bad "kmsg"
grep -q 'AndroidRuntime: Process: org.dessert86.linux' "$L" && ok "logs the app's crashes" || bad "crash lines"
! grep -q 'onPackageAdded' "$L" && ok "leaves out routine package events" || bad "noise in the crash section"
! grep -q '^am ' "$T/calls" 2>/dev/null && grep -q 'gpu self-test: skipped' "$L" && ok "no compositor: no GPU self-test" || bad "gpu without compositor"

echo theirs > "$T/installed.apk"; run stopped
! grep -q 'sys.dessert86.linux' "$T/calls" 2>/dev/null && ok "other APK under the name: daemon NOT started" || bad "squatter started the daemon"
grep -q 'NOT started' "$L" && grep -q 'differs' "$L" && ok "logged why" || bad "squatter log: $(cat "$L")"

rm -f "$T/installed.apk"; run stopped
! grep -q 'sys.dessert86.linux' "$T/calls" 2>/dev/null && grep -q 'not installed' "$L" && ok "not installed: not started, logged" || bad "not installed"

cp "$G/apps/dessert-linux.apk" "$T/installed.apk"; run running
! grep -q 'sys.dessert86.linux' "$T/calls" 2>/dev/null && grep -q 'still running' "$L" && ok "apps install never ends: not started, logged" || bad "endless install: $(cat "$L")"

# The compositor: checked only when the stick carries its APK, and then it must match too.
echo ours-wl > "$G/apps/dessert-wayland.apk"; cp "$G/apps/dessert-linux.apk" "$T/installed.apk"; cp "$G/apps/dessert-wayland.apk" "$T/installed-wl.apk"; run stopped
grep -q '^setprop sys.dessert86.linux start$' "$T/calls" && grep -q 'installed org.dessert86.wayland' "$L" && ok "both apps ours: started, both checked" || bad "both ours: $(cat "$L")"
grep -q 'org.dessert86.linux 10234 org.dessert86.wayland 10235' "$L" && ok "logs both apps' uids" || bad "uids: $(grep packages.list "$L")"
grep -q '^am broadcast --user 0 -f 32 -n org.dessert86.wayland/org.lineageos.pcwayland.GpuProbeReceiver$' "$T/calls" && ok "asks the compositor for its GPU self-test" || bad "am: $(grep '^am' "$T/calls")"
grep -q 'dessert-gpu.*result: dmabuf ON' "$L" && grep -q 'dessert-gpu.*AR24 modifier' "$L" && ok "logs the self-test's lines" || bad "gpu lines: $(sed -n '/--- gpu/,/--- kmsg/p' "$L")"
grep -q 'gpu self-test process 77' "$L" && grep -q 'E/minigbm( 77): drv_bo_import failed' "$L" && [ "$(grep -c 'result: dmabuf' "$L")" = 1 ] && ok "logs the self-test process's other lines (gralloc), once" || bad "process lines: $(sed -n '/--- gpu/,/--- kmsg/p' "$L")"
echo theirs > "$T/installed-wl.apk"; run stopped
! grep -q 'sys.dessert86.linux' "$T/calls" 2>/dev/null && grep -q 'org.dessert86.wayland differs' "$L" && ok "other compositor under the name: NOT started" || bad "compositor squatter: $(cat "$L")"
! grep -q '^am ' "$T/calls" 2>/dev/null && ok "other compositor: not asked for a self-test" || bad "asked a squatter"
rm -f "$G/apps/dessert-wayland.apk" "$T/installed-wl.apk"

# The X11 bundle: unpacked from linux/x11-bundle.tar.gz into /data/linux/x11-bundle once per archive.
mkdir -p "$T/bundle/bin"; echo xw > "$T/bundle/bin/Xwayland"; chmod 755 "$T/bundle/bin/Xwayland"; ln -s Xwayland "$T/bundle/bin/X"
mkdir -p "$G/linux"; tar -czf "$G/linux/x11-bundle.tar.gz" -C "$T/bundle" .
cp "$G/apps/dessert-linux.apk" "$T/installed.apk"; run stopped
XB=$R/data/linux/x11-bundle
[ -x "$XB/bin/Xwayland" ] && [ -L "$XB/bin/X" ] && ok "bundle unpacked (modes and links kept)" || bad "bundle: $(ls -lR "$XB" 2>&1 | head)"
grep -q 'x11 bundle: unpacked' "$L" && ok "logged" || bad "bundle log: $(grep x11 "$L")"
[ "$(cat "$XB/.dessert-sha256")" = "$(sha256sum "$G/linux/x11-bundle.tar.gz" | cut -c1-64)" ] && ok "stamp is the archive's hash" || bad "stamp"
echo marker > "$XB/keep"; run stopped
[ -f "$XB/keep" ] && grep -q 'x11 bundle: up to date' "$L" && ok "same archive: left alone" || bad "re-unpacked the same archive"
echo xw2 > "$T/bundle/bin/Xwayland"; tar -czf "$G/linux/x11-bundle.tar.gz" -C "$T/bundle" .; run stopped
[ ! -f "$XB/keep" ] && [ "$(cat "$XB/bin/Xwayland")" = xw2 ] && ! ls -d "$R"/data/linux/x11-bundle.* >/dev/null 2>&1 && ok "new archive: replaced whole, no leftovers" || bad "replace: $(ls "$R/data/linux")"
echo broken > "$G/linux/x11-bundle.tar.gz"; run stopped
[ "$(cat "$XB/bin/Xwayland")" = xw2 ] && grep -q 'x11 bundle: NOT unpacked' "$L" && ok "broken archive: the old bundle stays" || bad "broken archive: $(grep x11 "$L")"
rm -f "$G/linux/x11-bundle.tar.gz"

sh -n "$S" && ok "sh -n" || bad "syntax"
grep -n '\${[^}]*|' "$S" >/dev/null && bad "a | inside \${...} (mksh)" || ok "no | inside \${...}"
[ "$fails" = 0 ] && echo "LINUX_CHECK_TEST_PASS ($n checks)" || { echo "LINUX_CHECK_TEST_FAIL ($fails of $n)"; exit 1; }
