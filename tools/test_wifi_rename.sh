#!/bin/sh
# dessert_rename_wifi (usb/hwdetect.sh): the Marvell card's mlan0 becomes wlan0, and nothing else is touched. "ip" only writes down what it
# was asked.   sh tools/test_wifi_rename.sh
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/wifirename.XXXXXX"); trap 'rm -rf "$T"' EXIT
sed -n '/^dessert_rename_wifi() {/,/^}/p' "$ROOT/usb/hwdetect.sh" > "$T/f"; . "$T/f"
log() { echo "log $*"; }
ip() { echo "ip $*"; [ "${*#* name }" = "$*" ] || return $REFUSED; }
bad=0 n=0
t() { # NAME, wanted output, 1 = the name change is refused, interfaces...
  n=$((n+1)); _what=$1 _want=$2 REFUSED=$3; shift 3
  DESSERT_NET=$T/net$n; for _i in "$@"; do mkdir -p "$DESSERT_NET/$_i"; done
  _got=$(dessert_rename_wifi | tr '\n' ';')
  [ "$_got" = "$_want" ] || { bad=$((bad+1)); echo "FAIL $_what: $_got"; }
}
down='ip link set dev mlan0 down;ip link set dev mlan0 name wlan0;log hwdetect: Wi-Fi interface mlan0'
t "mlan0" "$down is wlan0 now;" 0 lo mlan0
t "refused" "$down cannot be renamed, Android will not see it;" 1 lo mlan0
t "wlan0 is there" "" 0 lo mlan0 wlan0
t "no Wi-Fi" "" 0 eth0 lo
sed -n '/^dessert_wait_devices() {/,/^}/p' "$ROOT/usb/hwdetect.sh" | grep -q dessert_rename_wifi || { bad=$((bad+1)); echo "FAIL nothing calls it"; }
[ $bad = 0 ] && echo "WIFI_RENAME_TEST_PASS ($n cases)" || exit 1
