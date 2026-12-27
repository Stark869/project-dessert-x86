#!/usr/bin/env python3
"""run_installer_dualboot.py KERNEL [--encrypt] [--keep DIR] -- test the dual-boot mode of usb/install.sh on an emulated NVMe laid out like a Windows
machine (GPT: p1 "SYSTEM" EFI system partition with a Windows boot manager and a fallback EFI/BOOT/BOOTX64.EFI, p2 a 4 GiB data partition
with marker bytes, about 28 GiB unallocated). The fake stick is installer_qemu.py's; its dessert.cfg answers the mode question.

  1. wrong serial          -> nothing written: the GPT, the ESP and the data partition are byte-identical
  2. correct serial        -> DESSERTSYS (12 GiB) + DESSERT_DATA appended after the two existing partitions, which are unchanged; the kernel is
                              at EFI/dessert86/BOOTX64.EFI and every other file on the ESP is untouched; no DESSERT_META partition, instead
                              dessert/metadata.img (ext4) on DESSERTSYS; DESSERT_DATA is clean ext4
  3. ACTION=update         -> the newer kernel goes to EFI/dessert86 only, still no change to the Windows files
  4. dual-boot again       -> refused (an install exists), nothing written
  5. no stick, NVMe only   -> stage0 finds DESSERTSYS on nvme0n1p3
  6. no room               -> a disk with only 12 GiB unallocated is refused before anything is written
Prints ISA_EMU_INSTALLER_DUALBOOT_PASS on success. Needs: see installer_qemu.py."""
import os, shutil, sys
import installer_qemu as t
from installer_qemu import ESP_GUID, GIB, MIB, MSDATA_GUID, check, e2fsck, make_stick, qemu, run, write_gpt

args = sys.argv[1:]; keep = None
if '--encrypt' in args: args.remove('--encrypt'); t.ENCRYPT = True   # an install with file encryption on
if '--keep' in args:
    i = args.index('--keep'); keep = args[i + 1]; del args[i:i + 2]
work = t.setup('dualboot', args[0], keep)
kernel = t.kernel
SERIAL = 'NVME-DUALBOOT-1'

# ---------------------------------------------------------------- a Windows-like disk
def parts_of(path): return {p[0]: p[1:] for p in t.gpt(path) or []}

WINDOWS = {'EFI/Microsoft/Boot/bootmgfw.efi': os.urandom(9000), 'EFI/Microsoft/Boot/BCD': os.urandom(5000), 'EFI/BOOT/BOOTX64.EFI': os.urandom(9000)}
ENDS = os.urandom(MIB), os.urandom(MIB)      # the first and the last megabyte of Windows' own partition
ESP, BASIC = 'EFI system partition', 'Basic data partition'

def windows_disk(windows_gib=4, free_gib=28):
    """100 MB EFI partition (what Windows makes), Windows, unused space."""
    disk, folder, image = work / 'nvme.raw', work / 'windows', work / 'esp.fat'
    for name, data in WINDOWS.items():
        os.makedirs((folder / name).parent, exist_ok=True)
        (folder / name).write_bytes(data)
    t.make_fat('SYSTEM', 100, folder, image)
    windows = 101 * MIB
    rest = windows + windows_gib * GIB
    disk.write_bytes(b'')
    os.truncate(disk, rest + free_gib * GIB + GIB - rest % GIB)      # a whole number of GiB
    with open(disk, 'r+b') as f:
        for at, data in (MIB, image.read_bytes()), (windows, ENDS[0]), (rest - MIB, ENDS[1]):
            f.seek(at); f.write(data)
        write_gpt(f, disk.stat().st_size, [(ESP_GUID, ESP, MIB // 512, windows // 512 - 1), (MSDATA_GUID, BASIC, windows // 512, rest // 512 - 1)])
    image.unlink()
    return disk

def file_on_esp(disk, name):
    """What is in the file NAME of the EFI partition, or None."""
    copy = work / 'copy'
    copy.unlink(missing_ok=True)
    run(['mcopy', '-n', '-i', f'{disk}@@{parts_of(disk)[ESP][0]}', '::' + name, str(copy)])
    return copy.read_bytes() if copy.exists() else None

def windows_intact(disk, when):
    there = parts_of(disk)
    if ESP not in there or BASIC not in there:
        return check(False, f'{when}: Windows\' two partitions are gone')
    changed = [name for name, data in WINDOWS.items() if file_on_esp(disk, name) != data]
    check(not changed, f'{when}: the EFI partition has all of Windows\' files as they were {" ".join(changed)}')
    start, size = there[BASIC]
    with open(disk, 'rb') as f:
        ends = [f.seek(at) and f.read(MIB) for at in (start, start + size - MIB)]
    check(ends == list(ENDS), f'{when}: Windows\' own partition is as it was, at both ends')

def start_of(disk):
    with open(disk, 'rb') as f:
        return f.read(2 * MIB)

stick = work / 'stick.img'
CFG = 'MODE=install\nLOAD_I915=0\nDESSERT_INSTALL_MODE=dualboot\n'
disks = lambda nv: t.nvme(nv, SERIAL)

print('== 1. wrong serial: must cancel and write nothing')
nvme = windows_disk()
before = t.gpt(nvme)
head0 = start_of(nvme)
make_stick(stick, CFG)
txt, ok = qemu(stick, disks(nvme), 'wrong-serial', r'Cancelled\. Nothing was written', 600, 'cancel', [nvme])
check('Target Disk: /dev/nvme0n1 (NVMe)' in txt and t.shown(txt, 'Serial') == SERIAL, 'installer picked the NVMe, with its serial')
check('[Unallocated Free Space]' in txt and '[vfat]' in txt, 'partition layout with filesystem types and the free space is shown')
check('mode taken from dessert.cfg: dualboot' in txt, 'dual-boot mode selected')
check(ok, 'cancelled with a wrong serial')
head1 = start_of(nvme)
check(head0 == head1 and t.gpt(nvme) == before, 'GPT, ESP and start of the disk unchanged after the cancel')
windows_intact(nvme, 'after cancel')

print('== 2. correct serial: dual-boot install')
txt, ok = qemu(stick, disks(nvme), SERIAL, r'successfully installed on /dev/nvme0n1 alongside', 1500, 'install', [nvme])
check(ok, 'installer reports success')
parts = parts_of(nvme)
check(list(parts) == ['EFI system partition', 'Basic data partition', 'DESSERTSYS', 'DESSERT_DATA'], f'GPT: {list(parts)}')
windows_intact(nvme, 'after install')
installed = ok and list(parts)[2:] == ['DESSERTSYS', 'DESSERT_DATA']
if installed:
    check(parts['DESSERTSYS'][1] == 12 * GIB, f'DESSERTSYS is 12 GiB ({parts["DESSERTSYS"][1] // MIB} MiB)')
    check(parts['DESSERT_DATA'][1] > 15 * GIB, f'DESSERT_DATA took the rest of the free space ({parts["DESSERT_DATA"][1] // MIB} MiB)')
    check(file_on_esp(nvme, 'EFI/dessert86/BOOTX64.EFI') == kernel.read_bytes(), 'kernel is at EFI/dessert86/BOOTX64.EFI on the Windows ESP')
    o = work / 'x'; shutil.rmtree(o, ignore_errors=True); o.mkdir()
    r = run(['mcopy', '-n', '-s', '-i', f'{nvme}@@{parts["DESSERTSYS"][0]}', '::dessert', str(o)])
    check(r.returncode == 0, 'DESSERTSYS read back with mtools')
    bad = [b for b in t.installed_files_differ(o / 'dessert')]
    check(not bad, f'every stick file is on DESSERTSYS and identical ({len(bad)} differ{": " + ", ".join(bad[:5]) if bad else ""})')
    mi = o / 'dessert/metadata.img'
    check(mi.exists() and mi.stat().st_size == 64 * MIB, 'dessert/metadata.img (64 MiB) is on DESSERTSYS: /metadata without a DESSERT_META partition')
    if mi.exists(): check(e2fsck(mi, 0).returncode == 0, 'metadata.img is a clean ext4 filesystem')
    check(e2fsck(nvme, parts['DESSERT_DATA'][0]).returncode == 0, 'DESSERT_DATA clean ext4')
    t.check_encryption(nvme, parts['DESSERT_DATA'][0], txt)
    t.check_installed_cfg(o / 'dessert')

    print('== 3. update: the newer kernel goes to EFI/dessert86, Windows is untouched')
    newer = kernel.read_bytes() + b'newer kernel on the stick'
    make_stick(stick, CFG + 'ACTION=update\n', t.CHANGE_HOOK, newer)
    txt, ok = qemu(stick, disks(nvme), 'update-test', r'Update done\.', 900, 'update', [nvme])
    check(ok and 'verify failed' not in txt, 'update completed and verified')
    windows_intact(nvme, 'after update')
    check(t.hook_updated(f'{nvme}@@{parts["DESSERTSYS"][0]}'), 'changed file reached DESSERTSYS')
    check(file_on_esp(nvme, 'EFI/dessert86/BOOTX64.EFI') == newer, "the stick's newer kernel is EFI/dessert86/BOOTX64.EFI")

    print('== 4. a second dual-boot install is refused')
    gpt_before = t.gpt(nvme)
    make_stick(stick, CFG + 'ACTION=install\n')
    txt, ok = qemu(stick, disks(nvme), SERIAL, r'never a second dual-boot|successfully installed', 600, 'again', [nvme])
    check(ok and 'never a second dual-boot' in txt, 'refused: an install exists')
    check(t.gpt(nvme) == gpt_before, 'GPT unchanged')
    windows_intact(nvme, 'after the refused install')

    print('== 5. boot from the NVMe alone (no stick)')
    t.check_boot_alone(disks(nvme), '/dev/nvme0n1p3')

print('== 6. not enough free space: refused before anything is written')
nvme.unlink(missing_ok=True)
nvme = windows_disk(windows_gib=12, free_gib=12)   # big enough for the installer (24 GB) but under the 21 GB dual-boot needs
before = t.gpt(nvme)
head0 = start_of(nvme)
make_stick(stick, CFG)
txt, ok = qemu(stick, disks(nvme), SERIAL, r'dual-boot needs 21 GB|successfully installed', 600, 'nospace', [nvme])
check(ok and 'dual-boot needs 21 GB' in txt, 'refused for lack of unallocated space')
head1 = start_of(nvme)
check(head0 == head1 and t.gpt(nvme) == before, 'nothing written')

t.finish('ISA_EMU_INSTALLER_DUALBOOT_PASS', keep)
