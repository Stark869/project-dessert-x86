#!/bin/sh
# Build the instruction emulator's tests in the dessert-kbuild image: core_test (runs on this computer) and t (the /init of
# run_isa_qemu.py). Usage: kernel/isa_emu_test/build_test.sh
set -e
KERNEL=$(cd "$(dirname "$0")/.." && pwd)
docker run --rm -u "$(id -u):$(id -g)" -v "$KERNEL":/k -w /k/isa_emu_test dessert-kbuild sh -ec '
  W="-O2 -Wall -Wno-sign-compare"
  gcc $W -static core_test.c ../isa_emu_patch/isa_emu_core.c -o core_test
  gcc $W -ffreestanding -nostdlib -static -fno-stack-protector -fno-pie -no-pie -fno-tree-loop-distribute-patterns \
    -Wl,--build-id=none guest_test.c ../isa_emu_patch/isa_emu_core.c -o t'
