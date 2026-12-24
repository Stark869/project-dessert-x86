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

ESP_FILES = {'EFI/Microsoft/Boot/bootmgfw.efi': b'WINDOWS BOOT MANAGER ' * 500, 'EFI/BOOT/BOOTX64.EFI': b'WINDOWS FALLBACK LOADER ' * 500,
             'EFI/Microsoft/Boot/BCD': os.urandom(4096)}
DATA_MARK = (os.urandom(MIB), os.urandom(MIB))

def fresh_nvme(free_gib=28, data_gib=4):
    nvme = work / 'nvme.raw'; nvme.unlink(missing_ok=True)
    esp_mb = 100
    total = ((esp_mb * MIB + data_gib * GIB + free_gib * GIB + 3 * MIB) // GIB + 1) * GIB   # whole GiB, as a real disk
    with open(nvme, 'wb') as f: f.truncate(total)
    esp_first = 2048; esp_last = esp_first + esp_mb * MIB // 512 - 1
    d_first = esp_last + 1; d_last = d_first + data_gib * GIB // 512 - 1
    esp = work / 'esp.fat'; esp.write_bytes(b''); os.truncate(esp, esp_mb * MIB)
    assert run(['mkfs.fat', '-F', '32', '-n', 'SYSTEM', str(esp)]).returncode == 0
    for name, data in ESP_FILES.items():
        p = work / 'esp_src' / name; p.parent.mkdir(parents=True, exist_ok=True); p.write_bytes(data)
    r = run(['mcopy', '-s', '-i', str(esp)] + [str(x) for x in sorted((work / 'esp_src').iterdir())] + ['::/']); assert r.returncode == 0, r.stderr
    with open(nvme, 'r+b') as f:
        write_gpt(f, total, [(ESP_GUID, 'EFI system partition', esp_first, esp_last), (MSDATA_GUID, 'Basic data partition', d_first, d_last)])
        f.seek(esp_first * 512); f.write(esp.read_bytes())
        f.seek(d_first * 512); f.write(DATA_MARK[0])
        f.seek((d_last + 1) * 512 - MIB); f.write(DATA_MARK[1])
    esp.unlink(); shutil.rmtree(work / 'esp_src')
    return nvme

def windows_intact(nvme, tag):
    parts = parts_of(nvme)
    ok = 'EFI system partition' in parts and 'Basic data partition' in parts
    check(ok, f'{tag}: the two existing partitions are still in the GPT at the same place')
    if not ok: return
    e, d = parts['EFI system partition'], parts['Basic data partition']
    bad = []
    for name, data in ESP_FILES.items():
        out = work / 'esp_chk'; out.unlink(missing_ok=True)
        r = run(['mcopy', '-n', '-i', f'{nvme}@@{e[0]}', '::' + name, str(out)])
        if r.returncode != 0 or out.read_bytes() != data: bad.append(name)
    check(not bad, f'{tag}: every file of the Windows ESP is unchanged ({", ".join(bad) or "all " + str(len(ESP_FILES))})')
    with open(nvme, 'rb') as f:
        f.seek(d[0]); a = f.read(MIB); f.seek(d[0] + d[1] - MIB); b = f.read(MIB)
    check((a, b) == DATA_MARK, f'{tag}: the Windows data partition is byte-identical (markers at both ends)')

def esp_kernel(nvme):
    out = work / 'k.efi'; out.unlink(missing_ok=True)
    run(['mcopy', '-n', '-i', f'{nvme}@@{parts_of(nvme)["EFI system partition"][0]}', '::EFI/dessert86/BOOTX64.EFI', str(out)])
    return out.read_bytes() if out.exists() else None

stick = work / 'stick.img'
CFG = 'MODE=install\nLOAD_I915=0\nDESSERT_INSTALL_MODE=dualboot\n'
disks = lambda nv: t.nvme(nv, SERIAL)

print('== 1. wrong serial: must cancel and write nothing')
nvme = fresh_nvme()
before = t.gpt(nvme)
with open(nvme, 'rb') as f: head0 = f.read(2 * MIB)
make_stick(stick, CFG)
txt, ok = qemu(stick, disks(nvme), 'wrong-serial', r'Cancelled\. Nothing was written', 600, 'cancel', [nvme])
check('Target Disk: /dev/nvme0n1 (NVMe)' in txt and t.shown(txt, 'Serial') == SERIAL, 'installer picked the NVMe, with its serial')
check('[Unallocated Free Space]' in txt and '[vfat]' in txt, 'partition layout with filesystem types and the free space is shown')
check('mode taken from dessert.cfg: dualboot' in txt, 'dual-boot mode selected')
check(ok, 'cancelled with a wrong serial')
with open(nvme, 'rb') as f: head1 = f.read(2 * MIB)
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
    check(esp_kernel(nvme) == kernel.read_bytes(), 'kernel is at EFI/dessert86/BOOTX64.EFI on the Windows ESP')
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
    check(esp_kernel(nvme) == newer, "the stick's newer kernel is EFI/dessert86/BOOTX64.EFI")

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
nvme = fresh_nvme(free_gib=12, data_gib=12)   # big enough for the installer (24 GB) but under the 21 GB dual-boot needs
before = t.gpt(nvme)
with open(nvme, 'rb') as f: head0 = f.read(2 * MIB)
make_stick(stick, CFG)
txt, ok = qemu(stick, disks(nvme), SERIAL, r'dual-boot needs 21 GB|successfully installed', 600, 'nospace', [nvme])
check(ok and 'dual-boot needs 21 GB' in txt, 'refused for lack of unallocated space')
with open(nvme, 'rb') as f: head1 = f.read(2 * MIB)
check(head0 == head1 and t.gpt(nvme) == before, 'nothing written')

t.finish('ISA_EMU_INSTALLER_DUALBOOT_PASS', keep)
