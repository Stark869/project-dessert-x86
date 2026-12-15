# Kernel driver audit for Intel 8th gen and newer (2026-12-15)

Kernel #76 (android17-6.18, 6.18.21) `.config` from the `dessert-ksrc` volume, checked against every driver option in
the same source tree (14,933 Kconfig symbols). Issues are upstream's (linuxkid473/gbos-x86). **All of it went into kernel #78** (the three fixes, groups 1-8), except `RFKILL_INPUT`, kept off on purpose (see configure_whl.py).

**Already in #76:** Wi-Fi up to Wi-Fi 7 (iwlwifi MVM + MLD, Bluetooth over PCIe, Realtek rtw88/rtw89 incl. 8852BE-VT,
MediaTek MT7921/7925, Qualcomm ath10k/11k/12k); SOF audio Cannon Lake through Panther Lake, SoundWire, CS35L41/56 and TAS2781 over I2C;
i915 + Xe; Intel THC / QuickI2C / QuickSPI touch; ISH sensors; IPU6 + INT3472 (OV5675, OV8856); VMD; UCSI; PMC core;
Dell / HP / Lenovo / ASUS / Acer / Samsung / MSI / Toshiba / Sony / Fujitsu / Panasonic / LG / Surface platform drivers.

## Bugs in our own config (kernel/configure_whl.py)

The kernel build has warned "symbol value 'm' invalid" for these since the lab. They are on/off options, so `m` is
refused and they end up **off**:

| Option | Effect today | Fix |
|---|---|---|
| `BRCMFMAC_PCIE`, `BRCMFMAC_USB` | brcmfmac is built but drives no PCIe or USB Broadcom Wi-Fi (Surface, some Dell/HP/Apple-era cards) | `=y` |
| `CHROME_PLATFORMS` | the whole ChromeOS menu is off: converted Chromebooks (MrChromebox firmware, many 8th-gen) get no `CROS_EC`, `CROS_EC_LPC`, `CHROMEOS_LAPTOP` (touchpad), `CROS_KBD_LED_BACKLIGHT` | `=y`, then those as `m` |
| `RFKILL_INPUT` | airplane-mode key does not toggle radios through rfkill | `=y` (it is in both an `_y` and a later `_m` list) |

## Worth adding (ranked)

| # | What | Options | Who gets it | Evidence |
|---|---|---|---|---|
| 1 | **Webcam sensors of 11th–14th gen laptops** (driver only: Android still needs our bridge/libcamera setup per sensor) | `VIDEO_OV01A10 OV02C10 OV02E10 OV2740 OV13B10 OV08X40 OV5670 OV9734 OV7251 HI556 HI846 HI847 IMX208 IMX258 IMX319 IMX355 GC08A3`, VCMs `DW9719 DW9768` | Dell XPS/Latitude/Inspiron, HP Spectre/EliteBook, Lenovo ThinkPad/Yoga/ThinkBook | issue 10 (HP Spectre x360, Hi-556) |
| 2 | **Meteor Lake / Arrow Lake cameras** (Intel Visual Sensing Controller and the USB bridge it sits behind) | `USB_LJCA GPIO_LJCA I2C_LJCA SPI_LJCA INTEL_MEI_VSC_HW INTEL_MEI_VSC INTEL_VSC` | Core Ultra laptops (ThinkBook 14 G6+, Inspiron 7440, XPS 13 9340) | issues 17, 41 |
| 3 | **Meteor Lake+ hardware video decode** (HuC firmware is authenticated through the graphics security controller) and Arc PXP | `INTEL_MEI_GSC INTEL_MEI_GSC_PROXY INTEL_MEI_PXP` | Core Ultra, Arc | on these chips HuC loads through the GSC proxy (not checked on hardware here) |
| 4 | **Thermal / power on hybrid CPUs** | `INTEL_HFI_THERMAL` (P/E-core hints), `INTEL_TCC_COOLING`, `INTEL_UNCORE_FREQ_CONTROL`, `ACPI_DPTF DPTF_POWER DPTF_PCH_FIVR`, `INT3406_THERMAL`, `INTEL_POWERCLAMP`, `SENSORS_CORETEMP` (per-core temperatures for the thermal HAL); `INTEL_TPMI INTEL_RAPL_TPMI INTEL_UNCORE_FREQ_CONTROL_TPMI` for the newest | 12th gen and newer; DPTF on most 8th gen+ | issue 58 (MSI Katana), fan/heat reports |
| 5 | **Laptop keys, tablet mode and extras** | `FUJITSU_TABLET`, `LENOVO_YMC` (Yoga tablet mode), `LENOVO_WMI_CAMERA`, `LENOVO_WMI_HOTKEY_UTILITIES`, `SAMSUNG_GALAXYBOOK`, `HUAWEI_WMI`, `MSI_EC`, `ASUS_WIRELESS`, `ACER_WIRELESS`, `XIAOMI_WMI`, `TOSHIBA_WMI`, `SYSTEM76_ACPI`, `GIGABYTE_WMI`; HID `HID_ASUS HID_LENOVO HID_ELAN` | Fujitsu arrows Tab, Yoga, Galaxy Book2–5, MateBook, MSI, ASUS/Acer airplane key | issues 9 (Fujitsu keys), 20 (MateBook E), 31/32 (Galaxy Book), 58 (MSI) |
| 6 | **Speaker amps over SPI** | `SND_HDA_SCODEC_CS35L56_SPI SND_HDA_SCODEC_TAS2781_SPI` | 2024+ HP, Lenovo, ASUS (the I2C variants are already in) | silent-speaker reports |
| 7 | **PCIe 4G/5G modems** (driver only; Android telephony is separate) | `IOSM` (Intel 7560 / Fibocom L860), `MTK_T7XX` (Fibocom FM350), `MHI_BUS_PCI_GENERIC MHI_WWAN_CTRL MHI_WWAN_MBIM` (Quectel / Foxconn) | business laptops with WWAN | — |
| 8 | **Smaller items** | `MMC_REALTEK_USB` (USB card readers: `MISC_RTSX_USB` is on but has no SD driver), `TOUCHSCREEN_GOODIX` (non-HID Goodix 2-in-1s), `INTEL_ISH_FIRMWARE_DOWNLOADER`, `MFD_INTEL_LPSS_ACPI`, `INTEL_IDMA64` (LPSS DMA), `PINCTRL_METEORPOINT` (Core Ultra desktops/NUCs), `TYPEC_MUX_INTEL_PMC`, `VIDEO_IPU3_CIO2` (8th-gen Kaby Lake-R / Surface cameras), USB Wi-Fi `RTW88_8822CU RTW88_8821CU RTW89_8852BU RTW89_8851BU` | various | issue 133 (NUC sound: not a kernel option) |

All of these are modules (`m`) except the three fixes above, so a laptop without the hardware loads nothing; cost is
image size (a few MB in `modules/`; not measured).

## Not worth it here

TPM (`TCG_*`, Android does not use it here), SGX, TDX, In-Field Scan, Speed Select, Trace Hub, iTCO watchdog, EDAC,
HabanaLabs, TXE, the NPU (`DRM_ACCEL_IVPU`: nothing in Android uses it yet), `INTEL_RST`/`INTEL_SMARTCONNECT` (old
Windows features). **IPU7** (Lunar Lake cameras) is in `drivers/staging/media` and needs `STAGING_MEDIA`; it is a bigger
project (no Intel HAL for it here) and is left for later.
