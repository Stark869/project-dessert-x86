#!/usr/bin/env python3
"""Print an APK's signing certificate (hex DER, first signer, from its v2/v3 signing block), as SELinux's mac_permissions.xml wants it."""
import struct, sys


def cert(path):
    d = open(path, 'rb').read()
    cd = struct.unpack('<I', d[d.rindex(b'PK\5\6') + 16:][:4])[0]
    if d[cd - 16:cd] != b'APK Sig Block 42':
        raise SystemExit('%s: no APK signing block' % path)
    p, end = cd - struct.unpack('<Q', d[cd - 24:cd - 16])[0], cd - 24
    blocks = {}
    while p < end:
        n, i = struct.unpack('<QI', d[p:p + 12])
        blocks[i], p = d[p + 12:p + 8 + n], p + 8 + n
    b = blocks.get(0x7109871a) or blocks.get(0xf05368c0)
    if not b:
        raise SystemExit('%s: no v2 or v3 signature' % path)
    lp = lambda x: (x[4:4 + struct.unpack('<I', x[:4])[0]], x[4 + struct.unpack('<I', x[:4])[0]:])
    signed = lp(lp(lp(b)[0])[0])[0]
    return lp(lp(lp(signed)[1])[0])[0].hex()


if __name__ == '__main__':
    print(cert(sys.argv[1]))
