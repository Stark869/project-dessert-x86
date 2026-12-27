#!/bin/sh
# Cross-build the compositor's native dependencies for the laptop (x86_64, Android API 34, NDK clang), static, into
# build/capiva-deps/android-x86_64/{include,lib}: libffi 3.4.6, libwayland-server 1.22.0 (the version of Ubuntu 24.04's wayland-scanner), libxkbcommon 1.7.0.
# Runs inside the dessert-linuxbuild image (linux/docker/Dockerfile) with the NDK mounted read-only at /ndk.
# Needs the source tarballs in build/capiva-deps/dl (sha256 pinned below; nothing is downloaded here).
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
DEPS=${CAPIVA_DEPS:-$(cd "$ROOT/../../.." 2>/dev/null && pwd)/build/capiva-deps}
[ -d "$DEPS" ] || DEPS=$ROOT/build/capiva-deps
NDK=${ANDROID_NDK:-$(ls -d "$HOME"/Android/Sdk/ndk/* 2>/dev/null | sort -V | tail -n 1)}
cd "$DEPS/dl"
sha256sum -c --quiet - <<'SUMS'
b0dea9df23c863a7a50e825440f3ebffabd65df1497108e5d437747843895a4e  libffi-3.4.6.tar.gz
1540af1ea698a471c2d8e9d288332c7e0fd360c8f1d12936ebb7e7cbc2425842  wayland-1.22.0.tar.xz
65782f0a10a4b455af9c6baab7040e2f537520caa2ec2092805cdfd36863b247  libxkbcommon-1.7.0.tar.xz
SUMS
docker run --rm -u "$(id -u):$(id -g)" -v "$NDK:/ndk:ro" -v "$DEPS:/deps" -e HOME=/tmp dessert-linuxbuild sh -eu -c '
  B=/ndk/toolchains/llvm/prebuilt/linux-x86_64/bin; T=x86_64-linux-android34; P=/deps/android-x86_64; W=/tmp/w
  rm -rf "$P" "$W"; mkdir -p "$P" "$W"; cd "$W"
  tar xzf /deps/dl/libffi-3.4.6.tar.gz; tar xJf /deps/dl/wayland-1.22.0.tar.xz; tar xJf /deps/dl/libxkbcommon-1.7.0.tar.xz
  (cd libffi-3.4.6 && CC="$B/clang --target=$T" AR=$B/llvm-ar RANLIB=$B/llvm-ranlib CFLAGS="-O2 -fPIC" \
     ./configure -q --host=x86_64-linux-android --prefix="$P" --disable-shared --enable-static --disable-docs \
     --disable-multi-os-directory && make -s -j8 && make -s install) >/dev/null
  q="\047"
  printf "[binaries]\nc = [${q}%s${q}, ${q}--target=%s${q}]\ncpp = [${q}%s${q}, ${q}--target=%s${q}]\nar = ${q}%s${q}\nstrip = ${q}%s${q}\npkg-config = ${q}pkg-config${q}\n[properties]\npkg_config_libdir = ${q}%s${q}\n[host_machine]\nsystem = ${q}android${q}\ncpu_family = ${q}x86_64${q}\ncpu = ${q}x86_64${q}\nendian = ${q}little${q}\n" \
    "$B/clang" "$T" "$B/clang++" "$T" "$B/llvm-ar" "$B/llvm-strip" "$P/lib/pkgconfig" > cross.txt
  meson setup wl wayland-1.22.0 --cross-file cross.txt --prefix="$P" --libdir=lib --default-library=static \
    -Db_staticpic=true -Dlibraries=true -Dscanner=false -Ddtd_validation=false -Ddocumentation=false -Dtests=false > /tmp/wl-setup.log || { tail -20 /tmp/wl-setup.log; exit 1; }
  ninja -C wl >/dev/null && ninja -C wl install >/dev/null || { ninja -C wl 2>&1 | tail -20; exit 1; }
  meson setup xkb libxkbcommon-1.7.0 --cross-file cross.txt --prefix="$P" --libdir=lib --default-library=static \
    -Db_staticpic=true -Denable-x11=false -Denable-wayland=false -Denable-docs=false -Denable-tools=false \
    -Denable-xkbregistry=false -Denable-bash-completion=false > /tmp/xkb-setup.log || { tail -20 /tmp/xkb-setup.log; exit 1; }
  ninja -C xkb >/dev/null && ninja -C xkb install >/dev/null || { ninja -C xkb 2>&1 | tail -20; exit 1; }
  ls "$P/lib"/*.a
'
