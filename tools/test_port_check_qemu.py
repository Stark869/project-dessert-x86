#!/usr/bin/env python3
"""test_port_check_qemu.py: usb/sysupdate.sh port-check on a real super.img through its mount path (su_super_mount: losetup at each
partition's offset, read-only erofs mounts laid out as stage0 does), as root under our kernel in QEMU. The report must equal the one
the same check gives on the extracted tree (tools/test_port_check.sh), line for line.

    tools/test_port_check_qemu.py [--super build/ota/e2e/new/super.img] [--kernel usb/out/BOOTX64.EFI]   -> PORT_CHECK_QEMU_PASS

Needs docker (dessert-qemu); the super.img is a read-only disk (never in git).
"""
import argparse, importlib.util, os, pathlib, shutil, subprocess, sys, tempfile

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent
spec = importlib.util.spec_from_file_location('tbc', HERE / 'test_bow_checkpoint.py')
tbc = importlib.util.module_from_spec(spec); spec.loader.exec_module(tbc)
MAIN = pathlib.Path(subprocess.run(['git', '-C', str(ROOT), 'rev-parse', '--path-format=absolute', '--git-common-dir'],
                                   capture_output=True, text=True).stdout.strip()).parent

INIT = r'''#!/bin/busybox sh
/bin/busybox mkdir -p /bin /proc /sys /dev /tmp
/bin/busybox --install -s /bin
export PATH=/bin
mount -t proc p /proc; mount -t sysfs s /sys; mdev -s
for i in $(seq 1 100); do mdev -s; [ -b /dev/nvme0n1 ] && break; sleep 0.1; done
for i in 0 1 2 3 4 5 6 7; do [ -b /dev/loop$i ] || mknod /dev/loop$i b 7 $i; done
echo PC_BEGIN
SU_BB=/bin/busybox sh /g/sysupdate.sh port-check /dev/nvme0n1 /g/super.layout --out /tmp/pc --dessert /g --running 17 CL3B.260622 1790000000 2>&1
echo "PC_RC $?"
echo "PC_MOUNTS $(grep -c erofs /proc/mounts) $(losetup -a 2>/dev/null | wc -l)"
echo PC_END
poweroff -f
'''


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--super', default=str(MAIN / 'build' / 'ota' / 'e2e' / 'new' / 'super.img'))
    ap.add_argument('--kernel', default=str(ROOT / 'usb' / 'out' / 'BOOTX64.EFI'))
    ap.add_argument('--busybox', default=str(MAIN / 'kernel' / 'out' / 'busybox'))
    ap.add_argument('--tree', default=str(MAIN / 'build' / 'port-check-trees' / '17068098'))
    a = ap.parse_args()
    sup = pathlib.Path(a.super)
    if not sup.is_file() or not (sup.parent / 'super.layout').is_file():
        print('skip: no %s' % sup); print('PORT_CHECK_QEMU_PASS (skipped)'); return 0
    W = pathlib.Path(tempfile.mkdtemp())
    try:
        files = [('bin', b'', 0o40755, 0, 0), ('dev', b'', 0o40755, 0, 0), ('dev/console', b'', 0o20600, 5, 1), ('g', b'', 0o40755, 0, 0),
                 ('g/patched', b'', 0o40755, 0, 0), ('bin/busybox', pathlib.Path(a.busybox).read_bytes(), 0o100755, 0, 0),
                 ('init', INIT.encode(), 0o100755, 0, 0)]
        for src, dst in (('usb/sysupdate.sh', 'g/sysupdate.sh'), ('usb/hook.sh', 'g/hook.sh'), ('usb/port_anchors.txt', 'g/port_anchors.txt'),
                         ('usb/patched/MANIFEST', 'g/patched/MANIFEST')):
            files.append((dst, (ROOT / src).read_bytes(), 0o100644, 0, 0))
        files.append(('g/super.layout', (sup.parent / 'super.layout').read_bytes(), 0o100644, 0, 0))
        (W / 'rd.cpio').write_bytes(tbc.cpio(files))
        shutil.copy(a.kernel, W / 'kernel.efi')
        cmd = ['docker', 'run', '--rm', '--network', 'none', '-v', '%s:/q' % W, '-v', '%s:/s:ro' % sup.parent, 'dessert-qemu', 'qemu-system-x86_64',
               '-machine', 'q35', '-cpu', 'max', '-m', '1024', '-smp', '2', '-nographic', '-no-reboot', '-nic', 'none',
               '-kernel', '/q/kernel.efi', '-initrd', '/q/rd.cpio',
               '-drive', 'file=/s/%s,if=none,id=d0,format=raw,readonly=on' % sup.name, '-device', 'nvme,drive=d0,serial=SUPER',
               '-append', 'console=ttyS0 8250.nr_uarts=1 panic=-1 loglevel=3 rdinit=/init']
        out = subprocess.run(cmd, capture_output=True, text=True, errors='replace', timeout=1800).stdout.replace('\r', '')
        if 'PC_END' not in out:
            print(out[-3000:]); print('FAIL: the VM did not finish'); return 1
        body = out[out.index('PC_BEGIN') + 9:out.index('PC_RC')].strip().splitlines()
        rc = out.split('PC_RC ')[1].split()[0]
        mounts = out.split('PC_MOUNTS ')[1].split('\n')[0].split()
        failed = 0
        def check(what, ok, detail=''):
            nonlocal failed
            print('%s %s%s' % ('ok  ' if ok else 'FAIL', what, '' if ok else ': ' + detail))
            failed += 0 if ok else 1
        check('port-check through the mounts: hash-only (rc %s)' % rc, rc == '0' and any(l.startswith('port-check: hash-only') for l in body),
              '\n'.join(l for l in body if l.startswith(('STOP', 'port-check', 'sysupdate'))))
        check('all mounts and loop devices released afterwards', mounts == ['0', '0'], ' '.join(mounts))
        tree = pathlib.Path(a.tree)
        if tree.is_dir():
            r = subprocess.run(['sh', str(ROOT / 'usb' / 'sysupdate.sh'), 'port-check', '--tree', str(tree), '--out', str(W / 'pc'), '--dessert', str(ROOT / 'usb'),
                                '--running', '17', 'CL3B.260622', '1790000000'], capture_output=True, text=True,
                               env=dict(os.environ, SU_BB=str(a.busybox)))
            check('same report as on the extracted tree (%d lines)' % len(body), r.stdout.strip().splitlines() == body,
                  '\n'.join(sorted(set(body) ^ set(r.stdout.strip().splitlines()))[:6]))
        print('PORT_CHECK_QEMU_PASS' if not failed else '%d FAILED' % failed)
        return 1 if failed else 0
    finally:
        shutil.rmtree(W)


if __name__ == '__main__':
    sys.exit(main())
