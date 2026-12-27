#!/bin/sh
# mst_sim.ko against the kernel in the build volume, with that kernel's drm_display_helper.ko.   sh kernel/mst_retry_test/build.sh DEST
set -e
HERE=$(cd "$(dirname "$0")" && pwd); mkdir -p "$1"; DEST=$(cd "$1" && pwd)
docker run --rm -v ${DESSERT_KERNEL_VOLUME:-dessert-ksrc}:/build -v "$HERE":/s:ro -v "$DEST":/dest dessert-kbuild sh -ec '
  C=$(ls -d /build/inputs/clang-r* | tail -n 1); export PATH=$C/bin:$PATH LD_LIBRARY_PATH=$C/lib
  W=/build/extmod-mst-sim; rm -rf /build/extmod-mst-sim; mkdir $W; cp /s/mst_sim.c $W/; echo "obj-m += mst_sim.o" > $W/Kbuild
  make -C /build/src O=/build/out ARCH=x86_64 LLVM=$C/bin/ CC=$(ls $C/bin/clang-[0-9]* | head -n 1) M=$W modules
  cp $W/mst_sim.ko /build/out/drivers/gpu/drm/display/drm_display_helper.ko /dest/; chown '"$(id -u):$(id -g)"' /dest/*.ko'
