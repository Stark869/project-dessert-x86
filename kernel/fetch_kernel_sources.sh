#!/bin/bash
# Get everything the kernel is built from (kernel/sources.env) into a docker volume. What is there already is not fetched again.
#
#   kernel/fetch_kernel_sources.sh          volume dessert-ksrc, or $DESSERT_KERNEL_VOLUME
#
# About 2.5 GB of downloads. The volume then has
#   /build/kernel-COMMIT.tar.zst     the kernel as Google has it; kernel/build_kernel.sh unpacks and patches it for every build
#   /build/inputs/clang-...          the compiler
#   /build/inputs/KernelSU           its git checkout
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/kernel/sources.env"
VOL=${DESSERT_KERNEL_VOLUME:-dessert-ksrc}
DL=$ROOT/build/dl

docker info > /dev/null 2>&1 || { echo "docker is not running" >&2; exit 1; }
docker image inspect dessert-kbuild > /dev/null 2>&1 || docker build -t dessert-kbuild "$ROOT/kernel/docker"
docker volume create "$VOL" > /dev/null
mkdir -p "$DL"

box() { docker run --rm -i -v "$VOL":/build -v "$DL":/dl:ro dessert-kbuild bash -euo pipefail -c "$1"; }
have() { box "[ -e '/build/$1' ]"; }

# one commit without history; git checks every byte against the commit's name
if have "kernel-$KERNEL_COMMIT.tar.zst"; then
  echo "kernel: there"
else
  echo "kernel: $KERNEL_GIT $KERNEL_COMMIT"
  git init -q --bare "$DL/kernel.git"
  git -C "$DL/kernel.git" cat-file -e "$KERNEL_COMMIT^{tree}" 2> /dev/null || git -C "$DL/kernel.git" fetch -q --depth 1 "$KERNEL_GIT" "$KERNEL_COMMIT"
  git -C "$DL/kernel.git" archive "$KERNEL_COMMIT" |
    box "zstd -q -T0 -3 -o /build/new.tar.zst && mv /build/new.tar.zst /build/kernel-$KERNEL_COMMIT.tar.zst"
fi

if have "inputs/$CLANG/bin/clang"; then
  echo "compiler: there"
else
  echo "compiler: $CLANG_GIT $CLANG_TAG $CLANG"
  [ -d "$DL/clang" ] || git clone -q --depth 1 --branch "$CLANG_TAG" --filter=blob:none --sparse "$CLANG_GIT" "$DL/clang"
  git -C "$DL/clang" sparse-checkout set "$CLANG"
  # without the C++ library, Python and the parts for Android programs
  tar -C "$DL/clang" --exclude="$CLANG/"{android_libc++,musl,python3,runtimes_ndk_cxx} -c "$CLANG" | box "mkdir -p /build/inputs && tar -C /build/inputs -x --no-same-owner"
fi

if have inputs/KernelSU/kernel/Kbuild; then
  echo "KernelSU: there"
else
  echo "KernelSU: $KSU_GIT $KSU_TAG"
  [ -d "$DL/KernelSU" ] || git clone -q "$KSU_GIT" "$DL/KernelSU"
  git -C "$DL/KernelSU" checkout -q "$KSU_TAG"
  tar -C "$DL" -c KernelSU | box "mkdir -p /build/inputs && tar -C /build/inputs -x --no-same-owner"
fi
echo "ready: kernel/build_kernel.sh"
