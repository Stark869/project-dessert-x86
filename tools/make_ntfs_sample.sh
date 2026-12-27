#!/bin/sh
# Make the NTFS file system tools/qemu_ntfs_test.py --ntfs needs: 64 MB, with its SAMPLES on it. Uses mkntfs and ntfscp from Alpine's
# ntfs-3g-progs package (GPL-2; about 1 MB, downloaded once into the docker image dessert-ntfs), so the driver is tested on a file system it did
# not make. The test also checks the disk with that image's tools after our driver wrote to it.
#   tools/make_ntfs_sample.sh OUT.img
set -eu
OUT=${1:?usage: make_ntfs_sample.sh OUT.img}
D=$(CDPATH= cd -- "$(dirname -- "$OUT")" && pwd); B=$(basename -- "$OUT")
T=$(mktemp -d "$D/.ntfs.XXXXXX"); trap 'rm -rf "$T"' EXIT HUP INT TERM
PYTHONPATH=$(dirname "$0") python3 -c '
import sys, os
sys.dont_write_bytecode = True
import qemu_ntfs_test as t
for n, b in t.SAMPLES.items(): open(os.path.join(sys.argv[1], n), "wb").write(b)' "$T"
truncate -s 64M "$T/part.raw"
docker image inspect dessert-ntfs > /dev/null 2>&1 || printf 'FROM alpine\nRUN apk add --no-cache ntfs-3g-progs\nENV LC_ALL=C.UTF-8\n' | docker build -q -t dessert-ntfs - > /dev/null
docker run --rm --network none -v "$T":/w dessert-ntfs sh -ec '
	cd /w
	mkntfs -F -Q -L "My Drive" -p 2048 -s 512 -H 255 -S 63 part.raw > /dev/null
	for f in *; do [ "$f" = part.raw ] || ntfscp -f part.raw "$f" "$f" > /dev/null; done
	ntfsls -f part.raw; chown '"$(id -u):$(id -g)"' part.raw'
mv "$T/part.raw" "$D/$B"; echo "made $D/$B"
