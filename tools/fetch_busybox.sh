#!/bin/sh
# Gets the busybox that is in the kernel and on the stick: Debian's, which needs no libraries.   tools/fetch_busybox.sh [FILE]
# FILE is kernel/out/busybox if none is given. Needs docker.
set -e
cd "$(dirname "$0")/.."
_file=${1:-kernel/out/busybox}
mkdir -p "$(dirname "$_file")"
docker run --rm --platform linux/amd64 debian:trixie-slim sh -c '
  { apt-get update && apt-get install -y --no-install-recommends busybox-static; } >&2 && cat /bin/busybox' > "$_file.new"
[ "$(head -c 4 "$_file.new" | od -An -c | tr -d ' ')" = '177ELF' ] || { echo "$_file.new is not a program" >&2; exit 1; }
chmod 755 "$_file.new"
mv "$_file.new" "$_file"
echo "$_file: $(ls -l "$_file" | awk '{ print $5 }') bytes"
