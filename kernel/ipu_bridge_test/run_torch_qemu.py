#!/usr/bin/env python3
"""run_torch_qemu.py KERNEL MODULES_DIR CAMTEST_KO DESSERT_TORCH_KO BUSYBOX

dessert-torch.ko (kernel/dessert_torch) in QEMU against the fake TPS68470 of camtest.c, with the shipped PMIC driver and the HP Elite x2 1012 G2's
ACPI layout (run_hp1012_rear_qemu.py's SSDT). Checks the register sequence against HP's Windows driver (HANDOFF.md 2026-12-21): torch limit 195 mA
(WLEDMAXT 6), flash/red-eye/focus-assist limits 0, WLEDCTL 0x55 then 0x75 (LED1), the 5 s watchdog refresh, off = WLEDCTL 0; the LED fault
fallback to LED2 with led=0; and that other boards and models are refused without a write. Prints TORCH_TEST_PASS."""
import pathlib
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

HERE = pathlib.Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parents[1] / 'lapis/qemu')]
from run_hp1012_rear_qemu import HP, OTHER, PMIC_MODS, load_order, ssdt  # noqa: E402
from cpio_tree import pack_entries as cpio  # noqa: E402

# name, model, card byte, torch args, camtest ledf, loads, WLEDCTL writes (changes only) after "on"
CASES = [
    ('CRD-G2 board, LED1', HP, 0x50, '', 0, True, ['55', '75']),
    ('CRD-G board, LED1', HP, 0x30, '', 0, True, ['55', '75']),
    ('led=0, LED1 faults: moves to LED2', HP, 0x50, 'led=0', 1, True, ['55', '75', '00', '4d', '6d']),
    ('led=3: both LEDs', HP, 0x50, 'led=3', 0, True, ['45', '65']),
    ('unknown board design: refused', HP, 0x20, '', 0, False, []),
    ('another model: refused', OTHER, 0x50, '', 0, False, []),
]
WLED = {f'{r:02x}' for r in range(0x29, 0x37)}


def init(mods, args, ledf):
    L = '/sys/class/leds/white:torch'
    st = '$b cat /sys/module/camtest/parameters/state'
    s = ['#!/bin/busybox sh', 'b=/bin/busybox', '$b mount -t proc proc /proc; $b mount -t sysfs sys /sys; $b mknod /dev/kmsg c 1 11',
         'mark() { echo "dessert-torch KM_$1" > /dev/kmsg; }',
         f'$b insmod /camtest.ko ledf={ledf}; echo "RC camtest $?"']
    s += [f'$b insmod /mods/{pathlib.Path(m).stem}.ko; echo "RC {pathlib.Path(m).stem} $?"' for m in mods]
    s += ['$b sleep 1', 'mark LOAD', f'$b insmod /dessert-torch.ko {args}; echo "TORCH_RC $?"', 'mark ON',
          f'[ -e {L} ] && {{ echo 6 > {L}/brightness; $b sleep 1; echo "ON $({st})"; $b sleep 6; echo "LATER $({st})"; mark LEVEL;',
          f'  echo 255 > {L}/brightness; echo 3 > {L}/brightness; $b sleep 1; echo "LEVEL $($b cat {L}/brightness)"; mark OFF;',
          f'  echo 0 > {L}/brightness; $b sleep 1; echo "OFF $({st})"; $b rmmod dessert_torch; echo "RMMOD $?"; }}',
          "$b dmesg | $b grep -E 'camtest|dessert-torch|BUG|Oops|WARNING|Call Trace' | $b sed 's/^/LOG /'", 'echo TEST_END', '$b poweroff -f']
    return ('\n'.join(s) + '\n').encode()


def boot(case, kernel, moddir, extra, tmp, i):
    _, (vendor, product), card, args, ledf, _, _ = case
    mods = load_order(moddir, PMIC_MODS)
    files = [(d, 0o40755, b'') for d in ('dev', 'proc', 'sys', 'bin', 'mods')] + [('dev/console', 0o20600, b''), ('init', 0o100755, init(mods, args, ledf))]
    files += extra + [(f'mods/{pathlib.Path(m).stem}.ko', 0o100644, (moddir / m).read_bytes()) for m in mods]
    pathlib.Path(tmp, f'rd{i}').write_bytes(cpio(files))
    pathlib.Path(tmp, f'ssdt{i}').write_bytes(ssdt(card, 0))
    r = subprocess.run(['qemu-system-x86_64', '-machine', 'q35', '-cpu', 'Skylake-Client', '-m', '1024', '-smp', '2', '-nographic', '-no-reboot',
                        '-nic', 'none', '-kernel', kernel, '-initrd', f'{tmp}/rd{i}', '-acpitable', f'file={tmp}/ssdt{i}',
                        '-smbios', f'type=1,manufacturer={vendor},product={product}', '-append',
                        'console=ttyS0 8250.nr_uarts=1 panic=-1 loglevel=3 rdinit=/init'],
                       capture_output=True, text=True, errors='replace', timeout=300)
    return r.stdout + r.stderr


def state(log, tag):
    m = re.search(rf'^{tag} (.*)', log, re.M)
    return dict(x.split('=') for x in m[1].split()) if m else {}


def check(case, log):
    _, _, _, _, _, loads, ctl = case
    bad = []
    if 'TEST_END' not in log or re.search(r'BUG:|Oops|WARNING:|Call Trace', log):
        bad.append('kernel trouble or no end')
    bad += ['insmod ' + m for m in re.findall(r'^RC (\S+) [1-9]', log, re.M)]
    rc = re.search(r'^TORCH_RC (\d+)', log, re.M)
    if not rc or (rc[1] == '0') != loads:
        bad.append(f'insmod dessert-torch rc {rc and rc[1]}, wanted {"0" if loads else "an error"}')
    part = lambda a, b: log.split(a, 1)[-1].split(b, 1)[0] if a in log else ''
    w = lambda text: [x for x in re.findall(r'camtest: pmic (\w\w)=(\w\w)', text) if x[0] in WLED]
    if w(part('KM_LOAD', 'TEST_END')) and not loads:
        bad.append(f'WLED registers written: {w(log)}')
    if not loads:
        return bad
    on = w(part('KM_ON', 'KM_LEVEL'))
    if [v for r, v in on if r == '36'] != ctl:
        bad.append(f'WLEDCTL {[v for r, v in on if r == "36"]}, wanted {ctl}')
    want = [('34', '06'), ('35', '06'), ('29', '01'), ('2d', '06')]
    if [x for x in on if x[0] != '36'][:4] != want:
        bad.append(f'on: {on}, wanted first {want}')
    alls = w(log)
    bad += [f'limit {r}={v}' for r, v in alls if r in ('2c', '2e', '2f') and v != '00' or r == '2d' and v != '06']
    bad += [f'current {r}={v} over 195 mA' for r, v in alls if r in ('34', '35') and int(v, 16) > 6]
    bad += [f'boost clock {r}={v}' for r, v in alls if r == '31' and int(v, 16) & 8]
    s1, s2, s3 = state(log, 'ON'), state(log, 'LATER'), state(log, 'OFF')
    if s1.get('wledctl') != ctl[-1]:
        bad.append(f'not on after "6": {s1}')
    if int(s2.get('wledctl_writes', 0)) <= int(s1.get('wledctl_writes', 0)):
        bad.append('no watchdog refresh within 6 s')
    if re.search(r'^LEVEL (\d+)', log, re.M) is None or re.search(r'^LEVEL (\d+)', log, re.M)[1] != '3':
        bad.append('brightness 3 not kept')
    if [x for x in w(part('KM_LEVEL', 'KM_OFF')) if x[0] in ('34', '35')] != [('34', '03'), ('35', '03')]:
        bad.append(f'level change: {w(part("KM_LEVEL", "KM_OFF"))}')
    if s3.get('wledctl') != '00' or not re.search(r'^RMMOD 0', log, re.M):
        bad.append(f'not off / not unloaded: {s3}')
    return bad


def main():
    kernel, moddir, camtest, torch, busybox = sys.argv[1:6]
    moddir = pathlib.Path(moddir)
    extra = [(n, 0o100755, pathlib.Path(p).read_bytes()) for n, p in (('camtest.ko', camtest), ('dessert-torch.ko', torch), ('bin/busybox', busybox))]
    fails = 0
    with tempfile.TemporaryDirectory() as tmp, ThreadPoolExecutor(3) as ex:
        logs = list(ex.map(lambda a: boot(a[1], kernel, moddir, extra, tmp, a[0]), enumerate(CASES)))
    for case, log in zip(CASES, logs):
        bad = check(case, log)
        print(('FAIL ' if bad else 'ok   ') + case[0] + (': ' + '; '.join(bad) if bad else ''))
        if bad or '-v' in sys.argv:
            fails += bool(bad)
            print('\n'.join(x for x in log.splitlines() if re.match(r'(RC|TORCH|ON|LATER|LEVEL|OFF|RMMOD|LOG|TEST)', x)) or log[-3000:])
    print('TORCH_TEST_' + ('FAIL' if fails else 'PASS'))
    return fails


if __name__ == '__main__':
    sys.exit(main())
