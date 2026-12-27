#!/bin/bash
# The part of kernel/build_kernel.sh that runs in the dessert-kbuild image: /build is the volume, /host this project (read only),
# /cfg/base.config the configuration to start from. Usage: build_in_container.sh JOBS LAST_BUILD_NUMBER
set -euo pipefail
JOBS=$1 LAST=$2
. /host/kernel/sources.env
CC_DIR=/build/inputs/$CLANG/bin
SRC=/build/src OUT=/build/out MODULES=/build/modroot_all
export PATH=$CC_DIR:$PATH
step() { echo "== $* ($(date +%T))"; }
kmake() { make -C $SRC O=$OUT ARCH=x86_64 LLVM="$CC_DIR/" CC="$CC_DIR/clang-22" "$@"; }
option() { $SRC/scripts/config --file $OUT/.config "$@"; }

[ -x "$CC_DIR/clang-22" ] || { echo "no compiler in $CC_DIR (kernel/fetch_kernel_sources.sh)" >&2; exit 1; }
# KernelSU asks its own git checkout for its version, and git refuses one that belongs to another user
git config --global --add safe.directory /build/inputs/KernelSU

step "source"
rm -rf /build/src.new
mkdir -p /build/src.new $SRC $OUT
tar -C /build/src.new -xf "/build/kernel-$KERNEL_COMMIT.tar.zst"
/host/kernel/patch_tree.sh /build/src.new
# only files with other contents get a new date, so make compiles only what they touch
rsync -rlp --checksum --delete --itemize-changes /build/src.new/ $SRC/ | awk '/^[>*c]/ { n++ } END { print n + 0, "files changed since the last build" }'
rm -rf /build/src.new

step "configuration"
cp /host/kernel/sbat.csv $OUT/dessert-sbat.csv
rm -rf $OUT/dessert-microcode
cp -r /host/kernel/microcode $OUT/dessert-microcode
python3 /host/kernel/options.py set /cfg/base.config $OUT/.config
# SBAT: without this section shim refuses the kernel (docs/secure-boot.md). Microcode: shim starts the kernel without an initrd, so it has
# to be inside.
option --set-str CMDLINE "$(cat /host/kernel/isa_emu_patch/generic_cmdline.txt)" --set-str INITRAMFS_SOURCE "" \
  --set-str EFI_SBAT_FILE $OUT/dessert-sbat.csv --set-str EXTRA_FIRMWARE_DIR $OUT/dessert-microcode \
  --set-str EXTRA_FIRMWARE "$(awk '{ printf "%s%s", s, $2; s = " " }' /host/kernel/microcode.sha256)"
kmake olddefconfig > /dev/null 2> /tmp/config.err || { cat /tmp/config.err >&2; exit 1; }
cat /tmp/config.err >&2
# "symbol value 'm' invalid for X": X can only be on or off, and is now off
if grep -q "invalid for" /tmp/config.err; then echo "ERROR: kernel/options.txt asks for values the kernel refuses" >&2; exit 1; fi
python3 /host/kernel/options.py check $OUT/.config || { echo "ERROR: a needed option is lost" >&2; exit 1; }

step "kernel and modules"
[ "$LAST" = 0 ] || echo "$LAST" > $OUT/.version         # make adds one: "Linux version ... #N"
kmake -s -j"$JOBS" bzImage modules
rm -rf $MODULES
kmake -s modules_install INSTALL_MOD_PATH=$MODULES INSTALL_MOD_STRIP=1

step "kernel with the start system inside"
number=$(cat $OUT/.version)
python3 /host/kernel/make_stage0_initramfs.py $MODULES $OUT/dessert_stage0.cpio
option --set-str INITRAMFS_SOURCE $OUT/dessert_stage0.cpio
kmake olddefconfig > /dev/null
echo $((number - 1)) > $OUT/.version                    # the same kernel, so the same number
kmake -s -j"$JOBS" bzImage

# every microcode file is really in the image
while read -r sum file; do
  llvm-objcopy -O binary -j .rodata "$OUT/drivers/base/firmware_loader/builtin/$file.gen.o" /tmp/fw
  [ "$(head -c "$(stat -c %s "$OUT/dessert-microcode/$file")" /tmp/fw | sha256sum | cut -d' ' -f1)" = "$sum" ] ||
    { echo "ERROR: microcode $file is not in the kernel" >&2; exit 1; }
done < /host/kernel/microcode.sha256
step "done: $(cat $OUT/include/config/kernel.release) #$(cat $OUT/.version)"
