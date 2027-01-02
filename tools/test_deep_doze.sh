#!/bin/sh
# usb/deep_doze.sh with a stub logcat and cmd: Doze starts when a person puts the computer to sleep, not when the screen times out, ends with
# the screen, and never stays on when the script or the log ends. Prints DEEP_DOZE_TEST_PASS.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd); T=$(mktemp -d); trap 'rm -rf "$T"' EXIT INT TERM
fail() { echo "test_deep_doze: FAIL: $*" >&2; cat "$T/calls" "$T/log" >&2; exit 1; }
mkdir "$T/bin"
printf '#!/bin/sh\ncat "$T/events"\n' > "$T/bin/logcat"
cat > "$T/bin/cmd" <<'S'
#!/bin/sh
case "$*" in
  'deviceidle force-idle deep') echo on >> "$T/calls"; echo 'Now forced in to deep idle mode' ;;
  'deviceidle get screen') if [ -s "$T/dark" ]; then sed -i 1d "$T/dark"; echo dark >> "$T/calls"; echo false; else echo true; fi ;;
  'deviceidle unforce') if [ -s "$T/deaf" ]; then sed -i 1d "$T/deaf"; exit 1; fi; echo off >> "$T/calls" ;;
  *) echo "what: $*" >> "$T/calls" ;;
esac
S
chmod +x "$T/bin/"*
run() { # EVENTS WANT WHAT
  printf '%s\n' $1 > "$T/events"; : > "$T/calls"; : > "$T/log"
  T=$T PATH=$T/bin:$PATH DESSERT_DOZE_LOOPS=1 DESSERT_DOZE_WAIT=0 DESSERT_DOZE_LOOK=0 ${SH:-sh} "$ROOT/usb/deep_doze.sh" "$T/log"
  [ "$(tr '\n' ' ' < "$T/calls")" = "$2" ] || fail "$3"
  echo "ok   $3"
}
run '1 [1,0,0,0,114]' 'off off ' "nothing happens while the screen is on"
run '0 [0,2,0,0,16] 1 [1,0,0,0,153]' 'off on off off ' "power key or lid: on, and off with the screen"
run '0 [0,2,0,0,16] [1,0,0,0,153]' 'off on off off ' "one of the two screen events is enough"
run '0 [0,3,0,0,22] 1 [1,0,0,0,9]' 'off off ' "a screen that timed out: Android decides"
run '0 [0,2,0,0,16] [0,2,0,0,16] 1' 'off on off off ' "twice asleep, once on"
run '0 [0,2,0,0,16]' 'off on off ' "the log ends in sleep: Doze does too"
printf 'x\nx\n' > "$T/deaf"; run '1' 'off off ' "a system that does not answer yet is asked again"
printf 'x\nx\n' > "$T/dark"; run '0 [0,2,0,0,16] 1' 'off on dark dark off off ' "Doze ends when the Doze service knows that the screen is on"
H=$ROOT/usb/hook.sh
sed -n '/^service dessert_deep_doze/,/^$/p' "$H" > "$T/rc"
grep -q 'seclabel u:r:shell:s0' "$T/rc" || fail "no seclabel"
! grep -q oneshot "$T/rc" || fail "init must start it again when it dies"
grep -q '^\$DESSERT_DEEP_DOZE_START$' "$H" && grep -q 'DEEP_DOZE:-1}" != 0 ]' "$H" || fail "not started"
echo DEEP_DOZE_TEST_PASS
