#!/bin/sh
# Build kernel/v4l2loopback (the camera bridge's fallback video device) against the kernel tree in the dessert-ksrc docker
# volume, strip it and sign it with that tree's module key, like tools/build_volkeys.sh. Rebuild after every kernel build
# (tools/build_kmods.sh runs it): insmod checks the vermagic and every symbol CRC.
#   tools/build_v4l2loopback.sh [OUT.ko]      (default usb/kmod/v4l2loopback.ko)
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
OUT=${1:-$ROOT/usb/kmod/v4l2loopback.ko}
tar -C "$ROOT/kernel/v4l2loopback" -cf - v4l2loopback.c v4l2loopback.h v4l2loopback_formats.h frame_sizes.h |
docker run --rm -i --network none -v ${DESSERT_KERNEL_VOLUME:-dessert-ksrc}:/build dessert-kbuild sh -c '
	set -e
	rm -rf /build/v4l2lb && mkdir -p /build/v4l2lb && cd /build/v4l2lb && tar xf -
	echo "obj-m := v4l2loopback.o" > Kbuild
	C=$(ls -d /build/inputs/clang-r5849* | head -1)
	export PATH=$C/bin:$PATH LD_LIBRARY_PATH=$C/lib:${LD_LIBRARY_PATH:-}
	make -C /build/src O=/build/out ARCH=x86_64 LLVM=$C/bin/ CC=$C/bin/clang-22 M=/build/v4l2lb modules >&2
	cp v4l2loopback.ko out.ko
	$C/bin/llvm-strip --strip-debug out.ko
	/build/out/scripts/sign-file sha1 /build/out/certs/signing_key.pem /build/out/certs/signing_key.x509 out.ko
'
docker run --rm -v ${DESSERT_KERNEL_VOLUME:-dessert-ksrc}:/build dessert-kbuild cat /build/v4l2lb/out.ko > "$OUT.tmp"
mv "$OUT.tmp" "$OUT"
modinfo "$OUT" | grep -E '^(vermagic|depends|sig_key):' || true
sha256sum "$OUT"
