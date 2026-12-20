#!/bin/sh
# super.layout must reach stage0 with LF line ends. Built on Windows it had CRLF: the partition size became "2221608\r", Google's
# dmctl refused it (rc=234) and vold rebooted ("could not find logical partition system_a"; Galaxy Book4 Pro, 2026-12-20).
#   sh tools/test_super_layout.sh        (needs python3; no root)
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/superlayout.XXXXXX"); trap 'rm -rf "$T"' EXIT
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails+1)); }
CR=$(printf '\r')

# 1. make_super.py where text files get CRLF, as Python does on Windows
head -c 1048576 /dev/zero > "$T/system_a.img"; head -c 4096 /dev/zero > "$T/vendor_a.img"
cat > "$T/win.py" <<'PY'
import builtins, runpy, sys
real = builtins.open
def win_open(f, mode='r', buffering=-1, encoding=None, errors=None, newline=None, *a, **k):
    if 'b' not in mode and newline is None and mode[0] in 'wax':
        newline = '\r\n'
    return real(f, mode, buffering, encoding, errors, newline, *a, **k)
builtins.open = win_open
sys.argv = sys.argv[1:]
runpy.run_path(sys.argv[0], run_name='__main__')
PY
if python3 -I "$T/win.py" "$ROOT/usb/make_super.py" "$T/super.img" "$T/super.layout" system_a="$T/system_a.img" vendor_a="$T/vendor_a.img" > "$T/log" 2>&1 \
  && [ "$(wc -l < "$T/super.layout")" = 2 ]; then
  grep -q "$CR" "$T/super.layout" && bad "make_super.py on Windows writes CRLF" || ok "make_super.py on Windows writes LF"
else bad "make_super.py failed"; cat "$T/log"; fi

# 2. stage0's own dmctl loop, given a CRLF and an LF layout: the same clean numbers reach dmctl
sed -n '/^  while read n start len; do/,/^  done < \$G\/super.layout$/p' "$ROOT/usb/stage0_init.sh" > "$T/loops.sh"
[ "$(grep -c '^  while read' "$T/loops.sh")" = 2 ] || bad "stage0_init.sh: the two super.layout loops were not found"
for kind in lf crlf; do
  mkdir -p "$T/$kind"; e='\n'; [ $kind = crlf ] && e='\r\n'
  printf "system_a 2048 2221608${e}vendor_a 2224128 925528${e}" > "$T/$kind/super.layout"
  ( G=$T/$kind; i=0; eval "$(grep '^CR=' "$ROOT/usb/stage0_init.sh")"
    target() { echo "$T/mnt"; }; losetup() { :; }; mount() { :; }; fail() { echo "fail $*"; }; log() { :; }
    dmctl() { echo "$*" >&3; }
    . "$T/loops.sh" ) 3> "$T/$kind/calls" > /dev/null 2>&1
done
printf 'create system_a -ro linear 0 2221608 /dev/block/loop7 2048\ncreate vendor_a -ro linear 0 925528 /dev/block/loop7 2224128\n' > "$T/want"
cmp -s "$T/want" "$T/lf/calls" && ok "stage0: LF layout" || { bad "stage0: LF layout"; cat "$T/lf/calls"; }
cmp -s "$T/want" "$T/crlf/calls" && ok "stage0: CRLF layout gives dmctl the same numbers" || { bad "stage0: CRLF layout"; od -c "$T/crlf/calls" | head -5; }

[ $fails = 0 ] && echo "PASS: super.layout line ends" || { echo "FAIL: $fails check(s)"; exit 1; }
