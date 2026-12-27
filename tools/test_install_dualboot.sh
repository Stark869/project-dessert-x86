#!/bin/sh
# tools/install_dualboot.sh on a made-up disk: which partitions it makes and formats, and when it stops. Nothing real is touched: the disk is a
# folder of empty files, and every program that could write to a disk is replaced by the one below. It stops at the first "mount".
exec python3 - "$(cd "$(dirname "$0")/.." && pwd)" <<'P'
import json, os, pathlib, re, subprocess, sys, tempfile

ROOT = pathlib.Path(sys.argv[1])
OURS = ['DESSERTSYS', 'DESSERT_META', 'DESSERT_DATA']
WINDOWS = [['EF00', 'EFI system partition', 'SYSTEM'], ['0C01', 'Microsoft reserved partition', ''], ['0700', 'Basic data partition', 'Windows'],
           *[['2700', 'Basic data partition', '']] * 4]

# Every program: reads and changes the disk in state.json, {number: [type, name in the table, file system label]}
PROGRAM = r'''#!/usr/bin/env python3
import json, os, sys
name, args = os.path.basename(sys.argv[0]), sys.argv[1:]
folder = os.environ['FAKE']
state = json.load(open(folder + '/state.json'))
disk, parts = state['disk'], state['parts']
up = '..' + disk            # lsblk gives names, and the installer puts /dev/ in front
after = lambda option: args[args.index(option) + 1]
wrote = None
if name == 'sgdisk' and args[0] == '-p':
    print('Number  Start (sector)    End (sector)  Size       Code  Name')
    for number, (kind, title, _) in parts.items():
        print(f'{number:>4} {int(number) * 9000:>15} {int(number) * 9000 + 8999:>15}   4.4 MiB     {kind}  {title}')
elif name == 'sgdisk':
    kinds = [args[i + 1][2:] for i, arg in enumerate(args) if arg == '-t']
    titles = [args[i + 1][2:] for i, arg in enumerate(args) if arg == '-c']
    for kind, title in zip(kinds, titles):
        number = next(str(n) for n in range(1, 129) if str(n) not in parts)
        parts[number] = [kind, title, '']
        open(disk + number, 'w').close()
    wrote = 'new ' + ' '.join(titles) if titles else 'attribute'
elif name == 'lsblk' and 'SERIAL' in args:
    print('S123 456')
elif name == 'lsblk':
    column = next((arg[5:] for arg in args if arg.startswith('NAME,')), '')
    for number, (kind, title, label) in parts.items():
        value = {'LABEL': label, 'PARTTYPE': 'c12a7328-f81f-11d2-ba4b-00a0c93ec93b' if kind == 'EF00' else 'x'}.get(column, '')
        print(up + number, value if state['udev'] else '')
elif name == 'blkid' and '-t' in args:
    want = after('-t').split('=')[1]
    print('\n'.join([disk + number for number, part in parts.items() if part[2] == want] + [d for d, label in state['others'] if label == want]))
elif name == 'blkid':
    label = parts[args[-1][args[-1].rindex(disk) + len(disk):]][2]
    print(label) if label else sys.exit(2)
elif name.startswith('mkfs'):
    number = args[-1][args[-1].rindex(disk) + len(disk):]
    parts[number][2] = after('-n' if name == 'mkfs.vfat' else '-L')
    wrote = f'{name} {number} {parts[number][2]}' + (' verity' if 'verity' in args else '')
elif name == 'findmnt':
    print('/dev/other-disk2')
elif name == 'id':
    print(0)
elif name == 'mount':
    print('mount ' + args[0][args[0].rindex(disk) + len(disk):], file=open(folder + '/wrote', 'a'))
    sys.exit(1)
if wrote:
    print(wrote, file=open(folder + '/wrote', 'a'))
    json.dump(state, open(folder + '/state.json', 'w'))
'''
failed = 0


def check(what, good, detail=''):
    global failed
    failed += not good
    print('PASS' if good else 'FAIL', what, '' if good else detail)


class Disk:
    def __init__(self, folder, more=(), udev=True, others=()):
        self.folder = pathlib.Path(folder)
        self.disk = str(self.folder / 'sdx')
        parts = {str(n): list(part) for n, part in enumerate(WINDOWS, 1)} | {str(n): ['8300', title, label] for n, title, label in more}
        for number in ['', *parts]:
            open(self.disk + number, 'w').close()
        (self.folder / 'state.json').write_text(json.dumps({'disk': self.disk, 'parts': parts, 'udev': udev, 'others': others}))
        (self.folder / 'bin').mkdir()
        for name in 'sgdisk lsblk blkid mkfs.vfat mkfs.ext4 findmnt id mount umount partprobe udevadm efibootmgr update-grub'.split():
            program = self.folder / 'bin' / name
            program.write_text(PROGRAM)
            program.chmod(0o755)
        script = (ROOT / 'tools/install_dualboot.sh').read_text().replace('[ -b ', '[ -e ')     # files, not block devices
        self.script = self.folder / 'tools' / 'install_dualboot.sh'
        self.script.parent.mkdir()
        self.script.write_text(script)

    def install(self, typed='', *options):
        """What it wrote to the disk, and what it said."""
        (self.folder / 'wrote').write_text('')
        env = os.environ | {'PATH': f'{self.folder}/bin:' + os.environ['PATH'], 'FAKE': str(self.folder)}
        run = subprocess.run(['sh', self.script, '--target', self.disk, '--allow-internal', *options], input=typed + '\n', capture_output=True, text=True, env=env)
        return [line for line in (self.folder / 'wrote').read_text().splitlines() if line != 'attribute'], run.stdout + run.stderr


def formatted(*numbers):
    kinds = ['mkfs.vfat {} DESSERTSYS', 'mkfs.ext4 {} DESSERT_META', 'mkfs.ext4 {} DESSERT_DATA verity']
    return [kind.format(number) for kind, number in zip(kinds, numbers)]


NEW = 'new ' + ' '.join(OURS)
SERIAL = 'S123456'
with tempfile.TemporaryDirectory() as top:
    def disk(name, **options):
        folder = pathlib.Path(top, name)
        folder.mkdir()
        return Disk(folder, **options)

    for udev in (True, False):          # without udev (WSL) lsblk knows neither labels nor types
        how = 'with udev' if udev else 'without udev'
        d = disk(how.replace(' ', '-'), udev=udev)
        wrote, said = d.install(SERIAL)
        check(f'first time, {how}: three partitions, formatted, and Windows left alone', wrote == [NEW, *formatted(8, 9, 10), 'mount 8'], (wrote, said))
        check(f'first time, {how}: the EFI partition is found', re.search(r'EFI partition: \S*sdx1$', said, re.M), said)
        wrote, said = d.install()
        check(f'second time, {how}: nothing is made or formatted, no question', wrote == ['mount 8'] and 'serial' not in said and 'Found existing' in said, (wrote, said))
        check(f'--dry-run, {how}: nothing at all', d.install('', '--dry-run')[0] == [])
        check(f'--reformat, {how}, wrong serial number: nothing', d.install('S123', '--reformat')[0] == [])
        wrote, said = d.install(SERIAL, '--reformat')
        check(f'--reformat, {how}: the same three', wrote == [*formatted(8, 9, 10), 'mount 8'], (wrote, said))

    for typed in ('', 's123456', 'yes', 'sdx'):
        wrote, said = disk(f'wrong-{typed}').install(typed)
        check(f'"{typed}" for the serial number: nothing is written', wrote == [] and 'Nothing was written' in said, (wrote, said))

    names = [[n, title, ''] for n, title in enumerate(OURS, 9)]
    wrote, said = disk('interrupted', more=names).install(SERIAL)
    check('three partitions without a file system, from a run that broke off: used again', wrote == [*formatted(9, 10, 11), 'mount 9'], (wrote, said))
    check('and named before the question', re.search(r'formats .*sdx9 .*sdx10 .*sdx11.*serial', said, re.S), said)
    wrote, said = disk('one', more=names[:1]).install(SERIAL)
    check('one such partition: three new ones, and it is left alone', wrote == [NEW, *formatted(8, 10, 11), 'mount 8'], (wrote, said))

    wrote, said = disk('second-system', more=[[9, 'DESSERTSYS', 'DESSERTSYS']]).install(SERIAL)
    check('a DESSERTSYS with a file system but without the others: stops', wrote == [] and re.search(r'already labelled DESSERTSYS: \S*sdx9\.', said), (wrote, said))
    d = disk('other-disk', more=[[n, title, title] for n, title in enumerate(OURS, 8)], others=[['/dev/other5', 'DESSERTSYS']])
    wrote, said = d.install()
    check('a DESSERTSYS on another disk: stops and names only that one', wrote == [] and re.search('already labelled DESSERTSYS: /dev/other5\\.', said), (wrote, said))

print('INSTALL_DUALBOOT_TEST_' + ('FAIL' if failed else 'PASS'))
sys.exit(failed != 0)
P
