#!/bin/sh
# Build the auth-bound key test app (tests/keytest-app) into usb/apps/dessert86-keytest.apk (OUT_APK= to build elsewhere).
# Same toolchain as updater-app/build.sh (JDK 17+, Android SDK platform 35 + build-tools), signed with the updater app's key:
# DESSERT86_APP_KEYSTORE (default ~/.config/dessert86/updater-app.p12, alias updater, outside every repository; never made
# here) and its password in DESSERT86_APP_KEYSTORE_PASS, else the file next to it (updater-app.pass), else apksigner asks.
# To run it on the laptop: copy the APK to the stick's dessert/apps/ (installed at the next boot by apps_install.sh),
# open "Project Dessert x86 Key test", tap Run, enter the PIN/password when asked. Results: screen + logcat tag dessert-keytest.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
API=${API:-35}
SDK=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Android/Sdk}}
JAR=$SDK/platforms/android-$API/android.jar
BT=$(ls -d "$SDK"/build-tools/* 2>/dev/null | sort -V | tail -n 1)
OUT=$ROOT/build/keytest
[ -f "$JAR" ] && [ -n "$BT" ] || { echo "need the Android SDK (platform android-$API, build-tools)" >&2; exit 1; }
rm -rf "$OUT/classes" "$OUT/dex"; mkdir -p "$OUT/classes" "$OUT/dex"
"$BT/aapt2" link -o "$OUT/base.apk" -I "$JAR" --manifest "$HERE/AndroidManifest.xml" \
  --min-sdk-version 30 --target-sdk-version "$API" --version-code 1 --version-name 1
javac -encoding UTF-8 -source 1.8 -target 1.8 -Xlint:-options -bootclasspath "$JAR" -classpath "$BT/core-lambda-stubs.jar" -d "$OUT/classes" $(find "$HERE/src" -name '*.java')
"$BT/d8" --release --min-api 30 --lib "$JAR" --output "$OUT/dex" $(find "$OUT/classes" -name '*.class')
python3 -I - "$OUT/base.apk" "$OUT/dex/classes.dex" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], 'a', zipfile.ZIP_DEFLATED) as z:
    z.write(sys.argv[2], 'classes.dex')
PY
"$BT/zipalign" -p -f 4 "$OUT/base.apk" "$OUT/aligned.apk"
KS=${DESSERT86_APP_KEYSTORE:-$HOME/.config/dessert86/updater-app.p12}
[ -f "$KS" ] || { echo "no keystore $KS (DESSERT86_APP_KEYSTORE)" >&2; exit 1; }
KSDIR=$(cd "$(dirname "$KS")" && pwd)
if git -C "$KSDIR" rev-parse --show-toplevel >/dev/null 2>&1; then
  echo "refusing: the keystore $KS is inside a git work tree; keep it outside every repository" >&2; exit 1
fi
[ -n "${DESSERT86_APP_KEYSTORE_PASS:-}" ] || [ ! -f "${KS%.p12}.pass" ] || DESSERT86_APP_KEYSTORE_PASS=$(cat "${KS%.p12}.pass")
export DESSERT86_APP_KEYSTORE_PASS
APK=${OUT_APK:-$ROOT/usb/apps/dessert86-keytest.apk}
"$BT/apksigner" sign --ks "$KS"${DESSERT86_APP_KEYSTORE_PASS:+ --ks-pass env:DESSERT86_APP_KEYSTORE_PASS} --ks-key-alias updater \
  --v4-signing-enabled false --out "$APK" "$OUT/aligned.apk"
"$BT/apksigner" verify --print-certs "$APK" | head -n 1
echo "built $APK ($(stat -c %s "$APK") bytes)"
