#!/bin/sh
# fetch_installer_tools.sh [FOLDER] -- the disk tools of the installer and the updater, from Alpine Linux, into usb/installer (or FOLDER)
#
# Every program comes with the libraries it names and Alpine's loader; install.sh starts them as
#   lib/ld-musl-x86_64.so.1 --library-path lib bin/PROGRAM
# so the first stage needs no libraries of its own. What else is in the folder (camera and Vulkan programs) stays. Needs docker.
set -eu
to=${1:-$(dirname "$0")/../usb/installer}
mkdir -p "$to/bin" "$to/lib"
to=$(cd "$to" && pwd)
label=
if command -v getenforce > /dev/null && [ "$(getenforce)" = Enforcing ]; then label=:z; fi   # Fedora: let the container write here

docker run --rm -i --platform linux/amd64 -v "$to:/to$label" alpine:latest sh -eu -s <<'IN_ALPINE'
programs='blkid e2fsck efibootmgr fatlabel fsck.fat mke2fs mkfs.fat partx resize2fs sfdisk'
packages='sfdisk partx util-linux-misc e2fsprogs e2fsprogs-extra dosfstools efibootmgr'
apk add --quiet $packages > /dev/null
for program in $programs; do
  file=$(which "$program")
  cp -L "$file" /to/bin/
  # ldd: "libuuid.so.1 => /usr/lib/libuuid.so.1 (0x...)"; the loader itself is the line with "ldd" or "libc" on the left
  ldd "$file" | sed -n 's/.* => \([^ ]*\) .*/\1/p'
done | sort -u | while read -r library; do
  case $library in */ld-musl-*) ;; *) cp -L "$library" /to/lib/;; esac
done
cp -L /lib/ld-musl-x86_64.so.1 /to/lib/
echo "from Alpine $(cat /etc/alpine-release):"
apk info -v 2> /dev/null | grep -E '^(sfdisk|partx|e2fsprogs|e2fsprogs-extra|dosfstools|efibootmgr)-[0-9]' | sort | sed 's/^/  /'
IN_ALPINE
ls "$to/bin"
