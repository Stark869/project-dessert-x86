# dessert-secureboot: the tools for the Secure Boot chain (docs/secure-boot.md).
#   sbsigntool        sbsign/sbverify: sign the kernel with the Dessert MOK, check signatures
#   libarchive-tools  bsdtar: unpack Fedora's shim-x64 rpm (tools/secureboot/fetch_shim.sh)
#   binutils          objdump: check the kernel's .sbat section
#   ovmf qemu-system-x86 python3-virt-firmware mtools: tools/secureboot/test_secureboot_qemu.sh (OVMF with Microsoft's keys,
#                     Secure Boot on, our certificate added to db)
# Build: docker build -t dessert-secureboot tools/secureboot
FROM debian:trixie
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      sbsigntool libarchive-tools binutils openssl ca-certificates \
      ovmf qemu-system-x86 python3-virt-firmware mtools dosfstools \
    && rm -rf /var/lib/apt/lists/*
