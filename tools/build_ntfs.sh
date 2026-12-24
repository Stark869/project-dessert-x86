#!/bin/sh
# Build the kernel's own NTFS driver (fs/ntfs3) as a module, usb/kmod/dessert-ntfs.ko, for NTFS_DRIVES (hook.sh dessert_ntfs):
# the shipped kernel has CONFIG_NTFS3_FS off. Built from the source and tree in the dessert-ksrc docker volume, stripped and signed
# with that tree's module key. Rebuild after every kernel build (tools/build_kmods.sh does).
#   tools/build_ntfs.sh [OUT.ko]      (default usb/kmod/dessert-ntfs.ko)
# CONFIG_NTFS_FS adds the file system type "ntfs", which the driver only ever mounts read-only, remounts included; "ntfs3" can write.
# kernel/dessert_ntfs/0-stable-6.18.71.patch: the stable kernel's fixes to the driver since 6.18.39 (damaged drives, compressed files).
# kernel/dessert_ntfs/no-repair.patch: a drive that needs repair is refused for writing before anything is written to it.
# kernel/dessert_ntfs/marked-until-ejected.patch: a drive unplugged after a change is always recognised as not cleanly closed.
# kernel/dessert_ntfs/one-owner.patch: every file has the mount's owner and permissions, as on vfat and exfat.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
OUT=${1:-$ROOT/usb/kmod/dessert-ntfs.ko}
TMP=${OUT%.ko}.new.ko   # modinfo wants a name ending in .ko
docker run --rm --network none -v ${DESSERT_KERNEL_VOLUME:-dessert-ksrc}:/build -v "$ROOT/kernel/dessert_ntfs":/k:ro dessert-kbuild sh -c '
	set -e
	rm -rf /build/ntfs && cp -r /build/src/fs/ntfs3 /build/ntfs && cd /build/ntfs
	git apply -p1 --whitespace=nowarn /k/0-stable-6.18.71.patch
	git apply -p1 --verbose /k/no-repair.patch /k/one-owner.patch /k/marked-until-ejected.patch >&2
	C=$(ls -d /build/inputs/clang-r5849* | head -1)
	export PATH=$C/bin:$PATH LD_LIBRARY_PATH=$C/lib:${LD_LIBRARY_PATH:-}
	make -C /build/src O=/build/out ARCH=x86_64 LLVM=$C/bin/ CC=$C/bin/clang-22 M=/build/ntfs \
		CONFIG_NTFS3_FS=m CONFIG_NTFS3_LZX_XPRESS=y KCFLAGS="-DCONFIG_NTFS_FS=1 -DCONFIG_NTFS3_LZX_XPRESS=1" -j4 modules >&2
	cp ntfs3.ko out.ko
	$C/bin/llvm-strip --strip-debug out.ko
	/build/out/scripts/sign-file sha1 /build/out/certs/signing_key.pem /build/out/certs/signing_key.x509 out.ko
'
docker run --rm -v ${DESSERT_KERNEL_VOLUME:-dessert-ksrc}:/build dessert-kbuild cat /build/ntfs/out.ko > "$TMP"
modinfo "$TMP" | grep -q '^alias: *fs-ntfs$' || { rm -f "$TMP"; echo "build_ntfs: the module has no read-only \"ntfs\" type" >&2; exit 1; }
mv "$TMP" "$OUT"
modinfo "$OUT" | grep -E '^(vermagic|depends|sig_key|alias):' || true
sha256sum "$OUT"
