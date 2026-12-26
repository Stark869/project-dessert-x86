#!/usr/bin/env python3
"""qemu_test.py [KERNEL] -- the temperature service together with Google's own servicemanager and libraries, on Dessert's kernel in QEMU.

Needs thermal/build.sh, docker, and Google's system_a.img and vendor_a.img (tools/fetch_google_parts.py) in lapis/parts or
$DESSERT_LAPIS_PARTS. Three rounds: no sensors, made-up sensors, the guest's own.
"""
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / 'tools'))
import guest  # noqa: E402

PARTS = pathlib.Path(os.environ.get('DESSERT_LAPIS_PARTS', guest.ROOT / 'lapis/parts')).resolve()
PROGRAMS = {'dessert_thermal_hal': guest.ROOT / 'usb/dessert_thermal_hal', 'thermal_test_client': HERE / 'out/thermal_test_client',
            'thermal_test_props': HERE / 'out/thermal_test_props'}

SCRIPT = guest.SHELL + r'''
give_up() { echo "GUEST $1"; poweroff -f; }
A=/android
# Google's images; the disks can come up in any order, so by their serial numbers
for n in $(seq 100); do [ "$(ls -d /sys/block/nvme*n1 2>/dev/null | wc -l)" = 3 ] && break; sleep 0.1; done
mdev -s
disk() { for s in /sys/block/nvme*n1/device/serial; do s_=${s%/device/serial}; [ "$(tr -d ' ' < $s)" = $1 ] && echo /dev/${s_##*/}; done; }
mkdir -p $A
mount -t erofs -o ro $(disk system) $A && mount -t erofs -o ro $(disk vendor) $A/vendor || give_up "cannot mount the images"
mount -t tmpfs tmpfs $A/apex && mkdir $A/apex/com.android.runtime && mount -t erofs -o ro $(disk runtime) $A/apex/com.android.runtime ||
  give_up "cannot mount the runtime APEX"
mkdir -p /dev/binderfs; mount -t binder binder /dev/binderfs || give_up "no binder"
for d in binder hwbinder vndbinder; do ln -sf /dev/binderfs/$d /dev/$d; done
mount -o rbind /dev $A/dev; mount -o rbind /proc $A/proc; mount -o rbind /sys $A/sys
mount -t selinuxfs selinuxfs $A/sys/fs/selinux; mount -t tmpfs tmpfs $A/data; cp /test/* $A/data/
# servicemanager asks SELinux about every service: it has to know the policy, though nothing is blocked here
P=$A/vendor/etc/selinux/precompiled_sepolicy
dd if=$P of=$A/sys/fs/selinux/load bs=$(stat -c %s $P) count=1 2>/dev/null || give_up "the policy does not load"
chroot $A /data/thermal_test_props || give_up "no properties"
chroot $A /system/bin/servicemanager &
sleep 2; kill -0 $! || give_up "servicemanager ended"

ticks() { awk '{ print $14 + $15 }' /proc/$1/stat; }
# round NAME [FOLDER]: start the service, ask it, and see that it rests afterwards
round() {
  DESSERT_THERMAL_TRACE=1 chroot $A /data/dessert_thermal_hal $2 &
  service=$!
  # the answers go to a file: the system's own messages would end up in the middle of them on the console
  if [ "$1" = made-up ]; then       # a listener that stays, while the processor cools down
    STAY=1 chroot $A /data/thermal_test_client > $A/data/answer &
    listener=$!; sleep 3; echo 60000 > $F/thermal_zone2/temp; sleep 11
    kill $listener
  else
    timeout 40 chroot $A /data/thermal_test_client > $A/data/answer
  fi
  echo; echo "ANSWER $1"; cat $A/data/answer; echo "ANSWER end"
  before=$(ticks $service); sleep 3
  echo "resting: $(( $(ticks $service) - before )) ticks"
  kill $service || echo "the service ended by itself"
  wait $service 2>/dev/null
}
zone() { mkdir -p $F/$1; for v in "$@"; do case $v in *=*) echo "${v#*=}" > $F/$1/${v%%=*};; esac; done; }
F=$A/data/empty; mkdir $F
round none /data/empty
F=$A/data/zones
zone thermal_zone0 "type=INT3400 Thermal"
zone thermal_zone1 type=TSKN temp=38050 trip_point_0_type=passive trip_point_0_temp=45050 trip_point_1_type=hot trip_point_1_temp=83050
zone thermal_zone2 type=TCPU temp=112500 trip_point_0_type=critical trip_point_0_temp=125050
zone cooling_device0 type=Processor cur_state=0
zone cooling_device1 type=Fan cur_state=3
round made-up /data/zones
round real
echo "GUEST end"
poweroff -f
'''

ANSWERS = {'none': '''version 3
temperatures: ok
processor: ok
limits: ok
cooling: ok
fans: ok 0
''', 'made-up': '''version 3
temperatures: ok
  TSKN type 3 38.05 level 0
  TCPU type 0 112.50 level 5
processor: ok
  TCPU type 0 112.50 level 5
limits: ok
  TSKN - 45.05 - - - 83.05 - cold 7
  TCPU - 80.00 85.00 90.00 95.00 100.00 125.05 cold 7
cooling: ok
  Processor0 type 2 state 0
  Fan1 type 0 state 3
fans: ok 1
'''}
LISTENING = '''forecast: unsupported
register: ok
again: refused
listening
'''
END = '''unregister: ok
again: refused
end
'''


def main():
    missing = [str(p) for p in (*PROGRAMS.values(), PARTS / 'system_a.img', PARTS / 'vendor_a.img') if not p.exists()]
    if missing:
        sys.exit('missing: ' + ', '.join(missing))
    check = guest.Checks()
    with tempfile.TemporaryDirectory(prefix='thermal-', dir=HERE / 'out') as work:
        work = pathlib.Path(work)
        with open(work / 'runtime.apex', 'wb') as apex:
            subprocess.run(['docker', 'run', '--rm', '-v', f'{PARTS}:/p:ro', 'dessert-erofs', 'dump.erofs', '--cat',
                            '--path=/system/apex/com.android.runtime.apex', '/p/system_a.img'], stdout=apex, stderr=subprocess.DEVNULL, check=True)
        with zipfile.ZipFile(work / 'runtime.apex') as apex:
            apex.extract('apex_payload.img', work)
        disks = []
        for name, source in ('system', PARTS / 'system_a.img'), ('vendor', PARTS / 'vendor_a.img'), ('runtime', work / 'apex_payload.img'):
            image = work / f'{name}.img'
            try:
                os.link(source, image)          # QEMU only sees the work folder
            except OSError:
                shutil.copy(source, image)
            disks += ['-drive', f'if=none,id={name},file={image},format=raw,readonly=on', '-device', f'nvme,drive={name},serial={name}']
        files = {'init': SCRIPT} | {f'test/{name}': path.read_bytes() for name, path in PROGRAMS.items()}
        text = guest.boot(work, sys.argv[1] if len(sys.argv) > 1 else guest.KERNEL, guest.initramfs(files), disks,
                          cmdline='loglevel=1 dessert_permissive', kvm=os.path.exists('/dev/kvm'), memory=2048, until='GUEST ')
    (HERE / 'out/console.txt').write_text(text)
    answers = dict(re.findall(r'^ANSWER (?!end)(\S+)\n(.*?)^ANSWER end$', text, re.M | re.S))
    check('GUEST end' in text, 'the guest came to its end ' + ''.join(re.findall(r'^GUEST (?!end)(.*)', text, re.M)))
    for name in 'none', 'made-up', 'real':
        answer = answers.get(name, '')
        if name == 'none':
            good = answer == ANSWERS[name] + LISTENING + END
        elif name == 'real':
            good = answer.startswith('version 3\n') and answer.endswith(LISTENING + END) and 'FAILED' not in answer
        else:
            told = ''.join(line for line in answer.splitlines(True) if line.startswith('told'))
            good = ''.join(line for line in answer.splitlines(True) if not line.startswith('told')) == ANSWERS[name] + LISTENING
            # it asked for the processor only: hot at the first look, and later cooled down
            check(told == 'told TCPU level 5\ntold TCPU level 0\n', 'the listener is told both changes and nothing else')
        check(good, f'{name}: every answer is as expected')
    rest = [int(n) for n in re.findall(r'^resting: (\d+) ticks', text, re.M)]
    check(len(rest) == 3 and max(rest) <= 2, f'the service rests when nobody asks ({rest} ticks in 3 seconds)')
    if check.failed:
        print(text[-5000:])
    check.finish('THERMAL_QEMU_TEST')


if __name__ == '__main__':
    main()
