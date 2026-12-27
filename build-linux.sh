#!/bin/sh
# Project Dessert x86: build the USB image on Linux (beta). Python 3.8 or newer is all it needs, no docker and no administrator rights;
# when Python is missing, this offers to install it from your Linux system's own package sources.
#   ./build-linux.sh      menu      ./build-linux.sh --standard      ./build-linux.sh --looper --data-size 8      ./build-linux.sh --help
# Runs tools/build_windows.py, the same builder that build.cmd starts on Windows.
cd "$(dirname "$0")" || exit 1

# Started from a file manager there is no window for the questions: open a terminal, and keep it open at the end.
if [ $# = 0 ] && [ ! -t 0 ] && [ ! -t 1 ] && [ -z "$DESSERT_IN_TERMINAL" ] && [ -n "$DISPLAY$WAYLAND_DISPLAY" ]; then
  export DESSERT_IN_TERMINAL=1
  for t in xdg-terminal-exec 'ptyxis --' 'kgx --' 'gnome-terminal --' 'konsole -e' 'xfce4-terminal -x' 'x-terminal-emulator -e' 'xterm -e'; do
    # shellcheck disable=SC2086 # the terminal's name and its option
    if command -v "${t%% *}" > /dev/null; then exec $t sh ./build-linux.sh; fi
  done
fi

finish() {   # EXIT-CODE
  if [ -n "$DESSERT_IN_TERMINAL" ]; then printf '\nPress Enter to close this window. '; read -r _; fi
  exit "$1"
}

# PY: a Python that is new enough and complete. Some systems leave parts of it out, or the list of certificates that downloads need.
find_python() {
  for PY in python3 python3.14 python3.13 python3.12 python3.11 python3.10 python3.9 python; do
    "$PY" - 2> /dev/null <<'P' && return 0
import sys
assert sys.version_info >= (3, 8)
import ctypes, lzma, os, ssl, tarfile, urllib.request, zipfile, zlib
p = ssl.get_default_verify_paths()
assert p.cafile or os.listdir(p.capath)
P
  done
  return 1
}

# INSTALL: the command that installs Python here. NEWER: the package for systems whose "python3" is too old.
installer() {
  NEWER=
  if command -v apt-get > /dev/null; then INSTALL='apt-get install -y python3 ca-certificates'
  elif command -v dnf > /dev/null; then INSTALL='dnf install -y python3 ca-certificates' NEWER=python3.11
  elif command -v zypper > /dev/null; then INSTALL='zypper --non-interactive install python3 ca-certificates-mozilla' NEWER=python311
  elif command -v pacman > /dev/null; then INSTALL='pacman -S --needed --noconfirm python ca-certificates'
  elif command -v apk > /dev/null; then INSTALL='apk add python3 ca-certificates'
  elif command -v xbps-install > /dev/null; then INSTALL='xbps-install -y python3 ca-certificates'
  else return 1; fi
  if [ "$(id -u)" = 0 ]; then ROOT=
  elif command -v sudo > /dev/null; then ROOT=sudo
  elif command -v doas > /dev/null; then ROOT=doas
  else return 1; fi
}

if ! find_python; then
  printf '\n Project Dessert x86 needs Python 3.8 or newer to build the USB image, and this computer does not have it yet.\n'
  if installer; then
    printf '\n I can install it for you with this command:\n   %s\n\n Install Python now? [y/N] ' "$ROOT $INSTALL"
    read -r answer || answer=
    case $answer in
      [yY]|[yY][eE][sS])
        case $INSTALL in apt-get*) $ROOT apt-get update;; esac   # without its list of packages apt finds nothing
        $ROOT $INSTALL
        if ! find_python && [ -n "$NEWER" ]; then $ROOT ${INSTALL%% python3 *} $NEWER; fi;;
    esac
  fi
  if ! find_python; then
    printf '\n Install Python 3.8 or newer with the program your Linux system installs software with, then run this again.\n'
    finish 1
  fi
  printf '\n Python is ready. Starting the Project Dessert x86 build...\n\n'
fi

echo 'Building on Linux is new (beta). Problems: https://github.com/Stark869/project-dessert-x86/issues'
"$PY" tools/build_windows.py "$@"
finish $?
