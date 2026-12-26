#!/bin/sh
# Run inside the kernel source root (/build/src). Idempotent.
set -e
exec python3 "$(dirname "$0")/install_isa_emu.py" "${1:-.}"
