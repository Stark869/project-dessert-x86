#!/usr/bin/env python3
"""run_autorotate_qemu.py [PROGRAM] [KERNEL] -- does dessert-autorotate turn the screen and switch the built-in keyboard as it should?
autorotate_test.c gives it a tablet switch, a PS/2 keyboard (QEMU's) and a fake accelerometer. Half a minute; needs docker."""
import os
import pathlib
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(ROOT / 'tools'))
import guest  # noqa: E402

program = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / 'usb/device/dessert-autorotate'
kernel = pathlib.Path(sys.argv[2]) if len(sys.argv) > 2 else guest.KERNEL
LAPTOP, TABLET = 'screen keyboard 0, built-in keyboard on', 'screen keyboard 1, built-in keyboard off'
WANT = [f'laptop: rotation 0, {LAPTOP}',
        f'laptop upside down: rotation 0, {LAPTOP}',
        f'tablet upside down: rotation 2, {TABLET}',
        f'tablet on one side: rotation 1, {TABLET}',
        f'tablet on the other side, leaning back: rotation 3, {TABLET}',
        f'tablet flat on the table: rotation 3, {TABLET}',
        f'tablet turned for a moment only: rotation 3, {TABLET}',
        f'tablet, sensor silent: rotation 3, {TABLET}',
        f'tablet upright, another unit: rotation 0, {TABLET}',
        f'laptop again: rotation 0, {LAPTOP}',
        f'tablet again: rotation 1, {TABLET}',
        'ended with 0',
        'after the end: rotation 1, screen keyboard 1, built-in keyboard on']

with tempfile.TemporaryDirectory(prefix='autorotate-') as work:
    subprocess.run(['docker', 'run', '--rm', '-u', f'{os.getuid()}:{os.getgid()}', '-v', f'{HERE}:/src:ro', '-v', f'{work}:/w', 'dessert-kbuild',
                    'gcc', '-O2', '-Wall', '-Wno-unused-result', '-static', '/src/autorotate_test.c', '-o', '/w/test'], check=True)
    test = (pathlib.Path(work) / 'test').read_bytes()
    log = guest.boot(work, kernel, guest.initramfs({'init': test, 'system/bin/cmd': test, 'rotate': program.read_bytes()}, busybox=False),
                     kvm=pathlib.Path('/dev/kvm').exists(), seconds=100, until='GUEST_DONE')
print(log[log.find('LOG\n'):] if 'LOG\n' in log else log[-3000:])
check = guest.Checks()
got = [line[6:] for line in log.splitlines() if line.startswith('STATE ')]
check(len(got) == len(WANT), f'{len(got)} of {len(WANT)} states')
for have, want in zip(got, WANT):
    check(have == want, want + ('' if have == want else f'   BUT: {have}'))
check.finish('AUTOROTATE_TEST')
