#!/bin/bash
# The part of build.sh that runs in the container. /w: the volume with the sources, /out: the results, /here: this folder.
set -euo pipefail
FLAVOR=$1 COMMIT=$2
NDK=/w/android-ndk-r30
UPSTREAM=/w/boringssl-upstream
TREE=/w/boringssl-$COMMIT/src
BUILD=/w/boringssl-build-$COMMIT-$FLAVOR
STRIP=$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strip
fetch() { curl -fsSL --retry 5 -o "$1" "$2"; }

if [ ! -d $NDK ]; then
  fetch /w/ndk.zip https://dl.google.com/android/repository/android-ndk-r30-linux.zip
  echo "5107f898313790e449e87eee2183d9a20602dee9  /w/ndk.zip" | sha1sum -c -
  unzip -q /w/ndk.zip -d /w; rm /w/ndk.zip
fi
if [ ! -d "$TREE" ]; then
  [ -d $UPSTREAM ] || git clone -q https://boringssl.googlesource.com/boringssl $UPSTREAM
  git -C $UPSTREAM cat-file -e "$COMMIT^{commit}" 2> /dev/null || git -C $UPSTREAM fetch -q
  mkdir -p "${TREE%/src}"
  git -C $UPSTREAM worktree prune
  git -C $UPSTREAM worktree add -q --detach "$TREE" "$COMMIT"
fi
# Android's build has this library elsewhere
[ -d "$TREE/third_party/googletest" ] || git clone -q --depth 1 -b v1.17.0 https://github.com/google/googletest "$TREE/third_party/googletest"
# BoringSSL's build runs Go programs, one of them outside of its folder: hence the workspace
GO=$(sed -n 's/^go //p' "$TREE/go.mod"); case $GO in *.*.*) ;; *) GO=$GO.0;; esac
if [ ! -x "/w/go$GO/bin/go" ]; then
  mkdir -p "/w/go$GO"; fetch /w/go.tgz "https://go.dev/dl/go$GO.linux-amd64.tar.gz"
  tar -xzf /w/go.tgz -C "/w/go$GO" --strip-components=1; rm /w/go.tgz
fi
export PATH=/w/go$GO/bin:$PATH GOPATH=/w/go GOCACHE=/w/go-cache GOTOOLCHAIN=local GOWORK=/w/go.work
printf 'go %s\nuse %s\n' "$GO" "$TREE" > $GOWORK

# Haswell, and the AES instructions every one of them has
FLAGS="-march=x86-64-v3 -maes -mpclmul"
LINK="-Wl,-Bsymbolic -Wl,--build-id=sha1"
# Two exported functions take a std::atomic. The NDK's C++ library calls it std::__ndk1::atomic, Android's std::__1::atomic and Chromium's
# std::__Cr::atomic, and so are the functions' names. other_name NAMESPACE: export them under the name Google's programs look for.
other_name() {
  for function in 19CRYPTO_refcount_inc 33CRYPTO_refcount_dec_and_test_zero; do
    LINK="$LINK -Wl,--defsym=_ZN4bssl${function}EPNSt$1""6atomicIjEE=_ZN4bssl${function}EPNSt6__ndk16atomicIjEE"
  done
}
# configure FOLDER LINKER-OPTIONS
configure() {
  rm -rf "$1"
  cmake -S "$TREE" -B "$1" -G Ninja -DCMAKE_TOOLCHAIN_FILE=$NDK/build/cmake/android.toolchain.cmake -DANDROID_ABI=x86_64 \
    -DANDROID_PLATFORM=android-29 -DANDROID_STL=c++_static -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=1 -DFIPS="$FIPS" \
    -DGO_EXECUTABLE="/w/go$GO/bin/go" -DCMAKE_C_FLAGS="$FLAGS" -DCMAKE_CXX_FLAGS="$FLAGS" -DCMAKE_SHARED_LINKER_FLAGS="$2" > /dev/null
}

if [ "$FLAVOR" = libcrypto ]; then
  # as in Android's own Android.bp. FIPS, with the checksum over the code: Android restarts the computer if boringssl_self_test fails
  LIBRARY=libcrypto.so FIPS=1 TESTS=$BUILD
  FLAGS="$FLAGS -DOPENSSL_SMALL -DBORINGSSL_ANDROID_SYSTEM"
  other_name 3__1
  configure "$BUILD" "$LINK"
else
  # as Chromium builds it: no FIPS, not made small, and only the names in httpengine_exports.txt, with a version
  LIBRARY=libcrypto_httpengine.so FIPS=0 TESTS=$BUILD-test
  configure "$TESTS" "$LINK "               # the tests need names that Chromium's does not have: a second library, with all of them
  other_name 4__Cr
  { echo 'INTERSECTED_SYMBOLS { global:'; sed '/^#/d; s/$/;/' /here/httpengine_exports.txt; echo 'local: *; };'; } > /w/httpengine.map
  configure "$BUILD" "$LINK -Wl,--version-script=/w/httpengine.map"
  sed -i "s/^  SONAME = libcrypto\.so$/  SONAME = $LIBRARY/" "$BUILD/build.ninja"         # CMake's own -soname would win over one in the flags
  grep -q "^  SONAME = $LIBRARY" "$BUILD/build.ninja" || { echo "cannot set the library's name in build.ninja" >&2; exit 1; }
  ninja -C "$BUILD" crypto > /dev/null
fi
ninja -C "$TESTS" crypto crypto_test > /dev/null
$STRIP --strip-debug -o "/out/$LIBRARY" "$BUILD/libcrypto.so"          # the FIPS checksum does not cover what is removed here
[ "$TESTS" = "$BUILD" ] || $STRIP --strip-debug -o /out/libcrypto-test.so "$TESTS/libcrypto.so"
cp "$(find "$TESTS" -name crypto_test -type f | head -1)" /out/crypto_test
(cd "$TREE" && find crypto pki third_party/wycheproof_testvectors -type f -regextype egrep ! -regex '.*\.([chS]|cc|go|inc)' -print0 |
  tar -cf /out/testdata.tar --null -T -)
cat > /out/build-info.txt <<INFO
source upstream $COMMIT
ndk $(sed -n 's/^Pkg.Revision = //p' $NDK/source.properties)
flags $FLAGS
flavor $FLAVOR
sha256 $(sha256sum "/out/$LIBRARY" | cut -d' ' -f1)
INFO
cat /out/build-info.txt
readelf -d "/out/$LIBRARY" | grep -E 'NEEDED|SONAME'
