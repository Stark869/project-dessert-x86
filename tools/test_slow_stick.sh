#!/bin/sh
# stage0's wait for the USB stick when an installed system (DESSERTSYS) exists, replayed against a real timeline: a Galaxy Book4 Pro
# with a dock (Discord report 2026-12-20, boot-8). The kernel announced the stick at 3.24 s and it answered at 6.09 s; stage0 counted
# only finished devices, stopped at 5.16 s and started the installed system without the menu.
#   sh tools/test_slow_stick.sh [STAGE0_INIT]        (no root; uses kernel/out/busybox when it is there)
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SRC=${1:-$ROOT/usb/stage0_init.sh}
T=$(mktemp -d "${TMPDIR:-/tmp}/slowstick.XXXXXX"); trap 'rm -rf "$T"' EXIT
BB=${BUSYBOX:-$ROOT/kernel/out/busybox}; SH=sh; [ -x "$BB" ] && SH="$BB sh"
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails+1)); }

for f in usb_settled usb_pending usb_unready; do sed -n "/^$f() {/,/^}/p" "$SRC"; done > "$T/funcs.sh"
sed -n '/^STICK=; SYS=; n=0;/,/^done$/p' "$SRC" > "$T/loop.sh"
[ -s "$T/loop.sh" ] || { echo "FAIL: stick wait loop not found"; exit 1; }

# the kernel's messages, "milliseconds text" (the first lines end the hubs and devices every start of that laptop has)
cat > "$T/base" <<'L'
1501 usb usb1: New USB device found, idVendor=1d6b, idProduct=0002, bcdDevice= 6.18
1514 usb usb3: New USB device found, idVendor=1d6b, idProduct=0002, bcdDevice= 6.18
1734 usb 3-2: new high-speed USB device number 2 using xhci_hcd
1868 usb 3-2: New USB device found, idVendor=1da0, idProduct=2188, bcdDevice= 1.01
1930 usb 2-2: new SuperSpeed Plus Gen 2x1 USB device number 2 using xhci_hcd
1948 usb 2-2: New USB device found, idVendor=1da0, idProduct=0188, bcdDevice= 1.01
2610 usb 3-2.1: new high-speed USB device number 5 using xhci_hcd
2700 usb 3-2.1: New USB device found, idVendor=1d5c, idProduct=5510, bcdDevice= 1.02
3000 usb 3-2.5: new high-speed USB device number 7 using xhci_hcd
3121 usb 3-2.5: New USB device found, idVendor=1da0, idProduct=4188, bcdDevice= 1.01
L
cat "$T/base" - > "$T/slow" <<'L'
3239 usb 3-2.1.2: new high-speed USB device number 8 using xhci_hcd
6085 usb 3-2.1.2: New USB device found, idVendor=090c, idProduct=1000, bcdDevice=30.00
L
cat "$T/base" - > "$T/dead" <<'L'
2200 usb 3-7: new full-speed USB device number 9 using xhci_hcd
2400 usb 3-7: device descriptor read/64, error -71
2900 usb 3-7: new full-speed USB device number 10 using xhci_hcd
3300 usb usb3-port7: unable to enumerate USB device
3000 usb 3-2.1.3: new full-speed USB device number 11 using xhci_hcd
3400 usb 3-2.1-port3: unable to enumerate USB device
L
cat "$T/base" - > "$T/stuck" <<'L'
2200 usb 3-7: new full-speed USB device number 9 using xhci_hcd
L

cat > "$T/run.sh" <<'E2'
# $1 = messages, $2 = ms the stick's interface is bound, $3 = ms its disk appears, $4 = ms its media is readable (0 = never)
T=$5; M=$1; BIND=$2; DISK=$3; MEDIA=$4; now=1700
R=$T/sys.$$; D=$R/devices/pci0000:00/usb3/3-2/host2; U=$R/bus/usb; mkdir -p "$U/devices" "$U/drivers/usb-storage" "$R/block"
DESSERT_SYSFS_ROOT=$R
world() {
  while read -r ms x d rest; do
    [ "$ms" -le $now ] || continue
    case "$rest" in "New USB device found"*) mkdir -p "$U/devices/${d%:}";; esac
  done < "$M"
  [ $BIND != 0 ] && [ $now -ge $BIND ] && mkdir -p "$U/drivers/usb-storage/3-2.1.2:1.0/host2"
  if [ $DISK != 0 ] && [ $now -ge $DISK ]; then
    mkdir -p "$U/drivers/usb-storage/3-2.1.2:1.0/host2/target2:0:0/2:0:0:0/block/sdc" "$D/block/sdc"
    ln -sfn "$D/block/sdc" "$R/block/sdc"
    if [ $MEDIA != 0 ] && [ $now -ge $MEDIA ]; then echo 60000000 > "$D/block/sdc/size"; else echo 0 > "$D/block/sdc/size"; fi
  fi
}
mdev() { world; }
dmesg() { while read -r ms line; do [ "$ms" -le $now ] && echo "<6>[    $((ms/1000)).$((ms%1000))000] $line"; done < "$M"; }
findfs() { case $1 in LABEL=DESSERTSYS) echo /dev/nvme0n1p5;; LABEL=DESSERT) [ $MEDIA != 0 ] && [ $now -ge $MEDIA ] && echo /dev/sdc2;; esac; }
sleep() { now=$((now+288)); }   # 0.25 s + the poll itself, as measured in boot-8
log() { echo "LOG $*"; }
. "$T/funcs.sh"; . "$T/loop.sh"
echo "RESULT stick=${STICK:-none} sys=${SYS:-none} at=$now"
rm -rf "$R"
E2
run() { $SH "$T/run.sh" "$T/$1" "$2" "$3" "$4" "$T" 2>"$T/err" > "$T/out"; [ -s "$T/err" ] && { echo "stderr:"; head -3 "$T/err"; fails=$((fails+1)); }; o=$(cat "$T/out"); at=$(sed -n 's/.* at=//p' "$T/out"); at=${at:-99999}; }
has() { case "$o" in *"$1"*) return 0;; esac; return 1; }

run slow 6086 7202 7202;  has 'stick=/dev/sdc2' && ok "boot-8's stick, readable at once: found ($at ms)" || bad "boot-8's stick missed: $o"
run slow 6086 7202 10500; has 'stick=/dev/sdc2' && ok "boot-8's stick, media readable 3.3 s after its disk: found ($at ms)" || bad "boot-8's stick with late media missed: $o"
run slow 6086 7202 0;     has 'stick=none sys=/dev/nvme' && [ $at -le 14500 ] && ok "boot-8, media never readable: installed system ($at ms)" || bad "media never readable: $o"
run base 0 0 0;           has 'stick=none' && [ $at -le 5200 ] && ok "no stick: as fast as before ($at ms)" || bad "no stick: slower than before: $o"
run dead 0 0 0;           has 'stick=none' && [ $at -le 5800 ] && ok "devices the kernel gave up on do not hold the start ($at ms)" || bad "dead device: $o"
run stuck 0 0 0;          has 'stick=none' && [ $at -le 16000 ] && ok "a device that never answers: still starts ($at ms)" || bad "stuck device: $o"
run base 2100 3200 0;     has 'stick=none' && [ $at -le 5900 ] && ok "empty card reader: short wait only ($at ms)" || bad "empty card reader: $o"
run base 2100 3200 3200;  has 'stick=/dev/sdc2' && ok "normal stick: found ($at ms)" || bad "normal stick: $o"

[ $fails = 0 ] && echo "PASS: slow stick" || { echo "FAIL: $fails check(s)"; exit 1; }
