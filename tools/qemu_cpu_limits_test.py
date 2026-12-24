#!/usr/bin/env python3
"""qemu_cpu_limits_test.py: the CPU limits' service (CPU_MAX_, CPU_TURBO_, CPU_EPP_) follows the charger, with the whole system in QEMU.

    tools/qemu_cpu_limits_test.py --usb TREE [--image IMG]

TREE is a complete dessert/ folder (as for qemu_boot_test.py; the root shell is qemu_encryption_test.py's). A virtual machine has no CPU speed
control, so this checks everything but the values: tools/test_cpu_limits.sh does those. The kernel's own test_power driver, built here for the
test only, plays a battery and a charger; plugging it in and out sends real kernel events. Prints QEMU_CPU_LIMITS_TEST_PASS.
"""
import argparse, os, shutil, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import qemu_boot_test as q
import qemu_encryption_test as e

BUILD = r'''
  C=$(ls -d /build/inputs/clang-r* | tail -n 1); export PATH=$C/bin:$PATH LD_LIBRARY_PATH=$C/lib
  W=$(mktemp -d); cp /build/src/drivers/power/supply/test_power.c $W/; echo "obj-m += test_power.o" > $W/Kbuild
  make -C /build/src O=/build/out ARCH=x86_64 LLVM=$C/bin/ CC=$(ls $C/bin/clang-[0-9]* | head -n 1) M=$W modules >&2
  cat $W/test_power.ko
'''


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--usb', required=True)
    ap.add_argument('--image')
    ap.add_argument('--timeout', type=int, default=300)
    a = ap.parse_args()
    q.W, q.NAME = os.path.join(q.ROOT, 'build', 'qemu-cpu'), 'dessert-qemu-cpu'
    os.makedirs(q.W, exist_ok=True)
    ko = subprocess.run(['docker', 'run', '--rm', '--network', 'none', '-v', os.environ.get('DESSERT_KERNEL_VOLUME', 'dessert-ksrc') + ':/build', 'dessert-kbuild', 'sh', '-ec', BUILD],
                        check=True, stdout=subprocess.PIPE).stdout
    open(os.path.join(q.W, 'test_power.ko'), 'wb').write(ko)
    img = a.image or e.build(a.usb, True, 'CPU_MAX_BATTERY=50 CPU_TURBO_BATTERY=off CPU_EPP_BATTERY=power')
    disk = os.path.join(q.W, 'run.img')
    q.run(['cp', '--sparse=always', img, disk])
    # straight into the image: the image builder copies only the files it knows
    q.run(['docker', 'run', '--rm', '--network', 'none', '-e', 'MTOOLS_SKIP_CHECK=1', '-v', q.W + ':/q', 'dessert-mtools', 'mcopy', '-o', '-i',
           '/q/run.img@@%d' % q.gpt(disk)['DESSERTSYS'], '/q/test_power.ko', '::/dessert/'])
    shutil.copy(os.path.join(a.usb, 'out', 'BOOTX64.EFI'), os.path.join(q.W, 'BOOTX64.EFI'))

    g = e.Guest(disk, 1, a.timeout)
    q.check('Android starts', g.up)
    q.check('the service runs', g.wait('getprop init.svc.dessert_cpu_limits', 'running', 60), g.sh('getprop | grep cpu_limits'))
    line = 'dmesg | grep -a dessert-cpu-limits: | tail -n 1'
    count = lambda: g.sh('dmesg | grep -ac dessert-cpu-limits:')
    out = g.sh(line)
    q.check('no battery in this machine: the set for the charger', 'dessert-cpu-limits: ac: wanted max auto, turbo auto, EPP auto; now no cpufreq' in out, out)
    out = g.sh('insmod /postinstall/dessert/test_power.ko ac_online=on usb_online=off battery_status=discharging 2>&1; ls /sys/class/power_supply')
    q.check('a battery and a charger appear', 'test_battery' in out and 'test_ac' in out, out)
    ac = '/sys/module/test_power/parameters/ac_online'
    for n, (to, want) in enumerate((('off', 'battery: wanted max 50, turbo off, EPP power'), ('on', 'ac: wanted max auto, turbo auto, EPP auto'), ('off', 'battery: wanted max 50'))):
        g.sh('echo %s > %s' % (to, ac))
        q.check('charger %s: noticed within 5 s' % ('in' if to == 'on' else 'out'), g.wait(line, want, 5), g.sh(line))
    before = count()
    g.sh('for i in 90 80 70 60; do echo $i > /sys/module/test_power/parameters/battery_capacity; done; sleep 2')
    q.check('the battery level changing does nothing', count() == before, before + ' -> ' + count())
    dom = g.sh('ps -AZ 2>/dev/null | grep "[u]event"; cat /proc/$(/system/bin/pidof busybox | cut -d" " -f1)/attr/current')
    print('  service: ' + dom, flush=True)
    q.check('still the same service (it did not stop and start again)', g.sh('getprop init.svc.dessert_cpu_limits') == 'running')
    q.check('shuts down by itself', g.off())
    print('QEMU_CPU_LIMITS_TEST_%s' % ('FAIL' if q.FAIL else 'PASS'))
    return 1 if q.FAIL else 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    finally:
        subprocess.run(['docker', 'rm', '-f', q.NAME], capture_output=True)   # never leave the emulator running
