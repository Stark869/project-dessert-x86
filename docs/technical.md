# Project Dessert x86: technical reference

Everything that used to be on the front page: build options, the full status table, how the boot works, every tested laptop,
the repository map, installer details, debugging and porting. The short version is the [README](../README.md).

## Try it: build and flash in 3 steps

The simple ways are `build.cmd` on Windows, `./build-linux.sh` on Linux and `sh build-mac.command` on a Mac: Python alone, no docker ([below](#without-docker)).
`./build.sh`, described first, can do more. It needs macOS or Linux with **docker** (running), **python3**, curl and about **35 GB** of free disk. Nothing from Google is
stored in this repository: the script downloads Google's public recovery image itself.

```sh
git clone https://github.com/Stark869/project-dessert-x86 && cd project-dessert-x86
./build.sh
```

When you run `./build.sh`, it prompts you to select the image type:
1. **Host-tailored auto image**: Auto-probes the host hardware (CPU, AVX2, GPU, display resolution and optimal UI density) and tailors `dessert.cfg` automatically.
2. **Standard image (`dist/Dessert86-YYYYMMDD.img`)**: Live USB installer. Boots into the Project Dessert x86 boot menu (`MODE=ask`), allowing you to run live in RAM or install/update on the internal SSD.
3. **Loopback persistent image (`dist/Dessert86-looper-YYYYMMDD.img`)**: Portable standalone OS. Boots directly into Android (`MODE=boot`) with persistent ext4 `/metadata` and `/data`. All installed apps, accounts, and settings persist directly on the USB stick.

You can also pass CLI arguments directly:
```sh
./build.sh --auto                      # Auto-detect host hardware and build a tailored image
./build.sh --standard                  # Standard installer image
./build.sh --looper --data-size 8      # 8 GB /data (the default); grows to fill the stick at first boot
```

Then flash the generated `.img` file from `dist/`:
```sh
# Flash with balenaEtcher, Rufus, or dd:
sudo dd if=dist/Dessert86-*.img of=/dev/rdiskN bs=4m status=progress
```
Boot the laptop from the stick (**F12** at the logo, Secure Boot off).

### Without docker

Clone or download the repository and run `build.cmd` (double-click it, or run it in a Command Prompt or PowerShell; no admin rights
needed). It needs **Python 3.8+**: when the PC has none, it offers to download Python from python.org (about 30 MB), checks
that the installer is signed by the Python Software Foundation, installs it for the current user only and goes on with the
build. Answer N to install it yourself from [python.org](https://www.python.org/downloads/) (tick *Add python.exe to PATH*).
```bat
build.cmd                              :: menu: standard or persistent image
build.cmd --standard                   :: dist\Dessert86-YYYYMMDD.img
build.cmd --looper --data-size 8       :: dist\Dessert86-looper-YYYYMMDD.img
build.cmd --dry-run                    :: what it would download
```
`build.cmd` runs `tools/build_windows.py`, which does what `build.sh` does with Python alone: the same downloads and sha256 pins
(read from `build.sh`), busybox straight from Debian's archive instead of through docker, and the GPT, FAT32 and ext4 file
systems written by `tools/imgfs.py` instead of `sfdisk`/`mkfs.fat`/`mcopy`/`mke2fs`. Files git checked out with CRLF
(`core.autocrlf`) are put on the stick with LF again.

On Linux, `./build-linux.sh` (beta) starts the same builder with the same options. When there is no Python 3.8+, it offers to install it with
apt, dnf, zypper, pacman, apk or xbps, and shows the command first; nothing else needs administrator rights. Its image has the same
files as the one from `./build.sh`. `tools/test_build_linux.sh --docker` tries it on Debian, Ubuntu, Fedora and Alpine without Python.

On a Mac, `sh build-mac.command` (beta, not yet run on a real Mac) does it. A Python from Homebrew, python.org or Apple's developer tools is used when it is there; otherwise it
offers to download [python-build-standalone](https://github.com/astral-sh/python-build-standalone) (checksum in the script) into
`build/python`, without installing anything. Started in the Terminal, because macOS refuses a double-click on a downloaded script.

Flash the `.img` with **Rufus** (DD image mode) or **balenaEtcher**. Not available with these: `--auto`, `--dualboot`, the
experimental sensor sub-HAL, and rebuilding the fingerprint HAL (the committed `usb/dessert_fp` is used); about 35 GB free disk
is needed as on Linux. `tools/test_build_windows.sh` checks its output with the Linux tools.

`./build.sh --dry-run` shows what it would download (Google's 7.7 GB image, ~1 MB busybox, 14 MB of kernel modules and 70 MB of firmware
from this repo's [release](https://github.com/Stark869/project-dessert-x86/releases)). It streams only the six partitions it needs out of
Google's zip, so the 19 GB disk image inside is never unpacked. Allow 30 to 60 minutes, mostly the download. Twenty-one machines have been
tried (see [Tested laptops](#tested-laptops)); if you try another, please post its `dessert/logs/boot-N/hwdetect.txt` in an issue.
Fedora/RHEL with SELinux enforcing: the scripts add `:z` to the docker bind mounts of this repo's own folders automatically; don't disable SELinux.

## Status

| Works | Notes |
|---|---|
| Boot to desktop, setup, Google sign-in | From USB or internal NVMe/eMMC |
| Persistent data | NVMe/eMMC install or USB looper image: `/data` and `/metadata` are ext4 partitions |
| Wi-Fi | Intel 9560 (CNVi `8086:9df0`) + linux-firmware |
| Bluetooth | Intel 9560 USB (`8087:0aaa`) via our `btusb` |
| Sound | Legacy HDA + Realtek ALC3254, speakers, headset jack, internal mic, HDMI |
| Touchpad with scrolling/gestures, keyboard | Intel LPSS I2C HID |
| Battery / AC | ACPI battery |
| Play Store installs | With the patched libcrypto (SHA-256 no longer emulated) |
| Screen-lock password | Software Gatekeeper (`gatekeeper/soft_gk.c`) |
| Root for apps (KernelSU) | Built into the kernel; the manager app is installed on first boot, root is granted per app in it |
| Correct display colours / black levels | Kernel #29: i915 ignores the HWC's gamma tables (see below) |

| Not done / limited | |
|---|---|
| Speed | Some instructions are still emulated in the kernel (see "Why it's slow") |
| Night Light | Drawn by the GPU into each frame (the pipe ignores userspace gamma and CTM: that's the colour fix). Since lab 73, on i915 the HWC's colour pipeline and overlay planes are off so fullscreen video is tinted too (`NIGHTLIGHT_FIX`, from [dessert86-nightlight-fix](https://github.com/VigneshVijayK/gbos86-nightlight-fix)); not yet confirmed on the Latitude 7320 |
| ARM-only games (Houdini) | Since lab 73 Houdini is loaded through libnb ([SGNight/libnb](https://github.com/SGNight/libnb), `tools/libnb`), which fixes the freezes in ARM64 games in memory without changing Google's file (`LIBNB=0` turns it off). Booted in QEMU (zygote: 7 applied, 7/7 verified live); not yet tried with a game on hardware |
| Linux Terminal (AVF) | Secretkeeper hang fixed; VM boot not yet confirmed |
| External NTFS drives | `NTFS_DRIVES=ro` or `rw` (off by default): our `dessert-ntfs.ko` and a patched copy of vold. First report from a Latitude 7400: works. BitLocker drives don't open |
| CPU limits | `CPU_MAX_`, `CPU_TURBO_` and `CPU_EPP_` with `BATTERY` or `AC` (all `auto` by default), applied by `optimize.sh cpu-limits`; not yet confirmed on hardware |
| Dessert Game Bar | `gamebar-app/`: readings, screenshots, and keys mapped to touches. Off until switched on in the app; `GAMEBAR=0` also keeps its helper from starting. Touch and keys tried on a laptop, the full app only in QEMU |
| Auth-bound keystore keys | `soft_gk`'s auth tokens aren't trusted by the software KeyMint |
| Google's on-device AI (Magic Pointer, AICore) | Google's servers refuse it without hardware key attestation, which no non-Google laptop can provide |
| OS updates | Built-in OTA can't work; moving to a new Google build is semi-automated: `tools/port_build.sh`, see [`porting.md`](../porting.md). An installed system can take a signed update bundle without the stick: the Dessert Toolbox app finds published updates on GitHub, notifies, downloads and stages them (or copy one from Windows / a root shell); stage0 checks and switches it in at the next start, and rolls it back if it does not start. The app also warns when the installed system has modifications: [`docs/system-update.md`](system-update.md). Works on hardware |
| Fingerprint reader (Latitude 7320 Detachable, Goodix `27c6:6384`) | Works on hardware (2026-11-17): the userspace AIDL HAL registers, one finger enrolled and unlocked the lock screen. Enabled by default for this exact USB ID (`FINGERPRINT=0` disables it); CrosFP is unchanged on other devices. The HAL runs from the stick's VFAT under permissive SELinux, so enforcing-mode USB access is still unverified. See [`HANDOFF.md`](../HANDOFF.md) |
| Fingerprint reader (Latitude 5420, Broadcom ControlVault 3 `0a5c:5843`) | **Works on one Latitude 5420 (2026-12-26): two fingers stored, screen unlocked.** Not seen yet: deleting a finger, sleep, a restart, SELinux blocking. Our own driver (`fingerprint/controlvault.h`, program `dessert_fp_cv3`), also tested against a simulated reader. Two Latitude 5420 owners could not store or match a finger with another project's first version, whose match command this driver does not use; the refused store (status 0x24) is unexplained and may happen here too |
| Auto-rotation (Latitude 7320 Detachable) | Experimental, DMI-scoped Sensors 2.1 sub-HAL and display-policy trial. Confirmed working by the user on the 2026-11-15 Live boot; logs show accelerometer enumeration and sensor-driven transitions through all four display rotations. The axis mapping has been validated for that test, but the physical full-scale range remains unknown and the HAL's ±2 g range is provisional. `SENSOR_HAL=0` disables both changes. Tablet mode (on-screen keyboard with the cover detached, intel_hid tablet switch) and a rotation policy that survives Google's LaptopController resets are added but hardware-unverified (`usb/tablet_mode.sh`, `TABLET_*` in `dessert.cfg`). See [`sensors/trogdor/`](../sensors/trogdor/). |
| Intel IPU6 cameras | Latitude 7320 Detachable: front and rear through Intel's camera HAL with the tuning from the laptop's Windows drivers (`tools/ipu6hal/build_pack.sh`: private pack, never shared), `ipu6-loopback` as the fallback (`installer/bin/ipu6-camera-bridge.sh`). Other laptops: kernel #78 has the common webcam sensor drivers (OV01A10, OV02C10, OV02E10, OV2740, OV13B10, OV08X40, Hi-556, IMX...) and the Alder/Raptor/Meteor Lake IPU firmware; each boot's `camera.txt` ("camera sensors") reports the platform, sensors, facing and whether Intel's public tuning covers them. The [public camera pack](https://github.com/Stark869/project-dessert-x86/releases/tag/camera-pack-7ccab62-30e8766) (`tools/ipu6hal/build_public_pack.sh`: Intel's parts only) is ready, but the launcher still drives only the 7320's two sensors |
| GPS / mobile modems | GPS through CapivaOS `pc-modemd` and its GNSS HAL (`modem/`) for the 7320's DW5821e (USB) and PCIe M.2 modems (`iosm`, `mtk_t7xx`, `mhi_pci_generic`); not yet confirmed on hardware. Mobile data, calls and SMS: no (Google's image has no radio HAL) |
| Other laptops | Eight of twenty-one tried machines work fully, ten partly, one pending, two not; see [Tested laptops](#tested-laptops). The CPU-emulation kernel should help any pre-2021 Intel CPU |

## How it works

```
UEFI firmware
 └─ EFI/BOOT/BOOTX64.EFI      our kernel (android17-6.18-lts + patches + KernelSU) with stage0 built in as initramfs
     └─ stage0 (usb/stage0_init.sh, busybox)
         ├─ finds the dessert volume: USB stick (FAT label DESSERT) or system volume (DESSERTSYS)
         ├─ loads i915, logs to dessert/logs/boot-N/
         ├─ MODE=install → dessert/install.sh (NVMe/eMMC installer/updater), never boots Android
         ├─ mounts super.img's erofs partitions (system, vendor, product, ...) via loop + dm-linear
         ├─ runs dessert/hook.sh (all Android-side workarounds, editable without a kernel rebuild)
         ├─ mounts /data, /metadata (ext4 partitions if present, else tmpfs)
         └─ switch_root → /system/bin/init selinux_setup   (Google's Android init, unmodified)
```

Boot diagnostics are quiet by default: `hook.sh` skips the non-Google GSC startup wait and the
duplicate `/data` fstab wait after stage0 has mounted it. `DEBUG_LOGS=1` in `dessert/dessert.cfg`
enables rotating full logcat, KMS debug, and delayed audio/display/AI reports; `KVM_TRACE=1`
separately enables the high-volume Trusty VM trace. Kernel logs, crash-buffer logs, and focused
camera/sensor diagnostics remain enabled by default. A diagnostic image can opt into full logs
without changing the source config with `DESSERT_DEBUG_LOGS=1 sh tools/make_dessert86_image.sh <output-directory>`.

**The core problem:** lapis binaries use CPU instructions this CPU lacks: GFNI, AVX-VNNI, SHA-NI,
256-bit VAES/VPCLMULQDQ, AVX-IFMA. Two layers deal with that:

1. **Kernel emulation** (`kernel/isa_emu_patch/`). The `#UD` (invalid opcode) handler decodes the
   instruction, emulates it on the saved FPU state (`isa_emu_core.c`, 13k known-answer tests), and
   continues. It is correct but slow, about a microsecond per instruction.
2. **Binary patches** for the hottest code (`usb/patched/`, bind-mounted by `hook.sh`, and only
   applied when the original's sha256 matches):
   - `libz.so`: `adler32_z` always takes its scalar path (was ~50% of all emulation).
   - `libcrypto.so` (system, vendor, every APEX copy): replaced by our own BoringSSL built from Google's source
     (`tools/boringssl-android/build.sh`, the exact upstream commit Google's build used) for Haswell and newer. It picks its
     code paths at run time, so no SHA-NI/VAES/GFNI emulation at all (SHA-256 alone was ~50%). FIPS build: Android's
     `boringssl_self_test64` passes. `tools/boringssl-android/test.py` runs that self-test and BoringSSL's 1943 tests
     on a Haswell CPU model. Only used when its exports match Google's copy (`compare_exports.py`); otherwise
     `port_build.py` falls back to the old SHA-NI redirect patch (`tools/sha_redirect.py`).
   - `libcrypto_httpengine.so` (tethering APEX, Cronet's own BoringSSL, used by every HTTPS download of Play and apps built on
     Cronet): the same source built as the `httpengine` flavour (`BORINGSSL_FLAVOR=httpengine tools/boringssl-android/build.sh`),
     with the 323 exports and the `INTERSECTED_SYMBOLS` version libhttpengine.so links against. Without it a first boot on an
     i5-8365U spent ~59 million emulated VAES/VPCLMULQDQ instructions in two minutes (laptop frozen, fan at full speed).

   **When they are bound.** `usb/early_patch.sh` (sourced from `dessert.cfg`) wraps `chroot` in stage0 and binds the
   system/vendor `libz` + `libcrypto` just before the first `dmctl` call. Without it, every `dmctl` process
   (one per partition) loads libcrypto and runs BoringSSL's load-time module hash through SHA-NI, about 3.7M
   emulated instructions, ~2 s of boot, before `hook.sh` could bind anything. `hook.sh` still does the same binds
   later as a fail-safe and logs `already patched (early_patch.sh)` when the early pass got there first. Both
   are gated on the sha256 of the exact original, so a new Google build silently disables them
   (`NOT patched` in `stage0-dmesg.txt`; the hashes live in `usb/patched/MANIFEST`, regenerated by `tools/port_build.sh`, see [`porting.md`](../porting.md)).
   *To verify on hardware:* `stage0-dmesg.txt` must show `early: patched /new/system/lib64/libcrypto.so` before
   `running dessert/hook.sh`.
   *Shipping:* `early_patch.sh` is in `install.sh`'s `FILES` (so **1 Update** copies it to the NVMe) and in the
   image builder. The `dessert.cfg` source line is guarded by `[ -f ... ]`, so a stick without the file still boots.

**Google hardware the laptop doesn't have**, mostly the GSC security chip and the pKVM Trusty VM:
`hook.sh` hides or replaces each service that would otherwise hang the boot:

| Symptom | Cause | Fix (in `usb/hook.sh` unless noted) |
|---|---|---|
| "System process not responding" | LockSettings waits forever for Weaver (Trusty) | hide Weaver's VINTF declaration |
| Setup crashes ("Failed to create shared Bitmap") | no `/dev/ashmem` (Rust ashmem driver, `RUST=n`) | `kernel/ashmem_shim/` (C memfd ashmem ioctls) + `sys.use_memfd=true` |
| Setting a password hangs Settings | Trusty Gatekeeper never answers | `gatekeeper/soft_gk.c` software Gatekeeper |
| keystore2 aborts / KeyMint hangs | Trusty/StrongBox KeyMint need the GSC | patched `libkm_compat.so` (software KeyMint), StrongBox APEX hidden |
| Linux Terminal never starts its VM | Trusty Secretkeeper never answers | hide Secretkeeper's VINTF declaration |
| Logs truncated, stick corrupted | vold `fsck_msdos`'d the DESSERT stick while stage0 had it mounted | hide only the DESSERT disk from Android coldplug; retain vold's USB rule when no DESSERT stick is present or that exclusion succeeds |
| No sound | Google uses SOF; our kernel has legacy HDA | `usb/audio/` config for the `dras` audio HAL (card id `PCH`) |
| White veil, lifted blacks (even video) | drm_hwcomposer loads its xe `LOG_GAMMA_LUT` curve into i915's linear `GAMMA_LUT` every frame | `kernel/isa_emu_patch/i915_ignore_gamma.sh` (kernel #29) |
| Everything too big | `ro.sf.lcd_density=260` for Google's panel | `DENSITY` in `dessert.cfg` (default `auto`: from the screen's resolution); `RESOLUTION` optional |

Laptop-specific drivers that Google's vendor modules can't provide (they're built for Google's kernel):
battery/AC, Intel LPSS I2C (touchpad), AMD pinctrl/GPIO (I2C touchpad interrupts), legacy HDA audio and
`btusb` are enabled in our kernel (`kernel/configure_whl.py`). Wi-Fi and Bluetooth firmware are in
`usb/firmware/`.

**Root for apps (KernelSU).** [KernelSU](https://github.com/tiann/KernelSU) is built into our kernel
(`kernel/kernelsu/apply.sh` puts the sources in `drivers/kernelsu`, `CONFIG_KSU=y`), so apps can be
given root the usual Android way: the manager app is installed on the first boot (from the stick,
`usb/ksu/`), and it decides which app may use `su`. Two things are worth knowing:

* The kernel only accepts a manager APK whose signing certificate is the official one
  (827 bytes, sha256 `c371061b…`), so a Play Store copy of the app is **not** accepted: the APK comes
  from the KernelSU release (`build.sh` puts it in `usb/ksu/manager.apk`). The daemon the kernel
  starts (`/data/adb/ksud`) is in `usb/ksu/ksud` (the x86_64 Android build).
* Since Linux 6.9 x86 dispatches syscalls through a switch statement instead of the syscall table,
  so patching the table (what KernelSU's hooks do) has no effect. KernelSU's own answer to that is
  `CONFIG_KSU_X86_PATCH_SYSCALL_DISPATCHER=y`, which patches the `x64_sys_call` dispatcher at runtime;
  it is on in `kernel/configure_whl.py`. Nothing else in the kernel is changed, and SELinux stays
  permissive (KernelSU is built in, not loaded late, so it does not switch SELinux to enforcing).

`HANDOFF.md` is the chronological engineering log: every bug, its evidence and its fix. Read it before
changing anything.

## Tested laptops

Reports from people who booted the stick (2026-10-18). A row says what was reported, not what the newest build can do.
This is the full list; the README has a short copy.

| Laptop | CPU | Result | Works | Does not work / notes |
|---|---|---|---|---|
| Dell Latitude 5300 | Core i5-8365U, 16 GB | **Works** | Everything tested: Wi-Fi, Bluetooth, sound, touchpad, brightness, battery, install | Suspend. The maintainer's machine |
| Acer Aspire Lite AL15-52 | Core i5-1235U, 8 GB | **Works** | Wi-Fi, display, touchpad, keyboard, sound, brightness, camera, Bluetooth, SD card | Needed two firmware fixes (Realtek Wi-Fi; Intel AX201 Bluetooth name `ibt-0040-1050.sfi`), both in firmware v34+. Older sticks need a rebuild or an Update from a fresh stick |
| Lenovo ThinkPad T470 | Intel 7th gen | **Works** | Reported as working with no setup | Short report |
| Intel NUC8BEH (mini PC) | Core i3-8109U, 8 GB | **Works** (live) | Wi-Fi, Bluetooth, display and brightness (external monitor), keyboard (external), USB ports | Sound not tested. SATA M.2 SSD: install support for SATA disks added afterwards (QEMU-tested only, not yet tried on this NUC) |
| HP Envy 13-aq0xxx | Core i5-8265U, 8 GB | **Works** | Reported as working great, live and installed to the NVMe (kernel #32) | Per-device detail is in the forum thread |
| Dell Latitude 5300 2-in-1 | Core i7-8665U, 16 GB | **Works** | Wi-Fi, Bluetooth, sound, touchpad, backlight, display, touchscreen, hinge, webcam, pen, suspend | Auto-rotate (sensor driver added to the next kernel), mic-mute LED |
| Dell Latitude 5290 2-in-1 | Core i5 (model not given) | **Works** | Sound, once the speaker volume is raised | Short report: speakers were very quiet, `Master Playback Volume` 87 in `dessert-hda-pch/mixer_paths.xml` fixed it (shipped from 2026-10-26) |
| Lenovo ThinkPad T480 | Core i5-8350U, 16 GB | **Works** | Wi-Fi, Bluetooth, sound, touchpad, touchscreen, keyboard, brightness, display, webcam (installed) | Slow to wake; Wi-Fi needs a toggle after sleep |
| Dell Latitude 3380 | Core i5-7200U, 8 GB | Partly | Wi-Fi, sound, touchpad, keyboard, brightness, display, webcam (installed) | Bluetooth (Qualcomm 0cf3:e007: firmware loads, `hci0` up, cause unknown; needs `logcat.txt`). Kernel #42 |
| HP OmniBook 7 | Core Ultra 5 225U, 16 GB | Partly | Touchpad, keyboard, brightness, display | Wi-Fi (Intel BE201). Sound, webcam, Bluetooth not tested |
| HP Pavilion Power 15 | Core i7-7700HQ + GTX 1050, 16 GB | Partly | Wi-Fi, Bluetooth, touchpad, brightness, display, webcam | Speakers (fixed in the next update: audio config picked the NVIDIA HDMI card); dock/DisplayLink and the NVIDIA GPU have no driver |
| Lenovo ThinkPad T14 Gen 2 | Core i5-1135G7, 32 GB | Partly | Wi-Fi, Bluetooth, touchpad, keyboard, brightness, display (installed) | Sound, microphone, webcam. Needs a full `hwdetect.txt` |
| Microsoft Surface Pro 4 | Core i5-6300U | Partly | Screen, keyboard, touchpad, brightness, microphones | Wi-Fi (Marvell 88W8897: driver added to the next kernel), Bluetooth, touchscreen, cameras |
| Dell Inspiron 7391 2-in-1 | Core i7-10510U, 8 GB | Partly | Wi-Fi, Bluetooth, touchpad, keyboard, brightness, display, webcam, touchscreen (installed to NVMe) | Sound. The reporter notes this laptop uses SOF audio firmware on regular Linux |
| Realme Book Slim (2021) | Core i5-1135G7, 8 GB | Partly | Wi-Fi, Bluetooth, touchpad, keyboard, brightness, display, webcam (live USB) | Sound. No `hwdetect.txt` yet |
| Fujitsu Arrows Tab V727 (tablet) | Core m3-7Y30, 8 GB | Partly | Wi-Fi (Intel 8265), Bluetooth, sound card detected (HDA Intel PCH); live USB on kernel #33, USB 2.0 | Tagged "mostly works"; what fails is not listed in the report |
| Dell XPS 16 (2026) | Intel Core Ultra | Partly | Boots and runs | Screen refresh rate, Wi-Fi, camera. A kernel option reportedly fixes the screen: try it with `MODOPTS` in `dessert.cfg` |
| Framework Laptop 13 Pro | Core Ultra 5 325 (Panther Lake), 16 GB | Fix pending | Boots | Black screen on sticks without the Panther Lake `xe` firmware (GuC); firmware v35 has it. Awaiting confirmation |
| Microsoft Surface Laptop 7 (Intel) | Core Ultra 7 266V (Lunar Lake), 16 GB | Partly | Wi-Fi, keyboard, battery, speakers, headset jack, touchpad, Bluetooth | Microphone, HDMI audio, camera, touchscreen, suspend. Needed extra kernel and boot-script work (section below) |
| ASUS X441NA | Celeron N3350 | Does not work | | No AVX on this CPU: Google's init dies on its first instruction (kernel panic, exit code 4). Not fixable; newer sticks stop with a message |
| HP 14-ne0013dx | Intel | Does not work | | No logs yet |

Pattern: 2017 to 2022 business and mainstream laptops work with little setup (Wi-Fi, Bluetooth, touchpad, display, webcam). The common gap on 10th/11th-gen machines is **sound** (Inspiron 7391, Realme Book Slim), which on those uses the SOF driver; newer Core Ultra machines boot but hit missing firmware (`xe`)
or Wi-Fi 7 cards without a working driver and firmware pair. Missing firmware is listed in `hwdetect.txt` under "missing firmware".
To try a driver option on your own laptop, put e.g. `MODOPTS="xe.enable_panel_replay=0"` in `dessert/dessert.cfg` (modules only; see the file's comments).

## Other laptops (generic Intel gen 6+ and AMD touchpad GPIO support)

The kernel (#31) builds drivers for most Intel-era laptops as **modules**, and boot detects what is present:

1. `usb/hwdetect.sh` (called by `hook.sh`) bind-mounts the stick's full module tree (`dessert/modules/`, depmod'ed for
   the running kernel) over `/lib/modules`, then does a udev-style *coldplug*: it reads every device's sysfs `modalias`
   and `modprobe -a`'s them, repeating until no new module loads (a loaded driver creates new devices).
2. The kernel's firmware loader is pointed at `dessert/firmware` (a trimmed linux-firmware + sof-bin, ~300 MB).
3. `logs/boot-N/hwdetect.txt` records DMI vendor/model, PCI/USB devices **without a driver**, input devices, network and
   Bluetooth interfaces, backlight, sound cards, rfkill, missing-firmware messages and `lsmod`. Send it back when
   something doesn't work.

| Area | Covered |
|---|---|
| CPU | Anything the ISA-emulation kernel handles: 4th gen (Haswell) and newer **with AVX2** (CPUs lacking AVX2, such as Celeron/Pentium/Atom or Sandy/Ivy Bridge, halt at boot with a clear message, as AOSP's dynamic linker executes AVX2 instructions); the Googlebook OS needs instructions older CPUs lack, so it is emulated (slow on pre-2021 CPUs) |
| Graphics / display / brightness | `i915` (Gen9 to Raptor Lake) + ACPI video/backlight; `xe` for newer parts (needs its own firmware, in firmware release v35; the colour/gamma fixes are i915-only). **AMD Radeon (`amdgpu`): experimental, software rendering only** (CPU-drawn, slow; see below; **untested on hardware**) |
| Wi-Fi | Intel (`iwldvm`: 7260/7265, `iwlmvm`: 8265 to AX211/BE200), Realtek rtw88/rtw89, MediaTek mt7921/7922/7925, Qualcomm ath10k/ath11k, Broadcom brcmfmac |
| Bluetooth | `btusb` with Intel/Realtek/MediaTek/Qualcomm/Broadcom, Intel PCIe BT |
| Sound | Legacy HDA with every common codec, **or** SOF (Intel DSP, DMIC, SoundWire); the kernel picks per machine (`snd_intel_dspcfg`). The audio HAL config is generated for the card that appears (`hook.sh`) |
| Touchpad / keyboard | Intel LPSS I2C-HID, ISH, PS/2 (Synaptics, ALPS, Elan, ...), Synaptics RMI4 |
| Motion sensors / auto-rotate | HID-over-ISH accel/gyro IIO drivers expose live `accel_3d`/`gyro_3d` values, but the vendor Desktop-IIO Sensors HAL binary has no matching device identifiers and reports no sensors. Its `hals.conf` selects only that HAL; there is no sensor XML override or HAL source/build tree here. A compatible Sensors 2.1 sub-HAL and validated Latitude axis/mount calibration are still required; renaming IIO devices or guessing a matrix is unsafe |
| Hotkeys, fans, rfkill | Dell, HP, ThinkPad, IdeaPad, Asus, Acer, Samsung, MSI, Sony, Fujitsu, LG, Intel HID/VBTN |
| Cameras | USB webcams (UVC); MIPI sensors on Intel IPU6 (drivers and firmware for Tiger/Alder/Raptor/Meteor Lake; wired up on the 7320 only, see Status) |
| Mobile modems | USB (`qmi_wwan`, `cdc_mbim`, `option`, `qcserial`: `kernel/dessert_wwan`) and PCIe (`iosm`, `mtk_t7xx`, MHI), for GPS |
| Laptop extras | ChromeOS EC (Chromebooks), Lenovo/Samsung/Huawei/MSI/Fujitsu/Xiaomi/System76 platform drivers, Intel thermal (DPTF, HFI, TCC) |
| Other | SD card readers (Realtek, SDHCI, Realtek USB), Ethernet (r8169, e1000e, igc, USB r8152 and friends) |

**Honest limits.** Twenty-one machines have been booted (below); anything not on that list is built and wired but untested on
hardware. Sound on SOF machines needs the codec's mixer controls to match the generated config (best effort);
suspend/resume, fingerprint readers, IPU6 cameras beyond the 7320 and NVIDIA/AMD discrete GPUs are not covered. Build the payload with
`tools/fetch_firmware.py` (firmware, not committed) and `kernel/isa_emu_patch/build_generic*.sh` (modules, not committed).

## Microsoft Surface Laptop 7 (Intel, Core Ultra 7 266V / Lunar Lake)

Tested on a Surface Laptop for Business 7th Edition with Intel: boots from the stick to the desktop. What works and what it needed
(the causes and the order they were found in are in HANDOFF.md, 2026-10-18):

| Works | Needs |
|---|---|
| Wi-Fi (BE201) | `CONFIG_IWLMLD` |
| Internal keyboard, battery/charger, fan, platform profile | Surface Aggregator: `kernel/isa_emu_patch/surface_sl7_sam.sh`, `SERIAL_8250_RUNTIME_UARTS=4`, `PINCTRL_INTEL_PLATFORM` (the last two in `configure_whl.py --generic`) |
| Speakers, headset jack, internal mic | RT1320 amp + RT721 codec on SoundWire: `python3 kernel/isa_emu_patch/sdw_sl7.py`, firmware `realtek/rt1320/` (`tools/fetch_firmware.py`), `usb/audio/mixer_paths_surface_laptop_7.xml`, `audio_config_surface_laptop_7.xml` |
| Touchpad with gestures, physical click and precision IDC | `tools/build_surface_tools.sh` (iptsd), `usb/surface/` |
| Camera (OV02C10 on IPU7) | `surface-webcam` bridge (`kernel/surface-webcam.c`, `tools/build_surface_tools.sh`), `usb/surface/`, `v4l2loopback` |
| Sleep, lid close/open guard & power profiles | `usb/surface/sleep-guard.sh` |
| Bluetooth | nothing extra |
| Touchscreen, suspend/resume | nothing beyond the rows above (tested by hand on the laptop) |
| Stable picture (no ghost images or freezes) | `XE_PARAMS="enable_psr=0 enable_fbc=0"` in `dessert.cfg` |

Not working: HDMI audio. `DEVICE_MODEL="Surface Laptop 7"` in `dessert.cfg` shows
that name as Model / Device name in Settings. Tests: `tools/test_audio_config.sh`, `tools/test_iptsd_run.sh`, `tools/test_device_model.sh`.
Credit: nierdal's write-up and patches in linux-surface/linux-surface issue #1710 (SAM entry, SoundWire analysis, touchpad calibration and
`LiftGraceMs`), and alex-lentz's iptsd fork.

### AMD graphics (experimental: RADV, or software rendering)

Google's image only has an Intel graphics driver (the Vulkan driver `vulkan.intel.so`, and a gralloc (minigbm) with no `amdgpu` backend), so on a Ryzen
laptop nothing could draw. When boot finds no Intel GPU and a non-Intel DRM driver bound (the kernel and firmware for `amdgpu` are already
shipped), `hook.sh` switches to **software rendering**, logged as `hook: software rendering: ...`:

- `usb/patched/vulkan.swiftshader.so` (SwiftShader, a CPU Vulkan driver built for Android by `tools/swiftshader-android/build.sh`; fetched by
  `build.sh` from the release, 24 MB) is bind-mounted over `/vendor/lib64/hw/vulkan.intel.so`, so ANGLE, Skia and SurfaceFlinger render on the CPU.
- `usb/patched/libminigbm_gralloc.amdgpu.so` (`tools/patch_minigbm.py amdgpu`) is bind-mounted over `/vendor/lib64/libminigbm_gralloc.so`
  (Google's gralloc, minigbm built in): one of its identical generic linear dumb-buffer backends (the ARM-only "komeda" one) now answers to DRM
  driver `amdgpu`, so gralloc can allocate scanout/render buffers; and Google's "software renderer" flag (lets a CPU Vulkan driver lock buffers that
  were allocated for the GPU only) is switched on for `ro.hardware.vulkan=intel`. `libgbm.amdgpu.so` does the same for `/vendor/lib64/libgbm.so` (only the
  camera and video-codec HALs use that one). Each is bound only over the exact original (sha256).
- Background blur and overlay planes are turned off (`ro.surface_flinger.supports_background_blur=0`, `ro.vendor.hwc.use_overlay_planes=false`):
  blur is far too slow on the CPU, and the composer's non-Intel backend is untested.

**RADV (real GPU rendering, experimental).** `tools/radv-android/build.sh` cross-builds Mesa main (b888682c)'s AMD Vulkan driver (RADV, no LLVM) for Android with the
NDK r30 in Docker (about 10 minutes after the downloads) and writes `build/radv/vulkan.radv.so` (18 MB; an Android Vulkan HAL: exports `HMI`, needs only
`libcutils/liblog/libnativewindow/libsync/libz` + bionic). Since 2026-12-17 it ships: `build.sh` downloads the pinned build (release `radv-r1`,
2 graphics queues and Vulkan 1.4 on Android, so apps and SurfaceFlinger draw with Skia on Vulkan: `GPU_UI`) into `usb/patched/`, and updates carry it; with `GPU_VULKAN=auto` (default) `hook.sh` then binds it over
`vulkan.intel.so` instead of SwiftShader when `amdgpu` is bound (`GPU_VULKAN=swiftshader` goes back). It reaches the desktop on an
MSI Modern 15 B7M (Ryzen 5 7530U, Barcelo, RADV RENOIR), and video previews in Play Store and Photos play. Known problems on that machine: Photos cannot open
HEVC clips (the software HEVC decoder fails), the pointer renders as a red square, and the built-in touchpad is absent; AMD pinctrl/GPIO is enabled, and kernel #90 adds `X86_AMD_PLATFORM_DEVICE` (the clocks of AMD's I2C controllers, AMDI0010), the likely missing piece; still needs hardware verification. See `HANDOFF.md`.
`tools/test_gpu_select.sh` tests only the driver-selection logic.

### 4th and 5th gen Intel (Haswell, Broadwell; experimental)

These laptops need three things the newer ones do not. **None of it has run on such a laptop with our build yet**; reports are welcome.

- **Graphics: hasvk.** Google's Intel Vulkan driver (ANV) needs Gen 9 (Skylake) or newer, so these GPUs fell back to SwiftShader (the CPU draws).
  `build.sh` now downloads Mesa's driver for them (`usb/patched/vulkan.hasvk.so`, release `hasvk-r1`), and with `GPU_VULKAN=auto` `hook.sh` binds it over
  `vulkan.intel.so` when `i915` drives a pre-Gen 9 GPU. `VK=intel_hasvk tools/radv-android/build.sh` builds it (same Mesa commit and NDK as RADV; it first builds
  Mesa's OpenCL shader compilers for the host, with Debian's LLVM 19), with the fixes of `tools/radv-android/patch_mesa_hasvk.py`: Android's late binding of
  swapchain images, video buffers, buffer fencing (belgianwaves, gbos-x86 PR 76, run on a Haswell laptop), Vulkan 1.2/1.3 instead of 1.1, and two
  buffer queries Chrome needs (found by project-churro on a Broadwell tablet). The CPU stays on Google's power default since the GPU draws. The rest of
  software-GPU mode (no blur, GL composition, no camera effects, `ro.hwui.use_vulkan=false`) stays.
  **Black screen: `GPU_VULKAN=swiftshader` in `dessert.cfg` goes back.** `tools/vulkan-test/run.py build/hasvk/vulkan.hasvk.so --load-only`
  checks that it loads in Google's userspace (QEMU has no Intel GPU, so it finds no device there).
- **CPU: two more emulated instructions**, RDSEED (missing on Haswell) and CLFLUSHOPT (missing on both), besides ADCX/ADOX (Haswell). Google's files hardly use
  them: CLFLUSHOPT sits in minigbm behind a "GPU does not share the CPU's cache" check these GPUs do not reach, RDSEED only in the Trusty VM we do not start. They are there for apps.
- **Touchpad: the pin controller** of the Lynx Point-LP / Wildcat Point-LP chipset (`PINCTRL_LYNXPOINT`), whose pins carry the touchpad's interrupt on many of them.

2nd and 3rd gen Core cannot work: they have no AVX2. Not done: hardware video decoding (needs Intel's older `i965` VA-API driver), CPU microcode for these
generations, Atheros `ath9k` Wi-Fi and `ath3k` Bluetooth, common in laptops of those years.

`GPU_SOFTWARE` in `dessert.cfg`: `auto` (default; never changes anything while an Intel GPU is present), `1` (force, for testing on Intel), `0` (never).
Expect a working desktop; use a lower `RESOLUTION` if it crawls. The AMD CPU side (Ryzen) has been tested on one MSI Modern 15 B7M (Ryzen 5 7530U).
`tools/test_gpu_select.sh` tests the decision logic and `tools/vulkan-test/run.py` smoke-tests the
driver inside Google's userspace under QEMU.

## Repository map

| Path | What |
|---|---|
| `usb/stage0_init.sh` | stage0: volume detection, logging, partition mounts, switch_root |
| `usb/hook.sh` | Android workarounds, run by stage0 before switch_root; writes `dessert.rc` (init services) |
| `usb/data_encryption.sh` | Android's file encryption on `/data` for installs made with it (optional, off by default): [`docs/data-encryption.md`](data-encryption.md) |
| `usb/stick_fat.sh` | Sourced by `hook.sh`/`install.sh`: FAT health check at boot (`fat-check.txt`), read-only remount of the dessert volume at shutdown |
| `usb/early_patch.sh` | Sourced from `dessert.cfg`; binds the patched libz/libcrypto before stage0's first `dmctl` |
| `usb/install.sh` | NVMe/eMMC/SATA installer and updater (`MODE=install`) |
| `usb/sysupdate.sh`, `usb/sysupdate.pub` | system updates without the stick: signed bundles, checked and switched in by stage0 (from `early_patch.sh`), rollback; the public key (placeholder until the project's is committed). [`docs/system-update.md`](system-update.md) |
| `updater-app/` | the Dessert Toolbox app (plain Java, `updater-app/build.sh`): checks the signed feed on GitHub, downloads updates (experimental: a new Google build straight from Google), stages them through a root init service, and checks the system for modifications |
| `tools/publish_system_update.sh`, `tools/super_parts.py` | publish a signed update on GitHub releases for the app; prove `super.img` can be rebuilt from Google's download |
| `build.cmd`, `tools/build_windows.py`, `tools/imgfs.py` | build the image on Windows (or anywhere) with Python only, no docker; pure-Python GPT, FAT32 and ext4 writers |
| `usb/apex_patch.sh` | binds the patched libcrypto over the APEX copies (run from init.rc) |
| `usb/dessert.cfg` | user settings: `MODE` (ask/live/install/boot), `DENSITY`, `RESOLUTION`, `LOAD_I915`, ... |
| `tools/make_dessert86_image.sh` | builds the flashable Project Dessert x86 USB image into `dist/` |
| `usb/audio/` | audio HAL config for the HDA card |
| `usb/ksu/` | KernelSU's manager app and daemon (installed on the stick by `build.sh`) |
| `usb/out/BOOTX64.EFI` | **current kernel** (build #30: #29 + Project Dessert x86 boot menu), boots directly from UEFI |
| `usb/patched/`, `usb/libkm_compat.so` | patched Google libraries; `usb/patched/MANIFEST` (generated) lists each patch with the sha256 of its original |
| `tools/swiftshader-android/` | builds SwiftShader as Android's Vulkan HAL (docker + NDK) for AMD GPUs |
| `usb/kmod/` | `btusb`, `btintel`, `btrtl` built for kernel #29 |
| `usb/installer/` | Alpine `sfdisk`/`mke2fs`/`e2fsck`/`mkfs.fat`/`blkid` + musl (`tools/fetch_installer_tools.sh`) |
| `usb/a11y/` | stage0 screen reader: `start.sh`/`stop.sh` + `espeakup`, `espeak-ng` (English), `amixer` (`tools/fetch_a11y_tools.sh`) |
| `usb/firmware/` | Intel Wi-Fi + Bluetooth firmware, `regulatory.db` |
| `usb/soft_gk`, `gatekeeper/` | software Gatekeeper binary and source |
| `usb/make_super.py`, `make_bootdisk.py`, `make_initramfs.py` | build `super.img`, the fake ChromeOS boot disk, the stage0 initramfs |
| `kernel/configure_whl.py` | kernel config for this laptop (from Google's recovery kernel config) |
| `kernel/fetch_kernel_sources.sh` | fetches the kernel tree, the AOSP clang and KernelSU into the `dessert-ksrc` volume |
| `kernel/kernelsu/apply.sh` | builds KernelSU into the kernel (`drivers/kernelsu`, `CONFIG_KSU=y`) |
| `kernel/isa_emu_patch/` | instruction emulator + `apply.sh`/`build.sh`, `debug_cmdline.txt` |
| `kernel/build_kernel.sh` | builds the whole kernel (patches, config, modules, initramfs) in the `dessert-kbuild` container |
| `kernel/stage0_modules.txt` | the modules the stage0 initramfs carries (see `kernel/make_stage0_initramfs.sh`) |
| `kernel/ashmem_shim/` | C memfd ashmem shim |
| `kernel/isa_emu_test/` | QEMU tests: the emulator (16 instructions), `run_isa_qemu.py` and `run_ksu_qemu.py` (KernelSU in the kernel), hwdetect, `run_installer_sata.py` (installer on emulated SATA disks, disk menu, USB refused), `run_installer_dualboot.py` (next to Windows) and `run_installer_emmc.py` (eMMC; skipped where QEMU cannot create one), sharing `installer_qemu.py` |
| `isa-emu/` | known-answer tests for the emulator core (`kernel/isa_emu_patch/isa_emu_core.c`) |
| `tools/` | image extraction (`android_image.py`), ISA scanner (`isa_scan.py`), binary patchers, and the new-build porting tools (`port_build.sh`, `check_new_build.py`, `ota_check.py`/`ota_apply.py` for Google delta updates, see [`porting.md`](../porting.md); `google_delta_feed.py` lists Google's deltas for the Updater app, see [`docs/system-update.md`](system-update.md); `qemu_boot_test.py` boots the whole system in QEMU/KVM to Google's desktop) |
| `lapis/BUILD` | the Google build this repo is ported to (id, version, download URL) |
| `lapis/` | download script, ISA scan results, QEMU userspace harness |

## Using it

### Project Dessert x86 USB image variants

#### 1. Standard Live & Installer Image (`Dessert86-YYYYMMDD.img`)
- **p1 (`EFI`)**: 256 MiB FAT32 ESP.
- **p2 (`DESSERT`)**: 6 GiB FAT32 (`super.img`, installer, patches).
Booting shows the **Project Dessert x86 boot menu** with a 10-second timeout:
- **1) Live from USB** (runs purely in RAM/tmpfs; nothing saved).
- **2) Install or update on internal SSD** (erases the internal disk and installs Project Dessert x86).
- **3) Boot the installed system** (offered and default when an internal install exists).

#### 2. Looper Persistent Image (`Dessert86-looper-YYYYMMDD.img`)
Creates a full portable install directly inside the flash drive image, matching the internal disk layout:
- **p1 (`DESSERT_EFI`)**: 512 MiB FAT32 ESP.
- **p2 (`DESSERTSYS`)**: 12 GiB FAT32 (`super.img`, firmware, modules, `MODE=boot`; as `install.sh`, room for the Updater app to stage a second `super.img`).
- **p3 (`DESSERT_META`)**: 64 MiB ext4 (`/metadata`).
- **p4 (`DESSERT_DATA`)**: `--data-size` GiB ext4 (`/data`; default 8), grown to fill the stick at its first boot.

> **Sparse capacity on host vs physical drive size:**
> On the host file system, the image is created as a sparse file: the userdata partition only occupies its ext4 metadata on disk, so the `.img` file is only **~6.5 GB** physically whatever `--data-size` is.
> However, when writing to a physical USB drive (`dd`, Rufus, Etcher), the drive must be larger than the whole image: about 13 GB plus `--data-size`. The default **8 GB** needs a **32 GB or larger stick** (a 16 GB stick only takes `--data-size 1`, too small for the Updater app, which needs about 4 GB free on `/data` while it downloads).
> There is no need to match the stick: at the first boot `hook.sh` grows `DESSERT_DATA` to the end of the USB stick when at least 1 GiB is free after it (`DATA_GROW=auto` in `dessert.cfg`; `DATA_GROW=0` turns it off).

### Install to the internal disk (NVMe, eMMC or SATA)
Boot the stick and select option 2 ("Install or update Project Dessert x86 on this laptop's internal SSD"), or set `MODE=install` in `dessert/dessert.cfg`.

The target is the internal NVMe or **eMMC** disk (an eMMC is recognised by its MMC device type: SD cards, card readers and the stick are never targets; the eMMC's boot/RPMB areas are left alone). With more than one internal disk the installer lists them and asks; `INSTALL_DISK=nvme0n1` (or `mmcblk0`) in `dessert.cfg` answers that. When it finds no internal disk it says why and stops.
A **SATA disk** (M.2 SATA or 2.5") is a target too, listed after an NVMe/eMMC: it is recognised by being owned by the SATA driver (libata), so a USB stick, a USB-SATA adapter or a card reader is never a target. With an NVMe *and* a SATA disk, Enter takes the NVMe; choose the SATA disk in the list or set `INSTALL_DISK=sda` in `dessert.cfg`.
The BIOS must show the disk in **AHCI** mode (not Intel RST/RAID), otherwise Linux may not see it. (On a Dell the setting is *SATA/NVMe Operation*: `RAID On` or `AHCI/NVMe`. Changing it can stop Windows from starting: look up "switch to AHCI without reinstalling Windows" first. The kernel has the Intel VMD driver, `CONFIG_VMD=y`.)
Minimum disk size 24 GB. eMMC controllers on the PCI bus work (`sdhci-pci`); ACPI-only ones (some AMD and older Atom parts) are not supported.

#### Installation Modes
When installing onto a drive with existing operating systems (Windows or Linux), the installer offers an interactive choice:

- **1) Dual-Boot (Recommended — alongside Windows or Linux):**
  > [!IMPORTANT]
  > **Unallocated Free Space Required:** Dual-boot requires unallocated (unpartitioned) space on the target disk (at least 20–24 GB recommended; 12 GB for the `DESSERTSYS` system partition + remaining space for `DESSERT_DATA` userdata).
  >
  > - **Windows:** Open *Disk Management* (`diskmgmt.msc`), right-click your `C:` partition, select **Shrink Volume**, and specify at least `24000` MB (24 GB) to leave as unallocated space.
  > - **Linux:** Use GParted or `parted` to shrink an existing partition and leave unallocated space at the end of the disk.
  >
  > The installer preserves all existing OS partitions and the shared EFI system partition. It creates `DESSERTSYS` (12 GB FAT32) and `DESSERT_DATA` (ext4) within the unallocated space.
  > - **Linux / GRUB:** Automatically adds `Googlebook OS (Project Dessert x86)` to your GRUB menu (via `custom.cfg`) without menu duplicates.
  > - **Startup menu (rEFInd):** Windows Boot Manager (the blue menu) cannot start the Project Dessert x86 kernel (0xc000007b). The installer copies `Setup-Boot-Menu.bat`, `Restart-to-Dessert86.bat` and a `refind` folder into the EFI partition (`\EFI\dessert86\`; they are also in `dessert/` on the stick). Run `Setup-Boot-Menu.bat` as Administrator in Windows from a folder that also holds `refind`: it installs rEFInd 0.14.2 (`tools/fetch_refind.sh`, sha256-pinned) to `\EFI\refind\`, puts it first in the UEFI startup order, keeps a "Googlebook OS (Project Dessert x86)" F12 entry, and removes Project Dessert x86 items from the blue menu. The menu (Windows default, 5 s) is `\EFI\refind\refind.conf`; your edits survive re-running the script. With Secure Boot on it starts through shim (`docs/secure-boot.md`). `Restart-to-Dessert86.bat` restarts straight into Project Dessert x86 once.

- **2) Full clean install (Erases entire disk):**
  Lays out the entire disk cleanly: `DESSERT_EFI` 512M (ESP), `DESSERTSYS` 12G FAT32 (system), `DESSERT_META` 64M ext4, and `DESSERT_DATA` (remaining space for user apps/data). To prevent accidental data loss, it requires confirming by typing the drive's serial number.

- **3) Start Live Desktop:**
  Configures a one-time live session in RAM without writing to the disk.

- **If Dessert is already installed:**
  The installer offers **1) Update** (keeps your apps and data, updates system files and kernel), **2) Reinstall** (clean wipe), or **3) Only save logs**.
  On an install with an 8 GiB system partition (before December 2026), Update offers to grow it to 12 GiB (type `GROW`; the data partition gives the room, apps and data stay), so the Updater app can install new Google builds.

During installation, live progress bars indicate system image and driver/firmware copying, followed by fast sha256 verification.

### Accessibility (screen reader)

- **Boot menu and installer are spoken** (kernel #46 and newer). The kernel has Speakup built in; `usb/a11y/` on the stick holds `espeakup` +
  `espeak-ng` (English) + `amixer` (about 10 MB, from Alpine, filled by `tools/fetch_a11y_tools.sh`). Stage0 copies it to RAM, unmutes the
  laptop's sound card, starts the reader and reads the boot menu and every installer message aloud; typed characters are echoed. The boot
  menu waits 60 s instead of 15 (`A11Y_MENU_TIMEOUT`), progress is announced every 10 percent, and the drive serial you must type before an
  erase is also spelled out character by character. The confirmation itself is unchanged. `A11Y=0` in `dessert.cfg` turns it off.
  Works on laptops whose sound card the kernel brings up by itself (legacy Intel HDA: most pre-2021 laptops), and on newer Intel ones whose HDA
  controller waits for the GPU driver (Raptor Lake: `start.sh` loads i915/xe itself first). SOF-only machines have no sound
  at that stage, so no speech there (logged as `a11y: no sound card`). Nothing is spoken before the stick's kernel starts (the firmware's own
  boot-device menu is outside Project Dessert x86). Test: `kernel/isa_emu_test/run_a11y_qemu.py usb/out/BOOTX64.EFI` (emulated Intel HDA, records the audio).
- **Android**: set `ACCESSIBILITY=talkback` in `dessert.cfg` and Google's TalkBack (already in the image, with Google TTS) is switched on at the
  first boot.

### Debugging workflow
The system writes logs to its own `DESSERTSYS` (or `DESSERT`) partition. To read them, boot the stick, choose
menu **2**, then **3 (Only save its logs)** (or 1 to update too), and read `dessert/logs/boot-N/nvme-logs/` on the stick from a computer. Each boot dir has
`kmsg.log`, `stage0-dmesg.txt`, rotated `logcat.txt*`, `crash.txt`, `hw.txt`, `audio.txt`, `fat-check.txt` (was the previous shutdown clean,
how the previous boot's shutdown step ended, a read-only `fsck.fat -n` when it was not clean, see `usb/stick_fat.sh`), `fat-shutdown.txt`
(the shutdown watcher: armed at boot; failures, with what was still writing, appended at shutdown), and `pstore-prev/`.
FAT has no journal: always shut down from Android's power menu, not the physical power button.

### Display size
`DENSITY=auto` (the default) picks the density from the screen's resolution; a number sets it, and 260 is Google's own. `RESOLUTION=` (empty by
default: the screen's own) makes Android render at a larger logical size that the display scales down, for example `2400x1350` on a
1920x1080 panel: bigger = smaller UI. Both are in Dessert Toolbox too. If you changed Settings → Display → Display size, reset it to Default.

## Building from scratch

Needs macOS or Linux with docker, python3, qemu (for tests) and ~30 GB free. The build images used:
`dessert-kbuild` (`kernel/docker/Dockerfile`) and `dessert-erofs` (`tools/erofs-docker/Dockerfile`).

1. **Google's OS image:** `lapis/dl.sh` downloads the `recovery.zip` named in `lapis/BUILD` from
   `dl.google.com`. Extract the recovery disk image from it, then pull the logical partitions (system,
   vendor, product, system_ext, system_dlkm, vendor_dlkm; slot `_a`) out of `super` with
   `tools/android_image.py DISK.raw lapis/parts NAME...` (run it with just `DISK.raw` to list the names).
2. **`super.img`:** `usb/make_super.py OUT/super.img OUT/super.layout system_a=... vendor_a=...`
   (system_a first). It must stay under 4 GB (FAT32).
3. **Kernel source:** AOSP `kernel/common`, branch `android17-6.18-lts`, commit
   `8591b9b10dc02509971fa67932853ada7342e29a` (6.18.70), and the AOSP clang prebuilt. `kernel/fetch_kernel_sources.sh`
   fetches all of it into the docker volume `dessert-ksrc` (`/build/{src,inputs,out}`): the kernel tree,
   `clang-r584948b` (LLVM 22.0.1, the toolchain the shipped kernel was built with; the AOSP prebuilts
   repo publishes the `b` build of that clang, not the `c` one) and the KernelSU sources
   (`/build/inputs/KernelSU`, tag v3.3.2).
4. **Config:** `kernel/configure_whl.py RECOVERY_KERNEL.config /build/out/.config`, then `make olddefconfig`;
   set `CONFIG_CMDLINE` from `kernel/isa_emu_patch/debug_cmdline.txt` (`debug_config.sh`) and
   `CONFIG_INITRAMFS_SOURCE=/build/out/dessert_stage0.cpio`.
5. **Patches:** in the volume, `kernel/isa_emu_patch/apply.sh`, `kernel/ashmem_shim/apply.sh`, and the i915
   scripts `kernel/isa_emu_patch/i915_color_pipeline.sh` (dummy plane COLOR_PIPELINE for the HWC) and
   `i915_edp_colorspace.sh` (eDP always gets default colorimetry; BT.2020 made the panel pale) and
   `i915_edp_no_colorspace.sh` (no Colorspace property on eDP at all, from kernel #25) and
   `i915_edp_full_range.sh` (eDP always full-range RGB, from kernel #27) and `i915_ignore_gamma.sh`
   (ignore userspace gamma/degamma/CTM: the HWC loads an xe LOG_GAMMA_LUT curve into GAMMA_LUT, kernel #29), and
   `kernel/isa_emu_patch/debug_selinux.sh` (the `dessert_permissive` parameter of the kernel command line: without it the
   kernel is not permissive, Android's init enforces SELinux and the boot stops right after "init: Loading SELinux policy"). The same script
   adds the switch that `SELINUX_ENFORCE=1` needs (kernel #106 and later); a kernel without it leaves blocking off without an error.
   For the Surface Laptop 7 (Intel) also `kernel/isa_emu_patch/surface_sl7_sam.sh` and `python3 kernel/isa_emu_patch/sdw_sl7.py`
   (see HANDOFF.md); both only touch modules. And `kernel/kernelsu/apply.sh`, which copies KernelSU's
   kernel sources into `drivers/kernelsu` and hooks them into `drivers/Makefile` and `drivers/Kconfig`
   (`CONFIG_KSU=y`, `CONFIG_KSU_X86_PATCH_SYSCALL_DISPATCHER=y` come from `kernel/configure_whl.py`).
6. **Build:** `kernel/isa_emu_patch/build.sh` (in `dessert-kbuild`), then `make modules_install` into
   `usb/modroot`, then `usb/make_initramfs.py usb/modroot usb/stage0.cpio`, copy it to
   `/build/out/dessert_stage0.cpio`, and build again so it's embedded. `arch/x86/boot/bzImage` is
   `BOOTX64.EFI`. `btusb.ko`/`btintel.ko`/`btrtl.ko` from `/build/out/drivers/bluetooth/` go in `usb/kmod/`.
7. **Test the emulator:** `kernel/isa_emu_test/run_isa_qemu.py usb/out/BOOTX64.EFI` (expects 16/16 PASS),
   and `kernel/isa_emu_test/run_ksu_qemu.py usb/out/BOOTX64.EFI` (expects KSU_QEMU_TEST_PASS: KernelSU
   came up, its version is one the manager app accepts, and the x86_64 syscall dispatcher was patched).
8. **Userspace pieces:** `tools/fetch_installer_tools.sh`; `gatekeeper/build.sh` (needs `gatekeeper/libs/`
   from the image: `libc`, `libdl` from the runtime APEX, `libbinder_ndk`, `libcrypto`, `liblog`);
   patched libraries with `tools/patch_libz_adler.py` and `tools/sha_redirect.py`. The hashes in
   `hook.sh`/`apex_patch.sh` pin the exact originals they apply to. KernelSU's manager app and daemon
   come from the KernelSU release (`build.sh` puts them in `usb/ksu/`).
9. **Firmware:** from linux-firmware (`intel/iwlwifi/iwlwifi-9000-pu-b0-jf-b0-46.ucode`,
   `intel/ibt-17-16-1.{sfi,ddc}`); `regulatory.db*` from the vendor image.

## Updating Googlebook OS
Android's built-in updater can't work here (it expects Google's A/B partitions and kernel). Moving to a newer lapis build is
mostly automated; [`porting.md`](../porting.md) is the full procedure:
1. `tools/check_new_build.py` says whether a newer build exists; put it in `lapis/BUILD` and run `./build.sh` to fetch it;
2. `tools/port_build.sh --isa` re-applies every binary substitution (libz, libcrypto, libkm_compat, the VINTF manifest) to the new
   files, writes `usb/patched/MANIFEST` with the sha256 of each original, checks every path/line/property the boot scripts rely on,
   and scans for instructions the emulator doesn't cover (add `--write` once it reports 0 FAIL);
3. `sh tools/test_port_scripts.sh` runs the scripts' patch-binding logic under the stick's busybox;
4. copy to the stick and run **1 (Update)**; `PATCH-STATUS N applied, 0 not applied` in `stage0-dmesg.txt` confirms the patches
   bound. Data carries over; going back to an older build requires a data wipe.

## Safety
- Full clean install erases the **entire** internal disk (NVMe, eMMC or SATA); typing the serial number is required. Dual-boot mode preserves existing OS partitions and only writes into unallocated free space.
- SELinux runs **permissive** unless `SELINUX_ENFORCE=1` (beta, off by default: [`selinux-enforce.md`](selinux-enforce.md)), and the security
  services are software stand-ins. Files are encrypted only if that was chosen when installing ([`data-encryption.md`](data-encryption.md)).
  Don't treat this as a secure device.
- The ISA emulator runs in the kernel's `#UD` handler; a bug there is a kernel bug.
