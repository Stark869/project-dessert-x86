#!/usr/bin/env python3
"""qemu_ntfs_test.py: external NTFS drives (NTFS_DRIVES) with the whole system in QEMU.

    tools/qemu_ntfs_test.py --usb TREE --ntfs PARTITION.img [--image IMG]

TREE is a complete dessert/ folder (as for qemu_boot_test.py, which this uses; the root shell is qemu_encryption_test.py's).
PARTITION.img is an NTFS file system with SAMPLES on it (tools/make_ntfs_sample.sh); it is attached inside a GPT disk on USB. Three starts:
  1. NTFS_DRIVES=rw: read, create, change, rename, delete, eject; then the disk is checked from outside with ntfs-3g's tools (another
     implementation). An empty second USB disk, which Android formats itself: ordinary drives must still work with the patched vold.
     Last, the NTFS disk is unplugged (USB, from the QEMU monitor) in the middle of writing. A third disk stays in until Android shuts down.
  2. still rw, with the unplugged disk: it must open, read-only, and be byte for byte the same afterwards.
  3. NTFS_DRIVES=ro, a clean disk: it opens, refuses every change, and is byte for byte the same afterwards.
Prints QEMU_NTFS_TEST_PASS.
"""
import argparse, hashlib, os, re, shutil, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import imgfs
import qemu_boot_test as q
import qemu_encryption_test as e

SAMPLES = {'hello.txt': b'Dessert NTFS sample 4c1f\n', 'Fotos de Ver\u00e3o \u65e5\u672c.txt': b'unicode name\n', 'big.bin': bytes(range(256)) * 20480}


def gpt_disk(part, out):
    """A disk with one "basic data" partition, as Windows makes for drives over 2 TB."""
    size = os.path.getsize(part)
    d = imgfs.Disk(out, size + 4096 * 512)
    imgfs.write_gpt(d, [('Basic data partition', 'EBD0A0A2-B9E5-4433-87C0-68B6B72699C7', 2048, size // 512)])
    with open(part, 'rb') as f:
        d.copy_from(2048 * 512, f, size)
    d.close()


def sha(p):
    h = hashlib.sha256()
    with open(p, 'rb') as f:
        for b in iter(lambda: f.read(1 << 20), b''):
            h.update(b)
    return h.hexdigest()


def usb(name, img):
    return ['-drive', 'file=/q/%s,if=none,id=%s,format=raw' % (img, name), '-device', 'usb-storage,id=u%s,drive=%s,serial=%s,removable=on' % (name, name, name.upper())]


def serial(part_or_disk, off=0):
    """The NTFS volume's id, as Android shows it."""
    with open(part_or_disk, 'rb') as f:
        f.seek(off + 0x48)
        return '%016X' % int.from_bytes(f.read(8), 'little')


def monitor(cmd):
    p = 'use IO::Socket::UNIX; my $s = IO::Socket::UNIX->new(Peer => "/q/mon.sock") or die; sleep 1; print $s "%s\\n"; sleep 1;' % cmd
    subprocess.run(['docker', 'exec', q.NAME, 'perl', '-e', p], check=True, capture_output=True)


def state(img):
    """'dirty' or 'clean': the mark on the disk itself, read by ntfs-3g's tools."""
    out = tools('dd if=/q/%s of=/q/part.chk bs=1M skip=1 2>/dev/null; truncate -s 64M /q/part.chk; ntfsinfo -m -f /q/part.chk 2>&1; rm /q/part.chk' % img)
    return 'dirty' if 'Volume Flags: 0x0001 DIRTY' in out else 'clean' if 'Volume Flags: 0x0000' in out else out[-300:]


def volume(g, uid):
    """(volume id, state, uuid) of the NTFS volume with this id, from dumpsys mount."""
    out = g.sh('dumpsys mount')
    for m in re.finditer(r'VolumeInfo\{(public:\S+)\}:(.*?)(?=VolumeInfo\{|\n\n|\Z)', out, re.S):
        f = dict(re.findall(r'(\w+)=(\S+)', m.group(2)))
        if f.get('fsUuid', '') == uid:
            return m.group(1), f.get('state', ''), f.get('fsUuid', '')
    return '', '', ''


def wait_volume(g, uid, limit=90):
    t, v = time.time(), ('', '', '')
    while time.time() - t < limit:
        v = volume(g, uid)
        if v[1] in ('MOUNTED', 'MOUNTED_READ_ONLY', 'UNMOUNTABLE'):
            break
        time.sleep(3)
    return v


def tools(cmd):
    """A shell command with ntfs-3g's tools (docker image dessert-ntfs), on the test folder at /q; no network."""
    r = subprocess.run(['docker', 'run', '--rm', '--network', 'none', '-v', '%s:/q' % q.W, 'dessert-ntfs', 'sh', '-c', cmd], capture_output=True, text=True)
    return r.stdout + r.stderr


def provider(uid, name):
    """The address the Files app uses for a file: USB drives are not in /storage, apps reach them through this provider."""
    return '--user 10 --uri content://com.android.externalstorage.documents/document/%s%%3A%s' % (uid, name)


def opens(g, tag, uid):
    vid, st, uid = wait_volume(g, uid)
    q.check('%s: Android opens the NTFS drive' % tag, st.startswith('MOUNTED'), '%s %s %s' % (vid, st, g.sh('logcat -d -s vold | tail -15; dmesg | grep -ai ntfs | tail')))
    if not uid:
        raise SystemExit('QEMU_NTFS_TEST_FAIL: no drive, the other checks would test nothing')
    d = '/mnt/media_rw/' + uid
    names = g.sh('for f in %s/*; do echo "${f##*/}"; done' % d)   # (ls changes accented letters or spaces)
    q.check('%s: the file names are right' % tag, all(n in names for n in SAMPLES), names)
    for n, b in SAMPLES.items():
        got = g.sh('sha256sum < "%s/%s"' % (d, n))
        q.check('%s: %s has the right contents' % (tag, n), got.startswith(hashlib.sha256(b).hexdigest()), got)
    app = g.sh('/system/bin/content read ' + provider(uid, 'hello.txt'))
    q.check('%s: the Files app\'s provider reads it for the desktop user' % tag, app == SAMPLES['hello.txt'].decode().strip(), app)
    return vid, uid


def refuses(g, tag, uid):
    m = g.sh('grep " ntfs" /proc/mounts')
    q.check('%s: mounted as the type that cannot write' % tag, ' ntfs ro,' in m and 'ntfs3' not in m, m)
    for what, cmd in (('create', 'echo x > %s/new.txt'), ('change', 'echo x >> %s/hello.txt'), ('delete', 'rm %s/hello.txt'), ('make a folder', 'mkdir %s/dir')):
        out = g.sh('(%s) 2>&1 && echo DID-IT' % (cmd % ('/mnt/media_rw/' + uid)))
        q.check('%s: refuses to %s' % (tag, what), 'ead-only file system' in out and 'DID-IT' not in out, out)
    g.sh('echo changed | /system/bin/content write ' + provider(uid, 'hello.txt'))
    out = g.sh('cat /mnt/media_rw/%s/hello.txt' % uid)
    q.check('%s: an app cannot change a file' % tag, out == SAMPLES['hello.txt'].decode().strip(), out)
    out = g.sh('mount -o remount,rw /mnt/media_rw/%s 2>&1; grep " ntfs" /proc/mounts' % uid)
    q.check('%s: cannot be switched to writable' % tag, ' ntfs ro,' in out, out)


def eject(g, tag, vid, uid):
    g.sh('sm unmount %s 2>&1' % vid)
    time.sleep(3)
    m = g.sh('mount | grep media_rw')
    q.check('%s: ejects' % tag, uid not in m, m)


def writes(g, uid):
    m = g.sh('grep "%s.* ntfs" /proc/mounts' % uid)
    q.check('write: mounted writable', ' ntfs3 rw,' in m, m)
    d = '/mnt/media_rw/' + uid
    out = g.sh('cd %s && mkdir "Pasta Nova" && echo "written by Dessert" > "Pasta Nova/caf\u00e9.txt" && echo more >> hello.txt && mv big.bin "Pasta Nova/moved.bin" '
               '&& cp "Pasta Nova/moved.bin" copy.bin && rm Fotos*.txt && echo ALL-DONE; cd /' % d, 120)
    q.check('write: create, change, move, copy, delete', 'ALL-DONE' in out, out)
    q.check('write: many small files', g.sh('mkdir %s/many; i=0; while [ $i -lt 300 ]; do echo $i > %s/many/f$i.txt || break; i=$((i+1)); done; ls %s/many | wc -l' % (d, d, d), 120) == '300')
    m = g.sh('chmod 600 %s/hello.txt; /system/bin/stat -c "%%u %%g %%a" %s/many %s/many/f1.txt %s/hello.txt' % (d, d, d, d))
    q.check('write: files made by any program are open to the others', m.split('\n') == ['0 1077 770'] * 3, m)
    out = g.sh('echo old > %s/app.txt; echo "from an app" | /system/bin/content write %s 2>&1; cat %s/app.txt' % (d, provider(uid, 'app.txt'), d))
    q.check('write: an app changes a file through the Files app\'s provider', out == 'from an app', out)
    out = g.sh('echo x > "/mnt/media_rw/%s/a:b.txt" 2>&1 && echo DID-IT' % uid)
    q.check('write: a file name Windows cannot use is refused', 'DID-IT' not in out, out)


def outside(img):
    """The disk after our driver wrote to it, read by ntfs-3g's tools."""
    tools('dd if=/q/%s of=/q/part.chk bs=1M skip=1 2>/dev/null; truncate -s 64M /q/part.chk' % img)
    out = tools('ntfsfix -n /q/part.chk')
    q.check('outside: another NTFS implementation finds it sound and cleanly closed', 'processed successfully' in out and 'dirty' not in out.lower(), out)
    big = hashlib.sha256(SAMPLES['big.bin']).hexdigest()
    out = tools('cd /q; ntfsls -f part.chk; ntfscat -f part.chk hello.txt; ntfscat -f part.chk "Pasta Nova/caf\u00e9.txt"; ntfscat -f part.chk "Pasta Nova/moved.bin" | sha256sum; '
                'ntfscat -f part.chk copy.bin | sha256sum; ntfsls -f -p many part.chk | grep -c "^f"; ntfscat -f part.chk many/f299.txt; ntfscat -f part.chk app.txt')
    ok = 'Fotos' not in out and out.count(big) == 2 and all(x in out for x in (SAMPLES['hello.txt'].decode() + 'more\n', 'written by Dessert\n', '\n300\n299\nfrom an app\n'))
    q.check('outside: every change is there and right', ok, out)
    q.check('outside: no Linux owners or permissions were stored on the drive', b'$LXUID' not in open(os.path.join(q.W, 'part.chk'), 'rb').read())
    os.unlink(os.path.join(q.W, 'part.chk'))


def ordinary(g):
    disks = g.sh('sm list-disks').split()
    blank = next((d for d in disks if g.sh('cat /sys/dev/block/%s/size' % d.split(':', 1)[1].replace(',', ':')) == str((256 << 20) // 512)), '')
    q.check('ordinary drive: Android sees the empty disk', bool(blank), str(disks))
    g.sh('sm partition %s public' % blank, 120)
    time.sleep(8)
    vols = [v for v in re.findall(r'(public:\S+) (\S+) (\S+)', g.sh('sm list-volumes public')) if v[1] == 'mounted']
    u = next((v[2] for v in vols if g.sh('grep -E " /mnt/media_rw/%s (vfat|exfat) " /proc/mounts' % v[2])), '')
    q.check('ordinary drive: formatted and opened by Android', bool(u), g.sh('sm list-volumes; logcat -d -s vold | tail -8'))
    q.check('ordinary drive: can be written and read', 'still-works' in g.sh('echo old > /mnt/media_rw/%s/t.txt; echo still-works | /system/bin/content write %s; /system/bin/content read %s' % (u, provider(u, 't.txt'), provider(u, 't.txt'))))


def set_option(disk, value):
    """NTFS_DRIVES in the installed system's dessert.cfg, from outside, with the machine off."""
    at = '%s@@%d' % (os.path.basename(disk), q.gpt(disk)['DESSERTSYS'])
    r = subprocess.run(['docker', 'run', '--rm', '--network', 'none', '-e', 'MTOOLS_SKIP_CHECK=1', '-v', '%s:/q' % q.W, 'dessert-mtools', 'sh', '-c',
                        'cd /q && mcopy -n -i %s ::/dessert/dessert.cfg cfg.tmp && sed -i "s/^NTFS_DRIVES=.*/NTFS_DRIVES=%s/" cfg.tmp && grep -qx NTFS_DRIVES=%s cfg.tmp && '
                        'mcopy -o -i %s cfg.tmp ::/dessert/dessert.cfg && rm cfg.tmp && echo SET' % (at, value, value, at)], capture_output=True, text=True)
    q.check('NTFS_DRIVES=%s set for the next start' % value, 'SET' in r.stdout, r.stdout + r.stderr)


def start(disk, n, limit, extra, mode):
    g = e.Guest(disk, n, limit, extra)
    q.check('start %d: Android starts with the patched vold' % n, g.up)
    log = g.sh('dmesg | grep -a NTFS_DRIVES')
    q.check('start %d: vold patched, driver loaded (%s)' % (n, mode), 'NTFS_DRIVES=%s: external' % mode in log, log)
    dom = g.sh('cat /proc/$(/system/bin/pidof vold)/attr/current')
    q.check('start %d: vold runs in its own SELinux domain' % n, 'u:r:vold:s0' in dom, dom)
    # Android opens USB drives only once somebody is signed in ("Deferring mount": StorageManagerService, current user 0) and then tries again
    g.sh('/system/bin/am switch-user 10')
    q.check('start %d: the desktop user is signed in' % n, g.wait('/system/bin/am get-current-user; /system/bin/am get-started-user-state 10', '10\nRUNNING_UNLOCKED', 120))
    return g


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--usb', required=True)
    ap.add_argument('--ntfs', required=True)
    ap.add_argument('--image')
    ap.add_argument('--timeout', type=int, default=300)
    a = ap.parse_args()
    q.W, q.NAME = os.path.join(q.ROOT, 'build', 'qemu-ntfs'), 'dessert-qemu-ntfs'
    os.makedirs(q.W, exist_ok=True)
    img, disk = a.image or e.build(a.usb, True, 'NTFS_DRIVES=rw'), os.path.join(q.W, 'run.img')
    q.run(['cp', '--sparse=always', img, disk])
    shutil.copy(os.path.join(a.usb, 'out', 'BOOTX64.EFI'), os.path.join(q.W, 'BOOTX64.EFI'))
    path = lambda n: os.path.join(q.W, n)
    with open(path('blank.img'), 'wb') as f:
        f.truncate(256 << 20)
    gpt_disk(a.ntfs, path('ntfs.img'))
    shutil.copy(path('ntfs.img'), path('clean.img'))
    shutil.copy(path('ntfs.img'), path('stays.img'))
    with open(path('stays.img'), 'r+b') as f:   # another volume id
        f.seek((1 << 20) + 0x48)
        f.write(bytes(range(0x11, 0x19)))
    win, stays = serial(path('ntfs.img'), 1 << 20), serial(path('stays.img'), 1 << 20)

    g = start(disk, 1, a.timeout, usb('blank', 'blank.img') + usb('win', 'ntfs.img') + usb('stays', 'stays.img'), 'rw')
    vid, uid = opens(g, 'write', win)
    opens(g, 'second drive', stays)
    writes(g, uid)
    eject(g, 'write', vid, uid)
    outside('ntfs.img')
    ordinary(g)
    # the samples again; then writing without end, every tenth file saved at once (fsync), and the drive is unplugged
    g.sh('sm mount ' + vid)
    d = '/mnt/media_rw/' + uid
    for n, b in SAMPLES.items():
        g.sh('rm -f "%s/%s"' % (d, n))
    g.sh('cp "%s/Pasta Nova/moved.bin" %s/big.bin; printf "%s" > %s/hello.txt; printf "unicode name\\n" > "%s/%s"; sync'
         % (d, d, SAMPLES['hello.txt'].decode().replace('\n', '\\n'), d, d, [n for n in SAMPLES if n.startswith('Fotos')][0]))
    g.sh('{ (i=0; while echo $i > %s/many/w$i.txt; do i=$((i+1)); [ $((i%%10)) = 0 ] && dd if=/dev/zero of=%s/many/s$i bs=4k count=4 conv=fsync; done) > /dev/null 2>&1 & }' % (d, d))   # braces: '&;' would end the shell
    time.sleep(3)
    n1 = g.sh('ls %s/many | grep -c ^w' % d)
    time.sleep(1)
    n2 = g.sh('ls %s/many | grep -c ^w' % d)
    q.check('unplugged while writing: files are being written', n1.isdigit() and n2.isdigit() and int(n2) > int(n1) > 0, n1 + ' -> ' + n2)
    monitor('device_del uwin')
    time.sleep(6)
    n = g.sh('ls /sys/block; sm list-volumes public')
    q.check('unplugged while writing: Android notices and goes on', win not in n and stays in n, n)
    q.check('unplugged while writing: the drive is marked as not cleanly closed', state('ntfs.img') == 'dirty', state('ntfs.img'))
    shutil.copy(path('ntfs.img'), path('pulled.img'))
    g.sh('echo "last words" > /mnt/media_rw/%s/last.txt' % stays)
    q.check('start 1: shuts down by itself', g.off())
    q.check('a drive left in until the shutdown is cleanly closed', state('stays.img') == 'clean', state('stays.img'))
    out = tools('dd if=/q/stays.img of=/q/part.chk bs=1M skip=1 2>/dev/null; truncate -s 64M /q/part.chk; ntfscat /q/part.chk last.txt; rm /q/part.chk')
    q.check('and has the last file written to it', 'last words' in out, out)

    before = sha(path('pulled.img'))
    g = start(disk, 2, a.timeout, usb('win', 'pulled.img'), 'rw')
    vid, uid = opens(g, 'pulled out', win)
    refuses(g, 'pulled out', uid)
    print('  driver: ' + g.sh('dmesg | grep -ai "ntfs3\\|ntfs:" | tail -4'), flush=True)
    q.check('start 2: shuts down by itself', g.off())
    q.check('pulled out: the disk is unchanged, byte for byte', sha(path('pulled.img')) == before)

    set_option(disk, 'ro')
    before = sha(path('clean.img'))
    g = start(disk, 3, a.timeout, usb('win', 'clean.img'), 'ro')
    vid, uid = opens(g, 'read-only', win)
    refuses(g, 'read-only', uid)
    eject(g, 'read-only', vid, uid)
    q.check('start 3: shuts down by itself', g.off())
    q.check('read-only: the disk is unchanged, byte for byte', sha(path('clean.img')) == before)
    print('QEMU_NTFS_TEST_%s' % ('FAIL' if q.FAIL else 'PASS'))
    return 1 if q.FAIL else 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    finally:
        subprocess.run(['docker', 'rm', '-f', q.NAME], capture_output=True)   # never leave the emulator running
