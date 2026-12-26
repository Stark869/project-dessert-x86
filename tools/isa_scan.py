#!/usr/bin/env python3
"""isa_scan.py ROOT LABEL OUT.json

Which CPU features do the programs and libraries under ROOT use that a 4th gen Intel laptop does not have? Every x86 ELF file is
disassembled and its instructions are counted by feature (names as in Intel's manual). A program may carry such code and ask the CPU
before using it, so a hit means "look here", not "this breaks". tools/port_build.py compares two of these reports.

ISA_JOBS=N    files at a time (default: one per CPU, at most one per 1.5 GB of memory)
"""
import functools
import json
import multiprocessing
import os
import re
import subprocess
import sys
import threading
from collections import Counter

LIMIT = 900                                             # seconds for one file

# feature: its instructions, as shell-style patterns with | between them ("*" = any letters or digits)
BY_NAME = {
    'GFNI': 'gf2p8affineqb|gf2p8affineinvqb|gf2p8mulb|vgf2p8affineqb|vgf2p8affineinvqb|vgf2p8mulb',
    'SHA-NI': 'sha1rnds4|sha1nexte|sha1msg1|sha1msg2|sha256rnds2|sha256msg1|sha256msg2',
    'SHA512/SM3/SM4': 'vsha512*|vsm3*|vsm4*',
    'AVX-VNNI': 'vpdpbusd|vpdpbusds|vpdpwssd|vpdpwssds',
    'AVX-VNNI-INT8/16': 'vpdpbssd|vpdpbssds|vpdpbsud|vpdpbsuds|vpdpbuud|vpdpbuuds|vpdpwsud|vpdpwsuds|vpdpwusd|vpdpwusds|vpdpwuud|vpdpwuuds',
    'AVX-IFMA': 'vpmadd52luq|vpmadd52huq',
    'AVX-NE-CONVERT': 'vbcstnebf162ps|vbcstnesh2ps|vcvtneebf162ps|vcvtneeph2ps|vcvtneobf162ps|vcvtneoph2ps|vcvtneps2bf16',
    'ADX': 'adcx|adcxl|adcxq|adox|adoxl|adoxq',
    'RDSEED': 'rdseed|rdseedw|rdseedl|rdseedq',
    'RDPID': 'rdpid|rdpidl|rdpidq',
    'CLFLUSHOPT': 'clflushopt',
    'CLWB': 'clwb',
    'CLDEMOTE': 'cldemote',
    'MOVDIRI': 'movdiri|movdiril|movdiriq|movdir64b',
    'SERIALIZE/HRESET': 'serialize|hreset',
    'WAITPKG': 'umwait|umonitor|tpause',
    'XSAVEC/XSAVES': 'xsavec|xsavec64|xsaves|xsaves64|xrstors|xrstors64',
    'CMPCCXADD': 'cmp?*xadd',
    'PREFETCHI': 'prefetchit0|prefetchit1',
    'AMX': 'tile?*|tdp?*',
}
# older than these CPUs in the 128-bit form, newer in the wider ones
WIDE = {'vaesenc': 'VAES (256/512-bit)', 'vaesenclast': 'VAES (256/512-bit)', 'vaesdec': 'VAES (256/512-bit)',
        'vaesdeclast': 'VAES (256/512-bit)', 'vpclmulqdq': 'VPCLMULQDQ (256/512-bit)'}
AVX512 = re.compile(r'%zmm|%k[1-7]\b|\{1to')            # wide registers, mask registers, broadcast from memory
PATTERNS = [(feature, re.compile(names.replace('?', r'\w').replace('*', r'\w*'))) for feature, names in BY_NAME.items()]


@functools.lru_cache(maxsize=None)
def by_name(op):
    return next((feature for feature, names in PATTERNS if names.fullmatch(op)), None)


def feature_of(op, args):
    if '%' in args and AVX512.search(args):
        return 'AVX-512'
    if op in WIDE:
        return WIDE[op] if '%ymm' in args else None
    return by_name(op)


def scan(path):
    """(path, number of instructions, {feature: count}); None instead of the counts when objdump took too long."""
    found, total, late = Counter(), 0, threading.Event()
    with subprocess.Popen(['objdump', '-d', '--no-show-raw-insn', path], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                          text=True, errors='replace') as p:
        timer = threading.Timer(LIMIT, lambda: (late.set(), p.kill()))
        timer.start()
        for line in p.stdout:                           # "  1234:<tab>vaddps %ymm0,%ymm1,%ymm2"
            address, tab, text = line.partition(':\t')
            if not tab or not text.strip():
                continue
            total += 1
            op, _, args = text.strip().partition(' ')
            if op[0] == '{':                            # an encoding prefix such as {vex}
                op, _, args = args.strip().partition(' ')
            feature = feature_of(op, args)
            if feature:
                found[feature] += 1
        timer.cancel()
    return path, total, None if late.is_set() else dict(found)


def x86_files(root):
    for folder, _, names in os.walk(root):
        for name in sorted(names):
            path = os.path.join(folder, name)
            if os.path.isfile(path) and not os.path.islink(path):
                with open(path, 'rb') as f:
                    head = f.read(20)
                if head[:4] == b'\x7fELF' and head[18:20] in (b'\x3e\0', b'\x03\0'):
                    yield path


def jobs():
    wanted = int(os.environ.get('ISA_JOBS') or 0)
    memory = os.sysconf('SC_PAGE_SIZE') * os.sysconf('SC_PHYS_PAGES')
    return wanted or max(1, min(os.cpu_count() or 1, int(memory / 1.5e9)))


def main(root, label, out):
    # biggest first, so one large library does not end up running alone at the end
    files = sorted(x86_files(root), key=os.path.getsize, reverse=True)
    instructions, late, where = 0, [], {}
    with multiprocessing.Pool(jobs()) as pool:
        for path, total, found in pool.imap_unordered(scan, files):
            name = os.path.relpath(path, root)
            if found is None:
                late.append(name)
                continue
            instructions += total
            for feature, n in found.items():
                where.setdefault(feature, {})[name] = n
    order = sorted(where, key=lambda f: (-sum(where[f].values()), f))
    report = {
        'label': label, 'elf_files': len(files), 'instructions': instructions, 'timed_out': sorted(late),
        'totals': {f: sum(where[f].values()) for f in order},
        'files_per_feature': {f: len(where[f]) for f in order},
        'all_files': {f: sorted(where[f]) for f in order},
    }
    with open(out, 'w') as f:
        json.dump(report, f, indent=1)
    print('%s: %d files, %d instructions%s' % (label, len(files), instructions, ', %d files took too long' % len(late) if late else ''))
    for f in order:
        print('  %-26s %9d in %5d files' % (f, report['totals'][f], len(where[f])))


if __name__ == '__main__':
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    main(*sys.argv[1:])
