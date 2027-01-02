#!/usr/bin/env python3
"""qemu_update_rescue_test.py [--old REF]: a start that tries an update and goes wrong, with the real kernel, stage0 and a real FAT disk in QEMU.

  damaged   the system partition has a broken file, so the kernel makes it read-only and the tries cannot be counted
            -> repaired, restarted, then counted
  full      no room to save the count -> the oldest logs go first, the last three stay, and the try is counted
  kernel    the computer starts another kernel than the update's -> back to the previous system at once, with the reason
  kernel_full  the same two at once (a boot loop on a real laptop looked like this)
  good      nothing wrong: the tries are counted and after three the previous system is back

--old REF takes early_patch.sh and stick_fat.sh from that commit, to see what happened before. The engine is always the one of the
installed system (usb/sysupdate.sh). Kernel: usb/out/BOOTX64.EFI, here or in ~/project-dessert-x86. Needs docker (dessert-qemu,
dessert-mtools) and sfdisk. Prints UPDATE_RESCUE_TEST_PASS."""
import concurrent.futures, hashlib, os, pathlib, re, shutil, struct, subprocess, sys, tempfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
USB = ROOT / 'usb'
OLD = sys.argv[sys.argv.index('--old') + 1] if '--old' in sys.argv else None
KERNEL = next(p for p in (USB / 'out/BOOTX64.EFI', pathlib.Path.home() / 'project-dessert-x86/usb/out/BOOTX64.EFI') if p.exists())
BUSYBOX = next(p for p in (ROOT / 'kernel/out/busybox', pathlib.Path.home() / 'project-dessert-x86/kernel/out/busybox') if p.exists())
ME = f'{os.getuid()}:{os.getgid()}'
MIB = 1 << 20
ESP, SYS = (1, 96), (97, 300)      # start and size in MiB
fails = []


def sh(*cmd, **kw):
    return subprocess.run([str(c) for c in cmd], capture_output=True, **kw)


def version():
    data = KERNEL.read_bytes()[:65536]
    text = data[struct.unpack_from('<H', data, 0x20e)[0] + 0x200:].split(b'\0')[0].decode()
    return f"{text.split()[0]} {re.search(r'#[0-9]+', text)[0]}"


class Disk:
    def __init__(self, folder, name):
        self.dir, self.name, self.boots = folder, name, 0
        self.img = folder / 'disk.img'

    def mtools(self, part, *cmd, data=None):
        fixed = [c.replace('IMG', f'/d/disk.img@@{part[0]}M') for c in cmd]
        return sh('docker', 'run', '--rm', '-i', '--user', ME, '-e', 'MTOOLS_SKIP_CHECK=1', '-v', f'{self.dir}:/d', 'dessert-mtools', *fixed, input=data)

    def make(self, tree, esp):
        with open(self.img, 'wb') as f:
            f.truncate(400 * MIB)
        sh('sfdisk', self.img, input=b'label: gpt\nstart=1MiB,size=96MiB,type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B\nstart=97MiB,size=300MiB\n')
        lib = USB / 'installer/lib'
        for (start, size), label, src in ((ESP, 'WINEFI', esp), (SYS, 'DESSERTSYS', tree)):
            part = self.dir / 'part'
            with open(part, 'wb') as f:
                f.truncate(size * MIB)
            done = sh(lib / 'ld-musl-x86_64.so.1', '--library-path', lib, USB / 'installer/bin/mkfs.fat', '-F', '32', '-s', '8' if size > 200 else '1', '-n', label, part)
            assert done.returncode == 0, done.stderr
            with open(part, 'rb') as a, open(self.img, 'r+b') as b:
                b.seek(start * MIB)
                shutil.copyfileobj(a, b)
            part.unlink()
            where = ESP if src is esp else SYS
            out = self.mtools(where, 'sh', '-c', f'cd /d/{src.name} && mcopy -s -i IMG * ::/')
            assert out.returncode == 0, out.stderr

    def text(self, path, part=SYS):
        return self.mtools(part, 'mtype', '-i', 'IMG', f'::/{path}').stdout.decode(errors='replace')

    def names(self, path):
        return [n.rstrip('/').rsplit('/', 1)[-1] for n in self.mtools(SYS, 'mdir', '-b', '-i', 'IMG', f'::/{path}').stdout.decode().split('\n') if n]

    def break_chain(self, path):
        """The file's second cluster is marked as free: reading past the first is an error."""
        first = int(re.search(r'<(\d+)', self.mtools(SYS, 'mshowfat', '-i', 'IMG', f'::/{path}').stdout.decode())[1])
        with open(self.img, 'r+b') as f:
            f.seek(SYS[0] * MIB)
            boot = f.read(512)
            reserved, copies, size = struct.unpack_from('<HB', boot, 14)[0], boot[16], struct.unpack_from('<I', boot, 36)[0]
            for copy in range(copies):
                f.seek(SYS[0] * MIB + (reserved + copy * size) * 512 + (first + 1) * 4)
                f.write(b'\0\0\0\0')

    def start(self, secs=45):
        self.boots += 1
        kvm = ['--device', '/dev/kvm', '--group-add', os.stat('/dev/kvm').st_gid]
        return sh('docker', 'run', '--rm', '--user', ME, '--network', 'none', *kvm, '-v', f'{self.dir}:/d', '-v', f'{KERNEL}:/kernel:ro', 'dessert-qemu',
                  'timeout', secs, 'qemu-system-x86_64', '-machine', 'pc,accel=kvm', '-cpu', 'host', '-m', '1536', '-smp', '2', '-display', 'none', '-no-reboot',
                  '-serial', 'stdio', '-drive', 'file=/d/disk.img,format=raw,if=none,id=d,cache=writethrough', '-device', 'nvme,drive=d,serial=x',
                  '-kernel', '/kernel', '-append', 'console=ttyS0 8250.nr_uarts=1 panic=-1 loglevel=8 ignore_loglevel').stdout.decode(errors='replace')


def prepare(name, kernel='1', stamp=None):
    folder = pathlib.Path(tempfile.mkdtemp(prefix=f'rescue-{name}-', dir=ROOT / 'build'))
    d = folder / 'sys/dessert'
    (d / 'update').mkdir(parents=True)
    (d / 'update.prev').mkdir()
    (d / 'installer/bin').mkdir(parents=True)
    (d / 'kmod').mkdir()
    shutil.copy(BUSYBOX, folder / 'sys/busybox')
    shutil.copy(BUSYBOX, d / 'busybox')
    shutil.copytree(USB / 'installer/lib', d / 'installer/lib', symlinks=False)
    for tool in ('sfdisk', 'fsck.fat', 'efibootmgr', 'blkid', 'dessert-splash'):
        shutil.copy(USB / 'installer/bin' / tool, d / 'installer/bin')
    for f in ('early_patch.sh', 'stick_fat.sh', 'sysupdate.sh'):
        shutil.copy(USB / f, d)
        if OLD and f != 'sysupdate.sh':
            (d / f).write_bytes(sh('git', '-C', ROOT, 'show', f'{OLD}:usb/{f}').stdout)
    shutil.copy(d / 'sysupdate.sh', d / 'update/engine.sh')
    (d / 'dessert.cfg').write_text('MODE=boot\nHWDETECT=0\n[ -f /dessert/dessert/early_patch.sh ] && . /dessert/dessert/early_patch.sh\n')
    (d / 'kmod/intel-ipu6-psys.ko.kernel').write_text((stamp or version()) + '\n')
    (d / 'hook.sh').write_text('new\n')
    (d / 'update.prev/hook.sh').write_text('previous\n')
    for n in range(1, 8):
        (d / f'logs/boot-{n}').mkdir(parents=True)
        (d / f'logs/boot-{n}/kmsg.log').write_text('a start that did not finish\n' * 1000)
    setid = hashlib.sha256(name.encode()).hexdigest()
    (d / 'update/plan').write_text(f'dessert86-plan 1\nset {setid}\nR hook.sh\n' + ('K\n' if kernel == '1' else ''))
    (d / 'update/state').write_text(f'dessert86-update-state 1\nphase=trying\nset={setid}\nold=\nseq=1\ngoogle_old=1\ngoogle_new=1\nkernel={kernel}\ntries=0\nboots= 7\nefi=EFI/dessert86\nlocal=0\n')
    esp = folder / 'esp/EFI/dessert86'
    esp.mkdir(parents=True)
    shutil.copy(KERNEL, esp / 'BOOTX64.EFI')
    (d / 'update/kernel.prev').write_text('the previous kernel')
    disk = Disk(folder, name)
    disk.make(folder / 'sys', folder / 'esp')
    shutil.rmtree(folder / 'sys')
    shutil.rmtree(folder / 'esp')
    return disk


def tries(disk):
    m = re.search(r'^tries=(\d+)', disk.text('dessert/update/state'), re.M)
    return int(m[1]) if m else None


def damaged(check):
    disk = prepare('damaged')
    disk.break_chain('dessert/logs/boot-7/kmsg.log')
    one = disk.start()
    check('Filesystem has been set read-only' in one, 'the kernel makes the damaged partition read-only')
    check('fat repair:' in one and 'is repaired' in one, 'it is repaired')
    check('reboot: Restarting system' in one, 'and the computer starts again')
    check(tries(disk) == 0, 'that start could not be counted')
    two = disk.start(30)
    check('set read-only' not in two and tries(disk) == 1, f'the next start is counted (tries={tries(disk)})')
    return disk, one + two


def fill(disk):
    room = disk.mtools(SYS, 'sh', '-c', 'mkdir /tmp/f; dd if=/dev/zero of=/tmp/f/a bs=1M count=290 2>/dev/null; '
                       'n=$(mdir -i IMG ::/ | tr -d " " | sed -n "s/bytesfree//p"); head -c $n /tmp/f/a > /tmp/f/b; mcopy -i IMG /tmp/f/b ::/dessert/big.bin; mdir -i IMG ::/ | tail -n 2')
    return re.search(r' 0 bytes free', room.stdout.decode()) is not None


def full(check):
    disk = prepare('full')
    check(fill(disk), 'the partition is full')
    out = disk.start(35)
    left = [n for n in disk.names('dessert/logs') if n.startswith('boot-')]
    check(tries(disk) == 1, f'the start is counted (tries={tries(disk)})')
    check('boot-1' not in left and {'boot-6', 'boot-7'} <= set(left), f'the oldest logs are gone, the newest are there ({" ".join(left)})')
    return disk, out


def kernel(check):
    disk = prepare('kernel', stamp=version().split(' #')[0] + ' #9999')
    out = disk.start()
    status = disk.text('dessert/update/status.txt')
    check(disk.text('dessert/hook.sh') == 'previous\n' and tries(disk) is None, 'the previous system is back after one start')
    check(disk.text('EFI/dessert86/BOOTX64.EFI', ESP) == 'the previous kernel', 'with its kernel')
    check('#9999' in status and 'rolled back' in status, f'the reason is in status.txt: {status.splitlines()[-1:]}')
    check('reboot: Restarting system' in out, 'and the computer starts again')
    files = disk.text('dessert/logs/boot-8/boot-files.txt')
    check('== /dev/nvme0n1p1' in files and '/EFI/dessert86/BOOTX64.EFI' in files and version().split()[1] in files, 'the copies of the kernel are listed for the report')
    return disk, out + files


def kernel_full(check):
    disk = prepare('kernel_full', stamp=version().split(' #')[0] + ' #9999')
    check(fill(disk), 'the partition is full')
    out = disk.start()
    check(disk.text('dessert/hook.sh') == 'previous\n' and tries(disk) is None, 'the previous system is back after one start')
    check(disk.text('EFI/dessert86/BOOTX64.EFI', ESP) == 'the previous kernel', 'with its kernel')
    check('reboot: Restarting system' in out, 'and the computer starts again')
    return disk, out


def good(check):
    disk = prepare('good')
    out = ''
    for n in (1, 2, 3):
        out += disk.start(22)
        check(tries(disk) == n, f'start {n} is counted (tries={tries(disk)})')
    out += disk.start(30)
    check(disk.text('dessert/hook.sh') == 'previous\n' and tries(disk) is None, 'after three the previous system is back')
    check('could not be saved' not in out and 'started kernel' not in out, 'no false alarm')
    return disk, out


def run(test):
    lines = []

    def check(good_, what):
        lines.append(('ok   ' if good_ else 'FAIL ') + f'{test.__name__}: {what}')
        if not good_:
            fails.append(what)
    try:
        disk, log = test(check)
    except Exception as e:
        check(False, f'{type(e).__name__}: {e}')
        return lines
    (ROOT / f'build/rescue-{test.__name__}.log').write_text(log)
    if any(x.startswith('FAIL') for x in lines):
        lines.append(f'     kept: {disk.dir}, build/rescue-{test.__name__}.log')
    else:
        shutil.rmtree(disk.dir)
    return lines


(ROOT / 'build').mkdir(exist_ok=True)
with concurrent.futures.ThreadPoolExecutor(4) as pool:
    for result in pool.map(run, (damaged, full, kernel, kernel_full, good)):
        print('\n'.join(result), flush=True)
print('UPDATE_RESCUE_TEST_FAIL' if fails else 'UPDATE_RESCUE_TEST_PASS')
sys.exit(bool(fails))
