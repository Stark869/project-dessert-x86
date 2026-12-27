"""elfpatch.py: what the tools that edit Google's x86-64 libraries share. Reads the ELF tables, disassembles with objdump, writes a copy.

A patcher asks for a function by name, looks at its instructions, and replaces some with others of the same length.
"""
import re
import shutil
import struct
import subprocess
from collections import namedtuple

Insn = namedtuple('Insn', 'addr raw op args')           # raw: the instruction's bytes; op, args: objdump's AT&T text
Symbol = namedtuple('Symbol', 'name addr size')

_LINE = re.compile(r'\s*([0-9a-f]+):\t([0-9a-f ]+?)\s*(?:\t(.*))?$')


class PatchError(Exception):
    """The library does not look the way the patch needs."""


class Library:
    def __init__(self, path):
        self.path = path
        with open(path, 'rb') as f:
            self.data = bytearray(f.read())
        if self.data[:6] != b'\x7fELF\x02\x01' or struct.unpack_from('<H', self.data, 18)[0] != 62:
            raise PatchError('not an x86-64 library')
        phoff, shoff = struct.unpack_from('<QQ', self.data, 32)
        phsize, phnum, shsize, shnum = struct.unpack_from('<HHHH', self.data, 54)
        self.loads = []
        for i in range(phnum):
            kind, _, offset, addr, _, size, _, _ = struct.unpack_from('<IIQQQQQQ', self.data, phoff + i * phsize)
            if kind == 1:
                self.loads.append((addr, offset, size))
        self.sections = [struct.unpack_from('<IIQQQQIIQQ', self.data, shoff + i * shsize) for i in range(shnum)]

    def offset(self, addr):
        for start, offset, size in self.loads:
            if start <= addr < start + size:
                return addr - start + offset
        raise PatchError('address %#x is not in the file' % addr)

    def functions(self):
        """The functions the library exports."""
        for _, kind, _, _, table, size, link, _, _, step in self.sections:
            if kind != 11:                              # SHT_DYNSYM
                continue
            strings = self.sections[link][4]
            for at in range(table, table + size, step):
                name, info, _, section, addr, length = struct.unpack_from('<IBBHQQ', self.data, at)
                if info & 15 == 2 and section:          # a function that is defined here
                    start = strings + name
                    yield Symbol(self.data[start:self.data.index(0, start)].decode(), addr, length)

    def function(self, wanted):
        """The one exported function whose name is, or starts with, `wanted`."""
        everything = list(self.functions())
        hits = [s for s in everything if s.name == wanted] or [s for s in everything if s.name.startswith(wanted)]
        if len(hits) != 1:
            raise PatchError('%d functions called %s' % (len(hits), wanted))
        return hits[0]

    def code(self, start=None, size=None):
        """Instructions, in order: all of them, or those of one address range."""
        cmd = ['objdump', '-d', '-w']
        if start is not None:
            cmd += ['--start-address=%#x' % start, '--stop-address=%#x' % (start + size)]
        with subprocess.Popen(cmd + [self.path], stdout=subprocess.PIPE, text=True, errors='replace') as p:
            for line in p.stdout:
                m = _LINE.match(line)
                if m:
                    op, _, args = (m.group(3) or '').partition(' ')
                    yield Insn(int(m.group(1), 16), bytes.fromhex(m.group(2)), op, args.strip())

    def frames(self):
        """(start, end) of every function that has unwind information, exported or not."""
        out = subprocess.run(['readelf', '--debug-dump=frames', '-W', self.path], capture_output=True, text=True, errors='replace').stdout
        return sorted((int(a, 16), int(b, 16)) for a, b in re.findall(r' FDE .*pc=([0-9a-f]+)\.\.([0-9a-f]+)', out))

    def replace(self, insn, new):
        """Put `new` over an instruction."""
        if len(new) != len(insn.raw):
            raise PatchError('%d bytes do not fit over %s' % (len(new), insn.raw.hex()))
        at = self.offset(insn.addr)
        if self.data[at:at + len(new)] != insn.raw:
            raise PatchError('the file does not hold what objdump showed at %#x' % insn.addr)
        self.data[at:at + len(new)] = new

    def save(self, path):
        with open(path, 'wb') as f:
            f.write(self.data)
        shutil.copymode(self.path, path)


def target(insn):
    """Where a jump or call goes, or None."""
    m = re.match(r'(?:0x)?([0-9a-f]+)\b', insn.args)
    return int(m.group(1), 16) if m else None


def run_patcher(doc, patch):
    """Command line of a patcher: IN OUT, or --check IN. patch(Library) edits it and returns one line about what it did.
    Exit status 3: the library does not look the way the patch needs, and nothing was written."""
    import sys
    args = sys.argv[1:]
    check = args[:1] == ['--check']
    if len(args) != 2:
        print(doc.strip())
        sys.exit(2)
    try:
        lib = Library(args[1] if check else args[0])
        print('%s: %s' % (lib.path, patch(lib)))
    except PatchError as e:
        print('%s: %s' % (args[1] if check else args[0], e), file=sys.stderr)
        sys.exit(3)
    if not check:
        lib.save(args[1])
