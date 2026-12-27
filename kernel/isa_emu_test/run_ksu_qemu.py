#!/usr/bin/env python3
"""run_ksu_qemu.py [KERNEL] -- KernelSU inside the kernel starts, with a version its manager app accepts."""
import pathlib
import re
import sys
import tempfile

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[2] / 'tools'))
import guest  # noqa: E402

OLDEST = 32513      # what the manager app asks for (KernelSU 3.3)

with tempfile.TemporaryDirectory(prefix='ksu-') as work:
    text = guest.boot(work, sys.argv[1] if len(sys.argv) > 1 else guest.KERNEL,
                      guest.initramfs({'init': guest.SHELL + 'dmesg | grep -iE "ksu|kernelsu|X86_FEATURE"; echo GUEST_END; poweroff -f\n'}),
                      cmdline='loglevel=1')
check = guest.Checks()
check('GUEST_END' in text, 'the kernel started and reached the test')
version = re.search(r'welcome to KernelSU version (\d+)', text)
check(version and int(version[1]) >= OLDEST, f'version {version[1] if version else "not printed"}, at least {OLDEST}')
# since 6.9 system calls are a chain of ifs, not a table: KernelSU has to put its own dispatcher in, or it gives up
check('dispatcher installed at slot' in text, 'its system call dispatcher is in')
check('registered syscall hook' in text, 'its hooks are registered')
check('X86_FEATURE_INDIRECT_SAFE is not enabled' not in text, 'it did not give up')
if check.failed:
    print(text[-3000:])
check.finish('KSU_QEMU_TEST')
