#!/bin/sh
# fetch_microcode.sh: the CPU microcode build_kernel.sh builds into the kernel (EXTRA_FIRMWARE), into kernel/microcode/ (not in git).
# Built in because the shim starts the kernel without an initrd, and early loading only looks there and in the kernel itself.
# Every file is pinned by kernel/microcode.sha256, which is also the list of what goes in: Intel client CPUs from the 6th generation
# on (no Xeon: a small shared EFI partition has to hold the kernel) and AMD families 17h/19h/1Ah. 19 MB download, 6.6 MB used.
#   sh kernel/fetch_microcode.sh           downloads what is missing; nothing to do when all files match
# New microcode: change INTEL_TAG/AMD_COMMIT, write the new checksums, update usb/installer/microcode/NOTICE.md.
set -eu
K=$(cd "$(dirname "$0")" && pwd)
INTEL_TAG=microcode-20261110
AMD_COMMIT=d418cdea2c593f58f08dc0bde55bd87a9418fab6
check() { (cd "$K/microcode" 2>/dev/null && sha256sum -c --quiet "$K/microcode.sha256" >/dev/null 2>&1); }
check && { echo "CPU microcode: complete"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT HUP INT TERM
curl -fL --retry 5 -o "$W/intel.tar.gz" "https://github.com/intel/Intel-Linux-Processor-Microcode-Data-Files/archive/refs/tags/$INTEL_TAG.tar.gz"
mkdir -p "$W/i" "$K/microcode/intel-ucode" "$K/microcode/amd-ucode"
tar -xzf "$W/intel.tar.gz" -C "$W/i" --strip-components=1 --no-same-owner
while read -r _sum _f; do
  case "$_f" in
    intel-ucode/*) cp "$W/i/$_f" "$K/microcode/$_f" ;;
    amd-ucode/*) curl -fsSL --retry 5 -o "$K/microcode/$_f" "https://gitlab.com/kernel-firmware/linux-firmware/-/raw/$AMD_COMMIT/$_f" ;;
  esac
done < "$K/microcode.sha256"
check || { echo "CPU microcode: a file does not match kernel/microcode.sha256" >&2; (cd "$K/microcode" && sha256sum -c --quiet "$K/microcode.sha256") >&2 || true; exit 1; }
echo "CPU microcode: $(wc -l < "$K/microcode.sha256") files fetched"
