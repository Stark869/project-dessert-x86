#!/bin/sh
# Build the public Intel IPU6 camera pack (Intel's parts only: shareable), for laptops other than the 7320:
#
#   tools/ipu6hal/build_public_pack.sh [OUT_DIR]        (default build/ipu6hal-public; build/ is never committed)
#
# Output in OUT_DIR:
#   root.tgz            libcamhal for Tiger/Alder/Raptor/Meteor Lake behind Intel's adaptor, Intel's libraries, configs and
#                       tuning, our feeder, Debian system libraries with their copyright files (build_hal_public.sh)
#   firmware/intel/ipu/ ipu6_fw.bin, ipu6ep_fw.bin, ipu6epadln_fw.bin, ipu6epmtl_fw.bin (Intel, unmodified)
#   LICENSE.*, README.txt, SHA256SUMS
#   dessert-ipu6-camera-pack-<hal>-<bins>.tar   all of the above in one file, to attach to a release
# Unlike build_pack.sh (the 7320's pack with Dell's Windows tuning: private), nothing here comes from a laptop.
#
# Needs, all local (this script downloads nothing; GIT_NO_LAZY_FETCH stops git fetching a missing file): docker, the image
# dessert-ipu6hal (tools/ipu6hal/Dockerfile), and in build/intel/ the checkouts of https://github.com/intel/ipu6-camera-hal
# and https://github.com/intel/ipu6-camera-bins (its sparse checkout is fine: the files are exported from its commit).
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
MAIN=$(git -C "$ROOT" rev-parse --path-format=absolute --git-common-dir | sed 's#/\.git$##')
OUT=${1:-$MAIN/build/ipu6hal-public}
I=$MAIN/build/intel
T=$ROOT/tools/ipu6hal
die() { echo "build_public_pack: $*" >&2; exit 1; }
for r in ipu6-camera-hal ipu6-camera-bins; do
	[ -d "$I/$r/.git" ] || die "missing $I/$r: git clone https://github.com/intel/$r $I/$r (ask the owner before downloading)"
done
command -v docker >/dev/null || die "docker is needed"
docker image inspect dessert-ipu6hal >/dev/null 2>&1 || die "the image dessert-ipu6hal is missing: tools/ipu6hal/build_pack.sh builds it (asks first)"
HAL=$(git -C "$I/ipu6-camera-hal" rev-parse --short HEAD); BINS=$(git -C "$I/ipu6-camera-bins" rev-parse --short HEAD)

# 1. Every file of ipu6-camera-bins' commit (the checkout may be sparse: Tiger Lake only), from local objects only.
X=$I/bins-full; rm -rf "$X"; mkdir -p "$X"
GIT_NO_LAZY_FETCH=1 git -C "$I/ipu6-camera-bins" archive HEAD | tar -x -C "$X" \
	|| die "ipu6-camera-bins $BINS lacks some files locally (a partial clone): fetching them is a download, ask the owner"
for v in ipu6 ipu6ep ipu6epmtl; do [ -f "$X/lib/firmware/intel/ipu/${v}_fw.bin" ] || die "no ${v}_fw.bin in ipu6-camera-bins $BINS"; done

# 2. libcamhal (three platforms), feeder, root.
mkdir -p "$I/out-public"
docker run --rm --network none -v "$I:/src:ro" -v "$X:/bins:ro" -v "$I/out-public:/out" -v "$T:/tool:ro" -v "$ROOT/kernel:/kernel:ro" \
	dessert-ipu6hal sh -c "sh /tool/build_hal_public.sh; chown -R $(id -u):$(id -g) /out"

# 3. The pack.
rm -rf "$OUT"; mkdir -p "$OUT/firmware/intel/ipu"
cp "$I/out-public/root.tgz" "$OUT/"
cp "$X"/lib/firmware/intel/ipu/*.bin "$OUT/firmware/intel/ipu/"
cp "$X/LICENSE" "$OUT/LICENSE.ipu6-camera-bins"; cp "$X/LICENSE" "$OUT/firmware/intel/ipu/LICENSE"
cp "$I/ipu6-camera-hal/LICENSE" "$OUT/LICENSE.ipu6-camera-hal"
{ cat "$T/PUBLIC_PACK_README.txt"; echo; echo "Built from intel/ipu6-camera-hal $HAL and intel/ipu6-camera-bins $BINS by Project Dessert x86 $(git -C "$ROOT" rev-parse --short HEAD)."; } > "$OUT/README.txt"
# Nothing from a laptop may be in it: every camera config and tuning file must be byte-identical to Intel's HAL repository
# (config/linux/<platform>), and no Windows module name (Dell's OV5678 0BF501T3, OV8856 0BA801T3) may appear anywhere.
C=$(mktemp -d); tar -xzf "$OUT/root.tgz" -C "$C" ./etc/camera
for v in ipu6 ipu6ep ipu6epmtl; do
	diff -r "$C/etc/camera/$v" "$I/ipu6-camera-hal/config/linux/$v" > /dev/null \
		|| { rm -rf "$C"; die "etc/camera/$v differs from intel/ipu6-camera-hal config/linux/$v: not public"; }
done
rm -rf "$C"
if tar -tzf "$OUT/root.tgz" | grep -iE "0BF501T3|0BA801T3|ov5678"; then die "root.tgz names the 7320's Windows tuning: not public"; fi
(cd "$OUT" && find . -type f ! -name SHA256SUMS ! -name '*.tar' | sort | xargs sha256sum > SHA256SUMS)
PACK=dessert-ipu6-camera-pack-$HAL-$BINS.tar
(cd "$OUT" && tar -cf "$PACK" --owner=0 --group=0 root.tgz firmware LICENSE.ipu6-camera-bins LICENSE.ipu6-camera-hal README.txt SHA256SUMS)
echo "== $OUT"; ls -la "$OUT"
echo "plugins: $(tar -tzf "$OUT/root.tgz" | grep -o 'libcamhal/plugins/[a-z0-9]*\.so' | sort -u | tr '\n' ' ')"
echo "configs: $(tar -tzf "$OUT/root.tgz" | grep -oE 'etc/camera/[a-z0-9]+/$' | sort -u | tr '\n' ' ')"
