#!/bin/sh
# Build both cast apps: PC Cast (the laptop's, pc-cast/laptop -> usb/pc-cast.apk, part of the system) and Dessert Cast (the phone's,
# pc-cast/phone -> build/pc-cast/dessert-cast.apk, to install on a phone). Shared code: common/ (no Android in it) and ui/.
# No Gradle and no libraries: javac, aapt2, d8, zipalign, apksigner, as in updater-app/build.sh.
#   sh pc-cast/build.sh                        both, signed with the Dessert cast key
#   sh pc-cast/build.sh --test-key [laptop|phone]   signed with a throwaway key in build/, into build/pc-cast/ (usb/ stays as it is)
#
# Needs a JDK 17+ and the Android SDK (ANDROID_HOME, default ~/Android/Sdk) with platforms/android-$API and build-tools.
# Signing key: DESSERT_APP_KEYSTORE (default ~/.config/dessert86/pc-cast-app.p12), password in the same name with .pass or in
# DESSERT_APP_KEYSTORE_PASS. The key must never be inside a git work tree (this script refuses).
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/.." && pwd)
API=${API:-35}
MIN_SDK=30
VERSION_CODE=${VERSION_CODE:-2}
VERSION_NAME=${VERSION_NAME:-2.0}
TESTKEY=0; [ "${1:-}" = --test-key ] && { TESTKEY=1; shift; }
WHICH=${1:-laptop phone}

missing=
[ -n "${JAVA_HOME:-}" ] && PATH=$JAVA_HOME/bin:$PATH
for t in javac keytool java; do command -v "$t" >/dev/null 2>&1 || missing="$missing $t"; done
SDK=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Android/Sdk}}
JAR=$SDK/platforms/android-$API/android.jar
[ -f "$JAR" ] || missing="$missing $JAR"
BT=$(ls -d "$SDK"/build-tools/* 2>/dev/null | sort -V | tail -n 1)
for t in aapt2 d8 zipalign apksigner; do [ -n "$BT" ] && [ -x "$BT/$t" ] || missing="$missing build-tools/$t"; done
[ -z "$missing" ] || { echo "missing:$missing" >&2; exit 1; }

mkdir -p "$ROOT/build/pc-cast"
if [ $TESTKEY = 1 ]; then
  KS=$ROOT/build/pc-cast-testkey.p12; CASTPASS=pccast-test
  [ -f "$KS" ] || keytool -genkeypair -keystore "$KS" -storetype PKCS12 -storepass "$CASTPASS" -alias pccast -keyalg RSA -keysize 3072 \
    -validity 10000 -dname "CN=PC Cast test key" >/dev/null
else
  KS=${DESSERT_APP_KEYSTORE:-$HOME/.config/dessert86/pc-cast-app.p12}
  [ -f "$KS" ] || { echo "the signing key $KS is missing (apps signed with another key cannot update the installed ones); --test-key to try it" >&2; exit 1; }
  if git -C "$(dirname "$KS")" rev-parse --show-toplevel >/dev/null 2>&1; then
    echo "refusing: the key $KS is inside a git work tree; keep it outside every repository" >&2; exit 1
  fi
  CASTPASS=${DESSERT_APP_KEYSTORE_PASS:-$(cat "${KS%.p12}.pass")}
fi
export CASTPASS

build() {
  app=$1; APK=$2; OUT=$ROOT/build/pc-cast/$app
  echo "== $app"
  rm -rf "$OUT"; mkdir -p "$OUT/classes" "$OUT/dex" "$OUT/gen"
  "$BT/aapt2" compile --dir "$HERE/ui/res" -o "$OUT/ui.zip"
  "$BT/aapt2" compile --dir "$HERE/$app/res" -o "$OUT/res.zip"
  "$BT/aapt2" link -o "$OUT/base.apk" -I "$JAR" "$OUT/ui.zip" "$OUT/res.zip" --manifest "$HERE/$app/AndroidManifest.xml" --java "$OUT/gen" \
    --min-sdk-version $MIN_SDK --target-sdk-version "$API" --version-code "$VERSION_CODE" --version-name "$VERSION_NAME"
  # shellcheck disable=SC2046
  javac -encoding UTF-8 -source 1.8 -target 1.8 -Xlint:-options -bootclasspath "$JAR" -classpath "$BT/core-lambda-stubs.jar" \
    -d "$OUT/classes" $(find "$HERE/$app/src" "$HERE/common/src" "$HERE/ui/src" "$OUT/gen" -name '*.java')
  # shellcheck disable=SC2046
  "$BT/d8" --release --min-api $MIN_SDK --lib "$JAR" --output "$OUT/dex" $(find "$OUT/classes" -name '*.class')
  python3 -I - "$OUT/base.apk" "$OUT/dex/classes.dex" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], 'a', zipfile.ZIP_DEFLATED) as z:
    z.write(sys.argv[2], 'classes.dex')
PY
  "$BT/zipalign" -p -f 4 "$OUT/base.apk" "$OUT/aligned.apk"
  "$BT/apksigner" sign --ks "$KS" --ks-pass env:CASTPASS --ks-key-alias pccast --v4-signing-enabled false --out "$APK" "$OUT/aligned.apk"
  "$BT/apksigner" verify "$APK"
  echo "built $APK ($(stat -c %s "$APK") bytes)"
}

for app in $WHICH; do
  case "$app" in
    laptop) if [ $TESTKEY = 1 ]; then build laptop "$ROOT/build/pc-cast/pc-cast.apk"; else build laptop "$ROOT/usb/pc-cast.apk"; fi;;
    phone) build phone "$ROOT/build/pc-cast/dessert-cast.apk";;
    *) echo "unknown app: $app (laptop or phone)" >&2; exit 1;;
  esac
done
