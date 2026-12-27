#!/bin/sh
# Build soft_gk: runs in the dessert-kbuild image with the project at /host and the kernel's volume (for the compiler) at /build.
#
#   docker run --rm -v dessert-ksrc:/build:ro -v "$PWD":/host dessert-kbuild sh /host/gatekeeper/build.sh
#
# There is no Android SDK in this: the program is linked with the system's own libraries, which have to be in gatekeeper/libs (libbinder_ndk,
# liblog and libcrypto from system/lib64, libc and libdl from the runtime APEX; Google's files, so not in git).
set -eu
. /host/kernel/sources.env
BIN=/build/inputs/$CLANG/bin
cd "$(dirname "$0")"
$BIN/clang-22 --target=x86_64-linux-android36 -std=gnu23 -O2 -fPIE -ffreestanding -fno-stack-protector -fvisibility=hidden \
  -Wall -Wextra -Werror -c soft_gk.c -o soft_gk.o
$BIN/ld.lld -pie -e _start --dynamic-linker=/system/bin/linker64 --hash-style=gnu --no-undefined -z now -z noexecstack \
  -o soft_gk soft_gk.o -Llibs -lc -ldl -llog -lcrypto -lbinder_ndk
rm soft_gk.o
$BIN/llvm-strip soft_gk
$BIN/llvm-readelf -d soft_gk | grep -E 'NEEDED|FLAGS'
