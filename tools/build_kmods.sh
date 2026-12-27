#!/bin/sh
# Rebuild every out-of-tree module in usb/kmod/ for the kernel now in the dessert-ksrc volume (/build/out), check each one's
# symbol CRCs against that build's Module.symvers, and record the result in usb/kmod/kmod.kernel:
#   line 1   "RELEASE #N" of the kernel (the bzImage's own version string)
#   then     "sha256  path" of every kmod/**.ko that passed
# tools/check_kernel_payloads.sh refuses an update or image whose kmod/ is not listed there for its kernel. A label alone
# was not enough: kernel #78 kept #76's release name, so the old v4l2loopback, volume-key and modem modules still had the
# right vermagic but wrong CRCs, and insmod would have refused them on the laptop (2026-12-15).
#   tools/build_kmods.sh            rebuild all, check, write the manifest (kernel/build_kernel.sh runs it)
#   tools/build_kmods.sh --check    only check the modules as they are and write the manifest if they all pass
# Bluetooth (btintel, btrtl, btusb) is copied from the kernel build by build_kernel.sh; it is only checked here.
set -u
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
K=$ROOT/usb/kmod
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT HUP INT TERM
die() { echo "build_kmods: $*" >&2; exit 1; }

if [ "${1:-}" != --check ]; then
  sh "$ROOT/tools/build_volkeys.sh" > /dev/null || die "dessert-volkeys.ko did not build"
  sh "$ROOT/tools/build_v4l2loopback.sh" > /dev/null || die "v4l2loopback.ko did not build"
  sh "$ROOT/tools/build_lid_guard.sh" > /dev/null || die "dessert-lid-guard.ko did not build"
  sh "$ROOT/tools/build_torch.sh" > /dev/null || die "dessert-torch.ko did not build"
  sh "$ROOT/tools/build_ntfs.sh" > /dev/null || die "dessert-ntfs.ko did not build"
  docker run --rm -v ${DESSERT_KERNEL_VOLUME:-dessert-ksrc}:/build -v "$ROOT/kernel":/k -v "$ROOT/usb":/u dessert-kbuild sh /k/dessert_wwan/build.sh \
    > "$T/wwan.log" 2>&1 && grep -q WWAN_BUILD_DONE "$T/wwan.log" || { cat "$T/wwan.log" >&2; die "the wwan modules did not build"; }
  docker run --rm -v "$ROOT/usb":/u dessert-kbuild chown -R "$(id -u):$(id -g)" /u/kmod/wwan
  IPU6_DRIVERS=${IPU6_DRIVERS:-$ROOT/build/intel/ipu6-drivers}
  if [ -d "$IPU6_DRIVERS/drivers" ]; then
    sh "$ROOT/tools/build_ipu6_psys.sh" "$IPU6_DRIVERS" "$K/intel-ipu6-psys.ko" > /dev/null || die "intel-ipu6-psys.ko did not build"
  else
    echo "WARNING: no Intel ipu6-drivers checkout at $IPU6_DRIVERS: intel-ipu6-psys.ko was NOT rebuilt" >&2
  fi
fi

# The kernel this volume built, and its exports.
docker run --rm -v ${DESSERT_KERNEL_VOLUME:-dessert-ksrc}:/build dessert-kbuild cat /build/out/Module.symvers > "$T/symvers" || die "no Module.symvers in the volume"
docker run --rm -v ${DESSERT_KERNEL_VOLUME:-dessert-ksrc}:/build dessert-kbuild cat /build/out/arch/x86/boot/bzImage > "$T/bz" || die "no bzImage in the volume"
# usb/out/BOOTX64.EFI may be signed for Secure Boot (tools/secureboot/sign_kernel.sh): compare it without the signature.
cmp -s "$T/bz" "$ROOT/usb/out/BOOTX64.EFI" \
  || [ "$(python3 -I "$ROOT/tools/secureboot/pe_unsigned.py" "$T/bz" | cut -d' ' -f1)" = "$(python3 -I "$ROOT/tools/secureboot/pe_unsigned.py" "$ROOT/usb/out/BOOTX64.EFI" | cut -d' ' -f1)" ] \
  || die "usb/out/BOOTX64.EFI is not the volume's kernel: copy the build first (kernel/build_kernel.sh)"
_o=$(od -An -tu2 -j 526 -N 2 "$T/bz" | tr -d ' ')
VER=$(dd if="$T/bz" bs=1 skip=$((_o + 512)) count=200 2>/dev/null | tr '\0' '\n' | head -n 1)
WANT="${VER%% *} $(echo "$VER" | sed -n 's/.*\(#[0-9][0-9]*\).*/\1/p')"

# Exports of the out-of-tree modules themselves (usb_wwan uses usbserial's, option uses usb_wwan's ...).
: > "$T/own"
(cd "$ROOT/usb" && find kmod -name '*.ko' | sort) > "$T/kos"
bad=0
while read -r p; do
  /sbin/modprobe --dump-modversions "$ROOT/usb/$p" 2>/dev/null | while read -r crc sym; do
    [ "$sym" = module_layout ] && continue
    want=$(awk -v s="$sym" '$2 == s { print $1; exit }' "$T/symvers")
    [ -z "$want" ] && continue   # exported by another kmod module: insmod checks it against that one
    [ "$want" = "$crc" ] || echo "$p: $sym has CRC $crc, the kernel's is $want"
  done > "$T/m"
  vm=$(/sbin/modinfo -F vermagic "$ROOT/usb/$p" 2>/dev/null | cut -d' ' -f1)
  [ "$vm" = "${WANT%% *}" ] || echo "$p: vermagic $vm is not ${WANT%% *}" >> "$T/m"
  if [ -s "$T/m" ]; then cat "$T/m" >&2; bad=1; fi
done < "$T/kos"
[ $bad = 0 ] || die "some modules in usb/kmod do not match kernel $WANT (above): rebuild them (tools/build_kmods.sh)"
{ echo "$WANT"; (cd "$ROOT/usb" && sha256sum $(cat "$T/kos")); } > "$K/kmod.kernel"
echo "kmod: $(wc -l < "$T/kos") modules match $WANT (CRCs checked against Module.symvers); usb/kmod/kmod.kernel written"
