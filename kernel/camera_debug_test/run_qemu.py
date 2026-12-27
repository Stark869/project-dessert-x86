#!/usr/bin/env python3
"""run_qemu.py KERNEL V4L2LOOPBACK.KO BUSYBOX -- usb/camera_debug.sh and camera-v4l2-probe on the real kernel (docker image dessert-qemu)."""
import os, pathlib, re, subprocess, sys, tempfile
here = pathlib.Path(__file__).resolve().parent; root = here.parents[1]

def cpio(files):   # (kernel/test_kernel_qemu.py's, which cannot be imported without gbrunch's tools)
    out = bytearray()
    for ino, (name, data, mode, major, minor) in enumerate(files + [('TRAILER!!!', b'', 0, 0, 0)], 1):
        raw = name.encode() + b'\0'
        fields = [ino, mode, 0, 0, 1, 0, len(data), 0, 0, major, minor, len(raw), 0]
        out += b'070701' + b''.join(b'%08x' % n for n in fields) + raw
        out += bytes(-len(out) % 4) + data
        out += bytes(-len(out) % 4)
    return bytes(out)

kernel, ko, bb = (pathlib.Path(a).resolve() for a in sys.argv[1:4])
with tempfile.TemporaryDirectory() as tmp:
    tmp = pathlib.Path(tmp)
    user = ['docker', 'run', '--rm', '-u', f'{os.getuid()}:{os.getgid()}']
    subprocess.run(user + ['-v', f'{here}:/s:ro', '-v', f'{tmp}:/o', 'dessert-kbuild', 'gcc', '-O2', '-Wall', '-static', '/s/producer.c', '-o', '/o/producer'], check=True)
    d = lambda n: (n, b'', 0o40755, 0, 0); f = lambda n, p: (n, pathlib.Path(p).read_bytes(), 0o100755, 0, 0)
    (tmp / 'rd').write_bytes(cpio([d('dev'), ('dev/console', b'', 0o20600, 5, 1), d('g'), d('g/installer'), d('g/installer/bin'), f('busybox', bb),
        f('init', here / 'init.sh'), f('producer', tmp / 'producer'), f('v4l2loopback.ko', ko), f('g/camera_debug.sh', root / 'usb/camera_debug.sh'),
        f('g/hwdetect.sh', root / 'usb/hwdetect.sh'), f('g/installer/bin/camera-v4l2-probe', root / 'usb/installer/bin/camera-v4l2-probe'),
        f('g/installer/bin/camera-media-graph', root / 'usb/installer/bin/camera-media-graph')]))
    kvm = ['--device', '/dev/kvm', '--group-add', str(os.stat('/dev/kvm').st_gid)] if os.access('/dev/kvm', os.W_OK) else []
    r = subprocess.run(user + kvm + ['-v', f'{tmp}:/w:ro', '-v', f'{kernel}:/k:ro', 'dessert-qemu', 'qemu-system-x86_64', '-machine', 'q35' + (',accel=kvm' if kvm else ''),
        '-cpu', 'host' if kvm else 'Skylake-Client', '-m', '1024', '-smp', '2', '-nographic', '-no-reboot', '-nic', 'none', '-kernel', '/k', '-initrd', '/w/rd',
        '-append', 'console=ttyS0 8250.nr_uarts=1 panic=-1 loglevel=4 rdinit=/init'], capture_output=True, text=True, errors='replace', timeout=300)
out = r.stdout + r.stderr
print(out[-9000:])
want = {'frames from the probe': r'grab YUYV 640x480: 15 good, 0 bad frames.*brightness 100 of 255', 'probe exit code': r'T probe rc=0',
        'RESULT first': r'L RESULT model', 'failed I2C transfers only': r'T i2c filter: ret < 0 enabled: 1 regulator: 1 gpio: 1',
        'V4L2 and UVC debug on': r'T dev_debug: 3 uvc trace: 3855 vb2: 1', 'V4L2 calls reach the kernel log': r'T ioctl lines in the kernel log: [1-9]',
        'debugfs unmounted': r'T debugfs left mounted: 0', 'a session file': r'S === camera opened', 'the end': r'T END'}
bad = [k for k, p in want.items() if not re.search(p, out)]
print('CAMERA_DEBUG_QEMU_FAIL: ' + ', '.join(bad) if bad else 'CAMERA_DEBUG_QEMU_PASS'); sys.exit(bool(bad))
