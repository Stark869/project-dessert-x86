#!/usr/bin/env python3
"""imgfs.py: write a GPT disk image with FAT32 and ext4 partitions in pure Python (no mkfs.fat, mcopy, sfdisk, mke2fs, root or
docker), so tools/build_windows.py can build the Project Dessert x86 USB image on Windows. Only what the image needs is implemented:

  Disk(path, size)              sparse image file (sparse on NTFS too), write(offset, bytes)
  write_gpt(disk, parts)        protective MBR + primary/backup GPT; parts = [(name, type_guid, start_lba, sectors)]
  write_fat32(disk, off, size, label, tree)
                                FAT32 with long file names; tree = {name: subtree dict | FileSource}, written contiguously
  write_ext4(disk, off, size, label, reserved_pct=5, verity=False)
                                an empty ext4 (journal, extents, dir_index, lost+found) like mke2fs; no metadata_csum/flex_bg,
                                which the kernel, e2fsck and resize2fs accept (tools/test_build_windows.sh checks it with e2fsck)
"""
import os, struct, sys, time, uuid, zlib

MiB = 1 << 20
SECTOR = 512
ESP_TYPE = 'C12A7328-F81F-11D2-BA4B-00A0C93EC93B'
BASIC_DATA_TYPE = 'EBD0A0A2-B9E5-4433-87C0-68B6B72699C7'
LINUX_FS_TYPE = '0FC63DAF-8483-4772-8E79-3D69D8477DE4'


class Disk:
    """An image file written at absolute offsets; unwritten ranges stay holes (zeros)."""

    def __init__(self, path, size):
        self.path, self.size = path, size
        with open(path, 'wb'):
            pass
        set_sparse(path)
        self.f = open(path, 'r+b')
        self.f.truncate(size)

    def write(self, off, data):
        if off < 0 or off + len(data) > self.size:
            raise ValueError('write outside the image: %d+%d > %d' % (off, len(data), self.size))
        self.f.seek(off)
        self.f.write(data)

    def copy_from(self, off, src, length, chunk=8 * MiB):
        """Copy length bytes of the open file src to off; all-zero chunks are skipped (they stay holes)."""
        self.f.seek(off)
        left = length
        while left:
            b = src.read(min(chunk, left))
            if not b:
                raise IOError('source ended early (%d bytes missing)' % left)
            if b.count(0) == len(b):
                self.f.seek(len(b), 1)
            else:
                self.f.write(b)
            left -= len(b)

    def close(self):
        self.f.close()


def set_sparse(path):
    """Mark a file sparse on Windows (NTFS otherwise allocates the whole image); POSIX files are sparse already."""
    if os.name != 'nt':
        return
    try:
        import ctypes
        from ctypes import wintypes
        k32 = ctypes.WinDLL('kernel32', use_last_error=True)
        k32.CreateFileW.restype = wintypes.HANDLE
        h = k32.CreateFileW(str(path), 0xC0000000, 0, None, 3, 0x80, None)  # GENERIC_RW, OPEN_EXISTING
        if h in (None, wintypes.HANDLE(-1).value):
            return
        ret = wintypes.DWORD()
        k32.DeviceIoControl(h, 0x900C4, None, 0, None, 0, ctypes.byref(ret), None)  # FSCTL_SET_SPARSE
        k32.CloseHandle(h)
    except Exception:
        pass  # not sparse: the image just takes its full size on disk


# ---------------------------------------------------------------- GPT

def write_gpt(disk, parts, disk_guid=None):
    """parts: [(name, type_guid_str, first_lba, num_sectors)] -> protective MBR, primary and backup GPT (128 entries)."""
    total = disk.size // SECTOR
    mbr = bytearray(512)
    mbr[446:462] = struct.pack('<B3sB3sII', 0, b'\x00\x02\x00', 0xEE, b'\xff\xff\xff', 1, min(total - 1, 0xFFFFFFFF))
    mbr[510:512] = b'\x55\xaa'
    disk.write(0, bytes(mbr))
    first_usable, last_usable = 34, total - 34
    entries = bytearray(128 * 128)
    for i, (name, tguid, first, n) in enumerate(parts):
        last = first + n - 1
        if first < first_usable or last > last_usable:
            raise ValueError('partition %s (%d..%d) outside the usable LBAs %d..%d' % (name, first, last, first_usable, last_usable))
        entries[i * 128:(i + 1) * 128] = struct.pack('<16s16sQQQ72s', uuid.UUID(tguid).bytes_le, uuid.uuid4().bytes_le, first,
                                                     last, 0, name.encode('utf-16-le')[:72])
    ecrc = zlib.crc32(entries) & 0xFFFFFFFF
    dg = (disk_guid or uuid.uuid4()).bytes_le

    def header(my, alt, elba):
        h = lambda crc: struct.pack('<8sIII4xQQQQ16sQIII', b'EFI PART', 0x10000, 92, crc, my, alt, first_usable, last_usable,
                                    dg, elba, 128, 128, ecrc)
        return h(zlib.crc32(h(0)) & 0xFFFFFFFF).ljust(512, b'\0')
    disk.write(1 * SECTOR, header(1, total - 1, 2))
    disk.write(2 * SECTOR, bytes(entries))
    disk.write((total - 33) * SECTOR, bytes(entries))
    disk.write((total - 1) * SECTOR, header(total - 1, 1, total - 33))


# ---------------------------------------------------------------- FAT32

class FileSource:
    """A file for write_fat32: a path on disk, or bytes (data=)."""

    def __init__(self, path=None, data=None):
        self.path, self.data = path, data
        self.size = len(data) if data is not None else os.path.getsize(path)


SHORT_OK = set(b'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!#$%&\'()-@^_`{}~')


def _is_plain_83(name):
    if name in ('.', '..') or name.startswith('.') or name.count('.') > 1:
        return False
    base, _, ext = name.partition('.')
    raw = name.encode('ascii', 'replace')
    return (1 <= len(base) <= 8 and len(ext) <= 3 and name == name.upper()
            and all(c in SHORT_OK for c in raw.replace(b'.', b'')))


def _short_alias(name, used):
    """A unique 8.3 alias (BASIS~N.EXT) for a long name, like Windows/Linux create."""
    up = name.upper().lstrip('.')
    base, dot, ext = up.rpartition('.')
    if not dot:
        base, ext = up, ''
    clean = lambda s: bytes(c if c in SHORT_OK else ord('_') for c in s.replace(' ', '').replace('.', '').encode('ascii', 'replace'))
    b, e = clean(base) or b'_', clean(ext)[:3]
    for n in range(1, 1000000):
        tail = b'~%d' % n
        cand = (b[:8 - len(tail)] + tail).ljust(8) + e.ljust(3)
        if cand not in used:
            used.add(cand)
            return cand
    raise ValueError('no short name left for %s' % name)


def _lfn_checksum(short):
    s = 0
    for c in short:
        s = (((s & 1) << 7) + (s >> 1) + c) & 0xFF
    return s


def _dos_time(t):
    lt = time.localtime(t)
    return (((lt.tm_year - 1980) << 9) | (lt.tm_mon << 5) | lt.tm_mday, (lt.tm_hour << 11) | (lt.tm_min << 5) | (lt.tm_sec // 2))


def _dirent(short, attr, cluster, size, dt):
    d, t = dt
    return struct.pack('<11sBBBHHHHHHHI', short, attr, 0, 0, t, d, d, cluster >> 16, t, d, cluster & 0xFFFF, size)


def _entries_for(name, short, attr, cluster, size, dt):
    """LFN entries (when the name is not a plain upper-case 8.3 name) followed by the short entry."""
    out = []
    if not _is_plain_83(name):
        u = name.encode('utf-16-le')
        if len(u) // 2 > 255:
            raise ValueError('file name too long for FAT: %s' % name)
        u += b'\0\0' if len(u) % 26 else b''
        u = u.ljust((len(u) + 25) // 26 * 26, b'\xff')
        ck = _lfn_checksum(short)
        n = len(u) // 26
        for i in range(n, 0, -1):
            c = u[(i - 1) * 26:i * 26]
            out.append(struct.pack('<B10sBBB12sH4s', i | (0x40 if i == n else 0), c[0:10], 0x0F, 0, ck, c[10:22], 0, c[22:26]))
    out.append(_dirent(short, attr, cluster, size, dt))
    return b''.join(out)


def fat32_layout(size, cluster_bytes=4096):
    """(sectors per cluster, reserved sectors, FAT sectors, cluster count) for a FAT32 volume of size bytes."""
    total = size // SECTOR
    spc = cluster_bytes // SECTOR
    while True:
        rsv = 32
        fatsz = 1
        while True:  # FAT size: enough entries for every cluster plus the two reserved ones
            clusters = (total - rsv - 2 * fatsz) // spc
            need = ((clusters + 2) * 4 + SECTOR - 1) // SECTOR
            if need <= fatsz:
                break
            fatsz = need
        if clusters >= 65525 + 16:
            return spc, rsv, fatsz, clusters
        if spc == 1:
            raise ValueError('volume too small for FAT32 (%d bytes)' % size)
        spc //= 2


def write_fat32(disk, off, size, label, tree, hidden_sectors=0, mtime=None, progress=None):
    """Write a FAT32 volume of size bytes at byte offset off holding tree ({name: dict | FileSource}). Files and directories
    are stored contiguously. Raises ValueError when the tree does not fit or a file is 4 GiB or larger."""
    spc, rsv, fatsz, nclusters = fat32_layout(size)
    cb = spc * SECTOR
    data_off = off + (rsv + 2 * fatsz) * SECTOR
    dt = _dos_time(mtime if mtime is not None else time.time())
    fat = bytearray((nclusters + 2) * 4)
    struct.pack_into('<II', fat, 0, 0x0FFFFFF8, 0x0FFFFFFF)
    nxt = [2]

    def alloc(nbytes):
        n = max(1, (nbytes + cb - 1) // cb)
        first = nxt[0]
        if first + n > nclusters + 2:
            raise ValueError('FAT32 volume %s is full (%d MiB): the files do not fit' % (label, size // MiB))
        for c in range(first, first + n - 1):
            struct.pack_into('<I', fat, c * 4, c + 1)
        struct.pack_into('<I', fat, (first + n - 1) * 4, 0x0FFFFFFF)
        nxt[0] = first + n
        return first

    clus_off = lambda c: data_off + (c - 2) * cb
    files = []  # (cluster, FileSource)

    def plan_dir(node, is_root):
        """Return the list of (name, child, short) entries; short names chosen per directory."""
        used = set()
        names = sorted(node, key=lambda s: s.lower())
        lower = {}
        for n in names:
            if n.lower() in lower:
                raise ValueError('names differ only in case (FAT is case-insensitive): %s, %s' % (lower[n.lower()], n))
            lower[n.lower()] = n
        plain = [n for n in names if _is_plain_83(n)]
        for n in plain:
            base, _, ext = n.partition('.')
            used.add(base.encode().ljust(8) + ext.encode().ljust(3))
        out = []
        for n in names:
            if _is_plain_83(n):
                base, _, ext = n.partition('.')
                short = base.encode().ljust(8) + ext.encode().ljust(3)
            else:
                short = _short_alias(n, used)
            out.append((n, node[n], short))
        return out

    def dir_bytes_len(entries, is_root):
        n = 1 if is_root else 2  # volume label, or "." and ".."
        for name, _c, _s in entries:
            n += 1 + ((0 if _is_plain_83(name) else (len(name.encode('utf-16-le')) // 2 + 12) // 13))
        return n * 32

    def write_dir(node, my_cluster, parent_cluster, is_root):
        entries = plan_dir(node, is_root)
        out = []
        if is_root:
            out.append(_dirent(label.upper().encode('ascii')[:11].ljust(11), 0x08, 0, 0, dt))
        else:
            out.append(_dirent(b'.'.ljust(11), 0x10, my_cluster, 0, dt))
            out.append(_dirent(b'..'.ljust(11), 0x10, parent_cluster, 0, dt))
        subdirs = []
        for name, child, short in entries:
            if isinstance(child, dict):
                sub = plan_dir(child, False)
                c = alloc(dir_bytes_len(sub, False))
                subdirs.append((child, c))
                out.append(_entries_for(name, short, 0x10, c, 0, dt))
            else:
                if child.size >= 1 << 32:
                    raise ValueError('%s is %d bytes: FAT32 files must be smaller than 4 GiB' % (name, child.size))
                c = alloc(child.size) if child.size else 0
                if child.size:
                    files.append((c, child))
                out.append(_entries_for(name, short, 0x20, c, child.size, dt))
        disk.write(clus_off(my_cluster), b''.join(out))
        for child, c in subdirs:
            write_dir(child, c, 0 if is_root else my_cluster, False)

    root_entries = plan_dir(tree, True)
    root = alloc(dir_bytes_len(root_entries, True))
    assert root == 2
    write_dir(tree, root, 0, True)
    done = 0
    for c, fs in files:
        if fs.data is not None:
            disk.write(clus_off(c), fs.data)
        else:
            with open(fs.path, 'rb') as src:
                disk.copy_from(clus_off(c), src, fs.size)
        done += fs.size
        if progress:
            progress(done)
    # directory clusters past the written entries must read as zeros (end of directory): fresh image, so they are holes.
    free = nclusters + 2 - nxt[0]
    bs = bytearray(SECTOR)
    struct.pack_into('<3s8sHBHBHHBHHHII', bs, 0, b'\xeb\x58\x90', b'MSWIN4.1', SECTOR, spc, rsv, 2, 0, 0, 0xF8, 0, 32, 64,
                     hidden_sectors, size // SECTOR)
    struct.pack_into('<IHHIHH12xBxBI11s8s', bs, 36, fatsz, 0, 0, 2, 1, 6, 0x80, 0x29, uuid.uuid4().int & 0xFFFFFFFF,
                     label.upper().encode('ascii')[:11].ljust(11), b'FAT32   ')
    bs[510:512] = b'\x55\xaa'
    fsinfo = bytearray(SECTOR)
    struct.pack_into('<I', fsinfo, 0, 0x41615252)
    struct.pack_into('<IIII', fsinfo, 484, 0x61417272, free, nxt[0], 0)
    struct.pack_into('<I', fsinfo, 508, 0xAA550000)
    for base in (0, 6):
        disk.write(off + base * SECTOR, bytes(bs))
        disk.write(off + (base + 1) * SECTOR, bytes(fsinfo))
    fat_bytes = bytes(fat[:(nxt[0]) * 4])
    for i in range(2):
        disk.write(off + (rsv + i * fatsz) * SECTOR, fat_bytes)
    return {'cluster_bytes': cb, 'clusters': nclusters, 'used': nxt[0] - 2, 'free_bytes': free * cb}


def tree_from_dir(path):
    """{name: subtree | FileSource} for a directory on disk (symlinks followed, as cp -R / mcopy -s copy them)."""
    out = {}
    for e in sorted(os.listdir(path)):
        p = os.path.join(path, e)
        if os.path.isdir(p):
            out[e] = tree_from_dir(p)
        elif os.path.isfile(p):
            out[e] = FileSource(p)
    return out


def tree_size(tree, cluster=4096):
    """Bytes the tree takes on FAT (rounded to clusters), for a fit check before writing."""
    n = 0
    for v in tree.values():
        if isinstance(v, dict):
            n += cluster + tree_size(v, cluster)
        else:
            n += (v.size + cluster - 1) // cluster * cluster
    return n


# ---------------------------------------------------------------- ext4

def _journal_blocks(blocks):
    # e2fsprogs ext2fs_default_journal_size(), capped at 16384 blocks (64 MiB) so the journal fits in one block group.
    if blocks < 2048:
        return 0
    if blocks < 32768:
        return 1024
    if blocks < 256 * 1024:
        return 4096
    if blocks < 512 * 1024:
        return 8192
    return 16384


def _has_super(g):
    if g <= 1:
        return True
    for p in (3, 5, 7):
        n = p
        while n < g:
            n *= p
        if n == g:
            return True
    return False


def write_ext4(disk, off, size, label, reserved_pct=5, verity=False, inode_ratio=16384, now=None):
    """Write an empty ext4 filesystem of size bytes at off (4 KiB blocks, 256-byte inodes)."""
    BS, BPG, ISZ = 4096, 32768, 256
    now = int(now if now is not None else time.time())
    blocks = size // BS
    while True:
        ngroups = (blocks + BPG - 1) // BPG
        gdt_blocks = (ngroups * 32 + BS - 1) // BS
        ipg = min(BPG, max(16, -(-(blocks * BS // inode_ratio) // ngroups)))
        ipg = (ipg + 15) // 16 * 16  # a whole number of inode-table blocks (and of bitmap bytes)
        itb = ipg * ISZ // BS
        last = blocks - (ngroups - 1) * BPG
        last_over = (1 + gdt_blocks if _has_super(ngroups - 1) else 0) + 2 + itb
        if ngroups > 1 and last < last_over + 50:
            blocks -= last  # drop a last group too small to be useful, as mke2fs does
            continue
        break
    if blocks < 64 or (ngroups == 1 and blocks < last_over + 16):
        raise ValueError('ext4 volume too small: %d bytes' % size)
    inodes = ipg * ngroups
    used = [bytearray(BPG // 8) for _ in range(ngroups)]
    layout = []
    for g in range(ngroups):
        base = g * BPG
        o = base
        if _has_super(g):
            o += 1 + gdt_blocks
        layout.append((base, o, o + 1, o + 2))  # (group start, block bitmap, inode bitmap, inode table)
        for b in range(base, o + 2 + itb):
            used[g][(b - base) >> 3] |= 1 << ((b - base) & 7)
    nxtfree = [layout[g][3] + itb for g in range(ngroups)]

    def alloc(g, n):
        b = nxtfree[g]
        end = min(blocks, (g + 1) * BPG)
        if b + n > end:
            return None
        for x in range(b, b + n):
            used[g][(x - g * BPG) >> 3] |= 1 << ((x - g * BPG) & 7)
        nxtfree[g] = b + n
        return b

    root_blk = alloc(0, 1)
    lpf_blk = alloc(0, 4)
    if root_blk is None or lpf_blk is None:
        raise ValueError('ext4 volume too small: %d bytes' % size)
    jblocks = _journal_blocks(blocks)
    jstart = None
    if jblocks:
        for g in [ngroups // 2] + list(range(ngroups)):
            jstart = alloc(g, jblocks)
            if jstart is not None:
                break
        if jstart is None:
            jblocks = 0
    w = lambda blk, data, o=0: disk.write(off + blk * BS + o, data)

    def extent_iblock(start, n):
        return struct.pack('<HHHHI', 0xF30A, 1, 4, 0, 0) + struct.pack('<IHHI', 0, n, start >> 32, start & 0xFFFFFFFF)

    def inode(mode, size_, links, nblocks, iblock, flags=0x80000):
        b = bytearray(ISZ)
        struct.pack_into('<HHIIIIIHHII', b, 0, mode, 0, size_ & 0xFFFFFFFF, now, now, now, 0, 0, links, nblocks * (BS // 512),
                         flags)
        b[40:40 + len(iblock)] = iblock
        struct.pack_into('<I', b, 108, size_ >> 32)
        struct.pack_into('<H', b, 128, 32)  # i_extra_isize
        struct.pack_into('<I', b, 144, now)  # crtime
        return bytes(b)

    def put_inode(ino, data):
        g, i = divmod(ino - 1, ipg)
        w(layout[g][3], data, i * ISZ)

    def dirent(ino, name, ftype, rec_len):
        n = name.encode()
        return struct.pack('<IHBB', ino, rec_len, len(n), ftype) + n.ljust((len(n) + 3) // 4 * 4, b'\0')

    root_data = dirent(2, '.', 2, 12) + dirent(2, '..', 2, 12) + dirent(11, 'lost+found', 2, BS - 24)
    w(root_blk, root_data)
    w(lpf_blk, dirent(11, '.', 2, 12) + dirent(2, '..', 2, BS - 12))
    for k in range(1, 4):
        w(lpf_blk + k, struct.pack('<IHBB', 0, BS, 0, 0))
    put_inode(2, inode(0o40755, BS, 3, 1, extent_iblock(root_blk, 1)))
    put_inode(11, inode(0o40700, 4 * BS, 2, 4, extent_iblock(lpf_blk, 4)))
    fs_uuid = uuid.uuid4().bytes
    jiblock = b''
    if jblocks:
        jiblock = extent_iblock(jstart, jblocks)
        put_inode(8, inode(0o100600, jblocks * BS, 1, jblocks, jiblock))
        jsb = bytearray(BS)
        struct.pack_into('>IIIIIIIIIIII16sI', jsb, 0, 0xC03B3998, 4, 0, BS, jblocks, 1, 1, 0, 0, 0, 0, 0, fs_uuid, 1)
        w(jstart, bytes(jsb))

    # bitmaps and group descriptors
    gdt = bytearray(gdt_blocks * BS)
    free_blocks_total = 0
    for g in range(ngroups):
        base, bb, ib, it = layout[g]
        gblocks = min(BPG, blocks - base)
        bm = used[g]
        for b in range(gblocks, BPG):  # padding past the end of the filesystem
            bm[b >> 3] |= 1 << (b & 7)
        nfree = sum(8 - bin(x).count('1') for x in bm)
        free_blocks_total += nfree
        ibm = bytearray(BS)
        nused_ino = 11 if g == 0 else 0
        for i in range(nused_ino):
            ibm[i >> 3] |= 1 << (i & 7)
        for i in range(ipg, BS * 8):
            ibm[i >> 3] |= 1 << (i & 7)
        w(bb, bytes(bm))
        w(ib, bytes(ibm))
        struct.pack_into('<IIIHHH', gdt, g * 32, bb, ib, it, nfree, ipg - nused_ino, 2 if g == 0 else 0)

    def superblock(group):
        s = bytearray(1024)
        r_blocks = blocks * reserved_pct // 100
        compat = 0x4 * bool(jblocks) | 0x8 | 0x20          # has_journal, ext_attr, dir_index
        incompat = 0x2 | 0x40                               # filetype, extents
        ro = 0x1 | 0x2 | 0x8 | 0x20 | 0x40 | (0x8000 if verity else 0)  # sparse_super, large_file, huge_file, dir_nlink, extra_isize
        struct.pack_into('<IIIIIIIIIIIIIHhHHHHIIIIHHIHHIII', s, 0,
                         inodes, blocks, r_blocks, free_blocks_total, inodes - 11, 0, 2, 2, BPG, BPG, ipg, 0, now,
                         0, -1, 0xEF53, 1, 1, 0, now, 0, 0, 1, 0, 0, 11, ISZ, group, compat, incompat, ro)
        s[104:120] = fs_uuid
        s[120:136] = label.encode()[:16].ljust(16, b'\0')
        struct.pack_into('<I', s, 224, 8 if jblocks else 0)
        s[236:252] = uuid.uuid4().bytes  # hash seed
        struct.pack_into('<BB', s, 252, 1, 1 if jblocks else 0)  # half_md4, journal backup in s_jnl_blocks
        struct.pack_into('<I', s, 264, now)  # mkfs time
        if jblocks:
            s[268:268 + 60] = jiblock.ljust(60, b'\0')
            struct.pack_into('<II', s, 268 + 60, 0, jblocks * BS)  # i_size_high, i_size
        struct.pack_into('<HHI', s, 348, 32, 32, 0x1)  # min/want extra isize, signed directory hash
        return bytes(s)

    for g in range(ngroups):
        if _has_super(g):
            base = layout[g][0]
            if g == 0:
                w(0, superblock(0), 1024)
            else:
                w(base, superblock(g))
            w(base + 1, bytes(gdt))
    return {'blocks': blocks, 'groups': ngroups, 'inodes': inodes, 'journal_blocks': jblocks}


if __name__ == '__main__':
    sys.exit(__doc__)
