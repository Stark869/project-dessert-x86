#!/bin/sh
set -eu

if [ "$#" -ne 2 ]; then
    echo "usage: $0 KERNEL_IMAGE MODULE_DIRECTORY" >&2
    exit 2
fi

# older versions of macOS have shasum instead, which prints the same
if ! command -v sha256sum > /dev/null || ! sha256sum < /dev/null > /dev/null 2>&1; then sum='shasum -a 256'; else sum=sha256sum; fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT HUP INT TERM
$sum < "$1" > "$TMP/kernel"
(
    cd "$2"
    find . -type f ! -name dessert-build-id -exec $sum {} + > "$TMP/modules"
)
[ -s "$TMP/modules" ] || { echo "module build ID: empty module tree" >&2; exit 1; }
LC_ALL=C sort "$TMP/modules" > "$TMP/sorted"
cat "$TMP/kernel" "$TMP/sorted" > "$TMP/manifest"
$sum < "$TMP/manifest" | cut -d' ' -f1
