package org.dessert86.updater.core;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.regex.Pattern;
import java.util.zip.GZIPInputStream;
import java.util.zip.GZIPOutputStream;

/**
 * Has Google released a newer Googlebook OS build than the one installed? Asked from Google directly, before Project Dessert x86 has published
 * anything for it, so the laptop can say so (lab: GoogleCheck, the "Google releases" notification). Two places, like
 * tools/check_new_build.py:
 *
 *  - Google's recovery catalog (dl.google.com/.../production_recovery.json, ~2.5 KB): every board's full recovery image with its
 *    build id. A new image appears here days after the build itself.
 *  - Google's update server (android.googleapis.com/checkin, the request a Googlebook's own updater makes; tools/ota_check.py): what
 *    OTA it offers the installed build, usually a ~120 MB delta, and first. Sent: the vendor build fingerprint, its build time and
 *    the device name. No IMEI, MAC address, serial number or account (owner's decision for ota_check.py, 2026-12-06). The answer
 *    is only a package URL and size; which build it leads to is in the package's META-INF/com/android/metadata, read with two
 *    or three small range requests (packageMetadata).
 *
 * Nothing here downloads an image or installs anything.
 */
public final class GoogleWatch {
    private GoogleWatch() {}

    public static final String CATALOG = "https://dl.google.com/dl/edgedl/device/recovery/production_recovery.json";
    public static final String CHECKIN = "https://android.googleapis.com/checkin";
    private static final Pattern OTA_URL = Pattern.compile("https://ota\\.googlezip\\.net/packages/ota-api/package/[0-9a-f]{40}\\.zip");
    private static final Pattern IMAGE_URL = Pattern.compile("https://dl\\.google\\.com/[A-Za-z0-9_./-]{1,200}\\.zip");

    // ------------------------------------------------------------------------------------------------ build fingerprints
    /** BRAND/product/device:release/build id/incremental:type/tags, e.g. google/lapis/lapis:16/CL3B.260622.276.R4/16833189:user/release-keys */
    public static final class Fingerprint {
        public final String text, device, release, buildId;
        public final long build;
        private Fingerprint(String text, String device, String release, String buildId, long build) {
            this.text = text; this.device = device; this.release = release; this.buildId = buildId; this.build = build;
        }

        public static Fingerprint parse(String fp) {
            if (fp == null || fp.length() > 200) return null;
            String[] a = fp.trim().split("/", -1);
            if (a.length != 6) return null;
            // [brand, product, device:release, build id, incremental:type, tags]
            int c1 = a[2].indexOf(':'), c2 = a[4].indexOf(':');
            String inc = a[4].substring(0, c2 < 0 ? a[4].length() : c2);
            if (c1 <= 0 || !inc.matches("[1-9][0-9]{0,11}") || !a[3].matches("[A-Z0-9][A-Z0-9.]{0,39}")
                    || !a[2].matches("[A-Za-z0-9_-]{1,40}:[A-Za-z0-9.]{1,20}")) return null;
            return new Fingerprint(fp.trim(), a[2].substring(0, c1), a[2].substring(c1 + 1), a[3], Long.parseLong(inc));
        }
    }

    // ------------------------------------------------------------------------------------------------ the recovery catalog
    public static final class Image {
        public long build;
        public String version = "", channel = "", date = "", url = "";
    }

    /** The board's entries of Google's catalog, newest build first. Entries without a numeric build id are skipped. */
    public static List<Image> parseCatalog(byte[] json, String board) throws IOException {
        Object root = Json.parse(new String(json, StandardCharsets.UTF_8));
        if (!(root instanceof List)) throw new IOException("Google's catalog is not a list");
        List<Image> out = new ArrayList<>();
        for (Object o : (List<?>) root) {
            if (!(o instanceof Map)) continue;
            Map<?, ?> m = (Map<?, ?>) o;
            if (!board.equals(m.get("device"))) continue;
            String bi = str(m.get("buildidentifier"));
            int us = bi.indexOf('_');
            String id = us < 0 ? bi : bi.substring(0, us);
            if (!id.matches("[1-9][0-9]{0,11}")) continue;
            Image i = new Image();
            i.build = Long.parseLong(id);
            String rest = us < 0 ? "" : bi.substring(us + 1);
            i.version = rest.matches("[A-Z0-9][A-Z0-9.]{0,39}") ? rest : "";
            i.channel = clean(str(m.get("channel")));
            i.date = clean(str(m.get("dateupdated")));
            String u = str(m.get("url"));
            i.url = IMAGE_URL.matcher(u).matches() ? u : "";
            out.add(i);
        }
        out.sort((x, y) -> Long.compare(y.build, x.build));
        return out;
    }

    private static String str(Object o) { return o instanceof String ? (String) o : ""; }
    private static String clean(String s) { return s.replaceAll("[^A-Za-z0-9 _.:/-]", "").trim(); }

    public static List<Image> catalog(String board) throws IOException {
        return parseCatalog(Http.get(CATALOG, 1 << 20), board);
    }

    // ------------------------------------------------------------------------------------------------ the update server
    /** The check-in request (protobuf, field numbers from android_checkin.proto, as tools/ota_check.py: same bytes). */
    public static byte[] checkinRequest(Fingerprint fp, long timestamp) {
        byte[] build = cat(field(1, fp.text), field(7, timestamp), field(9, fp.device));
        byte[] ck = cat(field(1, build), field(2, 0), field(8, "WIFI::"), field(9, 0), field(14, 2), field(18, 0), field(19, "WIFI"));
        return cat(field(2, 0), field(3, "1-" + repeat('0', 40)), field(4, ck), field(6, "en-US"), field(12, "UTC"), field(14, 3),
                field(20, 0), field(22, 0), field(29, 1));
    }

    /** The answer's Gservices settings (field 5: name=1, value=2). update_url / update_size_value name an offered OTA. */
    public static Map<String, String> parseCheckin(byte[] data) throws IOException {
        if (data.length > 1 && (data[0] & 255) == 0x1f && (data[1] & 255) == 0x8b) data = gunzip(data, 4 << 20);
        Map<String, String> s = new LinkedHashMap<>();
        for (Object[] f : parse(data)) {
            if ((int) f[0] != 5 || !(f[1] instanceof byte[])) continue;
            String k = "", v = "";
            for (Object[] g : parse((byte[]) f[1])) {
                if (!(g[1] instanceof byte[])) continue;
                if ((int) g[0] == 1) k = new String((byte[]) g[1], StandardCharsets.UTF_8);
                if ((int) g[0] == 2) v = new String((byte[]) g[1], StandardCharsets.UTF_8);
            }
            if (!k.isEmpty()) s.put(k, v);
        }
        return s;
    }

    public static final class Offer {
        public String url;
        public long size;
        /** From the package's metadata (empty when it was not read): its source build (a delta) and target build. */
        public String pre = "", post = "", patch = "";
        public long postBuild() { Fingerprint f = Fingerprint.parse(post); return f == null ? 0 : f.build; }
        public String postVersion() { Fingerprint f = Fingerprint.parse(post); return f == null ? "" : f.buildId; }
        public boolean delta() { return !pre.isEmpty(); }
    }

    /** What Google's update server offers this build: an Offer (URL and size only), or null for none (the build is current). */
    public static Offer askUpdateServer(Fingerprint fp, long timestamp) throws IOException {
        byte[] body = gzip(checkinRequest(fp, timestamp));
        byte[] ans = Http.post(CHECKIN, body, 4 << 20, "Content-Type", "application/x-protobuffer", "Content-Encoding", "gzip",
                "User-Agent", "Dalvik/2.1.0 (Linux; U; Android " + fp.release + "; " + fp.device + " Build/" + fp.buildId + ")");
        return offerFrom(parseCheckin(ans));
    }

    static Offer offerFrom(Map<String, String> s) throws IOException {
        String url = s.get("update_url");
        if (url == null || url.isEmpty()) return null;
        if (!OTA_URL.matcher(url).matches()) throw new IOException("Google's update server named an unexpected address");
        Offer o = new Offer();
        o.url = url;
        try { o.size = Long.parseLong(s.getOrDefault("update_size_value", "0").trim()); } catch (NumberFormatException e) { o.size = 0; }
        return o;
    }

    /** The package's META-INF/com/android/metadata (key=value lines), read from the zip through ranges: a few KB. */
    public static Map<String, String> packageMetadata(GoogleImage.Source s) throws IOException {
        GoogleImage.Entry meta = null;
        for (GoogleImage.Entry e : GoogleImage.entries(s)) if (e.name.equals("META-INF/com/android/metadata")) meta = e;
        if (meta == null) throw new IOException("Google's package has no metadata");
        if (meta.size > 65536 || (meta.flags & 1) != 0 || (meta.method != 0 && meta.method != 8))
            throw new IOException("Google's package metadata is not readable");
        byte[] b = new byte[(int) meta.size];
        try (InputStream in = GoogleImage.entryStream(s, meta)) { GoogleImage.readFully(in, b, 0, b.length); }
        Map<String, String> m = new LinkedHashMap<>();
        for (String l : new String(b, StandardCharsets.UTF_8).split("\n")) {
            int eq = l.indexOf('=');
            if (eq > 0) m.put(l.substring(0, eq).trim(), l.substring(eq + 1).trim());
        }
        return m;
    }

    public static void fillFromMetadata(Offer o, Map<String, String> m) {
        o.pre = m.getOrDefault("pre-build", "");
        o.post = m.getOrDefault("post-build", "");
        o.patch = m.getOrDefault("post-security-patch-level", "").replaceAll("[^0-9-]", "");
    }

    // ------------------------------------------------------------------------------------------------ minimal protobuf
    static byte[] varint(long n) {
        ByteArrayOutputStream o = new ByteArrayOutputStream();
        while (true) {
            int b = (int) (n & 0x7f);
            n >>>= 7;
            if (n != 0) o.write(b | 0x80);
            else { o.write(b); return o.toByteArray(); }
        }
    }

    static byte[] field(int num, long v) { return cat(varint((long) num << 3), varint(v)); }
    static byte[] field(int num, String v) { return field(num, v.getBytes(StandardCharsets.UTF_8)); }
    static byte[] field(int num, byte[] v) { return cat(varint((long) num << 3 | 2), varint(v.length), v); }

    static byte[] cat(byte[]... parts) {
        ByteArrayOutputStream o = new ByteArrayOutputStream();
        for (byte[] p : parts) o.write(p, 0, p.length);
        return o.toByteArray();
    }

    private static String repeat(char c, int n) {
        StringBuilder sb = new StringBuilder(n);
        for (int i = 0; i < n; i++) sb.append(c);
        return sb.toString();
    }

    /** (field number, Long or byte[]) pairs; fixed32/64 are skipped. Malformed input throws. */
    static List<Object[]> parse(byte[] b) throws IOException {
        List<Object[]> out = new ArrayList<>();
        int[] i = {0};
        while (i[0] < b.length) {
            long key = readVarint(b, i);
            int num = (int) (key >>> 3), wt = (int) (key & 7);
            if (wt == 0) out.add(new Object[] {num, readVarint(b, i)});
            else if (wt == 2) {
                long n = readVarint(b, i);
                if (n < 0 || n > b.length - i[0]) throw new IOException("bad answer from Google (length)");
                byte[] v = new byte[(int) n];
                System.arraycopy(b, i[0], v, 0, v.length);
                i[0] += v.length;
                out.add(new Object[] {num, v});
            } else if (wt == 1 || wt == 5) {
                i[0] += wt == 1 ? 8 : 4;
                if (i[0] > b.length) throw new IOException("bad answer from Google (fixed)");
            } else throw new IOException("bad answer from Google (wire type " + wt + ")");
        }
        return out;
    }

    private static long readVarint(byte[] b, int[] i) throws IOException {
        long n = 0;
        for (int shift = 0; shift < 64; shift += 7) {
            if (i[0] >= b.length) throw new IOException("bad answer from Google (varint)");
            int x = b[i[0]++] & 255;
            n |= (long) (x & 0x7f) << shift;
            if ((x & 0x80) == 0) return n;
        }
        throw new IOException("bad answer from Google (varint too long)");
    }

    static byte[] gzip(byte[] b) throws IOException {
        ByteArrayOutputStream o = new ByteArrayOutputStream();
        try (GZIPOutputStream g = new GZIPOutputStream(o)) { g.write(b); }
        return o.toByteArray();
    }

    static byte[] gunzip(byte[] b, int max) throws IOException {
        try (GZIPInputStream g = new GZIPInputStream(new ByteArrayInputStream(b))) {
            ByteArrayOutputStream o = new ByteArrayOutputStream();
            byte[] buf = new byte[8192];
            int n;
            while ((n = g.read(buf)) > 0) {
                o.write(buf, 0, n);
                if (o.size() > max) throw new IOException("Google's answer is too big");
            }
            return o.toByteArray();
        }
    }

    // ------------------------------------------------------------------------------------------------ minimal JSON (the catalog)
    /** Objects -> LinkedHashMap, arrays -> ArrayList, strings, numbers as Double, true/false, null. Strict enough for Google's file. */
    static final class Json {
        private final String s;
        private int p, depth;
        private Json(String s) { this.s = s; }

        static Object parse(String s) throws IOException {
            Json j = new Json(s);
            Object v = j.value();
            j.ws();
            if (j.p != s.length()) throw j.err();
            return v;
        }

        private IOException err() { return new IOException("Google's catalog is not valid JSON (at " + p + ")"); }
        private void ws() { while (p < s.length() && " \t\r\n".indexOf(s.charAt(p)) >= 0) p++; }

        private Object value() throws IOException {
            ws();
            if (p >= s.length() || ++depth > 32) throw err();
            try {
                char c = s.charAt(p);
                if (c == '{') {
                    p++;
                    Map<String, Object> m = new LinkedHashMap<>();
                    ws();
                    if (p < s.length() && s.charAt(p) == '}') { p++; return m; }
                    while (true) {
                        ws();
                        if (p >= s.length() || s.charAt(p) != '"') throw err();
                        String k = string();
                        ws();
                        if (p >= s.length() || s.charAt(p++) != ':') throw err();
                        m.put(k, value());
                        ws();
                        if (p >= s.length()) throw err();
                        char d = s.charAt(p++);
                        if (d == '}') return m;
                        if (d != ',') throw err();
                    }
                }
                if (c == '[') {
                    p++;
                    List<Object> l = new ArrayList<>();
                    ws();
                    if (p < s.length() && s.charAt(p) == ']') { p++; return l; }
                    while (true) {
                        l.add(value());
                        ws();
                        if (p >= s.length()) throw err();
                        char d = s.charAt(p++);
                        if (d == ']') return l;
                        if (d != ',') throw err();
                    }
                }
                if (c == '"') return string();
                if (s.startsWith("true", p)) { p += 4; return Boolean.TRUE; }
                if (s.startsWith("false", p)) { p += 5; return Boolean.FALSE; }
                if (s.startsWith("null", p)) { p += 4; return null; }
                int st = p;
                while (p < s.length() && "+-0123456789.eE".indexOf(s.charAt(p)) >= 0) p++;
                if (st == p) throw err();
                try { return Double.parseDouble(s.substring(st, p)); } catch (NumberFormatException e) { throw err(); }
            } finally {
                depth--;
            }
        }

        private String string() throws IOException {
            p++;   // the opening quote
            StringBuilder sb = new StringBuilder();
            while (p < s.length()) {
                char c = s.charAt(p++);
                if (c == '"') return sb.toString();
                if (c != '\\') { sb.append(c); continue; }
                if (p >= s.length()) break;
                char e = s.charAt(p++);
                switch (e) {
                    case 'n': sb.append('\n'); break;
                    case 't': sb.append('\t'); break;
                    case 'r': sb.append('\r'); break;
                    case 'b': sb.append('\b'); break;
                    case 'f': sb.append('\f'); break;
                    case 'u':
                        if (p + 4 > s.length()) throw err();
                        try { sb.append((char) Integer.parseInt(s.substring(p, p + 4), 16)); } catch (NumberFormatException x) { throw err(); }
                        p += 4;
                        break;
                    default: sb.append(e);
                }
            }
            throw err();
        }
    }
}
