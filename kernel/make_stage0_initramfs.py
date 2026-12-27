#!/usr/bin/env python3
"""make_stage0_initramfs.py MODULES_ROOT OUT.cpio -- the start system inside the kernel: busybox, usb/stage0_init.sh as /init, and the
modules of kernel/stage0_modules.txt with everything they depend on.

MODULES_ROOT is what "make modules_install" filled. The kernel has to be linked once more with the result (CONFIG_INITRAMFS_SOURCE).
"""
import pathlib
import shutil
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'lapis/qemu'))
from cpio_tree import pack  # noqa: E402


def dependencies(modules_dep):
    """{path: [paths it needs, directly or not]}"""
    lines = (line.split(':', 1) for line in modules_dep.read_text().splitlines())
    return {path: needs.split() for path, needs in lines}


def choose(names, needs):
    by_name = {pathlib.PurePath(path).name.removesuffix('.ko').replace('-', '_'): path for path in needs}
    missing = [name for name in names if name.replace('-', '_') not in by_name]
    if missing:
        sys.exit(f'make_stage0_initramfs: not among the built modules: {" ".join(missing)}')
    chosen = set()
    for name in names:
        path = by_name[name.replace('-', '_')]
        chosen |= {path, *needs[path]}
    return sorted(chosen)


def main():
    modules_root, out = map(pathlib.Path, sys.argv[1:3])
    releases = list((modules_root / 'lib/modules').iterdir())
    if len(releases) != 1:
        sys.exit(f'make_stage0_initramfs: expected the modules of one kernel in {modules_root}, found {len(releases)}')
    source = releases[0]
    wanted = [word for line in (ROOT / 'kernel/stage0_modules.txt').read_text().splitlines() if not line.startswith('#')
              for word in line.split()]
    modules = choose(wanted, dependencies(source / 'modules.dep'))

    with tempfile.TemporaryDirectory() as tmp:
        target = pathlib.Path(tmp) / source.relative_to(modules_root)
        for path in modules:
            (target / path).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(source / path, target / path)
        for index in source.glob('modules.*'):      # for modprobe
            shutil.copy(index, target)
        folders = [(name, 0o40755, b'', 0, 0) for name in ('dev', 'proc', 'sys', 'bin', 'new', 'dessert')]
        files = [('dev/console', 0o20600, b'', 5, 1),
                 ('bin/busybox', 0o100755, (ROOT / 'kernel/out/busybox').read_bytes(), 0, 0),
                 ('init', 0o100755, (ROOT / 'usb/stage0_init.sh').read_bytes(), 0, 0)]
        out.write_bytes(pack(tmp, extra=folders + files))
    print(f'make_stage0_initramfs: {len(modules)} modules, {out.stat().st_size} bytes')


if __name__ == '__main__':
    main()
