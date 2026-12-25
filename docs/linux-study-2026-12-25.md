# Linux study, 2026-12-25

What Linux has that kernel #110 (6.18.39) does not. Read and dry-run only: **nothing here was compiled or tried on a laptop.**
Sources: Google's `kernel/common`, linux-6.18.y up to 6.18.71, mainline v6.18 to v7.4. "Applies" means the patch fits the source, no more.

## 1. Move to Google's `android17-6.18-lts` branch (first)

We follow `android17-6.18`. On 12-23 it was still 6.18.39, 9 commits after our base `88a193e1`. Google merges the stable releases into a
second branch, `android17-6.18-lts`: head `8591b9b1` (12-22) = **6.18.70**.

- 14,082 commits ahead (merges left out); 5,191 touch files our kernel builds, 739 of those name a crash, leak, race or overflow.
- Among them: about 50 i915, 240 amdgpu, 90 Bluetooth driver, 25 Thunderbolt, 118 HD-audio, 78 ACPI commits; ext4 deadlocks, an f2fs data loss.
- 6.18.71 (337 commits) is not in it yet.

Dry run of our patches on that head, as `build_kernel.sh` applies them:

| Result | Patches |
|---|---|
| Fit | isa_emu, ashmem, the colour scripts, SELinux, KernelSU, surface, max98390, ov02c10, bt_fixes, qca, sdw_link_skip, ipu_bridge_skip, int3472 log, capiva 0002-0006 and 0009-0017, stable 0012-0015 |
| Already included, drop | capiva 0008, stable 0001-0011, 0018, 0019 |
| Need adjusting (10) | `alc269_infinix_inbook_x3`, `sdw_sl7`, `upstream_fixes` (btrtl), `camera_7320` (ov8856), `dell5290_camera`, `hp1012_rear_camera`, capiva 0001 (ACPI button) and 0007 (HDA), stable 0016 and 0017 (HDCP) |

The dock crash fix (stable 0013-0016) is still needed there. Not checked: our out-of-tree modules (NTFS, camera, torch, ...) and the config.

## 2. Hardware that mainline supports and 6.18 does not

| What | Who gets it | State |
|---|---|---|
| **MediaTek MT7902 Wi-Fi** (14c3:7902) and its Bluetooth ids | Cheaper laptops; no Wi-Fi in Dessert today. **We already ship the firmware, the driver does not know the chip** | 12 of 15 commits apply; the irq_map commit and its follow-up need work |
| **MediaTek MT7927 Wi-Fi** | New high-end AMD laptops and boards; firmware also shipped | 13 of 18 apply; the PCIe part needs work |
| **Intel Wi-Fi core 100-102** (3 commits) | Panther Lake with BE211-type cards: we ship `sc-a0-wh-b0-101`, the driver stops at 99 | Apply; risk for BE200/BE201, which would also load newer firmware |
| **Intel CVS camera chip** (`drivers/media/i2c/cvs`) | Newer Core Ultra laptops whose camera sits behind it | Driver applies; its ipu-bridge part needs work |
| **Camera sensors IMX471, OV05C10** | ThinkPad X1 Carbon G14 and others | All 13 apply; Google's camera HAL also needs tuning for them |
| Upside-down camera quirks | Galaxy Book3/5 Pro, Dell XPS/Premium, Surface Pro 9, Lenovo X9 | 17 of 30 ipu-bridge commits apply, the DMI ones mostly do not |
| Sound: mute lights, headset mics, silent speakers | HP, Lenovo, Acer, ASUS and others | HDA 79 of 142, AMD microphone table 45 of 49, SoundWire 15 of 19 apply |
| Charge limit for Acer (new driver) | Acer laptops | Applies; the Lenovo, IdeaPad and HP ones do not |
| Small laptop quirks (hotkeys, tablet mode, touchpads, sleep) | HP, MSI, ASUS, Dell, Acer, LG | platform 35 of 46, HID/input 18 of 29 apply |

No laptop in the reports we have received has an MT7902, an MT7927 or a CVS camera.

## 3. Left out

Server, Arm and test-only drivers; Nova Lake and unreleased AMD graphics; Wi-Fi HaLow, NXP IW61x; RTL8922D (large); amdgpu features.

## Suggested order

1. Rebase on `android17-6.18-lts`, adjust the 10 patches, run every QEMU test, SELinux blocking included. Release it alone, so a new fault can be traced.
2. MT7902, then the quirk tables (they only affect the laptops they name).
3. CVS and new sensors, MT7927, Intel Wi-Fi core: when someone with such a laptop can test.
