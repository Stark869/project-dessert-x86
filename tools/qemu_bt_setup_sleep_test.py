#!/usr/bin/env python3
"""The first setup of a Bluetooth controller keeps the computer awake (bt_fixes.py no. 9), with real deep sleep (S3) in QEMU and the
pretend controller of tools/bt_sim (its setup takes 1.4 s). The guest sleeps as Android does: it reads /sys/power/wakeup_count, which waits
while something keeps the computer awake, writes it back and then sleeps.

  qemu_bt_setup_sleep_test.py KERNEL DIR [DIR:broken]     DIR: bluetooth.ko and btsim.ko of tools/bt_sim/build.sh; ":broken": must show the fault

Needs docker (image dessert-qemu), kernel/out/busybox and usb/modules of the same kernel (MODULES=DIR: another folder). Prints QEMU_BT_SETUP_SLEEP_TEST_PASS."""
import os, pathlib, re, subprocess, sys, tempfile

repo = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(repo / 'lapis/qemu'))
from cpio_tree import pack

INIT = r'''#!/bin/busybox sh
/bin/busybox --install -s /bin
mount -t proc proc /proc; mount -t sysfs sysfs /sys; mount -t tmpfs dev /dev; mount -t tmpfs tmp /tmp; mdev -s
P=/sys/module/btsim/parameters
ms() { awk '{ printf "%d", $1 * 1000 }' /proc/uptime; }
# may_sleep NAME: how long until the computer may sleep, and how many answers does the setup still get after that?
may_sleep() {
  _a=$(ms); _c=$(cat /sys/power/wakeup_count); _b=$(ms); _n=$(cat $P/answers); usleep 600000
  echo "MAY $1 after=$((_b - _a)) missing=$(( $(cat $P/answers) - _n ))"
}
sleep_now() {
  _c=$(cat /sys/power/wakeup_count)
  echo 0 > /sys/class/rtc/rtc0/wakealarm; echo +2 > /sys/class/rtc/rtc0/wakealarm
  echo "$_c" > /sys/power/wakeup_count; echo mem > /sys/power/state; echo "SLEPT $1 rc=$?"
}
echo deep > /sys/power/mem_sleep
for m in $(cat /mods); do insmod /m/$m || echo "insmod $m failed"; done
insmod /m/btsim.ko answer_ms=40; usleep 300000
may_sleep first; sleep_now first
# a new chip at the wake, and sleep again 0.2 s later, three times
for i in 1 2 3; do echo 1 > $P/replug; usleep 200000; may_sleep again$i; sleep_now again$i; done
sleep 4; may_sleep idle
# taken away in the middle of its setup, and back
echo 1 > $P/replug; usleep 300000; echo 1 > $P/replug; sleep 2; may_sleep twice; sleep 4
# a chip that answers nothing after its firmware: 10 s, not for ever
echo 30000 > $P/answer_ms; echo 1 > $P/replug; usleep 200000; may_sleep hangs; echo 40 > $P/answer_ms; sleep 32
# a setup that fails, and a good one after it
echo 1 > $P/setup_fails; echo 1 > $P/replug; sleep 3; may_sleep failed
echo 1 > $P/replug; usleep 200000; may_sleep good; sleep 4
rmmod btsim
dmesg | grep -E 'BUG:|Oops|WARNING: CPU|refcount|Call Trace|Unknown symbol|disagrees' && echo KERNEL_WARN || echo KERNEL_CLEAN
echo GUEST_DONE
poweroff -f
'''


def run(kernel, d):
    mods = pathlib.Path(os.environ.get('MODULES', repo / 'usb/modules')) / 'lib/modules'
    mods = next(mods.iterdir())
    dep = next(l for l in (mods / 'modules.dep').read_text().splitlines() if l.startswith('kernel/net/bluetooth/bluetooth.ko'))
    need = list(reversed(dep.split(': ')[1].split())) if ': ' in dep else []
    with tempfile.TemporaryDirectory(dir=repo / 'build') as tmp:
        t = pathlib.Path(tmp); os.chmod(t, 0o755)
        (t / 'root/bin').mkdir(parents=True); (t / 'root/m').mkdir()
        (t / 'root/bin/busybox').write_bytes((repo / 'kernel/out/busybox').read_bytes()); os.chmod(t / 'root/bin/busybox', 0o755)
        for m in need:
            (t / 'root/m' / os.path.basename(m)).write_bytes((mods / m).read_bytes())
        for m in ('bluetooth.ko', 'btsim.ko'):
            (t / 'root/m' / m).write_bytes(pathlib.Path(d, m).read_bytes())
        order = ' '.join([os.path.basename(m) for m in need] + ['bluetooth.ko'])
        extra = [('init', 0o100755, INIT.encode(), 0, 0), ('mods', 0o100644, order.encode(), 0, 0)]
        extra += [(x, 0o40755, b'', 0, 0) for x in ('dev', 'proc', 'sys', 'tmp')]
        (t / 'rd.cpio').write_bytes(pack(str(t / 'root'), extra=extra))
        (t / 'kernel').write_bytes(pathlib.Path(kernel).read_bytes())
        name = 'dessert-qemu-btsetup'
        try:
            r = subprocess.run(['docker', 'run', '--rm', '--name', name, '--network', 'none', '--device', '/dev/kvm', '-v', '%s:/t:ro' % t,
                                '--entrypoint', 'qemu-system-x86_64', 'dessert-qemu', '-machine', 'pc,accel=kvm', '-cpu', 'max', '-global', 'PIIX4_PM.disable_s3=0',
                                '-m', '1024', '-smp', '2', '-display', 'none', '-no-reboot', '-serial', 'stdio', '-monitor', 'none', '-kernel', '/t/kernel',
                                '-initrd', '/t/rd.cpio', '-append', 'console=ttyS0 8250.nr_uarts=1 panic=-1 loglevel=4 no_console_suspend rdinit=/init'],
                               capture_output=True, text=True, errors='replace', timeout=150, stdin=subprocess.DEVNULL)
            return r.stdout + r.stderr
        except subprocess.TimeoutExpired as e:
            subprocess.run(['docker', 'rm', '-f', name], capture_output=True)
            return (e.stdout or b'').decode(errors='replace') + '\nTIMEOUT'


def check(out):
    may = {m[1]: (int(m[2]), int(m[3])) for m in re.finditer(r'MAY (\S+) after=(\d+) missing=(-?\d+)', out)}
    slept = dict(re.findall(r'SLEPT (\S+) rc=(\d+)', out))
    bad = []
    for x in ('first', 'again1', 'again2', 'again3', 'twice', 'good'):
        ms, missing = may.get(x, (0, 99))
        if missing:
            bad.append('%s: the computer may sleep during the setup, %d answers missing' % (x, missing))
        elif ms > 6000:
            bad.append('%s: awake much longer than the setup (%d ms)' % (x, ms))
    for x in ('first', 'again1', 'again2', 'again3'):
        if slept.get(x) != '0':
            bad.append('%s: did not sleep (%s)' % (x, slept.get(x)))
    for x in ('idle', 'failed'):
        if may.get(x, (9999, 0))[0] > 200:
            bad.append('%s: kept awake without a setup %s' % (x, may.get(x)))
    if not 8000 < may.get('hangs', (0, 0))[0] < 11000:
        bad.append('a chip that stops answering: awake for %s ms, not 10 s' % may.get('hangs', ('?',))[0])
    if 'KERNEL_CLEAN' not in out or 'GUEST_DONE' not in out:
        bad.append('kernel warning, or the guest did not finish')
    return bad


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    fail = False
    for arg in sys.argv[2:]:
        d, _, broken = arg.partition(':')
        out = run(sys.argv[1], d)
        bad = check(out)
        print('\n'.join(l for l in out.splitlines() if re.match('MAY|SLEPT', l)))
        if broken:
            shown = any('may sleep during the setup' in b for b in bad) and 'GUEST_DONE' in out
            print('%s: %s' % (d, 'shows the fault, as it must' if shown else 'the fault did not show: this run proves nothing'))
            fail |= not shown
        else:
            print('%s: %s' % (d, '; '.join(bad) or 'ok'))
            fail |= bool(bad)
            if bad:
                print(out[-3000:])
    print('QEMU_BT_SETUP_SLEEP_TEST_' + ('FAIL' if fail else 'PASS'))
    sys.exit(fail)


if __name__ == '__main__':
    main()
