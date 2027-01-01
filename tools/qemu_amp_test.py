#!/usr/bin/env python3
"""The driver of the TAS2783A speaker amplifiers (kernel/stable/0024) with the real tuning files of the OmniBook Ultra 14, on a simulated
SoundWire bus (tools/sdw_sim) in a small virtual computer. About a minute. It cannot say anything about the sound.

  DESSERT_KERNEL_VOLUME=... tools/qemu_amp_test.py KERNEL FIRMWARE_FOLDER [MODULES_IN_VOLUME]

KERNEL: the bzImage the volume's modules belong to; FIRMWARE_FOLDER: usb/firmware; MODULES_IN_VOLUME: folder under /build, modroot_all if not given.
"""
import os
import pathlib
import re
import struct
import subprocess
import sys
import tempfile
import zlib

import guest

ROOT = guest.ROOT
NAMES = ['regmap-sdw-mbq', 'soundwire-bus', 'snd-soc-sdw-utils', 'snd-soc-tas2783-sdw']
kernel, firmware = sys.argv[1], pathlib.Path(sys.argv[2]) / 'ti/audio/tas2783'
folder = sys.argv[3] if len(sys.argv) > 3 else 'modroot_all'

with tempfile.TemporaryDirectory(prefix='amp-') as work:
    subprocess.run(['docker', 'run', '--rm', '--network', 'none', '-v', os.environ.get('DESSERT_KERNEL_VOLUME', 'dessert-ksrc') + ':/build:ro',
                    '-v', f'{ROOT}/tools/sdw_sim:/sim:ro', '-v', f'{work}:/dest', 'dessert-kbuild', 'sh', '-ec', f'''
      C=$(ls -d /build/inputs/clang-r* | tail -n 1); export PATH=$C/bin:$PATH LD_LIBRARY_PATH=$C/lib
      mkdir /tmp/sim; cp /sim/sdwsim.c /build/src/drivers/soundwire/bus.h /tmp/sim/; echo "obj-m += sdwsim.o" > /tmp/sim/Kbuild
      make -s -C /build/src O=/build/out ARCH=x86_64 LLVM=$C/bin/ CC=$(ls $C/bin/clang-[0-9]* | head -n 1) M=/tmp/sim modules
      cp /tmp/sim/sdwsim.ko /dest/
      for m in {" ".join(NAMES)}; do cp $(find /build/{folder}/lib -name $m.ko) /dest/; done
      chmod 644 /dest/*.ko; chown {os.getuid()}:{os.getgid()} /dest/*.ko'''], check=True)
    files = {f'{p.name}': p.read_bytes() for p in pathlib.Path(work).glob('*.ko')}
    for name in ('8EB4-1-0xA.bin', '8EB4-1-0xD.bin'):
        files['lib/firmware/ti/audio/tas2783/' + name] = (firmware / name).read_bytes()
    # broken files, for the end: the amplifier's own name decides, so they replace the good ones
    good = files['lib/firmware/ti/audio/tas2783/8EB4-1-0xA.bin']
    bad = bytearray(good); struct.pack_into('<I', bad, 84 + 12, 0x7fffffff)
    files |= {'bad/8EB4-1-0xA.bin': bytes(bad), 'bad/8EB4-1-0xD.bin': good[:40]}
    # what has to be in the two big parts then: the file's bytes, with the first settings (0x800418 and up) written over them
    first = {'a': dict.fromkeys([*range(0x800418, 0x80041c), *range(0x800429, 0x80042c)], 0) | {0x800428: 0x40}, 'd': {0x800419: 0x5a}}
    big, want = [], {}
    for amp in 'ad':
        data, at = files[f'lib/firmware/ti/audio/tas2783/8EB4-1-0x{amp.upper()}.bin'], 84
        while at < len(data) - 20:
            length, address = struct.unpack_from('<II', data, at + 12)
            part = bytearray(data[at + 20:at + 20 + length]); at += 20 + length
            if length < 1000:
                continue
            for where, value in first[amp].items():
                if address <= where < address + length:
                    part[where - address] = value
            if amp == 'a':
                big.append((address, length))
            want[amp, address] = f'{amp}: {address:x}+{length} crc {zlib.crc32(part):08x}'
    crcs = '; '.join(f'say "crc {a:x} {n}"' for a, n in big)
    files['init'] = guest.SHELL + f'''
say() {{ echo "$1" > /sys/module/sdwsim/parameters/do; }}
step() {{ echo "STEP $1" > /dev/kmsg; }}
insmod /soundwire-bus.ko; insmod /regmap-sdw-mbq.ko; insmod /sdwsim.ko; insmod /snd-soc-tas2783-sdw.ko; insmod /snd-soc-sdw-utils.ko
step first; say attach; {crcs}; say "crc 800419 1"; say "crc 800034 1"; say "crc 41040840 1"
step again; say "cycle 1"; {crcs}
step power; say power; {crcs}
step broken; mv /lib/firmware/ti/audio/tas2783 /good; mv /bad /lib/firmware/ti/audio/tas2783; say power
step mended; mv /lib/firmware/ti/audio/tas2783 /bad; mv /good /lib/firmware/ti/audio/tas2783; say power; {crcs}
step nacks; say "nack 20000"; say power; {crcs}; say "nack 0"
step absent; say "dead d"; say open; say open; say open
step back; say "dead 0"; say open; {crcs}
step refused; say "fail 1"; say "cycle 25"
step end; sleep 1; poweroff -f
'''
    text = guest.boot(work, kernel, guest.initramfs(files), cmdline='loglevel=7 ignore_loglevel panic_on_oops=1', kvm=os.access('/dev/kvm', os.W_OK), memory=512, seconds=120)

log = ROOT / 'build/qemu_amp_test.log'
log.parent.mkdir(exist_ok=True); log.write_text(text)
step = {m[1]: m[2] for m in re.finditer(r'STEP (\w+)\n(.*?)(?=\[[^\n]*STEP |\Z)', text, re.S)}
check = guest.Checks()


def resets(name):
    return [int(x) for x in re.findall(r': number \d+, (\d+) resets', step.get(name, ''))[-2:]]


def ram(name):
    return [int(x) for x in re.findall(r'(\d+) bytes to program memory', step.get(name, ''))[-2:]]


check(not re.search(r'Oops|BUG:|Call Trace|Unknown symbol|disagrees|version magic', text), 'the modules load and nothing crashes')
check(len(step) == 10, 'the test ran to its end')
for name in ('first', 'again', 'power', 'mended', 'nacks', 'back'):
    for address, length in big:
        check(all(want[amp, address] in step.get(name, '') for amp in 'ad'), f'{name}: both amplifiers have their {length} bytes for {address:#x}')
    check(not re.search('init writes failed|corrupt|mismatch', step.get(name, '')), f'{name}: no error')
first = step.get('first', '')
check('d: 800419+1' in first and re.search(r'd: 800419\+1 .* last 5a', first) and re.search(r'd: 800034\+1 .* last 06', first), "amplifier d has the settings of the PC's table")
check(re.search(r'a: 800419\+1 .* last 00', first), "amplifier a has the driver's")
check(ram('again') == ram('first') and ram('power') == [2 * x for x in ram('first')], 'the big part is written again only after the power was gone')
starts = re.findall(r': (a|d): open (quick|slow), result ([-\d ]+)', step.get('absent', ''))
check(len(starts) == 6 and all(result == '0 0 0' for _, _, result in starts), 'without one amplifier the sound still starts')
check([t for _, t, _ in starts].count('slow') <= 1 and [t for _, t, _ in starts[-2:]] == ['quick'] * 2, 'and it waits for that one only once')
check(len(re.findall('open quick, result 0 0 0', step.get('back', ''))) == 2, 'an amplifier that comes back is taken back')
check([b - a for a, b in zip(resets('back'), resets('refused'))] == [10, 10], 'an amplifier that never starts is left alone after ten times')
check('giving up' in step.get('refused', ''), 'and the log says so')
check('corrupt firmware file' in step.get('broken', '') and 'size is too small' in step.get('broken', ''), 'broken files are refused')
print('log:', log)
check.finish('QEMU_AMP_TEST')
