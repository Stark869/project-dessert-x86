#!/usr/bin/env python3
"""Prints the sha256 of a PE/EFI image as it was before it was signed: the Authenticode signature (certificate table) cut off and
the two header fields signing changes (CheckSum, the certificate table's directory entry) zeroed. An unsigned kernel and the same
kernel signed by tools/secureboot/sign_kernel.sh give the same value, so build checks can tell "this is that build" either way.

    tools/secureboot/pe_unsigned.py FILE [FILE...]
"""
import hashlib, struct, sys

def unsigned_digest(path):
    b = bytearray(open(path, 'rb').read())
    pe = struct.unpack_from('<I', b, 0x3c)[0]
    if b[pe:pe + 4] != b'PE\0\0':
        raise SystemExit('%s: not a PE image' % path)
    opt = pe + 24
    magic = struct.unpack_from('<H', b, opt)[0]
    ddir = opt + (112 if magic == 0x20b else 96)
    sec = ddir + 4 * 8                                   # IMAGE_DIRECTORY_ENTRY_SECURITY
    off, size = struct.unpack_from('<II', b, sec)
    if size and off + size <= len(b):
        del b[off:]
    struct.pack_into('<II', b, sec, 0, 0)
    struct.pack_into('<I', b, opt + 64, 0)               # CheckSum
    return hashlib.sha256(bytes(b)).hexdigest()

for f in sys.argv[1:]:
    print('%s  %s' % (unsigned_digest(f), f))
