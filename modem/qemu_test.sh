#!/bin/sh
# Binder smoke test of the GPS service: boots Project Dessert x86's kernel under QEMU (docker image dessert-qemu, KVM), mounts Google's system and
# vendor images read-only (local only, never committed: lapis/parts), declares the HAL with hook.sh's dessert_gps_mounts, runs
# Android's own servicemanager, usb/modem/dessert_gnss and modem/out/gnss_test_client:
#   fake  a stand-in daemon sends a fixed NMEA set: the client must get version 6, a location at the right place, satellites, NMEA
#   real  the real dessert_modemd with no modem: it must stay up, answer --report, and the HAL must not crash
# Needs modem/build.sh done, KERNEL= (default build/bzImage-70 of the main checkout), BUSYBOX= (static x86-64), DESSERT_LAPIS_PARTS=.
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(dirname "$HERE")
PARTS=${DESSERT_LAPIS_PARTS:-$HOME/project-dessert-x86/lapis/parts}
KERNEL=${KERNEL:-$HOME/project-dessert-x86/build/bzImage-70}
BUSYBOX=${BUSYBOX:-}
[ -n "$BUSYBOX" ] || for b in "$ROOT/kernel/out/busybox" "$HOME/project-dessert-x86/kernel/out/busybox"; do [ -x "$b" ] && BUSYBOX=$b && break; done
skip() { echo "SKIP: $*"; exit 77; }
[ -f "$KERNEL" ] || skip "no kernel at $KERNEL"
[ -x "${BUSYBOX:-/nonexistent}" ] || skip "no static busybox (BUSYBOX=path)"
for i in system_a vendor_a; do [ -f "$PARTS/$i.img" ] || skip "$PARTS/$i.img missing"; done
for f in "$ROOT/usb/modem/dessert_gnss" "$ROOT/usb/modem/dessert_modemd" "$HERE/out/gnss_test_client" "$HERE/out/fake_modemd" "$HERE/out/gnss_test_props"; do
  [ -x "$f" ] || skip "run modem/build.sh first ($f)"
done
W=$HERE/out/qemu; mkdir -p "$W"
if [ ! -s "$W/apex_payload.img" ]; then
  docker run --rm -v "$PARTS:/p:ro" dessert-erofs:latest dump.erofs --cat --path=/system/apex/com.android.runtime.apex /p/system_a.img 2>/dev/null > "$W/runtime.apex"
  python3 -I -c "import sys,zipfile; zipfile.ZipFile(sys.argv[1]).extract('apex_payload.img', sys.argv[2])" "$W/runtime.apex" "$W"
fi
sed -n '/^# --- gps service/,/^# --- end gps service ---/p' "$ROOT/usb/hook.sh" > "$W/gps.sh"
python3 -I - "$W/rd.cpio" "$HERE/qemu_init.sh" "$BUSYBOX" "$W/gps.sh" "$ROOT/usb/modem/dessert_gnss" "$ROOT/usb/modem/dessert_modemd" \
  "$HERE/out/gnss_test_client" "$HERE/out/fake_modemd" "$HERE/out/gnss_test_props" <<'PY'
import sys
out, init, bb, gps, *bins = sys.argv[1:]
def cpio(files):
    o = bytearray()
    for ino, (name, data, mode, major, minor) in enumerate(files + [('TRAILER!!!', b'', 0, 0, 0)], 1):
        raw = name.encode() + b'\0'
        f = [ino, mode, 0, 0, 1, 0, len(data), 0, 0, major, minor, len(raw), 0]
        o += b'070701' + b''.join(b'%08x' % n for n in f) + raw
        o += bytes(-len(o) % 4); o += data; o += bytes(-len(o) % 4)
    return bytes(o)
rd = lambda p: open(p, 'rb').read()
files = [(d, b'', 0o40755, 0, 0) for d in ('dev', 'proc', 'sys', 'bin', 'sbin', 'tmp')]
files += [('dev/console', b'', 0o20600, 5, 1), ('bin/busybox', rd(bb), 0o100755, 0, 0),
          ('gnsstest', rd(init), 0o100755, 0, 0), ('gps.sh', rd(gps), 0o100644, 0, 0)]
files += [(b.rsplit('/', 1)[1], rd(b), 0o100755, 0, 0) for b in bins]
open(out, 'wb').write(cpio(files))
PY
cp "$KERNEL" "$W/kernel"
# the kernel's built-in stage0 initramfs has its own /init: ours is /gnsstest
timeout ${QEMU_TIMEOUT:-600} docker run --rm --device /dev/kvm -v "$W:/w" -v "$PARTS:/p:ro" --entrypoint qemu-system-x86_64 dessert-qemu \
  -enable-kvm -machine q35 -cpu host -m 2048 -smp 2 -nographic -no-reboot -nic none -kernel /w/kernel -initrd /w/rd.cpio \
  -drive if=none,id=d0,file=/p/system_a.img,format=raw,readonly=on -device nvme,drive=d0,serial=sys0 \
  -drive if=none,id=d1,file=/p/vendor_a.img,format=raw,readonly=on -device nvme,drive=d1,serial=ven0 \
  -drive if=none,id=d2,file=/w/apex_payload.img,format=raw,readonly=on -device nvme,drive=d2,serial=apx0 \
  -append "console=ttyS0 8250.nr_uarts=1 panic=-1 loglevel=4 rdinit=/gnsstest" > "$W/console.log" 2>&1 || true
tr -d '\r' < "$W/console.log" > "$W/console.txt"

fail=0
bad() { echo "FAIL: $*"; fail=1; }
has() { grep -Eq -- "$1" "$W/console.txt"; }
case_text() { sed -n "/^QEMU_CASE_BEGIN $1\$/,/^QEMU_CASE_END $1\$/p" "$W/console.txt"; }
check() { case_text "$1" | grep -Eq -- "$2" && echo "ok   $1: $3" || bad "$1: $3"; }
grep -E '^QEMU_(BOOT|FEATURE|VINTF|MOUNTS|HOOKLOG|POLICY|SERVICEMANAGER)' "$W/console.txt"
has '^QEMU_SERVICEMANAGER_UP' || { grep -E 'QEMU_|panic' "$W/console.txt" | tail -8; bad "setup did not finish (see $W/console.txt)"; exit 1; }
has '^QEMU_MOUNTS_RC 0$' && has '^QEMU_FEATURE_UNAVAILABLE_BEFORE 1$' && has '^QEMU_FEATURE_UNAVAILABLE_AFTER 0$' && has '^QEMU_FEATURE_GPS 1$' \
  && echo "ok   hook dessert_gps_mounts on Google's real vendor/system: HAL declared, GPS feature on" || bad "dessert_gps_mounts on the real images"
check fake '^VERSION 6$' "servicemanager accepted IGnss/default (VINTF), interface version 6"
check fake '^SYSINFO ' "system info callback"
check fake '^STATUS 1$' "SESSION_BEGIN"
check fake '^FAKE_MODEMD got GPS ON$' "the HAL asked the daemon for the engine"
check fake '^LOCATION -33\.85760[0-9] 151\.21551[0-9] alt 25\.4 ' "location from GGA/RMC (Sydney Opera House, altitude 25.4 m)"
check fake '^SV 4 .*1/5/38.*\*' "4 satellites, GPS constellation, used-in-fix flags"
check fake '^NMEA \$GPRMC,123519' "NMEA callback"
check fake '^TEST_DONE$' "client finished"
check fake '^FAKE_MODEMD got GPS OFF$' "stop() released the engine"
check real '^QEMU_MODEMD_UP$' "the real dessert_modemd stays up without a modem"
check real '^REPORT .*no WWAN modem found' "dessert_modemd --report: no modem found"
check real '^TEST_DONE$' "HAL start/stop against the real daemon"
has '^QEMU_HAL_ALIVE$' && echo "ok   HAL still alive at the end" || bad "HAL died"
[ $fail = 0 ] && echo "GNSS_QEMU_TEST_PASS (console: $W/console.txt)" || echo "console: $W/console.txt"
exit $fail
