"""android_guest.py -- run programs among Google's real libraries: a virtual computer (tools/guest.py) that shows them Google's system,
vendor, product and system_ext images, read-only. No init, no services.

The images are lapis/parts/*_a.img or in $DESSERT_LAPIS_PARTS (tools/fetch_google_parts.py).
"""
import os
import pathlib
import shutil
import sys

import guest

PARTS = pathlib.Path(os.environ.get('DESSERT_LAPIS_PARTS', guest.ROOT / 'lapis/parts')).resolve()
IMAGES = 'system', 'vendor', 'product', 'system_ext'

# For the script that follows:  android PROGRAM ARGUMENT...  runs a program among Google's libraries; the files are in /mnt there, and
# instead PLACE FILE  puts one of them over a file of Google's, as hook.sh does on a laptop.
START = guest.SHELL + r'''
give_up() { echo "GUEST $1"; poweroff -f; }
A=/android; mkdir $A
for n in $(seq 100); do [ "$(ls -d /sys/block/nvme*n1 2>/dev/null | wc -l)" = 4 ] && break; sleep 0.1; done
mdev -s
disk() { for s in /sys/block/nvme*n1; do [ "$(tr -d ' ' < $s/device/serial)" = $1 ] && echo /dev/${s##*/}; done; }
mount -t erofs -o ro $(disk system) $A || give_up "cannot mount system"
for part in vendor product system_ext; do mount -t erofs -o ro $(disk $part) $A/$part || give_up "cannot mount $part"; done
for d in dev proc sys; do mount -o rbind /$d $A/$d; done
mount -t tmpfs tmpfs $A/data; mount -o bind /files $A/mnt
ifconfig lo 127.0.0.1 up
instead() { mount -o bind "/files/$2" "$A$1" || give_up "cannot put $2 over $1"; }
# without the APEXes the ordinary linker is missing; Google's init starts its first programs with this one too
android() { LD_LIBRARY_PATH=/system/lib64/bootstrap:/system/lib64:/vendor/lib64 chroot $A /system/bin/bootstrap/linker64 "$@"; }
'''


def run(work, files, script, folder=None, **boot):
    """Boot, run SCRIPT (shell) with FILES {name: contents} at hand, and return what was printed. FOLDER: its contents are added to the
    guest's files. BOOT is for guest.boot(): cpu, kvm, seconds, cmdline..."""
    missing = [str(PARTS / f'{name}_a.img') for name in IMAGES if not (PARTS / f'{name}_a.img').exists()]
    if missing:
        sys.exit('missing (tools/fetch_google_parts.py): ' + ', '.join(missing))
    work = pathlib.Path(work)
    disks = []
    for name in IMAGES:
        image = work / f'{name}.img'                    # QEMU only sees the work folder
        if not image.exists():
            try:
                os.link(PARTS / f'{name}_a.img', image)
            except OSError:
                shutil.copy(PARTS / f'{name}_a.img', image)
        disks += ['-drive', f'if=none,id={name},file={image},format=raw,readonly=on', '-device', f'nvme,drive={name},serial={name}']
    files = {f'files/{name}': data for name, data in files.items()} | {'init': f'{START}\n{script}\necho "GUEST end"\npoweroff -f\n'}
    boot = {'memory': 3072, 'cmdline': '', **boot}
    boot['cmdline'] = 'loglevel=1 dessert_permissive ' + boot['cmdline']
    return guest.boot(work, initrd=guest.initramfs(files, folder), options=disks, until='GUEST ', **boot)
