package org.dessert86.pccast;

import java.nio.charset.StandardCharsets;

/** Writes a short text as a QR code (byte mode, error correction level M). Modules are [row][column], true is dark. */
public final class QrEncoder {
    private QrEncoder() {}

    public static boolean[][] encode(String text) {
        byte[] bytes = text.getBytes(StandardCharsets.UTF_8);
        int version = 1;
        while (QrTables.blocks(version) * QrTables.dataBytes(version) - 2 < bytes.length) {
            if (++version > QrTables.MAX_VERSION) throw new IllegalArgumentException("too long for a QR code: " + bytes.length);
        }
        int[] words = interleave(version, dataWords(version, bytes));
        boolean[][] best = null;
        int lowest = Integer.MAX_VALUE;
        for (int mask = 0; mask < 8; mask++) {
            boolean[][] m = draw(version, words, mask);
            int p = penalty(m);
            if (p < lowest) { lowest = p; best = m; }
        }
        return best;
    }

    /** Mode, length, the text, a terminator, then the two filler bytes by turns. */
    private static int[] dataWords(int version, byte[] bytes) {
        int[] w = new int[QrTables.blocks(version) * QrTables.dataBytes(version)];
        int[] half = new int[w.length * 2];
        int at = 0;
        half[at++] = 4;
        half[at++] = bytes.length >> 4; half[at++] = bytes.length & 15;
        for (byte b : bytes) { half[at++] = (b >> 4) & 15; half[at++] = b & 15; }
        at++;                                  // the terminator: four zero bits, which also end on a byte
        for (int i = 0; i < w.length; i++) w[i] = half[2 * i] << 4 | half[2 * i + 1];
        for (int i = at / 2, n = 0; i < w.length; i++, n++) w[i] = n % 2 == 0 ? 0xEC : 0x11;
        return w;
    }

    private static int[] interleave(int version, int[] data) {
        int blocks = QrTables.blocks(version), d = QrTables.dataBytes(version), e = QrTables.ecBytes(version);
        int[] out = new int[blocks * (d + e)];
        for (int b = 0; b < blocks; b++) {
            int[] block = java.util.Arrays.copyOfRange(data, b * d, b * d + d);
            int[] ec = errorCorrection(block, e);
            for (int i = 0; i < d; i++) out[i * blocks + b] = block[i];
            for (int i = 0; i < e; i++) out[d * blocks + i * blocks + b] = ec[i];
        }
        return out;
    }

    /** The remainder of the data, as a polynomial, divided by (x - 1)(x - 2)(x - 4)... */
    private static int[] errorCorrection(int[] data, int count) {
        int[] g = new int[count + 1];
        g[0] = 1;
        for (int i = 0; i < count; i++) {
            for (int j = i + 1; j > 0; j--) g[j] ^= QrTables.mul(g[j - 1], QrTables.EXP[i]);
        }
        int[] r = new int[count];
        for (int v : data) {
            int f = v ^ r[0];
            System.arraycopy(r, 1, r, 0, count - 1);
            r[count - 1] = 0;
            for (int j = 0; j < count; j++) r[j] ^= QrTables.mul(g[j + 1], f);
        }
        return r;
    }

    private static boolean[][] draw(int version, int[] words, int mask) {
        int n = QrTables.size(version);
        boolean[][] m = new boolean[n][n];
        for (int i = 0; i < n; i++) m[6][i] = m[i][6] = i % 2 == 0;
        square(m, 3, 3); square(m, n - 4, 3); square(m, 3, n - 4);
        if (version > 1) {
            for (int y = -2; y <= 2; y++)
                for (int x = -2; x <= 2; x++) m[n - 7 + y][n - 7 + x] = Math.max(Math.abs(x), Math.abs(y)) != 1;
        }
        int f = QrTables.format(mask);
        for (int copy = 0; copy < 2; copy++) {
            for (int i = 0; i < 15; i++) {
                int[] p = QrTables.formatPlace(copy, i, n);
                m[p[1]][p[0]] = (f >> i & 1) == 1;
            }
        }
        m[n - 8][8] = true;
        int[][] path = QrTables.path(version);
        for (int i = 0; i < path.length; i++) {
            int x = path[i][0], y = path[i][1];
            boolean bit = i < words.length * 8 && (words[i / 8] >> (7 - i % 8) & 1) == 1;
            m[y][x] = bit ^ QrTables.masked(mask, x, y);
        }
        return m;
    }

    /** A finder pattern around its centre, with the light border inside the symbol. */
    private static void square(boolean[][] m, int cx, int cy) {
        for (int y = -4; y <= 4; y++) {
            for (int x = -4; x <= 4; x++) {
                if (cy + y < 0 || cx + x < 0 || cy + y >= m.length || cx + x >= m.length) continue;
                int d = Math.max(Math.abs(x), Math.abs(y));
                m[cy + y][cx + x] = d != 2 && d != 4;
            }
        }
    }

    /** How hard a symbol is to read, by the four rules of the standard: runs, blocks, false finders and too much of one colour. */
    private static int penalty(boolean[][] m) {
        int n = m.length, sum = 0, dark = 0;
        for (int pass = 0; pass < 2; pass++) {
            for (int a = 0; a < n; a++) {
                int run = 0, last = 0;
                for (int b = 0; b < n; b++) {
                    boolean v = pass == 0 ? m[a][b] : m[b][a];
                    run = b > 0 && v == (last & 1) > 0 ? run + 1 : 1;
                    if (run == 5) sum += 3; else if (run > 5) sum++;
                    last = (last << 1 | (v ? 1 : 0)) & 0x7FF;
                    if (b >= 10 && (last == 0x5D0 || last == 0x05D)) sum += 40;
                }
            }
        }
        for (int y = 0; y < n; y++) {
            for (int x = 0; x < n; x++) {
                if (m[y][x]) dark++;
                if (y > 0 && x > 0 && m[y][x] == m[y - 1][x] && m[y][x] == m[y][x - 1] && m[y][x] == m[y - 1][x - 1]) sum += 3;
            }
        }
        return sum + Math.abs(dark * 20 - n * n * 10) / (n * n) * 10;
    }
}
