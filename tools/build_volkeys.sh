#!/bin/sh
# Build kernel/dessert_volkeys/dessert-volkeys.c (the Latitude 7320 Detachable's side volume buttons on their own input
# device, HANDOFF.md 2026-12-02) against the kernel tree in the dessert-ksrc docker volume, strip it and sign it with that
# tree's module key. Rebuild after every kernel build.
#   tools/build_volkeys.sh [OUT.ko]      (default usb/kmod/dessert-volkeys.ko)
# insmod checks the vermagic and every symbol CRC, so a module from a different tree fails to load (logged by hwdetect.sh).
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
OUT=${1:-$ROOT/usb/kmod/dessert-volkeys.ko}
tar -C "$ROOT/kernel/dessert_volkeys" -cf - dessert-volkeys.c |
docker run --rm -i --network none -v ${DESSERT_KERNEL_VOLUME:-dessert-ksrc}:/build dessert-kbuild sh -c '
	set -e
	rm -rf /build/volkeys && mkdir -p /build/volkeys && cd /build/volkeys && tar xf -
	echo "obj-m := dessert-volkeys.o" > Kbuild
	C=$(ls -d /build/inputs/clang-r5849* | head -1)
	export PATH=$C/bin:$PATH LD_LIBRARY_PATH=$C/lib:${LD_LIBRARY_PATH:-}
	make -C /build/src O=/build/out ARCH=x86_64 LLVM=$C/bin/ CC=$C/bin/clang-22 M=/build/volkeys modules >&2
	cp dessert-volkeys.ko out.ko
	$C/bin/llvm-strip --strip-debug out.ko
	/build/out/scripts/sign-file sha1 /build/out/certs/signing_key.pem /build/out/certs/signing_key.x509 out.ko
'
docker run --rm -v ${DESSERT_KERNEL_VOLUME:-dessert-ksrc}:/build dessert-kbuild cat /build/volkeys/out.ko > "$OUT.tmp"
mv "$OUT.tmp" "$OUT"
modinfo "$OUT" | grep -E '^(vermagic|depends|sig_key):' || true
sha256sum "$OUT"
