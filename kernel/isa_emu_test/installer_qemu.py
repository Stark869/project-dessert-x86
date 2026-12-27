"""installer_qemu.py -- what run_installer_{sata,emmc,dualboot}.py share: the fake stick, QEMU, the checks.

The stick has the real usb/install.sh and everything it asks for: the lists are read from its own FILES= and DIRS= lines, so a script added
there needs no change here. Real files where usb/ has them, small dummies for the big items. One line of the stick's install.sh is changed:
it shows its text and reads its answers on /dev/tty1, here on /dev/ttyS0, which QEMU connects to this program.
Needs usb/modules (kernel modules), qemu-system-x86_64, mkfs.fat, mtools, e2fsprogs. /dev/kvm is used when QEMU can open it."""
import contextlib, os, pathlib, re, shutil, struct, subprocess, sys, tempfile, time, uuid, zlib

usb = pathlib.Path(__file__).resolve().parent.parent.parent / 'usb'
MIB = 1 << 20
GIB = 1 << 30
MAX_DISK_GB = 6     # qemu() stops a run whose disk image really uses more (an early version of these tests filled a Mac's disk)
FAIL = []
work = kernel = None
ENCRYPT = False     # --encrypt: answer ENCRYPT to the installer's file encryption question (usb/data_encryption.sh)


def setup(name, kernel_path, keep=None):
    """Work folder and kernel for this run; returns the work folder."""
    global work, kernel
    free = shutil.disk_usage(tempfile.gettempdir()).free // GIB
    if free < 14:
        sys.exit(f'{free} GB are free here; the disks of these tests can grow to several GB, so they want 14')
    kernel = pathlib.Path(kernel_path).resolve()
    work = pathlib.Path(keep).resolve() if keep else pathlib.Path(tempfile.mkdtemp(prefix=f'dessert-{name}-'))
    os.makedirs(work, exist_ok=True)
    return work

def finish(marker, keep):
    if keep is None:
        shutil.rmtree(work, ignore_errors=True)
    print('RESULT:', 'FAILED: ' + '; '.join(FAIL) if FAIL else marker)
    sys.exit(bool(FAIL))

def check(ok, msg):
    if not ok:
        FAIL.append(msg)
    print('PASS' if ok else 'FAIL', msg, flush=True)

def run(cmd):
    return subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, encoding='utf-8', errors='replace')

def check_encryption(img, offset, txt):
    """The installer asked about file encryption, and DESSERT_DATA at OFFSET has ext4's encrypt feature only when the answer was ENCRYPT."""
    check('Encrypt your apps and files?' in txt and ('Encryption: ON' if ENCRYPT else 'Encryption: off (normal install)') in txt,
          f'the encryption question: {"ENCRYPT = on" if ENCRYPT else "no answer = off"}')
    with open(img, 'rb') as f: f.seek(offset + 1024); sb = f.read(1024)
    inc, com = int.from_bytes(sb[96:100], 'little'), int.from_bytes(sb[92:96], 'little')
    check(sb[56:58] == b'\x53\xef' and bool(inc & 0x10000) == ENCRYPT and not com & 0x800,
          f'DESSERT_DATA ext4 features: encrypt {"on" if inc & 0x10000 else "off"}, stable_inodes {"on" if com & 0x800 else "off"}')

def e2fsck(img, offset):
    """Is the ext4 at OFFSET bytes in IMG in order? With e2fsprogs from here, or from a container."""
    command = ['e2fsck', '-f', '-n', f'{img}?offset={offset}']
    if not shutil.which('e2fsck'):
        command = ['docker', 'run', '--rm', '-v', f'{img.parent}:{img.parent}', 'alpine', 'sh', '-c', 'apk add -q e2fsprogs && exec "$@"', '-', *command]
    return run(command)

# ---------------------------------------------------------------- GPT (UEFI specification, chapter 5)
SECTOR = 512
ESP_GUID, MSDATA_GUID = 'C12A7328-F81F-11D2-BA4B-00A0C93EC93B', 'EBD0A0A2-B9E5-4433-87C0-68B6B72699C7'
GPT_HEADER = struct.Struct('<8s4sIII4Q16sQIII')      # signature, version, size, checksum, 0, this one, the other one, first and last for use, disk, table, its size, its checksum
GPT_ENTRY = struct.Struct('<16s16sQQQ72s')           # type, the partition's own number, first, last, attributes, name
TABLE = 128                                          # entries; 32 sectors

def write_gpt(disk, size, parts):
    """Partitions PARTS [(type, name, first sector, last sector)] for the open image DISK of SIZE bytes."""
    end = size // SECTOR - 1
    table = b''.join(GPT_ENTRY.pack(uuid.UUID(kind).bytes_le, os.urandom(16), first, last, 0, name.encode('utf-16-le')) for kind, name, first, last in parts)
    table += bytes(TABLE * GPT_ENTRY.size - len(table))
    number = os.urandom(16)
    # The first copy is in front, the second at the end of the disk and in reverse: table, header.
    for here, there, where in (1, end, 2), (end, 1, end - 32):
        header = [b'EFI PART', bytes((0, 0, 1, 0)), GPT_HEADER.size, 0, 0, here, there, 34, end - 33, number, where, TABLE, GPT_ENTRY.size, zlib.crc32(table)]
        header[3] = zlib.crc32(GPT_HEADER.pack(*header))
        for sector, data in (here, GPT_HEADER.pack(*header)), (where, table):
            disk.seek(sector * SECTOR)
            disk.write(data)
    write_mbr(disk, [(0xee, 1, min(end, 0xffffffff))])      # for programs that know no GPT: the disk is in use

def write_mbr(disk, parts):
    """The old kind of partition table, with PARTS [(type, first sector, sectors)]."""
    entries = b''.join(struct.pack('<B3sB3sII', 0, b'\xfe\xff\xff', kind, b'\xfe\xff\xff', first, count) for kind, first, count in parts)
    disk.seek(446)
    disk.write(entries.ljust(64, b'\0') + b'\x55\xaa')

def gpt(path):
    """[(name, first byte, bytes)] of the GPT in PATH, or None. An image of an eMMC has its two boot partitions in front: the offsets count them."""
    with open(path, 'rb') as disk:
        for start in range(0, 4 * MIB, SECTOR):      # where the disk itself starts
            disk.seek(start + SECTOR)
            header = disk.read(GPT_HEADER.size)
            if header.startswith(b'EFI PART'): break
        else:
            return None
        table, count, size = GPT_HEADER.unpack(header)[10:13]
        disk.seek(start + table * SECTOR)
        entries = [GPT_ENTRY.unpack_from(disk.read(size)) for _ in range(count)]
    return [(name.decode('utf-16-le').split('\0')[0], start + first * SECTOR, (last + 1 - first) * SECTOR)
            for kind, _, first, last, _, name in entries if any(kind)]

# ---------------------------------------------------------------- the stick
# ---------------------------------------------------------------- the stick
def installer_list(name):
    """The words of install.sh's NAME="..." line (what every stick must have)."""
    m = re.search(rf'^{name}="([^"$]+)"', (usb / 'install.sh').read_text(), re.M)
    if not m: sys.exit(f'usb/install.sh has no plain {name}="..." line any more: update installer_qemu.py')
    return m.group(1).split()

def make_fat(label, mb, folder, image):
    """A FAT32 image with what is in FOLDER."""
    with open(image, 'wb') as f: f.truncate(mb * MIB)
    for command in ['mkfs.fat', '-F', '32', '-n', label, str(image)], ['mcopy', '-s', '-i', str(image), *map(str, sorted(folder.iterdir())), '::/']:
        r = run(command)
        assert r.returncode == 0, r.stderr

def build_tree(settings):
    """The stick's second partition: work/dessert, with everything in its folder dessert/."""
    shutil.rmtree(work / 'dessert', ignore_errors=True)
    G = work / 'dessert/dessert'
    os.makedirs(G)
    sh = (usb / 'install.sh').read_text()
    if sh.count('\nTTY=/dev/tty1\n') != 1: sys.exit('usb/install.sh has no single TTY=/dev/tty1 line any more: update installer_qemu.py')
    (G / 'install.sh').write_text(sh.replace('\nTTY=/dev/tty1\n', '\nTTY=/dev/ttyS0\n'))
    for f in installer_list('FILES'):
        if f == 'super.img': (G / f).write_bytes(os.urandom(6 * MIB))
        elif f == 'super.layout': (G / f).write_bytes(b'test dummy layout')
        elif (usb / f).exists(): shutil.copy(usb / f, G / f)
        else:
            print(f'   note: usb/{f} is missing, a dummy is used', flush=True)
            (G / f).write_bytes(b'test dummy ' + f.encode())
    shutil.copy(usb / 'data_encryption.sh', G)   # optional in install.sh; with it the installer asks about encryption
    for d in installer_list('DIRS'):
        if d == 'installer': shutil.copytree(usb / d, G / d, symlinks=False)
        elif d != 'modules': (G / d).mkdir(); (G / d / 'dummy').write_bytes(os.urandom(70000))
    # modules: the tree's metadata and the four mmc host modules, so the installer's fallback (bind the stick's tree, modprobe) is exercised
    [release] = (usb / 'modules/lib/modules').iterdir()
    here = G / 'modules/lib/modules' / release.name
    drivers = 'kernel/drivers/mmc/host'
    os.makedirs(here / drivers)
    for name in [f.name for f in release.iterdir() if f.is_file()] + [f'{drivers}/{m}.ko' for m in 'cqhci sdhci sdhci-pci sdhci-uhs2'.split()]:
        shutil.copyfile(release / name, here / name)
    (G / 'dessert.cfg').write_text(settings)

def make_stick(path, cfg, edit=None, stick_kernel=None, mbr=False):
    """GPT stick image like tools/make_dessert86_image.sh makes: p1 EFI system partition (FAT "EFI") with the kernel, p2 FAT "DESSERT".
    edit(DIR) changes the dessert/ folder first; stick_kernel = the kernel file's bytes on the stick (QEMU boots the real one with -kernel).
    mbr=True: an MBR stick made by hand instead, both partitions FAT32 LBA (type c), no EFI partition type."""
    build_tree(cfg)
    if edit:
        edit(work / 'dessert/dessert')
    efi = work / 'efi'
    os.makedirs(efi / 'EFI/BOOT', exist_ok=True)
    (efi / 'EFI/BOOT/BOOTX64.EFI').write_bytes(stick_kernel or kernel.read_bytes())
    gpt_parts, mbr_parts, at = [], [], 2048
    with open(path, 'wb') as out:
        for label, mb, folder, kind in ('EFI', 64, efi, ESP_GUID), ('DESSERT', 192, work / 'dessert', MSDATA_GUID):
            make_fat(label, mb, folder, work / 'part.fat')
            out.seek(at * SECTOR)
            out.write((work / 'part.fat').read_bytes())
            sectors = mb * MIB // SECTOR
            gpt_parts.append((kind, label, at, at + sectors - 1)); mbr_parts.append((0x0c, at, sectors))
            at += sectors
        os.unlink(work / 'part.fat')
        size = (at + 2048) * SECTOR
        out.truncate(size)
        if mbr: write_mbr(out, mbr_parts)
        else: write_gpt(out, size, gpt_parts)

def installed_files_differ(tree):
    """Files of the stick's dessert/ folder that are missing or different in TREE (the installed dessert/ folder)."""
    src, bad = work / 'dessert/dessert', []
    for f in sorted(p for p in src.rglob('*') if p.is_file()):
        rel = f.relative_to(src)
        if rel.name in ('dessert.cfg', 'install.sh'): continue   # dessert.cfg is rewritten; stage0 runs install.sh from the stick only
        if not (tree / rel).exists() or (tree / rel).read_bytes() != f.read_bytes(): bad.append(str(rel))
    return bad

# ---------------------------------------------------------------- QEMU
def qemu_has_device(name):
    r = run(['qemu-system-x86_64', '-machine', 'q35', '-device', 'help'])
    return f'name "{name}"' in r.stdout + r.stderr
CMD_TAIL = 'rdinit=/init console=ttyS0 8250.nr_uarts=1 loglevel=7 panic=-1'
DISK_MENU = r'Choose target disk \[1-\d+, default: 1\]: '
def drive(ident, path):
    return ['-drive', f'format=raw,if=none,id={ident},file={path}', '-device']
def sata(path, ident='sd0', serial='SATA-TEST-123', port=0):
    return [*drive(ident, path), f'ide-hd,bus=ide.{port},drive={ident},serial={serial}']
def nvme(path, serial='NVME-TEST-123'):
    return [*drive('nv', path), f'nvme,drive=nv,serial={serial}']

def cpio_file(name, data):
    """An initramfs with this one program in it (cpio, "newc")."""
    out = b''
    for n, mode, d in ((name, 0o100755, data), ('TRAILER!!!', 0, b'')):
        n = n.encode() + b'\0'
        out += b'070701' + b''.join(b'%08x' % v for v in (1 if d else 0, mode, 0, 0, 1, 0, len(d), 0, 0, 0, 0, len(n), 0)) + n
        out += b'\0' * (-len(out) % 4) + d; out += b'\0' * (-len(out) % 4)
    return out

def qemu(stick, disks, confirm, done_re, timeout, label, images=(), target=''):
    """Boot and follow the serial port until done_re matches (or "INSTALL FAILED", QEMU exits, the timeout). Returns (text, matched).
    confirm: what is "typed" as the serial number (None: no installer, the kernel's and stage0's log goes to the serial port instead).
    target: the answer to the installer's disk menu ('' = Enter, the default). images: disk files to watch for size."""
    cmd = ['qemu-system-x86_64', '-machine', 'q35,accel=kvm:tcg', '-cpu', 'Skylake-Client', '-m', '2048', '-smp', '2', '-nographic', '-no-reboot', '-nic', 'none']
    if stick: cmd += ['-device', 'qemu-xhci', *drive('stick', stick), 'usb-storage,drive=stick']
    # stage0 sets the console log level to 1; ignore_loglevel shows its log anyway (not with the installer: it would cut into its lines)
    tail = 'ignore_loglevel' if confirm is None else f'dessert_install_confirm={confirm}'
    if confirm is not None and ENCRYPT: tail += ' dessert_install_encrypt=ENCRYPT'
    cmd += disks + ['-kernel', str(kernel), '-append', f'{CMD_TAIL} {tail}']
    if os.environ.get('DESSERT_TEST_INIT'):      # a stage0 to put over the one inside the kernel, to try a change without building a kernel
        (work / 'init.cpio').write_bytes(cpio_file('init', pathlib.Path(os.environ['DESSERT_TEST_INIT']).read_bytes()))
        cmd += ['-initrd', str(work / 'init.cpio')]
    started, answered, why, txt = time.time(), False, 'timeout', ''
    seen = lambda: log.read_bytes().decode(errors='replace').replace('\r\n', '\n')
    log = work / f'qemu-{label}.log'
    with open(log, 'wb') as out:
        computer = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=out, stderr=subprocess.STDOUT)
    def press(keys):
        with contextlib.suppress(OSError):      # it has ended by itself
            computer.stdin.write(keys.encode()); computer.stdin.flush()
    while time.time() < started + timeout:
        ended = computer.poll() is not None
        txt = seen()
        if re.search(done_re, txt): why = 'matched'
        elif 'INSTALL FAILED' in txt:
            time.sleep(1); txt = seen()             # the rest of that line, which may be what is waited for
            why = 'matched' if re.search(done_re, txt) else 'INSTALL FAILED'
        elif ended: why = 'QEMU ended'
        elif any(i.exists() and i.stat().st_blocks * 512 > MAX_DISK_GB * 1e9 for i in images):
            why = f'{label}: a disk image uses more than {MAX_DISK_GB} GB'; FAIL.append(why)
        if why != 'timeout': break
        if not answered and re.search(DISK_MENU, txt):
            answered = True; press(target + '\n')
        time.sleep(0.2)
    # Ctrl-A x is QEMU's own key for "switch off": it writes the disks out first, and the next start may open them.
    press('\x01x')
    with contextlib.suppress(subprocess.TimeoutExpired): computer.wait(30)
    computer.kill(); computer.wait(); computer.stdin.close()
    print(f'   [{label}] {time.time() - started:.0f}s, {why}', flush=True)
    if why != 'matched':
        print('   | ' + '\n   | '.join(txt.splitlines()[-12:]), flush=True)
    return txt, why == 'matched'

def shown(txt, what):
    """The installer's "Model:" or "Serial:" line."""
    found = re.findall(rf'^ +{what}: +(.*?) *$', txt, re.M)
    return found[0] if found else None

# ---------------------------------------------------------------- disks
MARK = b'nothing has been written here.  ' * 15
def fresh_disk(path):
    """An empty disk of 32 GB that takes no room yet, with MARK in its first sector."""
    path.write_bytes(MARK)
    os.truncate(path, 32 * GIB)

def untouched(path):
    with open(path, 'rb') as disk:
        return disk.read(len(MARK)) == MARK and gpt(path) is None and path.stat().st_blocks * 512 < MIB

# ---------------------------------------------------------------- clean install and update, the same on every kind of disk
def clean_install_and_update(stick, img, disks, dev, kind, serial_ok, cfg):
    """1. wrong serial, 2. install, 3. update on the disk image IMG. Returns the partitions {name: (offset, size)}, or None."""
    print('== 1. wrong serial: must cancel and write nothing', flush=True)
    fresh_disk(img); make_stick(stick, cfg)
    txt, ok = qemu(stick, disks, 'wrong-serial', r'Cancelled\. Nothing was written', 600, 'cancel', [img])
    check(f'Target Disk: {dev} ({kind})' in txt, f'installer picked {dev} and shows it as {kind}')
    serial = shown(txt, 'Serial')
    check(bool(serial) and serial_ok(serial), f"serial shown is the drive's: {serial}")
    check(bool(shown(txt, 'Model')), f'model shown: {shown(txt, "Model")}')
    check(ok, 'a wrong serial number: cancelled')
    check(untouched(img), 'disk untouched after the cancelled install (marker intact, nothing allocated, no partition table)')
    if not serial: return None

    print('== 2. correct serial: install', flush=True)
    txt, ok = qemu(stick, disks, serial, rf'successfully installed on {dev}!', 1500, 'install', [img])
    check(ok, 'the right one: installed')
    parts = {p[0]: p[1:] for p in gpt(img) or []}
    check(list(parts) == ['DESSERT_EFI', 'DESSERTSYS', 'DESSERT_META', 'DESSERT_DATA'], f'GPT: {list(parts)}')
    if not ok or len(parts) != 4: return None
    at = lambda n: f'{img}@@{parts[n][0]}'
    check(parts['DESSERTSYS'][1] == 12 * GIB, f'DESSERTSYS is 12 GiB ({parts["DESSERTSYS"][1] // MIB} MiB)')
    def installed_kernel():
        k = work / 'k.efi'; k.unlink(missing_ok=True)
        run(['mcopy', '-n', '-i', at('DESSERT_EFI'), '::EFI/BOOT/BOOTX64.EFI', str(k)])
        return k.read_bytes() if k.exists() else None
    check(installed_kernel() == kernel.read_bytes(), 'the kernel is EFI/BOOT/BOOTX64.EFI on DESSERT_EFI')
    out = work / 'x'
    shutil.rmtree(out, ignore_errors=True); os.mkdir(out)
    r = run(['mcopy', '-n', '-s', '-i', at('DESSERTSYS'), '::dessert', str(out)])
    check(r.returncode == 0, 'DESSERTSYS read back with mtools ' + r.stderr.strip()[:200])
    bad = installed_files_differ(out / 'dessert')
    check(bad == [], f'DESSERTSYS has every file of the stick, the same ({" ".join(bad[:5]) or "all"})')
    check_installed_cfg(out / 'dessert')
    check_encryption(img, parts['DESSERT_DATA'][0], txt)
    for n in ('DESSERT_META', 'DESSERT_DATA'): check(e2fsck(img, parts[n][0]).returncode == 0, f'e2fsck {n} clean')
    r = run(['mlabel', '-s', '-i', at('DESSERTSYS'), '::'])
    check('DESSERTSYS' in r.stdout + r.stderr, 'the FAT partition is called DESSERTSYS')

    print('== 3. update of the installed copy', flush=True)
    newer = kernel.read_bytes() + b'newer kernel on the stick'
    make_stick(stick, cfg + 'ACTION=update\n', CHANGE_HOOK, newer)
    txt, ok = qemu(stick, disks, 'update-test', r'Update done\.', 900, 'update', [img])
    check(ok and 'Verifying' in txt and 'verify failed' not in txt, 'update completed and verified')
    check(hook_updated(at('DESSERTSYS')), 'changed file reached DESSERTSYS')
    check(installed_kernel() == newer, "the stick's newer kernel was installed")
    check(e2fsck(img, parts['DESSERT_DATA'][0]).returncode == 0, 'DESSERT_DATA still clean after the update')

    print('== 3b. update from a hand-made MBR stick: its kernel, not the laptop\'s DESSERT_EFI one', flush=True)
    newest = kernel.read_bytes() + b'newest kernel, on an MBR stick'
    make_stick(stick, cfg + 'ACTION=update\n', stick_kernel=newest, mbr=True)
    txt, ok = qemu(stick, disks, 'update-test', r'Update done\.', 900, 'update-mbr', [img])
    check(ok and 'verify failed' not in txt, 'update from the MBR stick completed and verified')
    check(installed_kernel() == newest, "the MBR stick's kernel was installed")
    return parts

def check_installed_cfg(tree):
    cfg = (tree / 'dessert.cfg').read_text() if (tree / 'dessert.cfg').exists() else ''
    check('MODE=boot' in cfg and 'MODE=install' not in cfg, 'installed dessert.cfg boots normally (MODE=boot)')

CHANGED = b'# changed on the stick, update must copy this\n'
def CHANGE_HOOK(G): (G / 'hook.sh').write_bytes(CHANGED)
def hook_updated(mtools_image):
    out = work / 'hook.out'; out.unlink(missing_ok=True)
    run(['mcopy', '-n', '-i', mtools_image, '::dessert/hook.sh', str(out)])
    return out.exists() and out.read_bytes() == CHANGED

def check_boot_alone(disks, dev):
    """stage0 must find the install without the stick."""
    txt, ok = qemu(None, disks, None, r'found dessert volume on \S+ at \S+ \(|FATAL: no DESSERT', 240, 'boot')
    check(f'found dessert volume on nvme at {dev}' in txt, f'stage0 found DESSERTSYS on {dev} without the stick')
