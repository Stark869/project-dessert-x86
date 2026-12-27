#!/system/bin/sh
# Uninstall maker apps whose image folder hook.sh hid (ASUS_APPS, dessert_oem_app_dirs) but that Play had already updated into /data:
# with the stub gone, Android keeps that copy as an ordinary app (MyASUS on a Samsung Galaxy Book4 Pro, 2026-12-21). Copies still on a
# system partition, and packages that are not installed, are left alone. Promoted apps Play installed earlier are the user's to keep.
# Usage: oem_apps.sh LOG [PACKAGE...]. Run by the hook's dessert_oem_apps service at boot_completed; tested by tools/test_oem_apps.sh.
LOG=${1:-/dev/null}; shift
[ $# -gt 0 ] || exit 0
exec >> "$LOG" 2>&1
echo "$(date) oem_apps: $*"
for p in "$@"; do
  case $p in com.asus.*) ;; *) continue ;; esac   # only the maker apps; the Play Auto Install marker has no /data copy
  path=$(pm path "$p" 2>/dev/null | sed -n 's/^package://p' | head -n 1)
  case $path in
    '') echo "$p: not installed" ;;
    /product/*|/system/*|/system_ext/*|/vendor/*) echo "$p: still on the system image ($path), left alone" ;;
    *) echo "$p: uninstall $path: $(pm uninstall "$p" 2>&1)" ;;
  esac
done
exit 0
