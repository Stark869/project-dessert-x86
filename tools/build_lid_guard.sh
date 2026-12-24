#!/bin/sh
# Build kernel/dessert_lid_guard/dessert-lid-guard.c (keeps a closed laptop dark across s2idle resumes; from OpenBook,
# GPL-2.0) against the kernel tree in the dessert-ksrc docker volume, strip it and sign it with that
# tree's module key. Rebuild after every kernel build.
#   tools/build_lid_guard.sh [OUT.ko]      (default usb/kmod/dessert-lid-guard.ko)
# insmod checks the vermagic and every symbol CRC, so a module from a different tree fails to load (logged by hwdetect.sh).
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
OUT=${1:-$ROOT/usb/kmod/dessert-lid-guard.ko}
tar -C "$ROOT/kernel/dessert_lid_guard" -cf - dessert-lid-guard.c |
docker run --rm -i --network none -v ${DESSERT_KERNEL_VOLUME:-dessert-ksrc}:/build dessert-kbuild sh -c '
	set -e
	rm -rf /build/lidguard && mkdir -p /build/lidguard && cd /build/lidguard && tar xf -
	echo "obj-m := dessert-lid-guard.o" > Kbuild
	C=$(ls -d /build/inputs/clang-r5849* | head -1)
	export PATH=$C/bin:$PATH LD_LIBRARY_PATH=$C/lib:${LD_LIBRARY_PATH:-}
	make -C /build/src O=/build/out ARCH=x86_64 LLVM=$C/bin/ CC=$C/bin/clang-22 M=/build/lidguard modules >&2
	cp dessert-lid-guard.ko out.ko
	$C/bin/llvm-strip --strip-debug out.ko
	/build/out/scripts/sign-file sha1 /build/out/certs/signing_key.pem /build/out/certs/signing_key.x509 out.ko
'
docker run --rm -v ${DESSERT_KERNEL_VOLUME:-dessert-ksrc}:/build dessert-kbuild cat /build/lidguard/out.ko > "$OUT.tmp"
mv "$OUT.tmp" "$OUT"
modinfo "$OUT" | grep -E '^(vermagic|depends|sig_key):' || true
sha256sum "$OUT"
