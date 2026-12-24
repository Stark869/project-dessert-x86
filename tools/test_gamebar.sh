#!/bin/sh
# Shell unit test of the Game Bar helper start: dessert_gamebar_rc in usb/hook.sh (between "# --- gamebar service" markers) and
# usb/gamebar_prep.sh with stub chown/setprop on a fake /data. The helper itself is tested in gamebar-app (sh gamebar-app/build.sh --test).
# Prints GAMEBAR_TEST_PASS.
set -u
HERE=$(cd "$(dirname "$0")" && pwd); U=$HERE/../usb
T=$(mktemp -d "${TMPDIR:-/tmp}/gamebar.XXXXXX"); trap 'rm -rf "$T"' EXIT
n=0; fails=0
ok()  { n=$((n+1)); echo "ok   $1"; }
bad() { n=$((n+1)); fails=$((fails+1)); echo "FAIL $1"; }
sed -n '/^# --- gamebar service/,/^# --- end gamebar service ---/p' "$U/hook.sh" > "$T/f.sh"; [ -s "$T/f.sh" ] || { echo "FAIL: no gamebar block in hook.sh"; exit 1; }
. "$T/f.sh"
log() { echo "$*" >> "$T/log"; }
N=5
G=$T/g; mkdir -p "$G/apps"; : > "$G/gamebar_prep.sh"

unset GAMEBAR; : > "$T/log"; dessert_gamebar_rc
[ -z "$DESSERT_GAMEBAR_RC" ] && [ -z "$DESSERT_GAMEBAR_START" ] && ok "no APK: no service" || bad "no APK: '$DESSERT_GAMEBAR_RC'"
echo apk > "$G/apps/dessert-gamebar.apk"; GAMEBAR=0; : > "$T/log"; dessert_gamebar_rc
[ -z "$DESSERT_GAMEBAR_RC" ] && grep -q 'GAMEBAR=0' "$T/log" && ok "GAMEBAR=0: no service, logged" || bad "GAMEBAR=0"
unset GAMEBAR; mv "$G/gamebar_prep.sh" "$T/x"; : > "$T/log"; dessert_gamebar_rc
[ -z "$DESSERT_GAMEBAR_RC" ] && ok "no gamebar_prep.sh: no service" || bad "no prep script"
mv "$T/x" "$G/gamebar_prep.sh"; : > "$T/log"; dessert_gamebar_rc
printf '%s\n' "$DESSERT_GAMEBAR_RC" > "$T/rc"
grep -q '^service dessert_gamebar_prep /postinstall/busybox sh /postinstall/dessert/gamebar_prep.sh /postinstall/dessert 5$' "$T/rc" \
  && grep -q '^service dessert_gamebar /system/bin/app_process -Djava.class.path=/data/dessert-gamebar/helper.apk /system/bin --nice-name=dessert_gamebar org.dessert86.gamebar.helper.HelperMain$' "$T/rc" \
  && ok "two services: prep and the helper from /data/dessert-gamebar/helper.apk" || bad "rc: $(cat "$T/rc")"
[ "$(grep -c '^service ' "$T/rc")" = 2 ] && [ "$(grep -c '^    seclabel ' "$T/rc")" = 2 ] && ok "each service has a seclabel" || bad "seclabels"
sed -n '/^service dessert_gamebar /,/^$/p' "$T/rc" > "$T/helper"
grep -q '^    user shell$' "$T/helper" && grep -q '^    group shell' "$T/helper" && ok "helper runs as user shell, group shell" || bad "helper user: $(cat "$T/helper")"
grep -q 'oneshot' "$T/helper" && bad "helper is oneshot (init would not restart it)" || ok "helper is not oneshot: init restarts it"
grep -q '^    disabled$' "$T/helper" && ok "helper disabled: started only by prep" || bad "helper not disabled"
sed -n '/^service dessert_gamebar_prep /,/^$/p' "$T/rc" > "$T/prep"
grep -q '^    user root$' "$T/prep" && grep -q '^    oneshot$' "$T/prep" && grep -q '^    disabled$' "$T/prep" && ok "prep: root, oneshot, disabled" || bad "prep: $(cat "$T/prep")"
grep -q '\$' "$T/rc" && bad "a \$ in the rc block (init reads it as a property)" || ok "no \$ in the rc block"
[ "$DESSERT_GAMEBAR_START" = "    start dessert_gamebar_prep" ] && ok "boot_completed starts prep" || bad "start: '$DESSERT_GAMEBAR_START'"
grep -q 'queued' "$T/log" && ok "one log line" || bad "log: $(cat "$T/log")"

# gamebar_prep.sh on a fake /data: stub chown and setprop record their calls.
B=$T/bin; mkdir -p "$B"
# As Dessert's BusyBox on Android (no /etc/passwd): numbers only, a name like root is "unknown user/group" (found in QEMU, 2026-12-24).
printf '#!/bin/sh\ncase "$1" in *[!0-9:]*) echo "chown: unknown user/group $1" >&2; exit 1;; esac\necho "chown $*" >> %s/calls\n' "$T" > "$B/chown"
printf '#!/bin/sh\necho "setprop $*" >> %s/calls\n' "$T" > "$B/setprop"
chmod +x "$B/chown" "$B/setprop"
prep() { : > "$T/calls"; PATH=$B:$PATH DESSERT_GAMEBAR_DIR=$T/data/dessert-gamebar sh "$U/gamebar_prep.sh" "$G" 7; }
D=$T/data/dessert-gamebar; mkdir -p "$T/data" "$G/logs/boot-7"
mode() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }
prep; r=$?
[ $r = 0 ] && cmp -s "$G/apps/dessert-gamebar.apk" "$D/helper.apk" && ok "prep copies the APK to helper.apk" || bad "copy: $r"
[ "$(mode "$D/helper.apk")" = 644 ] && [ "$(mode "$D")" = 755 ] && ok "helper.apk 0644 in a 0755 folder" || bad "modes: $(mode "$D/helper.apk") $(mode "$D")"
grep -q "chown 0:0 $D\$" "$T/calls" && grep -q "chown 0:0 $D/helper.apk\$" "$T/calls" && ok "folder and APK owned by root" || bad "chown: $(cat "$T/calls")"
grep -q '^setprop ctl.start dessert_gamebar$' "$T/calls" && ok "prep starts the helper" || bad "setprop: $(cat "$T/calls")"
[ ! -e "$D/helper.apk.new" ] && ok "no temporary file left" || bad "helper.apk.new left"
echo apk2 > "$G/apps/dessert-gamebar.apk"; chmod 0666 "$D/helper.apk"; prep
cmp -s "$G/apps/dessert-gamebar.apk" "$D/helper.apk" && [ "$(mode "$D/helper.apk")" = 644 ] && ok "a changed APK replaces helper.apk, mode reset" || bad "replace"
rm "$G/apps/dessert-gamebar.apk"; prep; r=$?
[ $r = 0 ] && ! grep -q setprop "$T/calls" && grep -q 'not started' "$G/logs/boot-7/gamebar.txt" && ok "APK gone: helper not started, logged" || bad "no apk: $r $(cat "$T/calls")"
echo apk3 > "$G/apps/dessert-gamebar.apk"; chmod 0000 "$G/apps/dessert-gamebar.apk"
prep 2>/dev/null; r=$?; chmod 0644 "$G/apps/dessert-gamebar.apk"
[ $r != 0 ] && ! grep -q setprop "$T/calls" && ok "copy fails: helper not started" || bad "copy fail: $r"

grep -q '^  dessert_gamebar_rc$' "$U/hook.sh" && grep -q '^\$DESSERT_GAMEBAR_RC$' "$U/hook.sh" && grep -q '^\$DESSERT_GAMEBAR_START$' "$U/hook.sh" \
  && ok "hook.sh: rc, dessert.rc and boot_completed start wired" || bad "hook wiring"
grep -q '^#GAMEBAR=1' "$U/dessert.cfg" && ok "dessert.cfg documents GAMEBAR" || bad "dessert.cfg"
sh -n "$U/gamebar_prep.sh" && ok "gamebar_prep.sh syntax" || bad "syntax"
echo "$n checks, $fails failed"; [ $fails = 0 ] && echo GAMEBAR_TEST_PASS || exit 1
