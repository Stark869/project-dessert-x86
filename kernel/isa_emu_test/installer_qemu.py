"""installer_qemu.py -- what run_installer_{sata,emmc,dualboot}.py share: the fake stick, QEMU, the checks.

The stick has the real usb/install.sh and everything it asks for: the lists are read from its own FILES= and DIRS= lines, so a script added
there needs no change here. Real files where usb/ has them, small dummies for the big items. One line of the stick's install.sh is changed:
it shows its text and reads its answers on /dev/tty1, here on /dev/ttyS0, which QEMU connects to this program.
Needs usb/modules (kernel modules), qemu-system-x86_64, mkfs.fat, mtools, e2fsprogs. /dev/kvm is used when QEMU can open it."""
import os, pathlib, re, shutil, struct, subprocess, sys, tempfile, time, uuid, zlib

repo = pathlib.Path(__file__).resolve().parents[2]
usb = repo / 'usb'
MIB = 1 << 20
GIB = 1 << 30
MAX_DISK_GB = 6     # qemu() stops a run whose disk image really uses more (an early version of these tests filled a Mac's disk)
FAIL = []
work = kernel = None
ENCRYPT = False     # --encrypt: answer ENCRYPT to the installer's file encryption question (usb/data_encryption.sh)


def setup(name, kernel_path, keep=None):
    """Work folder and kernel for this run; returns the work folder."""
    global work, kernel
    free_gb = shutil.disk_usage(tempfile.gettempdir()).free / 1e9
    if free_gb < 15:
        sys.exit(f'refusing to run: only {free_gb:.1f} GB free, need 15 GB (the emulated disks can grow by several GB)')
    kernel = pathlib.Path(kernel_path).resolve()
    work = pathlib.Path(keep).resolve() if keep else pathlib.Path(tempfile.mkdtemp(prefix=f'dessert-{name}-'))
    work.mkdir(parents=True, exist_ok=True)
    return work

def finish(marker, keep):
    print('RESULT:', marker if not FAIL else 'FAILED: ' + '; '.join(FAIL))
    if not keep: shutil.rmtree(work, ignore_errors=True)
    sys.exit(1 if FAIL else 0)

def check(ok, msg):
    print(('PASS ' if ok else 'FAIL ') + msg, flush=True)
    if not ok: FAIL.append(msg)

def run(cmd, **kw): return subprocess.run(cmd, capture_output=True, text=True, errors='replace', **kw)

def check_encryption(img, offset, txt):
    """The installer asked about file encryption, and DESSERT_DATA at OFFSET has ext4's encrypt feature only when the answer was ENCRYPT."""
    check('Encrypt your apps and files?' in txt and ('Encryption: ON' if ENCRYPT else 'Encryption: off (normal install)') in txt,
          f'the encryption question: {"ENCRYPT = on" if ENCRYPT else "no answer = off"}')
    with open(img, 'rb') as f: f.seek(offset + 1024); sb = f.read(1024)
    inc, com = int.from_bytes(sb[96:100], 'little'), int.from_bytes(sb[92:96], 'little')
    check(sb[56:58] == b'\x53\xef' and bool(inc & 0x10000) == ENCRYPT and not com & 0x800,
          f'DESSERT_DATA ext4 features: encrypt {"on" if inc & 0x10000 else "off"}, stable_inodes {"on" if com & 0x800 else "off"}')

def e2fsck(img, offset):
    """e2fsck -fn on the ext4 filesystem at OFFSET bytes in IMG: the host's e2fsprogs if present, else alpine in docker."""
    if shutil.which('e2fsck'): return run(['e2fsck', '-fn', f'{img}?offset={offset}'])
    return run(['docker', 'run', '--rm', '--platform', 'linux/amd64', '-v', f'{img.parent}:/w', 'alpine:latest', 'sh', '-c',
                f'apk add -q e2fsprogs >/dev/null && e2fsck -fn "/w/{img.name}?offset={offset}"'])

# ---------------------------------------------------------------- GPT, written by hand
ESP_GUID = 'C12A7328-F81F-11D2-BA4B-00A0C93EC93B'
MSDATA_GUID = 'EBD0A0A2-B9E5-4433-87C0-68B6B72699C7'
def gpt_entries(parts):
    out = b''
    for guid, name, first, last in parts:
        out += uuid.UUID(guid).bytes_le + uuid.uuid4().bytes_le + struct.pack('<QQQ', first, last, 0) + name.encode('utf-16le').ljust(72, b'\0')
    return out.ljust(128 * 128, b'\0')

def write_gpt(f, disk_bytes, parts):
    """GPT with PARTS [(type guid, name, first sector, last sector)] on the open disk image F of DISK_BYTES."""
    nsec = disk_bytes // 512
    ents = gpt_entries(parts)
    def header(cur, other, first_usable, last_usable, ent_lba):
        h = bytearray(92)
        h[0:8] = b'EFI PART'; struct.pack_into('<IIII', h, 8, 0x10000, 92, 0, 0)
        struct.pack_into('<QQQQ', h, 24, cur, other, first_usable, last_usable)
        h[56:72] = uuid.uuid4().bytes_le
        struct.pack_into('<QIII', h, 72, ent_lba, 128, 128, zlib.crc32(ents))
        struct.pack_into('<I', h, 16, zlib.crc32(bytes(h)))
        return bytes(h).ljust(512, b'\0')
    mbr = bytearray(512); mbr[446 + 4] = 0xee; struct.pack_into('<II', mbr, 446 + 8, 1, min(nsec - 1, 0xffffffff)); mbr[510:512] = b'\x55\xaa'
    f.seek(0); f.write(mbr)
    f.seek(512); f.write(header(1, nsec - 1, 34, nsec - 34, 2))
    f.seek(1024); f.write(ents)
    f.seek((nsec - 33) * 512); f.write(ents)
    f.seek((nsec - 1) * 512); f.write(header(nsec - 1, 1, 34, nsec - 34, nsec - 33))

# ---------------------------------------------------------------- the stick
def installer_list(name):
    """The words of install.sh's NAME="..." line (what every stick must have)."""
    m = re.search(rf'^{name}="([^"$]+)"', (usb / 'install.sh').read_text(), re.M)
    if not m: sys.exit(f'usb/install.sh has no plain {name}="..." line any more: update installer_qemu.py')
    return m.group(1).split()

def build_tree(cfg):
    g = work / 'dessert'
    shutil.rmtree(g, ignore_errors=True); G = g / 'dessert'; G.mkdir(parents=True)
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
    kver = next((usb / 'modules/lib/modules').iterdir()).name
    src, md = usb / 'modules/lib/modules' / kver, G / 'modules/lib/modules' / kver
    mmc = md / 'kernel/drivers/mmc/host'; mmc.mkdir(parents=True)
    for f in src.iterdir():
        if f.is_file(): shutil.copy(f, md / f.name)
    for m in ('sdhci', 'sdhci-uhs2', 'cqhci', 'sdhci-pci'):
        shutil.copy(src / 'kernel/drivers/mmc/host' / (m + '.ko'), mmc / (m + '.ko'))
    (G / 'dessert.cfg').write_text(cfg)

def make_stick(path, cfg, edit=None, stick_kernel=None, mbr=False):
    """GPT stick image like tools/make_dessert86_image.sh makes: p1 EFI system partition (FAT "EFI") with the kernel, p2 FAT "DESSERT".
    edit(DIR) changes the dessert/ folder first; stick_kernel = the kernel file's bytes on the stick (QEMU boots the real one with -kernel).
    mbr=True: an MBR stick made by hand instead, both partitions FAT32 LBA (type c), no EFI partition type."""
    build_tree(cfg)
    if edit: edit(work / 'dessert/dessert')
    efi = work / 'efi'; shutil.rmtree(efi, ignore_errors=True); (efi / 'EFI/BOOT').mkdir(parents=True)
    (efi / 'EFI/BOOT/BOOTX64.EFI').write_bytes(stick_kernel or kernel.read_bytes())
    parts, first = [], 2048
    with open(path, 'wb') as out:
        for label, mb, src, guid, name in (('EFI', 64, efi, ESP_GUID, 'Project Dessert x86 EFI'), ('DESSERT', 192, work / 'dessert', MSDATA_GUID, 'DESSERT')):
            p = work / 'part.fat'; p.write_bytes(b''); os.truncate(p, mb * MIB)
            r = run(['mkfs.fat', '-F', '32', '-n', label, str(p)]); assert r.returncode == 0, r.stderr
            r = run(['mcopy', '-s', '-i', str(p)] + [str(x) for x in sorted(src.iterdir())] + ['::/']); assert r.returncode == 0, r.stderr
            out.seek(first * 512); out.write(p.read_bytes()); p.unlink()
            parts.append((guid, name, first, first + mb * MIB // 512 - 1)); first += mb * MIB // 512
        size = (first + 2048) * 512
        out.truncate(size)
        if not mbr: write_gpt(out, size, parts); return
        table = bytearray(512)
        for i, (_, _, a, b) in enumerate(parts):
            table[446 + 16 * i:446 + 16 * (i + 1)] = struct.pack('<B3sB3sII', 0, b'\xfe\xff\xff', 0x0c, b'\xfe\xff\xff', a, b - a + 1)
        table[510:512] = b'\x55\xaa'
        out.seek(0); out.write(table)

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
CMD_TAIL = 'console=ttyS0 8250.nr_uarts=1 panic=-1 loglevel=7 rdinit=/init'
DISK_MENU = r'Choose target disk \[1-\d+, default: 1\]: '
def sata(path, ident='sd0', serial='SATA-TEST-123', port=0):
    return ['-drive', f'if=none,id={ident},file={path},format=raw', '-device', f'ide-hd,drive={ident},bus=ide.{port},serial={serial}']
def nvme(path, serial='NVME-TEST-123'):
    return ['-drive', f'if=none,id=nv,file={path},format=raw', '-device', f'nvme,drive=nv,serial={serial}']

def qemu(stick, disks, confirm, done_re, timeout, label, images=(), target=''):
    """Boot and follow the serial port until done_re matches (or "INSTALL FAILED", QEMU exits, the timeout). Returns (text, matched).
    confirm: what is "typed" as the serial number (None: no installer, the kernel's and stage0's log goes to the serial port instead).
    target: the answer to the installer's disk menu ('' = Enter, the default). images: disk files to watch for size."""
    cmd = ['qemu-system-x86_64', '-machine', 'q35,accel=kvm:tcg', '-cpu', 'Skylake-Client', '-m', '2048', '-smp', '2', '-nographic', '-no-reboot', '-nic', 'none']
    if stick: cmd += ['-drive', f'if=none,id=stick,file={stick},format=raw', '-device', 'qemu-xhci', '-device', 'usb-storage,drive=stick']
    # stage0 sets the console log level to 1; ignore_loglevel shows its log anyway (not with the installer: it would cut into its lines)
    tail = 'ignore_loglevel' if confirm is None else f'dessert_install_confirm={confirm}'
    if confirm is not None and ENCRYPT: tail += ' dessert_install_encrypt=ENCRYPT'
    cmd += disks + ['-kernel', str(kernel), '-append', f'{CMD_TAIL} {tail}']
    log = work / f'qemu-{label}.log'
    t0 = time.time(); txt = ''; buf = b''; matched = answered = False; why = 'timeout'
    with open(log, 'wb') as lf:
        p = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, stdin=subprocess.PIPE)
        os.set_blocking(p.stdout.fileno(), False)
        while time.time() - t0 < timeout:
            d = p.stdout.read(65536)
            if d:
                buf += d; lf.write(d); lf.flush()
                txt = buf.decode(errors='replace').replace('\r\n', '\n')
                if re.search(done_re, txt): matched = True; why = 'matched'; break
                if 'INSTALL FAILED' in txt: why = 'INSTALL FAILED'; break
                if not answered and re.search(DISK_MENU, txt):
                    answered = True; p.stdin.write(target.encode() + b'\n'); p.stdin.flush()
            elif p.poll() is not None: why = 'QEMU ended'; break
            else: time.sleep(0.1)
            if any(i.exists() and i.stat().st_blocks * 512 > MAX_DISK_GB * 1e9 for i in images):
                FAIL.append(f'{label}: a disk image uses more than {MAX_DISK_GB} GB'); why = FAIL[-1]; break
        # quit QEMU from its console (Ctrl-A x): the disk images are written out and unlocked before the next boot opens them
        if p.poll() is None:
            try: p.stdin.write(b'\x01x'); p.stdin.flush()
            except OSError: pass
            try: p.wait(30)
            except subprocess.TimeoutExpired: p.kill(); p.wait()
    print(f'   [{label}] {time.time() - t0:.0f}s, {why}', flush=True)
    if not matched: print('\n'.join('   | ' + l for l in txt.splitlines()[-12:]), flush=True)
    return txt, matched

def shown(txt, what):
    """The installer's "Model:" or "Serial:" line."""
    m = re.search(rf'^ +{what}: +(.*?) *$', txt, re.M)
    return m.group(1) if m else None

# ---------------------------------------------------------------- disks
def fresh_disk(p):
    p.unlink(missing_ok=True)
    with open(p, 'wb') as f: f.truncate(32 * GIB); f.write(b'D' * 480)   # recognisable, to prove "nothing was written"

def gpt(path):
    """[(name, first byte, bytes)] of the GPT in PATH, or None. An eMMC image starts with its two boot partitions: offsets are the file's."""
    with open(path, 'rb') as f:
        head = f.read(4 * MIB)
        k = next((i for i in range(1, len(head) // 512) if head[i * 512:i * 512 + 8] == b'EFI PART'), None)
        if k is None: return None
        base = (k - 1) * 512
        ent_lba, n, sz = struct.unpack_from('<QII', head, k * 512 + 72)
        f.seek(base + ent_lba * 512); data = f.read(n * sz)
    out = []
    for i in range(n):
        e = data[i * sz:(i + 1) * sz]
        if e[:16] == b'\0' * 16: continue
        first, last = struct.unpack_from('<QQ', e, 32)
        out.append((e[56:128].decode('utf-16le').rstrip('\0'), base + first * 512, (last - first + 1) * 512))
    return out

def untouched(p):
    with open(p, 'rb') as f: head = f.read(480)
    return head == b'D' * 480 and os.stat(p).st_blocks * 512 < MIB and gpt(p) is None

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
    check(ok, 'cancelled with a wrong serial')
    check(untouched(img), 'disk untouched after the cancelled install (marker intact, nothing allocated, no partition table)')
    if not serial: return None

    print('== 2. correct serial: install', flush=True)
    txt, ok = qemu(stick, disks, serial, rf'successfully installed on {dev}!', 1500, 'install', [img])
    check(ok, 'installer reports success')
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
    out = work / 'x'; shutil.rmtree(out, ignore_errors=True); out.mkdir()
    r = run(['mcopy', '-n', '-s', '-i', at('DESSERTSYS'), '::dessert', str(out)])
    check(r.returncode == 0, 'DESSERTSYS read back with mtools ' + r.stderr.strip()[:200])
    bad = installed_files_differ(out / 'dessert')
    check(not bad, f'every stick file is on DESSERTSYS and identical ({len(bad)} differ{": " + ", ".join(bad[:5]) if bad else ""})')
    check_installed_cfg(out / 'dessert')
    check_encryption(img, parts['DESSERT_DATA'][0], txt)
    for n in ('DESSERT_META', 'DESSERT_DATA'): check(e2fsck(img, parts[n][0]).returncode == 0, f'e2fsck {n} clean')
    r = run(['mlabel', '-s', '-i', at('DESSERTSYS'), '::'])
    check('DESSERTSYS' in (r.stdout + r.stderr), 'DESSERTSYS FAT label')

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
    txt, ok = qemu(None, disks, None, r'found dessert volume on \S+ at \S+|FATAL: no DESSERT', 240, 'boot')
    check(f'found dessert volume on nvme at {dev}' in txt, f'stage0 found DESSERTSYS on {dev} without the stick')
