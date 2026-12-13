# What else to port: Windows 11 and GitHub (2026-12-10)

Latitude 7320 Detachable (SKU 0A45, BIOS 1.49.0). Windows side: every present device with its driver, the vendor
services and the sleep states, read on this laptop's Windows. Dessert side: NVMe boot 55 (lab 76, kernel #70:
`hw.txt`, `hwdetect.txt`, `sensors.txt`, `power.txt`, `audio.txt`, logcat) and Google build 17068098.

## Already matched (no work)

Wi-Fi AX201, Bluetooth, SoundWire audio (RT711/RT714/RT1316, DMIC), touchscreen, ISH sensors (accelerometer, gyro,
light sensor with auto-brightness), fingerprint (Goodix), cameras (in progress), Intel HID buttons and tablet switch,
Dell WMI hotkeys, charge limit (`CHARGE_LIMIT`, off by default), s2idle sleep (boot 41: 54 cycles), Thunderbolt
(driver loaded), hardware video decoding (Google's `c2.cros-codecs.vaapi` on `iHD`, used for HEVC in boot 55),
Wi-Fi hotspot (Google ships `hostapd`).

## Candidates (most useful first)

| # | What | Windows has | Dessert today | Source to port | Effort |
|---|---|---|---|---|---|
| 1 | **GPS, then LTE data** (Dell DW5821e, Qualcomm X20, USB `413c:81d7`) | Modem, 3 COM ports, Location Sensor | No driver bound; Google's build has no radio or GNSS HAL (its `ueventd.rc` already names `/dev/radio` for `cdc_mbim`) | CapivaOS `modem/` (Apache-2.0): `pc-modemd` (own MBIM/QMI client, GPS start strategies, NMEA), `android.hardware.gnss-service.pc` (AIDL GNSS), `PcModem` NetworkAgent app for data. Kernel: build `cdc_mbim`, `qmi_wwan`, `option`, `usb_wwan` (not in our modules). GPS needs no SIM | Large (GPS alone: medium) **Status 2026-12-10:** drivers (`kernel/dessert_wwan`) and the GPS service (`modem/`, CapivaOS daemon + GNSS HAL) done, QEMU-tested; LTE data not done (needs a platform-signed app). |
| 2 | **Performance / thermal modes** | Intel Dynamic Tuning + Dell modes (cool, quiet, balanced, performance) | `dell_pc` + `platform_profile` loaded but never set; EPP fixed at `balance_performance` | Our side: a `dessert.cfg` key and an Updater-app switch for `platform_profile` and EPP (battery vs AC). Ideas from CapivaOS `power/` (profiles, PL1/PL2, Latitude 7490 power limits) | Small to medium **Status 2026-12-10:** done, `POWER_MODE` (follows Battery Saver), host-tested. |
| 3 | **Speaker tuning** | Waves MaxxAudio + Realtek effects on the speakers | Raw output | Android's own DynamicsProcessing / EQ on the speaker path (curve to be measured), or ViPER4Android x86_64 for Googlebook OS (Demoneiso, new, untested, needs root: KernelSU) | Medium, subjective **Status 2026-12-10:** done via dras `dsp.ini` (`SPEAKER_PROFILE`, not measured on the laptop); Android DynamicsProcessing not needed. |
| 4 | **Pen check** (Wacom AES `WCOM49A5`) | Dell Active Pen service (buttons) | Detected as `Wacom HID 49A5 Pen`; never tested | Boot 55: `wacom` driver bound, Android has it as a STYLUS on the built-in screen (pen, eraser, 2 buttons, pressure, tilt). `logs/boot-N/pen.txt` (2026-12-10) records each stroke for a hand test | Small |

Not worth it: NFC (Broadcom, inside Dell ControlVault, no Linux driver), GNA, Intel AMT/ME services, Dell firmware
updates (Windows keeps doing those).

## GitHub (new since the 2026-12-06 audit)

| Project | Use for us |
|---|---|
| [mateusseiboth/android_device_pc_x86_64](https://github.com/mateusseiboth/android_device_pc_x86_64) (CapivaOS, 528★, Apache-2.0, daily commits) | Modem/GPS stack (#1), power HAL (#2). Its README names our laptop (#162, SoundWire speakers), which already works here |
| [Mhsbrian/OpenBook](https://github.com/Mhsbrian/OpenBook) | AOSP 17 desktop for the ASUS G14 (AMD/NVIDIA); nothing for the 7320 yet |
| [MrGetAccess/dessert86-winbuilder](https://github.com/MrGetAccess/dessert86-winbuilder) | Builds Project Dessert x86 images on Windows from our releases; its libhoudini patch is covered by our libnb |
| [Demoneiso/Viper-FX-RE-x86_64-for-aluminium-os-GoogleBookOS-](https://github.com/Demoneiso/Viper-FX-RE-x86_64-for-aluminium-os-GoogleBookOS-) | Audio effects (#3), untested |
| [barmynon/dessert86-notes](https://github.com/barmynon/dessert86-notes) | Project Dessert x86 test records for the Dell 7070 Micro and ThinkPad X1 Carbon Gen 9 (for the Tested laptops table) |
| [thewraith420/dessert-waydroid](https://github.com/thewraith420/dessert-waydroid), [AlexCalamaro/Alloy](https://github.com/AlexCalamaro/Alloy), [FixItFoundry/googlebook-dualboot](https://github.com/FixItFoundry/googlebook-dualboot) | Other directions (Linux host, apps, Google hardware); nothing to port |
| 16 forks pushed since 2026-12-01 | No stars, nothing new found |
