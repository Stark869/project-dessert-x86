#!/usr/bin/env python3
"""make_bootdisk.py DISK.img -- the little disk that Google's boot control service wants to find (usb/bootdisk.img, attached by hook.sh).

A GPT with "misc" and two "vbmeta" partitions, all empty. Bits 48 and up of a vbmeta entry's attributes are ChromeOS's record of the two
systems, A and B (vboot_reference, firmware/lib/cgptlib/include/cgptlib_internal.h): priority in 48-51, tries left in 52-55, "started
successfully" in 56. A has the higher priority; both have started.
"""
import struct
import sys
import uuid
import zlib

SECTOR = 512
MIB = 1 << 20
STARTED = 1 << 56
PARTITIONS = [('misc', 4 * MIB, 0), ('vbmeta_a', MIB, 2 << 48 | STARTED), ('vbmeta_b', MIB, 1 << 48 | STARTED)]
DATA = uuid.UUID('ebd0a0a2-b9e5-4433-87c0-68b99b26c7c7')
ENTRIES, ENTRY = 128, 128
TABLE = ENTRIES * ENTRY // SECTOR                               # sectors of the partition table


def make():
    first = MIB // SECTOR
    entries, at = b'', first
    for name, size, attributes in PARTITIONS:
        end = at + size // SECTOR
        entries += struct.pack('<16s16s3Q72s', DATA.bytes_le, uuid.uuid4().bytes_le, at, end - 1, attributes, name.encode('utf-16-le'))
        at = end
    entries = entries.ljust(ENTRIES * ENTRY, b'\0')
    last = at + MIB // SECTOR - 1
    disk = uuid.uuid4().bytes_le

    def header(here, other, table):
        def fields(checksum):
            return struct.pack('<8s4I4Q16sQ3I', b'EFI PART', 0x10000, 92, checksum, 0, here, other, first, last - TABLE - 1, disk, table,
                               ENTRIES, ENTRY, zlib.crc32(entries))
        return fields(zlib.crc32(fields(0))).ljust(SECTOR, b'\0')

    image = bytearray((last + 1) * SECTOR)
    # one entry of type EE over the whole disk, so that old tools do not take it for empty
    image[446:462] = struct.pack('<4B4B2I', 0, 0, 2, 0, 0xEE, 0xFF, 0xFF, 0xFF, 1, last)
    image[510:512] = b'\x55\xaa'
    image[SECTOR:(2 + TABLE) * SECTOR] = header(1, last, 2) + entries
    image[(last - TABLE) * SECTOR:] = entries + header(last, 1, last - TABLE)
    return image


if __name__ == '__main__':
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    with open(sys.argv[1], 'wb') as f:
        f.write(make())
