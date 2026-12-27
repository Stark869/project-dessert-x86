#!/bin/sh
# Build the programs for Microsoft Surface laptops, and tinymix, as static programs that also run in Android.
#   tools/build_surface_tools.sh [iptsd] [tinymix] [webcam]       (all three without a name)
#
#   iptsd     usb/surface/iptsd and iptsd-check-device: touch. Committed, so commit them again after a change here.
#   tinymix   usb/audio/tinymix: reads and sets the sound card's controls, for audio/mixdiag.sh. Not committed.
#   webcam    usb/surface/surface-webcam: the Laptop 7's camera, from kernel/surface_webcam. Not committed.
#
# Needs docker; loads Debian packages and the sources below from github.com (a few hundred MB).
set -eu
cd "$(dirname "$0")/.."
[ $# -gt 0 ] || set -- iptsd tinymix webcam
for what; do case $what in iptsd|tinymix|webcam) ;; *) echo "usage: $0 [iptsd] [tinymix] [webcam]" >&2; exit 2;; esac; done
docker run --rm -i --platform linux/amd64 -v "$PWD:/repo" -e OWNER="$(id -u):$(id -g)" debian:trixie sh -eus -- "$@" <<'IN_CONTAINER'
# source URL COMMIT: into the current folder
source() { git init -q; git fetch -q --depth 1 "$1" "$2"; git -c advice.detachedHead=false checkout -q FETCH_HEAD; }
# deliver PROGRAM FOLDER
deliver() {
  strip "$1"
  if readelf -l "$1" | grep -q INTERP; then echo "$1 is not static" >&2; exit 1; fi
  install -D -m 755 "$1" "/repo/$2/${1##*/}"; chown "$OWNER" "/repo/$2/${1##*/}"
  ls -l "/repo/$2/${1##*/}"
}

packages="gcc libc6-dev binutils git ca-certificates"
case " $* " in *" iptsd "*) packages="$packages g++ make cmake meson ninja-build pkg-config libeigen3-dev libcli11-dev libmsgsl-dev";; esac
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq --no-install-recommends $packages > /dev/null

for what; do
  mkdir "/tmp/$what"; cd "/tmp/$what"
  case $what in
  iptsd)
    # the libraries it prints with, static; Debian has them only as shared ones
    library() { # library NAME URL COMMIT CMAKE-OPTION...
      mkdir "$1"; cd "$1"; source "$2" "$3"; shift 3
      cmake -B out -DCMAKE_BUILD_TYPE=Release -DCMAKE_POSITION_INDEPENDENT_CODE=ON -DCMAKE_PREFIX_PATH=/tmp/static -DCMAKE_INSTALL_PREFIX=/tmp/static "$@" > /dev/null
      cmake --build out -j "$(nproc)" > /dev/null; cmake --install out > /dev/null
      cd ..
    }
    library fmt https://github.com/fmtlib/fmt refs/tags/10.2.1 -DFMT_TEST=OFF -DFMT_DOC=OFF
    library spdlog https://github.com/gabime/spdlog refs/tags/v1.14.1 -DSPDLOG_FMT_EXTERNAL=ON -DSPDLOG_BUILD_EXAMPLE=OFF -DSPDLOG_BUILD_TESTS=OFF
    # a fork of linux-surface/iptsd that knows the Surface Laptop 7
    mkdir iptsd; cd iptsd
    source https://github.com/alex-lentz/iptsd 3663e96e758145801c3cb1ce7c72f362d0d4a5f5
    git apply /repo/tools/iptsd/*.patch
    PKG_CONFIG_PATH=/tmp/static/lib/pkgconfig meson setup out --optimization 2 -Ddebug=false -Dwerror=false -Db_lto=false \
      -Ddebug_tools= -Dservice_manager= -Dsample_config=false -Dcpp_link_args=-static
    ninja -C out src/iptsd src/iptsd-check-device
    deliver out/src/iptsd usb/surface; deliver out/src/iptsd-check-device usb/surface;;
  tinymix)
    source https://github.com/tinyalsa/tinyalsa bbdba1e208f402c5b7d5cb3d42307a3db9f6bb1c
    gcc -O2 -static -Iinclude utils/tinymix.c src/*.c -o tinymix
    deliver tinymix usb/audio;;
  webcam)
    gcc -O3 -static -Wall -Wextra /repo/kernel/surface_webcam/surface-webcam.c -o surface-webcam -lm
    deliver surface-webcam usb/surface;;
  esac
done
echo BUILD_SURFACE_TOOLS_DONE
IN_CONTAINER
