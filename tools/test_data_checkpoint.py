#!/usr/bin/env python3
"""test_data_checkpoint.py: usb/data_checkpoint.sh (the stage0 side of the /data checkpoint) and sysupdate.sh's su_data_commit,
against the real kernel in QEMU, over several starts that share one disk.

    tools/test_data_checkpoint.py [--kernel usb/out/BOOTX64.EFI]        prints DATA_CHECKPOINT_TEST_PASS

Disk 1 is a partitioned NVMe disk whose partition 1 is DESSERT_DATA (ext4 made here). Disk 2 holds the DESSERTSYS side (update/, the
tool, data_checkpoint.sh) so the records survive from one start to the next. Each start runs what stage0 runs: hook.sh's two calls
(dessert_dcp_settle, dessert_dcp_arm), then stage0_init.sh's own `mount -t ext4 -o noatime,nosuid,nodev $DATA /new/data`. dmctl is
Google's own: system_a.img (default lapis/parts of the main checkout, never in git) is a third disk mounted at /new and dmctl is
stage0_init.sh's dmctl() line, as on the laptop (lab 75 failed there on dmctl's argument form, which a stand-in had accepted).
Without the image (--system none) a strict stand-in checks Android's grammar instead. Everything else is the shipped code.
Scenarios: rollback (C = A), a failed try retried then rolled back (C = A), confirmed by boot-ok (su_data_commit: C = B, no log
left), a plain mount in between (an older set): the next start keeps the data instead of restoring, and too little free space
(no checkpoint, no record). e2fsck -fn of the data partition after each scenario.
"""
import argparse, importlib.util, os, pathlib, re, shutil, subprocess, sys, tempfile

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent
spec = importlib.util.spec_from_file_location('tbc', HERE / 'test_bow_checkpoint.py')
tbc = importlib.util.module_from_spec(spec); spec.loader.exec_module(tbc)

INIT = r'''#!/bin/busybox sh
/bin/busybox mkdir -p /bin /proc /sys /dev /g /new/data /new/dev /new/proc /new/sys /tmp
/bin/busybox --install -s /bin
export PATH=/bin
mount -t proc p /proc; mount -t sysfs s /sys; mdev -s
arg() { sed -n "s/.*$1=\([A-Za-z0-9_]*\).*/\1/p" /proc/cmdline; }
STEP=$(arg dcstep)
# the two disks by serial (the kernel may number them either way)
NC=$(arg dcdisks)
for i in $(seq 1 100); do mdev -s; ls /dev/nvme?n1p1 >/dev/null 2>&1 && [ $(ls /sys/class/nvme | wc -l) = $NC ] && break; sleep 0.1; done
for c in /sys/class/nvme/nvme*; do case $(cat $c/serial) in DATA*) DD=${c##*/}n1;; DESSERT*) GD=${c##*/}n1;; SYS*) SD=${c##*/}n1;; esac; done
DATA=/dev/${DD}p1; echo "DC_DISKS data=$DATA dessert=/dev/$GD"
mount -t ext4 /dev/$GD /g || { echo "DC_ERROR g"; poweroff -f; }
G=/g/dessert; L=/g/logs; mkdir -p $L $G/update; FROM=nvme; N=$(arg dcboot)
log() { echo "LOG $*"; }
mkdir -p /dev/mapper; [ -c /dev/mapper/control ] || mknod /dev/mapper/control c 10 236; [ -c /dev/device-mapper ] || mknod -m 600 /dev/device-mapper c 10 236
if [ -n "$SD" ]; then
  mount -t erofs -o ro /dev/$SD /new || { echo "DC_ERROR system_a"; poweroff -f; }
  @STAGE0_DMCTL@
  echo "DC_DMCTL google"
else # Android's grammar: create NAME [-ro] TYPE START NUM ARGS... / delete NAME
  dmctl() { case "$1 $3 $4" in "create bow 0") [ "$5" = "$(cat /sys/class/block/${6##*/}/size)" ] && [ $# = 6 ] && /dmcreate "$2" "$6" "$5";;
            "delete "*) [ $# = 2 ] && /dmcreate "$2" --delete;; *) echo "Expected <target_type> <start_sector> <num_sectors>" >&2; return 1;; esac; }
  echo "DC_DMCTL stand-in"
fi
DATA_CHECKPOINT_MIN_MB=$(arg dcmin)
man() { (cd /new/data && find . -path ./lost+found -prune -o -type f -print | sort | xargs sha256sum | sha256sum | cut -c1-64); }
work() { # the try's writes
  for f in $(find /new/data/small -type f | head -n 600); do echo "changed $1" > "$f"; done
  rm -rf /new/data/tree; mkdir -p /new/data/new$1
  for i in $(seq 1 800); do dd if=/dev/urandom of=/new/data/new$1/f$i bs=4096 count=$((i % 3 + 1)) 2>/dev/null; done
  dd if=/dev/urandom of=/new/data/large$1 bs=1M count=16 2>/dev/null; sync
}
case $STEP in
  plain)   # an older set: no data_checkpoint.sh, a plain mount and some writes
    mount -t ext4 -o noatime,nosuid,nodev $DATA /new/data && echo extra > /new/data/extra && sync && echo "DC_M $(man)" && umount /new/data;;
  *)
    . $G/data_checkpoint.sh
    dessert_dcp_settle; echo "DC_SETTLE_RC $?"
    dessert_dcp_arm
    mount -t ext4 -o noatime,nosuid,nodev $DATA /new/data || echo "DC_ERROR mount"
    grep " /new/data " /proc/mounts | sed 's/^/DC_MOUNT /'
    echo "DC_M $(man)"
    case $STEP in
      try|try2) work $N; echo "DC_W $(man)";;
      tryok) work $N; echo "DC_W $(man)"; sed -n '/^su_data_commit() {/,/^}/p' /g/sysupdate.sh > /tmp/dc.sh; su_log() { echo "LOG su: $*"; }; . /tmp/dc.sh; su_data_commit;;
    esac
    for b in /sys/block/dm-*; do [ -f $b/bow/state ] && echo "DC_BOW $(cat $b/dm/name) $(cat $b/bow/state)"; done
    umount /new/data;;
esac
/dessert-bowrestore status $DATA | sed 's/^/DC_STATUS /'
for f in data-checkpoint data-protected data-action; do [ -f $G/update/$f ] && echo "DC_FILE $f $(cat $G/update/$f | tr '\n' ' ')"; done
umount /g; sync
echo DC_DONE
poweroff -f
'''


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--kernel', default=str(ROOT / 'usb' / 'out' / 'BOOTX64.EFI'))
    ap.add_argument('--busybox', default='/home/david/project-dessert-x86/build/dessertsys12/files/busybox')
    main_co = pathlib.Path(subprocess.run(['git', '-C', str(ROOT), 'rev-parse', '--path-format=absolute', '--git-common-dir'],
                                          capture_output=True, text=True).stdout.strip() or ROOT / '.git').parent
    ap.add_argument('--system', default=str(main_co / 'lapis' / 'parts' / 'system_a.img'), help="Google's system_a.img, or none")
    a = ap.parse_args()
    os.environ['PATH'] += ':/usr/sbin:/sbin'
    W = pathlib.Path(tempfile.mkdtemp())
    failed = 0
    try:
        shutil.copy(tbc.shipped_tool(), W / 'bowrestore')
        (W / 'dmcreate.c').write_text(tbc.DMCREATE_C)
        subprocess.run(['gcc', '-O2', '-static', '-o', str(W / 'dmcreate'), str(W / 'dmcreate.c')], check=True)
        files = [('bin', b'', 0o40755, 0, 0), ('dev', b'', 0o40755, 0, 0), ('dev/console', b'', 0o20600, 5, 1),
                 ('bin/busybox', pathlib.Path(a.busybox).read_bytes(), 0o100755, 0, 0),
                 ('dessert-bowrestore', (W / 'bowrestore').read_bytes(), 0o100755, 0, 0),
                 ('dmcreate', (W / 'dmcreate').read_bytes(), 0o100755, 0, 0), ('init', INIT.encode(), 0o100755, 0, 0)]
        dl = [l for l in (ROOT / 'usb' / 'stage0_init.sh').read_text().splitlines() if l.startswith('dmctl() {')]
        assert len(dl) == 1, 'stage0_init.sh: no single dmctl() line'
        sysimg = pathlib.Path(a.system) if a.system != 'none' and os.path.exists(a.system) else None
        print('dmctl: %s' % ("Google's (%s)" % sysimg if sysimg else 'strict stand-in (no system_a.img)'))
        files[-1] = ('init', INIT.replace('@STAGE0_DMCTL@', dl[0]).encode(), 0o100755, 0, 0)
        (W / 'rd.cpio').write_bytes(tbc.cpio(files))
        shutil.copy(a.kernel, W / 'kernel.efi')

        def make_disks(tag):
            data, g = W / ('%s-data.img' % tag), W / ('%s-g.img' % tag)
            tbc.make_image(str(W / 'fs.tmp'), 11)          # a 384 MiB ext4 image with files
            with open(data, 'wb') as f:
                f.truncate((384 << 20) + (1 << 20))
            subprocess.run(['sfdisk', '-q', str(data)], input='start=2048, type=83\n', text=True, check=True)
            subprocess.run(['dd', 'if=%s' % (W / 'fs.tmp'), 'of=%s' % data, 'bs=1M', 'seek=1', 'conv=notrunc', 'status=none'], check=True)
            os.unlink(W / 'fs.tmp')
            gd = W / 'gsrc'; shutil.rmtree(gd, ignore_errors=True)
            (gd / 'dessert' / 'update').mkdir(parents=True); (gd / 'dessert' / 'installer' / 'bin').mkdir(parents=True)
            shutil.copy(ROOT / 'usb' / 'data_checkpoint.sh', gd / 'dessert' / 'data_checkpoint.sh')
            shutil.copy(W / 'bowrestore', gd / 'dessert' / 'installer' / 'bin' / 'dessert-bowrestore')
            shutil.copy(ROOT / 'usb' / 'sysupdate.sh', gd / 'sysupdate.sh')
            with open(g, 'wb') as f:
                f.truncate(16 << 20)
            subprocess.run(['mkfs.ext4', '-q', '-F', '-d', str(gd), str(g)], check=True)
            return data, g

        def start(data, g, step, boot, state=None, action=None, minmb=8):
            # the engine's part, done here between starts: update/state, update/data-action (debugfs writes into disk 2)
            cmds = ['rm /dessert/update/state', 'rm /dessert/update/data-action']
            tmp = W / 'st.tmp'
            if state:
                tmp.write_text('dessert86-update-state 1\nphase=trying\nset=%s\ntries=%d\nboots=%s\n' % state)
                cmds.append('write %s /dessert/update/state' % tmp)
            if action:
                (W / 'act.tmp').write_text(action + '\n'); cmds.append('write %s /dessert/update/data-action' % (W / 'act.tmp'))
            subprocess.run(['debugfs', '-w', '-f', '-', str(g)], input='\n'.join(cmds) + '\n', text=True, capture_output=True)
            def q(p):
                return '/q/' + os.path.basename(p)
            sysargs, vols = [], ['-v', '%s:/q' % W]
            if sysimg:
                vols += ['-v', '%s:/s:ro' % sysimg.parent]
                sysargs = ['-drive', 'file=/s/%s,if=none,id=d2,format=raw,readonly=on' % sysimg.name, '-device', 'nvme,drive=d2,serial=SYS']
            cmd = ['docker', 'run', '--rm', '--network', 'none'] + vols + ['dessert-qemu', 'qemu-system-x86_64', '-machine', 'q35',
                   '-cpu', 'max', '-m', '1024', '-smp', '2', '-nographic', '-no-reboot', '-nic', 'none', '-kernel', q(W / 'kernel.efi'),
                   '-initrd', q(W / 'rd.cpio'),
                   '-drive', 'file=%s,if=none,id=d0,format=raw,cache=unsafe' % q(data), '-device', 'nvme,drive=d0,serial=DATA',
                   '-drive', 'file=%s,if=none,id=d1,format=raw,cache=unsafe' % q(g), '-device', 'nvme,drive=d1,serial=DESSERT'] + sysargs + [
                   '-append', 'console=ttyS0 8250.nr_uarts=1 panic=-1 loglevel=4 rdinit=/init dcstep=%s dcboot=%d dcmin=%d dcdisks=%d'
                   % (step, boot, minmb, 3 if sysimg else 2)]
            out = subprocess.run(cmd, capture_output=True, text=True, errors='replace', timeout=1800).stdout
            if 'DC_DONE' not in out:
                print(out[-3000:])
            return out

        def v(out, key):
            m = re.findall(r'^%s (.*)$' % key, out, re.M)
            return m[-1].strip() if m else ''

        def fsck(data):
            subprocess.run(['dd', 'if=%s' % data, 'of=%s' % (W / 'p1.img'), 'bs=1M', 'skip=1', 'status=none'], check=True)
            r = subprocess.run(['e2fsck', '-fn', str(W / 'p1.img')], capture_output=True, text=True)
            os.unlink(W / 'p1.img')
            return r.returncode == 0

        def report(name, ok, detail):
            nonlocal failed
            print('%s %s: %s' % ('ok  ' if ok else 'FAIL', name, detail))
            failed += 0 if ok else 1

        S = 'a' * 64
        # 1. rollback: a tried start with a checkpoint, then the engine rolls back
        d, g = make_disks('rb')
        o1 = start(d, g, 'try', 5, state=(S, 1, '5'))
        A, B = v(o1, 'DC_M'), v(o1, 'DC_W')
        started = 'data checkpoint: started on /dev/nvme' in o1 and 'dm-0' in v(o1, 'DC_MOUNT') and v(o1, 'DC_BOW') == 'dessert-data 1'
        rec = v(o1, 'DC_FILE data-checkpoint')
        o2 = start(d, g, 'after', 6, action='restore')
        report('rollback', started and v(o2, 'DC_M') == A and A != B and 'restore (the update was rolled back)' in o2
               and v(o2, 'DC_STATUS') == 'none' and not v(o2, 'DC_FILE data-checkpoint') and fsck(d),
               'record "%s"; after: %s' % (rec, 'the data before the try' if v(o2, 'DC_M') == A else 'WRONG'))
        # 2. a failed try, tried again (restore, new checkpoint), then rolled back
        d, g = make_disks('rt')
        o1 = start(d, g, 'try', 5, state=(S, 1, '5')); A = v(o1, 'DC_M')
        o2 = start(d, g, 'try2', 6, state=(S, 2, '5 6'))
        again = v(o2, 'DC_M') == A and 'trying again from the data before it' in o2 and v(o2, 'DC_BOW') == 'dessert-data 1'
        o3 = start(d, g, 'after', 7, action='restore')
        report('failed try retried, then rolled back', again and v(o3, 'DC_M') == A and v(o2, 'DC_FILE data-protected') == '5 6' and fsck(d),
               'second try started from the data before the first: %s; after rollback: %s' % (again, 'before the tries' if v(o3, 'DC_M') == A else 'WRONG'))
        # 3. confirmed: boot-ok's su_data_commit (bow state 2), next start finds no log
        d, g = make_disks('ok')
        o1 = start(d, g, 'tryok', 5, state=(S, 1, '5')); B = v(o1, 'DC_W')
        o2 = start(d, g, 'after', 6)
        report('confirmed by boot-ok', 'data checkpoint committed (dm-0)' in o1 and v(o1, 'DC_BOW') == 'dessert-data 2' and v(o2, 'DC_M') == B
               and 'no checkpoint left' in o2 and not v(o2, 'DC_FILE data-checkpoint') and fsck(d), 'kept the try\'s data: %s' % (v(o2, 'DC_M') == B))
        # 4. an older set mounts /data in between: a later restore request is refused (kept instead)
        d, g = make_disks('pl')
        o1 = start(d, g, 'try', 5, state=(S, 1, '5')); A = v(o1, 'DC_M')
        o2 = start(d, g, 'plain', 6, action='restore'); M = v(o2, 'DC_M')
        o3 = start(d, g, 'after', 7, action='restore')
        report('plain mount in between: kept, not restored', 'mounted without it since' in o3 and v(o3, 'DC_M') == M and M != A
               and v(o3, 'DC_STATUS') == 'none' and fsck(d), 'after: %s' % ('the data as the plain mount left it' if v(o3, 'DC_M') == M else 'WRONG'))
        # 5. too little free space: no checkpoint, plain mount, no record
        d, g = make_disks('ls')
        o1 = start(d, g, 'try', 5, state=(S, 1, '5'), minmb=100000)
        report('too little free space', 'this try runs without one' in o1 and 'dm-' not in v(o1, 'DC_MOUNT') and v(o1, 'DC_STATUS') == 'none'
               and not v(o1, 'DC_FILE data-checkpoint') and not v(o1, 'DC_FILE data-protected') and fsck(d), v(o1, 'DC_MOUNT'))
    finally:
        shutil.rmtree(W)
    print('DATA_CHECKPOINT_TEST_PASS' if not failed else '%d FAILED' % failed)
    return 1 if failed else 0


if __name__ == '__main__':
    sys.exit(main())
