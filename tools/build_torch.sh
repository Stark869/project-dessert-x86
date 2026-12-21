#!/bin/sh
# Build kernel/dessert_torch/dessert-torch.c (the HP Elite x2 1012 G2 camera flash LED as a torch,
# HANDOFF.md 2026-12-21) against the kernel tree in the dessert-ksrc docker volume, strip it and sign it with that
# tree's module key. Rebuild after every kernel build.
#   tools/build_torch.sh [OUT.ko]      (default usb/kmod/dessert-torch.ko)
# insmod checks the vermagic and every symbol CRC, so a module from a different tree fails to load (logged by hwdetect.sh).
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
OUT=${1:-$ROOT/usb/kmod/dessert-torch.ko}
tar -C "$ROOT/kernel/dessert_torch" -cf - dessert-torch.c |
docker run --rm -i --network none -v ${DESSERT_KERNEL_VOLUME:-dessert-ksrc}:/build dessert-kbuild sh -c '
	set -e
	rm -rf /build/torch && mkdir -p /build/torch && cd /build/torch && tar xf -
	echo "obj-m := dessert-torch.o" > Kbuild
	C=$(ls -d /build/inputs/clang-r5849* | head -1)
	export PATH=$C/bin:$PATH LD_LIBRARY_PATH=$C/lib:${LD_LIBRARY_PATH:-}
	make -C /build/src O=/build/out ARCH=x86_64 LLVM=$C/bin/ CC=$C/bin/clang-22 M=/build/torch modules >&2
	cp dessert-torch.ko out.ko
	$C/bin/llvm-strip --strip-debug out.ko
	/build/out/scripts/sign-file sha1 /build/out/certs/signing_key.pem /build/out/certs/signing_key.x509 out.ko
'
docker run --rm -v ${DESSERT_KERNEL_VOLUME:-dessert-ksrc}:/build dessert-kbuild cat /build/torch/out.ko > "$OUT.tmp"
mv "$OUT.tmp" "$OUT"
modinfo "$OUT" | grep -E '^(vermagic|depends|sig_key):' || true
sha256sum "$OUT"
