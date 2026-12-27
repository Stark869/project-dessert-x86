#!/usr/bin/env python3
"""QEMU load test of usb/kmod/wwan/*.ko on the shipped kernel (#70).

  python3 kernel/dessert_wwan/qemu_test.py BZIMAGE MODULES_ROOT
    BZIMAGE       kernel #70 (dessert-ksrc /build/out/arch/x86/boot/bzImage)
    MODULES_ROOT  the stick's modules tree root (…/dessert/modules: lib/modules/<release>/…), for usbnet, mii, cdc_ncm

Boots the kernel with a busybox initramfs (KVM, docker image dessert-qemu), loads usbnet's closure then the modem modules in
dependency order, and checks each one registers its driver in sysfs. QEMU has no DW5821e, so this checks admission (vermagic,
symbol CRCs, signature) and registration only. Prints WWAN_QEMU_TEST_PASS. DESSERT_BUSYBOX= names the busybox when kernel/out has none.
"""
import os, pathlib, subprocess, sys, tempfile

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parents[1]
BUSYBOX = pathlib.Path(os.environ.get('DESSERT_BUSYBOX', ROOT / 'kernel/out/busybox'))   # a static x86_64 busybox (kernel/out, not in git)
ORDER = ['cdc-wdm', 'usbserial', 'usb_wwan', 'option', 'qcserial', 'qmi_wwan', 'cdc_mbim']
DRIVERS = {  # module -> a sysfs path that exists once its driver is registered
    'cdc-wdm': '/sys/bus/usb/drivers/cdc_wdm', 'usbserial': '/sys/bus/usb-serial', 'option': '/sys/bus/usb-serial/drivers/option1',
    'qcserial': '/sys/bus/usb-serial/drivers/qcserial', 'qmi_wwan': '/sys/bus/usb/drivers/qmi_wwan',
    'cdc_mbim': '/sys/bus/usb/drivers/cdc_mbim', 'usb_wwan': '/sys/module/usb_wwan'}


def cpio(files):
    out = bytearray()
    for ino, (name, data, mode) in enumerate(files + [('TRAILER!!!', b'', 0)], 1):
        raw = name.encode() + b'\0'
        fields = [ino, mode, 0, 0, 1, 0, len(data), 0, 0, 0, 0, len(raw), 0]
        out += b'070701' + b''.join(b'%08x' % n for n in fields) + raw
        out += bytes(-len(out) % 4)
        out += data
        out += bytes(-len(out) % 4)
    return bytes(out)


def main():
    bz, mroot = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
    rel = next((mroot / 'lib/modules').iterdir()).name
    base = mroot / 'lib/modules' / rel / 'kernel/drivers/net'
    pre = [base / 'mii.ko', base / 'usb/usbnet.ko', base / 'usb/cdc_ether.ko', base / 'usb/cdc_ncm.ko']
    wwan = [ROOT / 'usb/kmod/wwan' / (m + '.ko') for m in ORDER]
    bb = BUSYBOX
    lines = ['#!/bin/busybox sh', '/bin/busybox --install -s /bin', 'export PATH=/bin',
             'mount -t proc p /proc; mount -t sysfs s /sys', 'echo "KERNEL $(uname -r) $(cat /proc/version | sed "s/.*#/#/" | cut -d" " -f1)"']
    for p in pre + wwan:
        lines.append('if insmod /m/%s 2>/tmp/e; then echo "LOAD-OK %s"; else echo "LOAD-FAIL %s $(cat /tmp/e)"; fi' % (p.name, p.stem, p.stem))
    for m, path in DRIVERS.items():
        lines.append('[ -e %s ] && echo "REG-OK %s" || echo "REG-FAIL %s"' % (path, m, m))
    lines += ['dmesg | grep -iE "taint|signature|version magic|disagrees|Unknown symbol" | sed "s/^/DMESG /"', 'echo QEMU-DONE', 'poweroff -f']
    files = [('bin', b'', 0o40755), ('proc', b'', 0o40755), ('sys', b'', 0o40755), ('tmp', b'', 0o40755), ('m', b'', 0o40755),
             ('bin/busybox', bb.read_bytes(), 0o100755), ('wwantest', '\n'.join(lines).encode() + b'\n', 0o100755)]
    files += [('m/' + p.name, p.read_bytes(), 0o100644) for p in pre + wwan]
    with tempfile.TemporaryDirectory() as t:
        (pathlib.Path(t) / 'i.cpio').write_bytes(cpio(files))
        (pathlib.Path(t) / 'bz').write_bytes(bz.read_bytes())
        r = subprocess.run(['docker', 'run', '--rm', '--device', '/dev/kvm', '-v', t + ':/t', '--entrypoint', 'timeout', 'dessert-qemu', '180',
                            'qemu-system-x86_64', '-enable-kvm', '-cpu', 'host', '-m', '1024', '-nographic', '-no-reboot',
                            '-kernel', '/t/bz', '-initrd', '/t/i.cpio', '-append', 'console=ttyS0 rdinit=/wwantest panic=-1 loglevel=3'],
                           capture_output=True, text=True, errors='replace')
    out = r.stdout + r.stderr
    if 'QEMU-DONE' not in out: print(out[-3000:])
    keep = [l.strip() for l in out.splitlines() if l.strip().split(' ')[0] in ('KERNEL', 'LOAD-OK', 'LOAD-FAIL', 'REG-OK', 'REG-FAIL', 'DMESG', 'QEMU-DONE')]
    print('\n'.join(keep))
    ok = 'QEMU-DONE' in out and 'LOAD-FAIL' not in out and 'REG-FAIL' not in out and not any(
        k in out for k in ('version magic', 'disagrees about version', 'Unknown symbol', 'module verification failed'))
    print('WWAN_QEMU_TEST_PASS' if ok else 'WWAN_QEMU_TEST_FAIL')
    sys.exit(0 if ok else 1)


main()
