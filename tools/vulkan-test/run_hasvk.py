#!/usr/bin/env python3
"""run_hasvk.py DRIVER.so [--compare OTHER.so] [--save FOLDER] -- does hasvk understand Android's buffers?

In a virtual computer with Google's libraries, hasvk_test.cpp plays an Intel chip of the 4th and 5th generation and Android's memory
allocator. The driver is asked for the layout of some 300 pictures per chip, in all formats, tilings and ways that Android uses, and every
answer is held against what the allocator made. --compare shows where another build of the driver answers differently. Nothing is drawn.
Needs what run.py needs.
"""
import argparse
import difflib
import pathlib
import re
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
import android_guest  # noqa: E402
import guest  # noqa: E402

CHIPS = {'1616': 'Broadwell', '0a16': 'Haswell', '0166': 'Ivy Bridge'}
BUILD = r'''
a=/w/android-headers; set -- /w/android-ndk-r*/toolchains/llvm/prebuilt/linux-x86_64/bin
$1/x86_64-linux-android34-clang++ -std=c++20 -O1 -Wall -Wextra -Wno-missing-field-initializers -static-libstdc++ -rdynamic -U_FORTIFY_SOURCE \
  -isystem $a/libhardware/include -isystem $a/libhardware/include_all -isystem $a/core/libcutils/include -isystem $a/core/libsystem/include \
  -isystem $a/native/vulkan/include -isystem $a/native/libs/nativewindow/include -isystem $a/native/libs/arect/include \
  /here/hasvk_test.cpp -o /out/hasvk_test
chown OWNER /out/hasvk_test
'''


def up(value, to):
    return (value + to - 1) // to * to


def expected(kind, width, height, tiling):
    """(offset, row) of each part, as hasvk_test.cpp's allocator makes them, in the order of Vulkan's planes"""
    size = 8 if '16 bit' in kind else 1 if re.search('420|YV12|NV12', kind) else 2 if re.search('565|P010', kind) else 4
    row = up(width * size, (64, 512, 128)[tiling])
    lines = up(height, (4, 8, 32)[tiling])
    end = row * lines
    if kind in ('NV12', 'camera NV12', 'P010'):
        return [(0, row), (end, row)]
    if '420' in kind or 'YV12' in kind:
        second, third = (end, row // 2), (end + row // 2 * (lines // 2), row // 2)
        return [(0, row), second, third] if kind == 'YUV420' else [(0, row), third, second]
    return [(0, row)]


def problems(text):
    """what is wrong in one chip's answers"""
    found, pictures = [], 0
    if not text.rstrip().endswith('END'):
        found.append('stopped early: ' + ' / '.join(text.rstrip().splitlines()[-2:]))
    for part in re.split(r'^(?=buffer |screen |own |format )', text, flags=re.M):
        title, _, answer = part.partition('\n')
        for word in ('REFERENCES', 'LEFT OVER', 'NOT WRITTEN', 'NOBODY WAITS'):
            if word in answer:
                found.append(f'{title}: {word}')
        given = re.match(r'(buffer|screen) (.+) (\d+)x(\d+) tiling (\d)', title)
        if not given:
            continue
        images = re.split(r'^  (?=ordinary|external|bound|created)', answer, flags=re.M)
        layouts = [[(int(o), int(r)) for o, r in re.findall(r'offset (\d+), row (\d+)', image)] for image in images]
        layouts = [layout for layout in layouts if layout]
        if 'too small' in title:
            if layouts:
                found.append(f'{title}: accepted')
            continue
        if given[2] == 'P010':                      # these chips cannot read it
            if '  properties -1000072003:' not in answer:
                found.append(f'{title}: not refused')
            continue
        want = expected(given[2], int(given[3]), int(given[4]), int(given[5]))
        pictures += len(layouts)
        if not layouts:
            found.append(f'{title}: no picture: {answer.strip()}')
        found += [f'{title}: {layout} instead of {want}' for layout in layouts if layout != want]
    return found, pictures


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('driver', type=pathlib.Path)
    parser.add_argument('--compare', type=pathlib.Path)
    parser.add_argument('--save', type=pathlib.Path)
    args = parser.parse_args()
    drivers = {'driver': args.driver} | ({'other': args.compare} if args.compare else {})
    check = guest.Checks()
    (guest.ROOT / 'build').mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='hasvk-', dir=guest.ROOT / 'build') as work:
        work = pathlib.Path(work)
        owner = f'{work.stat().st_uid}:{work.stat().st_gid}'
        subprocess.run(['docker', 'run', '--rm', '--platform', 'linux/amd64', '-v', 'dessert-swsr:/w:ro', '-v', f'{HERE}:/here:ro',
                        '-v', f'{work}:/out', 'debian:trixie-slim', 'sh', '-ec', BUILD.replace('OWNER', owner)], check=True)
        # libdrm looks for the chip in these folders
        script = r'''
d=$A/sys/dev/char; mount -t tmpfs tmpfs $d; p=$d/226:128/device; mkdir -p $p/drm/renderD128 $d/bus/pci
ln -s /sys/dev/char/bus/pci $p/subsystem; mkdir -p $A/dev/dri; mknod $A/dev/dri/renderD128 c 226 128
echo 'PCI_SLOT_NAME=0000:00:02.0' > $p/uevent; for f in vendor:0x8086 subsystem_vendor:0x8086 subsystem_device:0x1 revision:0x9; do echo ${f#*:} > $p/${f%:*}; done
'''
        for name in drivers:
            for chip in CHIPS:
                script += (f'echo 0x{chip} > $p/device; echo "=== {name} {chip}"\n'
                           f'{"OLD_DRIVER=1 " if name == "other" else ""}MESA_LOG=file android /mnt/hasvk_test /mnt/{name}.so {chip} 2>&1; echo "=== result $?"\n')
        files = {f'{name}.so': path.read_bytes() for name, path in drivers.items()} | {'hasvk_test': (work / 'hasvk_test').read_bytes()}
        text = android_guest.run(work, files, script, kvm=True, seconds=300).replace('\r', '')
    answers = {}
    for name, chip, answer, result in re.findall(r'^=== (\w+) (\w+)\n(.*?)^=== result (\d+)', text, re.M | re.S):
        answers[name, chip] = answer + ('' if result == '0' else f'(ended with {result})\n')
        if args.save:
            args.save.mkdir(parents=True, exist_ok=True)
            (args.save / f'{name}-{chip}.txt').write_text(answers[name, chip])
    if not answers:
        print(text[-3000:])
    for name in drivers:
        for chip, title in CHIPS.items():
            wrong, pictures = problems(answers.get((name, chip), ''))
            for line in wrong[:12]:
                print('   ', line)
            if name == 'driver':
                check(not wrong and pictures > 250, f'{title}: {pictures} pictures as the allocator made them')
            else:
                print(f'     (the other driver, {title}: {pictures} pictures, {len(wrong)} wrong)')
    if args.compare:
        for chip, title in CHIPS.items():
            lines = [line for line in difflib.unified_diff(answers.get(('other', chip), '').splitlines(), answers.get(('driver', chip), '').splitlines(),
                                                           'other', 'driver', n=0, lineterm='') if not line.startswith('@@')]
            print(f'{title}: {max(len(lines) - 2, 0)} different lines')
    check.finish('HASVK_TEST')


if __name__ == '__main__':
    main()
