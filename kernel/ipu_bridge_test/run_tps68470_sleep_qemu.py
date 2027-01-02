#!/usr/bin/env python3
"""run_tps68470_sleep_qemu.py KERNEL MODULES_DIR CAMTEST_KO IPU3_WEBCAM BUSYBOX [-v]

kernel/tps68470_sleep.py in QEMU with the shipped modules: the HP Elite x2 1012 G2 of run_hp1012_rear_qemu.py, whose camera power chip loses its
registers in a real S3. Both cameras must be found before and after two sleeps, the chip must be off at the end, and a chip that lost nothing
must not be written at all. Prints TPS68470_SLEEP_TEST_PASS."""
import pathlib
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import run_hp1012_rear_qemu as rig  # noqa: E402

LOST = re.compile(r'(\d+) registers were lost in sleep and are back')


def init(mods, forget):
    s = rig.init(mods, 0, 0).decode().replace('camtest.ko silent=0', f'camtest.ko silent=0 forget={forget}')
    sleep = ''.join(f'''
echo deep > /sys/power/mem_sleep; echo "@@ sleep {n}" > /dev/kmsg
echo 0 > /sys/class/rtc/rtc0/wakealarm; echo +3 > /sys/class/rtc/rtc0/wakealarm; echo mem > /sys/power/state; echo "SLEPT $($b cat /sys/power/suspend_stats/success)"
echo "@@ awake {n}" > /dev/kmsg
/ipu3-webcam --probe | $b sed "s/^/AFTER{n} /"''' for n in (1, 2))
    end = '$b dmesg | $b grep -E'
    return s.replace(end, sleep.strip() + '\n$b sleep 3; echo "END $($b cat /sys/module/camtest/parameters/state)"\n' + end, 1).replace(
        "'camtest|", "'@@|camtest|").encode()


def boot(forget, kernel, moddir, extra, tmp):
    mods = rig.load_order(moddir, rig.PMIC_MODS + rig.SENSOR_MODS + ['ipu3-cio2'])
    files = [(d, 0o40755, b'') for d in ('dev', 'proc', 'sys', 'bin', 'mods')] + [('dev/console', 0o20600, b''), ('init', 0o100755, init(mods, forget))]
    files += extra + [(f'mods/{pathlib.Path(m).stem}.ko', 0o100644, (moddir / m).read_bytes()) for m in mods]
    pathlib.Path(tmp, f'rd{forget}').write_bytes(rig.cpio(files))
    pathlib.Path(tmp, f'ssdt{forget}').write_bytes(rig.ssdt(0x30, 0))
    r = subprocess.run(['qemu-system-x86_64', '-machine', 'pc,accel=kvm', '-cpu', 'max', '-global', 'PIIX4_PM.disable_s3=0', '-m', '1024', '-smp', '2', '-nographic', '-no-reboot',
                        '-nic', 'none', '-device', 'edu', '-kernel', kernel, '-initrd', f'{tmp}/rd{forget}', '-acpitable', f'file={tmp}/ssdt{forget}',
                        '-smbios', f'type=1,manufacturer={rig.HP[0]},product={rig.HP[1]}', '-append',
                        'console=ttyS0 8250.nr_uarts=1 panic=-1 loglevel=3 no_console_suspend rdinit=/init'],
                       capture_output=True, text=True, errors='replace', timeout=100)
    return r.stdout + r.stderr


def check(forget, log):
    bad = []
    for tag in ('CAM', 'AFTER1', 'AFTER2'):
        cams = sorted(re.findall(rf'^{tag} (ov\w+)', log, re.M))
        if cams != rig.BOTH:
            bad.append(f'{tag}: cameras {cams}')
    if re.findall(r'^SLEPT (\d+)', log, re.M) != ['1', '2']:
        bad.append('did not sleep twice')
    if len(re.findall('pmic lost its registers', log)) != 2 * forget:
        bad.append('the chip kept its registers' if forget else 'the chip lost its registers')
    if (len(LOST.findall(log)) == 2) != bool(forget) or (not forget and LOST.search(log)):
        bad.append(f'brought back {LOST.findall(log)}')
    # the sensor's driver switches it on and off around sleep; the voltages and dividers are only written by the code under test
    if not forget and re.search(r'@@ sleep 1.*camtest: pmic (3c|3f|4[012]|0[6-9a-c]|10)=', log, re.S):
        bad.append('a chip that lost nothing was written')
    woken = re.findall(r'camtest: pmic lost its registers(.*?)(?=pmic lost|TEST_END)', log, re.S) if forget else []
    if any('rear sensor has all it needs' not in w for w in woken):
        bad.append('the rear sensor got no proper power after sleep')
    end = re.search(r'^END (.*)', log, re.M)
    if not end or 'powered=0 ana=0 core=0 sio=0 vcm=0 aux=0/0 gpdo=00' not in end[1]:
        bad.append(f'the chip is not off at the end: {end and end[1]}')
    if 'TEST_END' not in log or re.search(r'BUG:|Oops|WARNING: CPU|Call Trace', log):
        bad.append('kernel trouble or no end')
    return bad


def main():
    kernel, moddir, camtest, webcam, busybox = sys.argv[1:6]
    moddir = pathlib.Path(moddir)
    extra = [(n, 0o100755, pathlib.Path(p).read_bytes()) for n, p in (('camtest.ko', camtest), ('ipu3-webcam', webcam), ('bin/busybox', busybox))]
    fails = 0
    with tempfile.TemporaryDirectory() as tmp, ThreadPoolExecutor(2) as ex:
        logs = list(ex.map(lambda f: boot(f, kernel, moddir, extra, tmp), (1, 0)))
    for forget, log in zip((1, 0), logs):
        bad = check(forget, log)
        print(('FAIL ' if bad else 'ok   ') + ('registers lost in sleep' if forget else 'registers kept in sleep') + (': ' + '; '.join(bad) if bad else ''))
        fails += bool(bad)
        if bad or '-v' in sys.argv:
            print('\n'.join(x for x in log.splitlines() if re.match(r'(RC|BOUND|STATE|CAM|AFTER|SLEPT|END|LOG|TEST)', x)) or log[-3000:])
    print('TPS68470_SLEEP_TEST_' + ('FAIL' if fails else 'PASS'))
    return fails


if __name__ == '__main__':
    sys.exit(main())
