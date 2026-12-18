#!/bin/sh
# Signs a Project Dessert x86 kernel (BOOTX64.EFI, built with its .sbat section: kernel/sbat.csv, CONFIG_EFI_SBAT_FILE) with the
# project's Machine Owner Key, so shim starts it with Secure Boot on once the MOK (usb/secureboot/DESSERT_MOK.cer) is enrolled.
# A signed kernel boots exactly as before with Secure Boot off. Also signs rEFInd (usb/refind/refind_x64.efi, tools/fetch_refind.sh),
# which has its own .sbat section. docs/secure-boot.md
#
#   sh tools/secureboot/sign_kernel.sh KERNEL            sign in place (an existing signature is replaced)
#   sh tools/secureboot/sign_kernel.sh --check KERNEL    exit 0 if KERNEL has .sbat and a valid Dessert MOK signature
#
# Key: $DESSERT_MOK_DIR (default ~/.config/dessert86/secureboot) holds MOK.key + MOK.crt; never in the repository. Without the key
# the kernel is left unsigned (exit 3) so builds by other people still work; such a kernel needs their own MOK (docs/secure-boot.md).
set -eu
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
K=${DESSERT_MOK_DIR:-$HOME/.config/dessert86/secureboot}
CHECK=0; [ "${1:-}" = --check ] && { CHECK=1; shift; }
F=${1:?usage: sign_kernel.sh [--check] KERNEL}
[ -f "$F" ] || { echo "sign_kernel: no $F" >&2; exit 1; }
D=$(cd "$(dirname "$F")" && pwd); B=$(basename "$F")
CERT=$ROOT/usb/secureboot/DESSERT_MOK.cer
sb() { docker run --rm -i -u "$(id -u):$(id -g)" -v "$D":/k -v "$ROOT/usb/secureboot":/c:ro ${KEYMOUNT:-} dessert-secureboot sh -c "$1"; }
objdump -h "$F" 2>/dev/null | grep -q ' \.sbat ' || { echo "sign_kernel: $F has no .sbat section (shim 16 refuses it): build it with CONFIG_EFI_SBAT_FILE" >&2; exit 2; }
if [ $CHECK = 1 ]; then
  sb "openssl x509 -inform DER -in /c/DESSERT_MOK.cer -out /tmp/mok.crt && sbverify --cert /tmp/mok.crt /k/$B" >/dev/null 2>&1 \
    && { echo "sign_kernel: $F: .sbat present, signed with the Dessert MOK"; exit 0; } \
    || { echo "sign_kernel: $F is not signed with the Dessert MOK" >&2; exit 1; }
fi
if [ ! -f "$K/MOK.key" ] || [ ! -f "$K/MOK.crt" ]; then
  echo "sign_kernel: no Dessert MOK in $K: $F left unsigned (it boots with Secure Boot off; see docs/secure-boot.md)" >&2; exit 3
fi
# The repository's certificate must be the key's: a kernel signed by another key would not boot on laptops that enrolled DESSERT_MOK.cer.
[ "$(openssl x509 -in "$K/MOK.crt" -outform DER | sha256sum)" = "$(sha256sum < "$CERT")" ] \
  || { echo "sign_kernel: $K/MOK.crt is not usb/secureboot/DESSERT_MOK.cer" >&2; exit 1; }
KEYMOUNT="-v $K:/key:ro"
sb "set -e
    sbattach --remove /k/$B >/dev/null 2>&1 || true
    sbsign --key /key/MOK.key --cert /key/MOK.crt --output /k/.$B.signed /k/$B
    sbverify --cert /key/MOK.crt /k/.$B.signed >/dev/null
    mv -f /k/.$B.signed /k/$B"
echo "sign_kernel: $F signed with the Dessert MOK ($(sha256sum < "$F" | cut -c1-16)...)"
