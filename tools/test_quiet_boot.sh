#!/bin/sh
# test_quiet_boot.sh: "Legacy boot screen" off is honoured when a start reaches early_patch.sh, wherever dessert.cfg has the setting. The Toolbox
# appends it at the end, after the line that sources early_patch.sh, so the shell variable is not set there yet (issue 168).
# The whole thing on a screen: tools/qemu_quiet_boot_test.py.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd); T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
sed -n '/^dessert_quiet_console() {/,/^}/p' "$ROOT/usb/early_patch.sh" > "$T/f"
grep -q 'printf' "$T/f" || { echo "FAIL: dessert_quiet_console not found"; exit 1; }
# the test is not PID 1, and must not touch this machine's console
sed -i 's/\[ "\$\$" = 1 \]/true/; s#/dev/tty1#"$TTY"#; s#/sys/class/graphics/fbcon/cursor_blink#"$BLINK"#' "$T/f"
n=0
t() { # NAME WANT(quiet|text) CFG
  printf "$3" > "$T/dessert.cfg"; : > "$T/tty"
  G=$T TTY=$T/tty BLINK=$T/blink LEGACY_BOOT_SCREEN= sh -c 'log() { :; }; . "$1/f"; dessert_quiet_console' x "$T"
  got=text; [ ! -s "$T/tty" ] || got=quiet
  [ $got = "$2" ] || { echo "FAIL: $1: $got, wanted $2"; exit 1; }
  echo "ok   $1"; n=$((n+1))
}
S='[ -f x ] \&\& . early_patch.sh'
t "set by the Toolbox at the end of the file" quiet "#LEGACY_BOOT_SCREEN=1\n$S\nFOO=1\nLEGACY_BOOT_SCREEN=0\n"
t "set before the line that runs early_patch.sh" quiet "LEGACY_BOOT_SCREEN=0\n$S\n"
t "the last value counts: on again" text "LEGACY_BOOT_SCREEN=0\n$S\nLEGACY_BOOT_SCREEN=1\n"
t "not set: the default, text" text "#LEGACY_BOOT_SCREEN=1\n$S\n"
t "an empty file" text ""
ST="$ROOT/usb/stage0_init.sh"
[ "$(sed '1,/^node() {/d' "$ST" | grep -v '^\s*\[ -e' | grep -c 'mknod')" = 0 ] && grep -q '^  \[ -e "$2" \] || mknod .* 2>/dev/null$' "$ST" || { echo "FAIL: stage0's mknod may print on the screen"; exit 1; }
echo "QUIET_BOOT_TEST_PASS ($n cases)"
