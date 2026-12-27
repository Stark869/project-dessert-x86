#!/usr/bin/env python3
"""tools/fetch_google_parts.py on a made-up recovery.zip of a few MB: partitions in pieces, out of order, with empty parts, damaged."""
import pathlib
import random
import struct
import subprocess
import sys
import tempfile
import zipfile

TOOL = pathlib.Path(__file__).resolve().with_name('fetch_google_parts.py')
sys.path.insert(0, str(TOOL.parents[1] / 'usb'))
import make_super  # noqa: E402  (its header; the tables here are more complicated than what it writes)

SECTOR = 512
SUPER = 3 * 2048                # where "super" begins on the disk, in sectors
ZERO = None


def make_disk(partitions, contents):
    """partitions: {name: [(first sector in super or ZERO, sectors)]}; contents: the bytes of super"""
    disk = bytearray(SUPER * SECTOR) + contents + bytes(1 << 20)
    # GPT: a header that points to the table, and in it another partition before super
    disk[512:600] = struct.pack('<8s4I4Q16sQ2I', b'EFI PART', 0x10000, 92, 0, 0, 1, 0, 34, 0, bytes(16), 2, 128, 128)
    for number, (name, first, last) in enumerate([('misc', 2048, 4095), ('super', SUPER, SUPER + len(contents) // SECTOR - 1)]):
        disk[1024 + 128 * number:1152 + 128 * number] = struct.pack('<16s16s3Q72s', b'\1' * 16, bytes([number]) * 16, first, last, 0,
                                                                    name.encode('utf-16-le'))
    # the tables of liblp, by way of make_super's for one partition: only the partitions and extents are ours
    _, _, geometry, _ = make_super.plan([('x', 4096)])
    extents = [e for pieces in partitions.values() for e in pieces]
    tables, first = [[], [struct.pack('<QIQI', n, start is ZERO, start or 0, 0) for start, n in extents], [struct.pack('<36sIQ', b'default', 0, 0)],
                     [struct.pack('<QIIQ36sI', 2048, 1 << 20, 0, len(contents), b'super', 0)]], 0
    for name, pieces in partitions.items():
        tables[0].append(struct.pack('<36s4I', name.encode(), 1, first, len(pieces), 0))
        first += len(pieces)
    where, body = b'', b''
    for table in tables:
        where += struct.pack('<3I', len(body), len(table), len(table[0]))
        body += b''.join(table)
    metadata = make_super._signed(lambda checksum: struct.pack('<IHHI32sI32s', 0x414C5030, 10, 0, 128, checksum, len(body),
                                                               make_super.hashlib.sha256(body).digest()) + where) + body
    at = SUPER * SECTOR
    disk[at + 4096:at + 4096 + len(geometry)] = geometry
    disk[at + 12288:at + 12288 + len(metadata)] = metadata
    return disk


def fetch(folder, disk, *names):
    archive = folder / 'recovery.zip'
    with zipfile.ZipFile(archive, 'w', zipfile.ZIP_DEFLATED, compresslevel=1) as z:
        z.writestr('readme.txt', 'not the disk')
        z.writestr('disk.bin', bytes(disk))
    return subprocess.run([sys.executable, '-I', str(TOOL), str(archive), str(folder / 'out'), *names], capture_output=True, text=True)


def main():
    contents = bytearray(random.Random(1).randbytes(12 << 20))
    partitions = {'system_a': [(16384, 1000), (2048, 3000), (ZERO, 77), (9000, 1)], 'vendor_a': [(6000, 512), (ZERO, 512)],
                  'empty_a': [], 'system_b': [(20000, 100)]}
    disk = make_disk(partitions, contents)
    contents = disk[SUPER * SECTOR:]

    def expected(name):
        return b''.join(bytes(n * SECTOR) if start is ZERO else bytes(contents[start * SECTOR:(start + n) * SECTOR]) for start, n in partitions[name])

    with tempfile.TemporaryDirectory() as folder:
        folder = pathlib.Path(folder)
        result = fetch(folder, disk, 'system_a', 'vendor_a', 'empty_a')
        assert result.returncode == 0, result.stdout + result.stderr
        assert sorted(p.name for p in (folder / 'out').iterdir()) == ['empty_a.img', 'system_a.img', 'vendor_a.img']
        for name in 'system_a', 'vendor_a', 'empty_a':
            assert (folder / 'out' / f'{name}.img').read_bytes() == expected(name), f'{name} is not what is on the disk'
        print('ok   every partition is right, in pieces and out of order')
        assert fetch(folder, disk, 'product_a').returncode != 0
        print('ok   a partition that is not there is an error')
        disk[SUPER * SECTOR + 12288 + 140] ^= 1
        damaged = fetch(folder, disk, 'system_a')
        assert damaged.returncode != 0 and 'Traceback' not in damaged.stderr, damaged.stderr
        print('ok   a damaged table is an error')
    print('FETCH_GOOGLE_PARTS_TEST_PASS')


if __name__ == '__main__':
    main()
