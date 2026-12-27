#!/usr/bin/env python3
"""Make the patches that let Google's vold mount external NTFS drives (NTFS_DRIVES, hook.sh dessert_ntfs).

  patch_vold_ntfs.py VOLD [OUTDIR] [--binary FILE]      (default usb/patched: vold-ntfs-ro.patch and vold-ntfs-rw.patch)

A patch is a small text file, not a copy of vold: hook.sh applies it at every start to a copy in memory, and only when the original's
sha256 is "orig" and the result's is "new". --binary also writes the patched program (rw), for tests.

vold's PublicVolume::doMount knows vfat and exfat and gives up on anything else. Two jumps go to new code after .plt (padding of the
executable segment, whose size in the program header grows to cover it):
  A  "unsupported filesystem": for type "ntfs", continue as after a passed check (there is no fsck for NTFS).
  B  the mount, "not vfat": for "ntfs", mount as below and go on as after the exfat mount (the same success and failure paths).
     rw: type "ntfs3", writable; when the driver refuses (a drive not safely removed), as ro.  ro: type "ntfs", MS_RDONLY.
     Flags, uid, gid and masks are the ones vold gives exfat: gid media_rw for a drive visible to apps, else external_storage.
     windows_names refuses file names Windows cannot use. context= labels the files like exfat's; Google's policy has no rule for ntfs.
The two patches differ in one byte ("write"). The driver is usb/kmod/dessert-ntfs.ko (tools/build_ntfs.sh); its type "ntfs" cannot write.
Source of the new code: SOURCE below (as, then ld -Ttext=CAVE and the --defsym addresses in SITES).
"""
import hashlib, os, struct, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SOURCE = r'''
A:  movzbl 0x160(%rbx),%eax            # mFsType, a libc++ string: bit 0 = long
    testb $1,%al ; jne 1f
    cmpb $8,%al ; jne 2f               # short, 4 characters
    lea 0x161(%rbx),%rax ; jmp 3f
1:  cmpq $4,0x168(%rbx) ; jne 2f
    mov 0x170(%rbx),%rax
3:  cmpl $0x7366746e,(%rax) ; je domount       # "ntfs"
2:  mov $4,%edi ; jmp unsupported              # the instruction replaced by the jump to A
    .balign 16,0xcc
B:  cmpl $0x7366746e,(%rax) ; jne mounted      # %rax: mFsType's characters
    sub $32,%rsp
    lea 1(%r14),%rdi ; testb $1,(%r14) ; cmovne 0x10(%r14),%rdi        # mDevPath
    lea 1(%r12),%rsi ; testb $1,(%r12) ; cmovne 0x10(%r12),%rsi        # mRawPath
    lea ext(%rip),%r8 ; lea media(%rip),%r9
    testb $4,-0x98(%rbp) ; cmovne %r9,%r8      # visible to apps
    mov %rdi,(%rsp) ; mov %rsi,8(%rsp) ; mov %r8,16(%rsp)
    cmpb $0,write(%rip) ; je 4f
    lea rwtype(%rip),%rdx ; mov $0x48e,%ecx ; call mount
    test %eax,%eax ; je 5f
    mov (%rsp),%rdi ; mov 8(%rsp),%rsi ; mov 16(%rsp),%r8
4:  lea rotype(%rip),%rdx ; mov $0x48f,%ecx ; call mount
5:  add $32,%rsp ; test %eax,%eax ; je mounted ; jmp failed
rwtype: .asciz "ntfs3"
rotype: .asciz "ntfs"
ext:    .asciz "uid=0,gid=1077,fmask=0007,dmask=0007,iocharset=utf8,windows_names,context=u:object_r:exfat:s0"
media:  .asciz "uid=0,gid=1023,fmask=0007,dmask=0007,iocharset=utf8,windows_names,context=u:object_r:exfat:s0"
write:  .byte 0
'''
CODE = bytes.fromhex(
    '0fb68360010000a801750d3c087526488d8361010000eb114883bb68010000047513488b837001000081386e7466730f849b'
    'bafbffbf04000000e956bafbffcc81386e7466730f8536befbff4883ec20498d7e0141f60601490f457e10498d74240141f6'
    '042401490f457424104c8d05790000004c8d0dd0000000f68568ffffff044d0f45c148893c2448897424084c89442410803d'
    '0e010000007423488d153e000000b98e040000e8a2e4ffff85c0741f488b3c24488b7424084c8b442410488d1521000000b9'
    '8f040000e87fe4ffff4883c42085c00f84a5bdfbffe90ebefbff')
OPTS = b'uid=0,gid=%d,fmask=0007,dmask=0007,iocharset=utf8,windows_names,context=u:object_r:exfat:s0\0'
CODE += b'ntfs3\0ntfs\0' + OPTS % 1077 + OPTS % 1023
MODES = {'ro': b'\0', 'rw': b'\1'}
# build 17068098. domount=0xbc1e0 unsupported=0xbc1a5 mounted=0xbc592 failed=0xbc600 mount=0xfec60 (mount@plt)
SITES = {'35aad56f6bb24a6225937ae346184b10e91dce6995605a536b8c6a21d058f87c': dict(
    cave=0x100710, seg=0x2c000, b_off=0x40,
    a=(0xbc1a0, bytes.fromhex('bf04000000')),            # mov $4,%edi
    b=(0xbc4f8, bytes.fromhex('0f8594000000')))}          # jne mounted


def patch(d, mode):
    code = CODE + MODES[mode]
    h = hashlib.sha256(d).hexdigest()
    if h not in SITES:
        sys.exit('unexpected vold (sha256 %s is not a build this patch was made for)' % h[:12])
    s, new = SITES[h], bytearray(d)
    cave = s['cave']
    rel = lambda frm, to: struct.pack('<i', to - frm)
    for off, old in (s['a'], s['b']):
        assert d[off:off + len(old)] == old, hex(off)
    a, b = s['a'][0], s['b'][0]
    new[a:a + 5] = b'\xe9' + rel(a + 5, cave)
    new[b:b + 6] = b'\x0f\x85' + rel(b + 6, cave + s['b_off'])
    phoff, phnum = struct.unpack_from('<Q', d, 32)[0], struct.unpack_from('<H', d, 56)[0]
    starts = []
    for i in range(phnum):
        p = phoff + i * 56
        typ, fl, off, va, _, fs, ms = struct.unpack_from('<IIQQQQQ', d, p)
        if typ == 1:
            starts.append(off)
        if typ == 1 and off == s['seg']:
            assert fl == 5 and va == off and fs == ms and off + fs == cave
            struct.pack_into('<QQ', new, p + 32, fs + len(code), ms + len(code))
    end = cave + len(code)
    assert s['seg'] in starts and end <= min(x for x in starts if x > s['seg']) and not any(d[cave:end])
    new[cave:end] = code
    return h, bytes(new)


def regions(a, b):
    out, i = [], 0
    while i < len(a):
        if a[i] != b[i]:
            j = i + 1
            while j < len(a) and any(a[k] != b[k] for k in range(j, min(j + 8, len(a)))):
                j += 1
            out.append((i, b[i:j])); i = j
        i += 1
    return out


def main():
    av = sys.argv[1:]
    binary = None
    if '--binary' in av:
        i = av.index('--binary'); binary = av[i + 1]; del av[i:i + 2]
    d = open(av[0], 'rb').read()
    out = av[1] if len(av) > 1 else os.path.join(ROOT, 'usb', 'patched')
    for mode in MODES:
        h, new = patch(d, mode)
        lines = ['# vold mounts external NTFS drives (%s). Made by tools/patch_vold_ntfs.py, do not edit. at OFFSET BYTES (octal)' % mode,
                 'orig ' + h, 'new ' + hashlib.sha256(new).hexdigest()]
        for off, by in regions(d, new):
            for k in range(0, len(by), 64):
                lines.append('at %d %s' % (off + k, ''.join('\\%03o' % c for c in by[k:k + 64])))
        f = os.path.join(out, 'vold-ntfs-%s.patch' % mode)
        open(f, 'w', newline='\n').write('\n'.join(lines) + '\n')
        print('%s: %d bytes in %d places' % (f, sum(len(b) for _, b in regions(d, new)), len(regions(d, new))))
    if binary:
        open(binary, 'wb').write(new)


if __name__ == '__main__':
    main()
