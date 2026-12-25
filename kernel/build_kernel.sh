#!/bin/sh
# Build the Project Dessert x86 kernel: AOSP android17-6.18-lts + our patches + KernelSU, in the dessert-kbuild
# container, with the sources in the docker volume dessert-ksrc (kernel/fetch_kernel_sources.sh).
#
#   sh kernel/build_kernel.sh [BASE_CONFIG] [JOBS]
#
#   BASE_CONFIG  a kernel .config to start from. Default: the one embedded in the shipped kernel
#                (usb/out/BOOTX64.EFI), extracted with tools/extract_ikconfig.py. The upstream
#                source is Google's recovery kernel config (README "Building from scratch").
#   JOBS         parallel compile jobs (default: nproc)
#
# What it does:
#   1. applies the patches (isa_emu, ashmem, i915 and AMD colours, SELinux, Surface, ALC269, MAX98390, OV02C10, Speakup, SoundWire, btrtl/intel-hid fixes, CapivaOS sleep/button fixes) and
#      KernelSU (kernel/kernelsu/apply.sh)
#   2. writes the config (kernel/configure_whl.py --generic), the kernel command line and the
#      initramfs path, then olddefconfig
#   3. builds bzImage + modules
#   4. modules_install -> the stage0 initramfs (kernel/stage0_modules.txt) -> rebuild, so the
#      initramfs is embedded in the kernel
#   5. copies bzImage to usb/out/BOOTX64.EFI, the modules to usb/modules/ and the Bluetooth modules
#      to usb/kmod/
#
# The kernel image is the bootable kernel (BOOTX64.EFI): copy it to both EFI copies on the stick
# (EFI/BOOT/ and DESSERT/EFI/BOOT/) and pick "1 Update" to install it on the internal disk.
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
JOBS=${2:-$(nproc)}
VOL=${DESSERT_KERNEL_VOLUME:-dessert-ksrc}
C=${CLANG_DIR:-/build/inputs/clang-r584948b}

# CPU microcode to build in (kernel/microcode/, pinned by kernel/microcode.sha256).
sh "$ROOT/kernel/fetch_microcode.sh" || { echo "ERROR: no CPU microcode (kernel/fetch_microcode.sh)" >&2; exit 1; }

# The base config: the one embedded in the shipped kernel, unless one is given.
BASE=${1:-}
W=$(mktemp -d "${TMPDIR:-/tmp}/kcfg.XXXXXX"); trap 'rm -rf "$W"' EXIT
if [ -z "$BASE" ]; then
  BASE=$W/base.config
  python3 "$ROOT/tools/extract_ikconfig.py" "$ROOT/usb/out/BOOTX64.EFI" > "$BASE" \
    || { echo "no base config: pass one, or extract it with tools/extract_ikconfig.py"; exit 1; }
  echo "base config: extracted from $(basename "$ROOT/usb/out/BOOTX64.EFI")"
else
  echo "base config: $BASE"
  cp "$BASE" "$W/base.config"
  BASE=$W/base.config
fi

docker run --rm -i --platform linux/amd64 -v "$VOL":/build -v "$ROOT":/host:ro -v "$W":/cfg dessert-kbuild bash -s <<EOF
set -e
[ -x $C/bin/clang-22 ] || { echo "missing clang-22 in $C (set CLANG_DIR to an installed toolchain)" >&2; exit 1; }
export PATH=$C/bin:\$PATH LD_LIBRARY_PATH=$C/lib:\$LD_LIBRARY_PATH
# KernelSU reads its version from its own git checkout; the volume's files are root's, the
# checkout on the host is not, so git would refuse it without this.
git config --global --add safe.directory /build/inputs/KernelSU
mkdir -p /build/out
# Continue the kernel build number ("Linux version ... #N"): the build increments the .version
# file in the build directory, so the number of the kernel that is being replaced goes in.
if [ -f /host/usb/out/BOOTX64.EFI ]; then
  prev=\$(grep -a -m1 -o '#[0-9]\+ ' /host/usb/out/BOOTX64.EFI | head -1 | tr -dc '0-9')
  [ -n "\$prev" ] && echo "\$prev" > /build/out/.version && echo "kernel build number: #\$((prev + 1))"
fi
cd /build/src
# Pin the kernel release to "6.18.21-dessert-whl": without this, scripts/setlocalversion appends "+" when the tree is a (dirty) git checkout
# and nothing when it is a tarball, so the release (and the module directory the stick needs) depended on how the sources were unpacked.
: > .scmversion
# ... but this kernel's scripts/setlocalversion ignores .scmversion (it prints "+" for any git checkout past the tag): make it stop there.
sed -i 's|^\\tif ! head=\\\$(git rev-parse --verify HEAD 2>/dev/null); then|\\tif test -e "\\\$srctree/.scmversion" \\|\\| ! head=\\\$(git rev-parse --verify HEAD 2>/dev/null); then|' scripts/setlocalversion
grep -q 'srctree/.scmversion' scripts/setlocalversion || { echo "setlocalversion patch did not apply" >&2; exit 1; }

# 1. the patches
export P=/host/kernel/isa_emu_patch
sh \$P/apply.sh
P=/host/kernel/ashmem_shim sh /host/kernel/ashmem_shim/apply.sh
for s in i915_color_pipeline i915_edp_colorspace i915_edp_no_colorspace i915_edp_full_range \\
         i915_ignore_gamma amdgpu_edp_colorspace debug_selinux surface_sl7_sam alc269_hp_envy13_aq alc269_infinix_inbook_x3 speakup_say_from_to; do
  sh \$P/\$s.sh > /dev/null
done
python3 \$P/sdw_sl7.py /build/src > /dev/null
python3 \$P/sdw_link_skip.py /build/src > /dev/null
python3 \$P/upstream_fixes.py /build/src > /dev/null
python3 \$P/qca_rome_vendor_cc.py /build/src
python3 \$P/bt_fixes.py /build/src
python3 /host/kernel/isa_emu_patch/camera_7320.py /build/src
# Latitude 5290 2-in-1 cameras (gbOS86 PR #45): DMI-gated TPS68470/LPSS fixes, ov5670/ov8858/dw9714 sleep. After camera_7320.py.
P=/host/kernel/dell5290_camera SRC=/build/src sh /host/kernel/dell5290_camera/apply.sh
P=/host/kernel/kernelsu sh /host/kernel/kernelsu/apply.sh | tail -2
P=/host/kernel/surface sh /host/kernel/surface/apply.sh
# Cameras that cannot start yet must not block the working ones (HP Elite x2 1012 G2). After every other ipu-bridge change.
python3 /host/kernel/ipu_bridge_skip.py /build/src
# HP Elite x2 1012 G2 rear camera: PMIC board data, used only when the laptop reports a known board design. After ipu_bridge_skip.py.
python3 /host/kernel/hp1012_rear_camera.py /build/src
# Print the camera power GPIOs at probe (reports need them). After surface/apply.sh.
python3 /host/kernel/int3472_gpio_log.py /build/src
P=/host/kernel/max98390 sh /host/kernel/max98390/apply.sh
# Webcam sensor of some Galaxy Books: 26 MHz clock.
P=/host/kernel/ov02c10 sh /host/kernel/ov02c10/apply.sh
# Sleep, button, touchpad and AMD fixes from CapivaOS. After upstream_fixes.py (both change intel-hid).
P=/host/kernel/capiva sh /host/kernel/capiva/apply.sh
# DisplayPort MST and Thunderbolt dock fixes from the stable kernel.
P=/host/kernel/stable sh /host/kernel/stable/apply.sh

# 2. the config
cp /cfg/base.config /build/out/.config
python3 /host/kernel/configure_whl.py --generic /build/out/.config /build/out/.config.new
cp /build/out/.config.new /build/out/.config
/build/src/scripts/config --file /build/out/.config \\
  --set-str CMDLINE "\$(cat /host/kernel/isa_emu_patch/generic_cmdline.txt)" \\
  --set-str INITRAMFS_SOURCE ""
# Secure Boot (docs/secure-boot.md): the EFI stub carries a .sbat section, without which shim 16 refuses the kernel before it looks at
# the signature. The file is copied into the build volume so later incremental builds (isa_emu_patch/build.sh) still find it.
cp /host/kernel/sbat.csv /build/out/dessert-sbat.csv
/build/src/scripts/config --file /build/out/.config --set-str EFI_SBAT_FILE /build/out/dessert-sbat.csv
# CPU microcode inside the kernel: shim starts it without an initrd, the other place early loading looks in.
rm -rf /build/out/dessert-microcode && cp -r /host/kernel/microcode /build/out/dessert-microcode
/build/src/scripts/config --file /build/out/.config --set-str EXTRA_FIRMWARE_DIR /build/out/dessert-microcode \\
  --set-str EXTRA_FIRMWARE "\$(sed 's/^[0-9a-f]*  //' /host/kernel/microcode.sha256 | tr '\\n' ' ' | sed 's/ \$//')"
make -C /build/src O=/build/out ARCH=x86_64 LLVM=$C/bin/ CC=$C/bin/clang-22 olddefconfig > /dev/null 2> /tmp/olddefconfig.err || { cat /tmp/olddefconfig.err >&2; exit 1; }
cat /tmp/olddefconfig.err >&2
# A request the kernel refuses ("symbol value 'm' invalid for X": an on/off option asked for as a module) silently leaves X off:
# Broadcom PCIe/USB Wi-Fi and the whole ChromeOS menu were off that way until kernel #78. Stop instead.
if grep -q "invalid for" /tmp/olddefconfig.err; then echo "ERROR: configure_whl.py asks for values the kernel refuses (above)" >&2; exit 1; fi
# olddefconfig also drops an option whose dependency went away, silently: stop when a REQUIRED one (the early console, i915, KSU...) is lost.
python3 /host/kernel/configure_whl.py --check /build/out/.config || { echo "ERROR: a REQUIRED option of configure_whl.py did not survive olddefconfig (above)" >&2; exit 1; }

# 3. the kernel and the modules
make -C /build/src O=/build/out ARCH=x86_64 LLVM=$C/bin/ CC=$C/bin/clang-22 -j$JOBS bzImage modules

# 4. the stage0 initramfs (busybox + init + the modules stage0 loads) and the kernel with it
rm -rf /build/modroot_all
make -C /build/src O=/build/out ARCH=x86_64 LLVM=$C/bin/ CC=$C/bin/clang-22 \\
  modules_install INSTALL_MOD_PATH=/build/modroot_all INSTALL_MOD_STRIP=1 > /dev/null
sh /host/kernel/make_stage0_initramfs.sh /build/modroot_all /build/out/dessert_stage0.cpio
/build/src/scripts/config --file /build/out/.config --set-str INITRAMFS_SOURCE /build/out/dessert_stage0.cpio
make -C /build/src O=/build/out ARCH=x86_64 LLVM=$C/bin/ CC=$C/bin/clang-22 olddefconfig > /dev/null
make -C /build/src O=/build/out ARCH=x86_64 LLVM=$C/bin/ CC=$C/bin/clang-22 -j$JOBS bzImage
echo "BUILD OK"
EOF

# 5. the results
mkdir -p "$ROOT/usb/out" "$ROOT/usb/kmod"
docker run --rm -i --platform linux/amd64 -v "$VOL":/build -v "$ROOT":/host dessert-kbuild bash -s <<EOF
set -e
cp /build/out/arch/x86/boot/bzImage /host/usb/out/BOOTX64.EFI
# The module tree goes to usb/modules/lib/modules/<uname -r>/, the layout the release tarball
# has and the one usb/hwdetect.sh expects (it binds dessert/modules/lib/modules over /lib/modules).
rm -rf /host/usb/modules
mkdir -p /host/usb/modules/lib
cp -a /build/modroot_all/lib/modules /host/usb/modules/lib/
rm -f /host/usb/modules/lib/modules/*/build
# usb/hwdetect.sh binds dessert/modules/lib/modules/\$(uname -r): the directory name has to be the running kernel's release.
rel=\$(cat /build/out/include/config/kernel.release)
[ -f /host/usb/modules/lib/modules/\$rel/modules.dep ] || { echo "module tree is not usb/modules/lib/modules/\$rel" >&2; exit 1; }
# the files were written by root in the container: give them back to the user
chown -R $(id -u):$(id -g) /host/usb/modules /host/usb/kmod /host/usb/out/BOOTX64.EFI
for m in btusb btintel btrtl; do
  f=\$(find /build/out/drivers/bluetooth -name "\$m.ko" | head -1)
  [ -n "\$f" ] && cp "\$f" /host/usb/kmod/\$m.ko
done
EOF
# The microcode really is in the kernel: one built-in firmware entry per file.
docker run --rm -i --platform linux/amd64 -v "$VOL":/build:ro -v "$ROOT":/host:ro dessert-kbuild bash -s <<EOF || { echo "ERROR: the CPU microcode is not complete in the kernel" >&2; exit 1; }
set -e
while read -r s f; do
  o=/build/out/drivers/base/firmware_loader/builtin/\$f.gen.o
  objcopy -O binary -j .rodata \$o /tmp/fw.bin 2>/dev/null || $C/bin/llvm-objcopy -O binary -j .rodata \$o /tmp/fw.bin
  n=\$(stat -c %s /build/out/dessert-microcode/\$f)
  [ "\$(head -c \$n /tmp/fw.bin | sha256sum | cut -d' ' -f1)" = \$s ] || { echo "not built in: \$f" >&2; exit 1; }
done < /host/kernel/microcode.sha256
EOF
# 5b. Sign the kernel with the project's Secure Boot key (MOK) when this machine has it; the signed file is the one that ships (images,
# updates), so the module build ID below is taken from it. Without the key the kernel stays unsigned and boots with Secure Boot off.
_sr=0; sh "$ROOT/tools/secureboot/sign_kernel.sh" "$ROOT/usb/out/BOOTX64.EFI" || _sr=$?
case $_sr in 0|3) ;; *) echo "ERROR: signing the kernel failed (tools/secureboot/sign_kernel.sh)" >&2; exit 1;; esac
# Include the kernel and actual module tree so added or changed modules trigger deployment.
_rel=$(basename "$(dirname "$(ls "$ROOT"/usb/modules/lib/modules/*/modules.dep | head -n 1)")")
sh "$ROOT/kernel/module_build_id.sh" "$ROOT/usb/out/BOOTX64.EFI" "$ROOT/usb/modules/lib/modules/$_rel" > "$ROOT/usb/modules/lib/modules/$_rel/dessert-build-id"
# 6. Every out-of-tree module in usb/kmod is tied to this exact build (vermagic, symbol CRCs, the PSYS .kernel stamp the camera
# script reads): rebuild them all, check their CRCs against Module.symvers and record that in usb/kmod/kmod.kernel. Kernel #76
# shipped with a stale PSYS stamp (Intel camera HAL off) and #78 first came out with #76's v4l2loopback/volume-key/modem modules.
sh "$ROOT/tools/build_kmods.sh" || { echo "ERROR: the out-of-tree modules do not match this kernel (tools/build_kmods.sh)" >&2; exit 1; }
for _p in "$ROOT/build/ipu6hal-pack" "$ROOT/build/image-usb/ipu6hal"; do
  [ -d "$_p" ] && cp "$ROOT/usb/kmod/intel-ipu6-psys.ko" "$ROOT/usb/kmod/intel-ipu6-psys.ko.kernel" "$_p/"
done
sh "$ROOT/tools/check_kernel_payloads.sh" "$ROOT/usb/out/BOOTX64.EFI" "$ROOT/usb" || echo "WARNING: usb/ is not ready to ship with this kernel (above)"
echo "kernel: usb/out/BOOTX64.EFI ($(wc -c < "$ROOT/usb/out/BOOTX64.EFI" | tr -d " ") bytes)"
echo "modules: $(find "$ROOT/usb/modules" -name '*.ko' | wc -l) in usb/modules/"
echo
echo "Test it:  kernel/isa_emu_test/run_isa_qemu.py usb/out/BOOTX64.EFI   (expects ISA_EMU_TEST_PASS)"
echo "Ship it:  copy usb/out/BOOTX64.EFI to both EFI copies on the stick, then '1 Update'."
