package org.dessert86.pccast;

import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;

/**
 * Finds and reads one QR code in a grey camera picture. It reads what QrEncoder writes (versions 1 to 6, level M, byte mode); any
 * other code gives null, as does a picture without one. Nothing is guessed: a text comes back only if its error correction agrees.
 */
public final class QrReader {
    private QrReader() {}

    /** @param grey one byte per pixel, rows of `stride` bytes */
    public static String read(byte[] grey, int width, int height, int stride) {
        boolean[] dark = threshold(grey, width, height, stride);
        List<double[]> f = finders(dark, width, height);
        // The best seen ones first; three of them form a code if they are about equally large and form a right angle.
        int n = Math.min(f.size(), 9);
        for (int a = 0; a < n; a++)
            for (int b = a + 1; b < n; b++)
                for (int c = b + 1; c < n; c++) {
                    String s = tryThree(dark, width, height, f.get(a), f.get(b), f.get(c));
                    if (s != null) return s;
                }
        return null;
    }

    /** Dark is what is darker than the mean of its surroundings, so a shadow or a bright screen edge does not matter. */
    private static boolean[] threshold(byte[] g, int w, int h, int stride) {
        int[] sum = new int[(w + 1) * (h + 1)];
        for (int y = 0; y < h; y++) {
            int row = 0;
            for (int x = 0; x < w; x++) {
                row += g[y * stride + x] & 255;
                sum[(y + 1) * (w + 1) + x + 1] = sum[y * (w + 1) + x + 1] + row;
            }
        }
        int r = Math.max(8, Math.min(w, h) / 12);
        boolean[] dark = new boolean[w * h];
        for (int y = 0; y < h; y++) {
            int y0 = Math.max(0, y - r), y1 = Math.min(h, y + r + 1);
            for (int x = 0; x < w; x++) {
                int x0 = Math.max(0, x - r), x1 = Math.min(w, x + r + 1);
                int s = sum[y1 * (w + 1) + x1] - sum[y0 * (w + 1) + x1] - sum[y1 * (w + 1) + x0] + sum[y0 * (w + 1) + x0];
                int area = (y1 - y0) * (x1 - x0);
                dark[y * w + x] = ((g[y * stride + x] & 255) + 6) * area < s;
            }
        }
        return dark;
    }

    /** Places where dark and light change 1:1:3:1:1 both across and down. Each is {x, y, module size, times seen}, most seen first. */
    private static List<double[]> finders(boolean[] d, int w, int h) {
        List<double[]> found = new ArrayList<>();
        for (int y = 0; y < h; y++) {
            int[] run = new int[5];
            int x = 0;
            while (x < w && !d[y * w + x]) x++;
            boolean colour = true;
            int count = 0, filled = 0;
            for (; x <= w; x++) {
                boolean v = x < w ? d[y * w + x] : !colour;
                if (v == colour) { count++; continue; }
                System.arraycopy(run, 1, run, 0, 4);
                run[4] = count; filled++;
                if (colour && filled >= 5 && isFinder(run)) {
                    double cx = x - run[4] - run[3] - run[2] / 2.0;
                    double[] v2 = check(d, w, h, (int) cx, y, false);
                    if (v2 != null) {
                        double[] h2 = check(d, w, h, (int) cx, (int) v2[0], true);
                        if (h2 != null) add(found, h2[0], v2[0], (h2[1] + v2[1]) / 2);
                    }
                }
                colour = v; count = 1;
            }
        }
        found.sort((p, q) -> Double.compare(q[3], p[3]));
        return found;
    }

    private static void add(List<double[]> found, double x, double y, double size) {
        for (double[] f : found) {
            if (Math.abs(f[0] - x) < 2.5 * f[2] && Math.abs(f[1] - y) < 2.5 * f[2] && Math.abs(f[2] - size) < f[2]) {
                double n = f[3];
                f[0] = (f[0] * n + x) / (n + 1); f[1] = (f[1] * n + y) / (n + 1); f[2] = (f[2] * n + size) / (n + 1); f[3]++;
                return;
            }
        }
        found.add(new double[] {x, y, size, 1});
    }

    private static boolean isFinder(int[] r) {
        int total = r[0] + r[1] + r[2] + r[3] + r[4];
        if (total < 10) return false;
        double m = total / 7.0, slack = m * 0.6;
        return Math.abs(r[0] - m) < slack && Math.abs(r[1] - m) < slack && Math.abs(r[2] - 3 * m) < 2 * slack
                && Math.abs(r[3] - m) < slack && Math.abs(r[4] - m) < slack;
    }

    /** Measures the five runs through (x, y) along a line; gives {centre, module size}, or null if it is no finder pattern. */
    private static double[] check(boolean[] d, int w, int h, int x, int y, boolean across) {
        if (x < 0 || y < 0 || x >= w || y >= h || !d[y * w + x]) return null;
        int at = across ? x : y, end = across ? w : h;
        int[] r = new int[5];
        int i = at;
        for (int k = 2; k >= 0; k--) while (i >= 0 && dark(d, w, x, y, i, across) == (k != 1)) { r[k]++; i--; }
        int j = at + 1;
        for (int k = 2; k < 5; k++) while (j < end && dark(d, w, x, y, j, across) == (k != 3)) { r[k]++; j++; }
        if (!isFinder(r)) return null;
        return new double[] {j - r[4] - r[3] - r[2] / 2.0, (r[0] + r[1] + r[2] + r[3] + r[4]) / 7.0};
    }

    private static boolean dark(boolean[] d, int w, int x, int y, int i, boolean across) {
        return across ? d[y * w + i] : d[i * w + x];
    }

    private static double dist(double[] a, double[] b) { return Math.hypot(a[0] - b[0], a[1] - b[1]); }

    private static String tryThree(boolean[] d, int w, int h, double[] a, double[] b, double[] c) {
        double big = Math.max(a[2], Math.max(b[2], c[2])), small = Math.min(a[2], Math.min(b[2], c[2]));
        if (big > small * 1.8) return null;
        double ab = dist(a, b), bc = dist(b, c), ac = dist(a, c);
        double[] corner, p, q;                 // the corner is opposite the longest side
        if (bc >= ab && bc >= ac) { corner = a; p = b; q = c; }
        else if (ac >= ab) { corner = b; p = a; q = c; }
        else { corner = c; p = a; q = b; }
        double side1 = dist(corner, p), side2 = dist(corner, q);
        if (Math.max(side1, side2) > 1.6 * Math.min(side1, side2)) return null;
        double turn = (p[0] - corner[0]) * (q[1] - corner[1]) - (p[1] - corner[1]) * (q[0] - corner[0]);
        if (Math.abs(turn) < 0.6 * side1 * side2) return null;
        double[] right = turn > 0 ? p : q, down = turn > 0 ? q : p;

        // A tilted pattern looks larger along the axes than it is; the closest versions are tried too.
        double slant = Math.abs(right[0] - corner[0]) / dist(corner, right);
        slant = Math.max(slant, Math.sqrt(1 - slant * slant));
        double modules = (side1 + side2) / 2 / ((a[2] + b[2] + c[2]) / 3 * slant) + 7;
        int guess = (int) Math.round((modules - 17) / 4);
        for (int step : new int[] {0, 1, -1, 2, -2}) {
            int v = guess + step;
            if (v < 1 || v > QrTables.MAX_VERSION) continue;
            String s = tryVersion(d, w, h, corner, right, down, v);
            if (s != null) return s;
        }
        return null;
    }

    private static String tryVersion(boolean[] d, int w, int h, double[] tl, double[] tr, double[] bl, int version) {
        int n = QrTables.size(version);
        double far = n - 3.5;
        double[] br = {tr[0] + bl[0] - tl[0], tr[1] + bl[1] - tl[1]};
        String s = sample(d, w, h, version, map(3.5, far, far, tl, tr, bl, br));
        if (s != null || version == 1) return s;
        // Seen at an angle the fourth corner lies elsewhere: look for the small square near it and use that one.
        double[] t = map(3.5, far, far, tl, tr, bl, br);
        double[] at = place(t, n - 6.5, n - 6.5), next = place(t, n - 5.5, n - 6.5);
        double m = Math.hypot(next[0] - at[0], next[1] - at[1]);
        List<double[]> squares = smallSquares(d, w, h, at, m);
        for (double[] sq : squares) {
            s = sample(d, w, h, version, map(3.5, far, n - 6.5, tl, tr, bl, sq));
            if (s != null) return s;
        }
        return null;
    }

    /** Dark spots of about one module with a light ring and a dark ring, near `at`, closest first. */
    private static List<double[]> smallSquares(boolean[] d, int w, int h, double[] at, double m) {
        List<double[]> out = new ArrayList<>();
        int reach = (int) Math.ceil(m * 7), step = Math.max(1, (int) (m / 4));
        for (int y = (int) at[1] - reach; y <= at[1] + reach; y += step) {
            for (int x = (int) at[0] - reach; x <= at[0] + reach; x += step) {
                int good = 0;
                for (int k = 0; k < 16; k++) {
                    double cos = Math.cos(k * Math.PI / 8), sin = Math.sin(k * Math.PI / 8);
                    if (!get(d, w, h, x + cos * m * 1.15, y + sin * m * 1.15)) good++;
                    if (get(d, w, h, x + cos * m * 2.1, y + sin * m * 2.1)) good++;
                }
                if (get(d, w, h, x, y) && good >= 27) out.add(new double[] {x, y, good - Math.hypot(x - at[0], y - at[1]) / m / 2});
            }
        }
        out.sort((p, q) -> Double.compare(q[2], p[2]));
        return out.size() > 12 ? out.subList(0, 12) : out;
    }

    private static boolean get(boolean[] d, int w, int h, double x, double y) {
        int i = (int) x, j = (int) y;
        return x >= 0 && y >= 0 && i < w && j < h && d[j * w + i];
    }

    /** The perspective that puts (near, near), (far, near), (near, far) and (fourth, fourth) of the code at these four pixels. */
    private static double[] map(double near, double far, double fourth, double[] tl, double[] tr, double[] bl, double[] br) {
        double[][] from = {{near, near}, {far, near}, {near, far}, {fourth, fourth}}, to = {tl, tr, bl, br};
        double[][] e = new double[8][9];
        for (int i = 0; i < 4; i++) {
            double x = from[i][0], y = from[i][1], u = to[i][0], v = to[i][1];
            e[2 * i] = new double[] {x, y, 1, 0, 0, 0, -u * x, -u * y, u};
            e[2 * i + 1] = new double[] {0, 0, 0, x, y, 1, -v * x, -v * y, v};
        }
        for (int c = 0; c < 8; c++) {
            int best = c;
            for (int r = c + 1; r < 8; r++) if (Math.abs(e[r][c]) > Math.abs(e[best][c])) best = r;
            double[] swap = e[c]; e[c] = e[best]; e[best] = swap;
            if (Math.abs(e[c][c]) < 1e-12) return new double[8];
            for (int r = 0; r < 8; r++) {
                if (r == c) continue;
                double f = e[r][c] / e[c][c];
                for (int k = c; k < 9; k++) e[r][k] -= f * e[c][k];
            }
        }
        double[] t = new double[8];
        for (int i = 0; i < 8; i++) t[i] = e[i][8] / e[i][i];
        return t;
    }

    private static double[] place(double[] t, double x, double y) {
        double z = t[6] * x + t[7] * y + 1;
        return new double[] {(t[0] * x + t[1] * y + t[2]) / z, (t[3] * x + t[4] * y + t[5]) / z};
    }

    private static String sample(boolean[] d, int w, int h, int version, double[] t) {
        int n = QrTables.size(version);
        boolean[][] m = new boolean[n][n];
        for (int y = 0; y < n; y++) {
            for (int x = 0; x < n; x++) {
                int votes = 0;
                for (int k = 0; k < 5; k++) {
                    double[] p = place(t, x + 0.5 + (k == 1 ? 0.2 : k == 2 ? -0.2 : 0), y + 0.5 + (k == 3 ? 0.2 : k == 4 ? -0.2 : 0));
                    if (get(d, w, h, p[0], p[1])) votes++;
                }
                m[y][x] = votes >= 3;
            }
        }
        return decode(m, version);
    }

    /** Text of a symbol, or null. Also used directly by the tests. */
    static String decode(boolean[][] m, int version) {
        int n = m.length, mask = -1;
        for (int copy = 0; copy < 2 && mask < 0; copy++) {
            int f = 0;
            for (int i = 0; i < 15; i++) {
                int[] p = QrTables.formatPlace(copy, i, n);
                if (m[p[1]][p[0]]) f |= 1 << i;
            }
            for (int k = 0; k < 8; k++) if (Integer.bitCount(f ^ QrTables.format(k)) <= 3) mask = k;
        }
        if (mask < 0) return null;
        int blocks = QrTables.blocks(version), dn = QrTables.dataBytes(version), en = QrTables.ecBytes(version);
        int[] words = new int[blocks * (dn + en)];
        int[][] path = QrTables.path(version);
        for (int i = 0; i < words.length * 8; i++) {
            int x = path[i][0], y = path[i][1];
            if (m[y][x] ^ QrTables.masked(mask, x, y)) words[i / 8] |= 128 >> i % 8;
        }
        int[] data = new int[blocks * dn];
        for (int b = 0; b < blocks; b++) {
            int[] block = new int[dn + en];
            for (int i = 0; i < block.length; i++) block[i] = words[i * blocks + b];
            if (!correct(block, en)) return null;
            System.arraycopy(block, 0, data, b * dn, dn);
        }
        if (data[0] >> 4 != 4) return null;
        int length = (data[0] & 15) << 4 | data[1] >> 4;
        if (length > data.length - 2) return null;
        byte[] text = new byte[length];
        for (int i = 0; i < length; i++) text[i] = (byte) ((data[i + 1] & 15) << 4 | data[i + 2] >> 4);
        return new String(text, StandardCharsets.UTF_8);
    }

    /** Reed-Solomon: repairs up to ec / 2 wrong bytes in place; false if there are more. */
    private static boolean correct(int[] block, int ec) {
        int[] s = syndromes(block, ec);
        if (s == null) return true;
        // Berlekamp-Massey: the shortest polynomial whose roots are the places of the errors.
        int[] c = new int[ec + 1], b = new int[ec + 1];
        c[0] = b[0] = 1;
        int len = 0, gap = 1, last = 1;
        for (int i = 0; i < ec; i++) {
            int delta = s[i];
            for (int j = 1; j <= len; j++) delta ^= QrTables.mul(c[j], s[i - j]);
            if (delta == 0) { gap++; continue; }
            int[] old = c.clone();
            int f = QrTables.mul(delta, QrTables.inverse(last));
            for (int j = gap; j <= ec; j++) c[j] ^= QrTables.mul(f, b[j - gap]);
            if (2 * len <= i) { len = i + 1 - len; b = old; last = delta; gap = 1; } else gap++;
        }
        if (len > ec / 2) return false;
        int[] omega = new int[ec];
        for (int i = 0; i < ec; i++) for (int j = 0; j <= i && j <= len; j++) omega[i] ^= QrTables.mul(c[j], s[i - j]);
        int fixed = 0;
        for (int place = 0; place < block.length; place++) {
            int x = QrTables.EXP[(255 - place) % 255];      // the inverse of this place's root
            if (eval(c, x) != 0) continue;
            int slope = 0;
            for (int j = 1; j <= len; j += 2) slope ^= QrTables.mul(c[j], power(x, j - 1));
            if (slope == 0) return false;
            int value = QrTables.mul(QrTables.EXP[place % 255], QrTables.mul(eval(omega, x), QrTables.inverse(slope)));
            block[block.length - 1 - place] ^= value;
            fixed++;
        }
        return fixed == len && syndromes(block, ec) == null;
    }

    /** Null if the block has no error. */
    private static int[] syndromes(int[] block, int ec) {
        int[] s = new int[ec];
        boolean bad = false;
        for (int i = 0; i < ec; i++) {
            int v = 0;
            for (int w : block) v = QrTables.mul(v, QrTables.EXP[i]) ^ w;
            s[i] = v;
            bad |= v != 0;
        }
        return bad ? s : null;
    }

    private static int eval(int[] p, int x) {
        int v = 0;
        for (int i = p.length - 1; i >= 0; i--) v = QrTables.mul(v, x) ^ p[i];
        return v;
    }

    private static int power(int x, int n) { return n == 0 ? 1 : QrTables.EXP[QrTables.LOG[x] * n % 255]; }
}
