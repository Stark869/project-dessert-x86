#!/usr/bin/env python3
"""qemu_encryption_test.py: file encryption on /data (usb/data_encryption.sh) with the whole system in QEMU.

    tools/qemu_encryption_test.py --usb TREE [--plain] [--image IMG] [--hold]

TREE is a complete dessert/ folder (as for qemu_boot_test.py, which this uses). Two starts of one looper image:
  1. a new install: encryption state, a secret file in the desktop user's storage, a password for that user, power off;
     then, from outside: the secret's text and name must not be anywhere on the data partition;
  2. the same disk: the files are locked before the password, a wrong password leaves them locked, the right one opens them.
--plain: the same disk layout without encryption (every install made before): it must start, and the secret IS readable outside.
A test-only root shell on the second serial port is added to the copy of the tree; usb/ is unchanged.
Needs docker, /dev/kvm and about 6 GB of free memory. Prints QEMU_ENCRYPTION_TEST_PASS.
"""
import argparse, os, re, shutil, socket, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import qemu_boot_test as q

SECRET, NAME_, PW = 'DessertSecretText-7f3a91c4e2', 'dessert-secret-name-51bd', 'dessert4test'
GUEST = r'''
# test only (tools/qemu_encryption_test.py): a root shell on the second serial port
enctest() {
  /system/bin/svc power stayon true; /system/bin/settings put system screen_off_timeout 1800000
  exec 3<> /dev/ttyS1; stty raw -echo <&3; echo SHELL-READY >&3
  while IFS= read -r _c <&3; do eval "$_c" < /dev/null >&3 2>&1; done   # one line, one command; no prompt and no echo
}
'''


def search(img, off, words):
    """How often each word is in the image from byte off on (the image's holes are skipped)."""
    n, size, over = [0] * len(words), os.path.getsize(img), max(map(len, words)) - 1
    with open(img, 'rb') as f:
        while off < size:
            try:
                off = os.lseek(f.fileno(), off, os.SEEK_DATA)
                end = os.lseek(f.fileno(), off, os.SEEK_HOLE)
            except OSError:
                break   # no data after off
            tail = b''
            while off < end:
                b = os.pread(f.fileno(), min(1 << 24, end - off), off)
                off += len(b)
                for i, w in enumerate(words):
                    n[i] += (tail + b).count(w) - tail.count(w)
                tail = (tail + b)[-over:]
    return n


class Guest:
    """One start of the disk, with commands run as root inside Android."""
    def __init__(self, disk, n, limit, extra=(), gpu=''):
        self.n, self.port, self.k, self.up = n, 5640 + q.NAME.endswith('plain'), 0, False
        subprocess.run(['docker', 'rm', '-f', q.NAME], capture_output=True)
        if os.environ.get('DESSERT_TEST_INIT'):      # a first stage to use instead of the kernel's, to try a change without building a kernel
            from qemu_quiet_boot_test import cpio
            open(os.path.join(q.W, 'init.cpio'), 'wb').write(cpio([('init', 0o100755, open(os.environ['DESSERT_TEST_INIT'], 'rb').read())]))
            extra = [*extra, '-initrd', '/q/init.cpio']
        self.t0 = time.time()
        q.run(['docker', 'run', '-d', '--name', q.NAME, '--device', '/dev/kvm', '-v', '%s:/q' % q.W, '-p', '127.0.0.1:%d:5555' % self.port,
               'dessert-qemu', 'qemu-system-x86_64',
               '-machine', 'q35,accel=kvm', '-cpu', 'host', '-m', '4608', '-smp', '4', '-vga', 'none', '-device', 'virtio-gpu-pci,id=gpu' + gpu, '-display', 'none',
               '-drive', 'file=/q/%s,if=none,id=nv,format=raw' % os.path.basename(disk), '-device', 'nvme,drive=nv,serial=QEMU-NVME-0001',
               '-device', 'qemu-xhci', '-device', 'usb-kbd', '-device', 'usb-tablet', '-nic', 'none', '-kernel', '/q/BOOTX64.EFI',
               '-append', 'console=ttyS0,115200 loglevel=7', '-serial', 'file:/q/serial%d.log' % n, '-serial', 'tcp:0.0.0.0:5555,server,nowait',
               '-monitor', 'unix:/q/mon.sock,server,nowait', '-no-reboot', *extra], stdout=subprocess.DEVNULL)
        self.s, buf = None, b''
        while time.time() - self.t0 < limit and self.running():
            try:
                if self.s is None:
                    self.s = socket.create_connection(('127.0.0.1', self.port), 5)
                    self.s.settimeout(3)
                b = self.s.recv(4096)
                if not b:
                    raise OSError
                buf += b
                if b'SHELL-READY' in buf:
                    print('  start %d: Android up after %d s' % (n, time.time() - self.t0), flush=True)
                    self.up = True
                    self.sh('true')
                    return
            except socket.timeout:
                pass
            except OSError:
                self.s = None
                time.sleep(2)
        self.screen('start%d-stuck' % n)

    def running(self):
        return subprocess.run(['docker', 'inspect', '-f', '{{.State.Running}}', q.NAME], capture_output=True, text=True).stdout.strip() == 'true'

    def sh(self, cmd, limit=60):
        """Output of a one-line command (stdout and stderr)."""
        if not self.up:
            return ''
        self.k += 1
        buf, end, t = b'', b'@@END%d' % self.k, time.time()
        self.s.sendall(('%s; echo "@@"END%d\n' % (cmd, self.k)).encode())
        while end not in buf and time.time() - t < limit:
            try:
                buf += self.s.recv(65536)
            except socket.timeout:
                pass
        return buf.split(end)[0].decode(errors='replace').replace('\r', '').strip()

    def wait(self, cmd, want, limit):
        t = time.time()
        while self.up and time.time() - t < limit:
            if want in self.sh(cmd):
                return True
            time.sleep(3)
        return False

    def screen(self, name):
        q.screendump(os.path.join(q.W, name + '.png'))

    def off(self, limit=90):
        """Power off from Android; True when the machine went off by itself."""
        t = time.time()
        if self.up:
            self.s.sendall(b'sync; /system/bin/svc power shutdown\n')
        while time.time() - t < limit and self.running():
            time.sleep(1)
        ok = not self.running()
        if not ok:
            self.screen('start%d-off-stuck' % self.n)
        subprocess.run(['docker', 'rm', '-f', q.NAME], capture_output=True)
        print('  start %d: off after %d s' % (self.n, time.time() - t), flush=True)
        return ok


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--usb', required=True)
    ap.add_argument('--plain', action='store_true')
    ap.add_argument('--image')
    ap.add_argument('--hold', action='store_true', help='leave start 2 running after its checks (a root shell on a local port)')
    ap.add_argument('--timeout', type=int, default=300)
    a = ap.parse_args()
    q.W = os.path.join(q.ROOT, 'build', 'qemu-enc-plain' if a.plain else 'qemu-enc')
    q.NAME = 'dessert-qemu-enc' + ('-plain' if a.plain else '')
    os.makedirs(q.W, exist_ok=True)
    img, disk = a.image or build(a.usb, a.plain), os.path.join(q.W, 'run.img')
    q.run(['cp', '--sparse=always', img, disk])
    shutil.copy(os.path.join(a.usb, 'out', 'BOOTX64.EFI'), os.path.join(q.W, 'BOOTX64.EFI'))
    doff = q.gpt(disk)['DESSERT_DATA']
    d = '/data/media/10/Download'
    cat = 'cat %s/%s.txt 2>&1' % (d, NAME_)

    g = Guest(disk, 1, a.timeout)
    q.check('start 1: Android starts', g.up)
    c = g.sh('echo "[$(getprop ro.crypto.state)/$(getprop ro.crypto.type)]"')
    q.check('start 1: Android says files are %sencrypted' % ('not ' if a.plain else ''), g.up and (c == '[encrypted/file]') != a.plain, c)
    q.check('start 1: the desktop user is running', g.wait('dumpsys activity users | grep "User #10"; ls -d ' + d, 'RUNNING_UNLOCKED', 120))
    q.check('start 1: the desktop user\'s storage is there', g.wait('ls -d %s/. 2>/dev/null' % d, d, 120))
    q.check('start 1: a file can be written and read', SECRET in g.sh('echo %s > %s/%s.txt; %s' % (SECRET, d, NAME_, cat)))
    c = g.sh('locksettings set-password --user 10 %s 2>&1' % PW)
    q.check('start 1: a password can be set', 'set to' in c, c[:200])
    q.check('start 1: shuts down by itself', g.off())
    # from outside, as someone with the disk: look for the secret's text and its file name on the whole data partition
    hits = search(disk, doff, [SECRET.encode(), NAME_.encode()])
    q.check('outside: the secret\'s text and name are %s on the disk' % ('readable' if a.plain else 'nowhere'), all(hits) if a.plain else not any(hits), 'found %s' % hits)

    g = Guest(disk, 2, a.timeout)
    q.check('start 2: Android starts again', g.up)
    time.sleep(20)
    g.sh('input keyevent KEYCODE_WAKEUP')
    time.sleep(3)
    g.screen('start2-locked')
    before, names = g.sh(cat), g.sh('ls -R /data/media/10 2>&1 | head -40')
    if not a.plain:
        q.check('start 2: files are locked before the password', bool(before) and SECRET not in before and NAME_ not in names, before)
        wrong = g.sh('locksettings verify --user 10 --old not-the-password 2>&1; ' + cat)
        q.check('start 2: a wrong password leaves them locked', bool(wrong) and SECRET not in wrong, wrong[:200])
    right = g.sh('locksettings verify --user 10 --old %s 2>&1; %s' % (PW, cat))
    q.check('start 2: the right password opens them', SECRET in right, right[:200])
    if a.hold:
        print('holding: root shell on 127.0.0.1:%d, container %s' % (g.port, q.NAME), flush=True)
        return 0
    q.check('start 2: shuts down by itself', g.off())
    print('QEMU_ENCRYPTION_TEST_%s' % ('FAIL' if q.FAIL else 'PASS'))
    return 1 if q.FAIL else 0


def build(usb, plain, cfg=''):
    """A looper image of TREE with the emulator's display driver and the test shell (as qemu_boot_test.py makes it)."""
    tree = os.path.join(q.W, 'usb')
    shutil.rmtree(tree, ignore_errors=True)
    q.run(['cp', '-a', usb, tree])
    kernel, mods = os.path.join(tree, 'out', 'BOOTX64.EFI'), os.path.join(tree, 'modules', 'lib', 'modules')
    rel = sorted(os.listdir(mods))[0]
    extra = os.path.join(mods, rel, 'extra')
    os.makedirs(extra, exist_ok=True)
    gpu = os.path.join(q.ROOT, 'build', 'qemu-gpu')
    if not os.path.exists(os.path.join(gpu, 'virtio-gpu.ko')):
        q.run(['sh', os.path.join(q.ROOT, 'kernel', 'qemu-gpu', 'build.sh'), gpu])
    for k in ('virtio-gpu.ko', 'virtio_dma_buf.ko'):
        shutil.copy(os.path.join(gpu, k), extra)
    # a display driver from another kernel tree is refused by the kernel, and Android then restarts its screen service until the time is up
    ours = next(os.path.join(d, f) for d, _, fs in os.walk(os.path.join(mods, rel, 'kernel')) for f in fs if f.endswith('.ko'))
    layout = [re.findall(r'(0x[0-9a-f]+)\s+module_layout$', subprocess.run(['modprobe', '--dump-modversions', f], check=True, capture_output=True, text=True).stdout, re.M)
              for f in (ours, os.path.join(extra, 'virtio-gpu.ko'))]
    if layout[0] != layout[1]:
        sys.exit('%s/virtio-gpu.ko belongs to another kernel: remove it and set DESSERT_KERNEL_VOLUME to the volume this kernel was built in' % gpu)
    q.run(['depmod', '-b', os.path.join(tree, 'modules'), rel])
    bid = subprocess.run(['sh', os.path.join(q.ROOT, 'kernel', 'module_build_id.sh'), kernel, os.path.join(mods, rel)], check=True, capture_output=True).stdout
    open(os.path.join(mods, rel, 'dessert-build-id'), 'wb').write(bid)
    p = os.path.join(tree, 'sysupdate.sh')
    s = open(p).read()
    a = 'am broadcast -a org.dessert86.updater.BOOT_CHECK -n "$SU_PKG/.BootReceiver" -f 0x20 >> "$_log" 2>&1\n'
    assert s.count(a) == 1 and s.count('\ncmd_install_app() {') == 1
    s = s.replace(a, a + '  enctest\n').replace('\ncmd_install_app() {', GUEST + '\ncmd_install_app() {')
    os.unlink(p)
    open(p, 'w').write(s)
    os.chmod(p, 0o755)
    out = os.path.join(q.W, 'img')
    shutil.rmtree(out, ignore_errors=True)
    env = dict(os.environ, DESSERT_USB_SOURCE=tree, DESSERT_CFG_SET=('DEBUG_LOGS=1 SKIP_SETUP=1 ' + cfg + ' ' + os.environ.get('DESSERT_TEST_CFG', '')).strip(), DESSERT_ENCRYPT_DATA='0' if plain else '1')
    q.run(['sh', os.path.join(q.ROOT, 'tools', 'make_dessert86_image.sh'), '--type', 'looper', '--data-size', '16', out], env=env,
          stdout=open(os.path.join(q.W, 'image.log'), 'w'), stderr=subprocess.STDOUT)
    return sorted(os.path.join(out, f) for f in os.listdir(out) if f.endswith('.img'))[-1]


if __name__ == '__main__':
    sys.exit(main())
