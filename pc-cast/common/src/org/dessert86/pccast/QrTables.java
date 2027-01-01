package org.dessert86.pccast;

/**
 * What a QR code's writer and reader share: sizes, error correction groups, the function patterns and the finite field GF(256).
 * Versions 1 to 6 with error correction level M, which hold up to 106 bytes: far more than a pairing link needs.
 */
final class QrTables {
    private QrTables() {}

    static final int MAX_VERSION = 6;
    /** Per version: error correction bytes of a block, number of blocks, data bytes of a block (all blocks of level M here are equal). */
    private static final int[][] LEVEL_M = {null, {10, 1, 16}, {16, 1, 28}, {26, 1, 44}, {18, 2, 32}, {24, 2, 43}, {16, 4, 27}};

    static int size(int version) { return 17 + 4 * version; }
    static int ecBytes(int version) { return LEVEL_M[version][0]; }
    static int blocks(int version) { return LEVEL_M[version][1]; }
    static int dataBytes(int version) { return LEVEL_M[version][2]; }

    static final int[] EXP = new int[512];
    static final int[] LOG = new int[256];
    static {
        int x = 1;
        for (int i = 0; i < 255; i++) {
            EXP[i] = EXP[i + 255] = x;
            LOG[x] = i;
            x <<= 1;
            if (x > 255) x ^= 0x11D;
        }
    }
    static int mul(int a, int b) { return a == 0 || b == 0 ? 0 : EXP[LOG[a] + LOG[b]]; }
    static int inverse(int a) { return EXP[255 - LOG[a]]; }

    /** True where a module belongs to a finder, timing or alignment pattern or to the format bits, so it holds no data. */
    static boolean[][] reserved(int version) {
        int n = size(version);
        boolean[][] r = new boolean[n][n];
        for (int y = 0; y < n; y++) {
            for (int x = 0; x < n; x++) {
                r[y][x] = x == 6 || y == 6 || (x < 9 && y < 9) || (x >= n - 8 && y < 9) || (x < 9 && y >= n - 8)
                        || (version > 1 && Math.abs(x - (n - 7)) <= 2 && Math.abs(y - (n - 7)) <= 2);
            }
        }
        return r;
    }

    /** The order in which data bits lie in the symbol: two columns at a time from the right, up and down by turns. */
    static int[][] path(int version) {
        int n = size(version), count = 0;
        boolean[][] r = reserved(version);
        int[][] p = new int[n * n][];
        boolean up = true;
        for (int right = n - 1; right > 0; right -= 2) {
            if (right == 6) right = 5;
            for (int i = 0; i < n; i++) {
                int y = up ? n - 1 - i : i;
                for (int x = right; x > right - 2; x--) if (!r[y][x]) p[count++] = new int[] {x, y};
            }
            up = !up;
        }
        return java.util.Arrays.copyOf(p, count);
    }

    static boolean masked(int mask, int x, int y) {
        switch (mask) {
            case 0: return (x + y) % 2 == 0;
            case 1: return y % 2 == 0;
            case 2: return x % 3 == 0;
            case 3: return (x + y) % 3 == 0;
            case 4: return (y / 2 + x / 3) % 2 == 0;
            case 5: return x * y % 2 + x * y % 3 == 0;
            case 6: return (x * y % 2 + x * y % 3) % 2 == 0;
            default: return ((x + y) % 2 + x * y % 3) % 2 == 0;
        }
    }

    /** The 15 format bits for level M and this mask. */
    static int format(int mask) {
        int rest = mask;                       // level M is 00
        for (int i = 0; i < 10; i++) rest = (rest << 1) ^ ((rest >> 9) * 0x537);
        return (mask << 10 | rest) ^ 0x5412;
    }

    /** Where format bit i lies: copy 0 around the top left corner, copy 1 split between the two others. */
    static int[] formatPlace(int copy, int i, int n) {
        if (copy == 0) {
            if (i < 6) return new int[] {8, i};
            if (i < 8) return new int[] {8, i + 1};
            if (i == 8) return new int[] {7, 8};
            return new int[] {14 - i, 8};
        }
        return i < 8 ? new int[] {n - 1 - i, 8} : new int[] {8, n - 15 + i};
    }
}
