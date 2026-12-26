#!/usr/bin/env python3
"""Teach Google's minigbm (buffer allocation) two kinds of graphics it has no code for.

  patch_minigbm.py amdgpu IN OUT    AMD, and every GPU that is drawn by the CPU
  patch_minigbm.py arl IN OUT       Intel Arrow Lake-H (8086:7d51, Core Ultra 200H)

IN is vendor/lib64/libminigbm_gralloc.so (what Android draws with) or vendor/lib64/libgbm.so (cameras and video codecs). The edits are
for one exact build of each and are refused for any other. hook.sh binds the results from usb/patched/ where they are needed.

amdgpu, libminigbm_gralloc.so
  * minigbm chooses its code by the kernel driver's name and does not know "amdgpu". Its "komeda" entry, for an ARM display chip, is the
    generic one: plain linear buffers from the kernel, with nothing special to any GPU. That entry is renamed to "amdgpu".
  * The CPU may only map a buffer that was made for CPU use, except when ro.hardware.vulkan names a software driver ("pastel"). The name
    becomes "intel", the one hook.sh keeps, so a Vulkan driver that runs on the CPU can map every buffer.
  * YV12 buffers: the colour planes get half the row length, and Mesa's AMD driver takes only multiples of 256. Rounding the width up to
    512 instead of 32 gives that. The longer rounding code sits in the filler bytes before the function.
  * RGBA_8888 is announced to the display as XB24 instead of AB24. The bytes in memory are the same, and Intel graphics before Skylake
    cannot show AB24 on the main plane.
amdgpu, libgbm.so
  * The generic entry here is "vkms", a virtual test display. Its name pointer moves to the "amdgpu" text the library already has.
arl, both
  * The Meteor Lake family is a bit mask over PCI ids from 7d40. The bit for 7d51 is added, in the i915 and in the xe start code. Tested on an
    LG Gram Pro 16 (gbOS86 issue 174). 7d41 and 7d67 stay out: nobody has tried them.
"""
import hashlib
import sys

GRALLOC = 'd48536951fd0e9643e71a5c8843e90833ce3e212e182782185470e2fbbfad673'
LIBGBM = '64a0f2537a5917822cb3f538dc74229e7ccf4ca45a30265bb97f742678ba294e'


def mask(ids):
    """movabs $mask,%rsi for a set of PCI ids"""
    return b'\x48\xbe' + sum(1 << (i - 0x7D40) for i in ids).to_bytes(8, 'little')


METEOR_LAKE = (0x7D40, 0x7D45, 0x7D55, 0x7D60)
ARL = (mask(METEOR_LAKE), mask(METEOR_LAKE + (0x7D51,)))

# (kind, sha256 of the original): [(file offset, bytes there now, new bytes)]
EDITS = {
    ('amdgpu', GRALLOC): [
        (0x50B7, b'komeda\0', b'amdgpu\0'),
        (0x51AF, b'pastel\0', b'intel\0\0'),
        # add $31,%r12d; and $-32,%r12d  ->  call the filler; nop
        (0xE4A7, bytes.fromhex('4183c41f 4183e4e0'), bytes.fromhex('e876ffffff 0f1f00')),
        # filler                         ->  add $511,%r12d; and $0xfe00,%r12w; ret
        (0xE422, b'\xcc' * 14, bytes.fromhex('4181c4ff010000 664181e400fe c3')),
        (0x1A303, b'\xb8AB24', b'\xb8XB24'),
    ],
    ('amdgpu', LIBGBM): [
        (0x2C740, (0x66DD).to_bytes(8, 'little'), (0x6B63).to_bytes(8, 'little')),      # address of "vkms" -> address of "amdgpu"
    ],
    ('arl', GRALLOC): [(0xF62E,) + ARL, (0x14EA5,) + ARL],
    ('arl', LIBGBM): [(0x1362E,) + ARL, (0x18EA5,) + ARL],
}


def main():
    if len(sys.argv) != 4 or sys.argv[1] not in ('amdgpu', 'arl'):
        sys.exit(__doc__)
    kind, src, dst = sys.argv[1:]
    with open(src, 'rb') as f:
        data = bytearray(f.read())
    digest = hashlib.sha256(data).hexdigest()
    edits = EDITS.get((kind, digest))
    if edits is None:
        sys.exit('%s: sha256 %s is not a build these edits were made for' % (src, digest[:12]))
    for offset, old, new in edits:
        if data[offset:offset + len(old)] != old or len(new) != len(old):
            sys.exit('%s: unexpected bytes at %#x' % (src, offset))
        data[offset:offset + len(new)] = new
    with open(dst, 'wb') as f:
        f.write(data)
    print('%s: %d edit(s) for %s' % (dst, len(edits), kind))


if __name__ == '__main__':
    main()
