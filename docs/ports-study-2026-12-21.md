# Ports study, 2026-12-21

What is new since `docs/ports-study-2026-12-20.md`. Read as source and logs only: nothing was built or tried on a laptop.

Covered: gbOS86 main, PRs and issues updated since 12-19; its forks pushed since 12-20 (two); CapivaOS repos pushed since 12-19
and its issues; the local KeyMint clones (OhMyKeymint, CustomMyKeymint); AOSP `kernel/common` android17-6.18 from our pin
(`3938c8d9`, 2026-09-09, 6.18.21) to the branch head (`88a193e1`, 2026-12-21, 6.18.39). Checked against Dessert `origin/main`.

## 1. Touchpad and keyboard files never installed (bug in Dessert, confirmed)

init's `copy` refuses a source file that is group- or world-writable, and every file on the FAT DESSERT partition is
("Skipping insecure file"). `hook.sh` installs three files that way at post-fs-data:

| File | Effect when it fails | Seen failing |
|---|---|---|
| `Vendor_<vid>_Product_<pid>.idc` for each non-USB touchpad (`TOUCHPAD_FLICK`, on by default) | Android keeps its gesture defaults: the flick fix never applied on any laptop | report bb527efb (boot-10, #86, Synaptics 06cb:cd97) |
| `surface/Vendor_045e_Product_0c9f.idc` | Surface precision touchpad without its IDC; on every other laptop a failed command per boot | 13 boot logs, last report 60821991 (boot-111, #96) |
| `AT_Translated_Set_2_keyboard.kl` (`KEYBOARD_WAKE`) | Keyboard wake layout not installed | same pattern, not yet seen in a log |

Fix (as in jprorikon/gbos-x86-dragonfly-chromebook `3ec7062`): emit an init `write DEST <content>` line instead, content unquoted
with `\n` and `\ ` escapes (init's tokenizer expands them outside quotes), then chown/chmod as now. Scripts only: ships as an update.

## 2. Kernel: android17-6.18 is 18 stable releases ahead

6279 commits between our pin and the head, 631 with laptop-relevant subjects: PCI/x86 core 112, amdgpu/display 102, Wi-Fi 72,
ACPI/PM/thermal/cpufreq 70, USB/Thunderbolt/Type-C 61, HDA/SOF 59, platform/x86 + ChromeOS 54, i915 44, NVMe 22, input/HID 15,
Bluetooth 6. Examples: nvme-pci use-after-free in `nvme_free_host_mem()` and a missed admin doorbell write, three btusb
use-after-free/leak fixes, `intel-hid` NULL ACPI handle check, iwlwifi mld/mvm fixes, i915 TTM purge UAF, UCSI work cancelled on
suspend, Synaptics SMBus for the ThinkPad E490 (LEN2058), HDA quirks for Samsung Galaxy Book2 Pro 360 / Book5 360 and many HP and
Lenovo models, AMD s2idle quirk for the ThinkPad L14 Gen3.

Taking them one by one is not practical. Rebasing to the head (kernel #97) means re-applying our patch sets (capiva, surface,
ov02c10, max98390, dell5290, upstream_fixes), KernelSU, the out-of-tree modules and the camera pack, then QEMU tests before a release.

## 3. Chromebooks on stock firmware (Dragonfly fork, optional)

jprorikon/gbos-x86-dragonfly-chromebook, 2026-12-21: `cros_ec_keyb` tablet switch (`KEYBOARD_CROS_EC` is off in #96), Type-C DP alt
mode (`INTEL_PMC_MUX` absent, `INTEL_SCU_PLATFORM` off), a fingerprint HAL for the ChromeOS fingerprint MCU (`/dev/cros_fp`,
`CROS_EC_SPI` off in #96), ChromeOS gesture settings for ELAN haptic touchpads, a KERN-A boot path for depthcharge. Worth taking
with the kernel rebase if Dessert targets Chromebooks without UEFI firmware.

## Already in Dessert, or nothing to take

- gbOS86 #176 (ELAN PS/2 and SMBus): `MOUSE_PS2_ELANTECH`, `MOUSE_ELAN_I2C_SMBUS` are REQUIRED in `configure_whl.py`.
- gbOS86 #167 (hide boot messages): `LEGACY_BOOT_SCREEN=0` (update 202612211059).
- gbOS86 #156 (XPS 13 9365 auto-rotation): `dessert_sensor_hal_device` takes any chassis 30/31/32 with ISH; keyboard light: done in 202612201024.
- gbOS86 #153, #133 (no sound without a lid): Dessert's virtual lid (`VIRTUAL_LID=auto`).
- gbOS86 commits since 12-19 (Cronet BoringSSL, release workflow): already in Dessert.
- CapivaOS: only libcamera work (their own build; Dessert uses Google's camera HAL). Device repo unchanged since 12-19.
- KeyMint clones: dependency bumps only.
