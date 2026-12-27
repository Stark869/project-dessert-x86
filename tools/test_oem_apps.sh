#!/bin/sh
# Host test for dessert_oem_app_dirs in usb/hook.sh (ASUS_APPS, PROMO_APPS) and usb/oem_apps.sh (uninstalls a MyASUS that Play had put in /data).
#   tools/test_oem_apps.sh
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail() { echo "test_oem_apps: FAIL: $*" >&2; exit 1; }
for fn in dessert_dmi dessert_oem_app_dirs; do
  awk -v fn="$fn" '$0 ~ "^" fn "\\(\\)" { emit=1 } emit { print } emit && /^}/ { exit }' "$ROOT/usb/hook.sh" > "$T/$fn.sh"
  [ -s "$T/$fn.sh" ] || fail "$fn not found in hook.sh"
  cat "$T/$fn.sh" >> "$T/f.sh"
done
. "$T/f.sh"
R=$T/new
mkdir -p "$R/product/priv-app/MyAsusStub" "$R/product/priv-app/AsusRepairGetInfoStub" "$R/product/app/Preloads_v1.0_20260327_RC00" \
  "$R/product/priv-app/Phonesky" "$T/dmi"
export DESSERT_DMI_DIR=$T/dmi
run() { # VENDOR: prints the packages to hide, space-separated
  printf '%s\n' "$1" > "$T/dmi/sys_vendor"
  dessert_oem_app_dirs "$R" | awk '{ print $2 }' | tr '\n' ' ' | sed 's/ $//'
}
unset ASUS_APPS PROMO_APPS || true
[ "$(run 'SAMSUNG ELECTRONICS CO., LTD.')" = "com.asus.chromebook.myasus com.asus.chromebook.repairgetinfo" ] || fail "Samsung, defaults: $(run 'SAMSUNG ELECTRONICS CO., LTD.')"
[ -z "$(run 'ASUSTeK COMPUTER INC.')" ] || fail "ASUS, defaults: $(run 'ASUSTeK COMPUTER INC.')"
dessert_oem_app_dirs "$R" | grep -q "^$R/product/priv-app/Phonesky" && fail "Play Store hidden"
ASUS_APPS=1; [ -z "$(run 'Dell Inc.')" ] || fail "ASUS_APPS=1 on Dell"
ASUS_APPS=0; [ "$(run 'ASUSTeK COMPUTER INC.')" = "com.asus.chromebook.myasus com.asus.chromebook.repairgetinfo" ] || fail "ASUS_APPS=0 on ASUS"
ASUS_APPS=auto PROMO_APPS=0
[ "$(run 'ASUSTeK COMPUTER INC.')" = "android.autoinstalls.config.google.desktop" ] || fail "PROMO_APPS=0 on ASUS: $(run 'ASUSTeK COMPUTER INC.')"
d=$(dessert_oem_app_dirs "$R" | sed -n 's/ android.autoinstalls.*//p')
[ "$d" = "$R/product/app/Preloads_v1.0_20260327_RC00" ] || fail "Preloads dir: $d"
rm -rf "$R/product/priv-app/MyAsusStub" "$R/product/priv-app/AsusRepairGetInfoStub" "$R/product/app/Preloads_v1.0_20260327_RC00"
[ -z "$(run 'HP')" ] || fail "a Google build without the stubs"

# oem_apps.sh with a fake pm
mkdir -p "$T/bin"
cat > "$T/bin/pm" <<'PM'
#!/bin/sh
case "$1 $2" in
  "path com.asus.chromebook.myasus") echo "package:/data/app/~~x==/com.asus.chromebook.myasus-y==/base.apk" ;;
  "path com.asus.chromebook.repairgetinfo") echo "package:/product/priv-app/AsusRepairGetInfoStub/AsusRepairGetInfoStub.apk" ;;
  "path "*) ;;
  "uninstall "*) echo "$2" >> "$T/uninstalled"; echo Success ;;
esac
PM
chmod +x "$T/bin/pm"
export T PATH="$T/bin:$PATH"
sh "$ROOT/usb/oem_apps.sh" "$T/log" com.asus.chromebook.myasus com.asus.chromebook.repairgetinfo android.autoinstalls.config.google.desktop com.asus.gone
[ "$(cat "$T/uninstalled")" = com.asus.chromebook.myasus ] || fail "uninstalled: $(cat "$T/uninstalled" 2>/dev/null)"
grep -q "repairgetinfo: still on the system image" "$T/log" || fail "system copy not reported"
grep -q "com.asus.gone: not installed" "$T/log" || fail "missing package not reported"
rm -f "$T/uninstalled"; sh "$ROOT/usb/oem_apps.sh" "$T/log2"
[ ! -e "$T/uninstalled" ] && [ ! -e "$T/log2" ] || fail "ran without packages"
echo OEM_APPS_TEST_PASS
