package org.dessert86.pccast;

import java.util.Random;

/** The QR code: written, turned into a camera picture (turned, tilted, blurred, unevenly lit) and read again; and the pairing link. */
public class QrTest {
    static int fails = 0;
    static void check(String m, boolean c) { System.out.println((c ? "ok - " : "FAIL: ") + m); if (!c) fails++; }

    static final int W = 800, H = 600;

    /** A picture of the code: `module` pixels per module, turned by `deg`, its right side smaller by `tilt`, with noise and a shadow. */
    static byte[] picture(boolean[][] m, double module, double deg, double tilt, double noise, boolean blur, long seed) {
        Random r = new Random(seed);
        int n = m.length;
        double a = Math.toRadians(deg), cos = Math.cos(a), sin = Math.sin(a);
        double[] g = new double[W * H];
        for (int y = 0; y < H; y++) {
            for (int x = 0; x < W; x++) {
                double light = 0;
                for (int s = 0; s < 4; s++) {
                    double px = x + (s & 1) * 0.5 - W / 2.0, py = y + (s >> 1) * 0.5 - H / 2.0;
                    double u = (px * cos + py * sin) / module, v = (-px * sin + py * cos) / module;
                    double z = 1 - tilt * u / n;            // further away on the right
                    u = u / z + n / 2.0; v = v / z + n / 2.0;
                    int i = (int) Math.floor(u), j = (int) Math.floor(v);
                    boolean in = i >= 0 && j >= 0 && i < n && j < n, white = i >= -4 && j >= -4 && i < n + 4 && j < n + 4;
                    light += in ? (m[j][i] ? 40 : 215) : white ? 215 : 30 + (i * 7 + j * 13 & 31);
                }
                g[y * W + x] = light / 4 * (0.6 + 0.4 * x / W) + r.nextGaussian() * noise;
            }
        }
        byte[] out = new byte[W * H];
        for (int y = 0; y < H; y++) {
            for (int x = 0; x < W; x++) {
                double v = g[y * W + x];
                if (blur && x > 0 && y > 0 && x < W - 1 && y < H - 1) {
                    v = 0;
                    for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) v += g[(y + j) * W + x + i] / 9;
                }
                out[y * W + x] = (byte) Math.max(0, Math.min(255, (int) v));
            }
        }
        return out;
    }

    public static void main(String[] args) throws Exception {
        String link = new Pairing("192.168.1.42", 7337, 482917).link();
        check("the link", link.equals("dessertcast://192.168.1.42:7337?c=482917"));
        boolean[][] code = QrEncoder.encode(link);
        check("the link fits into a small code (" + code.length + ")", code.length == 29);

        boolean all = true;
        Random r = new Random(1);
        for (int len = 0; len <= 106; len++) {
            StringBuilder s = new StringBuilder();
            for (int i = 0; i < len; i++) s.append((char) (33 + r.nextInt(94)));
            boolean[][] m = QrEncoder.encode(s.toString());
            all &= s.toString().equals(QrReader.decode(m, (m.length - 17) / 4));
        }
        check("every length from 0 to 106 comes back", all);
        boolean refused = false;
        try { QrEncoder.encode(new String(new char[107])); } catch (IllegalArgumentException e) { refused = true; }
        check("a longer text is refused", refused);

        int good = 0, wrong = 0;
        for (int t = 0; t < 200; t++) {
            boolean[][] m = new boolean[29][];
            for (int y = 0; y < 29; y++) m[y] = code[y].clone();
            for (int k = 0; k < 10; k++) { int x = 9 + r.nextInt(11), y = 9 + r.nextInt(11); m[y][x] = !m[y][x]; }
            String s = QrReader.decode(m, 3);
            if (link.equals(s)) good++; else if (s != null) wrong++;
        }
        check("ten damaged modules are repaired (" + good + " of 200), never misread", good == 200 && wrong == 0);
        wrong = 0;
        for (int t = 0; t < 2000; t++) {
            boolean[][] m = new boolean[29][];
            for (int y = 0; y < 29; y++) m[y] = code[y].clone();
            for (int k = 0; k < 250; k++) m[r.nextInt(29)][r.nextInt(29)] ^= true;
            String s = QrReader.decode(m, 3);
            if (s != null && !s.equals(link)) wrong++;
        }
        check("a ruined code is not read as something else", wrong == 0);

        int turned = 0, tilted = 0, n = 0;
        for (int deg = 0; deg < 360; deg += 15, n++) {
            if (link.equals(QrReader.read(picture(code, 9, deg, 0, 4, true, deg), W, H, W))) turned++;
            if (link.equals(QrReader.read(picture(code, 10, deg, 0.25, 4, true, deg), W, H, W))) tilted++;
        }
        check("read at every angle (" + turned + " of " + n + ")", turned == n);
        check("read when seen from the side (" + tilted + " of " + n + ")", tilted >= n - 1);
        for (double size : new double[] {4, 6, 14}) check("read at " + size + " pixels a module", link.equals(QrReader.read(picture(code, size, 7, 0.05, 4, false, 3), W, H, W)));
        check("longest address", QrReader.read(picture(QrEncoder.encode(new Pairing("255.255.255.255", 65535, 999999).link()), 8, 3, 0, 4, true, 1), W, H, W) != null);

        byte[] noise = new byte[W * H];
        boolean none = true;
        long start = System.nanoTime();
        for (int t = 0; t < 20; t++) { r.nextBytes(noise); none &= QrReader.read(noise, W, H, W) == null; }
        check("nothing is read from noise", none);
        check("a picture takes less than 100 ms (" + (System.nanoTime() - start) / 20000000 + ")", System.nanoTime() - start < 2000000000L);
        if (args.length > 0) write(args[0], code);

        Pairing p = Pairing.parseLink(link);
        check("the link is understood", p != null && p.host.equals("192.168.1.42") && p.port == 7337 && p.code == 482917);
        check("a code that starts with zeros", Pairing.parseLink("dessertcast://10.0.0.2:8000?c=000042").code == 42 && Pairing.digits(42).equals("000042"));
        for (String bad : new String[] {null, "", "https://example.com/?c=123456", "dessertcast://10.0.0.2:8000", "dessertcast://10.0.0.2:8000?c=12345",
                "dessertcast://10.0.0.2:8000?c=12345a", "dessertcast://10.0.0:8000?c=123456", "dessertcast://10.0.0.256?c=123456", "dessertcast://10.0.0.2:99999?c=123456",
                "dessertcast://10.0.0.2:22?c=123456", "dessertcast://?c=123456", "dessertcast://a b:8000?c=123456"})
            check("refused: " + bad, Pairing.parseLink(bad) == null);
        check("an address alone gets the usual port", Pairing.parseAddress(" 10.0.0.2 ").port == Proto.DEFAULT_PORT);
        check("a typed code with a space", Pairing.parseCode("482 917") == 482917);

        System.out.println(fails == 0 ? "PCCAST_QR_TEST_PASS" : "PCCAST_QR_TEST_FAIL " + fails);
        if (fails != 0) System.exit(1);
    }

    /** The code as a picture file, to hold it in front of another reader. */
    static void write(String file, boolean[][] m) throws Exception {
        int n = (m.length + 8) * 8;
        StringBuilder s = new StringBuilder("P2\n" + n + " " + n + "\n255\n");
        for (int y = 0; y < n; y++) for (int x = 0; x < n; x++) {
            int i = x / 8 - 4, j = y / 8 - 4;
            s.append(i >= 0 && j >= 0 && i < m.length && j < m.length && m[j][i] ? "0\n" : "255\n");
        }
        java.nio.file.Files.write(java.nio.file.Paths.get(file), s.toString().getBytes("US-ASCII"));
    }
}
