# Kernel driver audit, 2026-12-17 (Intel 6th gen and newer)

Kernel #78 (6.18.21-dessert-whl) checked against what Intel laptops from Skylake to Panther Lake need: its config against the
kernel sources (dessert-ksrc), and every `firmware=` string of the 591 shipped modules against `usb/firmware`.
Follows docs/kernel-driver-audit-2026-12-15.md (kernel #78).

## Fixed in kernel #80

| Gap | Who it hit | Fix |
|---|---|---|
| IPU7 camera driver off (staging, needs `STAGING_MEDIA`) and no `intel/ipu/ipu7_fw.bin`, `ipu7ptl_fw.bin`, `ipu8_fw.bin` | Lunar Lake, Panther Lake cameras | `STAGING_MEDIA=y`, `VIDEO_INTEL_IPU7=m`; firmware from linux-firmware |
| No `intel/vsc/` firmware (the drivers were in #78) | Meteor Lake laptops whose camera sits behind Intel's privacy chip (IVSC) | `ivsc_fw.bin` + `ivsc_pkg_*` / `ivsc_skucfg_*` for 14 sensors |
| No `intel/ipu/ipu6se_fw.bin` | Jasper Lake cameras | added |
| AVS DSP driver off: the kernel forces Skylake/Kaby Lake to plain HDA | built-in digital mics on Skylake/Kaby Lake laptops | `SND_SOC_INTEL_AVS` + machine boards, `intel/avs/` firmware and topologies (+ WHENCE links `hda-8086-generic-tplg.bin`, `hda-generic-tplg.bin`). `upstream_fixes.py` removes the table entries that would also hand Raptor Lake-M (8086:51ce) and Fatcat Lake to AVS: they stay on SOF |
| `intel/sof-ace-tplg/` missing from the shipped firmware (fetch_firmware.sh makes it, the shipped folder predates that) | Meteor Lake and newer HDA-generic audio | the 28 `sof-hda-generic*.tplg` copied in |
| `SENSORS_DELL_SMM`, `ACPI_TOSHIBA` off | Dell fan/temperature readings, Dynabook hotkeys | on; hwdetect keeps dell-smm-hwmon off on the fanless Latitude 7320 Detachable |
| Requests the kernel ignores (`WMI`, `INT3400_THERMAL`, `R8152`, `TOSHIBA_ACPI`, `SND_SOC_ES8336`, `SND_SOC_HDAC_HDMI`, ...) | nobody (no-ops) | renamed or dropped in configure_whl.py |

## Not fixable with firmware

- Panther Lake + BE201 (`iwlwifi-sc-a0-fm-c0`, `sc2-a0-wh-b0`): linux-firmware only has core API c101 and newer; this
  kernel's iwlwifi accepts up to c99. Needs a newer iwlwifi.
- `.pnvm` for `sc-a0-wh-b0` / `sc-a0-gf-a0`: not in linux-firmware.

## Checked and fine

i915/xe firmware for every GPU from Skylake to Panther Lake; every iwlwifi API the driver accepts (7265 to BE200); Intel
Bluetooth incl. PCIe (Lunar/Panther Lake); SOF firmware and topologies Apollo Lake to Panther Lake; THC/QuickSPI/QuickI2C, ISH,
pinctrl Sunrise Point to Meteor Point + platform pinctrl, USB4/Thunderbolt, UCSI, VMD, IOSM/T7XX/MHI.

Firmware source: linux-firmware 1dbd188c (gitlab.com/kernel-firmware), partial clone, 14 MB for the files above.
