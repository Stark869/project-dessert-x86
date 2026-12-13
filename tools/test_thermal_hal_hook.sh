#!/bin/sh
# THERMAL_HAL wiring in usb/hook.sh: on by default (also when dessert.cfg lacks the key), needs the binary, replaces Google's thermal-service rc only when selected.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0
bad() { echo "FAIL: $*"; fail=1; }

# the two functions, as hook.sh defines them
for f in dessert_thermal_hal_select dessert_thermal_hal_hide_google; do
  awk -v f="$f" '$0 ~ "^" f "\\(\\) \\{" { copy=1 } copy { print } copy && /^}/ { exit }' "$ROOT/usb/hook.sh"
done > "$T/fn.sh"
[ "$(grep -c '^dessert_thermal_hal_' "$T/fn.sh")" = 2 ] || { echo "FAIL: thermal HAL functions missing from hook.sh"; exit 1; }
. "$T/fn.sh"
log() { printf '%s\n' "$*" >> "$T/log"; }
mount() { printf 'mount %s\n' "$*" >> "$T/mounts"; [ "${FAIL_MOUNT:-0}" != 1 ]; }
hide() { ( cd "$T" && dessert_thermal_hal_hide_google "$1" ); }

reset() { rm -f "$T/log" "$T/mounts"; : > "$T/log"; : > "$T/mounts"; DESSERT_THERMAL_HAL_RC=stale; }
G=$T/dessert; mkdir -p "$G"

# 1. THERMAL_HAL=0: nothing selected, nothing mounted, said so
reset; THERMAL_HAL=0; dessert_thermal_hal_select; hide /new
[ -z "$DESSERT_THERMAL_HAL_RC" ] || bad "selected with THERMAL_HAL=0"
[ ! -s "$T/mounts" ] || bad "mounted with THERMAL_HAL=0"
grep -q 'Google.s (THERMAL_HAL=0)' "$T/log" || bad "no log line for THERMAL_HAL=0"
# unset (a laptop's dessert.cfg from before the key) with no binary: wants the open HAL, keeps Google's, loudly
reset; unset THERMAL_HAL; dessert_thermal_hal_select; hide /new
[ -z "$DESSERT_THERMAL_HAL_RC" ] && [ ! -s "$T/mounts" ] || bad "selected (unset) with no binary"
grep -q 'dessert/dessert_thermal_hal is missing' "$T/log" || bad "unset THERMAL_HAL did not default to the open HAL"

# 2. THERMAL_HAL=1 but no binary (or not executable): Google's HAL stays, loudly
reset; THERMAL_HAL=1; dessert_thermal_hal_select; hide /new
[ -z "$DESSERT_THERMAL_HAL_RC" ] && [ ! -s "$T/mounts" ] || bad "selected with no binary"
grep -q 'THERMAL_HAL=1 but dessert/dessert_thermal_hal is missing' "$T/log" || bad "no log line for the missing binary"
: > "$G/dessert_thermal_hal"; chmod 644 "$G/dessert_thermal_hal"
reset; dessert_thermal_hal_select
[ -z "$DESSERT_THERMAL_HAL_RC" ] || bad "selected a non-executable binary"

# 3. THERMAL_HAL=1 with the binary: service block with an explicit seclabel, Google's rc emptied
chmod 755 "$G/dessert_thermal_hal"
reset; dessert_thermal_hal_select
printf '%s\n' "$DESSERT_THERMAL_HAL_RC" > "$T/rc"
grep -q '^service dessert_thermal_hal /postinstall/dessert/dessert_thermal_hal$' "$T/rc" || bad "service line"
grep -q '^    seclabel u:r:hal_thermal_default:s0$' "$T/rc" || bad "no seclabel (init refuses an exec without a domain transition)"
grep -q '^    interface aidl android.hardware.thermal.IThermal/default$' "$T/rc" || bad "no interface line"
grep -q '^    user system$' "$T/rc" || bad "user"
! grep -q '\$' "$T/rc" || bad "a \$ in the rc text would be a property reference in init"
grep -q 'open dessert_thermal_hal selected (THERMAL_HAL=1)' "$T/log" || bad "no selection log line"
# unset with the binary: the open HAL too (the default)
reset; unset THERMAL_HAL; dessert_thermal_hal_select
[ -n "$DESSERT_THERMAL_HAL_RC" ] || bad "unset THERMAL_HAL did not select the open HAL"
grep -q 'open dessert_thermal_hal selected (THERMAL_HAL=unset, default 1)' "$T/log" || bad "no log line for the unset default"
THERMAL_HAL=1
# Google's rc is named after its HAL binary: .pixel up to build 16833189, .desktop since 17068098 (whose .desktop
# rc the old fixed name missed: both HALs registered, Google's won, boot 72). Whichever is there is emptied.
for name in pixel desktop; do
  R=$T/root-$name; mkdir -p "$R/vendor/etc/init"; : > "$R/vendor/etc/init/android.hardware.thermal-service.$name.rc"
  : > "$R/vendor/etc/init/thermal-symlinks-desktop.rc"
  reset; dessert_thermal_hal_select; hide "$R"
  grep -q "mount --bind /tmp/empty.rc $R/vendor/etc/init/android.hardware.thermal-service.$name.rc" "$T/mounts" || bad "Google's $name rc not emptied"
  [ "$(wc -l < "$T/mounts")" = 1 ] || bad "$name: something else was emptied too: $(cat "$T/mounts")"
  grep -q "Google's android.hardware.thermal-service.$name not started" "$T/log" || bad "no hide log line ($name)"
  ! grep -q 'cannot hide\|no Google thermal-service rc' "$T/log" || bad "$name: a failure was logged after a hide"
done
# no such rc at all (a renamed HAL again): said so, nothing mounted
R=$T/root-none; mkdir -p "$R/vendor/etc/init"
reset; dessert_thermal_hal_select; hide "$R"
[ ! -s "$T/mounts" ] || bad "mounted with no thermal-service rc"
grep -q 'no Google thermal-service rc found' "$T/log" || bad "missing rc not logged"

# 4. the hide mount fails: said so in the log
reset; dessert_thermal_hal_select; FAIL_MOUNT=1 hide "$T/root-desktop"; FAIL_MOUNT=0
grep -q 'cannot hide Google.s android.hardware.thermal-service.desktop.rc' "$T/log" || bad "failed hide not logged"

# 5. static wiring
grep -Eq '^THERMAL_HAL=1$' "$ROOT/usb/dessert.cfg" || bad "usb/dessert.cfg must carry an uncommented THERMAL_HAL=1 (the open HAL is the default)"
grep -Fq '$DESSERT_THERMAL_HAL_RC' "$ROOT/usb/hook.sh" || bad "dessert.rc heredoc does not include DESSERT_THERMAL_HAL_RC"
grep -Eq '^ *dessert_thermal_hal_select$' "$ROOT/usb/hook.sh" || bad "hook.sh never calls dessert_thermal_hal_select"
grep -Eq '^dessert_thermal_hal_hide_google /new$' "$ROOT/usb/hook.sh" || bad "hook.sh never calls dessert_thermal_hal_hide_google"
git -C "$ROOT" check-ignore -q usb/dessert_thermal_hal || bad "usb/dessert_thermal_hal (a build product) is not git-ignored"
for f in usb/install.sh tools/deploy_stick.sh tools/make_dessert86_image.sh tools/install_dualboot.sh; do
  grep -q dessert_thermal_hal "$ROOT/$f" || bad "$f does not ship dessert_thermal_hal"
done

[ $fail = 0 ] && echo "test_thermal_hal_hook: PASS"
exit $fail
