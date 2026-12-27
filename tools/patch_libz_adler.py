#!/usr/bin/env python3
"""Keep zlib's adler32_z on its plain loop.

  patch_libz_adler.py IN OUT        patch_libz_adler.py --check IN

Google compiles this libz for CPUs with AVX-VNNI, so the SIMD helper that adler32_z calls for longer inputs traps on every older laptop
and the kernel has to emulate it. adler32_z tests a "SIMD is on" flag right before that call:

    cmpl $0,flag ; je PLAIN ; call HELPER

The conditional jump becomes an unconditional one. PLAIN handles any length, so nothing else changes. Exit status 3: no such place found.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from elfpatch import PatchError, run_patcher, target  # noqa: E402


def patch(lib):
    f = lib.function('adler32_z')
    code = list(lib.code(f.addr, f.size))
    starts = {insn.addr: i for i, insn in enumerate(code)}
    if any(a.op == 'cmpl' and '(%rip)' in a.args and b.op == 'nop' and c.op == 'jmp' and d.op == 'call'
           for a, b, c, d in zip(code, code[1:], code[2:], code[3:])):
        return 'already patched'
    places = []
    for flag, jump, call in zip(code, code[1:], code[2:]):
        if not (flag.op == 'cmpl' and flag.args.startswith('$0x0,') and '(%rip)' in flag.args and call.op == 'call'):
            continue
        plain = starts.get(target(jump)) if jump.op == 'je' else None
        # the plain loop begins by splitting the checksum it was given (edi) into its two halves
        if plain is not None and any(i.op == 'shr' and i.args.startswith('$0x10,') for i in code[plain:plain + 3]):
            places.append(jump)
    if len(places) != 1:
        raise PatchError('expected one jump around the SIMD helper in adler32_z, found %d' % len(places))
    jump = places[0]
    # 0f 84 rel32 (je) -> 90 e9 rel32 (nop; jmp): both end at the same address, so the distance stays right
    if jump.raw[:2] != b'\x0f\x84':
        raise PatchError('the jump at %#x has another length than expected' % jump.addr)
    lib.replace(jump, b'\x90\xe9' + jump.raw[2:])
    return 'adler32_z always takes its plain loop (jump at %#x)' % jump.addr


if __name__ == '__main__':
    run_patcher(__doc__, patch)
