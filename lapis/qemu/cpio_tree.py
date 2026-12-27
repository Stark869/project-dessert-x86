#!/usr/bin/env python3
"""cpio_tree.py FOLDER OUT.cpio: pack a folder as an initramfs (cpio "newc", Documentation/driver-api/early-userspace/buffer-format.rst).

pack(folder, extra) also takes entries that are not files here: (name, mode, data, major, minor), for device nodes and generated files.
Everything belongs to root and carries no time, so the same input always gives the same archive.
"""
import os
import stat
import sys


def _padded(data):
    return data + bytes(-len(data) % 4)


def _entry(number, name, mode, data=b'', major=0, minor=0):
    name = os.fsencode(name) + b'\0'
    #        inode   mode  uid gid links mtime size     dev of the file  dev it stands for  name size  checksum
    fields = number, mode, 0, 0, 1, 0, len(data), 0, 0, major, minor, len(name), 0
    return _padded(b'070701' + b''.join(b'%08x' % f for f in fields) + name) + _padded(data)


def _walk(folder, prefix=''):
    for item in sorted(os.scandir(folder), key=lambda i: i.name):
        name, mode = prefix + item.name, item.stat(follow_symlinks=False).st_mode
        if stat.S_ISLNK(mode):
            yield name, stat.S_IFLNK | 0o777, os.fsencode(os.readlink(item.path))
        elif stat.S_ISDIR(mode):
            yield name, stat.S_IFDIR | 0o755
            yield from _walk(item.path, name + '/')
        elif stat.S_ISREG(mode):
            with open(item.path, 'rb') as f:
                yield name, stat.S_IFREG | (0o755 if mode & 0o111 else 0o644), f.read()


def pack_entries(entries):
    return b''.join(_entry(i, *e) for i, e in enumerate(entries, 1)) + _entry(0, 'TRAILER!!!', 0)


def pack(folder, extra=()):
    return pack_entries([*_walk(folder), *extra])


if __name__ == '__main__':
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    with open(sys.argv[2], 'wb') as out:
        out.write(pack(sys.argv[1]))
