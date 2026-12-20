#!/usr/bin/env python3
"""Let Google's minigbm (libminigbm_gralloc.so, libgbm.so) accept Arrow Lake-H graphics (8086:7d51, Core Ultra 200H).

  patch_minigbm_arl.py IN OUT

minigbm knows the Meteor Lake family by PCI id in two places per library, its i915 and its xe start-up code:
    lea -0x7d40(%rax),%edx; cmp $0x20,%edx; ja no; movabs $0x100200021,%rsi; bt %rdx,%rsi
The mask holds 7d40, 7d45, 7d55 and 7d60. Arrow Lake-H's 7d51 is bit 17 and missing, so under xe gralloc stops with "Xe driver is not
supported on your platform: 0x7d51". The edit sets that bit (one byte per place). Found and tested on an LG Gram Pro 16 (Core Ultra 7
255H): gbOS86 issue 174. 7d41 (Arrow Lake-U) and 7d67 (Arrow Lake-S, outside the mask's range) are not touched: nobody has tested them.

Only applied to the exact originals (sha256 pinned). hook.sh (dessert_arl_gralloc) binds the results on 8086:7d51 only:
  tools/patch_minigbm_arl.py vendor/lib64/libminigbm_gralloc.so usb/patched/libminigbm_gralloc.arl.so
  tools/patch_minigbm_arl.py vendor/lib64/libgbm.so usb/patched/libgbm.arl.so
"""
import hashlib, sys

SITES = {
    'd48536951fd0e9643e71a5c8843e90833ce3e212e182782185470e2fbbfad673': ('libminigbm_gralloc.so', (0xf62e, 0x14ea5)),
    '64a0f2537a5917822cb3f538dc74229e7ccf4ca45a30265bb97f742678ba294e': ('libgbm.so', (0x1362e, 0x18ea5)),
}
OLD = bytes.fromhex('48be') + (0x100200021).to_bytes(8, 'little')
NEW = bytes.fromhex('48be') + (0x100200021 | 1 << (0x7d51 - 0x7d40)).to_bytes(8, 'little')
CMP = bytes.fromhex('83fa20')   # cmp $0x20,%edx a few bytes before


def main():
    src, dst = sys.argv[1], sys.argv[2]
    d = bytearray(open(src, 'rb').read())
    h = hashlib.sha256(d).hexdigest()
    if h not in SITES:
        sys.exit('unexpected library (sha256 %s differs from the builds this patch was made for)' % h[:12])
    name, sites = SITES[h]
    assert d.count(OLD) == len(sites)
    for s in sites:
        assert d[s:s + 10] == OLD and CMP in d[s - 9:s], hex(s)
        d[s:s + 10] = NEW
    open(dst, 'wb').write(d)
    print('patched: %s accepts 8086:7d51 (%d places)' % (name, len(sites)))


if __name__ == '__main__':
    main()
