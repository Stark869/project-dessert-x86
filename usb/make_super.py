#!/usr/bin/env python3
"""make_super.py SUPER.img SUPER.layout NAME=IMAGE... -- Android's "super" partition with Google's partitions in it, read-only.

The format is that of AOSP's system/core/fs_mgr/liblp/include/liblp/metadata_format.h (version 10.0). SUPER.layout is for stage0:
one line "NAME FIRST_SECTOR SECTORS" for each partition.

  0      nothing                                 1 MiB steps from here on: the partitions, in the order given,
  4K     geometry, twice                         each padded with zeros to 4 KiB, and 1 MiB of nothing at the end
  12K    metadata, 64 KiB for each slot, then the same again as a backup

The same names and sizes always give the same file: the updater app builds it on the laptop (SuperImage.java), and the feed has its hash
(tools/super_parts.py).
"""
import hashlib
import os
import shutil
import struct
import sys

SECTOR = 512
BLOCK = 4096                    # partitions are a multiple of this
ALIGN = 1 << 20                 # and start at a multiple of this
RESERVED = 4096
GEOM_SIZE = 4096
MAX_META = 65536
SLOTS = 2

READONLY = 1                    # LP_PARTITION_ATTR_READONLY
LINEAR = 0                      # LP_TARGET_TYPE_LINEAR


def up(number, step):
    return -(-number // step) * step


def _name(text):
    raw = text.encode()
    if len(raw) > 35:
        raise ValueError(f'{text}: a partition name has at most 35 bytes')
    return raw.ljust(36, b'\0')


def _signed(build):
    """build(checksum) -> bytes; the checksum is the SHA-256 of the same bytes with zeros in its place"""
    return build(hashlib.sha256(build(bytes(32))).digest())


def plan(partitions):
    """[(name, size)] -> ([(name, size, offset, size with padding)], size of the image, geometry, metadata)"""
    first = at = up(RESERVED + 2 * (GEOM_SIZE + SLOTS * MAX_META), ALIGN)
    placed = []
    for name, size in partitions:
        padded = up(size, BLOCK)
        placed.append((name, size, at, padded))
        at = up(at + padded, ALIGN)
    total = at + ALIGN

    # every partition is one extent and is in group 1; group 0, "default", always has to be there
    tables = [
        [struct.pack('<36s4I', _name(name), READONLY, number, 1, 1) for number, (name, *_) in enumerate(placed)],
        [struct.pack('<QIQI', padded // SECTOR, LINEAR, offset // SECTOR, 0) for _, _, offset, padded in placed],
        [struct.pack('<36sIQ', _name(name), 0, 0) for name in ('default', 'google_dynamic_partitions_a')],
        [struct.pack('<QIIQ36sI', first // SECTOR, ALIGN, 0, total, _name('super'), 0)],
    ]
    descriptors, body = b'', b''
    for table in tables:
        descriptors += struct.pack('<3I', len(body), len(table), len(table[0]))
        body += b''.join(table)
    metadata = _signed(lambda checksum: struct.pack('<IHHI32sI32s', 0x414C5030, 10, 0, 128, checksum, len(body),
                                                    hashlib.sha256(body).digest()) + descriptors) + body
    if len(metadata) > MAX_META:
        raise ValueError('too many partitions')
    geometry = _signed(lambda checksum: struct.pack('<II32s3I', 0x616C4467, 52, checksum, MAX_META, SLOTS, BLOCK))
    return placed, total, geometry, metadata


def write_metadata(f, geometry, metadata):
    for copy in range(2):
        f.seek(RESERVED + copy * GEOM_SIZE)
        f.write(geometry)
    for copy in range(2 * SLOTS):
        f.seek(RESERVED + 2 * GEOM_SIZE + copy * MAX_META)
        f.write(metadata)


def main():
    if len(sys.argv) < 4 or any('=' not in a for a in sys.argv[3:]):
        sys.exit(__doc__)
    images = [a.split('=', 1) for a in sys.argv[3:]]
    placed, total, geometry, metadata = plan([(name, os.path.getsize(path)) for name, path in images])
    with open(sys.argv[1], 'wb') as f:
        f.truncate(total)
        write_metadata(f, geometry, metadata)
        for (name, size, offset, _), (_, path) in zip(placed, images):
            f.seek(offset)
            with open(path, 'rb') as image:
                shutil.copyfileobj(image, f, 8 << 20)
            if f.tell() != offset + size:
                sys.exit(f'{path} changed while it was copied')
            print(f'{name:<16} {size:>10} bytes at sector {offset // SECTOR}', flush=True)
    with open(sys.argv[2], 'w', newline='\n') as f:             # for a shell: no Windows line ends
        f.writelines(f'{name} {offset // SECTOR} {padded // SECTOR}\n' for name, _, offset, padded in placed)
    print(f'super: {total} bytes')


if __name__ == '__main__':
    main()
