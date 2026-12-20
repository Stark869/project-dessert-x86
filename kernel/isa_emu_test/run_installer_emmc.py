#!/usr/bin/env python3
"""run_installer_emmc.py KERNEL [--keep DIR] -- test usb/install.sh on an emulated eMMC (QEMU >= 9.1, q35 + sdhci-pci + emmc).

KERNEL is a BOOTX64.EFI (kernel with the stage0 initramfs). The test makes a fake USB stick (installer_qemu.py) and a 32 GiB eMMC image (with
boot partitions, as real eMMC has), then boots QEMU several times:
  1. wrong serial typed      -> installer must show "(eMMC)", the serial, and write NOTHING to the eMMC
  2. correct serial          -> install; then the host checks the GPT, FAT and ext4 partitions and compares every file
  3. ACTION=update           -> finds the installed copy by label, verifies; changed file and newer kernel arrive
  4. no stick, eMMC only     -> stage0 must load sdhci-pci itself and find DESSERTSYS on mmcblk0
The other disk choices (NVMe, several disks, USB) are in run_installer_sata.py.
Prints ISA_EMU_INSTALLER_EMMC_PASS on success, or ISA_EMU_INSTALLER_EMMC_SKIPPED (exit 77) when QEMU cannot create the eMMC. Needs: see installer_qemu.py."""
import sys
import installer_qemu as t

args = sys.argv[1:]; keep = None
if '--keep' in args:
    i = args.index('--keep'); keep = args[i + 1]; del args[i:i + 2]
if not t.qemu_has_device('emmc'):
    # QEMU 9.1 added the device; some builds (Debian's 10.0) do not let a command line create it
    print('ISA_EMU_INSTALLER_EMMC_SKIPPED: this qemu-system-x86_64 cannot create an emmc device (-device help does not list it)')
    sys.exit(77)
work = t.setup('emmc', args[0], keep)
disk = work / 'emmc.raw'
emmc = ['-drive', f'if=none,id=em,file={disk},format=raw', '-device', 'sdhci-pci', '-device', 'emmc,drive=em,boot-partition-size=262144']

if t.clean_install_and_update(work / 'stick.img', disk, emmc, '/dev/mmcblk0', 'eMMC', lambda s: True, 'MODE=install\nLOAD_I915=0\n'):
    print('== 4. boot from the eMMC alone (stage0 must load sdhci-pci itself)')
    t.check_boot_alone(emmc, '/dev/mmcblk0p2')

t.finish('ISA_EMU_INSTALLER_EMMC_PASS', keep)
