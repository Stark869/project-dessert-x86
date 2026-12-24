#!/bin/sh
# Laptop fixes from CapivaOS (LineageOS 24 for PCs, github.com/mateusseiboth/android_device_pc_x86_64, kernel/patches at b432e43f,
# 2026-12-19), applied to the kernel source root (default /build/src). Run inside dessert-kbuild, after upstream_fixes.py (both change
# intel-hid). Idempotent: a stamp per patch in .dessert-capiva/.
#
#   0001  ACPI power button: no KEY_WAKEUP (Android lights the screen) after a wake alarm or an aborted suspend. Our own version,
#         see the patch. dessert-lid-guard knows that the key now comes 250 ms after the resume.
#   0002, 0003  intel-hid button array: volume and power keys stay down until their release, so holding them works. Firmware that
#         never sends a release keeps the single strokes.
#   0004  Bluetooth: no suspend while the controller loads its firmware (Latitude 7490: 22 s resumes in a loop).
#   0005  pinctrl-intel: GPIO ownership of interrupt lines restored after S3 (I2C touchpad dead after sleep).
#   0006  AMD: an RDRAND that fails the kernel's test is hidden from apps too (HP 14s, Athlon 3150U: keystore boot loop).
#   0007  HD audio: no panic on a jack event of an unbound codec.
#   0008  amdgpu: DDC pins owned by the AUX channel stay open (upstream e7ba638b8116).
# From lineage-next at 94deb3af (2026-12-21), their numbers in brackets:
#   0009  [0068] Realtek PCIe card reader: no wakeup event from its runtime resume during a system sleep, so suspend is no longer
#         aborted ("active wakeup source: mmc0"). Backport of linux-next 2c9cc657e182.
#   0010  [0070] ES8336 (Jasper/Gemini Lake): the card comes up without the HDMI codec, with dummy HDMI links.
#   0011  [0072] ES8336: the headphone GPIO is released on unbind, so a second probe can take it.
#   0012  [0073] ES8336: the GPIO mapping table ends with a terminator (linux-next 74232ebbee5a).
#   0013  [0077] AMD Sensor Fusion Hub 1.1: the accelerometer in the 0.01 g its descriptor declares (was 10x too small, so Android dropped
#         every sample and auto-rotate never turned). Confirmed on a Legion Go only.
# From lineage-next at f3b84678 (2026-12-23):
#   0014  [0092] I2C touchpad or touch screen that does not answer the power-on after a resume is reset like at boot, with retries,
#         instead of staying dead until a restart (their issue 524, SYNA3602 on an Infinix INBOOK X3 Slim). Others are not touched.
# From lineage-next at 24be57d3 (2026-12-24):
#   0015  [0081] ES8336: the speakers come back when a stream starts again within 5 s (they stayed silent after a pause or track change).
#   0016  [on-surface 0008] Marvell Wi-Fi (Surface Pro 3 and others): a card that does not enter host sleep no longer blocks the laptop's
#         sleep when nothing has to wake it, and its half-made sleep setting is cancelled (Wi-Fi had no traffic after the wake).
#   0017  [on-surface 0007] CSR8510 clone dongles plugged in while running: the forced suspend they need is retried until it is allowed.
#         The commands they never answer are hidden from Android in isa_emu_patch/bt_fixes.py.
# Not taken: their 0071 (static card name freed with its device): 6.18 keeps topology_shortname in the card itself, no such bug here.
# Left out on purpose: 0057 (a power press that comes with a wake notification is dropped). One AMD desktop needs it, and on a laptop
# whose firmware sends both for a real press the power button would stop working.
set -e
P=${P:-/host/kernel/capiva}
SRC=${SRC:-/build/src}
cd "$SRC"
STAMP=.dessert-capiva
mkdir -p $STAMP
for p in "$P"/0*.patch; do
  n=$(basename "$p")
  if [ -f "$STAMP/$n" ]; then echo "capiva: already applied $n"; continue; fi
  git apply -p1 "$p"
  : > "$STAMP/$n"
  echo "capiva: applied $n"
done
