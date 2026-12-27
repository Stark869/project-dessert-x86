#!/bin/sh
# hook.sh dessert_keyboard_wake_kl / dessert_keyboard_wake_wanted (a key of the built-in i8042 keyboard wakes Android).
# Uses a Generic.kl excerpt in Google's format. Prints KEYBOARD_WAKE_TEST_PASS.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
FAILS=0
ok() { echo "ok - $1"; }
bad() { echo "FAIL: $1"; FAILS=$((FAILS + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
H=$ROOT/usb/hook.sh
sed -n '/^dessert_keyboard_wake_kl() {/,/^}$/p; /^dessert_keyboard_wake_wanted() {/,/^}$/p' "$H" > "$T/fn.sh"
. "$T/fn.sh"
cat > "$T/Generic.kl" <<'KL'
# comment
key 1     ESCAPE
key 30    A
key 42    SHIFT_LEFT
key 113   VOLUME_MUTE
key 114   VOLUME_DOWN
key 116   POWER
key 142   SLEEP
key 143   WAKEUP
key 164   MEDIA_PLAY_PAUSE
key 224   BRIGHTNESS_DOWN
key 465   ESCAPE            FUNCTION
key 200   MEDIA_PLAY
key usage 0x0c006F BRIGHTNESS_UP
axis 0x00 X
KL
check "the key layout is written" "dessert_keyboard_wake_kl '$T/Generic.kl' '$T/out.kl'"
check "letters, modifiers and Escape wake" "grep -q '^key 30    A WAKE\$' '$T/out.kl' && grep -q '^key 42    SHIFT_LEFT WAKE\$' '$T/out.kl' && grep -q '^key 1     ESCAPE WAKE\$' '$T/out.kl'"
check "existing flags are kept" "grep -q '^key 465   ESCAPE            FUNCTION WAKE\$' '$T/out.kl'"
check "volume, media, power, sleep, wakeup and brightness keys are unchanged" \
  "! grep -E '(VOLUME_|MEDIA_|POWER|SLEEP|WAKEUP|BRIGHTNESS_).* WAKE' '$T/out.kl'"
check "usage lines, axes and comments are unchanged" "grep -q '^key usage 0x0c006F BRIGHTNESS_UP\$' '$T/out.kl' && grep -q '^axis 0x00 X\$' '$T/out.kl' && grep -q '^# comment\$' '$T/out.kl'"
check "every input line is kept" "[ \$(wc -l < '$T/Generic.kl') = \$(wc -l < '$T/out.kl') ]"
mkdir -p "$T/sys/class/dmi/id"
for c in 9:0 10:0 3:0 31:1 32:1 30:1; do
  echo "${c%:*}" > "$T/sys/class/dmi/id/chassis_type"
  r=0; ( unset KEYBOARD_WAKE; dessert_keyboard_wake_wanted "$T/sys" ) || r=1
  check "auto: chassis_type ${c%:*} -> $( [ ${c#*:} = 0 ] && echo on || echo off)" "[ $r = ${c#*:} ]"
done
echo 31 > "$T/sys/class/dmi/id/chassis_type"
check "KEYBOARD_WAKE=1 turns it on for a convertible" "KEYBOARD_WAKE=1 dessert_keyboard_wake_wanted '$T/sys'"
echo 10 > "$T/sys/class/dmi/id/chassis_type"
check "KEYBOARD_WAKE=0 turns it off for a laptop" "! KEYBOARD_WAKE=0 dessert_keyboard_wake_wanted '$T/sys'"
check "the init rc writes the layout at post-fs-data (init's copy refuses FAT files)" "grep -q '^\\\$KLRC\$' '$H' && grep -q 'dessert_init_write_rc \$L/AT_Translated_Set_2_keyboard.kl /data/system/devices/keylayout/' '$H'"
# Until 2026-12-24 both functions were defined 1000 lines below their call: "not found", so keyboard wake was off on every laptop.
first() { grep -nE "$1" "$H" | head -n 1 | cut -d: -f1; }
for f in dessert_keyboard_wake_wanted dessert_keyboard_wake_kl; do
  check "hook.sh defines $f before it calls it" "[ \$(first '^$f\(\)') -lt \$(first '^ +if $f ') ]"
done
check "dessert.cfg documents KEYBOARD_WAKE" "grep -q 'KEYBOARD_WAKE' '$ROOT/usb/dessert.cfg'"
G=$ROOT/build/img-study/s/system/usr/keylayout/Generic.kl
if [ -f "$G" ]; then
  check "Google's Generic.kl converts (17068098)" "dessert_keyboard_wake_kl '$G' '$T/g.kl' && [ \$(grep -c ' WAKE\$' '$T/g.kl') -gt 100 ]"
fi
[ $FAILS = 0 ] && { echo KEYBOARD_WAKE_TEST_PASS; exit 0; }
echo "$FAILS FAILED"; exit 1
