#!/bin/sh
# Build the X11 bundle every container gets at /run/pc-x11 (CapivaOS PcWayland x11/: Xwayland with glamor, xwayland-
# satellite, xkbcomp and XKB data, dbus-daemon, Mesa, pc-tray, pc-notifications, pc-portal, pc-a11y, xdg-open, with
# their own ld.so). Runs upstream's x11/build_in_container.sh unchanged in Fedora 43 with Docker (upstream: podman).
# Downloads: the fedora:43 image, Fedora's packages, xserver's xwayland-24.1.15 tag from gitlab.freedesktop.org.
# Output: build/capiva-deps/x11-bundle (linux/pack_x11_bundle.sh puts it on the stick).
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
DEPS=${CAPIVA_DEPS:-$(cd "$ROOT/../../.." 2>/dev/null && pwd)/build/capiva-deps}
[ -d "$DEPS" ] || DEPS=$ROOT/build/capiva-deps
X=$ROOT/linux/compositor-app/x11
OUT=$DEPS/x11-bundle
rm -rf "$OUT.tmp"; mkdir -p "$OUT.tmp"
docker run --rm -v "$X:/src:ro" -v "$ROOT/linux/compositor-app/protocol:/protocol:ro" -v "$OUT.tmp:/out" \
  registry.fedoraproject.org/fedora:43 bash -c 'bash /src/build_in_container.sh && chown -R '"$(id -u):$(id -g)"' /out'
rm -rf "$OUT"; mv "$OUT.tmp" "$OUT"
echo "x11 bundle: $OUT ($(du -sh "$OUT" | cut -f1), $(find "$OUT" -type f | wc -l) files)"
