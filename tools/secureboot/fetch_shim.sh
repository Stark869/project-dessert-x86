#!/bin/sh
# Fetches the Microsoft-signed shim and MokManager into usb/secureboot/ (shimx64.efi, mmx64.efi) for the Secure Boot chain
# (docs/secure-boot.md). They come from Fedora's shim-x64 package: shim is BSD-licensed, Fedora's build is signed by
# "Microsoft Corporation UEFI CA 2011", which nearly every PC's firmware trusts, and it trusts keys enrolled by the owner (MOK).
# Pinned: shim-x64-16.1-7 (Fedora 45), 497743 bytes; the two files are checked by hash too. Unpacked with bsdtar in the
# dessert-secureboot image (docker build -t dessert-secureboot tools/secureboot).
set -eu
RPM=shim-x64-16.1-7.x86_64.rpm
URL=https://dl.fedoraproject.org/pub/fedora/linux/releases/45/Everything/x86_64/os/Packages/s/$RPM
RPM_SHA=04b7132d6316bff71427120b6aba85eb4490b2621ccb2f2559bd321ccb25f028
SHIM_SHA=351e131d3c4a636704e9cae7d1296baf8a05beca9922cfebbfa48933c9bf1ad3
MM_SHA=ed4442fa88cccba3a9e6a32d21a8f4c56bf5aab184f1fb9aadde8d3a9d04dc27
ROOT=$(cd "$(dirname "$0")/../.." && pwd); D=$ROOT/usb/secureboot
if [ -f "$D/shimx64.efi" ] && [ -f "$D/mmx64.efi" ] \
   && printf '%s  %s\n%s  %s\n' "$SHIM_SHA" "$D/shimx64.efi" "$MM_SHA" "$D/mmx64.efi" | sha256sum -c --status -; then
  echo "shim 16.1-7 already in $D"; exit 0
fi
T=$(mktemp -d "$ROOT/build/shim.XXXXXX"); trap 'rm -rf "$T"' EXIT
curl -fsSL -o "$T/$RPM" "$URL"
echo "$RPM_SHA  $T/$RPM" | sha256sum -c -
docker run --rm -v "$T":/w dessert-secureboot sh -c "mkdir /w/x && bsdtar -xf /w/$RPM -C /w/x && chown -R $(id -u):$(id -g) /w/x"
S=$T/x/usr/lib/efi/shim/16.1-7/EFI/fedora
printf '%s  %s\n%s  %s\n' "$SHIM_SHA" "$S/shimx64.efi" "$MM_SHA" "$S/mmx64.efi" | sha256sum -c -
mkdir -p "$D"; cp "$S/shimx64.efi" "$S/mmx64.efi" "$D/"; chmod 644 "$D/shimx64.efi" "$D/mmx64.efi"
echo "shim 16.1-7 in $D"
