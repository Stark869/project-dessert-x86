#!/bin/sh
# Build appcast-xposed/ into an installable LSPosed module APK (installed on a phone, not on the laptop). No Gradle, no
# libraries: javac, d8, aapt2, zipalign, apksigner.
#
#   appcast-xposed/build.sh               release build, signed with the key in $DESSERT86_APPCAST_KEYSTORE
#   appcast-xposed/build.sh --test-key    signed with a throwaway key made in build/ (fine for trying it; a later release
#                                         build cannot update it without uninstalling first)
#
# Needs a JDK 17+ (JAVA_HOME or javac/keytool in PATH) and the Android SDK (ANDROID_HOME, default ~/Android/Sdk) with
# platforms/android-$API/android.jar and build-tools/<version>/{aapt2,d8,zipalign,apksigner}. Nothing is downloaded.
#
# The Xposed API (de.robv.android.xposed.*) is provided at runtime by LSPosed; appcast-xposed/xposed-api/ holds
# compile-only stubs that are kept OUT of the dex (only build/appcast-xposed/classes is dexed).
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/.." && pwd)
API=${API:-35}; MIN_SDK=30
VERSION_CODE=${VERSION_CODE:-1}; VERSION_NAME=${VERSION_NAME:-1.0}
OUT=$ROOT/build/appcast-xposed
APK=${APK_OUT:-$OUT/appcast-dessert.apk}
TESTKEY=0; [ "${1:-}" = --test-key ] && TESTKEY=1

missing=
need() { command -v "$1" >/dev/null 2>&1 || missing="$missing $1"; }
[ -n "${JAVA_HOME:-}" ] && PATH=$JAVA_HOME/bin:$PATH
need javac; need keytool; need java
SDK=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Android/Sdk}}
JAR=$SDK/platforms/android-$API/android.jar
[ -f "$JAR" ] || missing="$missing $JAR"
BT=$(ls -d "$SDK"/build-tools/* 2>/dev/null | sort -V | tail -n 1)
for t in aapt2 d8 zipalign apksigner; do [ -n "$BT" ] && [ -x "$BT/$t" ] || missing="$missing build-tools/$t"; done
if [ -n "$missing" ]; then
  echo "missing:$missing" >&2
  echo "Install a JDK 17+ and the Android SDK (platform android-$API, build-tools) first." >&2
  exit 1
fi

rm -rf "$OUT"; mkdir -p "$OUT/stubs" "$OUT/classes" "$OUT/dex"
echo "== javac (Xposed API stubs, compile-only)"
# shellcheck disable=SC2046
javac -nowarn -d "$OUT/stubs" $(find "$HERE/xposed-api" -name '*.java')
echo "== javac (module)"
# shellcheck disable=SC2046
javac -encoding UTF-8 -source 1.8 -target 1.8 -Xlint:-options -bootclasspath "$JAR" -classpath "$OUT/stubs" \
  -d "$OUT/classes" $(find "$HERE/src" -name '*.java')
echo "== aapt2 compile"
"$BT/aapt2" compile --dir "$HERE/res" -o "$OUT/res.zip"
echo "== aapt2 link"
"$BT/aapt2" link -o "$OUT/base.apk" -I "$JAR" "$OUT/res.zip" -A "$HERE/assets" --manifest "$HERE/AndroidManifest.xml" \
  --min-sdk-version $MIN_SDK --target-sdk-version $API --version-code "$VERSION_CODE" --version-name "$VERSION_NAME"
echo "== d8 (module classes only; the Xposed stubs stay out of the dex)"
# shellcheck disable=SC2046
"$BT/d8" --release --min-api $MIN_SDK --lib "$JAR" --output "$OUT/dex" $(find "$OUT/classes" -name '*.class')
python3 -I - "$OUT/base.apk" "$OUT/dex/classes.dex" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], 'a', zipfile.ZIP_DEFLATED) as z:
    z.write(sys.argv[2], 'classes.dex')
PY
"$BT/zipalign" -p -f 4 "$OUT/base.apk" "$OUT/aligned.apk"

if [ $TESTKEY = 1 ]; then
  KS=$ROOT/build/appcast-xposed-testkey.p12; PASS=dessert86-test
  [ -f "$KS" ] || keytool -genkeypair -keystore "$KS" -storetype PKCS12 -storepass "$PASS" -alias appcast -keyalg RSA \
    -keysize 3072 -validity 10000 -dname "CN=Dessert App Cast test key" >/dev/null
  SIGN="--ks $KS --ks-pass pass:$PASS"
else
  KS=${DESSERT86_APPCAST_KEYSTORE:-$HOME/.config/dessert86/appcast-xposed.p12}
  KSDIR=$(mkdir -p "$(dirname "$KS")" && cd "$(dirname "$KS")" && pwd)
  if git -C "$KSDIR" rev-parse --show-toplevel >/dev/null 2>&1; then
    echo "refusing: the keystore $KS is inside a git work tree; keep it outside every repository" >&2; exit 1
  fi
  [ -n "${DESSERT86_APPCAST_KEYSTORE_PASS:-}" ] || [ ! -f "${KS%.p12}.pass" ] || DESSERT86_APPCAST_KEYSTORE_PASS=$(cat "${KS%.p12}.pass")
  export DESSERT86_APPCAST_KEYSTORE_PASS
  if [ ! -f "$KS" ]; then
    echo "== making the release signing key $KS (back it up somewhere safe)"
    keytool -genkeypair -keystore "$KS" -storetype PKCS12 ${DESSERT86_APPCAST_KEYSTORE_PASS:+-storepass "$DESSERT86_APPCAST_KEYSTORE_PASS"} \
      -alias appcast -keyalg RSA -keysize 3072 -validity 10000 -dname "CN=Dessert App Cast"
    chmod 600 "$KS"
  fi
  SIGN="--ks $KS${DESSERT86_APPCAST_KEYSTORE_PASS:+ --ks-pass env:DESSERT86_APPCAST_KEYSTORE_PASS}"
fi
echo "== apksigner"
# shellcheck disable=SC2086
"$BT/apksigner" sign $SIGN --ks-key-alias appcast --v4-signing-enabled false --out "$APK" "$OUT/aligned.apk"
"$BT/apksigner" verify --print-certs "$APK" | head -n 1
echo "built $APK ($(stat -c %s "$APK") bytes). Install it on the phone and enable it in LSPosed (scope: System Framework), then reboot."
