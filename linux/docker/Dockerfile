# dessert-linuxbuild: host tools for Dessert Linux's compositor (linux/compositor): meson and ninja to cross-build
# libwayland-server, libffi and libxkbcommon with the NDK (mounted at /ndk), wayland-scanner for the protocols,
# and the host libraries the upstream host tests link against. Build: docker build -t dessert-linuxbuild linux/docker
FROM ubuntu:24.04
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      meson ninja-build pkg-config bison make g++ python3 xz-utils ca-certificates \
      libwayland-bin libwayland-dev libxkbcommon-dev valgrind \
    && rm -rf /var/lib/apt/lists/*
