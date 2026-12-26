#!/bin/bash
# Build Dessert's kernel and its modules.
#
#   kernel/build_kernel.sh [BASE_CONFIG]        JOBS=N for fewer or more compilers at a time
#
# Needs docker and kernel/fetch_kernel_sources.sh once. It starts from the configuration inside the kernel in usb/out, or from
# BASE_CONFIG, and puts kernel/options.txt on top. The results replace what is there:
#   usb/out/BOOTX64.EFI      the kernel, signed for Secure Boot when this computer has the key
#   usb/modules/             every module, for the disk and the stick
#   usb/kmod/                our own modules, Bluetooth, and the list of what was checked (tools/build_kmods.sh)
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
VOL=${DESSERT_KERNEL_VOLUME:-dessert-ksrc}
KERNEL=$ROOT/usb/out/BOOTX64.EFI
fail() { echo "ERROR: $*" >&2; exit 1; }

sh "$ROOT/kernel/fetch_microcode.sh" || fail "no processor microcode"

cfg=$(mktemp -d); trap 'rm -rf "$cfg"' EXIT
last=0
if [ -f "$KERNEL" ]; then
  # "Linux version ... #N": count on from the kernel that is replaced
  last=$(grep -a -m1 -o '#[0-9]\+ ' "$KERNEL" | head -n 1 | tr -dc 0-9)
fi
if [ $# -ge 1 ]; then
  cp "$1" "$cfg/base.config"
else
  python3 "$ROOT/tools/extract_ikconfig.py" "$KERNEL" > "$cfg/base.config" || fail "no configuration in $KERNEL, name a file"
fi

docker run --rm -v "$VOL":/build -v "$ROOT":/host:ro -v "$cfg":/cfg:ro dessert-kbuild \
  /host/kernel/build_in_container.sh "${JOBS:-$(nproc)}" "${last:-0}"

echo "== results"
mkdir -p "$ROOT/usb/out" "$ROOT/usb/kmod"
rm -rf "$ROOT/usb/modules"
mkdir -p "$ROOT/usb/modules"
docker run --rm -v "$VOL":/build:ro -v "$ROOT/usb":/usb dessert-kbuild bash -euc '
  cp /build/out/arch/x86/boot/bzImage /usb/out/BOOTX64.EFI
  cp -a /build/modroot_all/lib /usb/modules/
  rm -f /usb/modules/lib/modules/*/build
  for name in btusb btintel btrtl; do cp /build/out/drivers/bluetooth/$name.ko /usb/kmod/; done
  chown -R "$1" /usb/modules /usb/out/BOOTX64.EFI /usb/kmod/bt{usb,intel,rtl}.ko
  cat /build/out/include/config/kernel.release' - "$(id -u):$(id -g)" > "$cfg/release"
modules=$ROOT/usb/modules/lib/modules/$(cat "$cfg/release")
[ -f "$modules/modules.dep" ] || fail "no modules in $modules"      # usb/hwdetect.sh looks for the name uname -r gives

# signed before anything is derived from the file; 3 = no key here, then the kernel only starts with Secure Boot off
sh "$ROOT/tools/secureboot/sign_kernel.sh" "$KERNEL" || [ $? = 3 ] || fail "the kernel could not be signed"
sh "$ROOT/kernel/module_build_id.sh" "$KERNEL" "$modules" > "$modules/dessert-build-id"

# our own modules only fit exactly this build
sh "$ROOT/tools/build_kmods.sh" || fail "the modules in usb/kmod do not fit this kernel"
for pack in "$ROOT/build/ipu6hal-pack" "$ROOT/build/image-usb/ipu6hal"; do
  [ ! -d "$pack" ] || cp "$ROOT"/usb/kmod/intel-ipu6-psys.ko{,.kernel} "$pack/"
done
sh "$ROOT/tools/check_kernel_payloads.sh" "$KERNEL" "$ROOT/usb" || echo "WARNING: usb/ cannot be shipped with this kernel yet, see above"

echo "kernel:  $KERNEL, $(stat -c %s "$KERNEL") bytes"
echo "modules: $(find "$modules" -name '*.ko' | wc -l)"
echo "next:    kernel/isa_emu_test/run_isa_qemu.py and tools/qemu_boot_test.py"
