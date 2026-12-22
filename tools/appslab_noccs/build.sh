#!/bin/sh
# Builds usb/libdessert_noccs.so from noccs.c (x86_64 glibc; it uses only GLIBC_2.2.5 symbols, so any guest glibc loads it, and it
# interposes getenv so the fix survives a program that rebuilds its environment).
set -eu
D=$(cd "$(dirname "$0")" && pwd)
LIB=$D/../../usb/libdessert_noccs.so
gcc -O2 -fPIC -shared -nostartfiles -s -Wl,--hash-style=both -o "$LIB" "$D/noccs.c"
objdump -T "$LIB" | grep -q 'GLIBC_2.2.5.*setenv'            # still links the old glibc
objdump -T "$LIB" | grep -q ' getenv$'                      # exports getenv (the interposer)
! objdump -T "$LIB" | grep -oE 'GLIBC_[0-9.]+' | grep -qv '^GLIBC_2\.2\.5$'   # nothing needs a newer glibc
echo "built usb/libdessert_noccs.so"
