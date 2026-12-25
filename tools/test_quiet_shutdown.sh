#!/bin/sh
# usb/optimize.sh dessert_quiet_shutdown: with "Legacy boot screen" off, the text console is black on black once Android runs.
ROOT=$(cd "$(dirname "$0")/.." && pwd); T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; FAILS=0
check() { if sh -c "$2"; then echo "ok   $1"; else echo "FAIL $1"; FAILS=$((FAILS + 1)); fi; }
sed -n '/^# --- quiet shutdown/,/^# --- end quiet shutdown/p' "$ROOT/usb/optimize.sh" > "$T/f.sh"
run() { : > "$T/tty"; P=$1 TTY1=$T/tty sh -c 'getprop() { [ "$1" = ro.dessert.legacy_boot_screen ] && echo "$P"; }; . "$0"; dessert_quiet_shutdown' "$T/f.sh"; }
check "the function exists and runs at boot" "[ -s '$T/f.sh' ] && grep -qx 'dessert_quiet_shutdown' '$ROOT/usb/optimize.sh'"
check "hook.sh passes the switch on, only when it is off" "grep -qF '[ \"\${LEGACY_BOOT_SCREEN:-1}\" = 0 ] && echo \"ro.dessert.legacy_boot_screen=0\"' '$ROOT/usb/hook.sh'"
run ""; check "default: the console is left alone" "[ ! -s '$T/tty' ]"
run 0; check "off: the default text colour is black on black, the screen is cleared, the cursor hidden" \
  "grep -aqF '[0;30;40m' '$T/tty' && grep -aqF '[8]' '$T/tty' && grep -aqF '[2J' '$T/tty' && grep -aqF '[?25l' '$T/tty'"
# The palette (ESC]P) does nothing while Android owns the display (seen in tools/qemu_selinux_test.py, which looks at the real screen).
check "off: the palette is not relied on" "! grep -aqF ']P' '$T/tty'"
[ $FAILS = 0 ] && { echo QUIET_SHUTDOWN_TEST_PASS; exit 0; }; echo "$FAILS FAILED"; exit 1
