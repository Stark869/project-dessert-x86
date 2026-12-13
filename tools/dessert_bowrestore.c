/*
 * dessert-bowrestore: undo or keep a dm-bow checkpoint of Project Dessert x86's /data (DESSERT_DATA), from stage0, with no dm device set up.
 *
 *   dessert-bowrestore status  DEV           prints "checkpoint seq=N count=M block=B sector0=S" (exit 0) or "none" (exit 1)
 *   dessert-bowrestore restore DEV [LIMIT]   rolls DEV back to the moment the checkpoint started (exit 0). If the log does not
 *                                         validate, nothing is undone and DEV is rolled forward instead (exit 3): it then holds
 *                                         the trial's data, consistent, as after a commit. LIMIT (tests): stop after LIMIT writes
 *   dessert-bowrestore commit  DEV           keeps the trial's data: puts the live block 0 back (what dm-bow's state 2 does) (exit 0)
 *   dessert-bowrestore version               the sha256 of the source it was built from (tests refuse a stale usb/ binary)
 *
 * Built into usb/installer/bin/dessert-bowrestore (static, for stage0's busybox environment) by tools/build_bowrestore.sh.
 *
 * dm-bow (drivers/md/dm-bow.c, Documentation/device-mapper/dm-bow.txt) writes in place and, before overwriting a block that held
 * data at the start, copies it to a free (trimmed) block and appends (source, dest, size, crc32) to a log kept in block 0. The live
 * block 0 lives at log.sector0. A full log block is itself backed up, and a new log with sequence+1 starts, whose entry 0 is that
 * backup (source 0). Undoing is replaying every entry newest first, copying dest back to source; replaying entry 0 of log N puts
 * log N-1 back into block 0, and entry 0 of log 0 puts the original block 0 back.
 *
 * Like vold's cp_restoreCheckpoint (our own code; same on-disk format, same checksum rule): a first pass checks every entry's
 * crc32 without writing, reading each dest "as it will be" at that point of the replay (a relocation map); only then the second
 * pass writes. The replay can be cut (power) and simply run again: block 0 changes only at the end of a log, and no write of the
 * replay touches a block a later step still reads (a backup block is never the source of an older entry: it was free then).
 * Exit 2: usage or I/O error, nothing or not everything done (run again).
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define MAGIC 0x00574f42u
#define HDR 28u   /* magic u32, version u16, header_size u16, block_size u32, count u32, sequence u32, sector0 u64 */
#define ENT 24u   /* source u64, dest u64 (512-byte sectors), size u32 (bytes), checksum u32 */

static int fd = -1;
static uint32_t bs, spb;   /* block size, sectors per block */

static uint32_t le32(const unsigned char *p) { return p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24; }
static uint64_t le64(const unsigned char *p) { return le32(p) | (uint64_t)le32(p + 4) << 32; }

static uint32_t crc_table[256];
static void crc_init(void) {
    for (uint32_t i = 0; i < 256; i++) {
        uint32_t c = i;
        for (int k = 0; k < 8; k++) c = c & 1 ? (c >> 1) ^ 0xEDB88320u : c >> 1;
        crc_table[i] = c;
    }
}
/* the kernel's crc32() = crc32_le(seed, p, n): reflected, no pre/post inversion */
static uint32_t crc32_le(uint32_t c, const unsigned char *p, size_t n) {
    while (n--) c = (c >> 8) ^ crc_table[(c ^ *p++) & 0xff];
    return c;
}

static int rd(uint64_t off, void *b, size_t n) {
    for (size_t d = 0; d < n;) {
        ssize_t r = pread(fd, (char *)b + d, n - d, (off_t)(off + d));
        if (r <= 0) { fprintf(stderr, "read at %" PRIu64 ": %s\n", off + d, r ? strerror(errno) : "end of device"); return -1; }
        d += (size_t)r;
    }
    return 0;
}
static int wr(uint64_t off, const void *b, size_t n) {
    for (size_t d = 0; d < n;) {
        ssize_t r = pwrite(fd, (const char *)b + d, n - d, (off_t)(off + d));
        if (r <= 0) { fprintf(stderr, "write at %" PRIu64 ": %s\n", off + d, r ? strerror(errno) : "end of device"); return -1; }
        d += (size_t)r;
    }
    return 0;
}

/* ---- relocation map (validation pass): block -> the block its content will come from. Open addressing, grows. */
static uint64_t *mk, *mv;
static size_t mcap, mn;
#define EMPTY UINT64_MAX
static size_t slot(uint64_t k) { uint64_t h = k * 0x9E3779B97F4A7C15ull; return (size_t)(h >> 20) & (mcap - 1); }
static uint64_t mget(uint64_t k) {
    if (!mcap) return k;
    for (size_t i = slot(k);; i = (i + 1) & (mcap - 1)) {
        if (mk[i] == EMPTY) return k;
        if (mk[i] == k) return mv[i];
    }
}
static int mput(uint64_t k, uint64_t v);
static int mgrow(void) {
    size_t oc = mcap; uint64_t *ok = mk, *ov = mv;
    mcap = oc ? oc * 2 : 1 << 16;
    mk = malloc(mcap * 8); mv = malloc(mcap * 8);
    if (!mk || !mv) { fprintf(stderr, "out of memory\n"); return -1; }
    memset(mk, 0xff, mcap * 8);
    mn = 0;
    for (size_t i = 0; i < oc; i++) if (ok[i] != EMPTY) mput(ok[i], ov[i]);
    free(ok); free(ov);
    return 0;
}
static int mput(uint64_t k, uint64_t v) {
    if ((mn + 1) * 2 > mcap && mgrow()) return -1;
    for (size_t i = slot(k);; i = (i + 1) & (mcap - 1)) {
        if (mk[i] == EMPTY) { mk[i] = k; mv[i] = v; mn++; return 0; }
        if (mk[i] == k) { mv[i] = v; return 0; }
    }
}

/* n bytes from block 'blk' on, each block through the map when relocating */
static int rd_blocks(uint64_t blk, unsigned char *b, size_t n, int relocate) {
    for (size_t i = 0; i < n / bs; i++)
        if (rd((relocate ? mget(blk + i) : blk + i) * bs, b + i * bs, bs)) return -1;
    return 0;
}

struct log { uint32_t hsize, count, seq; uint64_t sector0; unsigned char *b; };

/* the log in (relocated) block 0; 0 ok, 1 no checkpoint, -1 error/corrupt */
static int read_log(struct log *l, int relocate, int first) {
    unsigned char h[512];
    if (first) {
        if (rd(0, h, sizeof h)) return -1;
        if (le32(h) != MAGIC) return 1;
        bs = le32(h + 8);
        if (bs < 512 || bs > 65536 || (bs & (bs - 1))) { fprintf(stderr, "bad block size %u\n", bs); return -1; }
        spb = bs / 512;
    }
    if (!l->b && !(l->b = malloc(bs))) return -1;
    if (rd_blocks(0, l->b, bs, relocate)) return -1;
    if (le32(l->b) != MAGIC) { fprintf(stderr, "block 0: no dm-bow log\n"); return -1; }
    l->hsize = le32(l->b + 4) >> 16;
    l->count = le32(l->b + 12);
    l->seq = le32(l->b + 16);
    l->sector0 = le64(l->b + 20);
    if (le32(l->b + 8) != bs || l->hsize < HDR || l->hsize > bs || l->count > (bs - l->hsize) / ENT) {
        fprintf(stderr, "log %u: bad header\n", l->seq); return -1;
    }
    return 0;
}

static unsigned char *buf;
static size_t bufn;

/* one pass over every log, newest entry first. validate: check crc32s, record relocations, write nothing. Returns 0, -1 */
static int pass(int validate, long limit, long *writes) {
    struct log l = {0};
    int r = read_log(&l, validate, 1);
    if (r) { free(l.b); return -1; }
    uint32_t top = l.seq;
    for (int64_t seq = top; seq >= 0; seq--) {
        if (seq != top && read_log(&l, validate, 0)) { free(l.b); return -1; }
        if (l.seq != (uint32_t)seq) { fprintf(stderr, "log %" PRId64 ": found sequence %u\n", seq, l.seq); free(l.b); return -1; }
        for (int64_t i = (int64_t)l.count - 1; i >= 0; i--) {
            const unsigned char *e = l.b + l.hsize + i * ENT;
            uint64_t src = le64(e), dst = le64(e + 8);
            uint32_t size = le32(e + 16), sum = le32(e + 20);
            if (!size || size % bs || src % spb || dst % spb) { fprintf(stderr, "log %u entry %" PRId64 ": misaligned\n", l.seq, i); free(l.b); return -1; }
            if (src == 0 && i != 0) {   /* block 0 is only ever the log: its backup is entry 0 */ fprintf(stderr, "log %u entry %" PRId64 ": block 0 out of place\n", l.seq, i); free(l.b); return -1; }
            if (size > bufn) { free(buf); bufn = size; if (!(buf = malloc(bufn))) { free(l.b); return -1; } }
            if (rd_blocks(dst / spb, buf, size, validate)) { free(l.b); return -1; }
            if (sum) {
                uint32_t c = (uint32_t)(src / spb);
                for (uint32_t k = 0; k < size; k += bs) c = crc32_le(c, buf + k, bs);
                if (c != sum) {
                    fprintf(stderr, "log %u entry %" PRId64 ": checksum differs (sector %" PRIu64 " <- %" PRIu64 ")\n", l.seq, i, src, dst);
                    free(l.b); return -1;
                }
            }
            if (validate) {
                for (uint32_t k = 0; k < size / bs; k++)
                    if (mput(src / spb + k, mget(dst / spb + k))) { free(l.b); return -1; }
            } else {
                if (limit >= 0 && *writes >= limit) { fprintf(stderr, "stopped after %ld writes (test limit)\n", *writes); free(l.b); return -2; }
                if (wr(src * 512, buf, size)) { free(l.b); return -1; }
                ++*writes;
                if (src == 0 && fsync(fd)) { perror("fsync"); free(l.b); return -1; }
            }
        }
    }
    free(l.b);
    return 0;
}

/* block 0 <- the live block 0 (log.sector0): the trial's data, as dm-bow's commit does */
static int roll_forward(void) {
    struct log l = {0};
    if (read_log(&l, 0, 1)) { free(l.b); return -1; }
    unsigned char *b = malloc(bs);
    int r = !b || l.sector0 % spb || rd(l.sector0 * 512, b, bs) || le32(b) == MAGIC || wr(0, b, bs) || fsync(fd) ? -1 : 0;
    free(b); free(l.b);
    return r;
}

#ifndef DESSERT_SRC_SHA
#define DESSERT_SRC_SHA "unknown"
#endif

int main(int argc, char **argv) {
    if (argc == 2 && !strcmp(argv[1], "version")) { puts("dessert-bowrestore " DESSERT_SRC_SHA); return 0; }
    if (argc < 3) { fprintf(stderr, "usage: dessert-bowrestore status|restore|commit DEV [LIMIT]\n"); return 2; }
    crc_init();
    const char *cmd = argv[1], *dev = argv[2];
    fd = open(dev, strcmp(cmd, "status") ? O_RDWR | O_SYNC : O_RDONLY);
    if (fd < 0) { fprintf(stderr, "%s: %s\n", dev, strerror(errno)); return 2; }
    struct log l = {0};
    int r = read_log(&l, 0, 1);
    if (r < 0) return 2;
    if (r == 1) { puts("none"); return 1; }
    printf("checkpoint seq=%u count=%u block=%u sector0=%" PRIu64 "\n", l.seq, l.count, bs, l.sector0);
    free(l.b);
    if (!strcmp(cmd, "status")) return 0;
    if (!strcmp(cmd, "commit")) {
        if (roll_forward()) { fprintf(stderr, "commit failed\n"); return 2; }
        puts("committed: the trial's data is kept");
        return 0;
    }
    if (strcmp(cmd, "restore")) { fprintf(stderr, "unknown command %s\n", cmd); return 2; }
    long writes = 0, limit = argc > 3 ? atol(argv[3]) : -1;
    if (pass(1, -1, &writes)) {
        fprintf(stderr, "the checkpoint log does not validate: keeping the trial's data instead\n");
        if (roll_forward()) { fprintf(stderr, "roll forward failed too\n"); return 2; }
        puts("rolled forward");
        return 3;
    }
    r = pass(0, limit, &writes);
    if (r) { fprintf(stderr, "restore stopped after %ld writes: run it again\n", writes); return 2; }
    if (fsync(fd)) { perror("fsync"); return 2; }
    printf("restored (%ld ranges)\n", writes);
    return 0;
}
