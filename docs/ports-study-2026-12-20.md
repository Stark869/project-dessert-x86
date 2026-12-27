# Ports study, 2026-12-20

What is new since Dessert's `docs/ports-study-2026-12-19.md`. Read as source only: nothing was built, run or tried on a laptop.

Covered: gbOS86 main, open PRs and issues updated since 12-17; all branches of its 84 forks (301 branches, commit lists of the divergent ones);
CapivaOS (`mateusseiboth`, LineageOS 24 for PCs) commits since 12-14 in the device, drm_hwcomposer, minigbm and Mesa repos, part of its
kernel patch list, and recent issue titles; new GitHub ports. Each item below was checked against Dessert `origin/main` (3938763) and,
for kernel items, the source in the `dessert-ksrc` volume (6.18.21).

## Missing in Dessert, ranked

### Next kernel build

| # | Fix | Helps | Source | Evidence in our tree |
|---|---|---|---|---|
| 1 | Suspend watchdog: warn at 60 s, panic at 120 s | Any laptop whose NVMe stalls in suspend (seen on a Samsung PM9B1) | CapivaOS `a2ccb35` | Ours panics at 25 s, and `hook.sh` turns it on by default; the NVMe driver itself waits 60 s before recovering |
| 2 | Screen no longer lights on wake alarms, charger events or an aborted suspend | Everyone with the lid open, S3 and s2idle | CapivaOS patches 0016, 0038, 0067 (and 0057, false power presses) | `drivers/acpi/button.c` sends KEY_WAKEUP on every resume; our lid guard only covers a closed lid |
| 3 | Touchpad dead after sleep: restore GPIO ownership of IRQ lines | Intel laptops with an I2C touchpad and S3 | CapivaOS patch 0047 | `intel_restore_hostown()` still skips IRQ-only lines |
| 4 | Bluetooth: no suspend during the firmware load | Laptops whose USB loses power in S3 (Latitude 7490, Intel 8265): 22 s resumes, battery drain | CapivaOS patch 0033 | No wakeup source in `hci_sync.c` |
| 5 | Long press on the power button (Intel HID button array) | Laptops with a real 5-button array; the 7320 was solved differently | CapivaOS patch 0059 (PR #405) | Keymap still has 0xCE as a whole keystroke and 0xCF ignored |
| 6 | Hide a broken RDRAND from apps | AMD Athlon/Ryzen with a failing RDRAND (HP 14s, Athlon 3150U): keystore boot loop | CapivaOS patch 0050 | `rdrand.c` clears only the kernel's own flag |
| 7 | CPU microcode at boot | Intel and AMD laptops with an old BIOS | CapivaOS `fd270c3` | `CONFIG_MICROCODE=y`, but no microcode is shipped. Our initramfs is built in, so it needs `CONFIG_EXTRA_FIRMWARE`. Download needed |

Two one-line crash fixes can ride along, both missing in our source: CapivaOS patch 0010 (HD-audio event on a codec without a driver: panic when
rebooting early) and 0045 (upstream e7ba638b8116, AMD external monitors: do not close DDC pins the AUX channel owns). Patch 0044 is not
for us: it repairs a newer amdgpu change that 6.18 does not have.

### Scripts and patched libraries

| # | Fix | Helps | Source | Evidence in our tree |
|---|---|---|---|---|
| 8 | Arrow Lake-H graphics (`8086:7d51`) | Core Ultra 200H laptops: the Vulkan driver crashes today | gbOS86 issue 174, working on an LG Gram Pro 16 | Google's minigbm, and both our patched copies, still have the old id mask (`0x100200021`). Offsets match the issue: gralloc 0xf62e, 0x14ea5; libgbm 0x1362e, 0x18ea5. Also needs `xe.force_probe=7d51 i915.force_probe=!7d51` and overlays plus colour pipeline off |
| 9 | Fn keys named from systemd's keyboard list (brightness, mic mute) | Many HP, Dell, Lenovo, Acer laptops whose Fn keys do nothing | CapivaOS `ec6c0e4` (`pc-keymap.c`; hwdb is LGPL-2.1+) | No scancode remapping anywhere |
| 10 | Airplane, Wi-Fi and Bluetooth keys | Laptops with a wireless key | CapivaOS `4b05fb0` | `RFKILL_INPUT` is off on purpose, so the key does nothing |
| 11 | Keyboard light turned off on each key press: cover every maker | ASUS, HP, Lenovo IdeaPad, Samsung... without a light sensor | gbOS86 PR 175 | `dessert_kbd_light_owner` hands only `dell::` and `tpacpi::` to the laptop; the rest still go to Android |
| 12 | Virtual lid on all-in-ones with an eDP panel | All-in-ones without sound | gbOS86 PR 142, `cfe100c` | Auto mode returns as soon as it sees eDP, LVDS or DSI |
| 13 | AMD adaptive backlight on battery (`panel_power_savings` = 3) | Battery life on Ryzen laptops with an LCD | CapivaOS `7a01d6a` | The kernel has the file, nothing writes it. Shifts contrast on bright content: make it an option |
| 14 | USB Wi-Fi sticks that start as a CD drive | Realtek RTL8821CU sticks | CapivaOS `cecf79e` | Driver is built, no mode switch |

Order: 1 first (our own setting can freeze a laptop that would have recovered), then 8, 2, 11 and 9.

## Still open from the 12-18 study

Wi-Fi reconnect after sleep, AMD hardware video decoding (radeonsi VA-API), a real amdgpu minigbm backend.

## WCN6855 Bluetooth on AMD: worth a look

sherazp995 `e4abf61` hides "LE Read Buffer Size v2" from the Bluetooth HAL on controllers without LE ISO. Their note says it was tested on a
ThinkPad X13 Gen 2 AMD. Neither gbOS86 main nor Dessert has it. Take it when a report shows WCN6855 Bluetooth failing.

## Already in Dessert, or not needed

- RADV crash in ANGLE games (CapivaOS #429): our Mesa pin already has the upstream fix (f7a95102).
- Brightness floor, webcam as front camera, Cronet BoringSSL, FocalTech 6553, `CROS_EC_ISHTP`, UFS, HDA verbs/pins.
- Android wakeup reasons: already in our kernel source.
- Surface Aggregator GPIO race: our pinctrl is built in, so the order is right.
- PCIe ASPM freezes on battery (CapivaOS #410): we only change ASPM for ath11k.
- AMD overlay planes hanging Panel Replay panels: our AMD settings already keep overlays off.

## Read, nothing to take

- Kalpa0448 MateBook 14s: Conexant speaker fix (codec verbs + legacy HDA). Keep for a MateBook 14s report.
- bexino HONOR MagicBook 14 2026: ACPI table override + `i8042.dumbkbd=1`, known since 12-17.
- googlebook-nabu 1.5.3: fixes an ARM audio HAL we do not use.
- CapivaOS Wi-Fi scan retries, lid/monitor switching, health alarm: patches to AOSP code that Google ships closed here.
- Most fork-only branches are CI workflows, single-device profiles or already-ported PRs.
