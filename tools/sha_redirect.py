#!/usr/bin/env python3
"""Send BoringSSL's SHA-NI functions to its plain ones: for a libcrypto our own build cannot replace (tools/boringssl_replace.py).

  sha_redirect.py IN OUT            exit status 0: written (also when there was nothing to do); 3: written, but some SHA-NI code is left
  sha_redirect.py --scan IN         only say what it would do

BoringSSL has several versions of each SHA block function, all with the same arguments. A version that uses sha* instructions gets a jump
to the plain version as its first instruction. Functions come from the unwind tables. The plain version is the nearest one before it that
uses no vector register and works with the same constants: the same table for SHA-256 (the SHA-NI version may point into its middle), the
first round constant 0x5a827999 for SHA-1.
"""
import os
import re
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from elfpatch import Library, PatchError  # noqa: E402

VECTOR = re.compile(r'%[xyz]mm\d')
TABLE = re.compile(r'\(%rip\).*# (?:0x)?([0-9a-f]+)')


class Function:
    def __init__(self, start, end):
        self.start, self.end = start, end
        self.first = None
        self.tables, self.family = set(), None
        self.vector = self.sha1_constant = False

    def add(self, insn):
        self.first = self.first or insn
        self.vector |= bool(VECTOR.search(insn.args))
        self.sha1_constant |= '0x5a827999' in insn.args
        if insn.op == 'lea' and TABLE.search(insn.args):
            self.tables.add(int(TABLE.search(insn.args).group(1), 16))
        if re.match(r'sha(1|256)(rnds|nexte|msg)', insn.op):
            self.family = 1 if insn.op.startswith('sha1') else 256


def same_table(plain, special):
    return any(0 <= b - a < 0x100 for a in plain.tables for b in special.tables)


def find(lib):
    """([(SHA-NI function, plain function)], [addresses of SHA-NI code without a plain function])"""
    todo = [Function(a, b) for a, b in lib.frames()]
    functions, current, stray = [], None, []
    for insn in lib.code():
        while todo and insn.addr >= todo[0].start:
            current = todo.pop(0)
            functions.append(current)
        if current and insn.addr < current.end:
            current.add(insn)
        elif re.match(r'sha(1|256)(rnds|nexte|msg)', insn.op):
            stray.append(insn.addr)
    pairs = []
    for i, f in enumerate(functions):
        if not f.family:
            continue
        for g in reversed(functions[:i]):
            if not g.vector and (g.sha1_constant if f.family == 1 else same_table(g, f)):
                pairs.append((f, g))
                break
        else:
            stray.append(f.start)
    return pairs, stray


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    scan = sys.argv[1] == '--scan'
    try:
        lib = Library(sys.argv[2] if scan else sys.argv[1])
    except PatchError as e:
        sys.exit('%s: %s' % (sys.argv[1], e))
    pairs, stray = find(lib)
    if scan:
        print('patches=%d unmatched=%d' % (len(pairs), len(stray)))
        return 0
    for f, g in pairs:
        at = lib.offset(f.start)
        lib.data[at:at + 5] = b'\xe9' + struct.pack('<i', g.start - f.start - 5)
    lib.save(sys.argv[2])
    print('%s: %d SHA-NI function(s) now jump to the plain ones%s' % (lib.path, len(pairs),
          '; UNMATCHED: ' + ', '.join('%#x' % a for a in stray) if stray else ''))
    return 3 if stray else 0


if __name__ == '__main__':
    sys.exit(main())
