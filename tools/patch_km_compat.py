#!/usr/bin/env python3
"""Make libkm_compat answer with its software KeyMint whatever security level it is asked for.

  patch_km_compat.py IN OUT         patch_km_compat.py --check IN

keystore2 asks KeystoreCompatService::getKeyMintDevice(SecurityLevel, ...) for the TEE and StrongBox levels, which need Google's security
chip. The level arrives in edx and the function first saves it in another register. That copy becomes "register = 0", and 0 is
SecurityLevel::SOFTWARE. Exit status 3: no such copy found; look at the function with objdump -d.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from elfpatch import PatchError, run_patcher  # noqa: E402

FUNCTION = '_ZN21KeystoreCompatService16getKeyMintDeviceE'      # the rest of the name lists its arguments


def patch(lib):
    f = lib.function(FUNCTION)
    for insn in lib.code(f.addr, min(f.size, 128)):
        if insn.op == 'xor' and len(set(insn.args.split(','))) == 1:
            return 'already patched'
        if insn.op == 'call' or insn.op.startswith('j'):
            break
        if insn.op == 'mov' and re.fullmatch(r'%edx,%\w+', insn.args):
            # mov %edx,REG has REG in the low bits of its last byte, and a 41 prefix for r8d to r15d
            register = insn.raw[-1] & 7
            clear = bytes([0x31, 0xC0 | register << 3 | register])
            lib.replace(insn, (b'\x45' if insn.raw[0] == 0x41 else b'') + clear)
            return 'getKeyMintDevice always uses level 0, software (%s at %#x)' % (insn.args, insn.addr)
    raise PatchError('getKeyMintDevice does not copy its level the way this patch knows')


if __name__ == '__main__':
    run_patcher(__doc__, patch)
