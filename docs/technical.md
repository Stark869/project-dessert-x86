# Project Dessert x86: technical reference

For people who build it, change it or want to know why something works the way it does. How to get it onto a laptop is in the
[README](../README.md); what to know before changing something is in [`HANDOFF.md`](../HANDOFF.md).

## Try it: build and flash in 3 steps

A build needs about 35 GB of disk space and half an hour to an hour, most of it for the download. Google's system is not in this
repository: the build gets it from Google.

| Computer | Needs | Command |
|---|---|---|
| Linux (beta) | Python 3.8 or newer; it offers to install it | `./build-linux.sh` |
| Windows | Python 3.8 or newer; it offers to install it | `build.cmd` |
| macOS (beta, not yet run on a real Mac) | nothing; it offers to download Python into the folder | `sh build-mac.command` |
| Linux and macOS, with more options | docker (running), python3, curl | `./build.sh` |

Without options they ask what to build:

| Option | Result in `dist/` | For |
|---|---|---|
| `--standard` | `Dessert86-DATE.img` | A stick with the installer that also runs Android without saving anything |
| `--looper` | `Dessert86-looper-DATE.img` | A stick that is an installation: apps, accounts and settings stay on it. `--data-size N` for more than 8 GB at first |
| `--auto` (only `build.sh`) | as `--looper` | The same, set up for the computer it is built on |
| `--dry-run` | nothing | Shows what would be downloaded and how large it is |

What is downloaded: six partitions out of Google's recovery image (they are read from the middle of the 7.7 GB file, which is never
unpacked as a whole), busybox, and from this project's releases the drivers, firmware and graphics drivers that are too large for git.
Every file is compared with a checksum in this repository.

Write the image with Rufus (**DD mode**), balenaEtcher or `dd`, and start the computer from the stick.

`build.cmd`, `build-linux.sh` and `build-mac.command` run `tools/build_windows.py`, which needs nothing but Python: `tools/imgfs.py` writes the partition table and the FAT32 and
ext4 file systems. The image has the same files as the one from `build.sh`. `build.sh` knows two things more: `--dualboot`, and the motion sensor
program of the Latitude 7320. On Fedora and other systems with SELinux the docker mounts get their label from the scripts; leave SELinux on.

## Status

What works for users is in the README's [table](../README.md#-what-works). This one says what does the work.

| Part | How |
|---|---|
| Graphics, Intel 6th gen and newer | Google's own Vulkan driver, over `i915` or (Lunar Lake and newer) `xe` |
| Graphics, AMD | Mesa's RADV, [below](#amd-graphics-experimental-radv-or-software-rendering) |
| Graphics, Intel 4th and 5th gen | Mesa's hasvk, [below](#4th-and-5th-gen-intel-haswell-broadwell-experimental) |
| Colours | The kernel ignores the colour curves Google's composer sends: they are made for another driver and turn black into grey |
| Colour depth | `COLOR_DEPTH=8` or `10`: Google's composer never asks a screen for fewer bits per colour, so the kernel limits it (`color_depth` in `kernel/small_changes.py`) |
| Ultrawide monitor | `ULTRAWIDE_HDMI=1`: 3440x1440 at 50 Hz on Intel's HDMI output, which up to the 9th generation is too slow for 60 Hz (`ultrawide` in `kernel/small_changes.py`) |
| Night Light | Tinted while drawing, as the kernel ignores the display's own way. `NIGHTLIGHT_FIX`, after [gbos86-nightlight-fix](https://github.com/VigneshVijayK/gbos86-nightlight-fix) |
| Sound | Intel HDA and SOF/SoundWire, AMD ACP. `hook.sh` writes Google's sound configuration for the card that is there |
| Wi-Fi, Bluetooth | Linux drivers and firmware: Intel, Realtek, MediaTek, Qualcomm, Broadcom, Marvell |
| Slow Wi-Fi with Intel cards | `wifi_resume.sh` reconnects: Wi-Fi 7 after each sleep, older ones only when the link stays slow. `WIFI_RESUME`, log `wifi-resume.txt` |
| Cameras | USB webcams as they are. Latitude 7320: Intel's camera program with the tuning from its Windows drivers (`tools/ipu6hal/`, not shared). Others with an IPU6: Intel's public camera pack for the sensors in `SUPPORTED` of `usb/installer/bin/ipu6-intel-camera.sh` (OV02C10, OV5675), `camera.txt` in the logs names the rest |
| Motion sensors | `sensors/`; rotation follows them on convertibles and tablets |
| Fingerprint | `fingerprint/`: Goodix, Synaptics/Validity, FocalTech, ChromeOS readers, and Broadcom ControlVault 3 (`0a5c:5843`, works on one Latitude 5420). `FINGERPRINT=0` switches it off |
| Screen lock | `gatekeeper/` checks PIN and password in software |
| Keys | Google's software KeyMint. Keys that only open with the screen lock do not work: it does not believe our Gatekeeper |
| Phones' apps for ARM | Berberis on AMD, Houdini on Intel, the latter through [libnb](https://github.com/SGNight/libnb): [`arm-translation.md`](arm-translation.md) |
| Windows drives | `kernel/dessert_ntfs`, and a changed copy of Android's vold. `NTFS_DRIVES`, off by default |
| GPS of a built-in modem | [CapivaOS](https://github.com/mateusseiboth/android_device_pc_x86_64)' modem service (`modem/`). No calls or mobile data: Google's system has no part for them |
| Root for apps | KernelSU, [below](#root-for-apps) |
| Updates | Signed, put in place by stage0 and taken back if Android does not start: [`system-update.md`](system-update.md). Google's own updater is off; it expects Google's partitions |
| Secure Boot, encryption, SELinux | [`secure-boot.md`](secure-boot.md), [`data-encryption.md`](data-encryption.md), [`selinux-enforce.md`](selinux-enforce.md) |

Not possible: whatever asks Google whether this is a Googlebook (Magic Pointer, AICore). The proof comes from a chip only they have.

## How it works

```
firmware
└─ EFI/BOOT/BOOTX64.EFI         our kernel; with Secure Boot, shim starts it
   └─ usb/stage0_init.sh        inside the kernel, with busybox
      ├─ looks for a stick (volume DESSERT) and an installation (DESSERTSYS), and asks which one if there are both
      ├─ usb/dessert.cfg        settings; also puts a downloaded update in place
      ├─ usb/install.sh         only if that was chosen; Android does not start then
      ├─ super.img              Google's partitions, opened read-only under /new
      ├─ usb/hook.sh            everything that has to be different on an ordinary computer
      └─ /new/system/bin/init   Google's Android
```

Google's files are never changed on the disk. `hook.sh` places others over them with bind mounts, before Android starts, and adds the
services in `dessert.rc`. So almost everything can be tried out by changing a file on the stick, without building a kernel.

### Instructions the processor does not have

Google built the system for its own laptops. It uses SHA-NI, GFNI, AVX-VNNI, AVX-IFMA and the 256-bit forms of VAES and VPCLMULQDQ, and
older processors stop at them. Two things help:

- **The kernel does them itself** (`kernel/isa_emu_patch/`): it handles the processor's "unknown instruction" error, works out the result
  and goes on. That is right for every program but takes about a microsecond each time.
- **The libraries that use them most are replaced** (`usb/patched/`): `libz`, whose checksum has a version without them, and `libcrypto`,
  which we build from Google's source (`tools/boringssl-android/`) and which finds out for itself what the processor can do. Chrome's
  network part has a `libcrypto` of its own and gets one too.

A replacement is only used over the exact file it was made for: `usb/patched/MANIFEST` has the checksum. After a new Google build the
others stay, the system is slower, and `stage0-dmesg.txt` has a line `PATCH-STATUS N applied, M not applied`. Three scripts do it, as each
can reach different files: `early_patch.sh` (before the system is opened, for the program that opens it), `hook.sh`, and `apex_patch.sh`
(libraries inside APEX packages, once Android has opened those).

AVX2 cannot be done this way: Google's very first program uses it before anything else, for almost everything. A processor without it gets
a message instead of a start.

### Hardware only a Googlebook has

A Googlebook has a security chip and a small second system, Trusty, for keys and passwords. Android waits for their answers. `hook.sh`
takes their services out of Android's lists or puts something else there:

| Without it | Because | Instead |
|---|---|---|
| "System process not responding" | Weaver waits for the chip | Not in the list; Android can do without |
| Settings stops when a password is set | Gatekeeper waits for Trusty | `gatekeeper/` |
| No keys, no sign-in | KeyMint waits for Trusty | Google's software version, with `libkm_compat.so` |
| The Linux terminal does not start | Secretkeeper waits for Trusty | Not in the list |
| Setup stops: "Failed to create shared Bitmap" | `/dev/ashmem` is a Rust driver of Google's kernel | `kernel/memfd-ashmem-shim.c` |
| The stick's files are damaged | Android checks every FAT volume it finds, also ours | It does not get to see that one |

### Root for apps

[KernelSU](https://github.com/tiann/KernelSU) is part of the kernel. Its app is installed at the first start and decides which apps may
use `su`. The kernel only listens to the app from KernelSU's own releases, by its signature, so one from Google Play does not work.
`KSU_MANAGER=0` leaves the app out. Since Linux 6.9 system calls no longer go through a table that could be changed; KernelSU then
changes the code that chooses (`CONFIG_KSU_X86_PATCH_SYSCALL_DISPATCHER`).

#### An app has root, but says it has not

Nobody signs in to user 0 on this system. Google keeps it for the system itself, and you are user 10. Some root apps start a helper
that runs as user 0 and looks for the app there. It does not find it, and the app says that root was refused or that its helper could not
start. InstallerX and Shizuku are examples. KernelSU is not the cause.

In a root terminal, this makes such an app known to user 0. Then close the app and open it again:

```sh
pm install-existing --user 0 com.rosan.installer.x.revived
```

Put the name of your app's package there; for Shizuku it is `moe.shizuku.privileged.api`. This does not help an app whose helper sends its
answer as a broadcast, because that does not cross from user 0 to user 10. InstallerX's own root mode is one of those, and only its
developers can change that.

Your files are in `/data/media/10`. To see USB drives in a root terminal, set the terminal's mount namespace to Global in KernelSU (App
Profile).

## Tested laptops

What people have reported, on the build they had at the time. Much has been added since, so "no sound" in an old report may be over.
Reports are welcome in #hardware-reports on [Discord](https://discord.gg/GzF5mC4rzY) or as an issue.

| Computer | Processor | Worked | Did not, or not tried |
|---|---|---|---|
| **Everything, or nearly** | | | |
| Dell Latitude 7320 Detachable | 11th gen | All of it, both cameras, fingerprint and rotation included | The maintainer's computer |
| Dell Latitude 5420 | 11th gen | Wi-Fi, Bluetooth, sound, touchpad, webcam, special keys | |
| HP Elite x2 1012 G2 | 7th gen | Pen, touch, sound, rotation, volume buttons | |
| Dell Latitude 5300 | i5-8365U | Wi-Fi, Bluetooth, sound, touchpad, brightness, battery, installed | Sleep |
| Dell Latitude 5300 2-in-1 | i7-8665U | The same, with touch, pen, webcam and sleep | Light of the microphone key |
| Dell Latitude 5290 2-in-1 | i5 | Sound (was very quiet at first) | Short report |
| Lenovo ThinkPad T480 | i5-8350U | Wi-Fi, Bluetooth, sound, touch, webcam, installed | Slow to wake; Wi-Fi off and on after sleep |
| Lenovo ThinkPad T470 | 7th gen | "Works" | Short report |
| HP Envy 13-aq0xxx | i5-8265U | "Works great", from the stick and installed | |
| Acer Aspire Lite AL15-52 | i5-1235U | Wi-Fi, Bluetooth, sound, webcam, card reader | |
| Intel NUC8BEH | i3-8109U | Wi-Fi, Bluetooth, external monitor | Sound not tried |
| **In part** | | | |
| Dell Latitude 3380 | i5-7200U | Wi-Fi, sound, webcam, installed | Bluetooth (Qualcomm) |
| Dell Inspiron 7391 2-in-1 | i7-10510U | Wi-Fi, Bluetooth, touch, webcam, installed | Sound (SOF) |
| Lenovo ThinkPad T14 Gen 2 | i5-1135G7 | Wi-Fi, Bluetooth, installed | Sound, webcam |
| Realme Book Slim | i5-1135G7 | Wi-Fi, Bluetooth, webcam | Sound |
| Lenovo Yoga Slim 7 14ILL10 | Lunar Lake | Sound | |
| HP Pavilion Power 15 | i7-7700HQ, GTX 1050 | Wi-Fi, Bluetooth, webcam | Sound at the time; the NVIDIA chip |
| HP OmniBook 7 | Core Ultra 5 225U | Screen, touchpad, keyboard | Wi-Fi (BE201) |
| Fujitsu Arrows Tab V727 | m3-7Y30 | Wi-Fi, Bluetooth, sound | "Mostly works" |
| Microsoft Surface Pro 4 | i5-6300U | Screen, keyboard, touchpad, microphones | Wi-Fi, Bluetooth, touch, cameras at the time |
| Microsoft Surface Laptop 7 (Intel) | Core Ultra 7 266V | [Below](#microsoft-surface-laptop-7-intel-core-ultra-7-266v--lunar-lake) | HDMI sound |
| Dell XPS 16 (2026) | Core Ultra | Starts | Refresh rate, Wi-Fi, camera |
| Framework Laptop 13 Pro | Core Ultra 5 325 | Starts | Black screen, firmware added since |
| MSI Modern 15 B7M | Ryzen 5 7530U | Desktop, sound, video | Touchpad; the pointer is a red square |
| HP OmniBook 5, Acer Aspire A515-46 | Ryzen 7 8840U, Ryzen 3 3350U | Desktop | |
| **Not at all** | | | |
| ASUS X441NA | Celeron N3350 | | No AVX2 |
| HP 14-ne0013dx | Intel | | No logs |

## Other laptops (generic Intel gen 6+ and AMD touchpad GPIO support)

The kernel comes with nearly every driver for laptops as a module. `usb/hwdetect.sh` lets each device name the driver it wants, as Linux
distributions do, and repeats that until nothing new turns up. Firmware comes from `dessert/firmware`.

**`logs/boot-N/hwdetect.txt`** is the file to send when something is missing: what the computer is, devices without a driver, firmware that
was asked for and not found, sound cards and codecs, inputs, and the options each driver has. An option can be tried without building
anything: `MODOPTS="xe.enable_panel_replay=0"` in `dessert.cfg`.

Sound is the part that most often needs work, because Google's sound service wants to know the names of the volume controls. NVIDIA
graphics have no driver. Wi-Fi of the newest computers depends on firmware that comes out later than they do.

## Microsoft Surface Laptop 7 (Intel, Core Ultra 7 266V / Lunar Lake)

Works: Wi-Fi, Bluetooth, keyboard, touchpad, touch screen, speakers, headset, microphone, camera, battery, sleep. Not: sound over HDMI. What is special:

| Part | Where |
|---|---|
| Keyboard, battery, fan: behind Microsoft's own controller | `kernel/small_changes.py` |
| Speakers and microphone: two SoundWire chips | `kernel/small_changes.py`, `usb/audio/*surface_laptop_7.xml` |
| Touchpad: sends pictures of the fingers | iptsd, `usb/surface/iptsd-run.sh`, built by `tools/build_surface_tools.sh` |
| Camera: OV02C10 on an IPU7 | `kernel/surface_webcam/` (it also finds the front camera of other laptops with Lunar or Panther Lake) |
| Lid and sleep | `usb/surface/sleep-guard.sh` |
| Double pictures, a screen that freezes | `XE_PARAMS="enable_fbc=0 enable_psr=0"` in `dessert.cfg` |

With thanks to nierdal, who worked out the controller, the sound and the touchpad in linux-surface's issue 1710, and to alex-lentz for the
version of iptsd.

### AMD graphics (experimental: RADV, or software rendering)

Google's system has a Vulkan driver for Intel, and a memory allocator that does not know AMD either. If `hook.sh` finds no Intel graphics but another
driver at work, it replaces both:

- **The Vulkan driver** by Mesa's RADV (`tools/radv-android/`). If RADV cannot be used, or with `GPU_VULKAN=swiftshader`, by SwiftShader
  (`tools/swiftshader-android/`), which draws with the processor: slow, but it shows a desktop on almost anything.
  AMD chips in PCs cannot read ASTC and ETC2, the packed textures of most Android games, so RADV unpacks them. On Vega and older Ryzens it
  missed the last column or row of some small sizes (thin magenta or black lines); `tools/radv-android/unpack_blocks.c` corrects that, and
  `tools/vulkan-test/run_unpack.py` checks it with Mesa's stand-in for five AMD chips.
- **The allocator** (`libminigbm_gralloc.so`, `libgbm.so`) by copies in which a part for another chip answers to `amdgpu`
  (`tools/patch_minigbm.py`).

Blur behind windows and separate layers for the display are switched off with it. `GPU_SOFTWARE=0` prevents all this and `1` forces it; `GPU_UI`
chooses between Vulkan and OpenGL for the desktop.

**Video** is decoded by the processor there. With `AMD_VIDEO=1` (off by default, not yet tried on a real AMD laptop) the graphics card does it:
`hook.sh` puts Mesa's decoder (`patched/radeonsi_drv_video.so`, `VK=amd_video tools/radv-android/build.sh`) in the place of Google's Intel one,
allows Google's video service the few system calls it needs, and tells it the driver's name. H.264, HEVC and VP9, and AV1 from Ryzen 6000 on.
Tried with `tools/amd-video/` in Google's real service with pretended cards: that shows that the parts fit together, not what a real card draws.

Known: some HEVC videos do not play, and the pointer can be a red square.

Tests: `tools/test_gpu_select.sh` for the choice, `tools/vulkan-test/run.py` for the drivers among Google's libraries.

### 4th and 5th gen Intel (Haswell, Broadwell; experimental)

These have AVX2, but not enough for Google's graphics driver. **Nobody has reported a start on one with this build yet.**

- **Graphics:** Mesa's hasvk, from the same source as RADV (`VK=intel_hasvk tools/radv-android/build.sh`), with corrections for Android and Chrome in
  `tools/radv-android/patch_mesa_hasvk.py`, made after Mesa's own driver for newer Intel graphics; `tools/vulkan-test/run_hasvk.py` tests them. Black screen: `GPU_VULKAN=swiftshader`.
- **Processor:** the kernel also does RDSEED, CLFLUSHOPT, ADCX and ADOX for them.
- **Touchpad:** their chipset's driver for the pin that reports a touch (`PINCTRL_LYNXPOINT`).

Missing: video decoding by the graphics chip, and Atheros' older Wi-Fi and Bluetooth. The 2nd and 3rd generation have no AVX2 and cannot run Google's system.

## Repository map

| Folder | What is in it |
|---|---|
| `usb/` | What is on the stick and on an installed disk. The scripts of the start are described [above](#how-it-works); `dessert.cfg` has the settings, `installer/` the partitioning programs, `patched/` the replaced libraries, `a11y/` the screen reader for the menu |
| `kernel/` | Our kernel: `sources.env` (which one), `options.txt`, `patch_tree.sh` (every change), `build_kernel.sh`. Our own drivers are in folders `dessert_*` |
| `kernel/isa_emu_test/` | Tests of the kernel, and of the installer, in virtual computers |
| `tools/` | Building images and updates, moving to a new Google build, building drivers, and the tests (`run_tests.sh`) |
| `lapis/` | Which Google build this is made for (`BUILD`), and the scan for instructions |
| `updater-app/`, `gamebar-app/`, `appcast-xposed/` | Dessert Toolbox, Dessert Game Bar, and a module for the phone that App Cast talks to |
| `fingerprint/`, `gatekeeper/`, `sensors/`, `thermal/`, `modem/` | Android services for hardware |
| `framework-overlay/`, `systemui-overlay/` | Small changes to Android's settings |
| `docs/` | This and the other documents; `docs/superpowers/` has the plans of larger changes |

## Using it

### Project Dessert x86 USB image variants

| | Standard | Looper |
|---|---|---|
| 1st partition | `EFI`, 256 MiB | `DESSERT_EFI`, 512 MiB |
| 2nd | `DESSERT`, FAT32, 6 GiB: system and installer | `DESSERTSYS`, FAT32, 12 GiB: the same as on a disk |
| 3rd and 4th | | `DESSERT_META`, 64 MiB, and `DESSERT_DATA`: Android's data |
| Starts | the menu | Android |
| Stick | 16 GB | 32 GB |

The menu starts Android from the stick after 15 seconds, or the installed system if there is one. The looper image is small as a file, but the stick
has to be larger than all four partitions together. At its first start the last one grows to the end of the stick (`DATA_GROW=0`: it does not). 12 GiB
are for updates, which need room for a second copy of the system.

### Install to the internal disk (NVMe, eMMC or SATA)

Choose 2 in the menu. It installs only to disks inside the computer: never to the stick, to another USB disk or to a memory card. If there are several it asks;
`INSTALL_DISK=` in `dessert.cfg` is an answer to that. The disk needs 24 GB. If none is found, look for *RAID* or *Intel RST* in the firmware's settings: the disk
has to be in AHCI mode. Do not change that on a computer with Windows before you have looked up how to prepare Windows for it.

**Next to Windows or Linux.** Make 24 GB or more of unallocated space first: in Windows with Disk Management, *Shrink Volume*; in Linux with GParted. The
installer adds `DESSERTSYS` and `DESSERT_DATA` there and puts the kernel into the EFI partition, in a folder of its own, `EFI/dessert86`.
Nothing else on the disk is written to, except that GRUB gets an entry where there is one. For Windows, run `Setup-Boot-Menu.bat` afterwards:
it installs rEFInd, a start menu for both. Windows' own cannot start our kernel. `Restart-to-Dessert86.bat` goes there once.

**The whole disk.** Four partitions, as on a looper stick. Everything on the disk is lost.

In both cases nothing is written before you have typed yes or the disk's serial number, and every file is read back and
compared at the end.

**Installed already.** The installer offers to update it, which keeps apps, accounts and settings; to install it again; or only to copy its logs. Installations from
before December 2026 have 8 GiB for the system. The update offers to make that 12 (type `GROW`), which updates from the laptop itself need.

### Accessibility (screen reader)

The start menu of the stick and the installer are graphical: `installer/bin/dessert-splash panel` draws them and reads the keyboard
(`tools/bootsplash/panel.c`), `installer/ui.sh` is the side of the scripts. Everything is also written on the text console, which takes over when
the graphical screen cannot start or ends. Text only: `LEGACY_BOOT_SCREEN=1` in the stick's `dessert.cfg`, or the screen reader. The start menu is
inside the kernel, so a stick needs a kernel built after 2026-12-31 for a graphical one.

The menu and the installer speak English when the computer has sound that the kernel can use without firmware: most Intel laptops up to 2020
and some later ones. The serial number is also read one character at a time, and the menu waits a minute. `A11Y=0` switches it off. The parts are Speakup in the
kernel, and espeakup and eSpeak NG in `usb/a11y/`. The firmware's own menus do not speak. For Android, `ACCESSIBILITY=talkback` switches
on TalkBack at the first start.

### Debugging workflow

Every start has a folder `logs/boot-N`, on the volume it started from. From an installed system: start the stick, choose 2 and then 3, and they
are in the stick's newest log folder under `nvme-logs`. On a laptop with Windows next to it, `tools/Read-Dessert-Logs.ps1` reads them from there.

| File | What for |
|---|---|
| `stage0-dmesg.txt` | The start until Android: which kernel, `hook:` lines, `PATCH-STATUS` |
| `kmsg.log` | The kernel after that |
| `logcat.txt`, `crash.txt` | Android. All of it only with `DEBUG_LOGS=1`; crashes always |
| `hwdetect.txt` | Hardware and drivers |
| `camera.txt`, `audio.txt`, `tablet-mode.txt`, ... | One subject each |
| `fat-check.txt`, `fat-shutdown.txt` | Whether the last shutdown was clean |
| `pstore-prev/` | What the kernel left behind when it crashed |

The system partition is FAT, which does not survive being switched off while it is written to. Shut down from Android's menu.

### Display size

`DENSITY=auto` chooses by the screen; a number is Android's dpi (Google: 260). `RESOLUTION=2400x1350` lets Android draw more than a 1920x1080 screen has
and scales it down, so everything is smaller. Both are in Dessert Toolbox. A size chosen in Android's settings goes on top.

## Building from scratch

`build.sh` uses finished parts. These build them:

| Part | Command |
|---|---|
| Google's partitions | `lapis/dl.sh`, or `tools/fetch_google_parts.py` for only what is needed; `usb/make_super.py` puts them together |
| Kernel and drivers | `kernel/fetch_kernel_sources.sh` once (2.5 GB), then `kernel/build_kernel.sh` |
| Firmware | `tools/fetch_firmware.py` |
| Sensor firmware of the Latitude 7410 Chromebook | `tools/fetch_chromebook_firmware.sh` (Google's recovery image, 1.88 GB) |
| Our `libcrypto` | `tools/boringssl-android/build.sh`; with its own test, `test.py` |
| Other replaced files | `tools/port_build.sh --write` |
| Graphics drivers | `tools/radv-android/build.sh`, `tools/swiftshader-android/build.sh` |
| Services | `build.sh` in `gatekeeper/`, `fingerprint/`, `thermal/`, `modem/`; `tools/build_*.sh` for the smaller programs and drivers |
| Partitioning programs, screen reader | `tools/fetch_installer_tools.sh`, `tools/fetch_a11y_tools.sh` |
| Dessert Toolbox | `updater-app/build.sh` |

Every kernel build starts from Google's unchanged source and applies `kernel/patch_tree.sh`; editing the source in the docker volume has no effect. The kernel is
signed if the key for Secure Boot is on the computer.

Tests: `tools/run_tests.sh` runs those that need nothing special. In virtual computers: `kernel/isa_emu_test/run_isa_qemu.py` (the instructions),
`run_installer_*.py` (the installer), `tools/qemu_installer_ui_test.py` (its graphical screens, with a keyboard), `tools/qemu_boot_test.py` (the whole system up to the desktop) and `tools/qemu_selinux_test.py` (the same with SELinux blocking). `tools/qemu_bt_sleep_test.py` does Bluetooth after deep sleep, with a pretend chip (`tools/bt_sim/`).

## Updating Googlebook OS

Dessert Toolbox does it on the laptop once a build has been checked here. How to check one: [`porting.md`](../porting.md).

## Safety

- The installer can erase a disk. You have to type yes or its serial number first; there is no setting that skips it.
- This is not a secure device. Keys and passwords are checked by software, the data is readable unless encryption was chosen, and SELinux writes down what it would block
  but lets it pass, unless blocking is on.
- The kernel executes the missing instructions itself. A mistake there would be one in the kernel.
