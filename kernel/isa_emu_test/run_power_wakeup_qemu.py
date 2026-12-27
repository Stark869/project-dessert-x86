#!/usr/bin/env python3
"""run_power_wakeup_qemu.py KERNEL [--old] -- when does the ACPI power button report KEY_WAKEUP (Android: screen on) after a resume?
Boots KERNEL in QEMU and really suspends it (kernel/capiva/0001):
  S3, woken by the RTC alarm                     no KEY_WAKEUP
  s2idle, woken by the power button              KEY_WAKEUP once
  S3, woken by QEMU without a wakeup source      KEY_WAKEUP once
  suspend aborted before the PC slept (pm_test)  no KEY_WAKEUP (skipped without CONFIG_PM_DEBUG)
--old expects the behaviour up to kernel #90: KEY_WAKEUP after every one of them (the test can tell the two apart).
Not covered: an alarm in s2idle (QEMU raises the ACPI RTC event only in S3, so nothing would wake it). Needs qemu-system-x86_64 (QEMU env var = command prefix). Prints POWER_WAKEUP_TEST_PASS."""
import json, os, pathlib, shlex, socket, subprocess, sys, tempfile, time
repo = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(repo / 'lapis/qemu'))
from cpio_tree import pack

kernel = pathlib.Path(sys.argv[1]).resolve()
old = '--old' in sys.argv
busybox = repo / 'kernel/out/busybox'
init = r'''#!/bin/busybox sh
/bin/busybox --install -s /bin
mount -t proc proc /proc; mount -t sysfs sysfs /sys; mount -t tmpfs dev /dev; mdev -s
echo 1 > /sys/power/pm_debug_messages
for e in /sys/class/input/event*; do case "$(cat $e/device/phys)" in LNXPWRBN/*|PNP0C0C/*) P=/dev/input/${e##*/}; echo "button $P $(cat $e/device/phys)";; esac; done
echo "mem_sleep $(cat /sys/power/mem_sleep)"
keys() { od -A n -t u2 -w24 -v "$1" | awk '$9 == 1 { printf " %d:%d", $10, $11 }'; echo; }
t() { # name mem_sleep [alarm seconds]
  cat $P > /tmp/k & R=$!; usleep 100000
  echo "$2" > /sys/power/mem_sleep
  echo 0 > /sys/class/rtc/rtc0/wakealarm
  [ -z "$3" ] || echo "+$3" > /sys/class/rtc/rtc0/wakealarm
  echo "SLEEPING $1"
  echo mem > /sys/power/state; rc=$?
  usleep 1200000; kill $R; wait $R 2>/dev/null
  echo "PHASE $1 rc=$rc$(keys /tmp/k)"
}
t s2idle-button s2idle
if grep -q deep /sys/power/mem_sleep; then t s3-alarm deep 3; t s3-other deep; else echo NO_S3; fi
if [ -e /sys/power/pm_test ]; then echo devices > /sys/power/pm_test; t aborted s2idle; else echo NO_PM_TEST; fi
dmesg | grep 'screen left off'
dmesg | grep -E 'BUG:|Oops|WARNING: CPU|Call Trace' && echo KERNEL_WARN || echo KERNEL_CLEAN
echo GUEST_DONE
poweroff -f
'''
out = ''
with tempfile.TemporaryDirectory() as tmp:
    t = pathlib.Path(tmp); os.chmod(t, 0o777)
    (t / 'root/bin').mkdir(parents=True)
    (t / 'root/bin/busybox').write_bytes(busybox.read_bytes()); os.chmod(t / 'root/bin/busybox', 0o755)
    extra = [('init', 0o100755, init.encode(), 0, 0)] + [(d, 0o40755, b'', 0, 0) for d in ('dev', 'proc', 'sys', 'tmp')]
    (t / 'rd.cpio').write_bytes(pack(str(t / 'root'), extra=extra))
    (t / 'kernel').write_bytes(kernel.read_bytes())
    serial, qmp = t / 'serial.log', t / 'qmp'
    q = subprocess.Popen(shlex.split(os.environ.get('QEMU', '')) + [
        'qemu-system-x86_64', '-machine', 'pc,accel=kvm:tcg', '-cpu', 'max', '-global', 'PIIX4_PM.disable_s3=0', '-m', '1024', '-smp', '2',
        '-display', 'none', '-no-reboot', '-serial', f'file:{serial}', '-qmp', f'unix:{qmp},server=on,wait=off', '-kernel', str(t / 'kernel'),
        '-initrd', str(t / 'rd.cpio'), '-append',
        'console=ttyS0 8250.nr_uarts=1 panic=-1 loglevel=8 no_console_suspend rdinit=/init'])
    deadline = time.time() + 120
    def text(): return serial.read_text(errors='replace') if serial.exists() else ''
    def wait(cond):
        while time.time() < deadline and q.poll() is None:
            if cond(): return True
            time.sleep(0.1)
        return False
    wait(qmp.exists)
    s = socket.socket(socket.AF_UNIX); s.connect(str(qmp)); f = s.makefile('rw')
    def cmd(name):
        f.write(json.dumps({'execute': name}) + '\n'); f.flush()
        while True:
            r = json.loads(f.readline())
            if 'return' in r or 'error' in r: return r.get('return')
    f.readline(); cmd('qmp_capabilities')
    def after(mark): return text().partition(mark)[2]
    if wait(lambda: 'suspend-to-idle' in after('SLEEPING s2idle-button')):
        cmd('system_powerdown')                       # the ACPI power button
    if wait(lambda: 'NO_S3' in text() or 'SLEEPING s3-other' in text()) and 'NO_S3' not in text():
        if wait(lambda: cmd('query-status')['status'] == 'suspended'): cmd('system_wakeup')
    wait(lambda: 'GUEST_DONE' in text())
    out = text()
    try: q.wait(timeout=30)
    except subprocess.TimeoutExpired: q.kill()

phases = {l.split()[1]: l.split()[2:] for l in out.splitlines() if l.startswith('PHASE ')}
fails = []
def check(cond, what):
    print(('ok   ' if cond else 'FAIL ') + what)
    if not cond: fails.append(what)
TAP = ['143:1', '143:0']
for name, want in (('s2idle-button', TAP), ('s3-alarm', []), ('s3-other', TAP), ('aborted', [])):
    if (name.startswith('s3') and 'NO_S3' in out) or (name == 'aborted' and 'NO_PM_TEST' in out):
        print(f'skip {name}'); continue
    got = phases.get(name)
    want = TAP if old else want
    check(got is not None and got[0] == 'rc=0' and got[1:] == want, f'{name}: wanted {want or "no key"}, got {got}')
check('KERNEL_CLEAN' in out, 'no kernel warning/oops')
if fails:
    print('\n'.join(out.splitlines()[-120:]))
    raise SystemExit(f'{len(fails)} failed')
print('POWER_WAKEUP_TEST_PASS')
