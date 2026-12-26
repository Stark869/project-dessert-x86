#!/usr/bin/env python3
"""extract_build.py PARTS WORK [--product]

Unpack a Google build for tools/port_build.py: system, vendor and system_ext (with --product also product) from PARTS/NAME_a.img into
WORK/NAME, and the file system of every APEX package in them into WORK/apex/PACKAGE. Runs where fsck.erofs is: tools/port_build.sh starts
it in the dessert-erofs container.

Left out, and said so: APEX packages that are not erofs, and those over 64 MB (they hold nothing we change).
"""
import argparse
import os
import shutil
import struct
import subprocess
import sys
import zipfile

LARGEST = 64 << 20


class Skip(Exception):
    pass


def unpack(image, folder):
    os.makedirs(folder, exist_ok=True)
    r = subprocess.run(['fsck.erofs', '--force', '--extract=' + folder, image], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if r.returncode:
        sys.exit('cannot unpack %s:\n%s' % (image, r.stdout[-800:]))


def payload(package, scratch):
    """Copy the file system image out of an .apex (or out of the .apex inside a compressed .capex) to scratch."""
    with zipfile.ZipFile(package) as z:
        if package.endswith('.capex'):
            inner = scratch + '.apex'
            with z.open('original_apex') as src, open(inner, 'wb') as dst:
                shutil.copyfileobj(src, dst)
            try:
                return payload(inner, scratch)
            finally:
                os.remove(inner)
        entry = z.getinfo('apex_payload.img')
        if entry.file_size > LARGEST:
            raise Skip('%d MB' % (entry.file_size >> 20))
        with z.open(entry) as src, open(scratch, 'wb') as dst:
            shutil.copyfileobj(src, dst)
    with open(scratch, 'rb') as f:
        f.seek(1024)                                    # the superblock
        if f.read(4) != struct.pack('<I', 0xE0F5E1E2):
            raise Skip('not erofs')


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('parts')
    ap.add_argument('work')
    ap.add_argument('--product', action='store_true')
    a = ap.parse_args()
    trees = ['system', 'vendor', 'system_ext'] + ['product'] * a.product
    images = {t: os.path.join(a.parts, t + '_a.img') for t in trees}
    missing = [i for i in images.values() if not os.path.isfile(i)]
    if missing:
        sys.exit('missing: ' + ' '.join(missing))

    for tree, image in images.items():
        print(tree, flush=True)
        unpack(image, os.path.join(a.work, tree))

    scratch = os.path.join(a.work, 'apex_payload.tmp')
    unpacked, skipped = 0, []
    for tree in trees:
        # the system image is the root of the whole device, so its own files are in system/system
        folder = os.path.join(a.work, tree, *['system'] * (tree == 'system'), 'apex')
        for name in sorted(os.listdir(folder)) if os.path.isdir(folder) else []:
            package, kind = os.path.splitext(name)
            if kind not in ('.apex', '.capex'):
                continue
            try:
                payload(os.path.join(folder, name), scratch)
                unpack(scratch, os.path.join(a.work, 'apex', package))
                unpacked += 1
            except (Skip, KeyError, zipfile.BadZipFile) as e:
                skipped.append('%s (%s)' % (package, e))
    if os.path.exists(scratch):
        os.remove(scratch)
    print('%d APEX packages unpacked%s' % (unpacked, '; left out: ' + ', '.join(skipped) if skipped else ''))
    with open(os.path.join(a.work, '.done'), 'w'):
        pass                                            # port_build.sh: a kept WORK is complete


if __name__ == '__main__':
    main()
