#!/bin/sh
# Write dessert/google-ota.pub (usb/google-ota.pub) from Google's OTA certificate: the key that signs Googlebook OS update payloads.
# sysupdate.sh google-proof checks Google's OTA payload metadata against it (docs/google-direct-update-study.md, phase 1); it ships in
# our signed set, so the trust chain is: our key -> this file -> Google's signature -> each partition's sha256.
#   tools/google_ota_key.sh [SYSTEM_IMG|OTACERTS_ZIP] [OUT]   default: lapis/parts/system_a.img of the main checkout, usb/google-ota.pub
# Refuses unless otacerts.zip holds exactly one RSA certificate. Needs docker (dessert-erofs) for a system image, python3, openssl.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
MAIN=$(cd "$ROOT" && cd "$(git rev-parse --git-common-dir)/.." && pwd)
SRC=${1:-$MAIN/lapis/parts/system_a.img}
OUT=${2:-$ROOT/usb/google-ota.pub}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
case "$SRC" in
  *.zip) cp "$SRC" "$T/otacerts.zip";;
  *) d=$(cd "$(dirname "$SRC")" && pwd)
     docker run --rm -v "$d:/w:ro" dessert-erofs dump.erofs --path=/system/etc/security/otacerts.zip --cat "/w/$(basename "$SRC")" > "$T/otacerts.zip";;
esac
python3 -I - "$T/otacerts.zip" "$T" <<'PY'
import sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
names = [n for n in z.namelist() if not n.endswith('/')]
if len(names) != 1:
    sys.exit('otacerts.zip holds %d files (expected one certificate): %s' % (len(names), names))
open(sys.argv[2] + '/cert.pem', 'wb').write(z.read(names[0]))
print('certificate: %s' % names[0], file=sys.stderr)
PY
txt=$(openssl x509 -in "$T/cert.pem" -noout -text)
echo "$txt" | grep -q 'Public Key Algorithm: rsaEncryption' || { echo "not an RSA certificate" >&2; exit 1; }
mod=$(openssl x509 -in "$T/cert.pem" -noout -modulus | sed 's/^Modulus=//' | tr a-f A-F)
bits=$(( ${#mod} * 4 ))
e=$(echo "$txt" | sed -n 's/.*Exponent: \([0-9]*\) .*/\1/p' | head -n 1)
case "$bits:$e" in 2048:3|2048:65537|3072:3|3072:65537|4096:3|4096:65537) ;; *) echo "unsupported key: $bits bits, e=$e" >&2; exit 1;; esac
{ echo "gbos86-google-ota-key 1"; echo "rsa $bits $e $mod"; echo "# $(openssl x509 -in "$T/cert.pem" -noout -subject), sha256 $(openssl x509 -in "$T/cert.pem" -noout -fingerprint -sha256 | sed 's/.*=//')"; } > "$OUT"
echo "wrote $OUT ($bits-bit RSA, e=$e)"
