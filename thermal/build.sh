#!/bin/sh
# Build the temperature service, usb/dessert_thermal_hal, and the programs of its test (thermal/qemu_test.py).
# Needs the Android SDK's build-tools 35.0.0 (the aidl compiler) and NDK 27.3, in $ANDROID_HOME or ~/Android/Sdk:
#   sdkmanager "ndk;27.3.13750724" "build-tools;35.0.0"
set -eu
cd "$(dirname "$0")"
SDK=${ANDROID_HOME:-$HOME/Android/Sdk}
BIN=$SDK/ndk/27.3.13750724/toolchains/llvm/prebuilt/linux-x86_64/bin
AIDL=$SDK/build-tools/35.0.0/aidl
for tool in "$BIN/clang" "$AIDL"; do [ -x "$tool" ] || { echo "missing: $tool" >&2; exit 1; }; done
rm -rf out; mkdir -p out/obj

# the interface in C++; version and hash are those of the frozen AIDL files, and Android asks for them
"$AIDL" --lang=ndk --structured --stability=vintf --version 3 --hash "$(cat aidl/frozen-v3.hash)" -I aidl -o out/gen -h out/gen \
  aidl/android/hardware/thermal/*.aidl

cxx() { "$BIN/x86_64-linux-android34-clang++" -std=c++20 -O2 -fPIE -fvisibility=hidden -fno-rtti -Iout/gen "$@"; }
for f in out/gen/android/hardware/thermal/*.cpp; do cxx -c "$f" -o "out/obj/$(basename "$f" .cpp).o" & done; wait
"$BIN/llvm-ar" rcs out/libaidl.a out/obj/*.o
cxx -pie -static-libstdc++ -Wall -Wextra -Werror -Wl,-z,now -Wl,--no-undefined -s thermal_hal.cpp sensors.cpp out/libaidl.a -lbinder_ndk -llog \
  -o ../usb/dessert_thermal_hal
cxx -pie -static-libstdc++ -Wall -Wextra -Werror test_client.cpp out/libaidl.a -lbinder_ndk -o out/thermal_test_client
"$BIN/x86_64-linux-android34-clang" -O2 -fPIE -pie -Wall -Wextra -Werror test_props.c -o out/thermal_test_props
"$BIN/llvm-readelf" -d ../usb/dessert_thermal_hal | grep -E 'NEEDED|FLAGS'
ls -l ../usb/dessert_thermal_hal
