#!/usr/bin/env python3
"""run_installer_sata.py KERNEL [--encrypt] [--keep DIR] -- test usb/install.sh on an emulated SATA disk (QEMU q35, ICH9 AHCI + ide-hd).

KERNEL is a BOOTX64.EFI (kernel with the stage0 initramfs). The test makes a fake USB stick (installer_qemu.py) and a 32 GiB disk image, then
boots QEMU several times:
  1. wrong serial typed      -> installer must show "(SATA)", the drive's serial, and write NOTHING to the disk
  2. correct serial          -> install; then the host checks the GPT, FAT and ext4 partitions and compares every file
  3. ACTION=update           -> finds the installed copy by label, verifies; changed file and newer kernel arrive
     3b. the same from a hand-made MBR stick: its kernel arrives (not the laptop's own DESSERT_EFI one)
  4. no stick, SATA only     -> stage0 must find DESSERTSYS on sda
  5. NVMe + SATA present     -> the menu lists both, NVMe first; Enter takes the NVMe, the SATA disk is left alone
  6. NVMe + SATA, INSTALL_DISK=sda -> the SATA disk is the target, no menu
  7. two SATA disks          -> the menu lists both; choice 2 takes the second one
  8. a USB disk only         -> never a target, and neither is the stick, even with 32 GiB of free space (the installer says why and stops)
  9. NVMe and a big stick    -> the NVMe is the target without a menu; the stick is not listed
Prints ISA_EMU_INSTALLER_SATA_PASS on success. Needs: see installer_qemu.py."""
import os, sys
import installer_qemu as t
from installer_qemu import check, fresh_disk, make_stick, nvme, qemu, sata, untouched

args = sys.argv[1:]; keep = None
if '--encrypt' in args: args.remove('--encrypt'); t.ENCRYPT = True   # an install with file encryption on
if '--keep' in args:
    i = args.index('--keep'); keep = args[i + 1]; del args[i:i + 2]
work = t.setup('sata', args[0], keep)
CFG = 'MODE=install\nLOAD_I915=0\n'
stick, disk = work / 'stick.img', work / 'sata.raw'
CANCELLED = r'Cancelled\. Nothing was written'

if t.clean_install_and_update(stick, disk, sata(disk), '/dev/sda', 'SATA', lambda s: s == 'SATA-TEST-123', CFG):
    print('== 4. boot from the SATA disk alone (no stick)')
    t.check_boot_alone(sata(disk), '/dev/sda2')

print('== 5. NVMe and SATA both present: the NVMe is the default, SATA is left alone')
nv = work / 'nvme.raw'; fresh_disk(nv); fresh_disk(disk)
make_stick(stick, CFG)
txt, ok = qemu(stick, nvme(nv) + sata(disk), 'wrong-serial', CANCELLED, 300, 'both')
check('1) /dev/nvme0n1 ' in txt and '2) /dev/sda ' in txt, 'the menu lists the NVMe first, then the SATA disk')
check('Target Disk: /dev/nvme0n1 (NVMe)' in txt and t.shown(txt, 'Serial') == 'NVME-TEST-123', 'Enter chooses the NVMe')
check(ok and untouched(disk) and untouched(nv), 'cancelled, both disks untouched')

print('== 6. NVMe and SATA, INSTALL_DISK=sda: the SATA disk is the target')
make_stick(stick, CFG + 'INSTALL_DISK=sda\n')
txt, ok = qemu(stick, nvme(nv) + sata(disk), 'wrong-serial', CANCELLED, 300, 'pick')
check('Target Disk: /dev/sda (SATA)' in txt and 'Choose target disk' not in txt, 'INSTALL_DISK=sda selects the SATA disk without asking')
check(ok and untouched(nv) and untouched(disk), 'cancelled, both disks untouched')

print('== 7. two SATA disks: the menu, second one chosen')
sb = work / 'sata2.raw'; fresh_disk(sb)
make_stick(stick, CFG)
txt, ok = qemu(stick, sata(disk) + sata(sb, 'sd1', 'SATA-TEST-456', 1), 'wrong-serial', CANCELLED, 300, 'two', target='2')
check('1) /dev/sda ' in txt and '2) /dev/sdb ' in txt, 'the menu lists both SATA disks')
check('Target Disk: /dev/sdb (SATA)' in txt and t.shown(txt, 'Serial') == 'SATA-TEST-456', 'choice 2 is the second disk, with its serial')
check(ok and untouched(disk) and untouched(sb), 'cancelled, both disks untouched')
sb.unlink()

print('== 8. a USB disk is never a target')
usbd = work / 'usbdisk.raw'; fresh_disk(usbd)
def big_stick():
    """The stick with 32 GiB of free space behind its partitions: big enough to have been a target before 2026-12-24."""
    make_stick(stick, CFG); os.truncate(stick, 32 * t.GIB)
def head(p):
    with open(p, 'rb') as f: return f.read(1 << 20)
big_stick(); before = head(stick)
txt, ok = qemu(stick, ['-drive', f'if=none,id=u2,file={usbd},format=raw', '-device', 'usb-storage,drive=u2'], 'whatever',
               r'INSTALL FAILED|Choose target disk|Target Disk:', 300, 'usb')
check(ok and 'No internal disk found' in txt and 'Target Disk:' not in txt and 'Choose target disk' not in txt, 'no target offered, the installer says why')
check(untouched(usbd), 'USB disk untouched')
check(head(stick) == before, "the stick's partition table is unchanged")

print('== 9. NVMe and a big stick: the NVMe, no menu')
fresh_disk(nv); big_stick()
txt, ok = qemu(stick, nvme(nv), 'wrong-serial', CANCELLED, 300, 'bigstick')
check('Target Disk: /dev/nvme0n1 (NVMe)' in txt and 'Choose target disk' not in txt, 'the NVMe is the only disk offered')
check(ok and untouched(nv), 'cancelled, NVMe untouched')

t.finish('ISA_EMU_INSTALLER_SATA_PASS', keep)
