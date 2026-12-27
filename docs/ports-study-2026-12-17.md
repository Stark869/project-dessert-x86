# Ports study, 2026-12-17

Scope: other Googlebook OS ports on GitHub (204 search results, about 20 new repos cloned or read), the gbOS86 issue
tracker (linuxkid473/gbos-x86: 45 open reports, many from hardware Dessert also targets), Android 17 x86 projects and
driver sources. Every item is judged for **all Intel 6th-gen+ laptops**, not only the Latitude 7320.
Ports already read on 2026-12-06/10/17 (see `HANDOFF.md`, "Ideas from other ports") are not repeated.

## Already in Dessert (no work)

| Finding | Where it came from | Dessert |
|---|---|---|
| Night-light flicker fix | VigneshVijayK/gbos86-nightlight-fix | `dessert_night_light_drop` in `usb/hook.sh` |
| ALC256/ALC257 cold-boot DAC volume | several ports | `usb/audio/gen_config.sh`, `volmax.sh` |
| No sound / black monitor on desktops without a lid (gbOS86 #153, #105) | barmynon, issue 153 | `VIRTUAL_LID=auto` |
| Keyboard backlight resets to 0 (Dell 7420, XPS 9365; gbOS86 #152, #156) | issues | `dessert_kbd_backlight_idc` |
| `install_dualboot.sh` matches LABEL instead of PARTLABEL (gbOS86 #145) | issue | fixed (GPT name lookup) |
| `CONFIG_X86_MSR` (gbOS86 #120) | issue | kernel #71+ |
| Realtek RTL8821C / QCA Rome BT firmware (N100 #118, XPS 9360 #129) | issues | in `usb/firmware` |

## Worth doing (ranked by gen 6+ reach)

Done in update A (2026-12-17, see `HANDOFF.md`): 1, 3 (keyboard only), 4, 7, 8 (logging + opt-in). Left: 2, 5, 6.

1. **Brightness floor.** Slider at 0 sets `intel_backlight` to 0 and the panel goes black (gbOS86 #148, HP Dragonfly).
   It affects any panel whose 0 is "off" (most Intel eDP). Fix: clamp the minimum to about 1% of `max_brightness`
   (an RRO `config_screenBrightnessSettingMinimumFloat`, or a lights-side clamp). Small.
2. **Auto-rotation on every convertible, not only the 7320** (gbOS86 #156 XPS 9365, #163 Yoga 7, #162 Latitude 5300).
   ISH/IIO accelerometers already show up, but `dessert_enable_latitude7320_sensors` is DMI-gated, and so is the
   `config_supportAutoRotation` RRO. Plan: select the sensor HAL and RRO when `chassis_type` is 30/31/32 (tablet,
   convertible, detachable) and a `hid_sensor_accel_3d` IIO device exists; keep the 7320 axis map as the default,
   and add a per-DMI axis table. Medium, and needs a tester per vendor.
3. **Keyboard/touchpad wake from s2idle** (gbOS86 #148; barmynon `wake_on_suspend.sh` for desktops). Set
   `power/wakeup=enabled` on the i8042 serio port and the USB HID/xHCI controllers before suspend. Cheap, broad;
   check battery drain on the 7320 first.
4. **Lid guard for s2idle** (OpenBook `lid_guard`, GPL-2.0). Two upstream behaviours that hit many laptops:
   the ACPI power button sends `KEY_WAKEUP` on every resume, so any wake (EC, USB) lights the panel with the lid shut;
   and `_LID` can read "open" right after resume. Their small module drops the wakeup key while the lid is closed and
   re-reads `_LID`. Small kernel module, our `build_kmods.sh` can carry it. Worth it if night battery drain or
   "screen on in the bag" is reported.
5. **Qualcomm/Killer QCA6174 Bluetooth** (gbOS86 #128, Dell XPS 9360 / Killer 1535, very common on gen 6-8): the BT HAL
   rejects a vendor CommandComplete whose OGF bits the Rome firmware strips. The reporter has a verified binary patch
   for `libbthcihal.dylib.so`, but for build 16833189. Needs porting to 17068098 through `tools/port_build.sh`
   (hash-pinned, never by hand). Medium.
6. **120 Hz panels** (gbOS86 #163): high refresh only after "force peak refresh rate". Look at the display-mode policy
   props (`ro.surface_flinger.*`, `peak_refresh_rate` default) for panels with more than one mode. The Lineage24
   port also needed `ro.surface_flinger.enable_frame_rate_override=true` on Raptor Lake-U to stop a SurfaceFlinger
   abort; we have not seen that abort, so only keep it in mind.
7. **Tremont/BMI guard** (NORD-LABS/gbos-tremont): `tzcnt`/`lzcnt` silently run as `bsf`/`bsr` on CPUs without BMI1/ABM.
   Every CPU with AVX2 has them, so Dessert's AVX2 boot check already blocks this; adding `bmi1`/`abm` to the check is a
   one-line belt-and-braces change.
8. **Battery defaults** (gbOS86 #147): Chrome and the Google app start as "Unrestricted". A default of "Optimized"
   (deviceidle/appops at first boot) saves idle drain on every laptop. Small, but touches Google app defaults; test.

## Looked at, not for us

- **OpenBook** (Mhsbrian, AOSP 17 + GKI + Mesa/NVK): AMD/NVIDIA first, own AOSP build. Only `lid_guard` and its
  `sleep_diag` (s2idle residency report) apply to Intel.
- **gbos86-t2** (Intel Macs with T2, 8th-10th gen): t2linux patch stack (BCE, keyboard/trackpad, Touch Bar). In scope
  by CPU, but a whole platform; only if a T2 Mac owner asks. The i915 patch "discard BIOS framebuffers exceeding
  hardware limits" is generic and may help odd firmwares.
- **SGNight Widevine prebuilt**: the plugin loads, but sessions fail with `ERROR_DRM_NOT_PROVISIONED` (no keybox on a
  PC); L3 is not reachable either. Nothing to gain.
- **googletosh** (NVIDIA through a Debian chroot + virgl): out of scope (Intel iGPU only).
- **gbosamd, gbos86-radeon-vaapi**: AMD only.
- **Sleep Guard** (EC reset when unplugged during lid-closed sleep): Lenovo Googlebook hardware only.
- **DroidGestures, shadow-trackpad-fix**: gesture apps; the user can install them, nothing to bundle.
- **BlissOS / Android-Generic**: newest is Android 15 on kernel 6.1; nothing newer than our 6.18 tree.
- **BE201 on Panther Lake** (iwlwifi): Intel itself points at firmware c101 on kernel 6.19+; our 6.18 driver takes up
  to c99. Stays open until a kernel bump or a backport-iwlwifi core release.

## Reported, not yet understood (need logs)

- N100 (Radxa X4, gbOS86 #118): ALC269VC finds only a line out (`line_outs=1 type:hp`, no speaker). Board may have no
  speaker; needs a report from a Dessert user.
- Wi-Fi drops to ~4 Mbps after resume on BE201/Lunar Lake (gbOS86 #163); toggling fixes it.
- Power button does nothing on Lunar Lake Yoga 7 (gbOS86 #163); check `POWER_BUTTON` mapping on that ACPI device.
- Ambient light sensor not used for auto-brightness (gbOS86 #163); same sensor-HAL gating as item 2.
