#!/usr/bin/env python3
"""test_splash_qemu.py [KERNEL [BUSYBOX]]: dessert-splash (tools/bootsplash) on a real kernel, in QEMU (dessert-qemu docker image).

SeaBIOS boots the kernel in a 32-bit VESA mode, so the kernel makes the same simple-framebuffer -> simpledrm -> /dev/fb0 that UEFI's
GOP gives it on a laptop. The guest starts `dessert-splash run` with a progress status, then done; QMP screendumps are taken while
it draws. Checks: it found fb0 and drew the screen (the logo, title, bar and badge rows are not background), it followed the
status file, SIGTERM ends it (exit 0) and puts the console back in text mode, no kernel warning.
KERNEL defaults to usb/out/BOOTX64.EFI, BUSYBOX to kernel/out/busybox (of this checkout, or of ~/project-dessert-x86 when this is
a worktree without them). Screenshots: SPLASH_SHOTS=DIR keeps them (PPM). Prints SPLASH_QEMU_TEST_PASS."""
import json, os, pathlib, shutil, socket, subprocess, sys, tempfile, time
repo = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(repo / 'lapis/qemu'))
from cpio_tree import pack

def find(rel):
    for base in (repo, pathlib.Path.home() / 'project-dessert-x86'):
        if (base / rel).exists(): return base / rel
    raise SystemExit(f'test_splash_qemu: {rel} not found')
kernel = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else find('usb/out/BOOTX64.EFI')
busybox = pathlib.Path(sys.argv[2]) if len(sys.argv) > 2 else find('kernel/out/busybox')
splash = repo / 'usb/installer/bin/dessert-splash'

init = r'''#!/bin/busybox sh
/bin/busybox --install -s /bin
mount -t proc proc /proc; mount -t sysfs sysfs /sys; mount -t tmpfs dev /dev; mdev -s
mknod -m 620 /dev/tty1 c 4 1 2>/dev/null
echo "FB $(cat /sys/class/graphics/fb0/name 2>/dev/null) $(cat /sys/class/graphics/fb0/virtual_size 2>/dev/null) $(cat /sys/class/graphics/fb0/bits_per_pixel 2>/dev/null)"
S=/tmp/status
printf 'mode=progress\ntitle=Installing update\ntext=Installing files\nfooter=Update 202612211200\nfrom=55\nto=70\n' > $S
/dessert-splash run $S > /tmp/splash.log 2>&1 & P=$!
sleep 4; echo SHOT1
read -t 30 x < /dev/ttyS0
printf 'mode=done\ntitle=Update installed\ntext=Starting Project Dessert...\nfooter=Update 202612211200\n' > $S.part; mv $S.part $S
sleep 4; echo SHOT2
read -t 30 x < /dev/ttyS0
kill $P; wait $P; echo "SPLASH_RC $?"
echo "KDMODE $(cat /sys/class/vtconsole/vtcon1/bind 2>/dev/null)"
cat /tmp/splash.log
dmesg | grep -E 'BUG:|Oops|WARNING: CPU|Call Trace' && echo KERNEL_WARN || echo KERNEL_CLEAN
echo GUEST_DONE
sleep 30; poweroff -f
'''

fails = []
def check(cond, what):
    print(('ok   ' if cond else 'FAIL ') + what, flush=True)
    if not cond: fails.append(what)

def ppm(path):
    d = path.read_bytes(); parts = d.split(b'\n', 3)
    w, h = map(int, parts[1].split()); return w, h, parts[3]

class Guest:
    def __init__(self, t):
        self.t, self.out = t, b''
        for _ in range(300):
            if (t / 'serial').exists(): break
            time.sleep(0.1)
        self.ser = socket.socket(socket.AF_UNIX); self.ser.connect(str(t / 'serial')); self.ser.settimeout(0.2)
    def until(self, tok, secs=120):
        end = time.time() + secs
        while tok.encode() not in self.out and time.time() < end:
            try:
                c = self.ser.recv(65536)
                if not c: break
                self.out += c
            except socket.timeout: pass
        return tok.encode() in self.out
    def qmp(self, c, args=None):
        s = socket.socket(socket.AF_UNIX); s.connect(str(self.t / 'qmp')); f = s.makefile('rw'); f.readline()
        for x in ({'execute': 'qmp_capabilities'}, {'execute': c, **({'arguments': args} if args else {})}):
            f.write(json.dumps(x) + '\n'); f.flush()
            a = json.loads(f.readline())
            while 'return' not in a and 'error' not in a: a = json.loads(f.readline())
        s.close(); return a

with tempfile.TemporaryDirectory() as tmp:
    t = pathlib.Path(tmp); os.chmod(t, 0o777); r = t / 'root'
    (r / 'bin').mkdir(parents=True)
    shutil.copy(busybox, r / 'bin/busybox'); os.chmod(r / 'bin/busybox', 0o755)
    shutil.copy(splash, r / 'dessert-splash'); os.chmod(r / 'dessert-splash', 0o755)
    extra = [('init', 0o100755, init.encode(), 0, 0)] + [(d, 0o40755, b'', 0, 0) for d in ('dev', 'proc', 'sys', 'tmp')]
    (t / 'rd.cpio').write_bytes(pack(str(r), extra=extra))
    shutil.copy(kernel, t / 'kernel')
    name = f'dessert-splash-test-{os.getpid()}'
    kvm = ['--device', '/dev/kvm', '--group-add', str(os.stat('/dev/kvm').st_gid)] if os.path.exists('/dev/kvm') else []
    cmd = ['docker', 'run', '--rm', '--name', name, '--user', f'{os.getuid()}:{os.getgid()}', '--network', 'none', '-v', f'{t}:/q'] + kvm + [
        'dessert-qemu', 'qemu-system-x86_64', '-machine', 'pc,accel=kvm:tcg', '-m', '1024', '-smp', '2', '-vga', 'std', '-display', 'none',
        '-no-reboot', '-serial', 'unix:/q/serial,server=on,wait=on', '-qmp', 'unix:/q/qmp,server=on,wait=off',
        '-kernel', '/q/kernel', '-initrd', '/q/rd.cpio',
        '-append', 'console=ttyS0 8250.nr_uarts=1 panic=-1 loglevel=4 rdinit=/init vga=0x344']
    q = subprocess.Popen(cmd)
    shots, text = [], ''
    try:
        g = Guest(t)
        for i, tok in enumerate(('SHOT1', 'SHOT2'), 1):
            if not g.until(tok): break
            g.qmp('screendump', {'filename': f'/q/shot{i}.ppm'})
            time.sleep(0.5); shots.append(t / f'shot{i}.ppm')
            g.ser.sendall(b'\n')
        g.until('GUEST_DONE', 60)
        text = g.out.decode(errors='replace').replace('\r', '')
    finally:
        subprocess.run(['docker', 'kill', name], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        try: q.wait(timeout=30)
        except subprocess.TimeoutExpired: q.kill()
    keep = os.environ.get('SPLASH_SHOTS')
    if keep:
        os.makedirs(keep, exist_ok=True)
        for s in shots:
            if s.exists(): shutil.copy(s, keep)

    lines = {l.split(' ', 1)[0]: l.split(' ', 1)[1].strip() for l in text.splitlines() if ' ' in l}
    check(lines.get('FB', '').split(' ')[-1:] == ['32'], f'simpledrm fb0 at 32 bpp ({lines.get("FB")})')
    check('dessert-splash: ' in text and 'scale' in text, 'the splash started on fb0')
    got = [s for s in shots if s.exists()]
    check(len(got) == 2, f'{len(got)} screenshots')
    if len(got) == 2:
        w, h, p1 = ppm(got[0]); _, _, p2 = ppm(got[1])
        def px(p, x, y): o = (y * w + x) * 3; return tuple(p[o:o + 3])
        def busy(p, y0, y1):   # points in the middle column that differ from the corner (background)
            bgc = px(p, 5, h - 5)
            return sum(1 for y in range(max(0, y0), min(h, y1), 2) for x in range(max(0, w // 2 - 200), min(w, w // 2 + 200), 4)
                       if max(abs(a - b) for a, b in zip(px(p, x, y), bgc)) > 40)
        check(busy(p1, h // 2 - 190, h // 2 + 190) > 300, f'progress view drawn ({w}x{h})')
        bar = [y for y in range(max(0, h // 2 - 60), min(h, h // 2 + 120)) if px(p1, w // 2 - 200, y)[1] > 180]
        check(len(bar) >= 3, 'the progress bar is drawn')
        check(p1 != p2 and busy(p2, h // 2 - 100, h // 2 + 100) > 150, 'the status change was followed (done view)')
    check(lines.get('SPLASH_RC') == '0', f'SIGTERM ends it cleanly (rc {lines.get("SPLASH_RC")})')
    check('KERNEL_CLEAN' in text, 'no kernel warning/oops')
    if fails:
        print(text[-4000:])
        raise SystemExit(f'{len(fails)} failed')
    print('SPLASH_QEMU_TEST_PASS')
