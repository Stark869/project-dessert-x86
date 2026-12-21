import java.awt.*;
import java.awt.geom.*;
import java.awt.image.BufferedImage;
import java.io.File;
import java.util.*;
import java.util.List;
import javax.imageio.ImageIO;

/**
 * Draws the banners of the two Linux apps and Dessert Game Bar in the style of the Updater's (updater-app/res/drawable-nodpi/dessert_header.jpg):
 * a cream canvas, pastel blobs with line-art icons in a darker shade of the blob's colour, sparkles and dots, and
 * "Project Dessert" with a lowercase subtitle in the middle. 1344x756 like the Updater's; the apps crop it to a wide strip
 * (aspect 3.8 or 2.3, centre crop), so the text and the side tiles sit in the middle band.
 * Usage: java tools/banners/LinuxBanners.java OUTDIR [FONTDIR]  (FONTDIR holds segoeuib.ttf and segoeui.ttf; default Windows' fonts)
 */
public class LinuxBanners {
    static final int W = 1344, H = 756;
    static Color BG, INK;
    // blob fill, line colour; the tile keys (mint, teal, lav, pink, peach, deep) are slots that each banner fills with its own
    // pastel palette: Dessert Linux cool (sky, periwinkle, aqua, lilac, lemon, slate), Dessert Linux apps warm (strawberry,
    // apricot, lemon, pistachio, lilac, coral). Each has its own pale ground (ice blue, blush) and the Toolbox banner's soft fills.
    static final Map<String, Color[]> PAL = new HashMap<>();

    static void palette(int bg, int ink, int... c) {   // c: fill, line for mint, teal, lav, pink, peach, deep
        BG = new Color(bg);
        INK = new Color(ink);
        String[] keys = {"mint", "teal", "lav", "pink", "peach", "deep"};
        for (int i = 0; i < keys.length; i++) PAL.put(keys[i], new Color[] {new Color(c[2 * i]), new Color(c[2 * i + 1])});
    }

    static Graphics2D g;
    static Color line, light;
    static float px;   // 1 output pixel in icon units

    record Tile(double x, double y, double size, double rot, String pal, String icon) {}

    public static void main(String[] a) throws Exception {
        File out = new File(a[0]);
        String fd = a.length > 1 ? a[1] : "/mnt/c/Windows/Fonts";
        Font bold = Font.createFont(Font.TRUETYPE_FONT, new File(fd, "segoeuib.ttf"));
        Font reg = Font.createFont(Font.TRUETYPE_FONT, new File(fd, "segoeui.ttf"));
        palette(0xEBF2F8, 0x17263A,
                0xCDEDE6, 0x2E7366,    // aqua
                0xD5E6F5, 0x3D6A90,    // sky
                0xDCDFF7, 0x525C9E,    // periwinkle
                0xEADDF4, 0x77539A,    // lilac
                0xF5EEC6, 0x8A7628,    // lemon
                0xD2DBE7, 0x384A60);   // slate
        draw(new File(out, "dessert_linux_header.png"), "linux", bold, reg, List.of(
                new Tile(118, 128, 165, -6, "mint", "terminal"), new Tile(325, 118, 150, 5, "lav", "penguin"),
                new Tile(560, 112, 140, -4, "peach", "cupcake"), new Tile(782, 122, 150, 6, "teal", "package"),
                new Tile(1000, 112, 150, -5, "pink", "donut"), new Tile(1215, 130, 165, 4, "lav", "containers"),
                new Tile(430, 258, 105, 10, "teal", "gear"), new Tile(915, 250, 100, -8, "peach", "lollipop"),
                new Tile(112, 330, 160, 5, "deep", "server"), new Tile(1225, 335, 160, -5, "mint", "cloud"),
                new Tile(158, 495, 150, -7, "pink", "icecream"), new Tile(1112, 500, 150, 6, "lav", "keyboard"),
                new Tile(452, 540, 105, -6, "mint", "sparkchip"), new Tile(105, 645, 150, 4, "teal", "folder"),
                new Tile(330, 650, 150, -5, "peach", "editor"), new Tile(565, 648, 140, 5, "lav", "cupcake2"),
                new Tile(790, 655, 145, -4, "mint", "package2"), new Tile(1000, 650, 150, 5, "pink", "terminal2"),
                new Tile(1232, 652, 150, -6, "deep", "penguin2")));
        palette(0xFBEEE8, 0x2E1F2A,
                0xE0EDCB, 0x5B7833,    // pistachio
                0xF7ECBF, 0x8C7522,    // lemon
                0xEFDDF1, 0x834E8E,    // lilac
                0xFBD6DC, 0xAE4C5F,    // strawberry
                0xFCE1C9, 0xAD6731,    // apricot
                0xF9D2C6, 0xB0523B);   // coral
        draw(new File(out, "dessert_linux_apps_header.png"), "linux apps", bold, reg, List.of(
                new Tile(118, 128, 165, -6, "lav", "window"), new Tile(325, 118, 150, 5, "pink", "macaron"),
                new Tile(560, 112, 140, -4, "mint", "palette"), new Tile(782, 122, 150, 6, "peach", "cake"),
                new Tile(1000, 112, 150, -5, "teal", "globe"), new Tile(1215, 130, 165, 4, "pink", "music"),
                new Tile(430, 258, 105, 10, "lav", "candy"), new Tile(915, 250, 100, -8, "mint", "lollipop"),
                new Tile(112, 330, 160, 5, "teal", "editor"), new Tile(1225, 335, 160, -5, "lav", "picture"),
                new Tile(158, 495, 150, -7, "peach", "popsicle"), new Tile(1112, 500, 150, 6, "deep", "calculator"),
                new Tile(452, 540, 105, -6, "pink", "sparkchip"), new Tile(105, 645, 150, 4, "mint", "window2"),
                new Tile(330, 650, 150, -5, "teal", "cupcake2"), new Tile(565, 648, 140, 5, "peach", "chat"),
                new Tile(790, 655, 145, -4, "lav", "donut"), new Tile(1000, 650, 150, 5, "mint", "picture"),
                new Tile(1232, 652, 150, -6, "pink", "icecream")));
        // Dessert Game Bar: a pastel teal ground, every tile in a teal, mint or sea-green shade so the icons belong to it.
        palette(0xD9EEEA, 0x0F2A28,
                0xC4E6DC, 0x2F6B5A,    // mint
                0xB5DDDA, 0x2A6663,    // teal
                0xC2DFE6, 0x2F6474,    // sea blue
                0xCFE8D2, 0x3E6E48,    // sage
                0xB9E2D0, 0x2E6650,    // seafoam
                0xA9D3CD, 0x1F504B);   // deep teal
        draw(new File(out, "gamebar_header.png"), "game bar", bold, reg, List.of(
                new Tile(118, 128, 165, -6, "mint", "keyboard"), new Tile(325, 118, 150, 5, "pink", "donut"),
                new Tile(560, 112, 140, -4, "teal", "sparkchip"), new Tile(782, 122, 150, 6, "peach", "cake"),
                new Tile(1000, 112, 150, -5, "lav", "picture"), new Tile(1215, 130, 165, 4, "mint", "lollipop"),
                new Tile(430, 258, 105, 10, "deep", "candy"), new Tile(915, 250, 100, -8, "teal", "gear"),
                new Tile(112, 330, 160, 5, "lav", "window"), new Tile(1225, 335, 160, -5, "peach", "cupcake"),
                new Tile(158, 495, 150, -7, "teal", "icecream"), new Tile(1112, 500, 150, 6, "deep", "keyboardsmall"),
                new Tile(452, 540, 105, -6, "mint", "sparkchip"), new Tile(105, 645, 150, 4, "pink", "macaron"),
                new Tile(330, 650, 150, -5, "lav", "keyboard"), new Tile(565, 648, 140, 5, "peach", "popsicle"),
                new Tile(790, 655, 145, -4, "mint", "picture"), new Tile(1000, 650, 150, 5, "teal", "cupcake2"),
                new Tile(1232, 652, 150, -6, "pink", "donut")));
    }

    static void draw(File f, String sub, Font bold, Font reg, List<Tile> tiles) throws Exception {
        BufferedImage im = new BufferedImage(W, H, BufferedImage.TYPE_INT_RGB);
        g = im.createGraphics();
        g.setRenderingHint(RenderingHints.KEY_ANTIALIASING, RenderingHints.VALUE_ANTIALIAS_ON);
        g.setRenderingHint(RenderingHints.KEY_STROKE_CONTROL, RenderingHints.VALUE_STROKE_PURE);
        g.setRenderingHint(RenderingHints.KEY_TEXT_ANTIALIASING, RenderingHints.VALUE_TEXT_ANTIALIAS_ON);
        g.setRenderingHint(RenderingHints.KEY_FRACTIONALMETRICS, RenderingHints.VALUE_FRACTIONALMETRICS_ON);
        g.setColor(BG);
        g.fillRect(0, 0, W, H);
        Random r = new Random(sub.hashCode());
        decor(r, tiles);
        for (Tile t : tiles) tile(t, r);
        text("Project Dessert", bold.deriveFont(Font.PLAIN, 112f), 412);
        text(sub, reg.deriveFont(Font.PLAIN, 56f), 500);
        g.dispose();
        ImageIO.write(im, "png", f);
        System.out.println("wrote " + f);
    }

    static void text(String s, Font font, int baseline) {
        g.setFont(font);
        FontMetrics fm = g.getFontMetrics();
        g.setColor(INK);
        g.drawString(s, (W - fm.stringWidth(s)) / 2f, baseline);
    }

    // ------------------------------------------------------------------ background decoration
    static boolean free(double x, double y, List<Tile> tiles, double pad) {
        if (x > 250 && x < 1095 && y > 300 && y < 520) return false;            // the text
        if (Math.hypot(x - 672, y - 262) < 50) return false;                    // the centre burst
        for (Tile t : tiles) if (Math.hypot(x - t.x, y - t.y) < t.size * 0.62 + pad) return false;
        return x > 20 && x < W - 20 && y > 20 && y < H - 20;
    }

    static void decor(Random r, List<Tile> tiles) {
        String[] keys = {"mint", "teal", "lav", "pink", "peach"};
        int placed = 0;
        for (int i = 0; i < 4000 && placed < 32; i++) {
            double x = r.nextDouble() * W, y = r.nextDouble() * H;
            if (!free(x, y, tiles, 18)) continue;
            Color c = PAL.get(keys[r.nextInt(keys.length)])[1];
            g.setColor(new Color(c.getRed(), c.getGreen(), c.getBlue(), 150));
            g.setStroke(new BasicStroke(2.2f, BasicStroke.CAP_ROUND, BasicStroke.JOIN_ROUND));
            int kind = r.nextInt(10);
            if (kind < 4) sparkle(x, y, 7 + r.nextDouble() * 8);
            else if (kind < 6) g.draw(new Ellipse2D.Double(x - 4, y - 4, 8, 8));
            else if (kind < 8) dots(x, y, 2 + r.nextInt(3), 1 + r.nextInt(3));
            else if (kind < 9) { g.draw(new Line2D.Double(x - 14, y, x + 14, y)); g.draw(new Line2D.Double(x - 8, y + 8, x + 18, y + 8)); }
            else wave(x, y);
            placed++;
        }
        // the centre sparkle burst, as in the Updater's banner
        g.setColor(PAL.get("teal")[1]);
        g.setStroke(new BasicStroke(2.4f, BasicStroke.CAP_ROUND, BasicStroke.JOIN_ROUND));
        for (int i = 0; i < 8; i++) {
            double an = i * Math.PI / 4;
            g.draw(new Line2D.Double(672 + Math.cos(an) * 10, 262 + Math.sin(an) * 10, 672 + Math.cos(an) * 22, 262 + Math.sin(an) * 22));
        }
    }

    static void sparkle(double x, double y, double s) {
        Path2D p = new Path2D.Double();
        p.moveTo(x, y - s);
        p.quadTo(x, y, x + s, y);
        p.quadTo(x, y, x, y + s);
        p.quadTo(x, y, x - s, y);
        p.quadTo(x, y, x, y - s);
        g.draw(p);
    }

    static void dots(double x, double y, int cols, int rows) {
        for (int i = 0; i < cols; i++) for (int j = 0; j < rows; j++) g.fill(new Ellipse2D.Double(x + i * 11 - 2.5, y + j * 11 - 2.5, 5, 5));
    }

    static void wave(double x, double y) {
        Path2D p = new Path2D.Double();
        p.moveTo(x - 18, y);
        p.curveTo(x - 9, y - 8, x - 3, y + 8, x + 6, y);
        p.curveTo(x + 12, y - 6, x + 15, y - 2, x + 20, y);
        g.draw(p);
    }

    // ------------------------------------------------------------------ a tile: blob + icon
    static void tile(Tile t, Random r) {
        Color[] c = PAL.get(t.pal);
        // organic blob: a rounded square whose 12 control radii vary a little, smoothed with Catmull-Rom
        int n = 12;
        double[][] pts = new double[n][2];
        for (int i = 0; i < n; i++) {
            double an = i * 2 * Math.PI / n + Math.toRadians(t.rot);
            double sq = Math.pow(Math.abs(Math.cos(an)), 2.6) + Math.pow(Math.abs(Math.sin(an)), 2.6);
            double rad = t.size / 2 / Math.pow(sq, 1 / 2.6) * (0.92 + r.nextDouble() * 0.1);
            pts[i][0] = t.x + Math.cos(an) * rad;
            pts[i][1] = t.y + Math.sin(an) * rad;
        }
        Path2D blob = new Path2D.Double();
        blob.moveTo(pts[0][0], pts[0][1]);
        for (int i = 0; i < n; i++) {
            double[] p0 = pts[(i - 1 + n) % n], p1 = pts[i], p2 = pts[(i + 1) % n], p3 = pts[(i + 2) % n];
            blob.curveTo(p1[0] + (p2[0] - p0[0]) / 6, p1[1] + (p2[1] - p0[1]) / 6, p2[0] - (p3[0] - p1[0]) / 6, p2[1] - (p3[1] - p1[1]) / 6, p2[0], p2[1]);
        }
        g.setColor(new Color(c[0].getRed(), c[0].getGreen(), c[0].getBlue(), 215));
        g.fill(blob);
        line = c[1];
        light = mix(c[0], Color.WHITE, 0.45);
        AffineTransform keep = g.getTransform();
        double s = t.size / 100 * 0.86;
        g.translate(t.x, t.y);
        g.rotate(Math.toRadians(t.rot * 0.6));
        g.scale(s, s);
        px = (float) (1 / s);
        g.setStroke(new BasicStroke(4.6f * px, BasicStroke.CAP_ROUND, BasicStroke.JOIN_ROUND));
        icon(t.icon);
        g.setTransform(keep);
    }

    static Color mix(Color a, Color b, double f) {
        return new Color((int) (a.getRed() + (b.getRed() - a.getRed()) * f), (int) (a.getGreen() + (b.getGreen() - a.getGreen()) * f),
                (int) (a.getBlue() + (b.getBlue() - a.getBlue()) * f));
    }

    // ------------------------------------------------------------------ drawing helpers (icon units: -50..50)
    static void fs(Shape sh) { g.setColor(light); g.fill(sh); g.setColor(line); g.draw(sh); }   // filled light, outlined
    static void st(Shape sh) { g.setColor(line); g.draw(sh); }
    static void ln(double x1, double y1, double x2, double y2) { st(new Line2D.Double(x1, y1, x2, y2)); }
    static void dot(double x, double y, double r) { g.setColor(line); g.fill(new Ellipse2D.Double(x - r, y - r, 2 * r, 2 * r)); }
    static Shape rr(double x, double y, double w, double h, double r) { return new RoundRectangle2D.Double(x, y, w, h, 2 * r, 2 * r); }
    static Shape el(double cx, double cy, double rx, double ry) { return new Ellipse2D.Double(cx - rx, cy - ry, 2 * rx, 2 * ry); }
    static Path2D poly(double... p) {
        Path2D q = new Path2D.Double();
        q.moveTo(p[0], p[1]);
        for (int i = 2; i < p.length; i += 2) q.lineTo(p[i], p[i + 1]);
        q.closePath();
        return q;
    }
    static void thin() { g.setStroke(new BasicStroke(3.2f * px, BasicStroke.CAP_ROUND, BasicStroke.JOIN_ROUND)); }
    static void thick() { g.setStroke(new BasicStroke(4.6f * px, BasicStroke.CAP_ROUND, BasicStroke.JOIN_ROUND)); }

    // ------------------------------------------------------------------ icons
    static void icon(String name) {
        switch (name) {
            case "terminal", "terminal2" -> {
                fs(rr(-44, -34, 88, 68, 10));
                ln(-44, -20, 44, -20);
                dot(-34, -27, 2.6); dot(-25, -27, 2.6); dot(-16, -27, 2.6);
                Path2D p = new Path2D.Double(); p.moveTo(-30, -6); p.lineTo(-17, 4); p.lineTo(-30, 14); st(p);
                ln(-8, 16, 14, 16);
                if (name.equals("terminal2")) { thin(); ln(-30, 26, 8, 26); thick(); }
            }
            case "penguin", "penguin2" -> {
                fs(el(0, 2, 27, 40));
                g.setColor(Color.WHITE); g.fill(el(0, 10, 17, 28)); st(el(0, 10, 17, 28));
                dot(-8, -20, 3); dot(8, -20, 3);
                fs(poly(-7, -11, 7, -11, 0, -3));
                Path2D l = new Path2D.Double(); l.moveTo(-25, -4); l.quadTo(-40, 12, -30, 26); st(l);
                Path2D rgt = new Path2D.Double(); rgt.moveTo(25, -4); rgt.quadTo(40, 12, 30, 26); st(rgt);
                fs(el(-11, 43, 9, 4.5)); fs(el(11, 43, 9, 4.5));
                if (name.equals("penguin2")) { st(new Arc2D.Double(-12, -48, 24, 16, 0, 180, Arc2D.OPEN)); }
            }
            case "package", "package2" -> {
                fs(poly(0, -40, 38, -20, 38, 22, 0, 42, -38, 22, -38, -20));
                Path2D p = new Path2D.Double(); p.moveTo(-38, -20); p.lineTo(0, 0); p.lineTo(38, -20); st(p);
                ln(0, 0, 0, 42);
                thin(); ln(-19, -30, 19, -10);
                if (name.equals("package2")) { ln(14, 14, 26, 8); ln(14, 22, 26, 16); }
                thick();
            }
            case "containers" -> {
                for (int i = 0; i < 3; i++) {
                    double y = -38 + i * 26;
                    fs(rr(-40, y, 80, 22, 4));
                    thin();
                    for (int k = -28; k <= 28; k += 10) ln(k, y + 5, k, y + 17);
                    thick();
                }
            }
            case "gear" -> {
                Area a = new Area(el(0, 0, 30, 30));
                for (int i = 0; i < 8; i++) {
                    AffineTransform t = AffineTransform.getRotateInstance(i * Math.PI / 4);
                    a.add(new Area(t.createTransformedShape(new RoundRectangle2D.Double(-8, -42, 16, 18, 5, 5))));
                }
                a.subtract(new Area(el(0, 0, 12, 12)));
                fs(a);
            }
            case "server" -> {
                for (int i = 0; i < 3; i++) {
                    double y = -40 + i * 27;
                    fs(rr(-38, y, 76, 23, 6));
                    dot(-26, y + 11.5, 3); dot(-16, y + 11.5, 3);
                    thin(); ln(4, y + 11.5, 28, y + 11.5); thick();
                }
            }
            case "cloud" -> {
                Area a = new Area(el(-16, 4, 22, 20));
                a.add(new Area(el(8, -6, 24, 24)));
                a.add(new Area(el(26, 8, 18, 16)));
                a.add(new Area(rr(-34, 4, 76, 20, 10)));
                fs(a);
                ln(4, -8, 4, 22);
                Path2D p = new Path2D.Double(); p.moveTo(-6, 13); p.lineTo(4, 23); p.lineTo(14, 13); st(p);
            }
            case "keyboard", "keyboardsmall" -> {
                fs(rr(-46, -26, 92, 52, 8));
                thin();
                for (int row = 0; row < 3; row++)
                    for (int col = 0; col < 7; col++) {
                        double x = -38 + col * 11 + (row == 1 ? 4 : 0), y = -17 + row * 11;
                        if (row == 2 && col > 0 && col < 6) continue;
                        st(rr(x, y, 7, 7, 1.5));
                    }
                ln(-24, 13, 24, 13);
                thick();
            }
            case "folder" -> {
                Path2D p = new Path2D.Double();
                p.moveTo(-44, -26); p.lineTo(-14, -26); p.lineTo(-6, -16); p.lineTo(44, -16); p.lineTo(44, 32); p.lineTo(-44, 32); p.closePath();
                fs(p);
                ln(-44, -6, 44, -6);
            }
            case "cupcake", "cupcake2" -> {
                fs(poly(-30, 2, 30, 2, 22, 42, -22, 42));
                thin(); for (int k = -16; k <= 16; k += 8) ln(k * 1.15, 6, k * 0.85, 38); thick();
                Path2D f = new Path2D.Double();
                f.moveTo(-34, 4); f.curveTo(-44, -10, -28, -22, -18, -18); f.curveTo(-18, -34, 6, -38, 8, -24);
                f.curveTo(26, -30, 40, -12, 34, 4); f.closePath();
                fs(f);
                Path2D sw = new Path2D.Double(); sw.moveTo(-22, -6); sw.quadTo(0, -16, 22, -6); st(sw);
                if (name.equals("cupcake")) { fs(el(4, -38, 7, 7)); Path2D stem = new Path2D.Double(); stem.moveTo(6, -44); stem.quadTo(10, -52, 18, -52); st(stem); }
                else { thin(); ln(-10, -26, -6, -22); ln(10, -16, 14, -20); ln(18, -8, 22, -10); thick(); }
            }
            case "donut" -> {
                Area a = new Area(el(0, 0, 40, 38)); a.subtract(new Area(el(0, 0, 13, 12))); fs(a);
                Path2D ic = new Path2D.Double();
                for (int i = 0; i <= 48; i++) {
                    double an = i * 2 * Math.PI / 48, rad = 30 + Math.sin(an * 7) * 3;
                    if (i == 0) ic.moveTo(Math.cos(an) * rad, Math.sin(an) * rad); else ic.lineTo(Math.cos(an) * rad, Math.sin(an) * rad);
                }
                st(ic);
                thin();
                double[][] sp = {{-20, -14, 30}, {14, -22, -20}, {22, 6, 60}, {-6, 22, 10}, {-24, 8, -40}, {6, -18, 80}};
                for (double[] q : sp) { double an = Math.toRadians(q[2]); ln(q[0] - Math.cos(an) * 4, q[1] - Math.sin(an) * 4, q[0] + Math.cos(an) * 4, q[1] + Math.sin(an) * 4); }
                thick();
            }
            case "icecream" -> {
                fs(poly(-22, -4, 22, -4, 0, 46));
                thin(); ln(-14, 8, 8, 26); ln(-6, 2, 13, 18); ln(14, 8, -8, 26); ln(6, 2, -13, 18); thick();
                fs(el(0, -18, 25, 20));
                Path2D d = new Path2D.Double(); d.moveTo(-24, -10); d.quadTo(-14, 0, -6, -6); d.quadTo(4, 2, 12, -6); d.quadTo(20, 0, 24, -10); st(d);
            }
            case "lollipop" -> {
                ln(0, 10, 0, 48);
                fs(el(0, -14, 26, 26));
                Path2D sp = new Path2D.Double();
                for (int i = 0; i <= 60; i++) { double an = i * 0.32, rad = 2 + i * 0.36; if (i == 0) sp.moveTo(0, -14); else sp.lineTo(Math.cos(an) * rad, -14 + Math.sin(an) * rad); }
                thin(); st(sp); thick();
            }
            case "sparkchip" -> {
                fs(rr(-30, -30, 60, 60, 10));
                thin();
                for (int k = -18; k <= 18; k += 12) { ln(k, -30, k, -40); ln(k, 30, k, 40); ln(-30, k, -40, k); ln(30, k, 40, k); }
                thick();
                Path2D p = new Path2D.Double(); p.moveTo(-12, -6); p.lineTo(-4, 2); p.lineTo(-12, 10); st(p);
                ln(2, 12, 12, 12);
            }
            case "window", "window2" -> {
                fs(rr(-46, -36, 92, 72, 9));
                ln(-46, -20, 46, -20);
                dot(30, -28, 2.6); dot(38, -28, 2.6);
                thin();
                for (int i = 0; i < 3; i++) for (int j = 0; j < 2; j++) st(rr(-32 + i * 23, -10 + j * 21, 16, 15, 4));
                thick();
                if (name.equals("window2")) { thin(); ln(-38, -28, -20, -28); thick(); }
            }
            case "palette" -> {
                Path2D p = new Path2D.Double();
                p.moveTo(0, -40); p.curveTo(30, -40, 46, -18, 42, 6); p.curveTo(40, 20, 24, 18, 18, 24); p.curveTo(12, 30, 22, 40, 8, 42);
                p.curveTo(-26, 46, -46, 22, -44, -2); p.curveTo(-42, -26, -24, -40, 0, -40); p.closePath();
                Area a = new Area(p); a.subtract(new Area(el(-4, 26, 7, 7))); fs(a);
                for (double[] q : new double[][] {{-24, -2}, {-14, -24}, {10, -26}, {28, -10}}) st(el(q[0], q[1], 6.5, 6.5));
            }
            case "globe" -> {
                fs(el(0, 0, 40, 40));
                st(el(0, 0, 17, 40));
                ln(-40, 0, 40, 0);
                Path2D t = new Path2D.Double(); t.moveTo(-34, -20); t.quadTo(0, -12, 34, -20); st(t);
                Path2D b = new Path2D.Double(); b.moveTo(-34, 20); b.quadTo(0, 12, 34, 20); st(b);
            }
            case "editor" -> {
                Path2D p = new Path2D.Double();
                p.moveTo(-32, -42); p.lineTo(14, -42); p.lineTo(32, -24); p.lineTo(32, 42); p.lineTo(-32, 42); p.closePath();
                fs(p);
                Path2D c = new Path2D.Double(); c.moveTo(14, -42); c.lineTo(14, -24); c.lineTo(32, -24); st(c);
                thin(); ln(-20, -18, 4, -18); ln(-20, -4, 20, -4); ln(-20, 10, 14, 10); ln(-20, 24, 8, 24); thick();
            }
            case "music" -> {
                fs(el(-20, 28, 11, 9)); fs(el(22, 18, 11, 9));
                ln(-10, 28, -10, -30); ln(32, 18, 32, -40);
                fs(poly(-10, -30, 32, -40, 32, -26, -10, -16));
            }
            case "picture" -> {
                fs(rr(-44, -34, 88, 68, 9));
                st(el(18, -12, 8, 8));
                Path2D m = new Path2D.Double(); m.moveTo(-44, 26); m.lineTo(-16, -4); m.lineTo(4, 16); m.lineTo(18, 4); m.lineTo(44, 28); st(m);
            }
            case "calculator" -> {
                fs(rr(-30, -42, 60, 84, 9));
                st(rr(-20, -32, 40, 18, 4));
                for (int i = 0; i < 3; i++) for (int j = 0; j < 3; j++) dot(-13 + i * 13, 0 + j * 13, 3.6);
            }
            case "chat" -> {
                Path2D p = new Path2D.Double();
                p.moveTo(-34, -30); p.lineTo(34, -30); p.quadTo(44, -30, 44, -20); p.lineTo(44, 12); p.quadTo(44, 22, 34, 22);
                p.lineTo(-8, 22); p.lineTo(-24, 38); p.lineTo(-22, 22); p.lineTo(-34, 22); p.quadTo(-44, 22, -44, 12);
                p.lineTo(-44, -20); p.quadTo(-44, -30, -34, -30); p.closePath();
                fs(p);
                dot(-16, -4, 4); dot(0, -4, 4); dot(16, -4, 4);
            }
            case "macaron" -> {
                fs(new RoundRectangle2D.Double(-38, -32, 76, 26, 30, 26));
                fs(new RoundRectangle2D.Double(-38, 8, 76, 26, 30, 26));
                Path2D f = new Path2D.Double(); f.moveTo(-36, -6);
                for (int i = 0; i <= 12; i++) f.lineTo(-36 + i * 6, (i % 2 == 0) ? 2 : 8);
                f.lineTo(36, -6); st(f);
            }
            case "cake" -> {
                fs(poly(-40, -8, 34, -30, 34, 34, -40, 34));
                thin(); ln(-40, 8, 34, 8); ln(-40, 21, 34, 21); thick();
                fs(el(8, -34, 7, 7));
                Path2D stem = new Path2D.Double(); stem.moveTo(10, -40); stem.quadTo(14, -48, 22, -48); st(stem);
            }
            case "popsicle" -> {
                Path2D p = new Path2D.Double();
                p.moveTo(-22, 22); p.lineTo(-22, -22); p.curveTo(-22, -46, 22, -46, 22, -22); p.lineTo(22, 4);
                p.quadTo(12, 2, 14, 12); p.quadTo(10, 22, 22, 22); p.lineTo(22, 22); p.closePath();
                fs(p);
                fs(rr(-5, 22, 10, 24, 5));
                thin(); ln(-10, -18, -10, 10); thick();
            }
            case "candy" -> {
                fs(el(0, 0, 22, 18));
                fs(poly(-22, 0, -42, -16, -38, 0, -42, 16));
                fs(poly(22, 0, 42, -16, 38, 0, 42, 16));
                thin(); ln(-8, -16, 4, 16); ln(4, -17, 14, 12); thick();
            }
            default -> throw new IllegalArgumentException(name);
        }
    }
}
