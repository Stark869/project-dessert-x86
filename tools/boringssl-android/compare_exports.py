#!/usr/bin/env python3
"""compare_exports.py GOOGLES OURS: can our library stand in for Google's?

It can when a program linked against Google's finds everything in ours: each symbol, of the same kind and under the same symbol version;
data of the same size (another size means another structure inside: another BoringSSL); the same name (SONAME); and no library needed that
Google's does not need. What ours has on top is only counted. Ends with EXPORTS_MATCH, or EXPORTS_DIFFER (status 1) after the reasons.
Reads the files with binutils' readelf.
"""
import collections
import re
import subprocess
import sys

# put into Google's libraries by their compiler; nobody asks for it
NOT_BORINGSSL = {'__llvm_fs_discriminator__'}
Symbol = collections.namedtuple('Symbol', 'kind size version')


def readelf(option, path):
    return subprocess.run(['readelf', '-W', option, path], check=True, stdout=subprocess.PIPE, text=True).stdout


def exports(path):
    """{name: Symbol} of all that others can link to"""
    row = re.compile(r'\s*\d+: [0-9a-f]+\s+(0x[0-9a-f]+|\d+)\s+(\w+)\s+(?:GLOBAL|WEAK)\s+\S+\s+(?!UND)\S+\s+([^\s@]+)(?:@@?(\S+))?')
    found = (row.match(line) for line in readelf('--dyn-syms', path).splitlines())
    return {m[3]: Symbol(m[2], int(m[1], 0), m[4]) for m in found if m and m[3] not in NOT_BORINGSSL}


def dynamic(path, tag):
    return re.findall(r'\(%s\).*\[(.*)\]' % tag, readelf('--dynamic', path))


def differences(google, ours):
    """(reasons why ours cannot replace google's, one line about both)"""
    theirs, have = exports(google), exports(ours)
    reasons = []
    for name in sorted(theirs):
        want, got = theirs[name], have.get(name)
        if got is None:
            reasons.append(f'{name} is missing')
            continue
        if got.kind != want.kind:
            reasons.append(f'{name} is {got.kind}, not {want.kind}')
        elif want.kind == 'OBJECT' and got.size != want.size:
            reasons.append(f'{name} has {got.size} bytes, not {want.size}')
        if want.version and got.version != want.version:
            reasons.append(f'{name} has version {got.version}, not {want.version}')
    reasons += [f'{library} is needed too' for library in dynamic(ours, 'NEEDED') if library not in dynamic(google, 'NEEDED')]
    if dynamic(ours, 'SONAME') != dynamic(google, 'SONAME'):
        reasons.append(f'the name is {dynamic(ours, "SONAME")}, not {dynamic(google, "SONAME")}')
    return reasons, f'Google exports {len(theirs)}, ours {len(have)} ({len(have.keys() - theirs.keys())} extra in ours)'


if __name__ == '__main__':
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    why_not, summary = differences(*sys.argv[1:])
    print(summary)
    for reason in why_not:
        print(' ', reason)
    print(f'EXPORTS_DIFFER ({len(why_not)})' if why_not else 'EXPORTS_MATCH')
    sys.exit(bool(why_not))
