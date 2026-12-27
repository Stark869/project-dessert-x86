#!/bin/sh
# Build one of Mesa's Vulkan drivers as an Android driver.
#   tools/radv-android/build.sh [OUT_FOLDER]                     RADV, for AMD:   build/radv/vulkan.radv.so
#   VK=intel_hasvk tools/radv-android/build.sh [OUT_FOLDER]      hasvk, for Intel of the 4th and 5th generation (Haswell, Broadwell), which
#                                                                Google's own driver does not know:  build/hasvk/vulkan.hasvk.so
#
# hook.sh puts it in the place of Google's vulkan.intel.so. patch_mesa.py and patch_mesa_hasvk.py change Mesa for Android 17. Nothing from
# Google's image is needed: Mesa brings stand-ins for Android's libraries to link against. KEEP_BUILD=1 goes on with the last build.
# Sources (Mesa 400 MB) and the NDK (740 MB) stay in the docker volume dessert-swsr. Test: tools/vulkan-test/run.py --load-only.
set -eu
TOOLS=$(cd "$(dirname "$0")/.." && pwd)
case ${VK:=amd} in
  amd) NAME=radv LIBRARY=libvulkan_radeon.so;;
  intel_hasvk) NAME=hasvk LIBRARY=libvulkan_intel_hasvk.so;;
  *) echo "VK is amd or intel_hasvk" >&2; exit 2;;
esac
OUT=${1:-$TOOLS/../build/$NAME}
mkdir -p "$OUT"
# LLVM and what follows is for hasvk: a part of Intel's drivers is written in OpenCL and compiled while Mesa is built
docker build -q --platform linux/amd64 -t dessert-radvbuild - > /dev/null <<'IMAGE'
FROM debian:trixie-slim
RUN apt-get update && apt-get install -y --no-install-recommends binutils bison build-essential ca-certificates cmake curl flex git glslang-tools \
      meson ninja-build pkgconf python3 python3-mako python3-packaging python3-ply python3-yaml unzip \
      libclang-19-dev libclang-cpp19-dev libclc-19-dev libdrm-dev libexpat1-dev libllvmspirvlib-19-dev libzstd-dev llvm-19-dev spirv-tools zlib1g-dev \
    && rm -rf /var/lib/apt/lists/*
IMAGE
docker run --rm -i --platform linux/amd64 -e KEEP_BUILD="${KEEP_BUILD:-0}" -e VK="$VK" -e NAME=$NAME -e LIBRARY=$LIBRARY -v dessert-swsr:/w \
  -v "$TOOLS:/tools:ro" -v "$(cd "$OUT" && pwd):/out" dessert-radvbuild bash -eu <<'IN_CONTAINER'
. /tools/android_sources.sh
MESA=b888682cba909c477f405e377cee881ca68e289d       # main; 26.2.5 crashes in radv_BindImageMemory2, it lacks f7a95102
NDK=/w/android-ndk-r30 SDK=34 DRM=/w/drm-android
get_ndk r30
get_git /w/mesa https://gitlab.freedesktop.org/mesa/mesa.git $MESA
get_git /w/drm https://gitlab.freedesktop.org/mesa/drm.git refs/tags/libdrm-2.4.133
cd /w/mesa

# off SWITCH...: -D options that turn something off
off() { for switch; do printf -- '-D%s=disabled ' "$switch"; done; }
no() { for switch; do printf -- '-D%s=false ' "$switch"; done; }
none() { for switch; do printf -- '-D%s= ' "$switch"; done; }
COMMON="--buildtype=release -Dvulkan-drivers=$VK $(off egl gbm gles1 gles2 glx intel-rt libunwind lmsensors valgrind zstd)
  $(no build-tests gallium-rusticl opengl perfetto teflon) $(none gallium-drivers tools video-codecs vulkan-layers)"

CLC=
if [ "$VK" = intel_hasvk ]; then
  # the OpenCL compilers, for this computer; the patches do not matter for them
  if [ "$(cat /w/mesa-host/version 2> /dev/null)" != $MESA ]; then
    rm -rf /w/mesa-host /w/mesa-host-build
    quietly mesa-host-setup meson setup /w/mesa-host-build . --prefix=/w/mesa-host $COMMON -Dplatforms= -Dllvm=enabled -Dshared-llvm=enabled \
      -Dmesa-clc=enabled -Dinstall-mesa-clc=true -Dprecomp-compiler=enabled -Dinstall-precomp-compiler=true
    quietly mesa-host-build ninja -C /w/mesa-host-build install
    echo $MESA > /w/mesa-host/version
  fi
  export PATH=/w/mesa-host/bin:$PATH
  CLC="-Dmesa-clc=system -Dprecomp-compiler=system"
  python3 /tools/radv-android/patch_mesa_hasvk.py
else
  python3 /tools/radv-android/patch_mesa.py $VK
fi

get_android_headers
BIN=$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin
cat > /w/android.ini <<INI
[constants]
bin = '$BIN/'
flags = ['-fno-exceptions', '-fno-unwind-tables', '-fno-asynchronous-unwind-tables']
[binaries]
c = [bin + 'x86_64-linux-android$SDK-clang'] + flags
cpp = [bin + 'x86_64-linux-android$SDK-clang++'] + flags + ['-static-libstdc++']
ar = bin + 'llvm-ar'
strip = bin + 'llvm-strip'
c_ld = 'lld'
cpp_ld = 'lld'
pkg-config = 'pkgconf'
[host_machine]
system = 'android'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'
[properties]
needs_exe_wrapper = true
INI

# libdrm inside of the driver, so there is only one file to ship
rm -rf $DRM $DRM-build
quietly drm-setup meson setup $DRM-build /w/drm --cross-file /w/android.ini --prefix=$DRM --libdir=lib --default-library=static -Damdgpu=enabled \
  $(off cairo-tests etnaviv exynos freedreno intel man-pages nouveau omap radeon tegra valgrind vc4 vmwgfx) $(no install-test-programs tests udev)
quietly drm-build ninja -C $DRM-build install
export PKG_CONFIG_LIBDIR=$DRM/lib/pkgconfig PKG_CONFIG_PATH=$DRM/lib/pkgconfig

BUILD=/w/mesa-build-$NAME
[ "$KEEP_BUILD" = 1 ] || rm -rf $BUILD
[ -d $BUILD ] || quietly mesa-setup meson setup $BUILD . --cross-file /w/android.ini --prefix=/w/mesa-out $COMMON $CLC \
  -Dplatforms=android -Dplatform-sdk-version=$SDK -Dandroid-stub=true -Db_ndebug=true -Dstrip=true -Dcpp_rtti=false -Dshader-cache=enabled \
  "-Dc_args=-I$DRM/include -I$DRM/include/libdrm" "-Dcpp_args=-I$DRM/include -I$DRM/include/libdrm" \
  $(off android-libbacktrace gallium-va glvnd llvm microsoft-clc xlib-lease)
quietly mesa-build ninja -C $BUILD
$BIN/llvm-strip --strip-unneeded -o /out/vulkan.$NAME.so "$(find $BUILD -name $LIBRARY)"
sha256sum /out/vulkan.$NAME.so
$BIN/llvm-readelf -d /out/vulkan.$NAME.so | grep NEEDED
IN_CONTAINER
