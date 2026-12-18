# Ports study, 2026-12-18

Follow-up to `ports-study-2026-12-17.md` and `gbos-prs-2026-12-17.md`; only what is new since then. Scope: gbOS86
(linuxkid473/gbos-x86) main, open PRs, issues #162-#170, its 82 forks (every branch of the 16 pushed since 12-10 compared
with gbOS86 main), a GitHub search (12 queries, 288 repos, the ones pushed since 12-01 and not named in our docs read),
gbos86.com/hardware and a web search (no Reddit/XDA threads found). Judged for all Intel 6th-gen+ laptops.

## Worth doing

1. **ChromeOS EC sensors: auto-rotation and lid angle on Chromebook convertibles** (gbOS86 #168, Galaxy Chromebook 2
   "Nightfury", MrChromebox firmware; tested on hardware by the reporter). Dessert already has `CHROME_PLATFORMS=y`,
   `CROS_EC`, `CROS_EC_LPC`, `CHROMEOS_TBMC` (tablet-mode switch) and `CROS_KBD_LED_BACKLIGHT`. Missing: `MFD_CROS_EC_DEV`,
   `CROS_EC_SENSORHUB`, `IIO_CROS_EC_SENSORS_CORE`, `IIO_CROS_EC_SENSORS`, `IIO_CROS_EC_SENSORS_LID_ANGLE` (modules).
   Google's stock `sensors@2.1-Desktop-IIO-Subhal` already accepts the `cros-ec-accel`/`cros-ec-gyro`/`cros-ec-lid-angle`
   IIO names, so no sensor HAL is needed; the hook only has to apply the auto-rotation RRO (`config_supportAutoRotation`)
   when an IIO device named `cros-ec-accel` exists. Their IDC rewrite for the keyboard backlight (nested path
   `GOOG0004:00/GOOG0002:00`) should be checked against `dessert_kbd_backlight_idc`. Likely helps #162 (Latitude 5300
   2-in-1 Chromebook) and other Chromebook convertibles. Next kernel rebuild + a small hook step. Small.
2. **Intel Wi-Fi slow after sleep** (gbOS86 #163: BE201 at ~4 Mbps after resume; gbos86.com: ThinkPad T480 "Wi-Fi must be
   toggled after sleep"). Listed 12-17 as "needs logs"; n0white `7ee1211` (Surface Laptop 7, BE201/iwlmld) fixes it by
   disconnecting `wlan0` once after an s2idle resume (wpa_supplicant reconnects) and keeping `iw ... power_save off` while
   awake. Dessert does `power_save off` only for ath11k (`usb/hook.sh`, the `_aw_` block). A resume watcher for
   iwlwifi/iwlmld would cover gen 6+ Intel Wi-Fi; check standby drain on the 7320 first, and only reconnect when the
   resume really happened (`/sys/power/suspend_stats/success` changed). Small.

## Already in Dessert (no work)

- #169 / arunvasudevany (Chromebook EC keyboard backlight): `CHROME_PLATFORMS=y` since kernel #84.
- #166 (ASUS Vivobook 15 X1502ZA, keyboard backlight turns off on a key press): same cause as #152/#156;
  `dessert_kbd_backlight_idc` handles every `*::kbd_backlight` LED, `asus::kbd_backlight` included.
- gbOS86 main since 12-12: `mrvl/*.bin` Marvell Wi-Fi firmware (Dessert has it), update-key rotation and Updater install
  changes (gbOS86-only).
- Forks bexino, Dusteh, arunvasudevany: all their branches are the PRs ported on 12-17 (`gbos-prs-2026-12-17.md`).
- n0white: read in `audit-2026-12-15.md` (location for Twilight, Screen Recorder audio, Surface sleep work); only item 2
  above is new.

## Open, not for code yet

- #167: "hide boot messages" (seamless boot). The quiet-boot recipe from zakkyhidayat (`quiet loglevel=1
  vt.global_cursor_default=0`) is in `gbos-x86/docs/other-ports-2026-12-17.md`; Dessert's built-in cmdline has
  `loglevel=4`. Would cost us the on-screen errors users photograph; could be a `dessert.cfg` option.
- jabirking-ux/gbOS86-Next: chainloads the kernel through GRUB on boards that hang on direct EFI stub boot (Gigabyte
  B560M desktop). No laptop report of that hang; keep in mind if one comes.
- #170 (Lenovo Yoga Slim 7i Carbon 82EV, i7-1165G7) and #155 (Yoga Slim 6i 14IRH8, i5-13500H): "works" reports, nothing to fix.

## Looked at, not for us

whatmode/gbos-x86-deck (Steam Deck, AMD), Devilmaycry123456/Googlebook-Ruby-PC (Ryzen + RTX), kesali builders (AMD /
Broadwell), theJetsetlife/googlebook-android-ps4, Whiteman777/xun-googlebook-port and other ARM tablets,
TangYani2024/GooglebookOS-Agent-Kit (rooted chroot workstation), chrometechhype/gbos-maker (Windows GUI builder for
gbOS86), wajidahmed20705-lab (GitHub Actions build), menacing-aura YAHIKO device profile, and apps a user installs
themselves (Wayfinder file manager, bentobar, palette-launcher).
