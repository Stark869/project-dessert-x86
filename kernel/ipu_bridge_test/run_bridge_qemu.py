#!/usr/bin/env python3
"""run_bridge_qemu.py KERNEL IPU_BRIDGE_KO BRIDGE_PROBE_KO BUSYBOX

Boots KERNEL in QEMU with an SSDT that declares the HP Elite x2 1012 G2's three camera sensors and checks which ones ipu-bridge connects:
only the front OV5670 (INT3479) on that model, all three on any other. bridge_probe.ko (bridge_probe.c) stands in for the receiver.
Prints IPU_BRIDGE_SKIP_TEST_PASS."""
import pathlib
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[2] / 'lapis/qemu'))
from cpio_tree import pack_entries as cpio  # noqa: E402

ALL = ['INT3477', 'INT3479', 'INT347E']
CASES = [  # vendor, product, sensors that must be connected
    ('HP', 'HP Elite x2 1012 G2', ['INT3479']),
    ('HP', 'HP Elite x2 1012 G1', ALL),
    ('Dell Inc.', 'Latitude 5290 2-in-1', ALL),
]
INIT = b'''#!/bin/busybox sh
/bin/busybox mount -t proc proc /proc
/bin/busybox insmod /ipu-bridge.ko; echo "RC bridge $?"
/bin/busybox insmod /bridge_probe.ko; echo "RC probe $?"
/bin/busybox dmesg | /bin/busybox grep -E 'bridge.probe|ipu.bridge|signature|BUG|Oops|WARNING' | /bin/busybox sed 's/^/LOG /'
echo TEST_END
/bin/busybox poweroff -f
'''


def pkg(body):
    n = len(body) + 1
    if n < 64:
        return bytes([n]) + body
    n += 1
    return bytes([0x40 | (n & 15), n >> 4]) + body


def ssdt():
    dev = b''.join(b'\x5b\x82' + pkg(b'CAM%d' % i + b'\x08_HID\x0d' + h.encode() + b'\0') for i, h in enumerate(ALL))
    aml = b'\x10' + pkg(b'\\_SB_' + dev)
    t = bytearray(b'SSDT' + (36 + len(aml)).to_bytes(4, 'little') + b'\x02\0' + b'DESSRT' + b'CAMTEST\0' + b'\x01\0\0\0' + b'TEST' +
                  b'\x01\0\0\0' + aml)
    t[9] = -sum(t) & 255
    return bytes(t)


def boot(case, kernel, tmp, i):
    vendor, product, _ = case
    log = subprocess.run(['qemu-system-x86_64', '-machine', 'q35', '-cpu', 'Skylake-Client', '-m', '1024', '-smp', '2', '-nographic',
                          '-no-reboot', '-nic', 'none', '-kernel', kernel, '-initrd', f'{tmp}/rd.cpio', '-acpitable', f'file={tmp}/ssdt.aml',
                          '-smbios', f'type=1,manufacturer={vendor},product={product}', '-append',
                          'console=ttyS0 8250.nr_uarts=1 panic=-1 loglevel=4 rdinit=/init'],
                         capture_output=True, text=True, errors='replace', timeout=400)
    return log.stdout + log.stderr


def main():
    kernel, bridge, probe, busybox = sys.argv[1:5]
    rd = lambda p: pathlib.Path(p).read_bytes()  # noqa: E731
    bad = 0
    with tempfile.TemporaryDirectory() as tmp:
        files = [(d, 0o40755, b'') for d in ('dev', 'proc', 'bin')] + [
            ('dev/console', 0o20600, b''), ('bin/busybox', 0o100755, rd(busybox)), ('init', 0o100755, INIT),
            ('ipu-bridge.ko', 0o100644, rd(bridge)), ('bridge_probe.ko', 0o100644, rd(probe))]
        pathlib.Path(tmp, 'rd.cpio').write_bytes(cpio(files))
        pathlib.Path(tmp, 'ssdt.aml').write_bytes(ssdt())
        with ThreadPoolExecutor(len(CASES)) as ex:
            logs = list(ex.map(lambda a: boot(a[1], kernel, tmp, a[0]), enumerate(CASES)))
    for (vendor, product, want), log in zip(CASES, logs):
        got = sorted(re.findall(r'Found supported sensor (\w+):', log))
        skipped = sorted(re.findall(r'Skipping sensor (\w+):', log))
        ok = (got == want and skipped == [h for h in ALL if h not in want] and 'RC bridge 0' in log and 'RC probe 0' in log
              and f'init=0 endpoints={len(want)}' in log and 'TEST_END' in log and not re.search(r'BUG:|Oops|WARNING:', log))
        print('%s %s / %s: connected %s, skipped %s' % ('ok  ' if ok else 'FAIL', vendor, product, got, skipped))
        if not ok:
            bad = 1
            print('\n'.join(log.splitlines()[-40:]))
    print('IPU_BRIDGE_SKIP_TEST_' + ('FAIL' if bad else 'PASS'))
    return bad


if __name__ == '__main__':
    sys.exit(main())
