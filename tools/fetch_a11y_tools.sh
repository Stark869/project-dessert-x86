#!/bin/sh
# Fill usb/a11y/{bin,lib,share}: the programs of the screen reader for the stick's menu and the installer (usb/a11y/start.sh starts it).
#   tools/fetch_a11y_tools.sh
#
# From Alpine Linux's packages: espeakup, which reads the kernel's Speakup aloud with espeak-ng, and amixer, which turns the sound on. They
# come with their own C library and are started through it (lib/ld-musl-x86_64.so.1), so nothing has to be installed where they run.
# Of espeak-ng's languages only English. Needs docker; about 25 MB to download.
set -eu
cd "$(dirname "$0")/.."
mkdir -p usb/a11y
docker run --rm -i --platform linux/amd64 -v "$PWD/usb/a11y:/out" alpine:edge sh -eu <<'IN_CONTAINER'
apk add -q --repository https://dl-cdn.alpinelinux.org/alpine/edge/testing espeakup alsa-utils espeak-ng
cd /out
rm -rf bin lib share
mkdir bin lib share
cp -L "$(command -v espeakup)" "$(command -v amixer)" bin/
# every library that one of them needs, and what they need; espeak-ng and its sound output are loaded while it runs
for file in bin/espeakup bin/amixer /usr/lib/libespeak-ng.so.* /usr/lib/libpcaudio.so.*; do
  case $file in *.so.*) [ -e lib/${file##*/} ] || cp -L "$file" lib/;; esac
  ldd "$file" | sed -n 's/.*=> \(\/[^ ]*\) .*/\1/p'
done | sort -u | while read -r library; do cp -L "$library" lib/; done
cp -L /lib/ld-musl-x86_64.so.1 lib/
cp -r /usr/share/alsa share/
cp -r /usr/share/espeak-ng-data share/
cd share/espeak-ng-data
rm -rf voices/mb mbrola_ph
for words in *_dict; do [ "$words" = en_dict ] || rm "$words"; done
apk list -I 2> /dev/null | grep -E '^(espeakup|espeak-ng|alsa-utils|alsa-lib)-[0-9]' | cut -d' ' -f1
chown -R "$(stat -c %u:%g /out)" /out/bin /out/lib /out/share
IN_CONTAINER
du -sh usb/a11y
