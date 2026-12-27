#!/bin/sh
# Speech in the stick's menu: usb/a11y/start.sh and stop.sh on made-up computers. All their paths are moved into a folder, and mount,
# modprobe and the like only write down what they were asked.   sh tools/test_a11y_start.sh
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/speech.XXXXXX"); trap 'rm -rf "$T"' EXIT
BOX=$ROOT/kernel/out/busybox
[ -x "$BOX" ] || { echo "kernel/out/busybox is missing: tools/fetch_busybox.sh"; exit 1; }
for script in start stop; do
  sed -E ":a; s#(^|[ \"=>(])/(a11y|proc|sys|dev|dessert|etc|var|lib)(/|\$|\"|;| )#\1$T/c/\2\3#; ta; s#/dev/null#/DEVNULL#g; s#$T/c/DEVNULL#/dev/null#g; s#$T/c/dev/null#/dev/null#g; s#/DEVNULL#/dev/null#g
          s#\[ (! )?-c #[ \1-e #g" "$ROOT/usb/a11y/$script.sh" > "$T/$script"
done
cat > "$T/stubs" <<'E2'
log() { echo "LOG $*"; }
did() { echo "$*" >> "$T/did"; }
sleep() { did sleep; n=$(grep -c sleep "$T/did"); [ "$n" != "${CARD_AFTER:-no}" ] || card 0 PCH; }
card() { mkdir -p "$C/proc/asound/card$1"; echo "$2" > "$C/proc/asound/card$1/id"; }
mdev() { :; }
mknod() { did mknod "$@"; : > "$3"; }
uname() { echo 6.18-test; }
kill() { did kill "$@"; }
mount() { did mount "$@"; case $* in *--bind*) return 0 ;; esac; [ "${STICK_BAD:-0}" = 0 ]; }
umount() { did umount "$@"; }
modprobe() {
  did modprobe "$@" "with firmware from [$(cat "$C/sys/module/firmware_class/parameters/path")]"
  [ "${GPU_BAD:-0}" = 0 ] || { echo "modprobe: no such module"; return 1; }
  : > "$C/sys/bus/pci/devices/gpu/driver"
}
cfg_value() { sed -n "s/^$1=//p" "$C/dessert/dessert/dessert.cfg"; }
E2
cat > "$T/loader" <<'E2'
#!/bin/sh
shift 2; program=${1##*/}; shift
echo "$program $*" >> "$T/did"
case "$program $*" in
  *scontrols) printf "Simple mixer control '%s',0\n" Master "Bass Speaker" "Mic Boost" Capture "Auto-Mute Mode" Headphone ;;
  espeakup*) [ "${NO_VOICE:-0}" = 1 ] && echo "cannot open the voice" || echo 77 > "$C/var/run/espeakup.pid" ;;
esac
E2
bad=0 n=0
# computer: a new one, without a sound card; its controller waits for the graphics driver if $1 is "waits"
computer() {
  rm -rf "$T/c"; : > "$T/did"; C=$T/c
  mkdir -p "$C/a11y/lib" "$C/proc/asound" "$C/proc/sys/kernel" "$C/dev" "$C/etc" "$C/sys/accessibility/speakup" "$C/sys/class/misc/softsynth" "$C/sys/module/printk/parameters" \
    "$C/sys/module/firmware_class/parameters" "$C/sys/bus/pci/devices/gpu" "$C/sys/bus/pci/devices/sound" "$C/dessert/dessert/modules$C/lib/modules/6.18-test"
  cp "$T/loader" "$C/a11y/lib/ld-musl-x86_64.so.1"; chmod +x "$C/a11y/lib/ld-musl-x86_64.so.1"
  cp "$ROOT/usb/a11y/printk.sh" "$C/a11y/"
  : > "$C/dessert/dessert/modules$C/lib/modules/6.18-test/modules.dep"; : > "$C/dessert/dessert/dessert.cfg"
  echo none > "$C/sys/accessibility/speakup/synth"; echo 10:62 > "$C/sys/class/misc/softsynth/dev"
  echo Y > "$C/sys/module/printk/parameters/ignore_loglevel"; printf '8\t4\t1\t7\n' > "$C/proc/sys/kernel/printk"
  echo 0x030000 > "$C/sys/bus/pci/devices/gpu/class"; echo pci:gpu > "$C/sys/bus/pci/devices/gpu/modalias"
  echo 0x040300 > "$C/sys/bus/pci/devices/sound/class"; : > "$C/sys/module/firmware_class/parameters/path"
  [ "${1:-}" = waits ] || : > "$C/sys/bus/pci/devices/sound/driver"
}
card() { mkdir -p "$C/proc/asound/card$1"; echo "$2" > "$C/proc/asound/card$1/id"; }
start() { said=$(export T C; STICK=${STICK-/dev/sda2} "$BOX" sh -c ". '$T/stubs'; DESSERT_SYSFS_ROOT=$C/sys DESSERT_PROC_ROOT=$C/proc; . '$T/${1:-start}'; echo THE START GOES ON" 2>&1); }
ok() { n=$((n + 1)); if eval "$2"; then echo "ok   $1"; else bad=$((bad + 1)); echo "FAIL $1"; echo "$said" | sed 's/^/       /'; sed 's/^/       did: /' "$T/did"; fi; }
says() { case $said in *"$1"*"THE START GOES ON"*) ;; *) return 1 ;; esac; }
did() { grep -qF -- "$1" "$T/did"; }
sleeps() { [ "$(grep -c sleep "$T/did")" = "$1" ]; }

computer; card 0 HDMI; card 1 PCH; start
ok "speaks, on the card that is no monitor" 'says "espeakup running (pid 77) on sound card 1 (PCH)" && [ -f $C/a11y/active ] && grep -q "hw:1,0" $C/etc/asound.conf && sleeps 0'
ok "Speakup talks to our reader" '[ "$(cat $C/sys/accessibility/speakup/synth)" = soft ] && did "mknod -m 660 $C/dev/softsynth c 10 62"'
ok "speakers turned up" 'did "-c 1 sset Master 85% unmute" && did "sset Bass Speaker 85%" && did "sset Headphone 85%"'
ok "microphones left alone" '! did "sset Mic" && ! did "sset Capture" && ! did "sset Auto"'
ok "kernel messages are not read out" '[ "$(cat $C/sys/module/printk/parameters/ignore_loglevel) $(cat $C/proc/sys/kernel/printk)" = "0 1" ]'
ok "no graphics driver without need" '! did modprobe && ! did mount'
start stop
ok "stops" 'says "espeakup stopped" && did "kill 77" && [ "$(cat $C/sys/accessibility/speakup/synth)" = none ]'
ok "kernel messages as before" '[ "$(cat $C/sys/module/printk/parameters/ignore_loglevel) $(cat $C/proc/sys/kernel/printk)" = "1 8" ]'

computer; CARD_AFTER=2; export CARD_AFTER; start; unset CARD_AFTER
ok "a card that takes 2 seconds" 'says "on sound card 0" && sleeps 2 && ! did modprobe'
computer waits; CARD_AFTER=9; export CARD_AFTER; start; unset CARD_AFTER
ok "a card that needs the graphics driver" 'says "on sound card 0" && did "modprobe pci:gpu with firmware from [$C/dessert/dessert/firmware]"'
ok "  modules from the stick, and all put back" 'did "mount --bind $C/dessert/dessert/modules$C/lib/modules/6.18-test" && did "umount $C/lib/modules/6.18-test" && did "umount $C/dessert" && [ ! -s $C/sys/module/firmware_class/parameters/path ]'
computer waits; GPU_BAD=1; export GPU_BAD; start; unset GPU_BAD
ok "a graphics driver that fails: no 25 seconds lost" 'says "no such module" && says "no speech: no sound card" && sleeps 3 && did "umount $C/dessert"'
computer waits; start
ok "a card that never comes: 3 + 25 seconds" 'says "no speech: no sound card" && sleeps 28 && did "umount $C/dessert"'
computer waits; echo LOAD_I915=0 > "$C/dessert/dessert/dessert.cfg"; start
ok "LOAD_I915=0 counts here too" 'says "LOAD_I915=0" && ! did modprobe && did "umount $C/dessert"'
computer waits; STICK= start
ok "no stick" 'says "no sound card" && ! did mount'
computer waits; STICK_BAD=1; export STICK_BAD; start; unset STICK_BAD
ok "a stick that cannot be read" 'says "no sound card" && ! did modprobe && ! did umount'
computer; card 0 PCH; rm -r "$C/sys/accessibility"; start
ok "a kernel without Speakup" 'says "the kernel has no Speakup" && ! did espeakup'
computer; card 0 PCH; NO_VOICE=1; export NO_VOICE; start; unset NO_VOICE
ok "a reader that does not start: says why, no longer menu" 'says "did not start: cannot open the voice" && [ ! -f $C/a11y/active ]'
computer; start stop
ok "stop without a start" 'says "" && ! did kill'
[ $bad = 0 ] && echo "A11Y_START_TEST_PASS ($n checks)" || { echo "$bad of $n FAILED"; exit 1; }
