#!/usr/bin/env python3
"""run_lid_guard_qemu.py KERNEL [MODULE] -- boot KERNEL in QEMU with usb/kmod/dessert-lid-guard.ko and check its filter with a
uinput lid (SW_LID, phys PNP0C0D/...) and a uinput power button (phys LNXPWRBN/..., like drivers/acpi/button.c's) from
kernel/dessert_lid_guard/test/lidtest.c (built with the dessert-kbuild image's gcc -static):
  - KEY_WAKEUP passes while the lid is open, is dropped while it is closed, passes again once it is open;
  - KEY_POWER always passes; both devices are watched (dmesg); recheck_lid is off by default;
  - real S3 suspend with the lid closed, the lid reported open right after the resume and the power button's key 250 ms later
    (kernel/capiva/0001): still dropped; a second later it passes;
  - after rmmod KEY_WAKEUP passes with the lid closed (clean unload), and no kernel warning.
Needs qemu-system-x86_64 (QEMU env var = command prefix) and docker. Prints LID_GUARD_TEST_PASS."""
import os, pathlib, shlex, subprocess, sys, tempfile, time
repo = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(repo / 'lapis/qemu'))
from cpio_tree import pack

kernel = pathlib.Path(sys.argv[1]).resolve()
module = pathlib.Path(sys.argv[2] if len(sys.argv) > 2 else repo / 'usb/kmod/dessert-lid-guard.ko').resolve()
busybox = repo / 'kernel/out/busybox'
src = repo / 'kernel/dessert_lid_guard/test'

init = r'''#!/bin/busybox sh
/bin/busybox --install -s /bin
mount -t proc proc /proc; mount -t sysfs sysfs /sys; mount -t tmpfs dev /dev; mdev -s
node() { for e in /sys/class/input/event*; do [ "$(cat $e/device/name)" = "$1" ] && echo /dev/input/${e##*/}; done; }
dump() { od -A n -t u2 -w24 -v "$1" | awk '$9 == 1 { printf " %d:%d", $10, $11 }'; echo; }
mkfifo /tmp/c
/lidtest < /tmp/c > /tmp/lt.log 2>&1 &
exec 3>/tmp/c
sleep 1; mdev -s
P=$(node "Test Power Button"); echo "power node ${P:-none}"
run() { # phase name
  cat $P > /tmp/p.bin & RP=$!
  sleep 0.5
  for c in "lid 0" wake "lid 1" wake power "lid 0" wake; do echo "$c" >&3; sleep 0.4; done
  sleep 0.5; kill $RP; sleep 0.2
  echo "PHASE $1$(dump /tmp/p.bin)"
}
insmod /dessert-lid-guard.ko && echo INSMOD_OK || echo INSMOD_FAIL
echo "recheck_lid=$(cat /sys/module/dessert_lid_guard/parameters/recheck_lid)"
run guard
echo "dropped=$(cat /sys/module/dessert_lid_guard/parameters/dropped_wakeups)"
echo "lid 1" >&3; sleep 0.4
cat $P > /tmp/p.bin & RP=$!
sleep 0.3; echo 0 > /sys/class/rtc/rtc0/wakealarm; echo +2 > /sys/class/rtc/rtc0/wakealarm
echo deep > /sys/power/mem_sleep; echo mem > /sys/power/state; echo "suspend rc=$?"
echo "lid 0" >&3; usleep 250000; echo wake >&3
sleep 2; echo wake >&3; sleep 0.5; kill $RP; sleep 0.2
echo "PHASE resume$(dump /tmp/p.bin)"
rmmod dessert_lid_guard && echo RMMOD_OK || echo RMMOD_FAIL
run plain
echo quit >&3; sleep 0.3
dmesg | grep dessert_lid_guard
dmesg | grep -E 'BUG:|Oops|WARNING:|lockdep|Call Trace' && echo KERNEL_WARN || echo KERNEL_CLEAN
echo LID_GUEST_DONE
poweroff -f
'''

with tempfile.TemporaryDirectory(dir=os.environ.get('LID_TMP')) as tmp:
    t = pathlib.Path(tmp); os.chmod(t, 0o777)
    (t / 'src').mkdir(); (t / 'src/lidtest.c').write_bytes((src / 'lidtest.c').read_bytes())
    subprocess.run(['docker', 'run', '--rm', '--network', 'none', '-u', f'{os.getuid()}:{os.getgid()}', '-v', f'{t}/src:/t',
                    'dessert-kbuild', 'gcc', '-static', '-O2', '-Wall', '-o', '/t/lidtest', '/t/lidtest.c'], check=True)
    (t / 'root/bin').mkdir(parents=True)
    (t / 'root/bin/busybox').write_bytes(busybox.read_bytes()); os.chmod(t / 'root/bin/busybox', 0o755)
    (t / 'root/lidtest').write_bytes((t / 'src/lidtest').read_bytes()); os.chmod(t / 'root/lidtest', 0o755)
    (t / 'root/dessert-lid-guard.ko').write_bytes(module.read_bytes())
    extra = [('init', 0o100755, init.encode(), 0, 0)] + [(d, 0o40755, b'', 0, 0) for d in ('dev', 'proc', 'sys', 'tmp')]
    (t / 'rd.cpio').write_bytes(pack(str(t / 'root'), extra=extra))
    (t / 'kernel').write_bytes(kernel.read_bytes())
    serial = t / 'serial.log'
    cmd = shlex.split(os.environ.get('QEMU', '')) + [
        'qemu-system-x86_64', '-machine', 'pc', '-global', 'PIIX4_PM.disable_s3=0', '-m', '1024', '-smp', '2', '-display', 'none', '-no-reboot',
        '-serial', f'file:{serial}', '-kernel', str(t / 'kernel'), '-initrd', str(t / 'rd.cpio'),
        '-append', 'console=ttyS0 8250.nr_uarts=1 panic=-1 loglevel=4 rdinit=/init']
    q = subprocess.Popen(cmd)
    deadline = time.time() + 600
    while q.poll() is None and time.time() < deadline:
        if serial.exists() and 'LID_GUEST_DONE' in serial.read_text(errors='replace'):
            break
        time.sleep(0.5)
    try:
        q.wait(timeout=60)
    except subprocess.TimeoutExpired:
        q.kill()
    out = serial.read_text(errors='replace') if serial.exists() else ''

def phase(name):
    for l in out.splitlines():
        if l.startswith(f'PHASE {name}'):
            return [tuple(map(int, e.split(':'))) for e in l.split()[2:]]
    return None
fails = []
def check(cond, what):
    print(('ok   ' if cond else 'FAIL ') + what)
    if not cond: fails.append(what)
WAKE, POWER = 143, 116
g, p = phase('guard'), phase('plain')
check('INSMOD_OK' in out, 'module loads')
check('recheck_lid=N' in out, 'recheck_lid is off by default')
check('watching Test Lid Switch (lid)' in out and 'watching Test Power Button (power button)' in out, 'lid and power button watched')
check(g is not None and [e for e in g if e[0] == WAKE] == [(WAKE, 1), (WAKE, 0)] * 2,
      f'KEY_WAKEUP passes with the lid open (twice), dropped while closed (got {g})')
check(g is not None and [e for e in g if e[0] == POWER] == [(POWER, 1), (POWER, 0)], 'KEY_POWER passes with the lid closed')
check('dropped=2' in out and 'lid closed: dropped resume KEY_WAKEUP from Test Power Button' in out, 'drop counted and logged')
r = phase('resume')
check('suspend rc=0' in out and r == [(WAKE, 1), (WAKE, 0)], f'after a resume from a closed lid the delayed KEY_WAKEUP is dropped, a later one passes (got {r})')
check('RMMOD_OK' in out, 'rmmod works')
check(p is not None and [e for e in p if e[0] == WAKE] == [(WAKE, 1), (WAKE, 0)] * 3, f'without the module every KEY_WAKEUP passes (got {p})')
check('KERNEL_CLEAN' in out, 'no kernel warning/oops')
if fails:
    print('\n'.join(out.splitlines()[-60:]))
    raise SystemExit(f'{len(fails)} failed')
print('LID_GUARD_TEST_PASS')
