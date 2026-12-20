#!/usr/bin/env python3
"""tools/Repair-Stick.bat on image files: a stick whose partition table Windows "repaired" (gbOS86 #144), one fresh from Rufus, a good one,
and disks it must refuse. Runs the script's PowerShell part, so it needs powershell.exe (Windows, WSL) or pwsh; skipped without.
  python3 tools/test_repair_stick.py"""
import hashlib, os, shutil, struct, subprocess, sys, tempfile, uuid, zlib
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BAT = os.path.join(ROOT, 'tools', 'Repair-Stick.bat')
S = 512
IMG, DISK = 40 * 2048, 64 * 2048           # sectors: the flashed image, the stick
ESP, BASIC = 'C12A7328-F81F-11D2-BA4B-00A0C93EC93B', 'EBD0A0A2-B9E5-4433-87C0-68B6B72699C7'
PARTS = [('Project Dessert x86 EFI', ESP, 2048, 8 * 2048), ('Project Dessert x86', BASIC, 2048 + 8 * 2048, 30 * 2048)]
crc = lambda b: zlib.crc32(b) & 0xFFFFFFFF


def entries(parts):
    e = bytearray(16384)
    for i, (name, t, first, n) in enumerate(parts):
        e[i * 128:i * 128 + 128] = struct.pack('<16s16sQQQ72s', uuid.UUID(t).bytes_le, uuid.uuid4().bytes_le, first, first + n - 1, 0,
                                               name.encode('utf-16-le'))
    return bytes(e)


def header(my, alt, last, elba, ecrc, guid):
    h = lambda c: struct.pack('<8sIII4xQQQQ16sQIII', b'EFI PART', 0x10000, 92, c, my, alt, 34, last, guid, elba, 128, 128, ecrc)
    return h(crc(h(0))).ljust(S, b'\0')


def stick(path, parts, end=IMG):
    """A disk of DISK sectors with an image whose GPT ends at sector `end`."""
    e, g = entries(parts), uuid.uuid4().bytes_le
    with open(path, 'wb') as f:
        f.truncate(DISK * S)
        mbr = bytearray(S); mbr[446:462] = struct.pack('<B3sB3sII', 0, b'\0\2\0', 0xEE, b'\xff' * 3, 1, end - 1); mbr[510:] = b'\x55\xaa'
        for lba, b in ((0, mbr), (1, header(1, end - 1, end - 34, 2, crc(e), g)), (2, e), (end - 33, e),
                       (end - 1, header(end - 1, 1, end - 34, end - 33, crc(e), g))):
            f.seek(lba * S); f.write(b)
        for i, p in enumerate(parts):
            f.seek(p[2] * S); f.write(b'DATA%d' % i)
    return e, g


def windows_damage(path, e, g):
    """What #144 describes: the first header now points at an entry array at the end of the disk, where there is none."""
    with open(path, 'r+b') as f:
        f.seek(S); f.write(header(1, DISK - 1, DISK - 34, DISK - 33, crc(e), g))


def check(path, e, g):
    d = open(path, 'rb').read()
    for lba, alt, elba in ((1, DISK - 1, 2), (DISK - 1, 1, DISK - 33)):
        h = d[lba * S:lba * S + S]
        assert h == header(lba, alt, DISK - 34, elba, crc(e), g), 'header at sector %d' % lba
        assert d[elba * S:elba * S + 16384] == e, 'entries at sector %d' % elba
    assert struct.unpack_from('<I', d, 458)[0] == DISK - 1, 'protective MBR size'
    for i, p in enumerate(PARTS):
        assert d[p[2] * S:p[2] * S + 5] == b'DATA%d' % i, 'partition data changed'


def main():
    ps = shutil.which('powershell.exe') or shutil.which('pwsh')
    if not os.path.exists(BAT):
        sys.exit('FAIL: tools/Repair-Stick.bat missing')
    raw = open(BAT, 'rb').read()
    assert raw.count(b'\n') == raw.count(b'\r\n'), 'Repair-Stick.bat needs CRLF line ends'
    raw.decode('ascii')
    if not ps:
        print('REPAIR_STICK_TEST_SKIP (no powershell.exe or pwsh)'); return
    win = lambda p: subprocess.check_output(['wslpath', '-w', p], text=True).strip() if ps.endswith('.exe') and os.name != 'nt' else p
    T = tempfile.mkdtemp()
    try:
        ps1, img = os.path.join(T, 'r.ps1'), os.path.join(T, 'stick.img')
        open(ps1, 'wb').write(raw[raw.rindex(b'#PS-START'):])

        def run():
            env = dict(os.environ, DESSERT_REPAIR_IMAGE=win(img))
            env['WSLENV'] = 'DESSERT_REPAIR_IMAGE:' + env.get('WSLENV', '')
            r = subprocess.run([ps, '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', win(ps1)], env=env, cwd='/mnt/c' if os.path.isdir('/mnt/c') else T,
                               capture_output=True, text=True, stdin=subprocess.DEVNULL)
            return r.returncode, r.stdout + r.stderr
        sha = lambda: hashlib.sha256(open(img, 'rb').read()).hexdigest()

        e, g = stick(img, PARTS); windows_damage(img, e, g)
        rc, out = run(); assert rc == 0, out; check(img, e, g); assert 'Repaired' in out, out
        before = sha(); rc, out = run()
        assert rc == 0 and 'Nothing to repair' in out and sha() == before, out
        e, g = stick(img, PARTS)                                   # straight after flashing: nothing for Windows to "repair" later
        rc, out = run(); assert rc == 0, out; check(img, e, g)

        def refused(why, parts, edit=None):
            stick(img, parts)
            if edit:
                with open(img, 'r+b') as f: edit(f)
            b = sha(); rc, out = run()
            assert rc != 0 and 'STOPPED' in out, '%s: not refused (rc %d)\n%s' % (why, rc, out)
            assert sha() == b, why + ': the disk was changed'
        refused('another disk', [('Basic data partition', BASIC, 2048, 2048)])
        refused('partition past the end', [PARTS[0], PARTS[1][:3] + (DISK,)])
        refused('overlapping partitions', [PARTS[0], PARTS[1][:2] + (4096, 2048)])
        refused('entries gone', PARTS, lambda f: (f.seek(2 * S), f.write(bytes(16384))))
    finally:
        shutil.rmtree(T)
    print('REPAIR_STICK_TEST_PASS')


main()
