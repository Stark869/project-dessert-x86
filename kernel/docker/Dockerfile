# dessert-kbuild: what a kernel build needs besides the compiler, which kernel/fetch_kernel_sources.sh puts in the volume.
FROM --platform=linux/amd64 debian:trixie
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update \
 && apt-get install -y --no-install-recommends bc binutils bison ca-certificates cpio curl dwarves file flex gcc git kmod libc6-dev libelf-dev \
      libssl-dev lz4 m4 make perl pkg-config python3 rsync xz-utils zstd \
 && rm -rf /var/lib/apt/lists/*
WORKDIR /build
