#!/bin/sh
# Pack the X11 bundle (linux/build_x11_bundle.sh) as DESSERTDIR/linux/x11-bundle.tar.gz, which linux_check.sh unpacks into
# /data/linux/x11-bundle on the laptop. Reproducible (sorted names, fixed time, root owner, gzip -n), so the same bundle
# gives the same archive and the laptop unpacks only a changed one. Too big for git: it goes into a stick tree
# (the lab tree or a stick's dessert/), where the update set takes it from.
#   linux/pack_x11_bundle.sh DESSERTDIR
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
DEPS=${CAPIVA_DEPS:-$(cd "$ROOT/../../.." 2>/dev/null && pwd)/build/capiva-deps}
[ -d "$DEPS" ] || DEPS=$ROOT/build/capiva-deps
B=$DEPS/x11-bundle
G=${1:?usage: linux/pack_x11_bundle.sh DESSERTDIR}
[ -x "$B/bin/Xwayland" ] || { echo "no bundle in $B: run linux/build_x11_bundle.sh" >&2; exit 1; }
mkdir -p "$G/linux"
tar --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner -C "$B" -cf - . | gzip -n -9 > "$G/linux/x11-bundle.tar.gz.part"
mv -f "$G/linux/x11-bundle.tar.gz.part" "$G/linux/x11-bundle.tar.gz"
echo "packed $G/linux/x11-bundle.tar.gz ($(du -h "$G/linux/x11-bundle.tar.gz" | cut -f1), $(sha256sum "$G/linux/x11-bundle.tar.gz" | cut -c1-16))"
