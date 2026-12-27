#!/usr/bin/env python3
"""run_hp1012_rear_qemu.py KERNEL MODULES_DIR CAMTEST_KO IPU3_WEBCAM BUSYBOX

The HP Elite x2 1012 G2 cameras end to end in QEMU, with the shipped modules: an SSDT declares the PMIC INT3472:05, the rear OV8858 and the front
OV5670; camtest.ko (camtest.c) plays the three chips; QEMU's "edu" PCI device stands in for the IPU3 receiver (ipu3-cio2 new_id). Checks what
`ipu3-webcam --probe` (the program that feeds Android) finds, and that the PMIC is left alone where it must be.
MODULES_DIR is .../lib/modules/<release> with modules.dep. Prints HP1012_REAR_TEST_PASS."""
import pathlib
import re
import struct
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

HERE = pathlib.Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parents[1] / 'lapis/qemu')]
from run_bridge_qemu import pkg  # noqa: E402
from cpio_tree import pack_entries as cpio  # noqa: E402

HP = ('HP', 'HP Elite x2 1012 G2')
OTHER = ('HP', 'HP Elite x2 1012 G1')
BOTH, FRONT, NONE = ['ov5670', 'ov8858'], ['ov5670'], []
# name, model, card byte, rear port, silent rear, rear=0, receiver driver first, sensors the bridge program must find, PMIC rails may be touched
CASES = [
    ('CRD-G board', HP, 0x30, 0, 0, 0, 0, BOTH, 1),
    ('CRD-G2 board', HP, 0x50, 0, 0, 0, 0, BOTH, 1),
    ('receiver loaded first', HP, 0x30, 0, 0, 0, 1, BOTH, 1),
    ('rear never answers', HP, 0x30, 0, 1, 0, 0, FRONT, 1),
    ('rear never answers, receiver first', HP, 0x30, 0, 1, 0, 1, FRONT, 1),
    ('unknown board design', HP, 0x20, 0, 0, 0, 0, FRONT, 0),
    ('CAMERA_REAR=0', HP, 0x30, 0, 0, 1, 0, FRONT, 0),
    ('rear claims the front port', HP, 0x30, 1, 0, 0, 0, FRONT, 1),
    ('control: another model waits for the rear', OTHER, 0x30, 0, 0, 0, 0, NONE, 0),
]
PMIC_MODS = ['clk-tps68470', 'tps68470-regulator', 'gpio-tps68470', 'intel_skl_int3472_tps68470']
SENSOR_MODS = ['dw9714', 'ov8858', 'ov5670']


def name(n, value):
    return b'\x08' + n + value


def string(s):
    return b'\x0d' + s.encode() + b'\0'


def buf(data):
    return b'\x11' + pkg(b'\x0a' + bytes([len(data)]) + data)


def i2c(addr):
    src = b'\\_SB.I2CT\0'
    return b'\x8e' + struct.pack('<HBBBBHBHIH', 15 + len(src), 1, 0, 1, 2, 0, 1, 6, 400000, addr) + src


def dev(n, *items):
    return b'\x5b\x82' + pkg(n + b''.join(items))


def sensor(n, hid, port, lanes, lens, addrs, dep):
    ssdb = bytearray(108)
    ssdb[28], ssdb[29], ssdb[79] = port, lanes, lens
    ssdb[86:90] = (19200000).to_bytes(4, 'little')
    items = [name(b'_HID', string(hid)), name(b'_CRS', buf(b''.join(i2c(a) for a in addrs) + b'\x79\0')), name(b'SSDB', buf(bytes(ssdb)))]
    if dep:
        items.append(name(b'_DEP', b'\x12' + pkg(b'\x01\\\x2e_SB_CLP0')))
    return dev(n, *items)


def ssdt(card, rear_port):
    cldb = bytes([0, 2, 0, card]) + bytes(28)
    devs = dev(b'I2CT', name(b'_HID', string('DSRT0001')))
    for i in range(5):  # INT3472:00-04, so the PMIC is :05 as on the laptop
        devs += dev(b'DSC%d' % i, name(b'_HID', string('INT3472')), name(b'_UID', b'\x0a' + bytes([i])))
    devs += dev(b'CLP0', name(b'_HID', string('INT3472')), name(b'_UID', b'\x0a\x05'), name(b'_CRS', buf(i2c(0x4d) + b'\x79\0')),
                name(b'CLDB', buf(cldb)))
    devs += sensor(b'LNK0', 'INT3477', rear_port, 4, 2, [0x10, 0x0c], True)
    devs += sensor(b'LNK1', 'INT3479', 1, 2, 0, [0x36], False)
    aml = b'\x10' + pkg(b'\\_SB_' + devs)
    t = bytearray(b'SSDT' + (36 + len(aml)).to_bytes(4, 'little') + b'\x02\0' + b'DESSRT' + b'CAMTEST\0' + b'\x01\0\0\0' + b'TEST' + b'\x01\0\0\0' + aml)
    t[9] = -sum(t) & 255
    return bytes(t)


def load_order(moddir, wanted):
    dep = {}
    for line in (moddir / 'modules.dep').read_text().splitlines():
        k, v = line.split(':')
        dep[k] = v.split()
    by = {pathlib.Path(k).stem.replace('-', '_'): k for k in dep}
    out = []
    for w in wanted:
        k = by[w.replace('-', '_')]
        out += [p for p in reversed(dep[k]) if p not in out]
        out += [k] if k not in out else []
    return out


def init(mods, silent, off):
    s = ['#!/bin/busybox sh', 'b=/bin/busybox', '$b mount -t proc proc /proc; $b mount -t sysfs sys /sys; $b mount -t devtmpfs dev /dev 2>/dev/null',
         f'$b insmod /camtest.ko silent={silent}; echo "RC camtest $?"']
    for m in mods:
        stem = pathlib.Path(m).stem
        arg = ' rear=0' if off and stem in ('ipu-bridge', 'intel_skl_int3472_tps68470') else ''
        s.append(f'$b insmod /mods/{stem}.ko{arg}; echo "RC {stem} $?"')
        if stem == 'ipu3-cio2':
            s.append('echo 1234 11e8 > /sys/bus/pci/drivers/ipu3-cio2/new_id')
    s += ['$b sleep 4; $b mdev -s', 'for d in /sys/bus/i2c/devices/i2c-*; do [ -e $d/driver ] && echo "BOUND ${d##*/} $($b basename $($b readlink $d/driver))"; done',
          'echo "STATE $($b cat /sys/module/camtest/parameters/state)"', '/ipu3-webcam --probe | $b sed "s/^/CAM /"',
          "$b dmesg | $b grep -E 'camtest|CLDB|INT34|ipu|cio2|ov8858|ov5670|tps68470|BUG|Oops|WARNING|Call Trace|egulator' | $b sed 's/^/LOG /'",
          'echo TEST_END', '$b poweroff -f']
    return ('\n'.join(s) + '\n').encode()


def boot(case, kernel, moddir, extra, tmp, i):
    _, (vendor, product), card, port, silent, off, first, _, _ = case
    order = ['ipu3-cio2'] + PMIC_MODS + SENSOR_MODS if first else PMIC_MODS + SENSOR_MODS + ['ipu3-cio2']
    mods = load_order(moddir, order)
    files = [(d, 0o40755, b'') for d in ('dev', 'proc', 'sys', 'bin', 'mods')] + [('dev/console', 0o20600, b''), ('init', 0o100755, init(mods, silent, off))]
    files += extra + [(f'mods/{pathlib.Path(m).stem}.ko', 0o100644, (moddir / m).read_bytes()) for m in mods]
    pathlib.Path(tmp, f'rd{i}').write_bytes(cpio(files))
    pathlib.Path(tmp, f'ssdt{i}').write_bytes(ssdt(card, port))
    r = subprocess.run(['qemu-system-x86_64', '-machine', 'q35', '-cpu', 'Skylake-Client', '-m', '1024', '-smp', '2', '-nographic', '-no-reboot',
                        '-nic', 'none', '-device', 'edu', '-kernel', kernel, '-initrd', f'{tmp}/rd{i}', '-acpitable', f'file={tmp}/ssdt{i}',
                        '-smbios', f'type=1,manufacturer={vendor},product={product}', '-append',
                        'console=ttyS0 8250.nr_uarts=1 panic=-1 loglevel=3 rdinit=/init'],
                       capture_output=True, text=True, errors='replace', timeout=500)
    return r.stdout + r.stderr


def check(case, log):
    name_, model, card, port, silent, off, first, want, may_power = case
    bad = []
    cams = sorted(re.findall(r'^CAM (ov\w+)', log, re.M))
    if cams != want:
        bad.append(f'cameras {cams}, wanted {want}')
    if 'CLDB 00 02 00 %02x' % card not in log:
        bad.append('CLDB not logged')
    if re.search(r'^CAM ov5670 .*lens=[^-]', log, re.M) or want == BOTH and not re.search(r'^CAM ov8858 .*lens=dw9714', log, re.M):
        bad.append('the lens went to the wrong camera')
    if 'TEST_END' not in log or re.search(r'BUG:|Oops|WARNING:|Call Trace', log):
        bad.append('kernel trouble or no end')
    bad += ['insmod ' + m for m in re.findall(r'^RC (\S+) [1-9]', log, re.M)]
    st = re.search(r'^STATE (.*)', log, re.M)
    st = dict(x.split('=') for x in st[1].split()) if st else {}
    if st.get('powered') != '0' or st.get('gpdo') != '00' or st.get('aux') != '0/0' or any(st.get(k) != '0' for k in ('ana', 'core', 'sio', 'vcm')):
        bad.append(f'PMIC not idle at the end: {st}')
    writes = re.findall(r'camtest: pmic (\w\w)=(\w\w)', log)
    if not may_power and [w for w in writes if w[0] != '50']:
        bad.append(f'PMIC written: {writes}')
    allowed = {'41': {'6d'}, '42': {'0c'}, '3c': {'6d'}, '3f': {'34'}, '40': {'34'}}
    bad += [f'voltage register {r}={v}' for r, v in writes if r in allowed and v not in allowed[r]]
    bad += [f'unexpected register {r}={v}' for r, v in writes if r in ('3d', '3e', '45', '46') or '14' <= r <= '21' or r == '27']
    if (int(st.get('answered', 0)) > 0) != ('ov8858' in want):
        bad.append(f'rear sensor answered {st.get("answered")} times')
    return bad


def main():
    kernel, moddir, camtest, webcam, busybox = sys.argv[1:6]
    moddir = pathlib.Path(moddir)
    extra = [(n, 0o100755, pathlib.Path(p).read_bytes()) for n, p in (('camtest.ko', camtest), ('ipu3-webcam', webcam), ('bin/busybox', busybox))]
    fails = 0
    with tempfile.TemporaryDirectory() as tmp, ThreadPoolExecutor(3) as ex:
        logs = list(ex.map(lambda a: boot(a[1], kernel, moddir, extra, tmp, a[0]), enumerate(CASES)))
    for case, log in zip(CASES, logs):
        bad = check(case, log)
        print(('FAIL ' if bad else 'ok   ') + case[0] + ': ' + ('; '.join(bad) if bad else 'cameras ' + (', '.join(case[7]) or 'none')))
        if bad or '-v' in sys.argv:
            fails += bool(bad)
            print('\n'.join(x for x in log.splitlines() if re.match(r'(RC|BOUND|STATE|CAM|LOG|TEST)', x)) or log[-3000:])
    print('HP1012_REAR_TEST_' + ('FAIL' if fails else 'PASS'))
    return fails


if __name__ == '__main__':
    sys.exit(main())
