#!/bin/sh
# Builds the ARM-only test app: sh build.sh OUTDIR -> OUTDIR/armtest.apk, signed with a key made for this build and thrown away.
set -eu
H=$(cd "$(dirname "$0")" && pwd); O=$(mkdir -p "$1" && cd "$1" && pwd)
SDK=${ANDROID_HOME:-$HOME/Android/Sdk}; BT=$(ls -d "$SDK"/build-tools/* | sort -V | tail -n 1); JAR=$SDK/platforms/android-36/android.jar
NDK=${ANDROID_NDK:-$(ls -d "$SDK"/ndk/* | sort -V | tail -n 1)}
rm -rf "$O/classes" "$O/lib" "$O"/*.apk "$O/key.p12"; mkdir -p "$O/classes" "$O/lib/arm64-v8a"
"$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android31-clang" -Wall -Wextra -Werror -O2 -shared -fPIC \
  -Wl,-z,max-page-size=16384 -o "$O/lib/arm64-v8a/libarmtest.so" "$H/armtest.c"
javac -encoding UTF-8 -source 1.8 -target 1.8 -Xlint:-options -bootclasspath "$JAR" -d "$O/classes" "$H/Main.java"
"$BT/d8" --release --min-api 31 --lib "$JAR" --output "$O" "$O"/classes/org/dessert86/armtest/*.class
"$BT/aapt2" link -o "$O/base.apk" -I "$JAR" --manifest "$H/AndroidManifest.xml"
(cd "$O" && python3 -c 'import zipfile
z = zipfile.ZipFile("base.apk", "a", zipfile.ZIP_DEFLATED)
for f in ("classes.dex", "lib/arm64-v8a/libarmtest.so"): z.write(f)')
"$BT/zipalign" -f 4 "$O/base.apk" "$O/aligned.apk"
keytool -genkeypair -keystore "$O/key.p12" -storetype PKCS12 -storepass armtest -alias t -keyalg RSA -keysize 2048 -validity 30 -dname CN=armtest >/dev/null 2>&1
"$BT/apksigner" sign --ks "$O/key.p12" --ks-pass pass:armtest --v4-signing-enabled false --out "$O/armtest.apk" "$O/aligned.apk"
rm -f "$O/key.p12"
