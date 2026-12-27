#!/bin/sh
# usb/apps_install.sh with a fake pm: apps no longer shipped (Dessert Linux, Dessert Linux apps) are uninstalled only where the
# script installed them (stamp) and only once; an app still shipped is never uninstalled; /data/linux with files stays.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/g/apps" "$T/tmp" "$T/state"
cat > "$T/bin/pm" <<'X'
#!/bin/sh
echo "pm $*" >> "$STATE/calls"
case "$1" in
  uninstall) if [ -e "$STATE/installed.$2" ]; then rm -f "$STATE/installed.$2"; echo Success; else echo 'Failure [DELETE_FAILED_INTERNAL_ERROR]'; fi ;;
  path) [ -e "$STATE/installed.$2" ] && echo "package:/data/app/$2/base.apk"; exit 0 ;;
  install) echo Success ;;
esac
X
chmod +x "$T/bin/pm"
export PATH="$T/bin:$PATH" STATE="$T/state"
fail() { echo "FAIL: $*"; cat "$T/g/logs/boot-3/apps-install.txt" 2>/dev/null; exit 1; }
# The script hard-codes TMP=/data/local/tmp: run a copy pointed at the test's folder.
sed "s#^TMP=/data/local/tmp#TMP=$T/tmp#" "$ROOT/usb/apps_install.sh" > "$T/apps_install.sh"
grep -q "^TMP=$T/tmp" "$T/apps_install.sh" || fail "could not redirect TMP"
echo apk > "$T/g/apps/scrcpy.apk"
echo old > "$T/tmp/.dessert-app-dessert-linux.sha256"     # installed by an earlier boot
echo old > "$T/tmp/.dessert-app-dessert-wayland.sha256"
: > "$STATE/installed.org.dessert86.linux"                # wayland was already removed by the user
sh "$T/apps_install.sh" "$T/g" 3
L=$T/g/logs/boot-3/apps-install.txt
grep -q '^pm uninstall org.dessert86.linux$' "$STATE/calls" || fail "Dessert Linux not uninstalled"
[ ! -e "$STATE/installed.org.dessert86.linux" ] || fail "still installed"
[ ! -e "$T/tmp/.dessert-app-dessert-linux.sha256" ] || fail "linux stamp kept"
[ ! -e "$T/tmp/.dessert-app-dessert-wayland.sha256" ] || fail "wayland stamp kept although the app is gone"
grep -q 'pm uninstall org.dessert86.linux (no longer shipped): Success' "$L" || fail "uninstall not logged"
! grep -q 'uninstall invalid\|uninstall.*scrcpy' "$STATE/calls" || fail "a shipped app was uninstalled"
grep -q '^pm install -r .*scrcpy.apk$' "$STATE/calls" || fail "shipped app not installed"
: > "$STATE/calls"
sh "$T/apps_install.sh" "$T/g" 3
! grep -q 'uninstall' "$STATE/calls" || fail "second run uninstalled again"
# Never installed by us (no stamp): left alone, even if installed.
: > "$STATE/installed.org.dessert86.wayland"; : > "$STATE/calls"
sh "$T/apps_install.sh" "$T/g" 3
! grep -q 'uninstall' "$STATE/calls" || fail "an app without our stamp was uninstalled"
# Still shipped (its APK in apps/): never uninstalled.
echo old > "$T/tmp/.dessert-app-dessert-wayland.sha256"; echo apk > "$T/g/apps/dessert-wayland.apk"; : > "$STATE/calls"
sh "$T/apps_install.sh" "$T/g" 3
! grep -q 'uninstall' "$STATE/calls" || fail "an app still in apps/ was uninstalled"
sh -n "$ROOT/usb/apps_install.sh"
! grep -q 'dessert_linux\|DESSERT_LINUX_RC\|LINUX_APPS' "$ROOT/usb/hook.sh" "$ROOT/usb/dessert.cfg" || fail "hook/cfg still wire Dessert Linux"
[ ! -e "$ROOT/usb/apps/dessert-linux.apk" ] && [ ! -e "$ROOT/usb/apps/dessert-wayland.apk" ] && [ ! -e "$ROOT/usb/linux" ] || fail "Dessert Linux files still shipped"
echo APPS_INSTALL_RETIRED_TEST_PASS
