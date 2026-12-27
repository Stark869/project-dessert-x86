#!/usr/bin/env python3
"""run_hwdetect.py [KERNEL] -- usb/hwdetect.sh with the modules of usb/modules on a virtual computer: the drivers of its hardware get
loaded and the report has its sections. The report is left in kernel/isa_emu_test/last_hwdetect.log."""
import pathlib
import re
import sys
import tempfile

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[2] / 'tools'))
import guest  # noqa: E402

USB = guest.ROOT / 'usb'
check = guest.Checks()

releases = [d.parent for d in (USB / 'modules/lib/modules').glob('*/modules.dep')]
if len(releases) != 1:
    sys.exit(f'usb/modules has the modules of {len(releases)} kernels, expected one')
# the rotation sensor's chain, which no virtual computer has: hub -> trigger -> accelerometer and rotation, found by their aliases
aliases = (releases[0] / 'modules.alias').read_text()
for usage, module in ('200073', 'hid_sensor_accel_3d'), ('20008a', 'hid_sensor_rotation'):
    check(f'alias platform:HID-SENSOR-{usage} {module}' in aliases, f'{module} is found by its alias')
needs = (releases[0] / 'modules.dep').read_text()
accel = re.search(r'^\S*/hid-sensor-accel-3d\.ko:(.*)', needs, re.M)
for module in 'hid-sensor-hub', 'hid-sensor-iio-common', 'hid-sensor-trigger':
    check(accel and f'/{module}.ko' in accel[1], f'{module} comes with it')

SCRIPT = guest.SHELL + '''G=/dessert L=/tmp/log; mkdir -p $L
log() { echo "LOG: $*"; }
. $G/hwdetect.sh
dessert_hwdetect 6
echo "MODULES: $(cut -d" " -f1 /proc/modules | tr "\\n" " ")"
cat $L/hwdetect.txt
echo GUEST_END
poweroff -f
'''
with tempfile.TemporaryDirectory(prefix='hwdetect-') as work:
    # the module tree through a second read-only disk would need drivers first, so it is in the initramfs too
    tree = pathlib.Path(work) / 'tree'
    (tree / 'dessert').mkdir(parents=True)
    (tree / 'dessert/modules').mkdir()
    import shutil
    shutil.copytree(USB / 'modules/lib', tree / 'dessert/modules/lib')
    text = guest.boot(work, sys.argv[1] if len(sys.argv) > 1 else guest.KERNEL,
                      guest.initramfs({'init': SCRIPT, 'dessert/hwdetect.sh': (USB / 'hwdetect.sh').read_bytes()}, folder=tree),
                      ['-device', 'e1000e', '-device', 'intel-hda', '-device', 'hda-duplex', '-device', 'qemu-xhci', '-device', 'usb-kbd'],
                      cmdline='loglevel=4', kvm=pathlib.Path('/dev/kvm').exists(), memory=3072)
(pathlib.Path(__file__).parent / 'last_hwdetect.log').write_text(text)
check('GUEST_END' in text, 'the script came to its end')
loaded = (re.search(r'^MODULES: (.*)', text, re.M) or ['', ''])[1].split()
check('e1000e' in loaded, 'the network driver is loaded')
order = [text.find('LOG: hwdetect: ' + part) for part in ('SoundWire codec modules requested (before coldplug)', 'coldplug pass 1:')]
check(-1 not in order and order == sorted(order), 'the SoundWire chips are asked for before the first round')
for section in 'iio devices', 'HID sensor platform devices', 'i2c devices', 'media devices', 'video devices (cameras)':
    check(f'== {section}' in text, f'the report has "{section}"')
check.finish('HWDETECT_TEST')
