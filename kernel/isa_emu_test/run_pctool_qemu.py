#!/usr/bin/env python3
"""run_pctool_qemu.py KERNEL -- dessert-pctool (tools/pctool) against a real kernel, in QEMU as a "Dell Inc. Latitude 7490":
  keymap     the emulated AT keyboard's codes 0x85, 0x86 and 0x9e get brightness down/up and touchpad toggle (EVIOCGKEYCODE)
  daemon     radio keys of an input device that appears after the start: each runs the script once, a second press within a second is
             dropped, the slider works; no processes are left behind
  usbswitch  a build that also knows QEMU's USB CD drive sends it the eject: QEMU reports the tray open
Needs qemu-system-x86_64 (QEMU env var = command prefix) and gcc with static libc. Prints PCTOOL_QEMU_TEST_PASS."""
import json, os, pathlib, shlex, socket, subprocess, sys, tempfile, time
repo = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(repo / 'lapis/qemu'))
from cpio_tree import pack

kernel = pathlib.Path(sys.argv[1]).resolve()
init = r'''#!/bin/busybox sh
/bin/busybox --install -s /bin
mount -t proc proc /proc; mount -t sysfs sysfs /sys; mount -t tmpfs dev /dev; mdev -s
i=0; while ! grep -q 'AT Translated' /sys/class/input/event*/device/name && [ $i -lt 50 ]; do usleep 100000; i=$((i+1)); done; mdev -s
for e in /sys/class/input/event*; do [ "$(cat $e/device/name)" = "AT Translated Set 2 keyboard" ] && K=/dev/input/${e##*/}; done
codes() { for c in 0x85 0x86 0x9e; do /pctest getkey $K $c; done | tr '\n' ' '; echo; }
echo "dmi $(cat /sys/class/dmi/id/modalias)"
echo "BEFORE $(codes)"
/dessert-pctool keymap /60-keyboard.hwdb
echo "AFTER $(codes)"
mkdir -p /system/bin; ln -s /bin/busybox /system/bin/sh
echo 'echo "$@" >> /tmp/acts' > /tmp/script; : > /tmp/acts
/dessert-pctool daemon /tmp/script radio panel > /tmp/d.log 2>&1 & D=$!
until grep -q ready /tmp/d.log; do usleep 50000; done
mkfifo /tmp/c; /pctest radio < /tmp/c & exec 3>/tmp/c
i=0; until grep -q 'Test Radio Keys' /tmp/d.log || [ $i -gt 50 ]; do mdev -s; usleep 100000; i=$((i+1)); done
acts() { i=0; until [ $(wc -l < /tmp/acts) -ge $1 ] || [ $i -gt 50 ]; do usleep 50000; i=$((i+1)); done; }
echo "key 247" >&3; echo "key 247" >&3; acts 1; sleep 1.1
echo "key 238" >&3; acts 2; sleep 1.1
echo "key 237" >&3; acts 3; echo "slider 1" >&3; acts 4; echo "slider 0" >&3; acts 5; usleep 300000
echo "ACTS $(tr '\n' ',' < /tmp/acts)"
echo "ZOMBIES $(ps | grep -c '\[sh\]')"
cat /tmp/d.log; kill $D
i=0; until [ -e /sys/bus/usb/devices/1-1/idVendor ] || [ $i -gt 50 ]; do usleep 100000; i=$((i+1)); done
/dessert-pctool-usb usbswitch; echo "USBSWITCH rc=$?"
dmesg | grep -E 'BUG:|Oops|WARNING: CPU|Call Trace' && echo KERNEL_WARN || echo KERNEL_CLEAN
echo GUEST_DONE
sleep 20; poweroff -f
'''
out, tray = '', None
with tempfile.TemporaryDirectory() as tmp:
    t = pathlib.Path(tmp); os.chmod(t, 0o777); r = t / 'root'
    (r / 'bin').mkdir(parents=True)
    def put(src, dst, mode=0o755):
        (r / dst).write_bytes(pathlib.Path(src).read_bytes()); os.chmod(r / dst, mode)
    put(repo / 'kernel/out/busybox', 'bin/busybox')
    put(repo / 'usb/installer/bin/dessert-pctool', 'dessert-pctool')
    put(repo / 'usb/installer/hwdb/60-keyboard.hwdb', '60-keyboard.hwdb', 0o644)
    subprocess.run(['sh', str(repo / 'tools/build_pctool.sh'), str(r / 'dessert-pctool-usb')], check=True, stdout=subprocess.DEVNULL,
                   env={**os.environ, 'PCTOOL_CFLAGS': '-DPCTOOL_TEST_USB'})
    subprocess.run(['gcc', '-static', '-O2', '-Wall', '-o', str(r / 'pctest'), str(repo / 'tools/pctool/test/pctest.c')], check=True)
    extra = [('init', 0o100755, init.encode(), 0, 0)] + [(d, 0o40755, b'', 0, 0) for d in ('dev', 'proc', 'sys', 'tmp')]
    (t / 'rd.cpio').write_bytes(pack(str(r), extra=extra))
    (t / 'kernel').write_bytes(kernel.read_bytes()); (t / 'cd.iso').write_bytes(b'\0' * (1 << 20))
    serial, qmp = t / 'serial.log', t / 'qmp'
    q = subprocess.Popen(shlex.split(os.environ.get('QEMU', '')) + [
        'qemu-system-x86_64', '-machine', 'pc,accel=kvm:tcg', '-m', '1024', '-smp', '2', '-display', 'none', '-no-reboot',
        '-smbios', 'type=1,manufacturer=Dell Inc.,product=Latitude 7490', '-device', 'qemu-xhci', '-drive', f'if=none,id=cd,media=cdrom,format=raw,file={t}/cd.iso',
        '-device', 'usb-bot,id=bot', '-device', 'scsi-cd,bus=bot.0,drive=cd', '-serial', f'file:{serial}', '-qmp', f'unix:{qmp},server=on,wait=off',
        '-kernel', str(t / 'kernel'), '-initrd', str(t / 'rd.cpio'), '-append', 'console=ttyS0 8250.nr_uarts=1 panic=-1 loglevel=4 rdinit=/init'])
    deadline = time.time() + 180
    def text(): return serial.read_text(errors='replace') if serial.exists() else ''
    while q.poll() is None and time.time() < deadline and 'GUEST_DONE' not in text(): time.sleep(0.1)
    out = text()
    if q.poll() is None:
        s = socket.socket(socket.AF_UNIX); s.connect(str(qmp)); f = s.makefile('rw'); f.readline()
        for c in ('qmp_capabilities', 'query-block'):
            f.write(json.dumps({'execute': c}) + '\n'); f.flush()
            a = json.loads(f.readline())
            while 'return' not in a: a = json.loads(f.readline())
        tray = next((b.get('tray_open') for b in a['return'] if b['device'] == 'cd'), None)
        f.write(json.dumps({'execute': 'quit'}) + '\n'); f.flush()
    try: q.wait(timeout=30)
    except subprocess.TimeoutExpired: q.kill()

lines = {l.split(' ', 1)[0]: l.split(' ', 1)[1].strip() for l in out.splitlines() if ' ' in l}
fails = []
def check(cond, what):
    print(('ok   ' if cond else 'FAIL ') + what)
    if not cond: fails.append(what)
check(lines.get('AFTER') == '224 225 530', f'AT keyboard codes named (before {lines.get("BEFORE")}, after {lines.get("AFTER")})')
check(lines.get('BEFORE') != lines.get('AFTER'), 'the kernel did not know them before')
check(lines.get('ACTS') == 'radio rfkill,radio wlan,radio bluetooth,radio switch-on,radio switch-off,', f'radio keys (got {lines.get("ACTS")})')
check(lines.get('ZOMBIES') == '0', 'no processes left behind')
check('USBSWITCH rc=0' in out and tray is True, f'USB eject reached the drive (tray open: {tray})')
check('KERNEL_CLEAN' in out, 'no kernel warning/oops')
if fails:
    print('\n'.join(out.splitlines()[-60:]))
    raise SystemExit(f'{len(fails)} failed')
print('PCTOOL_QEMU_TEST_PASS')
