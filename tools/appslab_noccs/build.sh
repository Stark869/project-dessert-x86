#!/bin/sh
# Builds usb/libdessert_noccs.so from noccs.c (x86_64 glibc; it uses setenv only, GLIBC_2.2.5, so any guest glibc loads it).
set -eu
D=$(cd "$(dirname "$0")" && pwd)
gcc -O2 -fPIC -shared -nostartfiles -s -Wl,--hash-style=both -o "$D/../../usb/libdessert_noccs.so" "$D/noccs.c"
objdump -T "$D/../../usb/libdessert_noccs.so" | grep -q 'GLIBC_2.2.5.*setenv'
echo "built usb/libdessert_noccs.so"
