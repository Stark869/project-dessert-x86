#!/usr/bin/env python3
"""run_mst_retry_qemu.py KERNEL DIR [--old] -- does the kernel ask a dock again that did not answer (kernel/stable/0022)?
DIR: mst_sim.ko and drm_display_helper.ko of KERNEL (kernel/mst_retry_test/build.sh DIR). One virtual machine, several simulated docks side by side:
  answers at once                     asked once, monitors known
  silent once / three times           asked again until it answers, monitors known
  always silent                       asked 6 times, then left alone
  unplugged, put to sleep, removed    not asked any more; asked again after waking up
--old expects a kernel without the patch: a dock that is silent once stays unknown. Needs docker and /dev/kvm. Prints MST_RETRY_TEST_PASS."""
import os, pathlib, re, subprocess, sys, tempfile
repo = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(repo / 'lapis/qemu'))
from cpio_tree import pack
kernel, d, old = pathlib.Path(sys.argv[1]).resolve(), pathlib.Path(sys.argv[2]).resolve(), '--old' in sys.argv
# silent, action, seconds
CASES = [(0, 0, 8), (1, 0, 12), (3, 0, 25), (99, 0, 45), (99, 1, 14), (1, 1, 10), (99, 2, 20), (2, 2, 20), (99, 3, 20)]
if old: CASES = [(0, 0, 8), (1, 0, 25)]
init = '#!/bin/busybox sh\n/bin/busybox --install -s /bin\nmount -t proc proc /proc; mount -t sysfs sysfs /sys; mount -t tmpfs dev /dev; mdev -s\n' \
       'insmod /drm_display_helper.ko || echo NO_HELPER\n' + \
       ''.join('insmod /sim%d.ko silent=%d secs=%d action=%d 2>/dev/null &\n' % (i, s, t, a) for i, (s, a, t) in enumerate(CASES)) + \
       'wait\ndmesg | grep -E "BUG:|Oops|WARNING: (CPU|[a-z])|Call Trace|leaked" && echo KERNEL_WARN || echo KERNEL_CLEAN\necho GUEST_DONE\npoweroff -f\n'
fails = 0
def check(ok, what):
    global fails; fails += not ok; print(('ok   ' if ok else 'FAIL ') + what)
with tempfile.TemporaryDirectory() as tmp:
    t = pathlib.Path(tmp); os.chmod(t, 0o777); (t / 'root/bin').mkdir(parents=True)
    (t / 'root/bin/busybox').write_bytes((repo / 'kernel/out/busybox').read_bytes()); os.chmod(t / 'root/bin/busybox', 0o755)
    (t / 'root/drm_display_helper.ko').write_bytes((d / 'drm_display_helper.ko').read_bytes())
    ko = (d / 'mst_sim.ko').read_bytes()
    assert ko.count(b'MSTSIM t=') >= 1 and ko.count(b'mst_sim\0') >= 1
    for i in range(len(CASES)):   # a module per dock: another name for each, same length
        (t / f'root/sim{i}.ko').write_bytes(ko.replace(b'mst_sim\0', b'mst_si%d\0' % i).replace(b'MSTSIM t=', b'MSTSI%d t=' % i))
    extra = [('init', 0o100755, init.encode(), 0, 0)] + [(x, 0o40755, b'', 0, 0) for x in ('dev', 'proc', 'sys', 'tmp')]
    (t / 'rd.cpio').write_bytes(pack(str(t / 'root'), extra=extra)); (t / 'kernel').write_bytes(kernel.read_bytes())
    subprocess.run(['docker', 'run', '--rm', '--device', '/dev/kvm', '--network', 'none', '-v', f'{t}:/q', 'dessert-qemu', 'timeout', '110', 'qemu-system-x86_64',
                    '-machine', 'pc,accel=kvm', '-cpu', 'max', '-m', '1024', '-smp', '4', '-display', 'none', '-no-reboot', '-serial', 'file:/q/serial.log',
                    '-kernel', '/q/kernel', '-initrd', '/q/rd.cpio', '-append', 'console=ttyS0 8250.nr_uarts=1 panic=-1 loglevel=8 rdinit=/init'])
    out = (t / 'serial.log').read_text(errors='replace').replace('\r', '')
if os.environ.get('MST_LOG'): pathlib.Path(os.environ['MST_LOG']).write_text(out)
R = {}
for i in range(len(CASES)):
    m = re.search(r'MSTSI%d t=\d+ RESULT silent=\S+ action=\S+ asked=(\d+) answered=(\d) known=(\d)' % i, out)
    R[i] = (int(m[1]), int(m[2]), int(m[3])) if m else None
    print('  dock %d %s: asked, answered, known = %s' % (i, CASES[i], R[i]))
asleep = {int(a): int(b) for a, b in re.findall(r'MSTSI(\d) t=\d+ asleep, asked (\d+)', out)}
awake = {int(a): int(b) for a, b in re.findall(r'MSTSI(\d) t=\d+ resume, asked (\d+)', out)}
check(R[0] == (1, 1, 1), 'a dock that answers is asked once')
if old: check(R[1] == (1, 0, 0), 'old kernel: a dock that is silent once is never asked again, its monitors stay unknown')
else:
    check(R[1] == (2, 1, 1), 'silent once: asked again, monitors known')
    check(R[2] == (4, 1, 1), 'silent three times: monitors known')
    check(R[3] == (6, 0, 0), 'always silent: 6 tries, then no more')
    check(bool(R[4]) and R[4][0] <= 2 and R[4][2] == 0, 'unplugged: not asked any more')
    check(bool(R[5]) and R[5][2] == 0, 'unplugged around an answer: nothing left behind')
    check(asleep.get(6) == awake.get(6) and 6 in asleep, 'asleep: not asked')
    check(bool(R[6]) and R[6][0] > awake.get(6, 99), 'awake again: asked again')
    check(bool(R[7]) and R[7][1:] == (1, 1), 'silent, asleep, awake: monitors known')
    check(bool(R[8]) and R[8][0] <= 2, 'driver removed while waiting: stops')
check('KERNEL_CLEAN' in out and 'GUEST_DONE' in out and 'NO_HELPER' not in out, 'no kernel warning')
print('MST_RETRY_TEST_' + ('FAIL' if fails else 'PASS')); sys.exit(bool(fails))
