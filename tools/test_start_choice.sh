#!/bin/sh
# What the first stage starts (usb/stage0_init.sh, from cfg_value to "found dessert volume"): the stick's dessert.cfg, the menu's answers, with
# and without an installed system, and the screen reader's longer wait. The script's own lines run with /dessert, /a11y and the screen moved
# to a folder.   sh tools/test_start_choice.sh [STAGE0]
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SRC=${1:-$ROOT/usb/stage0_init.sh}
T=$(mktemp -d "${TMPDIR:-/tmp}/startchoice.XXXXXX"); trap 'rm -rf "$T"' EXIT
SH="$ROOT/kernel/out/busybox sh"
[ -x "$ROOT/kernel/out/busybox" ] || { echo "kernel/out/busybox is missing: tools/fetch_busybox.sh"; exit 1; }   # another shell reads the menu answer differently
{ sed -n '/^has_hda_controller() {/,/^}/p' "$SRC"; sed -n '/^cfg_value() {/,/^log "found dessert volume/p' "$SRC"; } |
  sed -e "s#/dessert/dessert#$T/stick/dessert#g; s#\([ \"]\)/a11y#\1$T/a11y#g; s#> */dev/tty1#>> $T/screen#; s#< */dev/tty1#< $T/keys#g" > "$T/block"
grep -q '^boot_menu() {' "$T/block" && grep -q '^if \[ \$START = installed \]' "$T/block" || { echo "FAIL: the lines were not found in $SRC"; exit 1; }
cat > "$T/stubs" <<'E2'
log() { echo "LOG $*"; }
mount() { [ "$MOUNTS" = 1 ]; }
umount() { :; }; sleep() { :; }; chvt() { :; }; clear() { :; }
E2
bad=0 n=0
# NAME, expected "what from device", STICK, SYS, key typed, dessert.cfg; READER= sound card class, MOUNTS=0 the stick cannot be read
t() {
  n=$((n+1))
  rm -rf "$T/a11y" "$T/stick" "$T/sys"; mkdir -p "$T/stick/dessert/a11y" "$T/sys/bus/pci/devices/a"
  printf "$6" > "$T/stick/dessert/dessert.cfg"; [ -n "$5" ] && echo "$5" > "$T/keys" || : > "$T/keys"
  : > "$T/screen"
  if [ -n "${READER:-}" ]; then
    echo ": > '$T/a11y/active'" > "$T/stick/dessert/a11y/start.sh"; echo "$READER" > "$T/sys/bus/pci/devices/a/class"
  fi
  out=$(MOUNTS=${MOUNTS:-1} STICK=$3 SYS=$4 DESSERT_SYSFS_ROOT=$T/sys $SH -c ". '$T/stubs'; . '$T/block'; echo \"\$START \$FROM \$DEV\"" 2>&1)
  got=$(echo "$out" | tail -n 1)
  waits=$(sed -n 's/.*after \([0-9]*\) seconds.*/\1/p' "$T/screen")
  [ "$got" = "$2" ] && [ "${WAITS:-$waits}" = "$waits" ] || { bad=$((bad+1)); echo "FAIL $1: wanted '$2'${WAITS:+, $WAITS s}, got '$got', ${waits:-no menu} s"; echo "$out" | head -5; }
}
S=/dev/sda2 I=/dev/nvme0n1p5
t "no stick: the installed system" "installed nvme $I" "" $I "" "MODE=install\n"
t "menu, nothing typed, no installed system" "live stick $S" $S "" "" "MODE=ask\n"
t "menu, nothing typed, an installed system" "installed nvme $I" $S $I "" "MODE=ask\n"
t "menu: 1" "live stick $S" $S $I 1 "MODE=ask\n"
t "menu: 2" "install stick $S" $S $I 2 "MODE=ask\n"
t "menu: 3" "installed nvme $I" $S $I 3 ""
t "menu: 3 without an installed system" "live stick $S" $S "" 3 ""
t "menu: something else" "installed nvme $I" $S $I yes ""
t "MODE=install" "install stick $S" $S $I 1 "MODE=ask\nMODE=install\n"
t "MODE=install, Windows line ends and quotes" "install stick $S" $S $I "" 'MODE="install"\r\n'
t "MODE=live" "live stick $S" $S $I 2 "MODE=live\n"
t "MODE=boot, an installed system" "installed nvme $I" $S $I 1 "MODE=boot\n"
t "MODE=boot, none" "live stick $S" $S "" 2 "MODE=boot\n"
t "BOOT_FROM=stick" "live stick $S" $S $I 2 "MODE=boot\nBOOT_FROM=stick\n"
t "a commented setting" "installed nvme $I" $S $I "" "#MODE=install\n"
MOUNTS=0 t "a stick that cannot be read" "install stick $S" $S $I 2 "MODE=live\n"
WAITS=15 t "15 s without speech" "live stick $S" $S "" "" ""
READER=0x040300 WAITS=60 t "60 s with speech" "live stick $S" $S "" "" ""
READER=0x040300 WAITS=90 t "A11Y_MENU_TIMEOUT" "live stick $S" $S "" "" "A11Y_MENU_TIMEOUT=90\n"
READER=0x040300 WAITS=60 t "A11Y_MENU_TIMEOUT, no number" "live stick $S" $S "" "" "A11Y_MENU_TIMEOUT=long\n"
READER=0x040300 WAITS=15 t "A11Y=0" "live stick $S" $S "" "" "A11Y=0\n"
READER=0x040100 WAITS=15 t "no sound card the kernel brings up itself" "live stick $S" $S "" "" ""
[ $bad = 0 ] && echo "START_CHOICE_TEST_PASS ($n cases)" || { echo "$bad of $n FAILED"; exit 1; }
