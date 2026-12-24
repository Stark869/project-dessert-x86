#!/bin/sh
# usb/install.sh confirm_disk (the disk's serial number before anything is written): a typo asks again, only the exact serial goes on
# (issue 171). Fake screen and keyboard, nothing is written anywhere. Prints INSTALL_CONFIRM_TEST_PASS.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd); I=$ROOT/usb/install.sh
T=$(mktemp -d "${TMPDIR:-/tmp}/confirm.XXXXXX"); trap 'rm -rf "$T"' EXIT
sed -n '/^confirm_disk() {/,/^}$/p' "$I" | sed "s#/proc/cmdline#$T/cmdline#" > "$T/fn.sh"; [ -s "$T/fn.sh" ] || { echo "FAIL: confirm_disk not found"; exit 1; }
FAILS=0; ok() { echo "ok - $1"; }; bad() { echo "FAIL: $1"; sed 's/^/   | /' "$T/out"; FAILS=$((FAILS + 1)); }
try() { # NAME WANT(go|stop) ASKED MODE LINE...: the typed lines; ASKED = how many questions
  _n=$1 _w=$2 _a=$3 _m=$4; shift 4; for _l in "$@"; do printf '%s\n' "$_l"; done > "$T/keys"
  (
    SERIAL=S6XSNE0R512345abc; TD=/dev/nvme0n1
    say() { echo "$*"; }; ask() { REPLY=; read -r REPLY; echo "ASK $1"; }; halt_here() { echo "HALT $1"; exit 3; }
    . "$T/fn.sh"; confirm_disk "serial> " $_m < "$T/keys"; echo GO
  ) > "$T/out" 2>&1
  _g=stop; grep -qx GO "$T/out" && _g=go
  if [ $_g = "$_w" ] && [ "$(grep -c '^ASK' "$T/out")" = "$_a" ] && { [ $_g = go ] || grep -q '^HALT Cancelled. Nothing was written' "$T/out"; }; then ok "$_n"; else bad "$_n (got $_g)"; fi
}
has() { if grep -q "$2" "$T/out"; then ok "$1"; else bad "$1"; fi; }
S=S6XSNE0R512345abc; : > "$T/cmdline"
try "the exact serial goes on" go 1 '' $S
try "a typo asks again, then the serial goes on" go 2 '' S6XSNE0R512345ab $S; has "the hint counts the characters" 'typed 16 characters, the serial number has 17'
try "capital letters are not ignored" go 2 '' s6xsne0r512345ABC $S; has "the hint names the capital letters" 'capital and small letters'
try "many typos never go on" stop 5 '' a b c d ''
try "an empty line cancels" stop 1 '' ''
try "no cancels" stop 1 '' no
try "end of input cancels" stop 1 ''
try "a full erase does not take yes" stop 2 '' yes ''
try "a full erase does not take ERASE" stop 2 '' ERASE ''
try "dual-boot takes yes" go 1 yes YES
try "dual-boot asks again after a typo" go 2 yes yess yes
echo "quiet dessert_install_confirm=wrong-serial x" > "$T/cmdline"; try "command line (QEMU): a wrong serial gets one try" stop 0 '' $S
echo "quiet dessert_install_confirm=$S x" > "$T/cmdline"; try "command line (QEMU): the serial goes on" go 0 ''
[ "$(grep -c '^ *confirm_disk "' "$I")" = 2 ] && ok "both install modes ask through it" || { : > "$T/out"; bad "calls in install.sh"; }
[ $FAILS = 0 ] && { echo INSTALL_CONFIRM_TEST_PASS; exit 0; }
echo "$FAILS FAILED"; exit 1
