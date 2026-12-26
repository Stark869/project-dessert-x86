#!/bin/sh
# Build BoringSSL from source, to stand in for the copies in Google's image.
#   tools/boringssl-android/build.sh [OUT_FOLDER]                            libcrypto.so (system, vendor and the APEXes)
#   BORINGSSL_FLAVOR=httpengine tools/boringssl-android/build.sh [OUT_FOLDER]    libcrypto_httpengine.so (Cronet's copy, tethering APEX)
#
# Google compiles its own for the newest processors only; on others our kernel has to emulate the missing instructions, which is slow. This
# one is for every processor since Haswell and picks the fast ways while it runs.
#
# OUT_FOLDER (build/boringssl) gets the library, crypto_test and testdata.tar (BoringSSL's own tests, for test.py here), build-info.txt.
# BORINGSSL_COMMIT chooses another commit of boringssl.googlesource.com. Sources, the NDK (about 740 MB) and Go stay in the docker volume
# dessert-swsr for the next time; tools/radv-android shares it.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=${1:-$HERE/../../build/boringssl}
FLAVOR=${BORINGSSL_FLAVOR:-libcrypto}
# the last commit before CBS_get_u48, which Google's copies in build 16833189 do not have yet; its exports are the same as theirs
COMMIT=${BORINGSSL_COMMIT:-e2da59b2d9e85f20a87d4b9116bc4a3de3525603}
case $FLAVOR in libcrypto|httpengine) ;; *) echo "BORINGSSL_FLAVOR is libcrypto or httpengine" >&2; exit 2;; esac
mkdir -p "$OUT"
docker build -q --platform linux/amd64 -t dessert-sslbuild - > /dev/null <<'IMAGE'
FROM debian:trixie-slim
RUN apt-get update && apt-get install -y --no-install-recommends binutils ca-certificates cmake curl git ninja-build perl python3 unzip && rm -rf /var/lib/apt/lists/*
IMAGE
docker run --rm --platform linux/amd64 -v dessert-swsr:/w -v "$(cd "$OUT" && pwd):/out" -v "$HERE:/here:ro" dessert-sslbuild \
  bash /here/build_in_container.sh "$FLAVOR" "$COMMIT"
