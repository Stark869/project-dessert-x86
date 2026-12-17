#!/bin/sh
# Build (or, with --check, verify) usb/display/dessert-user-types.apk from framework-overlay/user-types (Private Space and
# app cloning, see its AndroidManifest.xml) with the Android SDK's aapt2, zipalign and apksigner (ANDROID_SDK, default
# ~/Android/Sdk; build-tools 35.0.0, platform android-36). Signed with a throwaway key (Android only needs a valid v2
# signature on a preinstalled overlay); no key is kept. The APK is committed; rebuild it only when the sources change.
#   tools/build_user_types_overlay.sh [OUT.apk]      build
#   tools/build_user_types_overlay.sh --check [APK]  signature valid, manifest and XML equal to a fresh compile of the sources
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
SDK=${ANDROID_SDK:-$HOME/Android/Sdk}
BT=$SDK/build-tools/35.0.0
JAR=$SDK/platforms/android-36/android.jar
SRC=$ROOT/framework-overlay/user-types
APK=$ROOT/usb/display/dessert-user-types.apk
for t in "$BT/aapt2" "$BT/zipalign" "$BT/apksigner" "$JAR"; do [ -e "$t" ] || { echo "missing $t (Android SDK)" >&2; exit 1; }; done
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
"$BT/aapt2" compile -o "$T/res.zip" --dir "$SRC/res"
"$BT/aapt2" link -o "$T/u.apk" -I "$JAR" --manifest "$SRC/AndroidManifest.xml" --no-auto-version "$T/res.zip"
dump() { "$BT/aapt2" dump xmltree --file AndroidManifest.xml "$1"; "$BT/aapt2" dump xmltree --file res/xml/config_user_types.xml "$1"; "$BT/aapt2" dump resources "$1"; }
if [ "${1:-}" = --check ]; then
  A=${2:-$APK}
  "$BT/apksigner" verify --min-sdk-version 30 "$A" || { echo "USER_TYPES_OVERLAY VERIFY FAILED: signature"; exit 1; }
  dump "$T/u.apk" > "$T/want"; dump "$A" > "$T/got"
  cmp -s "$T/want" "$T/got" || { diff "$T/want" "$T/got" | head; echo "USER_TYPES_OVERLAY VERIFY FAILED: differs from the sources"; exit 1; }
  echo "USER_TYPES_OVERLAY OK $A"; exit 0
fi
"$BT/zipalign" -f -p 4 "$T/u.apk" "$T/a.apk"
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$T/k.pem" -out "$T/c.pem" -days 36500 -subj "/CN=Project Dessert x86 overlay" 2>/dev/null
openssl pkcs8 -topk8 -nocrypt -inform PEM -outform DER -in "$T/k.pem" -out "$T/k.pk8"
OUT=${1:-$APK}
"$BT/apksigner" sign --key "$T/k.pk8" --cert "$T/c.pem" --min-sdk-version 30 --v1-signing-enabled false --v2-signing-enabled true \
  --out "$OUT" "$T/a.apk"
rm -f "$OUT.idsig"
echo "built $OUT ($(wc -c < "$OUT") bytes)"
