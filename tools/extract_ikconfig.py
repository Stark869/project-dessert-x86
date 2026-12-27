#!/usr/bin/env python3
"""extract_ikconfig.py KERNEL > config

Print the configuration a Linux kernel was built with (CONFIG_IKCONFIG), from a bzImage or an unpacked vmlinux. Like the kernel's own
scripts/extract-ikconfig, but with nothing but Python, so it runs on Windows too.

The x86 boot protocol header says where the compressed kernel lies in a bzImage. Inside the kernel the configuration is gzip data between
the marks IKCFG_ST and IKCFG_ED. Knows the lz4, gzip, xz, lzma and bzip2 kernel formats.
"""
import bz2
import lzma
import struct
import sys
import zlib

BEGIN, END = b'IKCFG_ST', b'IKCFG_ED'


def lz4_block(src, out):
    """Append one decompressed LZ4 block to out (LZ4 block format description, lz4.org)."""
    base, at, end = len(out), 0, len(src)

    def length(nibble):
        nonlocal at
        total = nibble
        while nibble == 15 or nibble == 255:
            nibble = src[at]
            at += 1
            total += nibble
            if nibble != 255:
                break
        return total

    while at < end:
        token = src[at]
        at += 1
        literals = length(token >> 4)
        out += src[at:at + literals]
        at += literals
        if at >= end:
            return
        distance = src[at] | src[at + 1] << 8
        at += 2
        count = length(token & 15) + 4
        start = len(out) - distance
        if not distance or start < base:
            raise ValueError('bad LZ4 data')
        if distance >= count:
            out += out[start:start + count]
        else:                                           # the match overlaps what it writes: a repeating pattern
            pattern = bytes(out[start:])
            out += (pattern * (count // distance + 1))[:count]


def lz4_legacy(data):
    """The format the kernel uses: a magic number, then blocks of up to 8 MB, each with its size in front."""
    out, at = bytearray(), 4
    while at + 4 <= len(data):
        size, = struct.unpack_from('<I', data, at)
        at += 4
        if not size or at + size > len(data):
            break
        lz4_block(data[at:at + size], out)
        at += size
        if out.find(END, max(0, len(out) - (8 << 20) - len(END))) >= 0:
            break                                       # the rest of the kernel is not needed
    return bytes(out)


UNPACK = [
    (b'\x02\x21\x4c\x18', lz4_legacy),
    (b'\x1f\x8b', lambda d: zlib.decompressobj(31).decompress(d)),
    (b'\xfd7zXZ', lambda d: lzma.LZMADecompressor().decompress(d)),
    (b'\x5d\x00\x00', lambda d: lzma.LZMADecompressor(lzma.FORMAT_ALONE).decompress(d)),
    (b'BZh', lambda d: bz2.BZ2Decompressor().decompress(d)),
]


def vmlinux(image):
    """The unpacked kernel inside a bzImage; anything else is returned as it is."""
    if image[0x202:0x206] != b'HdrS':
        return image
    sectors = image[0x1F1] or 4
    offset, size = struct.unpack_from('<II', image, 0x248)
    start = (sectors + 1) * 512 + offset
    packed = image[start:start + size]
    for magic, unpack in UNPACK:
        if packed.startswith(magic):
            return unpack(packed)
    raise ValueError('unknown kernel compression (%s)' % packed[:4].hex())


def config(image):
    kernel = vmlinux(image)
    at = kernel.find(BEGIN + b'\x1f\x8b')
    if at < 0:
        raise ValueError('this kernel does not carry its configuration')
    return zlib.decompressobj(31).decompress(kernel[at + len(BEGIN):])


if __name__ == '__main__':
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    with open(sys.argv[1], 'rb') as f:
        content = f.read()
    try:
        text = config(content)
    except (ValueError, IndexError, zlib.error, lzma.LZMAError, OSError) as e:
        sys.exit('extract_ikconfig.py: %s: %s' % (sys.argv[1], e))
    sys.stdout.write(text.decode())
