#!/usr/bin/env python3
"""android_image.py: find Android's logical partitions inside a whole-disk image.

  android_image.py DISK                    show the disk's partitions and what its "super" partition holds
  android_image.py DISK OUTDIR NAME...     copy logical partitions to OUTDIR/NAME.img

Formats: UEFI specification, chapter 5 (GPT); AOSP system/core/fs_mgr/liblp/include/liblp/metadata_format.h (super). Checksums are
verified where the image has them. Everything is read front to back, so a stream that can only move forward works as well.
"""
import argparse
import hashlib
import os
import struct
import zlib
from collections import namedtuple

BLOCK = 512
COPY = 16 << 20

Extent = namedtuple('Extent', 'offset size')            # offset on the disk in bytes; None = the partition reads as zeros here
Super = namedtuple('Super', 'version partitions')       # partitions: {name: [Extent, ...]}

# liblp: 4 KiB are left free, then the geometry block twice, then the metadata slots
GEOMETRY_AT = 4096
METADATA_AT = GEOMETRY_AT + 2 * 4096
GEOMETRY = struct.Struct('<II32sIII')                   # magic, struct size, sha256, biggest metadata size, slots, logical block size
HEADER = struct.Struct('<IHHI32sI32s')                  # magic, major, minor, header size, sha256, tables size, sha256 of the tables
TABLE = struct.Struct('<III')                           # offset, entries, entry size: partitions, extents, groups, block devices
PARTITION = struct.Struct('<36sIIII')                   # name, attributes, first extent, extents, group
EXTENT = struct.Struct('<QIQI')                         # sectors, kind (0 = on the disk, 1 = zeros), first sector, block device


class ImageError(Exception):
    pass


def _exactly(f, at, size):
    f.seek(at)
    data = f.read(size)
    if len(data) != size:
        raise ImageError('the image ends before byte %d' % (at + size))
    return data


def _checksum(expected, data, what):
    if any(expected) and hashlib.sha256(data).digest() != expected:
        raise ImageError('%s: wrong checksum' % what)


def read_gpt(f):
    """{partition name: Extent} from the primary GPT."""
    head = _exactly(f, BLOCK, 92)
    if not head.startswith(b'EFI PART'):
        raise ImageError('no GPT on this image')
    table_block, entries, entry_size, table_crc = struct.unpack_from('<QIII', head, 72)
    table = _exactly(f, table_block * BLOCK, entries * entry_size)
    if table_crc and zlib.crc32(table) != table_crc:
        raise ImageError('GPT: wrong checksum')
    found = {}
    for at in range(0, len(table), entry_size):
        kind, _, first, last, _, name = struct.unpack_from('<16s16sQQQ72s', table, at)
        if any(kind):
            found[name.decode('utf-16-le').partition('\0')[0]] = Extent(first * BLOCK, (last - first + 1) * BLOCK)
    return found


def read_super(f, start):
    """The logical partitions of the super partition that begins at byte `start` (metadata slot 0)."""
    raw = _exactly(f, start + GEOMETRY_AT, GEOMETRY.size)
    magic, size, digest, biggest, _, _ = GEOMETRY.unpack(raw)
    if magic != 0x616C4467:
        raise ImageError('super: no geometry block')
    _checksum(digest, raw[:8] + bytes(32) + raw[40:size], 'super geometry')

    blob = _exactly(f, start + METADATA_AT, biggest)
    magic, major, minor, header_size, digest, tables_size, tables_digest = HEADER.unpack_from(blob)
    if magic != 0x414C5030:
        raise ImageError('super: no metadata in slot 0')
    _checksum(digest, blob[:12] + bytes(32) + blob[44:header_size], 'super metadata header')
    tables = blob[header_size:header_size + tables_size]
    _checksum(tables_digest, tables, 'super metadata tables')

    def rows(number, layout):
        offset, count, stride = TABLE.unpack_from(blob, HEADER.size + number * TABLE.size)
        return [layout.unpack_from(tables, offset + i * stride) for i in range(count)]

    extents = [Extent(None if kind else start + first * BLOCK, sectors * BLOCK) for sectors, kind, first, _ in rows(1, EXTENT)]
    partitions = {name.partition(b'\0')[0].decode(): extents[first:first + count] for name, _, first, count, _ in rows(0, PARTITION)}
    return Super((major, minor), partitions)


def open_super(f):
    """The Super of a disk image (its partition is called "super", on some images "super_a")."""
    disk = read_gpt(f)
    for name in ('super', 'super_a'):
        if name in disk:
            return read_super(f, disk[name].offset)
    raise ImageError('no super partition on this image')


def size_of(extents):
    return sum(e.size for e in extents)


def copy_range(f, offset, size, out, progress=None):
    f.seek(offset)
    while size:
        data = f.read(min(size, COPY))
        if not data:
            raise ImageError('the image ends inside a partition')
        out.write(data)
        size -= len(data)
        if progress:
            progress(len(data))


def write_partition(f, extents, path):
    with open(path, 'wb') as out:
        for e in extents:
            if e.offset is None:
                out.seek(e.size, os.SEEK_CUR)
            else:
                copy_range(f, e.offset, e.size, out)
        out.truncate(size_of(extents))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('disk')
    ap.add_argument('outdir', nargs='?')
    ap.add_argument('names', nargs='*')
    a = ap.parse_args()
    if a.outdir and not a.names:
        ap.error('which partitions?')
    with open(a.disk, 'rb') as f:
        if not a.outdir:
            for name, e in sorted(read_gpt(f).items(), key=lambda kv: kv[1].offset):
                print('disk   %-22s %9.1f MiB at %d' % (name, e.size / 2**20, e.offset))
        content = open_super(f)
        if not a.outdir:
            print('super  metadata version %d.%d' % content.version)
            for name, extents in content.partitions.items():
                print('super  %-22s %9.1f MiB in %d piece(s)' % (name, size_of(extents) / 2**20, len(extents)))
            return
        unknown = [n for n in a.names if n not in content.partitions]
        if unknown:
            raise ImageError('not in super: ' + ', '.join(unknown))
        os.makedirs(a.outdir, exist_ok=True)
        for name in a.names:
            path = os.path.join(a.outdir, name + '.img')
            write_partition(f, content.partitions[name], path)
            print('%s: %d bytes' % (path, os.path.getsize(path)))


if __name__ == '__main__':
    try:
        main()
    except ImageError as e:
        raise SystemExit('android_image.py: %s' % e)
