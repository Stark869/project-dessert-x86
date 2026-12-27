#!/bin/sh
# Shell unit test of the GPS wiring in usb/hook.sh (dessert_gps_select, dessert_gps_mounts, between "# --- gps service" markers) with
# mount stubs on a fake root: when the service is queued, its dessert.rc block, the VINTF declaration and the GPS feature lines.
# The Binder side runs in modem/qemu_test.sh. Prints GPS_TEST_PASS.
set -u
HERE=$(cd "$(dirname "$0")" && pwd); U=$HERE/../usb; M=$HERE/../modem
T=$(mktemp -d "${TMPDIR:-/tmp}/gps.XXXXXX"); trap 'rm -rf "$T"' EXIT
n=0; fails=0
ok()  { n=$((n+1)); echo "ok   $1"; }
bad() { n=$((n+1)); fails=$((fails+1)); echo "FAIL $1"; }
sed -n '/^# --- gps service/,/^# --- end gps service ---/p' "$U/hook.sh" > "$T/f.sh"; [ -s "$T/f.sh" ] || { echo "FAIL: no gps block"; exit 1; }
. "$T/f.sh"
log() { echo "$*" >> "$T/log"; }
# mount stubs: a tmpfs empties the folder, a bind copies the file over the target
mount() {
  echo "mount $*" >> "$T/mounts"
  case "$1" in -t) eval "_d=\${$#}"; [ "${MOUNTFAIL:-}" = tmpfs ] && return 1; rm -rf "$_d"; mkdir -p "$_d" ;; --bind) cp "$2" "$3" ;; esac
}
umount() { echo "umount $*" >> "$T/mounts"; }
G=$T/g; mkdir -p "$G/modem"; printf '#!/bin/sh\n' > "$G/modem/dessert_modemd"; cp "$G/modem/dessert_modemd" "$G/modem/dessert_gnss"; chmod +x "$G/modem/"*
FEAT_GOOGLE='<?xml version="1.0" encoding="utf-8"?>
<permissions>
    <feature name="android.hardware.location" />
    <feature name="android.hardware.location.network" />

    <!-- AL is not designed to have GPS support by default -->
    <unavailable-feature name="android.hardware.location.gps" />

</permissions>'
root() { # fresh fake root with Google's layout; $1 = features.xml text
  rm -rf "$T/r" "$T/st" "$T/st.features.xml" "$T/log" "$T/mounts"; : > "$T/log"; : > "$T/mounts"
  mkdir -p "$T/r/vendor/etc/vintf/manifest" "$T/r/system/etc/permissions"
  echo '<manifest/>' > "$T/r/vendor/etc/vintf/manifest/android.hardware.thermal-service.desktop.xml"
  echo '<manifest/>' > "$T/r/vendor/etc/vintf/manifest/hwc3-drm.xml"
  printf '%s\n' "$1" > "$T/r/system/etc/permissions/features.xml"
}

unset DESSERT_WWAN_MODEM GPS; : > "$T/log"; dessert_gps_select
[ -z "$DESSERT_GPS_RC" ] && [ ! -s "$T/log" ] && ok "no modem: no service, nothing logged" || bad "no modem: '$DESSERT_GPS_RC'"
DESSERT_WWAN_MODEM=413c:81d7; GPS=0; dessert_gps_select; [ -z "$DESSERT_GPS_RC" ] && grep -q 'GPS=0' "$T/log" && ok "GPS=0: no service, logged" || bad "GPS=0"
unset GPS; mv "$G/modem/dessert_gnss" "$T/x"; : > "$T/log"; dessert_gps_select
[ -z "$DESSERT_GPS_RC" ] && grep -q 'missing' "$T/log" && ok "binary missing: no service, logged" || bad "missing binary"
mv "$T/x" "$G/modem/dessert_gnss"; : > "$T/log"; dessert_gps_select
printf '%s\n' "$DESSERT_GPS_RC" > "$T/rc"
grep -q '^service dessert_modemd /postinstall/dessert/modem/dessert_modemd$' "$T/rc" && grep -q '^service dessert_gnss /postinstall/dessert/modem/dessert_gnss$' "$T/rc" \
  && ok "modem: both services in dessert.rc" || bad "rc: $(cat "$T/rc")"
[ "$(grep -c '^    seclabel ' "$T/rc")" = 2 ] && grep -q 'seclabel u:r:hal_gnss_default:s0' "$T/rc" && ok "each service has a seclabel, the HAL hal_gnss_default" || bad "seclabels"
grep -q '^    socket pc_modemd stream 0660 root system$' "$T/rc" && ok "init makes the daemon's socket (group system, for the HAL)" || bad "socket"
grep -q '^    interface aidl android.hardware.gnss.IGnss/default$' "$T/rc" && ok "HAL declares its AIDL interface" || bad "interface"
grep -q '^    setprop persist.sys.pc.modem.enabled false$' "$T/rc" && ok "mobile data forced off" || bad "data off"
grep -q '\$' "$T/rc" && bad "a \$ in the rc block (init reads it as a property)" || ok "no \$ in the rc block"
grep -q '^on \|^service ' "$T/rc" && ! grep -v '^#' "$T/rc" | grep -q '^[^ os]' && ok "rc block is only sections and indented commands" || bad "rc layout"

root "$FEAT_GOOGLE"; dessert_gps_mounts "$T/r" "$T/st"
V=$T/r/vendor/etc/vintf/manifest
[ -f "$V/dessert-gnss.xml" ] && [ -f "$V/hwc3-drm.xml" ] && [ -f "$V/android.hardware.thermal-service.desktop.xml" ] && ok "vintf: dessert-gnss.xml added, Google's fragments kept" || bad "vintf: $(ls "$V")"
python3 -c "import sys,xml.etree.ElementTree as E; h=E.parse(sys.argv[1]).getroot().find('hal'); assert h.get('format')=='aidl' and h.findtext('name')=='android.hardware.gnss' and h.findtext('version')=='6' and h.findtext('fqname')=='IGnss/default'" "$V/dessert-gnss.xml" \
  && ok "dessert-gnss.xml: AIDL android.hardware.gnss version 6, IGnss/default" || bad "dessert-gnss.xml content"
F=$T/r/system/etc/permissions/features.xml
grep -q '<feature name="android.hardware.location.gps" />' "$F" && ! grep -q 'unavailable-feature name="android.hardware.location.gps"' "$F" && python3 -c "import sys,xml.etree.ElementTree as E; E.parse(sys.argv[1])" "$F" \
  && ok "Google's features.xml: GPS unavailable -> available, still valid XML" || bad "features: $(cat "$F")"
grep -q 'version 6 declared.*GPS feature on' "$T/log" && ok "one log line" || bad "log: $(cat "$T/log")"
root '<permissions>
    <feature name="android.hardware.location" />
</permissions>'; dessert_gps_mounts "$T/r" "$T/st"
grep -q '<feature name="android.hardware.location.gps" />' "$F" && python3 -c "import sys,xml.etree.ElementTree as E; E.parse(sys.argv[1])" "$F" && grep -q 'GPS feature added' "$T/log" \
  && ok "features.xml without the line: GPS feature added" || bad "added: $(cat "$F")"
root "$FEAT_GOOGLE"; MOUNTFAIL=tmpfs dessert_gps_mounts "$T/r" "$T/st"; r=$?
[ $r = 1 ] && grep -q 'NOT declared' "$T/log" && grep -q 'unavailable-feature' "$F" && ok "tmpfs fails: logged, GPS feature left off" || bad "tmpfs fail: $r $(cat "$T/log")"
DESSERT_GPS_RC=; root "$FEAT_GOOGLE"; dessert_gps_mounts "$T/r" "$T/st"; [ ! -s "$T/mounts" ] && ok "no service: nothing mounted" || bad "mounted without service"

grep -q '^  dessert_gps_select$' "$U/hook.sh" && grep -q '^\$DESSERT_GPS_RC$' "$U/hook.sh" && grep -q '^dessert_gps_mounts /new$' "$U/hook.sh" && ok "hook.sh: select, dessert.rc, mounts wired" || bad "hook wiring"
grep -q 'DESSERT_WWAN_MODEM=' "$U/hwdetect.sh" && ok "hwdetect.sh sets DESSERT_WWAN_MODEM" || bad "hwdetect DESSERT_WWAN_MODEM"
[ -x "$U/modem/dessert_modemd" ] && [ -x "$U/modem/dessert_gnss" ] && ok "usb/modem has both binaries" || bad "usb/modem binaries"
grep -q 'Apache License' "$M/capiva/LICENSE" && [ -s "$M/capiva/ORIGIN" ] && ok "CapivaOS licence and origin kept" || bad "licence"
echo "$n checks, $fails failed"; [ $fails = 0 ] && echo GPS_TEST_PASS || exit 1
