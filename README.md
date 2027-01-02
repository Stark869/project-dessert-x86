<p align="center"><img src="docs/readme/banner.svg" alt="Project Dessert x86: Googlebook OS on everyday x86 laptops" width="100%"></p>

<p align="center">
<a href="#-install">Install</a> ·
<a href="#-what-works">What works</a> ·
<a href="#-known-bugs">Known bugs</a> ·
<a href="#-tested-laptops">Tested laptops</a> ·
<a href="#-credits">Credits</a> ·
<a href="#-support-the-project">Support</a> ·
<a href="docs/technical.md">Technical reference</a> ·
<a href="https://discord.gg/GzF5mC4rzY">Discord</a>
</p>

**Project Dessert x86** runs Google's **Googlebook OS** (the `lapis` Android 17 desktop build) on ordinary **Intel and AMD**
laptops, 2-in-1s and converted Chromebooks. Run it live from a USB stick, install it on the internal disk, or put it next to
Windows with a touch-friendly startup menu. Play Store apps work, Secure Boot can stay on, and the **Dessert Toolbox** app keeps
the system updated.

> [!NOTE]
> Independent project, not affiliated with or endorsed by Google. The repository holds no Google OS images: the build script
> downloads Google's public recovery image and turns it into a USB image on your own PC. `usb/patched/` and `usb/libkm_compat.so`
> are modified copies of Google's libraries that the build needs; Google's terms apply to them.

---

## 🧁 Install

### What you need

| | |
|---|---|
| **Laptop** | 64-bit **Intel 6th gen (2015) or newer**; **4th and 5th gen Core** (experimental, slower, [details](docs/technical.md#4th-and-5th-gen-intel-haswell-broadwell-experimental)), or **AMD Ryzen** (experimental, [details](docs/technical.md#amd-graphics-experimental-radv-or-software-rendering)). The CPU needs AVX2. Chromebooks need [MrChromebox](https://mrchromebox.tech) UEFI firmware |
| **USB stick** | 16 GB or larger (32 GB for the persistent image) |
| **PC to build on** | Windows, Linux or macOS, about **35 GB** free, and a fast connection (Google's image is 7.7 GB) |
| **Firmware settings** | Secure Boot **on or off**. With it on, enrol the Project Dessert key once at the first start ([docs/secure-boot.md](docs/secure-boot.md)); this also works on a locked BIOS. Disk mode **AHCI**, not RAID/RST (see the warning under step 4) |

The build takes 30 to 60 minutes, mostly the download. You build the image yourself because it contains Google's OS, which
can't be shared.

### Step 1: build the USB image

<details open>
<summary><b>🪟 Windows</b></summary>

1. Download the repository (**Code → Download ZIP**, then extract it) or `git clone` it.
2. Double-click **`build.cmd`**. No admin rights needed. If the PC has no Python, it offers to install it from python.org for
   your user only (about 30 MB, signature checked).
3. In the window, keep **USB installer** and press **Next**, then **Build**. The result is `dist\Dessert86-YYYYMMDD.img`.

Or from a Command Prompt, without the window (`build.cmd --text` asks in text):

```bat
build.cmd --standard
```

</details>

<details>
<summary><b>🐧 Linux (beta)</b></summary>

New, and tried on Debian, Ubuntu, Fedora and Alpine. If something goes wrong, please open an issue with what it printed.

```bash
git clone https://github.com/Stark869/project-dessert-x86 && cd project-dessert-x86
./build-linux.sh
```

No git? **Code → Download ZIP**, extract it, and run `sh build-linux.sh` in that folder. No docker needed. If the computer has no
Python, it offers to install it with your system's own package manager.

Pick the **standard image**. The result is `dist/Dessert86-YYYYMMDD.img`. Without the menu: `./build-linux.sh --standard`.

</details>

<details>
<summary><b>🍎 macOS (beta)</b></summary>

New, and **not yet tried on a real Mac**. Please open an issue to say how it went, with what it printed.

1. Download the repository (**Code → Download ZIP**, then open the ZIP) or `git clone` it.
2. Open the **Terminal**, type `sh` and a space, drag **`build-mac.command`** from the folder into the window and press Enter.
   No docker and no administrator password needed. If the Mac has no Python, it offers to download one into the folder (23 MB);
   nothing is installed.
3. Pick the **standard image**. The result is `dist/Dessert86-YYYYMMDD.img`.

If it does not work for you, the older docker build does the same and has more options (`./build.sh`, Linux and macOS): see the
[technical reference](docs/technical.md#try-it-build-and-flash-in-3-steps).

</details>

### Step 2: write it to the stick

**Windows:** open **[Rufus](https://rufus.ie)**, pick the stick and the `.img`. When Rufus asks, choose **DD image mode**.
**Linux and macOS:** use **[balenaEtcher](https://etcher.balena.io)** or `dd`. Writing erases the stick.

Using Windows? Run [`Repair-Stick.bat`](tools/Repair-Stick.bat) as administrator once the image is written. Windows can otherwise
"repair" the stick's partition table so that it no longer starts. It also fixes a stick this already happened to; your files stay.

### Step 3: boot it

Plug in the stick and open the boot menu while the laptop starts (**F12** on Dell and Lenovo, **F9** on HP, **Esc** or **F10**
on others). Choose the USB stick (UEFI). The Project Dessert menu offers:

| Key | Choice | |
|---|---|---|
| **1** | Try it from this USB stick | Nothing is saved |
| **2** | Install or update it on this computer | Dual-boot, full install, or update an existing install |
| **3** | Start the installed system | Default once an install exists |

### Step 4: install next to Windows (dual boot)

1. In Windows, open **Disk Management** (`diskmgmt.msc`), right-click **C:** → **Shrink Volume**, and free at least
   **24000 MB**. Leave the space unallocated.
2. Boot the stick, choose **2**, then **1) Dual-Boot**. Windows and its partitions are left alone. Project Dessert gets a 12 GB
   system partition (hidden from Windows) and a data partition in the free space.
3. Back in Windows, open the stick's `dessert` folder and run **`Setup-Boot-Menu.bat`** as administrator. From then on a
   startup menu (rEFInd: Windows by default after 5 s, works with touch) lets you pick either system. This works with Secure Boot on too.
   **`Restart-to-Dessert86.bat`** restarts straight into Project Dessert once.

> [!WARNING]
> - **BitLocker:** have your recovery key ready before shrinking C: or changing startup settings. Turning Secure Boot off can make
>   Windows ask for it. You don't need to: the `Security Violation` screen at the first start is expected ([steps](docs/secure-boot.md)).
> - **RAID/RST → AHCI:** if the firmware's disk mode is RAID or Intel RST, switching it to AHCI can stop Windows from starting.
>   Look up "switch to AHCI without reinstalling Windows" first (Dell: *SATA/NVMe Operation*).
> - **Full clean install** (choice 2 in the installer) erases the **whole** internal disk. It only goes ahead after you type `yes` or the
>   disk's serial number.

### Updating

- **On the laptop:** open **Dessert Toolbox** and swipe to **Updates**. It checks GitHub for Project Dessert updates and new Google
  builds, downloads them and installs them at the next start. It can also install an update folder copied to the laptop.
- **From the stick:** boot it, choose **2**, then **1 (Update)**. Apps and data are kept, and the logs of the last boots are
  copied to the stick.
- **Error reports:** if you agree (Dessert Toolbox asks once), crashes of Project Dessert itself are sent to the maintainer
  automatically. The reports are encrypted, and crashes of your own apps never cause a report. You can turn it off in Settings.

---

## 🍩 What works

✅ works on hardware · 🟡 built in, not yet confirmed on that hardware · 🧪 partly there

| | Feature | Notes |
|---|---|---|
| ✅ | Boot, Google's setup, sign-in, Play Store | From USB, NVMe, eMMC or SATA |
| ✅ | Intel graphics | 6th gen (HD 520) to Core Ultra, through Google's own Intel driver |
| 🧪 | 4th and 5th gen Intel graphics | HD 4200 to HD 6000 through Mesa's hasvk driver; not yet tried on such a laptop with this driver |
| 🟡 | AMD Radeon graphics | Ryzen Vega, RDNA 2 and RDNA 3 through Mesa's RADV Vulkan driver (shipped since update 202612170836); the desktop runs on a Ryzen 5 7530U. Software rendering as the fallback |
| ✅ | Wi-Fi and Bluetooth | Intel cards, Realtek (RTL8852BE and others) and MediaTek MT7922 confirmed. Drivers and firmware for MT7925, Qualcomm/Killer, Broadcom and Marvell are in too |
| ✅ | Sound | Intel HDA laptops, the Latitude 7320 (Tiger Lake), Lunar Lake (Yoga Slim 7) and Ryzen laptops with Realtek codecs. SOF/SoundWire for more 10th-14th gen laptops, Cirrus and MAX98390 speaker amps: built in, not yet confirmed |
| ✅ | Touchpad gestures, keyboard, touchscreen, pen | Intel I2C touchpads, Elantech and Synaptics PS/2. AMD I2C touchpads: driver added in kernel #90, not yet confirmed. Elantech PS/2: light taps count since January 2027, not yet confirmed |
| ✅ | Battery, brightness, keyboard backlight, correct display colours | Plus drivers for Dell fan sensors and Toshiba/Dynabook hotkeys (not yet confirmed) |
| ✅ | Auto-rotation on 2-in-1s | Confirmed on the Latitude 7320 Detachable and the HP Elite x2 1012 G2. Built in for every convertible with an Intel or AMD sensor hub, Surface Pro 8, and Chromebook convertibles (🟡). Light sensor and compass where present. Tablet mode (on-screen keyboard when the keyboard comes off): built in, not yet confirmed |
| ✅ | Side volume buttons on tablets | HP Elite x2 1012 G2, Latitude 7320 Detachable |
| ✅ | Dual boot with Windows | rEFInd startup menu with the Project Dessert theme and touch |
| 🟡 | Secure Boot | Shim signed by Microsoft plus a Project Dessert key you enrol once (kernel #88+). Works on the maintainer's laptop. Key file on the stick: `EFI/BOOT/DESSERT_MOK.cer` ([steps](docs/secure-boot.md)) |
| ✅ | Updates from the laptop | Dessert Toolbox > Updates, signed, rolled back automatically if a new version does not start |
| ✅ | Screen-lock password and fingerprint | Fingerprint: the Goodix reader of the Latitude 7320 Detachable |
| 🟡 | More fingerprint readers | Goodix 27c6:6f94 and 27c6:533c, 28 more Goodix models of the same family (633c in the XPS 13 9350; not tried on one yet), FocalTech 2808:a99a and 2808:6553 (Galaxy Book4), Synaptics Prometheus 06cb:00c4, Validity 138a:0097 family (ThinkPad T470/T480 era) and HP's 138a:0092 (saves a finger on an Elite x2 1012 G2; unlocking not confirmed yet), Broadcom ControlVault 3 0a5c:5843 (Latitude 5420: stores fingers and unlocks, one report so far) |
| ✅ | Front and rear cameras | Latitude 7320 Detachable, through Intel's camera HAL. USB webcams everywhere, the laptop's own one as front camera |
| 🟡 | Microsoft Surface | Touchscreen and pen on Pro 8/9, battery health on Pro 7+ and Laptop 3+, Pro 4 Wi-Fi. Temperatures and fan speed on Laptop Go, Laptop 4 (Intel) and Pro 8, temperatures on Pro 7+. Since kernel #136, from linux-surface and not yet tried on one: touch on Pro 4, Book, Book 2, the touchpad of Laptop Studio 2, touchpad and keys of the AMD Laptop 4, Type Cover folded back, switching off on Pro 9, Laptop 5 and Laptop Studio 2. Surface Laptop 7 partly works |
| 🟡 | Chromebooks (MrChromebox) | Keyboard backlight, tablet-mode switch, auto-rotation on convertibles (kernel #90); the Latitude 7410 Chromebook's motion sensors, not tested on one yet |
| ✅ | Root for apps (KernelSU) | Granted per app in the KernelSU manager |
| 🟡 | Screen reader from the first screen | TalkBack works in Android; the spoken boot menu and installer are built in, not yet confirmed on hardware |
| 🟡 | Private Space and app cloning | Android's second-profile features, switched on |
| 🟡 | Night Light, ARM-only games | Built in, not yet confirmed on hardware |
| 🟡 | Game Bar | **Dessert Game Bar**: a bar over the app in front with temperature, CPU and RAM and a screenshot button, and keyboard and mouse keys mapped to touches in games (helper started at boot, `GAMEBAR=0` in `dessert.cfg` turns it off). Laptop test of touch and keys passed; the full app not yet confirmed |
| 🟡 | Windows drives (NTFS) | Opens external USB drives formatted by Windows, read-only or read and write. Off by default (Dessert Toolbox → Boot options → Windows drives). Works on a Latitude 7400; writing is new, so keep a copy of anything important. BitLocker drives don't open |
| 🟡 | Log in with the lid closed | The PIN, password or pattern page also shows on a dock's monitor. Google leaves it black on monitors without copy protection. Tested in an emulator, not yet on a real dock. Off switch: Dessert Toolbox → Boot options → Login page on every monitor |
| 🟡 | Your own CPU limits | Highest speed, Turbo Boost and energy preference, set separately for battery and plugged in (Dessert Toolbox → Boot options). Not yet confirmed on hardware |
| 🟡 | Motion sensors of newer Dell, HP and Lenovo laptops | Their makers' own sensor hub firmware (Lunar Lake and Panther Lake, such as ThinkPad X1, X9 and T14s 2-in-1), for rotation. Not tried on one yet |
| 🟡 | Icon packs | Install any icon pack from the Play Store and choose it in Dessert Toolbox → Settings → Icon pack. The launcher, taskbar, Settings and window titles follow; Google's launcher stays. A few apps get a smaller picture on a white disc, and some keep their own icon. Tested in an emulator |
| 🟡 | Motion sensor chips without a sensor hub | Rotation and games on 2-in-1s and handheld PCs with a plain chip (BMI323, KXCJ9, LSM6DS and others). Tried in a virtual computer only |
| 🟡 | Quiet sleep | Asleep (lid or power button), apps can wake the laptop only now and then, also on a charger. Messages can come later, alarms ring. On by default (Dessert Toolbox → Boot options → Battery). Not yet measured on hardware |
| 🟡 | Let idle devices sleep | Disk, Wi-Fi, sound, camera and PCI Express links may sleep while unused. Off by default (Dessert Toolbox → Boot options → Battery). Not yet measured on hardware |
| 🟡 | File encryption (beta) | Asked once by the installer, for new installs only ([what it protects](docs/data-encryption.md)) |
| 🧪 | SELinux blocking (beta) | Blocks what Android's rules forbid instead of only logging it. Off by default (Dessert Toolbox → Boot options → Block with SELinux). Tried on one laptop, the Latitude 7320: everything worked except the built-in cameras, whose fix is not yet confirmed. No AMD laptop tried ([details](docs/selinux-enforce.md)) |
| 🟡 | Linux Terminal (Android's Linux VM) | Its startup hang is fixed; a full VM boot is not confirmed |
| 🟡 | GPS from a built-in LTE modem | Dell DW5821e (USB) and PCIe M.2 modems (Intel 7560, MediaTek T700, Quectel/Foxconn): detected and started, not yet confirmed. No calls, SMS or mobile data |
| 🧪 | MIPI cameras on other Intel laptops | Core Ultra 200V and 300 (Lunar and Panther Lake): the front camera should work through Dessert's own program, not yet tried on a real laptop; picture upside down: Dessert Toolbox → Boot options → Built-in camera. Older ones: drivers for the common 11th-14th gen sensors are in the kernel; each boot's `camera.txt` names the sensors. The [public Intel camera pack](https://github.com/Stark869/project-dessert-x86/releases/tag/camera-pack-7ccab62-30e8766) is ready; the cameras still need wiring per laptop, so please send that log |
| ✅ | Error reports | Optional and encrypted: crashes of Project Dessert itself reach the maintainer automatically |

The full table, with drivers and details: [technical reference → Status](docs/technical.md#status).

---

## 🍦 Known bugs

| | Problem | What to do |
|---|---|---|
| 🐢 | **Slower than on newer hardware.** Google built the OS for newer CPUs; the instructions older ones lack are emulated by the kernel | The hottest code is already patched. Newer CPUs are faster |
| 🔊 | **No sound on some 10th/11th-gen laptops** (SOF audio: Inspiron 7391, ThinkPad T14 Gen 2, Realme Book Slim) | SOF and SoundWire drivers were added in kernel #80; not yet confirmed on those laptops. A `hwdetect.txt` from your laptop helps |
| 🔴 | **AMD is experimental.** Graphics run on Mesa's RADV; video is decoded by the CPU (some HEVC clips don't open) unless you turn on **Video on AMD graphics** in the Toolbox (not yet tried on a real laptop) and the mouse pointer can show as a red square | Software rendering: `GPU_VULKAN=swiftshader` in `dessert.cfg`. Reports from AMD laptops help most right now |
| 📶 | **Core Ultra laptops:** missing GPU firmware, or Wi-Fi 7 cards without a driver | Partly fixed in newer firmware; please report |
| 📷 | **Built-in cameras that are not USB webcams are only known to work on the Latitude 7320 Detachable** (Lunar and Panther Lake: untested; the rest are detected but not wired up) | USB webcams work. Send `dessert/logs/boot-N/camera.txt` to help add yours |
| 😴 | **Sleep** fails or wakes slowly on some laptops (Latitude 5300; ThinkPad T480 and Surface Laptop 7, where Wi-Fi needs a toggle after sleep) | Toggle Wi-Fi, or shut down instead |
| 🛡️ | **Secure Boot on "Secured-core" laptops** that don't trust Microsoft's third-party certificate refuse the startup shim | Allow the "Microsoft UEFI CA" (3rd-party) in the firmware, or turn Secure Boot off |
| 🔐 | **Features that need Google's security chip:** keys tied to the screen lock, Google's on-device AI (Magic Pointer, AICore) | Not fixable on non-Google laptops |
| 🛡️ | **Not a secure device.** Your data on the disk is not encrypted unless you turned that on when installing ([beta, new installs only](docs/data-encryption.md)), so someone who has the laptop can read the files. SELinux only logs what it should block, unless you turn on [blocking (beta)](docs/selinux-enforce.md). Both come from how Project Dessert works today, not from missing hardware. The screen lock and app keys use software stand-ins, because Google's versions need its own security chip | Don't keep sensitive data on it: no banking, no work secrets, no only copy of anything |
| 💾 | **Holding the power button can corrupt the system partition** (FAT has no journal) | Shut down from Android's power menu |
| 🪟 | **Windows' blue startup menu can't start Project Dessert** (error 0xc000007b) | Use the rEFInd menu from `Setup-Boot-Menu.bat` |
| ⛔ | **CPUs without AVX2** (most Celeron, Pentium and Atom chips such as the N3350; 2nd/3rd gen Core) can't run Google's OS | Not fixable; the stick stops with a message |

Found something else? Open an issue with your laptop model and the `dessert/logs/boot-N/` folder from the stick (`hwdetect.txt`
first, `camera.txt` for cameras).

---

## 🍰 Tested laptops

- **Project Dessert reports:** Dell Latitude 7320 Detachable (the maintainer's daily machine: everything including both cameras,
  fingerprint and auto-rotation), Dell Latitude 5420 (Tiger Lake: Wi-Fi, Bluetooth, sound, touchpad, webcam, Dell keys) and
  HP Elite x2 1012 G2 (Kaby Lake: pen, touch, sound, auto-rotation, side volume buttons).
- **From the gbOS86 base it started from:** Dell Latitude 5300, 5300 2-in-1 and 5290 2-in-1, Lenovo ThinkPad T470 and T480, HP Envy 13,
  Acer Aspire Lite AL15-52, Intel NUC8 and Dell Inspiron 14 5440 work; Lenovo Yoga Slim 7 14ILL10 (Lunar Lake)
  has sound. On AMD, an MSI Modern 15 B7M (Ryzen 5 7530U: desktop and sound), HP OmniBook 5 (Ryzen 7 8840U) and Acer Aspire
  A515-46 (Ryzen 3 3350U) reached the desktop.

The full list, with what works on each: [technical reference → Tested laptops](docs/technical.md#tested-laptops). Tried another
laptop? Post in #hardware-reports on [Discord](https://discord.gg/GzF5mC4rzY) or open an issue.

---

## 💝 Support the project

Project Dessert x86 is free, and we aren't selling anything. If it's useful to you and you'd like to say thanks, you can
donate. A donation is a thank-you for the time and effort that goes into the project. It doesn't buy the software, support,
features or anything from Google, and the project stays free whether you give or not.

<p><a href="https://ko-fi.com/project_dessert"><b>Ko-fi</b></a> · <a href="https://www.paypal.me/DavideAlferes"><b>PayPal</b></a></p>

---

## 🍬 Credits

**[gbOS86](https://github.com/linuxkid473/gbos-x86)** is where Project Dessert x86 started: it showed that Googlebook OS can run on ordinary PCs. We have since
rewritten the code we took from it. What remains of theirs are parts under open licences, named at the top of each file (texts in [`LICENSES/`](LICENSES)). Thank you
to its maintainer and to [everyone who contributed to it](https://github.com/linuxkid473/gbos-x86/graphs/contributors).

**[Project Churro](https://github.com/alesimula/project-churro)** by alesimula brings Googlebook OS to ordinary PCs too. Several of our fixes began with ideas from it:
graphics on AMD and on 5th gen Intel, video effects on PCs without an AI chip, and keeping Google's firmware updaters away from a PC's own firmware. Thank you!

Thanks also to everyone who sent changes to this project: RayTrunk, Artem Pozharov, Daniel Long, ivanrg1981 and R3g1nald_C0pp3r.

Also used, with thanks:

- [itakosu55's gbOS86 fork](https://github.com/itakosu55/gbos-x86-dynabook): how to read the processor's temperature and save power after the start, and the cause of apps freezing at the start
- [jprorikon's fork](https://github.com/jprorikon/gbos-x86-dragonfly-chromebook): switching a 2-in-1's touchpad off while it is folded back
- [OpenBook](https://github.com/Mhsbrian/OpenBook) (GPL-2.0): the lid guard, which keeps a closed laptop dark
- [controlvault3-linux-fingerprint](https://github.com/japananimetime/controlvault3-linux-fingerprint) and [cv3-tod](https://github.com/cceglia/cv3-tod) (MIT): how the Broadcom ControlVault 3 fingerprint reader talks. Our driver is our own code
- [CapivaOS](https://github.com/mateusseiboth/android_device_pc_x86_64) (Apache-2.0): the base of the former Dessert Linux app, which is no longer part of the project; some kernel patches (`kernel/capiva`)
- [thewraith420/gbos-waydroid](https://github.com/thewraith420/gbos-waydroid) (MIT): the Phone Hub fix
- [VigneshVijayK/gbos86-nightlight-fix](https://github.com/VigneshVijayK/gbos86-nightlight-fix) (MIT): the Night Light fix
- [SGNight/libnb](https://github.com/SGNight/libnb) (Apache-2.0): the loader that keeps ARM-only apps from freezing
- Fingerprint readers: [libfprint](https://gitlab.freedesktop.org/libfprint/libfprint) and [goodix53x5-libfprint](https://github.com/seaweeduk/goodix53x5-libfprint) (LGPL-2.1 or later), [python-validity](https://github.com/uunicorn/python-validity) (MIT); brought to Android by paelsam (Validity, GPL-3.0 or later), Rabkaps (FocalTech), faintdsi (Synaptics), Kanaan360 (Goodix 533c) and jprorikon (Chromebooks, Apache-2.0)
- Kernel patches (GPL-2.0, like the kernel): [linux-surface](https://github.com/linux-surface/linux-surface), Dusteh (Surface Pro 8), and [vitovt](https://github.com/vitovt/dell-5290-camera-kernel) and Thierry Chatard for the Latitude 5290's cameras
- [alsa-ucm-conf](https://github.com/alsa-project/alsa-ucm-conf) (BSD-3-Clause): how sound chips are connected
- [eSpeak NG](https://github.com/espeak-ng/espeak-ng) and [espeakup](https://github.com/linux-speakup/espeakup) (GPL-3.0): the voice of the screen reader at the start
- [KernelSU](https://github.com/tiann/KernelSU): root for apps
- [rEFInd](https://www.rodsbooks.com/refind/) by Roderick W. Smith: the startup menu
- Intel: the [IPU6 camera HAL](https://github.com/intel/ipu6-camera-hal) (Apache-2.0), [camera libraries and firmware](https://github.com/intel/ipu6-camera-bins) and the [PSYS driver](https://github.com/intel/ipu6-drivers)
- Google: Googlebook OS itself, and BoringSSL, which we build from Google's source

---

## 📚 More

- [Technical reference](docs/technical.md): build options, how the boot works, the installer, the repository map, debugging, porting to a new Google build
- [File encryption](docs/data-encryption.md) (beta): what it protects, and what it doesn't
- [SELinux blocking](docs/selinux-enforce.md) (beta): how to turn it on, when it turns itself off, and its limits
- [System updates](docs/system-update.md): how the Dessert Toolbox finds, checks and installs updates
- [Icon packs](docs/icon-packs.md): how they work with Google's launcher
- [PC Cast](docs/pc-cast.md): see and control the laptop from your phone, a guide with pictures
- [`porting.md`](porting.md): moving to a new Googlebook OS build
- [`HANDOFF.md`](HANDOFF.md): rules, traps and open questions for people who change the code
- Community: [Discord](https://discord.gg/GzF5mC4rzY)
