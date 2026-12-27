#!/usr/bin/env python3
"""run_a11y_qemu.py [KERNEL] -- the boot menu's screen reader (usb/a11y): with a virtual sound card that records, the menu is spoken; with
A11Y=0 in dessert.cfg nothing is. Both computers run at the same time; about a minute and a half.
DESSERT_TEST_INIT=usb/stage0_init.sh uses this first stage instead of the one inside the kernel."""
import array
import concurrent.futures
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[2] / 'tools'))
import guest  # noqa: E402

KERNEL = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else guest.KERNEL)
LOUD = 500          # of 32767
SECONDS = 80
INIT = os.environ.get('DESSERT_TEST_INIT')


def fat(work, script):
    """mtools in a small container; the stick is /w/stick"""
    return subprocess.run(['docker', 'run', '--rm', '-i', '-v', f'{work}:/w', 'alpine', 'sh', '-ec',
                           'apk add -q dosfstools mtools > /dev/null 2>&1; cd /w; ' + script], capture_output=True, check=True).stdout


def listen(work, config):
    """Start a stick with this dessert.cfg; -> (its kernel log, number of loud samples)"""
    work = pathlib.Path(work)
    shutil.copytree(guest.ROOT / 'usb/a11y', work / 'dessert/a11y')
    (work / 'dessert/dessert.cfg').write_text(config)
    fat(work, 'truncate -s 96M stick; mkfs.fat -F 32 -n DESSERT stick > /dev/null; mcopy -s -i stick dessert ::/; chmod 666 stick')
    guest.boot(work, KERNEL, initrd=guest.initramfs({'init': pathlib.Path(INIT).read_bytes()}, busybox=False) if INIT else None, options=['-audiodev', f'wav,id=sound,path={work}/sound.wav', '-device', 'intel-hda',
                                      '-device', 'hda-duplex,audiodev=sound', '-device', 'qemu-xhci',
                                      '-drive', f'if=none,id=stick,file={work}/stick,format=raw', '-device', 'usb-storage,drive=stick'],
               cmdline='speakup.synth=soft', kvm=pathlib.Path('/dev/kvm').exists(), memory=1536, seconds=SECONDS)
    log = fat(work, 'mtype -i stick ::dessert/logs/boot-1/kmsg.log').decode('utf-8', 'replace')
    raw = ((work / 'sound.wav').read_bytes()[44:] if (work / 'sound.wav').exists() else b'')
    samples = array.array('h', raw[:len(raw) & ~1])
    return log, sum(abs(s) > LOUD for s in samples)


check = guest.Checks()
with tempfile.TemporaryDirectory(prefix='a11y-on-') as on, tempfile.TemporaryDirectory(prefix='a11y-off-') as off:
    with concurrent.futures.ThreadPoolExecutor() as pool:
        spoken, silent = pool.submit(listen, on, 'MODE=ask\n'), pool.submit(listen, off, 'MODE=ask\nA11Y=0\n')
        (log, loud), (log_off, loud_off) = spoken.result(), silent.result()
check('a11y: espeakup running' in log, 'the reader runs')
check(loud > 2000, f'the menu is spoken ({loud} loud samples)')
check('dessert' in log_off.lower() and 'a11y: starting the screen reader' not in log_off, 'A11Y=0: the reader is not started')
check(loud_off < 200, f'A11Y=0: silence ({loud_off} loud samples)')
if check.failed:
    print(*(line for line in log.splitlines() if 'a11y' in line or 'speakup' in line.lower()), sep='\n')
check.finish('ISA_EMU_A11Y')
