# Surface runtime files (Surface Laptop 1, Surface Pro 5, and Surface Laptop 7)

Copied to the stick as `dessert/surface/` (and by the installer to the internal disk).

| File | What |
|---|---|
| `iptsd-run.sh` | started by `dessert_iptsd`; matches the Surface Laptop 1 touchscreen (1B96:0979), Surface Pro 5 / Laptop 3 / Pro 7 touchscreen, Surface Pro 9 / Pro 8 touchscreen (ithc, 045E:0C52 / 045E:0C37, run with `iptsd.conf`), or Surface Laptop 7 touchpad and keeps `iptsd` running. Exits by itself on other laptops. |
| `iptsd.conf` | settings for the Laptop 7 touchpad and the Pro 8 / Pro 9 touch screens: only what differs from the defaults of the alex-lentz iptsd fork (with the LiftGraceMs patch) |
| `iptsd-surface-laptop-1.conf` | IPTS EDS v1 touchscreen profile for the first-generation Surface Laptop (1B96:0979), matching upstream's uninverted axes and 13.5-inch 3:2 geometry |
| `Vendor_1b96_Product_0979.idc` | created at post-fs-data by `hook.sh` to classify the IPTSD uinput device as an internal, orientation-aware touchscreen |
| `Vendor_045e_Product_0c9f.idc` | Android Input Device Configuration for the virtual multitouch uinput touchpad device |
| `surface-camera.sh` | started by the `dessert_camera` service in `hook.sh`; loads v4l2loopback, sets up fake UVC sysfs node, and starts `surface-webcam` |
| `fake_uvc_desc.bin` | UVC binary descriptors presented to Android USB camera HAL |
| `sleep-guard.sh` | started by the `dessert_sleep_guard` service in `hook.sh`; monitors lid state, prevents s2idle freezes, and manages power profiles |
| `iptsd`, `iptsd-check-device` | static binaries, committed so that every image and update carries them (no update did until 2026-12-24): built by `tools/build_surface_tools.sh` (alex-lentz/iptsd at the commit pinned there, a fork of linux-surface/iptsd with Surface Laptop 7 support, plus `tools/iptsd/0004-...patch`). License: GPL-2.0-or-later; that script and patch give the complete source |
| `surface-webcam` | static binary, **not committed**: built from `kernel/surface_webcam/` by `tools/build_surface_tools.sh`. Bridges raw IPU7 CSI-2 sensor to v4l2loopback with dynamic scaling, center crop (4:3 / 16:9), and on-demand sensor power gating |

Credit: the iptsd fork is alex-lentz's; the calibration, the `LiftGraceMs` patch and touchpad research come from nierdal's write-up in linux-surface/linux-surface issue #1710.
