# GPS from the built-in WWAN modem

Google's image has no GNSS HAL, and its `features.xml` marks GPS unavailable ("AL is not designed to have GPS support by
default"). Business laptops such as the Latitude 7320 Detachable carry an LTE modem with a GNSS engine (Dell DW5821e,
Qualcomm X20, USB `413c:81d7`). This folder runs that engine for Android:

| Piece | What |
|---|---|
| `capiva/` | CapivaOS (LineageOS for PCs) `modem/{common,daemon,gnss}`, unmodified, Apache-2.0 (`capiva/LICENSE`, `capiva/ORIGIN`) |
| `patches/` | applied to a copy at build time: the HAL against GNSS AIDL version 6 (CapivaOS uses 7, which AOSP has not published) |
| `compat/` | the 5 platform calls the code uses that the NDK lacks (libbase logging and properties, `android_get_control_socket`, 4 libbinder_ndk platform calls) |
| `aidl/` | AOSP's frozen `android.hardware.gnss` version 6 (Android 17's framework matrix takes 2-7) |
| `build.sh` | NDK r27d build of `usb/modem/dessert_modemd` and `usb/modem/dessert_gnss` (no AOSP tree) |
| `qemu_test.sh` | Binder test on Google's own servicemanager, VINTF and `features.xml` (local images only), see below |

How it runs (`usb/hook.sh`, `# --- gps service`): only where `hwdetect.sh dessert_wwan_load` loaded the modem drivers
(`kernel/dessert_wwan`, `WWAN=` in dessert.cfg) and `GPS` is not `0`. Two kinds of modem:
- USB (the 7320's DW5821e, `413c:81d7`): our `kmod/wwan` drivers; control on `/dev/cdc-wdmN`, serial ports `/dev/ttyUSB*`.
- PCIe M.2 cards (kernel #78 and newer; `dessert_wwan_pci`): a PCI device that `iosm` (Intel 7560, Fibocom L860), `mtk_t7xx`
  (MediaTek T700, Fibocom FM350) or `mhi_pci_generic` (Qualcomm-based Quectel, Foxconn, Sierra ...) claims in modules.alias;
  that driver is loaded (plus `mhi_wwan_ctrl`, `mhi_wwan_mbim`) and the modem shows up as the kernel's wwan class
  (`/dev/wwan0mbim0`, `wwan0at0`, `wwan0nmea0`), which `pc-modemd` already reads. No modem has been tried yet.
- `dessert_modemd` (CapivaOS `pc-modemd`, root): finds the modem in sysfs (MBIM or QMI control on `/dev/cdc-wdmN`, serial ports),
  starts its GNSS engine by trying a list of strategies (QMI LOC over MBIM, a port that already streams NMEA, vendor AT
  commands) and forwards NMEA on `/dev/socket/pc_modemd`. Mobile data is forced off (`persist.sys.pc.modem.enabled false`):
  CapivaOS gives Android the network with a platform-signed app, which Google's image cannot take.
- `dessert_gnss` (CapivaOS `android.hardware.gnss-service.pc`, `hal_gnss_default`): `IGnss/default`, start/stop, locations from
  RMC/GGA, satellites from GSV/GSA, NMEA callbacks; every extension reports unsupported.
- The hook declares the HAL in the vendor VINTF manifest folder (tmpfs copy + `dessert-gnss.xml`) and turns the GPS feature on.

Check on a boot: stage0-dmesg `hwdetect: wwan: modem 413c:81d7: loaded ...` (or `hwdetect: wwan: PCIe modem ...`) and `hook: gps: ...`; logcat tags `pc-modemd`
(each GNSS strategy and its result) and `pc-gnss`; `adb shell /postinstall/dessert/modem/dessert_modemd --report`.

Tests: `tools/test_gps.sh` (hook wiring, host), `tools/test_wwan.sh` (which modems start it, USB and simulated PCIe),
`tools/test_modem_finder.sh` (`pc-modemd`'s finder on simulated sysfs: iosm, t7xx, MHI and USB layouts), `modem/qemu_test.sh` (a fake daemon feeds NMEA: the client gets version 6, the
location, satellites and NMEA through Google's servicemanager; the real daemon stays up without a modem). Neither has a modem:
whether the DW5821e's engine starts is only known on the laptop.
