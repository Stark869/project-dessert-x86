#!/bin/sh
# Builds the GPS service for Project Dessert x86 (x86_64 Android, NDK only, no AOSP tree):
#   usb/modem/dessert_modemd   CapivaOS pc-modemd: finds the WWAN modem, starts its GNSS engine, forwards NMEA on a socket
#   usb/modem/dessert_gnss     CapivaOS android.hardware.gnss-service.pc against AOSP's frozen GNSS AIDL version 6
# Needs the NDK r27d (27.3.13750724: ANDROID_NDK=, else ~/Android/Sdk/ndk/27.3.13750724 or ~/Android/ndk/android-ndk-r27d,
# sdkmanager "ndk;27.3.13750724" fetches it) and the SDK's aidl compiler (AIDL=, else ~/Android/Sdk/build-tools/35.0.0/aidl).
# Also builds modem/out/gnss_test_client (not shipped) for qemu_test.sh.
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(dirname "$HERE")
for n in "${ANDROID_NDK:-}" "$HOME/Android/Sdk/ndk/27.3.13750724" "$HOME/Android/ndk/android-ndk-r27d"; do
  [ -n "$n" ] && [ -x "$n/toolchains/llvm/prebuilt/linux-x86_64/bin/clang" ] && { NDK=$n; break; }
done
[ -n "${NDK:-}" ] || { echo "NDK 27.3.13750724 missing: sdkmanager \"ndk;27.3.13750724\"" >&2; exit 1; }
AIDL=${AIDL:-$HOME/Android/Sdk/build-tools/35.0.0/aidl}
[ -x "$AIDL" ] || { echo "aidl compiler missing ($AIDL)" >&2; exit 1; }
BIN=$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin
API=34
OUT=$HERE/out
rm -rf "$OUT"; mkdir -p "$OUT/gen/src" "$OUT/gen/include" "$OUT/obj/gen" "$OUT/obj/common" "$OUT/obj/daemon" "$OUT/obj/gnss"
cd "$HERE"
# capiva/ stays as CapivaOS wrote it; patches/ adapt a copy.
cp -r capiva "$OUT/src"
for p in patches/*.patch; do patch -s -p1 -d "$OUT/src" < "$p"; done

# AIDL (frozen version 6; Android 17's framework matrix takes 2-7) -> NDK-backend C++.
find aidl -name '*.aidl' > "$OUT/aidl.list"
$AIDL --lang=ndk --structured --stability=vintf --version 6 --hash "$(cat aidl/.hash)" \
  -I aidl -o "$OUT/gen/src" -h "$OUT/gen/include" $(cat "$OUT/aidl.list")

CXX="$BIN/x86_64-linux-android$API-clang++ -std=c++20 -O2 -fPIE -fvisibility=hidden -D__ANDROID_VENDOR__"
INC="-Icompat -I$OUT/src/common -I$OUT/gen/include"
i=0
for f in $(find "$OUT/gen/src" -name '*.cpp'); do
  i=$((i+1)); $CXX -I"$OUT/gen/include" -c "$f" -o "$OUT/obj/gen/$i.o" &
  [ $((i % 16)) = 0 ] && wait
done
wait
for d in common daemon gnss; do
  for f in "$OUT"/src/$d/*.cpp; do
    $CXX -Wall -Wextra -Wno-unused-parameter $INC -I"$OUT/src/$d" -c "$f" -o "$OUT/obj/$d/$(basename "$f" .cpp).o"
  done
done
LD="$BIN/x86_64-linux-android$API-clang++ -pie -static-libstdc++ -Wl,-z,now -Wl,--no-undefined -Wl,--gc-sections"
$LD -o "$OUT/dessert_modemd" "$OUT"/obj/daemon/*.o "$OUT"/obj/common/*.o -llog
$LD -o "$OUT/dessert_gnss" "$OUT"/obj/gnss/*.o "$OUT"/obj/common/*.o "$OUT"/obj/gen/*.o -lbinder_ndk -llog
# Test client for qemu_test.sh: registers a callback, starts GNSS, prints what arrives.
$CXX -Wall -Wextra -Werror $INC -c test_client.cpp -o "$OUT/test_client.o"
$LD -o "$OUT/gnss_test_client" "$OUT/test_client.o" "$OUT"/obj/gen/*.o -lbinder_ndk -llog
# QEMU test helpers (not shipped): the fake daemon and thermal's system-property area helper.
$BIN/x86_64-linux-android$API-clang -O2 -fPIE -pie -Wall -Wextra -Werror fake_modemd.c -o "$OUT/fake_modemd"
$BIN/x86_64-linux-android$API-clang -O2 -fPIE -pie -Wall -Wextra -Werror "$ROOT/thermal/test_props.c" -o "$OUT/gnss_test_props"
$BIN/llvm-strip "$OUT/dessert_modemd" "$OUT/dessert_gnss"
mkdir -p "$ROOT/usb/modem"
cp "$OUT/dessert_modemd" "$OUT/dessert_gnss" "$ROOT/usb/modem/"
ls -la "$ROOT/usb/modem"
echo MODEM_BUILD_DONE
