#!/usr/bin/env python3
"""run_isa_qemu.py [KERNEL] [CPU] -- boot KERNEL with the instruction emulator's own test program (guest_test.c) as /init.

The virtual processor (Skylake-Client unless given; Haswell also lacks ADX, RDSEED and CLFLUSHOPT) does not have the instructions, so
a kernel without the emulator ends in SIGILL. QEMU computes the processor itself, never KVM: the real one could run them.
"""
import pathlib
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1] / 'tools'))
import guest  # noqa: E402

kernel = sys.argv[1] if len(sys.argv) > 1 else guest.KERNEL
cpu = sys.argv[2] if len(sys.argv) > 2 else 'Skylake-Client'
program = HERE / 't'
if not program.exists():
    sys.exit(f'{program} is missing: kernel/isa_emu_test/build_test.sh')
with tempfile.TemporaryDirectory(prefix='isa-') as work:
    text = guest.boot(work, kernel, guest.initramfs({'init': program.read_bytes()}, busybox=False), cmdline='loglevel=4', cpu=cpu)
(HERE / f'last_isa.{cpu}.log').write_text(text)
results = [line for line in text.splitlines() if line.startswith(('PASS ', 'FAIL '))]
print(*results, sep='\n')
failed = sum(line.startswith('FAIL') for line in results)
print(f'{len(results) - failed} PASS, {failed} FAIL (-cpu {cpu})')
# the program prints its own verdict last, so a crash on the way is noticed
good = 'ISA_EMU_TEST_PASS' in text and results and not failed
print('ISA_EMU_TEST_PASS' if good else 'ISA_EMU_TEST_FAIL')
sys.exit(not good)
