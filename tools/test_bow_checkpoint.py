#!/usr/bin/env python3
"""test_bow_checkpoint.py: the /data checkpoint (dm-bow + tools/dessert_bowrestore.c) against the real kernel, in QEMU.

    tools/test_bow_checkpoint.py [--kernel usb/out/BOOTX64.EFI] [--busybox PATH]    prints BOW_CHECKPOINT_TEST_PASS

For each case, a scratch 384 MiB ext4 image (made here with mkfs.ext4 -d, files of every size) is booted twice:
  boot 1: a bow target over the disk (DM ioctls, as stage0 does with Android's dmctl), the file system is mounted on it,
          trimmed (FITRIM) and the checkpoint started (bow/state 1); then thousands of writes: new files, rewritten and deleted
          files, a large file. Enough to fill several log blocks (log sequence > 0). Manifests before (A) and after (B).
  boot 2: no dm device. dessert-bowrestore on the raw disk, then the file system is mounted and its manifest (C) taken.
Cases (512-byte sectors, and restore again on a 4K-sector disk): restore (C = A), restore cut after N writes then run again (C = A), commit by the tool (C = B), commit by bow/state 2
in boot 1 (C = B, no checkpoint left), and a corrupted log (validation fails -> rolled forward, C = B). After each, the host's
e2fsck -fn must find the file system clean. Tests the shipped usb/installer/bin/dessert-bowrestore (refused when it is not built
from the current source). Needs docker (dessert-qemu) or qemu-system-x86_64, gcc, mkfs.ext4, e2fsck; no network.
"""
import argparse, os, pathlib, random, re, shutil, subprocess, sys, tempfile

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent


def cpio(files):
    """newc archive of (name, data, mode, major, minor), as kernel/test_kernel_qemu.py's."""
    out = bytearray()
    for ino, (name, data, mode, major, minor) in enumerate(files + [('TRAILER!!!', b'', 0, 0, 0)], 1):
        raw = name.encode() + b'\0'
        fields = [ino, mode, 0, 0, 1, 0, len(data), 0, 0, major, minor, len(raw), 0]
        out += b'070701' + b''.join(b'%08x' % n for n in fields) + raw
        out += bytes(-len(out) % 4)
        out += data
        out += bytes(-len(out) % 4)
    return bytes(out)

DMCREATE_C = r"""
/* test only: dmcreate NAME DEV SECTORS -> a "bow" target over DEV (what stage0 does with Android's dmctl); dmcreate NAME --delete */
#include <fcntl.h>
#include <linux/dm-ioctl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>
int main(int c, char **v) {
    int fd = open("/dev/mapper/control", O_RDWR);
    if (fd < 0) { perror("control"); return 1; }
    char buf[16384]; struct dm_ioctl *io = (struct dm_ioctl *)buf;
#define INIT(sz) memset(buf, 0, sizeof buf); io->version[0] = 4; io->data_size = sz; io->data_start = sizeof *io; strcpy(io->name, v[1])
    if (c == 3 && !strcmp(v[2], "--delete")) { INIT(sizeof buf); if (ioctl(fd, DM_DEV_REMOVE, io)) { perror("remove"); return 1; } return 0; }
    if (c != 4) return 2;
    INIT(sizeof buf);
    if (ioctl(fd, DM_DEV_CREATE, io)) { perror("create"); return 1; }
    INIT(sizeof buf);
    io->target_count = 1; io->flags = 0;
    struct dm_target_spec *t = (struct dm_target_spec *)(buf + sizeof *io);
    t->sector_start = 0; t->length = strtoull(v[3], 0, 10); strcpy(t->target_type, "bow");
    strcpy((char *)(t + 1), v[2]);
    t->next = 0;
    if (ioctl(fd, DM_TABLE_LOAD, io)) { perror("load"); return 1; }
    INIT(sizeof buf);
    if (ioctl(fd, DM_DEV_SUSPEND, io)) { perror("resume"); return 1; }
    printf("dm %s: dev %u:%u\n", v[1], (unsigned)(io->dev >> 8) & 0xfff, (unsigned)(io->dev & 0xff));
    return 0;
}
"""

INIT = r'''#!/bin/busybox sh
/bin/busybox mkdir -p /bin /proc /sys /dev /m
/bin/busybox --install -s /bin
export PATH=/bin
mount -t proc p /proc; mount -t sysfs s /sys; mount -t devtmpfs d /dev 2>/dev/null || mdev -s
arg() { sed -n "s/.*$1=\([a-z0-9_]*\).*/\1/p" /proc/cmdline; }
PHASE=$(arg bowphase); CASE=$(arg bowcase)
man() { (cd /m && find . -path ./lost+found -prune -o -type f -print | sort | xargs sha256sum | sha256sum | cut -c1-64); }
if [ "$PHASE" = 1 ]; then
  mkdir -p /dev/mapper; [ -c /dev/mapper/control ] || mknod /dev/mapper/control c 10 236
  for i in $(seq 1 100); do mdev -s; [ -b /dev/nvme0n1 ] && break; sleep 0.1; done
  /dmcreate bow /dev/nvme0n1 $(arg bowsectors) || { echo "BOW_ERROR dmcreate"; cat /proc/partitions; ls /dev | tr "\n" " "; dmesg | grep -i nvme | tail -5; poweroff -f; }
  for i in $(seq 1 50); do mdev -s; [ -b /dev/dm-0 ] && break; sleep 0.1; done
  mount -t ext4 /dev/dm-0 /m || { echo "BOW_ERROR mount dm-0"; poweroff -f; }
  echo "BOW_A $(man)"
  fstrim -v /m
  echo 1 > /sys/block/dm-0/bow/state && echo "BOW_STATE $(cat /sys/block/dm-0/bow/state)"
  # writes: rewrite existing files in place, delete a tree, many new small files, one large file
  for f in $(find /m/small -type f | head -n 900); do echo changed > "$f"; done
  rm -rf /m/tree
  mkdir -p /m/new
  for i in $(seq 1 1500); do dd if=/dev/urandom of=/m/new/f$i bs=4096 count=$((i % 3 + 1)) 2>/dev/null; done
  dd if=/dev/urandom of=/m/big/b0 bs=1M count=20 conv=notrunc 2>/dev/null
  dd if=/dev/urandom of=/m/large bs=1M count=24 2>/dev/null
  sync
  echo "BOW_B $(man)"
  [ "$CASE" = state2 ] && echo 2 > /sys/block/dm-0/bow/state && echo "BOW_STATE $(cat /sys/block/dm-0/bow/state)"
  umount /m; sync
  echo BOW_PHASE1_DONE
else
  for i in $(seq 1 100); do mdev -s; [ -b /dev/nvme0n1 ] && break; sleep 0.1; done
  /dessert-bowrestore status /dev/nvme0n1; echo "BOW_STATUS_RC $?"
  case $CASE in
    restore|corrupt) /dessert-bowrestore restore /dev/nvme0n1; echo "BOW_RC $?";;
    cut) /dessert-bowrestore restore /dev/nvme0n1 700; echo "BOW_CUT_RC $?"; /dessert-bowrestore restore /dev/nvme0n1; echo "BOW_RC $?";;
    commit) /dessert-bowrestore commit /dev/nvme0n1; echo "BOW_RC $?";;
    state2) echo "BOW_RC 0";;
  esac
  /dessert-bowrestore status /dev/nvme0n1; echo "BOW_STATUS2_RC $?"
  mount -t ext4 -o ro /dev/nvme0n1 /m && echo "BOW_C $(man)" && umount /m
  echo BOW_PHASE2_DONE
fi
sync
poweroff -f
'''


def qemu(kernel, rd, disk, append, lbs=512):
    # kernel, initramfs and disk all live in the work folder W (the kernel is copied there): with docker it is mounted at /q
    w = os.path.dirname(disk)
    q = (lambda p: p) if shutil.which('qemu-system-x86_64') else (lambda p: '/q/' + os.path.basename(p))
    cmd = ['qemu-system-x86_64', '-machine', 'q35', '-cpu', 'max', '-m', '1024', '-smp', '2', '-nographic', '-no-reboot',
           '-nic', 'none', '-kernel', q(kernel), '-initrd', q(rd), '-drive', 'file=%s,if=none,id=nv,format=raw,cache=unsafe' % q(disk), '-device', 'nvme,drive=nv,serial=BOWTEST,logical_block_size=%d,physical_block_size=%d' % (lbs, lbs),
           '-append', 'console=ttyS0 8250.nr_uarts=1 panic=-1 loglevel=4 rdinit=/init ' + append]
    if not shutil.which('qemu-system-x86_64'):
        cmd = ['docker', 'run', '--rm', '--network', 'none', '-v', '%s:/q' % w, 'dessert-qemu'] + cmd
    r = subprocess.run(cmd, capture_output=True, text=True, errors='replace', timeout=1800)
    return r.stdout + r.stderr


def val(out, key):
    m = re.findall(r'^%s (\S+)' % key, out, re.M)
    return m[-1] if m else None


def shipped_tool():
    """usb/installer/bin/dessert-bowrestore, the binary that ships, after checking it was built from tools/dessert_bowrestore.c as it is."""
    import hashlib
    b = ROOT / 'usb' / 'installer' / 'bin' / 'dessert-bowrestore'
    want = hashlib.sha256((HERE / 'dessert_bowrestore.c').read_bytes()).hexdigest()
    got = subprocess.run([str(b), 'version'], capture_output=True, text=True).stdout.split()
    if got[-1:] != [want]:
        raise SystemExit('FAIL: %s is stale (built from %s, source is %s): run tools/build_bowrestore.sh' % (b, got[-1:] or '?', want[:12]))
    return b


def make_image(path, seed):
    rnd = random.Random(seed)
    src = pathlib.Path(tempfile.mkdtemp())
    try:
        (src / 'small').mkdir()
        for i in range(1500):
            (src / 'small' / ('s%d' % i)).write_bytes(rnd.randbytes(rnd.choice([10, 600, 4096, 9000])))
        for d in range(30):
            p = src / 'tree' / ('d%d' % d)
            p.mkdir(parents=True)
            for i in range(40):
                (p / ('t%d' % i)).write_bytes(rnd.randbytes(rnd.randint(1, 20000)))
        (src / 'big').mkdir()
        for i in range(3):
            (src / 'big' / ('b%d' % i)).write_bytes(rnd.randbytes(24 << 20))
        with open(path, 'wb') as f:
            f.truncate(384 << 20)
        subprocess.run(['mkfs.ext4', '-q', '-F', '-b', '4096', '-O', '^has_journal' if seed < 0 else 'has_journal',
                        '-L', 'DESSERT_DATA', '-d', str(src), path], check=True)
    finally:
        shutil.rmtree(src)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--kernel', default=str(ROOT / 'usb' / 'out' / 'BOOTX64.EFI'))
    ap.add_argument('--busybox', default=os.environ.get('DESSERT_BUSYBOX', str(ROOT.parent / 'build' / 'dessertsys12' / 'files' / 'busybox')))
    a = ap.parse_args()
    if not os.path.exists(a.busybox):   # in a worktree: the main checkout's build/
        a.busybox = '/home/david/project-dessert-x86/build/dessertsys12/files/busybox'
    os.environ['PATH'] += ':/usr/sbin:/sbin'
    for tool in ('gcc', 'mkfs.ext4', 'e2fsck') + (() if shutil.which('docker') else ('qemu-system-x86_64',)):
        if not shutil.which(tool):
            print('needs %s' % tool); return 2
    W = pathlib.Path(tempfile.mkdtemp())
    failed = 0
    try:
        shutil.copy(shipped_tool(), W / 'bowrestore')
        (W / 'dmcreate.c').write_text(DMCREATE_C)
        subprocess.run(['gcc', '-O2', '-static', '-o', str(W / 'dmcreate'), str(W / 'dmcreate.c')], check=True)
        files = [('bin', b'', 0o40755, 0, 0), ('dev', b'', 0o40755, 0, 0), ('dev/console', b'', 0o20600, 5, 1),
                 ('bin/busybox', pathlib.Path(a.busybox).read_bytes(), 0o100755, 0, 0),
                 ('dessert-bowrestore', (W / 'bowrestore').read_bytes(), 0o100755, 0, 0),
                 ('dmcreate', (W / 'dmcreate').read_bytes(), 0o100755, 0, 0),
                 ('init', INIT.encode(), 0o100755, 0, 0)]
        rd = W / 'rd.cpio'
        rd.write_bytes(cpio(files))
        shutil.copy(a.kernel, W / 'kernel.efi')
        a.kernel = str(W / 'kernel.efi')
        sectors = (384 << 20) // 512
        for case in ('restore', 'cut', 'commit', 'state2', 'corrupt', 'restore4k'):
            lbs = 4096 if case.endswith('4k') else 512
            disk = W / ('%s.img' % case)
            make_image(str(disk), 7)
            o1 = qemu(a.kernel, str(rd), str(disk), 'bowphase=1 bowcase=%s bowsectors=%d'
                      % (case.replace('4k', ''), sectors), lbs)
            A, B = val(o1, 'BOW_A'), val(o1, 'BOW_B')
            if 'BOW_PHASE1_DONE' not in o1 or not A or not B or A == B or val(o1, 'BOW_STATE') not in ('1', '2'):
                print('FAIL %s: boot 1 did not run the checkpoint' % case); print(o1[-3000:]); failed += 1; continue
            if case == 'corrupt':   # break one checksum: flip a byte of the newest entry's backup block (its dest)
                with open(disk, 'r+b') as f:
                    h = f.read(4096)
                    hs = int.from_bytes(h[6:8], 'little'); n = int.from_bytes(h[12:16], 'little')
                    e = h[hs + (n - 1) * 24: hs + n * 24]
                    dest = int.from_bytes(e[8:16], 'little'); csum = int.from_bytes(e[20:24], 'little')
                    if not csum:
                        e = h[hs + (n - 2) * 24: hs + (n - 1) * 24]; dest = int.from_bytes(e[8:16], 'little')
                    f.seek(dest * 512 + 100); b = f.read(1); f.seek(dest * 512 + 100); f.write(bytes([b[0] ^ 0xff]))
            o2 = qemu(a.kernel, str(rd), str(disk), 'bowphase=2 bowcase=%s' % case.replace('4k', ''), lbs)
            C, rc = val(o2, 'BOW_C'), val(o2, 'BOW_RC')
            status = re.findall(r'^(checkpoint seq=\S+ count=\S+.*|none)$', o2, re.M)
            fsck = subprocess.run(['e2fsck', '-fn', str(disk)], capture_output=True, text=True)
            want, want_rc = {'restore': (A, '0'), 'cut': (A, '0'), 'commit': (B, '0'), 'state2': (B, '0'), 'corrupt': (B, '3'), 'restore4k': (A, '0')}[case]
            seq_ok = case == 'state2' or (status and status[0].startswith('checkpoint') and int(re.search(r'seq=(\d+)', status[0]).group(1)) > 0)
            after_none = status and status[-1] == 'none'
            ok = C == want and rc == want_rc and fsck.returncode == 0 and seq_ok and after_none
            if case == 'cut':
                ok = ok and val(o2, 'BOW_CUT_RC') == '2'
            print('%s %s: log %s; tool rc %s; result %s; e2fsck %s' % ('ok  ' if ok else 'FAIL', case, status[0] if status else '?', rc,
                  'before the checkpoint' if C == A else 'the trial\'s data' if C == B else 'NEITHER', 'clean' if fsck.returncode == 0 else 'rc %d' % fsck.returncode))
            if not ok:
                failed += 1
                print(o2[-3000:]); print(fsck.stdout[-1500:])
    finally:
        shutil.rmtree(W)
    print('BOW_CHECKPOINT_TEST_PASS' if not failed else '%d FAILED' % failed)
    return 1 if failed else 0


if __name__ == '__main__':
    sys.exit(main())
