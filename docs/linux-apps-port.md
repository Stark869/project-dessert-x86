# Linux apps on Project Dessert x86: port of CapivaOS's containers (plan, 2026-12-12)

> **No longer shipped (2026-12-18).** The owner removed Dessert Linux and Dessert Linux apps from the builds: Google's own Linux
> development environment (Settings > Labs) covers them. `usb/apps/dessert-*.apk`, `usb/linux/` (dessert-linuxd, linux_check.sh,
> the X11 bundle) and the hook's `dessert_linux_select` are gone; `usb/apps_install.sh` uninstalls the two apps on installs where
> it had installed them and leaves `/data/linux` (the user's containers). The sources stay in `linux/` for reference.

Goal: Linux distributions in containers with a terminal (phase 1), then Linux GUI apps as Android windows
(phase 2), from CapivaOS (mateusseiboth, Apache-2.0), rebranded "Dessert Linux". Google's own Linux Terminal (AVF VM)
stays in the image; this runs beside it.

## Sources

| Part | Upstream | Commit | What |
|---|---|---|---|
| Daemon | android_packages_apps_PcTerminal `containerd/` | a206240 (2026-12-12) | `pc-containerd`, root service in C (~9 k lines): rootfs install, namespaces, cgroups, ptys, backups (zstd) |
| Terminal app | android_packages_apps_PcTerminal `src/`, `core/`, `res/` | a206240 | Compose app (~6.8 k lines Kotlin): VT emulator, tabs, install/manage pages |
| Compositor | android_packages_apps_PcWayland | 0467925 (2026-12-10) | Wayland compositor app: Linux windows as Android windows (phase 2) |
| Reference | android_device_pc_x86_64 | 68bcb3c | rc, sepolicy, framework patches they carry |

Upstream host tests at a206240: 15 of 17 daemon test programs pass; `test_runtime` and `test_server` fail upstream
(environment-count checks), before any change here. Python tests pass.

## What differs on Google's image

| CapivaOS assumes | Project Dessert x86 |
|---|---|
| App signed with the platform key, `sharedUserId android.uid.system` | Google's platform key is not ours: the app gets its own uid. The daemon trusts root, the system uid, and the uids of named client packages (`--client-package`, from `/data/system/packages.list`) |
| Daemon in `/system_ext/bin`, rc from the image, own sepolicy domain | Daemon in `dessert/linux/` on DESSERTSYS, rc service added by `hook.sh` (`seclabel u:r:shell:s0`, SELinux is permissive) |
| Only platform-signed apps can be clients | A package name proves nothing, so `dessert_linuxd` is `disabled` until `linux/linux_check.sh` (boot_completed) finds the installed `org.dessert86.linux` byte for byte equal to the stick's APK; Android refuses an update signed with another key, so that holds until the app is uninstalled. This matters: `android_shell` gives the client an adb-level shell (uid shell, not root) |
| libzstd from the platform | zstd 1.5.7 built into the binary (NDK r27, static) |
| Soong build with AOSP's prebuilt androidx | Gradle build of the same sources (downloads Gradle, Kotlin, Compose from Google Maven / Maven Central) |
| Privileged app (`MOUNT_UNMOUNT_FILESYSTEMS`, hidden `VolumeInfo`) for USB drive hand-off | Phase 1 leaves drive hand-off out of the app; later through the root daemon (`sm unmount/mount`) |
| Installed in the image | `dessert/apps/dessert-linux.apk`, installed by `apps_install.sh` like the other bundled apps |

Rebrand (what a person or the system sees): package `org.dessert86.linux`, label "Dessert Linux", daemon `dessert-linuxd`,
socket `/dev/socket/dessert-linuxd`, `/data/misc/dessert-wayland`, permission `org.dessert86.linux.permission.RUN`. Kept as
upstream so later fixes merge: the Kotlin packages (`org.lineageos.pcterminal`), the protocol, and the paths inside a
container (`/run/pc-wayland`, which phase 2's compositor shares). Credits and the Apache-2.0 licence: `linux/NOTICE`.

## Building

| What | Command | Output | Checks |
|---|---|---|---|
| Daemon | `linux/build_daemon.sh [--test]` | `usb/linux/dessert-linuxd` (800 KB, reproducible) | host tests in `linux/containerd/tests` |
| App | `linux/build_app.sh` | `usb/apps/dessert-linux.apk` (2.3 MB) | `gradle testDebugUnitTest` in `linux/terminal-app` (132 core tests) |
| Wiring | `tools/test_linux_rc.sh`, `tools/test_linux_check.sh` | | |

Downloads (once, into `build/capiva-deps/`, not in git): zstd 1.5.7 source (2.4 MB, sha256 eb33e51f...), Gradle 8.11.1
(137 MB, sha256 f397b287...), and Gradle's plugins and libraries from Google Maven / Maven Central (`gradle-home/`).
The app's signing key is `~/.config/dessert86/linux-app.p12` (password in `linux-app.pass`), never in the repository; every
build must use it, or the laptop refuses the update until the app is uninstalled.

Left out in phase 1: handing a USB drive to a container (needs the hidden StorageManager API; `DiskHandoff.kt` is a stub).

## Phases

1. Daemon: vendor `containerd/` into `linux/containerd/`, client-package trust, rename; NDK build; host tests.
2. Terminal app: vendor into `linux/terminal-app/`, rebrand, drop the platform-only parts, Gradle build.
3. `hook.sh`: `LINUX_APPS` switch, rc service + socket + `/data/linux`, the boot check, APK into `dessert/apps/`. QEMU boot test.
4. Lab update; on the laptop: install Debian, open a shell (network, home folder = Android storage).
5. PcWayland (GUI apps), same pattern.

## Phase 2: Dessert Linux apps (PcWayland 0467925, `linux/compositor-app`, `org.dessert86.wayland`)

| Upstream needs | Here |
|---|---|
| libwayland-server, libffi, libxkbcommon from AOSP | wayland 1.22.0 (Ubuntu 24.04's scanner), libffi 3.4.6, libxkbcommon 1.7.0, built static with the NDK in the `dessert-linuxbuild` image (`linux/docker`, `linux/build_compositor_libs.sh`) |
| libcutils, liblog, `vndk/hardware_buffer.h` | `compat/` headers; `AHardwareBuffer_createFromHandle` / `setDataSpace` / `ASurfaceTransaction_setBufferWithRelease` looked up at run time in the device's libnativewindow / libandroid (exported, public library list; checked on 17068098) |
| minigbm's `cros_gralloc_handle.h` | `compat/cros_gralloc_handle.h`, offsets measured from Google's `libminigbm_gralloc.so` (identical to upstream's) and pinned by static_asserts |
| System uid | Own uid; the daemon trusts it (`--client-package`) and gives it the Wayland folder (`--compositor-package`); `linux_check.sh` checks its APK like the terminal's |
| Hidden APIs | `DessertPlatform.kt`: topology by reflection (public on the device), FIONREAD via `FileInputStream.available`, gesture constants. Left out: moving a window to another display, screenshots for Linux apps, silent and renamed notifications |
| dmabuf formats from EGL (Mesa) | The device's EGL is ANGLE (`ro.hardware.egl=angle`), which lists no dmabuf formats on Android. A GPU self-test (`native/android/gpu_probe.cc`) allocates gralloc buffers (GPU-only and CPU-mappable, every RGB format), re-imports them from their dmabufs through the compositor's own minigbm handle and has the GPU sample them; the dmabuf global exists only when one passes, offering the proven (format, modifier) pairs plus LINEAR (`formatsProvenBy`, test `test_proven_formats`; `noFormatsMeansNoDmabufGlobal`). Otherwise clients use wl_shm (a CPU copy per frame). `linux_check.sh` runs it at boot (`GpuProbeReceiver`, needs DUMP): see `--- gpu` in `logs/boot-N/linux.txt` |
| X11 bundle in `/system_ext/pc-x11` | Built by upstream's script in Fedora 43 with Docker (`linux/build_x11_bundle.sh`), shipped as `linux/x11-bundle.tar.gz` from the stick tree (too big for git; FAT keeps no links or modes) and unpacked by `linux_check.sh` into `/data/linux/x11-bundle`, which the daemon mounts |

Builds: `linux/build_compositor_app.sh` (JNI library + signed APK `usb/apps/dessert-wayland.apk`, same key as the
terminal: its signature permission RUN needs that). Tests: native host tests in the image (upstream fails 3 format
checks itself), 93 Kotlin core tests, upstream's string tests. Compiled against API 36 (`platforms;android-36`).

Open questions for the laptop: container network on Google's netd (uids from 2,000,000,000), cgroup v2 layout,
`/dev/fuse` permissions (CapivaOS sets 0666 in ueventd).
