"""guest.py -- what the tests that start a kernel in QEMU have in common.

QEMU runs in the docker image "dessert-qemu" (image() makes it), or directly when it is installed on this computer. A guest gets at most
one initramfs, made from Python values:   initramfs(name=contents, ...)  see there.
"""
import pathlib
import shutil
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'lapis/qemu'))
import cpio_tree  # noqa: E402

KERNEL = ROOT / 'usb/out/BOOTX64.EFI'
BUSYBOX = ROOT / 'kernel/out/busybox'

# the first lines of a shell script that is the guest's /init. This kernel has no devtmpfs, so busybox makes the device files.
SHELL = '''#!/bin/busybox sh
/bin/busybox --install -s /bin
mount -t proc proc /proc; mount -t sysfs sysfs /sys
mount -t tmpfs tmpfs /dev; mknod /dev/console c 5 1; exec < /dev/console > /dev/console 2>&1; mdev -s
'''


def image():
    """Make the QEMU image when it is not there yet."""
    if subprocess.run(['docker', 'image', 'inspect', 'dessert-qemu'], capture_output=True).returncode:
        subprocess.run(['docker', 'build', '-t', 'dessert-qemu', '-'], check=True, text=True, input='FROM debian:trixie-slim\n'
                       'RUN apt-get update && apt-get install -y --no-install-recommends qemu-system-x86 ovmf && rm -rf /var/lib/apt/lists/*\n')


def initramfs(files, folder=None, busybox=True):
    """The archive for -initrd: {path: bytes or text}, everything executable, plus FOLDER's contents if given."""
    if busybox:
        if not BUSYBOX.exists():
            sys.exit(f'{BUSYBOX} is missing: tools/fetch_busybox.sh')
        files = {'bin/busybox': BUSYBOX.read_bytes(), 'bin/sh': BUSYBOX.read_bytes()} | files
    folders = {'dev', 'proc', 'sys'} | {str(p) for name in files for p in pathlib.PurePosixPath(name).parents if str(p) != '.'}
    entries = [(name, 0o40755) for name in sorted(folders)] + [('dev/console', 0o20600, b'', 5, 1)]
    entries += [(name, 0o100755, data.encode() if isinstance(data, str) else data) for name, data in files.items()]
    if folder:
        return cpio_tree.pack(folder, extra=entries)
    return cpio_tree.pack_entries(entries)


def boot(work, kernel=KERNEL, initrd=None, options=(), cmdline='', cpu='Skylake-Client', kvm=False, memory=1024, seconds=300, until=None):
    """Start KERNEL and return what it printed on its serial port.

    WORK is a folder the guest's files are in; OPTIONS name them by their path there. The guest runs until it switches itself off, until it
    printed the text UNTIL, or for SECONDS.
    """
    work = pathlib.Path(work).resolve()
    shutil.copy(kernel, work / 'kernel')
    if initrd is not None:
        (work / 'initrd').write_bytes(initrd)
        options = ['-initrd', str(work / 'initrd'), *options]
    command = ['qemu-system-x86_64', '-machine', f'q35,accel={"kvm" if kvm else "tcg"}', '-cpu', 'host' if kvm else cpu, '-m', str(memory),
               '-smp', '2', '-display', 'none', '-serial', 'stdio', '-monitor', 'none', '-no-reboot', '-nic', 'none',
               '-kernel', str(work / 'kernel'), *map(str, options),
               '-append', f'console=ttyS0 8250.nr_uarts=1 panic=-1 rdinit=/init {cmdline}']
    name = None
    if not shutil.which(command[0]):
        image()
        name = f'dessert-guest-{work.name}'
        command = ['docker', 'run', '--rm', '--init', '--name', name, '--network', 'none', *(['--device', '/dev/kvm'] if kvm else []),
                   '-v', f'{work}:{work}', '-w', str(work), 'dessert-qemu', *command]
    log = work / 'console.log'
    with open(log, 'wb') as out:
        guest = subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=out, stderr=subprocess.STDOUT)
        try:
            for _ in range(seconds * 2):
                try:
                    guest.wait(timeout=0.5)
                    break
                except subprocess.TimeoutExpired:
                    if until and until.encode() in log.read_bytes():
                        break
        finally:
            if guest.poll() is None:
                # SIGTERM lets QEMU close its files, e.g. a sound recording
                subprocess.run(['docker', 'stop', '-t', '10', name], capture_output=True) if name else guest.terminate()
                guest.wait(timeout=30)
    return log.read_bytes().replace(b'\r', b'').decode('utf-8', 'replace')


class Checks:
    """Collects results: checks(condition, 'what must be true'), then checks.finish('NAME') ends the program."""

    def __init__(self):
        self.failed = 0

    def __call__(self, good, what):
        print('PASS' if good else 'FAIL', what, flush=True)
        self.failed += not good
        return good

    def finish(self, name):
        print(f'{name}_{"FAIL" if self.failed else "PASS"}')
        sys.exit(bool(self.failed))
