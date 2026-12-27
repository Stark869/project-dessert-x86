# Ports study, 2026-12-18 (redrafted for Intel 6th-gen+ and AMD Ryzen)

Follow-up to `ports-study-2026-12-17.md` and `gbos-prs-2026-12-17.md`; only what is new since then, plus the AMD items earlier
studies set aside as out of scope (Dessert now supports AMD). Scope: gbOS86 (linuxkid473/gbos-x86) main, open PRs, issues
#162-#170 and its open AMD issues, its 82 forks (every branch of the 16 pushed since 12-10 compared with gbOS86 main), a GitHub
search (12 queries, 288 repos; the ones pushed since 12-01 and not named in our docs read), the AMD ports (project-churro,
fukayatti, gbosamd, gbos86-radeon-vaapi), gbos86.com/hardware and a web search (no Reddit/XDA threads found).
AMD options were checked against the config embedded in kernel #88 (`tools/extract_ikconfig.py usb/out/BOOTX64.EFI`). The first draft
read `/build/out/.config` in the `gbos-ksrc` volume, which is gbOS86's old build (#72), and wrongly listed `LENOVO_YMC` and the
ChromeOS EC hub as missing; corrected below. **Items 1 and 2 are in kernel #89** (`kernel/configure_whl.py`, HANDOFF).

## Already in Dessert for AMD (no work)

amdgpu + RADV with 2 graphics queues and Vulkan 1.4 (release `radv-r1`, Skia on Vulkan via `GPU_UI`), the gralloc/libgbm amdgpu
backends, RADV TMZ fix, AMD eDP sRGB, `AMD_PMC` (S0i3), `PINCTRL_AMD=y`, `X86_AMD_PSTATE=y`, ACP digital mics (Renoir, ACP6x,
ACP 6.3, ACP 7.x legacy PDM), Houdini/NDK translation choice on AMD CPUs, MediaTek MT7921/MT7925 and Realtek rtw88/rtw89 Wi-Fi,
the btrtl NULL-deref fix (fukayatti), HDMI audio card naming on AMD.

## Worth doing, ranked by reach

1. **AMD kernel drivers missing from #88** (one kernel rebuild, all modules except where noted; each binds by ACPI/PCI id, so
   nothing changes on Intel):
   - `X86_AMD_PLATFORM_DEVICE=y` (bool): the ACPI glue that gives the AMD I2C controllers (`AMDI0010`) and UARTs their clocks.
     Likely cause of "built-in touchpad absent" on the MSI Modern 15 B7M (Ryzen 5 7530U, `docs/technical.md`); most Ryzen
     laptops have I2C-HID touchpads. Check on the next AMD report: `AMDI0010` bound to `i2c_designware`, touchpad in `getevent`.
   - `AMD_SFH_HID`: the AMD Sensor Fusion Hub (accelerometer, gyro, light sensor, lid angle) on Ryzen 2-in-1s (Yoga 6/7 AMD,
     HP Envy x360 AMD, ...). Without it AMD convertibles have no rotation and no auto-brightness. It feeds the same
     `hid-sensor-*` IIO drivers as Intel ISH, so the convertible sensor work (ports-study 12-17, item 2) covers both.
   - `SENSORS_K10TEMP`: CPU temperature on Ryzen, for the thermal HAL and Toolbox diagnostics (Intel has coretemp).
   - `I2C_PIIX4`: the AMD SMBus controller (touchpads with an SMBus side channel, SPD).
   - `AMD_WBRF=y` (bool): amdgpu/Wi-Fi band coordination (Churro builds it in), avoids Wi-Fi interference on Ryzen 7000+.
   - `SOUNDWIRE_AMD` + `SND_SOC_SOF_AMD_TOPLEVEL`/ACP63/ACP70 SOF: newer Ryzen laptops (ACP 6.3/7.x) with SoundWire codecs
     (Realtek rt711/rt1316/rt722, same as Intel). Medium: needs SOF AMD firmware/topologies from linux-firmware and a HAL
     config like the Intel SoundWire one. Only with a tester.
   - Not needed: `AMD_PMF` (needs AMD TEE + `CRYPTO_DEV_CCP`), `AMD_IOMMU`, SI/CIK GPUs (pre-Ryzen APUs lack AVX2).
2. **ChromeOS EC sensors: auto-rotation and lid angle on Chromebook convertibles** (gbOS86 #168, Galaxy Chromebook 2
   "Nightfury", MrChromebox firmware; tested on hardware by the reporter). Intel and AMD Chromebooks alike. Dessert already has
   `CHROME_PLATFORMS=y`, `CROS_EC`, `CROS_EC_LPC`, `MFD_CROS_EC_DEV`, `CROS_EC_SENSORHUB`, `CHROMEOS_TBMC` and
   `CROS_KBD_LED_BACKLIGHT`. Missing: `IIO_CROS_EC_SENSORS_CORE`, `IIO_CROS_EC_SENSORS`, `IIO_CROS_EC_SENSORS_LID_ANGLE`
   (and `CROS_EC_ISHTP` for Chromebooks whose EC sensors sit behind Intel's ISH). Google's stock
   `sensors@2.1-Desktop-IIO-Subhal` already accepts the `cros-ec-*` IIO names; the hook only applies the auto-rotation RRO
   when an IIO device named `cros-ec-accel` exists. Likely helps #162 (Latitude 5300 Chromebook). Small.
3. **Lenovo Yoga tent mode** (gbOS86 #163, Yoga 7 2-in-1 14ILL10): tablet mode only fires folded flat at 360°, the keyboard
   stays on in tent mode. `LENOVO_YMC` (Lenovo's WMI "Yoga Mode Control", which reports tent as tablet) is already a module
   in #88, so this is not a missing driver: needs a Yoga's hwdetect/kmsg to see whether `lenovo-ymc` binds and what it sends.
4. **Wi-Fi slow after sleep** (gbOS86 #163: Intel BE201 at ~4 Mbps after resume; gbos86.com: ThinkPad T480 "Wi-Fi must be
   toggled after sleep"). n0white `7ee1211` (Surface Laptop 7, iwlmld) disconnects `wlan0` once after an s2idle resume
   (wpa_supplicant reconnects) and keeps `iw ... power_save off` while awake. Dessert does `power_save off` only for ath11k
   (`usb/hook.sh`, the `_aw_` block). Generalise it to every Wi-Fi driver (iwlwifi/iwlmld, mt7921/mt7925 and rtw89 on AMD
   laptops have the same power-save slowdowns), reconnecting only when a resume really happened
   (`/sys/power/suspend_stats/success` changed). Check standby drain on the 7320 first. Small.
5. **Hardware video decode on AMD: radeonsi VA-API** (Churro item 3; aaru06-droid/gbos86-radeon-vaapi has a GitHub Actions
   recipe that cross-builds Mesa radeonsi `*_drv_video.so` with the NDK, three green runs on 12-06, no hardware report). Today
   AMD decodes video on the CPU, the camera HAL's VA-API is off and Photos cannot open HEVC (MSI Modern 15 B7M). Build it with
   `tools/radv-android/build.sh`'s Mesa pin as a `radv-rN`-style release, bind it as `/vendor/lib64/dri/radeonsi_drv_video.so`
   and point `LIBVA_DRIVER_NAME` at it when amdgpu is bound. Medium; needs an AMD tester.
6. **minigbm with a real amdgpu backend** (Churro item 4): VRAM/GTT placement, 256-byte pitch, NV12/P010 scanout, choice of
   the panel's GPU on APU + dGPU. Ours renames the dumb backend (`tools/patch_gralloc_amdgpu.py`), needs an offset patch per
   Google build, and may explain the "pointer renders as a red square" on the MSI. Large; only after 5.
7. **Installer EFI label fallback** (gbosamd, reviewed in gbOS86 #72): `internal_efi()` in `usb/install.sh` falls back to
   `findfs LABEL=EFI`, which can return the stick's own ESP when the internal disk's ESP lacks the EFI type GUID. Limit the
   label fallback to partitions on the target disk. Small, any laptop.

## Already in Dessert (no work)

- #169 / arunvasudevany (Chromebook EC keyboard backlight): `CHROME_PLATFORMS=y` since kernel #84.
- #166 (ASUS Vivobook 15 X1502ZA, keyboard backlight turns off on a key press): same cause as #152/#156;
  `dessert_kbd_backlight_idc` handles every `*::kbd_backlight` LED, `asus::kbd_backlight` included.
- gbOS86 main since 12-12: `mrvl/*.bin` Marvell Wi-Fi firmware (Dessert has it), update-key rotation and Updater install
  changes (gbOS86-only).
- Forks bexino, Dusteh, arunvasudevany: all their branches are the PRs ported on 12-17 (`gbos-prs-2026-12-17.md`).
- n0white: read in `audit-2026-12-15.md`; only item 4 above is new.
- gbosamd (1xcoding, Ryzen 7 7735HS / Radeon 680M): RADV now ships from a release; its vendored payload, SI/CIK/radeon and
  boot shortcuts are not for us (see gbOS86 #72's review); only item 7 is new.

## Open, not for code yet

- #167: "hide boot messages" (seamless boot). The quiet-boot recipe from zakkyhidayat (`quiet loglevel=1
  vt.global_cursor_default=0`) is in `gbos-x86/docs/other-ports-2026-12-17.md`; Dessert's built-in cmdline has
  `loglevel=4`. Would cost us the on-screen errors users photograph; could be a `dessert.cfg` option.
- gbOS86 #138 (ASUS Vivobook M413IA, Ryzen 3 4300U): stutter with the GPU active; no logs. #39 (Lenovo Yoga Pro 7 14AKP10,
  Ryzen AI): Wi-Fi connects but Chrome and Play cannot load anything; no logs (DNS/captive-portal or the MT7925 driver).
- jabirking-ux/gbOS86-Next: chainloads the kernel through GRUB on boards that hang on direct EFI stub boot (Gigabyte
  B560M desktop). No laptop report of that hang; keep in mind if one comes.
- #170 (Lenovo Yoga Slim 7i Carbon 82EV, i7-1165G7) and #155 (Yoga Slim 6i 14IRH8, i5-13500H): "works" reports, nothing to fix.

## Looked at, not for us

NVIDIA GPUs (Devilmaycry123456/Googlebook-Ruby-PC, googletosh: no Android driver), whatmode/gbos-x86-deck (Steam Deck: a
handheld, not a laptop; its AMD Van Gogh APU is covered by item 1 if someone tries), theJetsetlife/googlebook-android-ps4,
Whiteman777/xun-googlebook-port and other ARM tablets, TangYani2024/GooglebookOS-Agent-Kit (rooted chroot workstation),
chrometechhype/gbos-maker (Windows GUI builder for gbOS86), wajidahmed20705-lab (GitHub Actions build), menacing-aura YAHIKO
device profile, and apps a user installs themselves (Wayfinder file manager, bentobar, palette-launcher).
