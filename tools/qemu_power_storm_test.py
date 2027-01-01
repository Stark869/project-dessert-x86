#!/usr/bin/env python3
"""A battery that announces a change all the time (kernel/stable/0074): how many of them reach Android. About a minute, in a small virtual
computer, with the kernel's own pretend battery (test_power).

  DESSERT_KERNEL_VOLUME=... tools/qemu_power_storm_test.py KERNEL

KERNEL: the bzImage that was built in the volume.
"""
import os
import pathlib
import re
import subprocess
import sys
import tempfile

import guest

with tempfile.TemporaryDirectory(prefix='storm-') as work:
    subprocess.run(['docker', 'run', '--rm', '--network', 'none', '-v', os.environ.get('DESSERT_KERNEL_VOLUME', 'dessert-ksrc') + ':/build:ro',
                    '-v', f'{work}:/dest', 'dessert-kbuild', 'sh', '-ec', f'''
      C=$(ls -d /build/inputs/clang-r* | tail -n 1); export PATH=$C/bin:$PATH LD_LIBRARY_PATH=$C/lib
      mkdir /tmp/m; cp /build/src/drivers/power/supply/test_power.c /tmp/m/; echo "obj-m += test_power.o" > /tmp/m/Kbuild
      make -s -C /build/src O=/build/out ARCH=x86_64 LLVM=$C/bin/ CC=$(ls $C/bin/clang-[0-9]* | head -n 1) M=/tmp/m modules
      cp /tmp/m/test_power.ko /dest/; chown {os.getuid()}:{os.getgid()} /dest/test_power.ko'''], check=True)
    files = {'test_power.ko': (pathlib.Path(work) / 'test_power.ko').read_bytes()}
    files['init'] = guest.SHELL + '''
P=/sys/module/test_power/parameters
seq() { cat /sys/kernel/uevent_seqnum; }
insmod /test_power.ko; sleep 22                     # the changes of the start are over, and all ten are there again
a=$(seq); echo off > $P/ac_online; sleep 0.3; echo "RESULT one $(($(seq) - a))"
a=$(seq); echo on > $P/ac_online; sleep 0.3; echo "RESULT two $(($(seq) - a))"
a=$(seq); i=0
while [ $i -lt 100 ]; do echo $((i % 90 + 1)) > $P/battery_capacity; i=$((i + 1)); sleep 0.1; done
echo "RESULT storm $(($(seq) - a))"
a=$(seq); sleep 2.5; echo "RESULT last $(($(seq) - a))"
a=$(seq); sleep 5; echo "RESULT quiet $(($(seq) - a))"
i=0; while [ $i -lt 30 ]; do echo 50 > $P/battery_capacity; i=$((i + 1)); done
rmmod test_power && echo "RESULT removed 1"
sleep 3; echo "RESULT end 1"; poweroff -f
'''
    text = guest.boot(work, sys.argv[1], guest.initramfs(files), cmdline='loglevel=4 panic_on_oops=1', kvm=os.access('/dev/kvm', os.W_OK), memory=512, seconds=90)

log = guest.ROOT / 'build/qemu_power_storm_test.log'
log.parent.mkdir(exist_ok=True); log.write_text(text)
got = {name: int(n) for name, n in re.findall(r'RESULT (\w+) (-?\d+)', text)}
print(got)
check = guest.Checks()
check(got.get('end') == 1 and not re.search(r'Oops|BUG:|WARNING:|Call Trace', text), 'the test ran to its end and nothing crashed')
check(got.get('one', 0) >= 1 and got.get('two', 0) >= 1, 'plugging in and out is announced at once')
check(10 <= got.get('storm', 0) <= 20, 'of 100 changes in ten seconds, at most 20 are announced')
check(got.get('last') == 1, 'the last one always is')
check(got.get('quiet') == 0, 'and then it is quiet')
check(got.get('removed') == 1, 'the battery can go in the middle of a storm')
print('log:', log)
check.finish('QEMU_POWER_STORM_TEST')
