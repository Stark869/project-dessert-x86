#!/bin/sh
# Host test for LOGIN_ON_MONITOR (the PIN page on a monitor without copy protection): hook.sh dessert_login_on_monitor, usb/patched/sysui-login.patch
# and the wiring, on a stand-in for SystemUI. With Google's SystemUITitan.apk as $1 (or in $DESSERT_SYSUI) the real patch is applied and
# checked too. Prints LOGIN_ON_MONITOR_TEST_PASS. The whole thing: tools/qemu_login_monitor_test.py.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd); H=$ROOT/usb/hook.sh; C=$ROOT/usb/dessert.cfg; P=$ROOT/usb/patched/sysui-login.patch
T=$(mktemp -d "${TMPDIR:-/tmp}/login.XXXXXX"); trap 'rm -rf "$T"' EXIT
FAILS=0; check() { if eval "$2"; then echo "ok - $1"; else echo "FAIL: $1"; [ -f "$T/log" ] && sed 's/^/   | /' "$T/log"; FAILS=$((FAILS + 1)); fi; }
hash() { sha256sum "$1" | cut -d' ' -f1; }
A=$T/new/system_ext/app/S.apk
printf '#!/bin/sh\necho mount "$@" >> %s/calls\n[ -e %s/nomount ] && exit 1\ncp -p "$2" "$3"\n' "$T" "$T" > "$T/mount"; chmod +x "$T/mount"
mk() { rm -rf "$T/g" "$T/tmp" "$T/log" "$T/calls" "$T/nomount" "$T/new"; mkdir -p "$T/g/patched" "$T/tmp" "${A%/*}"; : > "$T/calls"
  printf 'abcdefghijklmnopqrstuvwxyz' > "$A"; cp "$A" "$T/want"; printf 'X\000%%Y' | dd of="$T/want" bs=1 seek=4 conv=notrunc 2>/dev/null; touch -d 2009-01-01 "$A"
  printf '# test\norig %s\nnew %s\nat 4 \\130\\000\nat 6 \\045\\131\n' "$(hash "$A")" "$(hash "$T/want")" > "$T/g/patched/sysui-login.patch"; }
run() { (G=$T/g; NEWROOT=$T/new; DESSERT_LOGIN_TMP=$T/tmp; DESSERT_MOUNT=$T/mount; log() { echo "$*" >> "$T/log"; }
  eval "$(sed -n '/^dessert_login_on_monitor() {/,/^}$/p' "$H")"
  [ -z "$1" ] || LOGIN_ON_MONITOR=$1; dessert_login_on_monitor "$A"; printf '%s' "$DESSERT_LOGIN_RC" > "$T/rc"); }
same() { [ "$(cat "$A")" = abcdefghijklmnopqrstuvwxyz ] && [ ! -s "$T/rc" ] && [ ! -e "$T/tmp/dessert_sysui.apk" ]; }

mk; run ''; check "on by default: the patched copy is bound" "cmp -s '$A' '$T/want' && grep -q '^mount --bind' '$T/calls' && grep -q 'SystemUI patched' '$T/log'"
check "the app keeps its date" "[ \$(date -r '$A' +%Y) = 2009 ]"
check "the copy gets its SELinux label, by its path in Android" "[ \"\$(cat '$T/rc')\" = '    restorecon /system_ext/app/S.apk' ]"
mk; run 0; check "off with 0" "same && [ ! -s '$T/calls' ]"
mk; printf z >> "$A"; cp "$A" "$T/v0"; run ''; check "another Google build: untouched, and the log says so" "cmp -s '$A' '$T/v0' && [ ! -s '$T/calls' ] && [ ! -s '$T/rc' ] && grep -q 'NOT patched' '$T/log'"
mk; sed -i 's/^at 4/at 5/' "$T/g/patched/sysui-login.patch"; run ''; check "a result that is not the expected one is never used" "same && [ ! -s '$T/calls' ] && grep -q FAILED '$T/log'"
mk; : > "$T/nomount"; run ''; check "the bind fails: Google's app stays, the memory is given back" "same && grep -q 'bind FAILED' '$T/log'"
mk; rm "$T/g/patched/sysui-login.patch"; run ''; check "no patch on the disk: Google's app stays" "same && grep -q missing '$T/log'"

V=${1:-${DESSERT_SYSUI:-}}
if [ -n "$V" ]; then
  mk; cp "$P" "$T/g/patched/"; cp "$V" "$A"; run ''; check "Google's SystemUI: the shipped patch applies" "[ \$(hash '$A') = \$(sed -n 's/^new //p' '$P') ]"
  mkdir "$T/again"; python3 -I "$ROOT/tools/patch_sysui_login.py" "$V" "$T/again" > /dev/null
  check "the shipped patch is what tools/patch_sysui_login.py makes" "cmp -s '$P' '$T/again/sysui-login.patch'"
  check "a patched app is refused by the patch maker" "! python3 -I '$ROOT/tools/patch_sysui_login.py' '$A' '$T/again' > /dev/null 2>&1"
else echo "skip - no SystemUI given: the real patch is not applied here"; fi

check "hook: called with SystemUI's path" "grep -q '^dessert_login_on_monitor \${NEWROOT:-/new}/system_ext/priv-app/SystemUITitan/SystemUITitan.apk\$' '$H'"
check "hook: its line is in on early-init" "sed -n '/^on early-init/,/^\$/p' '$H' | grep -qx '\$DESSERT_LOGIN_RC'"
opt() { sed -n '/^#@option LOGIN_ON_MONITOR$/,/^#LOGIN/p' "$C"; }
check "dessert.cfg: on by default, and says what it costs" "opt | grep -qx '#@default 1' && opt | grep -q '^#@help .*screenshot' && ! grep -q '^LOGIN_ON_MONITOR' '$C'"
check "sh -n" "sh -n '$H'"
[ $FAILS = 0 ] && { echo LOGIN_ON_MONITOR_TEST_PASS; exit 0; }
echo "$FAILS FAILED"; exit 1
