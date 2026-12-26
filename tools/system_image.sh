#!/bin/sh
# Puts super.img and super.layout, Google's six partitions in one file, into a folder:   tools/system_image.sh FOLDER [USB]
# A finished pair in build/ or dist/ is taken as it is; otherwise it is made from lapis/parts (USB/make_super.py).
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
for _have in "$ROOT/build" "$ROOT/dist"; do
  if [ -f "$_have/super.img" ] && [ -f "$_have/super.layout" ]; then
    echo "== super.img, from $_have"
    cp "$_have/super.img" "$_have/super.layout" "$1/"
    exit 0
  fi
done
echo "== super.img, from lapis/parts"
_dir=$1 _maker=${2:-$ROOT/usb}/make_super.py
set --
for _p in system_a vendor_a product_a system_ext_a system_dlkm_a vendor_dlkm_a; do
  [ -f "$ROOT/lapis/parts/$_p.img" ] || { echo "lapis/parts/$_p.img is missing: ./build.sh gets it" >&2; exit 1; }
  set -- "$@" "$_p=$ROOT/lapis/parts/$_p.img"
done
python3 "$_maker" "$_dir/super.img" "$_dir/super.layout" "$@"
