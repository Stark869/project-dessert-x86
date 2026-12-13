#!/usr/bin/env python3
"""test_google_stage_qemu.py: the direct install from Google end to end on real data, as root under our kernel in QEMU, with no test
shortcuts (SYSUPDATE_TEST unset): a DESSERTSYS (FAT32) holding an installed set of Google build 16833189 with google-ota.pub, and the
super.img the app makes from Google's real 16833189 -> 17068098 delta (build/ota/e2e/new: byte-identical, tools/test_google_delta.sh).

  1. google-stage (the app's request): Google's signature, every partition, the port check through real loop/erofs mounts, the copy
     to DESSERTSYS -> a local bundle in update.inbox
  2. boot (stage0): su_verify_local again, the switch, trying (local=1)
  3. the next boot sees boot_completed in the tried boot's kmsg.log: committed; info/audit say local=google, nothing modified
  4. a second stage whose super.img is changed on DESSERTSYS after staging is refused at boot, the installed set untouched

    tools/test_google_stage_qemu.py [--kernel usb/out/BOOTX64.EFI]   -> GOOGLE_STAGE_QEMU_PASS

Needs docker (dessert-qemu), build/ota (the real delta package and e2e/new/super.img) and about 9 GB free in build/ (sparse disks,
deleted afterwards). Nothing here goes into git.
"""
import argparse, hashlib, importlib.util, os, pathlib, shutil, struct, subprocess, sys, zipfile

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent
spec = importlib.util.spec_from_file_location('tbc', HERE / 'test_bow_checkpoint.py')
tbc = importlib.util.module_from_spec(spec); spec.loader.exec_module(tbc)
MAIN = pathlib.Path(subprocess.run(['git', '-C', str(ROOT), 'rev-parse', '--path-format=absolute', '--git-common-dir'],
                                   capture_output=True, text=True).stdout.strip()).parent

OLD_FP = 'Android/desktop_system/desktop:17/CL3B.260622.286.R2/16833189:user/release-keys'
GETPROP = '''#!/bin/sh
# Android's getprop as 16833189 answers it (the VM has no Android)
case "$1" in
  ro.build.version.release) echo 17;; ro.build.id) echo CL3B.260622.286.R2;; ro.build.date.utc) echo 1793825785;;
  ro.dessert.software_rendering) echo 0;; *) echo;;
esac
'''
INIT = r'''#!/bin/busybox sh
/bin/busybox mkdir -p /bin /proc /sys /dev /tmp /p /data /efi/EFI/BOOT
/bin/busybox --install -s /bin
export PATH=/bin
mount -t proc p /proc; mount -t sysfs s /sys; mount -t tmpfs t /tmp; mdev -s
for i in $(seq 1 100); do mdev -s; [ -b /dev/nvme2n1 ] && break; sleep 0.1; done
for i in $(seq 0 15); do [ -b /dev/loop$i ] || mknod /dev/loop$i b 7 $i; done
dev() { for d in /sys/block/nvme*n1; do [ "$(tr -d ' ' < $d/device/serial)" = "$1" ] && echo /dev/${d##*/}; done; }
SUP=$(dev SUPER); SYS=$(dev DESSERTSYS); DAT=$(dev DATA)
{ mkdosfs -n DESSERTSYS $SYS && mount -t vfat $SYS /p && mkdosfs -n DATA $DAT && mount -t vfat $DAT /data; } >/dev/null 2>&1 || echo SETUP_FAIL
mkdir -p /p/dessert /data/app && cp -r /g/. /p/dessert/ && cp /k/BOOTX64.EFI /efi/EFI/BOOT/ && cp /new/super.layout /new/google.proof /data/app/ || echo SETUP_FAIL
dd if=$SUP of=/data/app/super.img bs=4M 2>/dev/null || echo SETUP_FAIL
echo "SRC_SIZE $(stat -c %s /data/app/super.img) $(cat /sys/block/${SUP#/dev/}/size) $(grep -E ' /p | /data ' /proc/mounts | cut -d' ' -f1-3 | tr '\n' ' ')"
echo "SRC_SHA $(sha256sum /data/app/super.img | cut -c1-64)"
G=/p/dessert
echo "SNAP0 $(cd $G && find . -type f ! -path './logs/*' | sort | xargs sha256sum | sha256sum | cut -c1-16)"
SU_BB=/bin/busybox sh $G/sysupdate.sh google-stage /data/app/super.img /data/app/super.layout /data/app/google.proof --dessert $G --seq 202612110000 > /tmp/o 2>&1
echo "GS_RC $?"; sed 's/^/GS| /' /tmp/o | tail -n 6
echo "INBOX $(ls $G/update.inbox | tr '\n' ' ')"
echo "LOOPS1 $(losetup -a | wc -l) $(grep -c erofs /proc/mounts)"
mkdir -p $G/logs/boot-1
sh $G/sysupdate.sh boot $G $G/logs/boot-1 1 --efi-dir /efi --dev $SYS > /tmp/o 2>&1
echo "BOOT1_RC $?"; grep -E 'local bundle|refused|ERROR' /tmp/o | sed 's/^/B1| /'
echo "STATE1 $(grep -E '^(phase|local|google_new)=' $G/update/state 2>/dev/null | tr '\n' ' ')"
echo "MAN1 $(grep -E '^(seq|google_build) ' $G/system.manifest | tr '\n' ' ')"
echo "SUPER1 $(stat -c %s $G/super.img) $(grep -c '^# build Android/desktop_system/desktop:17/CL3B.260622.301.R2/17068098:' $G/patched/MANIFEST)"
echo 'x caller=T1;init: processing action (sys.boot_completed=1)' > $G/logs/boot-1/kmsg.log
mkdir -p $G/logs/boot-2
sh $G/sysupdate.sh boot $G $G/logs/boot-2 2 --efi-dir /efi --dev $SYS > /tmp/o 2>&1
echo "BOOT2_RC $? $([ -f $G/update/state ] && echo pending || echo committed)"
echo "INFO $(sh $G/sysupdate.sh info $G | grep -E '^(local|google_build|seq)=' | tr '\n' ' ')"
echo "AUDIT $(sh $G/sysupdate.sh audit $G | grep -E '^(local|modified|changed|missing|added)' | tr '\n' ' ')"
echo "LOOPS2 $(losetup -a | wc -l) $(grep -c erofs /proc/mounts)"
echo "SNAP1 $(cd $G && find . -type f ! -path './logs/*' ! -path './update/*' ! -path './update.*' | sort | xargs sha256sum | sha256sum | cut -c1-16)"
# 4. stage again (a newer seq, same build), then change super.img's vendor_a on DESSERTSYS before the restart
cp $G/system.manifest /tmp/m1
SU_BB=/bin/busybox sh $G/sysupdate.sh google-stage /data/app/super.img /data/app/super.layout /data/app/google.proof --dessert $G --seq 202612120000 > /tmp/o 2>&1
echo "GS2_RC $?"
L=$(ls -d $G/update.inbox/*-local)
printf X | dd of=$L/files/super.img bs=1 seek=$((2224128 * 512 + 4096 * 7 + 5)) conv=notrunc 2>/dev/null
mkdir -p $G/logs/boot-3
sh $G/sysupdate.sh boot $G $G/logs/boot-3 3 --efi-dir /efi --dev $SYS > /tmp/o 2>&1
echo "BOOT3_RC $? $([ -f $G/update/state ] && echo pending || echo none) $(cmp -s /tmp/m1 $G/system.manifest && echo same || echo changed)"
echo "STATUS3 $(tail -n 1 $G/update/status.txt)"
sync; umount /p
echo END
poweroff -f
'''


def payload_metadata(pkg):
    """payload.bin's header + manifest + metadata signature (= what the app writes as google.proof)."""
    with zipfile.ZipFile(pkg) as z:
        i = z.getinfo('payload.bin')
    with open(pkg, 'rb') as f:
        f.seek(i.header_offset)
        h = f.read(30)
        off = i.header_offset + 30 + struct.unpack('<H', h[26:28])[0] + struct.unpack('<H', h[28:30])[0]
        f.seek(off)
        hd = f.read(24)
        ms, ss = struct.unpack('>Q', hd[12:20])[0], struct.unpack('>I', hd[20:24])[0]
        f.seek(off)
        return f.read(24 + ms + ss)


def manifest(files, kernel):
    """An installed system.manifest (not signature-checked on the laptop: the bundle that installed it was)."""
    lines = ['dessert86-system-set 1', 'seq 100', 'commit ' + '1' * 40, 'google_build 16833189', 'google_fingerprint ' + OLD_FP,
             'created 2026-12-01T00:00:00Z']
    dirs = sorted({p.rsplit('/', 1)[0] for p in files if '/' in p})
    lines += ['d ' + d for d in dirs]
    lines += ['f %s %d %s' % (hashlib.sha256(files[p]).hexdigest(), len(files[p]), p) for p in sorted(files)]
    lines.append('k %s %d EFI/BOOTX64.EFI' % (hashlib.sha256(kernel).hexdigest(), len(kernel)))
    lines.append('end %d' % (len(dirs) + len(files) + 1))
    return ('\n'.join(lines) + '\n').encode()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--kernel', default=str(ROOT / 'usb' / 'out' / 'BOOTX64.EFI'))
    ap.add_argument('--busybox', default=str(MAIN / 'kernel' / 'out' / 'busybox'))
    a = ap.parse_args()
    new = MAIN / 'build' / 'ota' / 'e2e' / 'new'
    old = MAIN / 'build' / 'ota' / 'e2e' / 'old'
    pkgs = sorted((MAIN / 'build' / 'ota').glob('pkg-*.zip'))
    if not (new / 'super.img').is_file() or not (old / 'super.layout').is_file() or not pkgs:
        print('skip: no build/ota data'); print('GOOGLE_STAGE_QEMU_PASS (skipped)'); return 0
    W = MAIN / 'build' / 'google-stage-qemu.work'
    shutil.rmtree(W, ignore_errors=True); W.mkdir(parents=True)
    try:
        # the installed set (16833189): the real scripts and keys of this checkout, a small stand-in for the old super.img
        key = W / 'k.pem'
        subprocess.run(['openssl', 'genrsa', '-out', str(key), '3072'], check=True, capture_output=True)
        mod = subprocess.run(['openssl', 'rsa', '-in', str(key), '-noout', '-modulus'], check=True, capture_output=True, text=True).stdout.split('=')[1].strip()
        pman = (ROOT / 'usb' / 'patched' / 'MANIFEST').read_text()
        pman = '\n'.join(('# build ' + OLD_FP) if l.startswith('# build ') else l for l in pman.split('\n'))
        files = {
            'sysupdate.sh': (ROOT / 'usb' / 'sysupdate.sh').read_bytes(), 'hook.sh': (ROOT / 'usb' / 'hook.sh').read_bytes(),
            'early_patch.sh': (ROOT / 'usb' / 'early_patch.sh').read_bytes(), 'port_anchors.txt': (ROOT / 'usb' / 'port_anchors.txt').read_bytes(),
            'google-ota.pub': (ROOT / 'usb' / 'google-ota.pub').read_bytes(), 'patched/MANIFEST': pman.encode(),
            'sysupdate.pub': ('gbos86-sysupdate-key 1\nrsa3072 %s\n' % mod.upper()).encode(),
            'super.img': b'the installed 16833189 super.img (stand-in)\n', 'super.layout': (old / 'super.layout').read_bytes(),
        }
        kernel = b'kernel stand-in\n'
        cp = [('bin', b'', 0o40755, 0, 0), ('dev', b'', 0o40755, 0, 0), ('dev/console', b'', 0o20600, 5, 1), ('g', b'', 0o40755, 0, 0),
              ('g/patched', b'', 0o40755, 0, 0), ('k', b'', 0o40755, 0, 0), ('new', b'', 0o40755, 0, 0),
              ('bin/busybox', pathlib.Path(a.busybox).read_bytes(), 0o100755, 0, 0), ('bin/getprop', GETPROP.encode(), 0o100755, 0, 0),
              ('init', INIT.encode(), 0o100755, 0, 0), ('k/BOOTX64.EFI', kernel, 0o100644, 0, 0),
              ('g/system.manifest', manifest(files, kernel), 0o100644, 0, 0),
              ('new/super.layout', (new / 'super.layout').read_bytes(), 0o100644, 0, 0),
              ('new/google.proof', payload_metadata(pkgs[0]), 0o100644, 0, 0)]
        cp += [('g/' + p, b, 0o100644, 0, 0) for p, b in files.items()]
        (W / 'rd.cpio').write_bytes(tbc.cpio(cp))
        shutil.copy(a.kernel, W / 'kernel.efi')
        for name, size in (('sys.img', 10 << 30), ('data.img', 5 << 30)):
            with open(W / name, 'wb') as f: f.truncate(size)
        kvm = os.access('/dev/kvm', os.R_OK | os.W_OK)
        cmd = ['docker', 'run', '--rm', '--network', 'none'] + (['--device', '/dev/kvm'] if kvm else []) + [
               '-v', '%s:/q' % W, '-v', '%s:/s:ro' % new, 'dessert-qemu', 'qemu-system-x86_64'] + (['-enable-kvm', '-cpu', 'host'] if kvm else ['-cpu', 'max']) + [
               '-machine', 'q35', '-m', '2048', '-smp', '2', '-nographic', '-no-reboot', '-nic', 'none',
               '-kernel', '/q/kernel.efi', '-initrd', '/q/rd.cpio',
               '-drive', 'file=/s/super.img,if=none,id=d0,format=raw,readonly=on', '-device', 'nvme,drive=d0,serial=SUPER',
               '-drive', 'file=/q/sys.img,if=none,id=d1,format=raw,cache=unsafe', '-device', 'nvme,drive=d1,serial=DESSERTSYS',
               '-drive', 'file=/q/data.img,if=none,id=d2,format=raw,cache=unsafe', '-device', 'nvme,drive=d2,serial=DATA',
               '-append', 'console=ttyS0 8250.nr_uarts=1 panic=-1 loglevel=3 rdinit=/init']
        out = subprocess.run(cmd, capture_output=True, text=True, errors='replace', timeout=3600).stdout.replace('\r', '')
        if 'END' not in out.split('\n'):
            print(out[-4000:]); print('FAIL: the VM did not finish'); return 1
        v = {}
        for l in out.split('\n'):
            k = l.split(' ', 1)
            if len(k) == 2 and k[0].isupper(): v.setdefault(k[0], k[1].strip())
        print('\n'.join(l for l in out.split('\n') if l[:3] in ('GS|', 'B1|') or l.startswith(('SRC_', 'SETUP'))))
        failed = 0
        def check(what, ok, detail=''):
            nonlocal failed
            print('%s %s%s' % ('ok  ' if ok else 'FAIL', what, '' if ok else ': ' + str(detail)))
            failed += 0 if ok else 1
        want = 'f49706750cdf0f94'
        check('setup (FAT32 DESSERTSYS and data, the app\'s super.img)', 'SETUP_FAIL' not in out and v.get('SRC_SHA', '').startswith(want), v.get('SRC_SHA'))
        check('google-stage: Google\'s signature, partitions, port check through mounts -> a local bundle', v.get('GS_RC') == '0'
              and v.get('INBOX', '').strip() == 'dessert86-update-202612110000-local', '%s %s' % (v.get('GS_RC'), v.get('INBOX')))
        check('google-stage releases its loop devices and mounts', v.get('LOOPS1') == '0 0', v.get('LOOPS1'))
        check('boot: checked again and switched in, trying a local set of build 17068098', v.get('BOOT1_RC') == '0'
              and 'phase=trying' in v.get('STATE1', '') and 'local=1' in v.get('STATE1', '') and 'google_new=17068098' in v.get('STATE1', ''), v.get('STATE1'))
        check('boot: system.manifest names build 17068098 and seq 202612110000', v.get('MAN1', '') == 'seq 202612110000 google_build 17068098', v.get('MAN1'))
        check('boot: super.img and patched/MANIFEST are the new ones', v.get('SUPER1') == '%d 1' % (new / 'super.img').stat().st_size, v.get('SUPER1'))
        check('next boot sees boot_completed: committed', v.get('BOOT2_RC') == '0 committed', v.get('BOOT2_RC'))
        check('info: local=google, build 17068098', 'local=google' in v.get('INFO', '') and 'google_build=17068098' in v.get('INFO', ''), v.get('INFO'))
        check('audit: local=google, nothing modified', 'local=google' in v.get('AUDIT', '') and 'modified=no' in v.get('AUDIT', ''), v.get('AUDIT'))
        check('boot releases its loop devices and mounts', v.get('LOOPS2') == '0 0', v.get('LOOPS2'))
        check('a super.img changed on DESSERTSYS after staging: refused at boot, nothing changed', v.get('GS2_RC') == '0'
              and v.get('BOOT3_RC') == '0 none same' and 'vendor_a in super.img is not the one Google signed' in v.get('STATUS3', ''),
              '%s / %s / %s' % (v.get('GS2_RC'), v.get('BOOT3_RC'), v.get('STATUS3')))
        print('GOOGLE_STAGE_QEMU_PASS' if not failed else '%d FAILED' % failed)
        return 1 if failed else 0
    finally:
        shutil.rmtree(W, ignore_errors=True)


if __name__ == '__main__':
    sys.exit(main())
