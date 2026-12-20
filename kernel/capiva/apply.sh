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
