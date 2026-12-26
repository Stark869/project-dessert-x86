#!/bin/sh
# Project Dessert x86: build the USB image on a Mac (beta, not yet run on a real one). No docker, no administrator password, and nothing is installed: when the Mac has no
# Python 3.8 or newer, this offers to download one that stays in this folder (build/python).
#   sh build-mac.command      menu      sh build-mac.command --standard      sh build-mac.command --looper --data-size 8      ... --help
# Runs tools/build_windows.py, the same builder that build.cmd starts on Windows and build-linux.sh on Linux.
cd "$(dirname "$0")" || exit 1

# https://github.com/astral-sh/python-build-standalone: Python that runs from any folder
URL=https://github.com/astral-sh/python-build-standalone/releases/download/20261215
VERSION=3.13.18
ARM_SHA=d48c41b0e03bb060c3a87e18b00e4b1947671fb0286fa6c9066e1637f40c82c8
INTEL_SHA=f42a1c210e73a27dcbecb5bafc0ef6733b5d9f2606c73fc714ecef3e3428cfc0

# Python from python.org knows no certificates until a script of its own has run; the Mac has them here
[ -n "$SSL_CERT_FILE" ] || [ ! -f /etc/ssl/cert.pem ] || export SSL_CERT_FILE=/etc/ssl/cert.pem

works() { "$1" -c 'import sys; assert sys.version_info >= (3, 8); import ctypes, lzma, ssl, tarfile, urllib.request, zipfile, zlib' 2> /dev/null; }

find_python() {
  for PY in build/python/bin/python3 /opt/homebrew/bin/python3 /usr/local/bin/python3 /Library/Frameworks/Python.framework/Versions/Current/bin/python3; do
    [ ! -x "$PY" ] || ! works "$PY" || return 0
  done
  # Without Apple's developer tools /usr/bin/python3 is only a window that offers to install them (more than 1 GB)
  PY=/usr/bin/python3
  xcode-select -p > /dev/null 2>&1 && works "$PY"
}

download_python() {
  case $(uname -m) in
    arm64) arch=aarch64 sha=$ARM_SHA;;
    *) arch=x86_64 sha=$INTEL_SHA
       # a terminal that runs through Rosetta says x86_64 on an Apple processor
       [ "$(sysctl -n hw.optional.arm64 2> /dev/null)" != 1 ] || arch=aarch64 sha=$ARM_SHA;;
  esac
  file=cpython-$VERSION+${URL##*/}-$arch-apple-darwin-install_only_stripped.tar.gz
  mkdir -p build/dl
  curl -fL --retry 5 --progress-bar -o build/dl/python.tar.gz "$URL/$file" || { echo ' The download did not work. Check the internet connection and try again.'; return 1; }
  if [ "$(shasum -a 256 build/dl/python.tar.gz | cut -d' ' -f1)" != "$sha" ]; then
    rm -f build/dl/python.tar.gz
    echo ' The downloaded file is not the one it should be, so it was deleted and not used.'
    return 1
  fi
  rm -rf build/python
  tar -xzf build/dl/python.tar.gz -C build && rm -f build/dl/python.tar.gz
}

if ! find_python; then
  printf '\n Project Dessert x86 needs Python to build the USB image, and this Mac does not have it yet.\n'
  printf '\n I can download Python %s from GitHub (23 MB, python-build-standalone). It stays in this folder; nothing is installed.\n' "$VERSION"
  printf '\n Download it now? [y/N] '
  read -r answer || answer=
  case $answer in [yY]|[yY][eE][sS]) download_python;; esac
  if ! find_python; then
    printf '\n Install Python 3 from https://www.python.org/downloads/ and run this again.\n'
    exit 1
  fi
  printf '\n Python is ready. Starting the Project Dessert x86 build...\n\n'
fi

echo 'Building on a Mac is new (beta). Problems: https://github.com/Stark869/project-dessert-x86/issues'
# caffeinate: a Mac that falls asleep would stop the long download
if command -v caffeinate > /dev/null; then exec caffeinate -i "$PY" tools/build_windows.py "$@"; fi
exec "$PY" tools/build_windows.py "$@"
