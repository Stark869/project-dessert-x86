#!/bin/sh
# Prints the release of a kernel image, as "uname -r" does when it runs: tools/kernel_release.sh usb/out/BOOTX64.EFI
# The boot protocol of Linux has the place of that text, less 512, in the two bytes at 526 (Documentation/arch/x86/boot.rst).
[ -s "$1" ] || exit 1
_at=$(($(od -An -tu2 -j526 -N2 "$1")))
[ $_at -gt 0 ] || exit 1
dd if="$1" bs=1 skip=$((_at + 512)) count=200 2>/dev/null | tr '\0' '\n' | sed -n '1s/ .*//p'
