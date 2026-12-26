#!/usr/bin/env python3
"""run_ashmem_qemu.py [KERNEL] -- does the kernel answer ashmem's calls on a memfd (kernel/memfd-ashmem-shim.c)? Without that no Android app
can share a bitmap. ashmem_test.c asks everything as a 64-bit and as a 32-bit program. A few seconds; needs docker."""
import os
import pathlib
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1] / 'tools'))
import guest  # noqa: E402

EFAULT, EINVAL, ENOTTY, EPERM = -14, -22, -25, -1
READ_EXEC, ALL = 5, 7
WANT = f'''size: 12288
name: 0, 6 characters, right, nothing behind it
empty name: 0, 0 characters, right, nothing behind it
name with memfd: in it: 0, 7 characters, right, nothing behind it
longest name: 0, 249 characters, right, nothing behind it
name to a bad address: {EFAULT}
id: 0
id is the inode: yes
id to a bad address: {EFAULT}
access: {ALL}
keep all access: 0
access after that: {ALL}
forbid writing: 0
access after that: {READ_EXEC}
forbid it again: 0
allow it again: {EINVAL}
the old mapping can be written, a new one is refused
access of one that cannot be sealed: {ALL}
forbid writing there: {EPERM}
pin: 0
unpin: 0
is it pinned: 1
set the name: {EINVAL}
set the size: {EINVAL}
purge as root: 0
purge as an app: {EPERM}
no such call: {ENOTTY}
right number, wrong width: {ENOTTY}
size of a file that is no memfd: {ENOTTY}'''.splitlines()

with tempfile.TemporaryDirectory(prefix='ashmem-') as work:
    subprocess.run(['docker', 'run', '--rm', '-u', f'{os.getuid()}:{os.getgid()}', '-v', f'{HERE}:/src:ro', '-v', f'{work}:/w', 'dessert-kbuild',
                    'gcc', '-O2', '-Wall', '-Wno-unused-result', '-static', '-no-pie', '/src/ashmem_test.c', '-o', '/w/test'], check=True)
    log = guest.boot(work, pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else guest.KERNEL, guest.initramfs({'init': (pathlib.Path(work) / 'test').read_bytes()}, busybox=False),
                     kvm=pathlib.Path('/dev/kvm').exists(), seconds=100, until='GUEST_DONE')
check = guest.Checks()
for way in '64', '32':
    got = [line[3:] for line in log.splitlines() if line.startswith(way + ' ')]
    check(len(got) == len(WANT), f'{way}-bit: {len(got)} of {len(WANT)} answers')
    for have, want in zip(got, WANT):
        check(have == want, f'{way}-bit: {want}' + ('' if have == want else f'   BUT: {have}'))
check(not any(bad in log for bad in ('BUG:', 'Oops', 'WARNING: CPU')), 'no kernel warning')
check.finish('ASHMEM_TEST')
