#!/bin/sh
# Host test for the device name: hook.sh's "device name" part (DEVICE_MODEL: auto by default, maker and model from fake DMI
# folders) and usb/device_name.sh (sets Android's device_name unless it was renamed in Settings; `settings` is stubbed).
#   tools/test_device_name.sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
sed -n '/^# --- device name ---/,/^# --- end device name ---/p' "$ROOT/usb/hook.sh" > "$T/part.sh"
[ -s "$T/part.sh" ] || fail "no device name part in hook.sh"

# resolve VENDOR PRODUCT VERSION [DEVICE_MODEL setting: "unset" or KEY=value] -> the name hook.sh uses
resolve() {
  d=$T/dmi; rm -rf "$d"; mkdir -p "$d"
  printf '%s\n' "$1" > "$d/sys_vendor"; printf '%s\n' "$2" > "$d/product_name"; printf '%s\n' "$3" > "$d/product_version"
  ( log() { :; }; DESSERT_DMI_DIR=$d
    case "${4:-unset}" in unset) unset DEVICE_MODEL ;; *) eval "${4}" ;; esac
    . "$T/part.sh"; printf '%s' "$DEVICE_MODEL" )
}
check() { # WANT VENDOR PRODUCT VERSION [SETTING]
  got=$(resolve "$2" "$3" "$4" "${5:-unset}")
  [ "$got" = "$1" ] || fail "($2 | $3 | $4 | ${5:-unset}) gave '$got', want '$1'"
}
check "Dell Latitude 7320 Detachable"       "Dell Inc."                 "Latitude 7320 Detachable" "1.0"
check "Lenovo ThinkPad X1 Carbon Gen 9"     "LENOVO"                    "20XW0026GE"               "ThinkPad X1 Carbon Gen 9"
check "Lenovo 20XW0026GE"                   "LENOVO"                    "20XW0026GE"               "None"
check "HP EliteBook 840 G7 Notebook PC"     "HP"                        "HP EliteBook 840 G7 Notebook PC" ""
check "ASUS Zenbook UX425EA"                "ASUSTeK COMPUTER INC."     "Zenbook UX425EA"          "1.0"
check "Microsoft Surface Laptop 7"          "Microsoft Corporation"     "Surface Laptop 7"         "1"
check "Framework Laptop 13 Intel Core Ultra" "Framework"                "Laptop 13 (Intel Core Ultra Series 1)" "A6"
check "Acme Computers Book 3"               "Acme Computers, Inc."      "Book 3"                   ""
check "Laptop X"                            "To be filled by O.E.M."    "Laptop X"                 ""
check ""                                    "To be filled by O.E.M."    "To be filled by O.E.M."   "To be filled by O.E.M."
check "Dell Latitude 7320 Detachable"       "Dell Inc."                 "Latitude 7320 Detachable" "" "DEVICE_MODEL=auto"
check ""                                    "Dell Inc."                 "Latitude 7320 Detachable" "" "DEVICE_MODEL="
check "My Laptop"                           "Dell Inc."                 "Latitude 7320 Detachable" "" "DEVICE_MODEL='My Laptop'"
check "Bad name here"                       "Dell Inc."                 "Latitude 7320 Detachable" "" "DEVICE_MODEL='Bad \"name\" here'"

# usb/device_name.sh against a stub `settings` (its value in $T/cur)
mkdir -p "$T/bin"
cat > "$T/bin/settings" <<'E'
#!/bin/sh
case "$1 $2 $3" in
  "get global device_name") cat "$STUB_CUR" ;;
  "put global device_name") printf '%s\n' "$4" > "$STUB_CUR" ;;
  *) exit 1 ;;
esac
E
chmod 755 "$T/bin/settings"
run() { # CURRENT LAST -> device_name after one run with NAME "Dell Latitude 7320 Detachable"
  printf '%s\n' "$1" > "$T/cur"; if [ -n "$2" ]; then printf '%s\n' "$2" > "$T/state"; else rm -f "$T/state"; fi
  PATH=$T/bin:$PATH STUB_CUR=$T/cur DESSERT_DEVNAME_WAIT=0 sh "$ROOT/usb/device_name.sh" "Dell Latitude 7320 Detachable" \
    "ASUS Googlebook 14" "$T/state" "$T/log"
  cat "$T/cur"
}
[ "$(run null '')" = "Dell Latitude 7320 Detachable" ]                         || fail "null not replaced"
[ "$(run 'ASUS Googlebook 14' '')" = "Dell Latitude 7320 Detachable" ]         || fail "Google's name not replaced"
[ "$(run 'Old Name' 'Old Name')" = "Dell Latitude 7320 Detachable" ]           || fail "our previous name not replaced"
[ "$(run "David's tablet" 'Old Name')" = "David's tablet" ]                    || fail "a name set in Settings was replaced"
[ "$(run "David's tablet" '')" = "David's tablet" ]                            || fail "a name set in Settings was replaced (no state)"
run 'Dell Latitude 7320 Detachable' '' > /dev/null
[ "$(cat "$T/state")" = "Dell Latitude 7320 Detachable" ]                      || fail "state not recorded when already set"
printf '%s\n' null > "$T/cur"
PATH=$T/bin:$PATH STUB_CUR=$T/cur DESSERT_DEVNAME_WAIT=0 sh "$ROOT/usb/device_name.sh" "" "ASUS Googlebook 14" "$T/state" "$T/log"
[ "$(cat "$T/cur")" = null ]                                                   || fail "an empty name changed device_name"

# hook.sh: the service runs the script, and the name is resolved before dessert.rc is written
grep -q 'service dessert_devname /system/bin/sh /postinstall/dessert/device_name.sh "\$DEVICE_MODEL"' "$ROOT/usb/hook.sh" \
  || fail "dessert_devname does not run device_name.sh"
[ "$(grep -n '^# --- end device name ---' "$ROOT/usb/hook.sh" | cut -d: -f1)" -lt "$(grep -n 'cat > /tmp/sysinit/dessert.rc' "$ROOT/usb/hook.sh" | cut -d: -f1)" ] \
  || fail "DEVICE_MODEL is resolved after dessert.rc is written"
for f in usb/install.sh tools/make_dessert86_image.sh tools/install_dualboot.sh tools/deploy_stick.sh tools/build_windows.py; do
  grep -q 'device_name.sh' "$ROOT/$f" || fail "device_name.sh missing from $f"
done
sh -n "$ROOT/usb/device_name.sh"
echo "test_device_name: PASS"
