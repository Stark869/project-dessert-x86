#!/usr/bin/env python3
"""qemu_quiet_boot_test.py: with "Legacy boot screen" off, is the screen black from the kernel's start to Android? (issue 168)

    tools/qemu_quiet_boot_test.py --disk IMG [--kernel BOOTX64.EFI] [--init usb/stage0_init.sh] [--append '...'] [--secs 25] [--crash] [--out DIR]

IMG is an installed disk with LEGACY_BOOT_SCREEN=0, e.g. build/qemu-selinux-on/run.img after tools/qemu_selinux_test.py; nothing is written to
it (-snapshot). The kernel gets no console= here, so stage0 prints on the screen as on a laptop; vga=0x344 gives simpledrm the same kind of
framebuffer UEFI gives. --init puts another stage0 over the built-in one, to try a change without building a kernel.
--crash: the kernel is crashed (sysrq c from stage0) and its text MUST be on the screen. Pictures: DIR/NNN.ppm.
Prints QEMU_QUIET_BOOT_TEST_PASS. Needs docker and /dev/kvm; under a minute.
"""
import argparse, os, shutil, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import qemu_boot_test as q
RING = ('$SIG{PIPE}="IGNORE"; use IO::Socket::UNIX; my $s; for (0..100) { $s = IO::Socket::UNIX->new(Peer => "/q/mon.sock") and last; '
        'select(undef, undef, undef, 0.05); } for my $i (0..%d) { printf $s "screendump /q/%%03d.ppm\\n", $i; $s->flush; select(undef, undef, undef, 0.2); }')


def cpio(files):
    out, ino = b'', 1
    for name, mode, data in files + [('TRAILER!!!', 0, b'')]:
        n = name.encode() + b'\0'
        h = '070701' + ''.join('%08X' % v for v in (ino, mode, 0, 0, 1, 0, len(data), 0, 0, 0, 0, len(n), 0)); ino += 1
        b = h.encode() + n; b += b'\0' * (-len(b) % 4); out += b + data + b'\0' * (-len(data) % 4)
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--disk', required=True); ap.add_argument('--kernel', default=os.path.join(q.ROOT, 'usb/out/BOOTX64.EFI'))
    ap.add_argument('--init'); ap.add_argument('--append', default=''); ap.add_argument('--secs', type=int, default=25)
    ap.add_argument('--crash', action='store_true'); ap.add_argument('--out', default=os.path.join(q.ROOT, 'build', 'quiet', 'shots'))
    a = ap.parse_args()
    w = os.path.abspath(a.out); shutil.rmtree(w, ignore_errors=True); os.makedirs(w)
    shutil.copy(a.kernel, os.path.join(w, 'kernel'))
    name, extra = 'dessert-quiet-%d' % os.getpid(), []
    if a.init or a.crash:
        s = open(a.init or os.path.join(q.ROOT, 'usb/stage0_init.sh')).read()
        if a.crash:
            mark = 'log "=== Project Dessert x86 boot'
            assert s.count(mark) == 1
            s = s.replace(mark, 'echo c > /proc/sysrq-trigger\n' + mark)
        open(os.path.join(w, 'rd.cpio'), 'wb').write(cpio([('init', 0o100755, s.encode())]))
        extra = ['-initrd', '/q/rd.cpio']
    d = os.path.abspath(a.disk)
    subprocess.run(['docker', 'run', '-d', '--rm', '--name', name, '--device', '/dev/kvm', '--network', 'none', '-v', w + ':/q', '-v', d + ':/disk.img:ro',
                    'dessert-qemu', 'qemu-system-x86_64', '-machine', 'q35,accel=kvm', '-cpu', 'host', '-m', '3072', '-smp', '4', '-vga', 'std',
                    '-display', 'none', '-snapshot', '-drive', 'file=/disk.img,if=none,id=nv,format=raw', '-device', 'nvme,drive=nv,serial=Q1',
                    '-nic', 'none', '-kernel', '/q/kernel', '-append', ('vga=0x344 ' + a.append).strip(), *extra,
                    '-serial', 'file:/q/serial.log', '-monitor', 'unix:/q/mon.sock,server,nowait', '-no-reboot'], check=True, stdout=subprocess.DEVNULL)
    try:
        subprocess.run(['docker', 'exec', name, 'perl', '-e', RING % (a.secs * 5)], check=True)
        time.sleep(1)
        subprocess.run(['docker', 'exec', name, 'chown', '-R', '%d:%d' % (os.getuid(), os.getgid()), '/q'])
    finally:
        subprocess.run(['docker', 'kill', name], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    seen = []
    for f in sorted(x for x in os.listdir(w) if x.endswith('.ppm')):
        b = open(os.path.join(w, f), 'rb').read().split(b'\n', 3)
        if len(b) == 4 and b[3]:
            seen.append((f, b[1].decode(), sum(1 for x in b[3][::7] if x > 24)))
    last = None
    for f, size, lit in seen:
        if (size, lit) != last: print('  %s %s lit=%d' % (f, size, lit))
        last = (size, lit)
    # the emulator's own BIOS text is before the kernel's 1024x768 (or so) framebuffer
    ker = [x for x in seen if x[1] not in ('720 400', '640 480')]
    q.check('the kernel drew on the framebuffer (%d pictures)' % len(ker), len(ker) >= a.secs * 2)
    # until stage0 has read dessert.cfg the text cursor blinks (a few pixels): that is not text
    lit, end = [x for x in ker if x[2] > 16], [x for x in ker[-a.secs * 2:] if x[2]]
    if a.crash: q.check('the crash is on the screen (the kernel\'s own panic picture)', bool(ker) and ker[-1][2] > 500, ker[-1:])
    else:
        q.check('no text on the screen', not lit, lit[:3])
        q.check('all black, no cursor either, once the setting was read', not end, end[:3])
    print('QEMU_QUIET_BOOT_TEST_%s' % ('FAIL' if q.FAIL else 'PASS'))
    return 1 if q.FAIL else 0


if __name__ == '__main__':
    sys.exit(main())
