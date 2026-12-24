# Secure Boot: starting Project Dessert x86 with Secure Boot left on

Most laptops can simply turn Secure Boot off. Some cannot: the BIOS has a setup password nobody knows (common on second-hand
business laptops), or company policy keeps Secure Boot on. Since kernel #88 Project Dessert x86 starts on those too, with Secure
Boot on, through the mechanism Linux distributions use: a **shim** signed by Microsoft, and a **Machine Owner Key (MOK)** that you
enrol once at the first start. No BIOS password is needed and nothing is bypassed.

The method and the key finding (shim 16 refuses a kernel without a `.sbat` section) come from NoahBLW's work for gbOS86
(linuxkid473/gbos-x86 issue 107, tested on an HP ProBook 650 G8 with a locked BIOS).

## What you do once

**The key file is `EFI/BOOT/DESSERT_MOK.cer`, on the stick's small partition named `EFI`** (not the big `DESSERT` one).

1. Boot the stick (F12 on Dell, F9 on HP, F12/F2/Esc elsewhere).
2. The first time, shim shows **`Verification failed: (0x1A) Security Violation`**: press **Enter**.
   This is expected, not a fault. Don't turn Secure Boot off because of it: a Windows with BitLocker or device encryption can then ask for
   its recovery key at the next start.
3. **`Shim UEFI key management`** appears with a 10-second countdown: press a key.
4. Choose **Enroll key from disk**, then open, one after the other:
   1. the volume named **`EFI`** (the laptop's own disk may be listed too; if there is no `EFI/BOOT/DESSERT_MOK.cer` in it, go back and
      pick another)
   2. **`EFI/`**
   3. **`BOOT/`**
   4. **`DESSERT_MOK.cer`**
5. **Continue** → **Yes** → **Reboot**.

That is all. The key is kept in the firmware (the `MokList` variable), not on the stick or the disk, so every later start of the
stick, an installed system and every update's kernel start without asking again. Check the key before enrolling it if you like:
its SHA-256 fingerprint is
`3B:44:EC:A5:01:83:3A:EF:DE:22:05:72:29:74:A1:E4:65:5A:1A:B5:70:85:F3:FC:77:C8:53:9A:30:2C:92:7E`.

**What enrolling means:** your laptop will then start anything signed with Project Dessert x86's key, as it already starts anything
Microsoft signed. Remove the key again with `mokutil --delete` from Linux, or by turning Secure Boot off.

**When it cannot work:** some new "Secured-core" laptops do not trust Microsoft's third-party certificate (UEFI CA 2011) by default.
Their firmware refuses shim itself (no Security Violation screen from shim, just the firmware's own refusal). Those need the BIOS
setting "Allow Microsoft 3rd party UEFI CA", which a locked BIOS does not allow.

## What is on the stick

| File (stick's EFI partition) | What it is |
|---|---|
| `EFI/BOOT/BOOTX64.EFI` | shim 16.1 from Fedora (`shim-x64-16.1-7`), signed by Microsoft; the firmware starts it |
| `EFI/BOOT/grubx64.efi` | the Project Dessert x86 kernel, with a `.sbat` section and signed with the project's MOK; shim starts it |
| `EFI/BOOT/mmx64.efi` | MokManager, where you enrol the key |
| `EFI/BOOT/DESSERT_MOK.cer` | the project's certificate, the key you enrol (some sticks also have a copy at the top) |

With Secure Boot off shim starts the kernel without checking anything, so the same stick works everywhere, as Ubuntu's and Fedora's do.

## Installing

`install.sh` reads the firmware's `SecureBoot` variable. With Secure Boot **on**, the kernel's folder on the internal EFI partition
(`EFI/BOOT` for a clean install, `EFI/dessert86` for a dual boot) gets the same chain: `BOOTX64.EFI` = shim, `grubx64.efi` =
kernel, `mmx64.efi`, `DESSERT_MOK.cer`. The boot entries keep pointing at `BOOTX64.EFI`. With Secure Boot **off** the kernel is
installed alone as `BOOTX64.EFI`, as before. `SECURE_BOOT=1` in `dessert.cfg` always installs the chain (to turn Secure Boot on
later), `SECURE_BOOT=0` never does. An Update (menu 1) keeps an install's chain and refreshes it.

**Dual boot with Windows:** the rEFInd startup menu works with Secure Boot on. `usb/refind/refind_x64.efi` is signed with the project's
MOK, and `Setup-Boot-Menu.bat` starts it through shim when Secure Boot is on:

| File (internal EFI partition) | What it is |
|---|---|
| `EFI/refind/shimx64.efi` | shim, copied from `EFI/dessert86/BOOTX64.EFI`; the "rEFInd" boot entry points here |
| `EFI/refind/grubx64.efi` | rEFInd (a copy of `refind_x64.efi`, under the name shim starts) |
| `EFI/refind/mmx64.efi`, `DESSERT_MOK.cer` | MokManager and the certificate, for a laptop that has not enrolled the key yet |

rEFInd checks what it starts: Windows with the firmware's keys, Project Dessert x86 with the MOK; a kernel without a valid signature is
refused. The script changes nothing if the install has no shim chain or if the `refind` folder next to it has an rEFInd without the
project's signature (an older stick): boot a newer stick with Secure Boot on, choose Update, and run it again. System updates do not carry
rEFInd, only sticks do.

**BitLocker:** Windows measures how it was started, and through shim and rEFInd BitLocker could ask for the recovery key. When BitLocker
(or device encryption) protects C:, the script therefore writes `firmware_bootnum NNNN # BitLocker` instead of `loader ...` in the Windows
entry of `refind.conf`: picking Windows restarts the laptop once into Windows' own boot entry, so Windows starts as if rEFInd were not
there. Run the script again after turning BitLocker on or off, or if Windows' boot entry gets another number.

A dual boot with Linux gets a GRUB entry that loads `grubx64.efi`; a distribution's shim-signed GRUB checks
it through shim.

## Updates

System updates ship the kernel as before (`files/EFI/BOOTX64.EFI` in the bundle). `sysupdate.sh` writes it to `grubx64.efi` when
the folder holds the chain (`grubx64.efi` or `mmx64.efi` there, `su_kfile`), never over shim, with the same journal, power-cut undo
and rollback as for `BOOTX64.EFI`.

## For the maintainer: building and signing

- `kernel/build_kernel.sh` builds the kernel with `CONFIG_EFI_SBAT_FILE` = `kernel/sbat.csv` (the kernel's own `.sbat` support; no
  `objcopy`), then signs `usb/out/BOOTX64.EFI` with `tools/secureboot/sign_kernel.sh` before the module build ID is taken. The
  signed file is what images and updates ship. A signed kernel boots exactly as before with Secure Boot off.
- The key: `~/.config/dessert86/secureboot/MOK.key` + `MOK.crt` (made 2026-12-18, RSA-2048, valid to 2046). **Never commit it; back
  it up.** Losing it means every Secure Boot laptop has to enrol a new certificate. `usb/secureboot/DESSERT_MOK.cer` is its public
  half; `sign_kernel.sh` refuses a key that does not match it. Without the key (someone else's build) the kernel stays unsigned:
  sign it with your own MOK (`sbsign`) and enrol that instead.
- `sh tools/secureboot/sign_kernel.sh --check usb/out/BOOTX64.EFI` checks `.sbat` and the signature.
- rEFInd: `tools/fetch_refind.sh` signs it after the download (its own `.sbat` section stays, its author's signature is replaced). A new
  signature differs every time (it holds the date), so commit the signed file; `pe_unsigned.py` shows that only the signature changed.
- Tools run in the `dessert-secureboot` image: `docker build -t dessert-secureboot tools/secureboot`.
- shim: `tools/secureboot/fetch_shim.sh` (pinned rpm and file hashes; see `usb/secureboot/README.txt`). A shim revoked by a future
  SBAT update needs a newer Fedora shim here and on installed laptops.
- Images: `make_dessert86_image.sh` and `build_windows.py` put the chain on the EFI partition and `dessert/secureboot/` (for
  install.sh). `SECURE_BOOT_STICK=0` builds the old layout (kernel alone).

## Tests

- `tools/secureboot/test_secureboot_qemu.sh` (QEMU + OVMF with Microsoft's keys): Secure Boot on with the key in MokList, shim checks
  `.sbat` and the signature and the kernel runs; without the key, and with an unsigned kernel, shim refuses; Secure Boot off, shim
  starts the kernel. "The kernel runs" = QEMU's instruction pointer is a kernel address. `SECUREBOOT_QEMU_TEST_PASS`.
- `tools/secureboot/test_refind_qemu.sh`: the dual-boot menu in QEMU: shim -> rEFInd -> Project Dessert x86 (the kernel runs) and ->
  Windows' boot manager (this PC's, under WSL; same screen as when started directly), the BitLocker restart, unsigned kernel refused, key not
  enrolled, Secure Boot off with and without shim. `REFIND_QEMU_TEST_PASS`. Not covered: a real Windows start and BitLocker itself.
- `tools/test_boot_menu.sh`: `Setup-Boot-Menu.bat`'s helpers in Windows PowerShell (WSL) with a fake UEFI variable store.
- `tools/test_secureboot_install.sh`: install.sh's chain on/off, plain → chain → plain, the stick's kernel lookup.
- `tools/test_system_update.sh`: kernel updates, rollback and power cuts on a chain install.
