package org.dessert86.updater.core;

import java.io.BufferedInputStream;
import java.io.EOFException;
import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.RandomAccessFile;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.TimeUnit;
import java.util.regex.Pattern;

/**
 * Builds the new super.img from Google's delta OTA (~120 MB) and the installed super.img, instead of downloading Google's whole
 * recovery image (7.7 GB, GoogleImage). Same result, byte for byte: every partition must come out with the size and sha256 the signed
 * update feed names, and the whole image is checked like GoogleImage's (GoogleImage.verify).
 *
 * The maintainer publishes which delta to use in a second signed file next to the feed (dessert86-google-delta.feed, made by
 * tools/publish_google_delta.sh; a separate file because the feed's format is strict and older apps would refuse a new line):
 *
 *   dessert86-google-delta 1
 *   to 17068098
 *   delta 16833189 https://ota.googlezip.net/packages/ota-api/package/<sha1>.zip <bytes> <sha256>
 *   end 3
 *   rsa3072-sha256 <signature>
 *
 * Per partition: the root service copies the installed partition out of super.img into the app's files (Root "super-part": only
 * Google's public partitions), its sha256 must be the one the delta was made from, AOSP's ota_extractor (update_engine's code, from
 * dessert/installer/ota, run as the app's own user) applies the delta, and the result's sha256 must be the feed's. Anything else throws,
 * and the app falls back to Google's full image.
 */
public final class GoogleDelta {
    public static final String HEADER = "dessert86-google-delta 1";

    public static final class Offer {
        public final long from;
        public final String url, sha256;
        public final long size;
        Offer(long from, String url, long size, String sha256) { this.from = from; this.url = url; this.size = size; this.sha256 = sha256; }
    }

    public long to;
    public final List<Offer> offers = new ArrayList<>();

    private static final Pattern BUILD = Pattern.compile("[1-9][0-9]{0,11}");
    private static final Pattern HEX64 = Pattern.compile("[0-9a-f]{64}");
    /** Google's OTA packages: named after their SHA-1, on Google's OTA server. */
    private static final Pattern OTA_URL = Pattern.compile("https://ota\\.googlezip\\.net/packages/ota-api/package/[0-9a-f]{40}\\.zip");

    public static GoogleDelta parseSigned(byte[] file, String modulusHex) throws Feed.FeedException {
        return parse(Feed.signedBody(file, modulusHex, "the Google delta list"));
    }

    static GoogleDelta parse(String text) throws Feed.FeedException {
        String[] lines = text.split("\n", -1);
        if (lines.length < 3 || !lines[lines.length - 1].isEmpty()) throw new Feed.FeedException("the Google delta list is cut off");
        if (!HEADER.equals(lines[0])) throw new Feed.FeedException("not a Project Dessert x86 Google delta list (or a newer format: update the app)");
        GoogleDelta g = new GoogleDelta();
        boolean end = false;
        for (int i = 1; i < lines.length - 1; i++) {
            String l = lines[i];
            if (end) throw new Feed.FeedException("text after the end line");
            String[] w = l.split(" ", -1);
            switch (w[0]) {
                case "to":
                    if (w.length != 2 || !BUILD.matcher(w[1]).matches() || g.to != 0) throw new Feed.FeedException("bad to line");
                    g.to = Long.parseLong(w[1]);
                    break;
                case "delta": {
                    if (w.length != 5 || !BUILD.matcher(w[1]).matches() || !OTA_URL.matcher(w[2]).matches()
                            || !Pattern.matches("[1-9][0-9]{0,11}", w[3]) || !HEX64.matcher(w[4]).matches())
                        throw new Feed.FeedException("bad delta line");
                    long from = Long.parseLong(w[1]);
                    for (Offer o : g.offers) if (o.from == from) throw new Feed.FeedException("delta from " + from + " twice");
                    g.offers.add(new Offer(from, w[2], Long.parseLong(w[3]), w[4]));
                    break;
                }
                case "end":
                    if (w.length != 2 || !w[1].equals(String.valueOf(i))) throw new Feed.FeedException("end count does not match");
                    end = true;
                    break;
                default: throw new Feed.FeedException("unknown line in the Google delta list: " + (w[0].length() > 40 ? w[0].substring(0, 40) : w[0]));
            }
        }
        if (!end) throw new Feed.FeedException("the Google delta list has no end line");
        if (g.to == 0) throw new Feed.FeedException("the Google delta list names no build");
        return g;
    }

    /** The delta from the installed build to the feed's, or null. */
    public Offer find(long from, long to) {
        if (to != this.to) return null;
        for (Offer o : offers) if (o.from == from) return o;
        return null;
    }

    // ------------------------------------------------------------------------------------------------ the package
    /** One partition of the payload manifest: the source it needs (oldSize 0: none, a full image) and what it makes. */
    public static final class PartInfo {
        public final String name;
        public long oldSize, newSize;
        public String oldSha, newSha;
        PartInfo(String name) { this.name = name; }
    }

    public static final class Payload {
        public long offset;
        public String preBuild = "", postBuild = "";
        public final Map<String, PartInfo> parts = new HashMap<>();
    }

    /** Reads payload.bin's place and its manifest (partition sizes and hashes) from a local OTA zip. */
    public static Payload readPayload(File zip) throws IOException {
        GoogleImage.Source s = new GoogleImage.FileSource(zip);
        GoogleImage.Entry e = GoogleImage.biggestEntry(s);
        if (!"payload.bin".equals(e.name) || e.method != 0) throw new IOException("not an OTA package (no stored payload.bin)");
        Payload pl = new Payload();
        try (RandomAccessFile f = new RandomAccessFile(zip, "r")) {
            byte[] h = new byte[30];
            f.seek(e.local);
            f.readFully(h);
            ByteBuffer b = ByteBuffer.wrap(h).order(ByteOrder.LITTLE_ENDIAN);
            if (b.getInt(0) != 0x04034b50) throw new IOException("bad zip entry header");
            pl.offset = e.local + 30 + (b.getShort(26) & 0xffff) + (b.getShort(28) & 0xffff);
            byte[] head = new byte[24];
            f.seek(pl.offset);
            f.readFully(head);
            ByteBuffer hb = ByteBuffer.wrap(head);   // big endian
            if (!new String(head, 0, 4, StandardCharsets.US_ASCII).equals("CrAU")) throw new IOException("payload.bin: no CrAU header");
            long version = hb.getLong(4), msize = hb.getLong(12);
            if (version != 2) throw new IOException("payload version " + version + " (Project Dessert x86 knows 2)");
            if (msize <= 0 || msize > (16 << 20) || pl.offset + 24 + msize > f.length())
                throw new IOException("payload.bin: bad manifest size");
            byte[] man = new byte[(int) msize];
            f.seek(pl.offset + 24);
            f.readFully(man);
            for (Field fd : fields(man, 0, man.length)) {
                if (fd.num != 13 || fd.len < 0) continue;
                PartInfo pi = null;
                for (Field x : fields(man, fd.off, fd.len)) {
                    if (x.num == 1 && x.len >= 0) pi = new PartInfo(new String(man, x.off, x.len, StandardCharsets.US_ASCII));
                }
                if (pi == null) continue;
                for (Field x : fields(man, fd.off, fd.len)) {
                    if ((x.num != 6 && x.num != 7) || x.len < 0) continue;
                    long size = 0;
                    String sha = null;
                    for (Field y : fields(man, x.off, x.len)) {
                        if (y.num == 1 && y.len < 0) size = y.value;
                        if (y.num == 2 && y.len == 32) sha = Util.hex(java.util.Arrays.copyOfRange(man, y.off, y.off + 32));
                    }
                    if (x.num == 6) { pi.oldSize = size; pi.oldSha = sha; } else { pi.newSize = size; pi.newSha = sha; }
                }
                pl.parts.put(pi.name, pi);
            }
        }
        // META-INF/com/android/metadata is not needed: the hashes say everything (pre/post-build are only for messages)
        return pl;
    }

    static final class Field {
        int num, off, len;   // len -1: a varint (value)
        long value;
    }

    /** The fields of one protobuf message (varint and length-delimited; fixed32/64 skipped). */
    static List<Field> fields(byte[] b, int off, int len) throws IOException {
        List<Field> out = new ArrayList<>();
        int p = off, end = off + len;
        while (p < end) {
            long[] k = varint(b, p, end);
            p = (int) k[1];
            Field f = new Field();
            f.num = (int) (k[0] >>> 3);
            int type = (int) (k[0] & 7);
            f.len = -1;
            if (type == 0) { long[] v = varint(b, p, end); f.value = v[0]; p = (int) v[1]; }
            else if (type == 2) {
                long[] v = varint(b, p, end);
                p = (int) v[1];
                if (v[0] < 0 || v[0] > end - p) throw new IOException("payload manifest: bad length");
                f.off = p;
                f.len = (int) v[0];
                p += f.len;
            } else if (type == 1) p += 8;
            else if (type == 5) p += 4;
            else throw new IOException("payload manifest: wire type " + type);
            if (p > end) throw new IOException("payload manifest: truncated");
            out.add(f);
        }
        return out;
    }

    private static long[] varint(byte[] b, int p, int end) throws IOException {
        long v = 0;
        for (int shift = 0; shift < 64; shift += 7) {
            if (p >= end) throw new IOException("payload manifest: truncated varint");
            int c = b[p++] & 0xff;
            v |= (long) (c & 0x7f) << shift;
            if ((c & 0x80) == 0) return new long[] {v, p};
        }
        throw new IOException("payload manifest: bad varint");
    }

    // ------------------------------------------------------------------------------------------------ applying
    /** The installed partition: puts its first `bytes` bytes into dir/NAME.img (NAME as in the feed, e.g. system_a). */
    public interface PartSource {
        File get(String name, long bytes, File dir) throws IOException;
    }

    /** Applies the payload to one partition: reads inDir/PART.img (PART as in the payload, e.g. system), writes outDir/PART.img. */
    public interface Runner {
        void apply(File pkg, long payloadOffset, File inDir, File outDir, String part, Util.Cancel cancel) throws IOException;
    }

    /**
     * AOSP's ota_extractor from dessert/installer/ota (a glibc program: started through its own ld-linux-x86-64.so.2, since Android
     * has no glibc). Runs as the app's own user, with no other input than the package and the one partition.
     */
    public static final class Extractor implements Runner {
        private final File runtime;
        public Extractor(File runtime) { this.runtime = runtime; }

        public void apply(File pkg, long payloadOffset, File inDir, File outDir, String part, Util.Cancel cancel) throws IOException {
            File ld = new File(runtime, "lib64/ld-linux-x86-64.so.2"), bin = new File(runtime, "bin/ota_extractor");
            if (!ld.isFile() || !bin.isFile()) throw new IOException("no ota_extractor runtime in " + runtime);
            ld.setExecutable(true, true);
            bin.setExecutable(true, true);
            File tmp = new File(outDir.getParentFile(), "tmp");
            tmp.mkdirs();
            ProcessBuilder pb = new ProcessBuilder(ld.getPath(), "--library-path", new File(runtime, "lib64").getPath(), bin.getPath(),
                    "--payload", pkg.getPath(), "--payload_offset", String.valueOf(payloadOffset),
                    "--input_dir", inDir.getPath(), "--output_dir", outDir.getPath(), "--partitions", part);
            pb.environment().put("TMPDIR", tmp.getPath());
            pb.redirectErrorStream(true);
            Process p = pb.start();
            StringBuilder log = new StringBuilder();
            Thread reader = new Thread(() -> {
                try (InputStream in = p.getInputStream()) {
                    byte[] buf = new byte[8192];
                    int n;
                    while ((n = in.read(buf)) > 0) {
                        synchronized (log) {
                            log.append(new String(buf, 0, n, StandardCharsets.UTF_8));
                            if (log.length() > 65536) log.delete(0, log.length() - 32768);
                        }
                    }
                } catch (IOException ignored) {
                }
            });
            reader.start();
            int rc;
            try {
                while (!p.waitFor(1, TimeUnit.SECONDS)) {
                    if (cancel != null && cancel.isCancelled()) { p.destroy(); throw new Util.Cancelled(); }
                }
                rc = p.exitValue();
                reader.join(5000);
            } catch (InterruptedException e) {
                p.destroy();
                throw new IOException("interrupted");
            }
            if (rc != 0 || !new File(outDir, part + ".img").isFile()) {
                StringBuilder tail = new StringBuilder();
                synchronized (log) {
                    for (String l : log.toString().split("\n")) if (!l.contains("INFO:")) tail.append(l).append('\n');
                }
                String t = tail.length() > 600 ? tail.substring(tail.length() - 600) : tail.toString();
                throw new IOException("ota_extractor failed on " + part + " (exit " + rc + "): " + t.trim());
            }
        }
    }

    /** Free space the delta path needs next to super.img: the largest partition twice (source and result) and some margin. */
    public static long workSpace(Payload pl) {
        long m = 0;
        for (PartInfo pi : pl.parts.values()) m = Math.max(m, pi.oldSize + pi.newSize);
        return m + (256L << 20);
    }

    /**
     * What super.img must hold: its partitions (names as in super.layout, e.g. system_a), each one's size and sha256, and the whole
     * image's sha256 when someone published it (the feed's google_super; null for a direct install from Google, where each partition
     * is checked against Google's signed hash instead).
     */
    public static final class Target {
        public final String[] names, sha256;
        public final long[] bytes;
        public final long superBytes;
        public final String superSha256;
        Target(String[] names, long[] bytes, String[] sha256, long superBytes, String superSha256) {
            this.names = names; this.bytes = bytes; this.sha256 = sha256; this.superBytes = superBytes; this.superSha256 = superSha256;
        }

        public static Target of(Feed feed) throws IOException {
            if (!feed.canRebuildSuper()) throw new IOException("this update does not say how to rebuild super.img");
            int n = feed.googleParts.size();
            String[] names = new String[n], sha = new String[n];
            long[] bytes = new long[n];
            for (int i = 0; i < n; i++) {
                Feed.Part fp = feed.googleParts.get(i);
                names[i] = fp.name; bytes[i] = fp.bytes; sha[i] = fp.sha256;
            }
            return new Target(names, bytes, sha, feed.googleSuper.bytes, feed.googleSuper.sha256);
        }

        /**
         * Google's signed proof, for the partitions the installed super.img has (layoutNames, in super.layout's order: the new
         * super.img keeps the same partitions in the same order, as tools/make_super.py would).
         */
        public static Target of(GoogleProof proof, List<String> layoutNames) throws IOException {
            int n = layoutNames.size();
            if (n == 0 || n > 6) throw new IOException("the installed super.layout names " + n + " partitions");
            String[] names = new String[n], sha = new String[n];
            long[] bytes = new long[n];
            for (int i = 0; i < n; i++) {
                String ln = layoutNames.get(i);
                if (!ln.matches("[a-z0-9_]+_a")) throw new IOException("unexpected partition " + ln + " in super.layout");
                GoogleProof.Part gp = proof.part(ln.substring(0, ln.length() - 2));
                if (gp == null) throw new IOException("Google's update has no " + ln + ": this build needs a Project Dessert x86 port");
                names[i] = ln; bytes[i] = gp.newSize; sha[i] = gp.newSha256;
            }
            return new Target(names, bytes, sha, -1, null);
        }
    }

    /** Builds out (super.img) for the feed's google_part list (see buildSuper with a Target). */
    public static void buildSuper(File pkg, Feed feed, PartSource src, Runner run, File work, File out, Util.Progress p,
                                  Util.Cancel cancel) throws IOException {
        Target t = Target.of(feed);
        buildSuper(pkg, t, readPayload(pkg), src, run, work, out, p, cancel);
    }

    /**
     * A direct install from Google (docs/google-direct-update-study.md, phase 1): no Project Dessert x86 feed names the result. The proof at the
     * start of payload.bin must carry Google's signature (key: dessert/google-ota.pub), and every partition is made and checked against
     * the hashes Google signed: the installed one against the proof's old hash, the result against its new hash. Returns the proof
     * (for its max_timestamp and the full partition list); throws before anything is read or written when the proof is not good.
     */
    public static GoogleProof buildSuperDirect(File pkg, GoogleProof.Key key, List<String> layoutNames, PartSource src, Runner run, File work,
                                               File out, Util.Progress p, Util.Cancel cancel) throws IOException {
        return buildSuperDirect(pkg, key, layoutNames, src, run, work, out, null, null, p, cancel);
    }

    /**
     * The same, and (when not null) writes what the laptop's google-stage needs beside super.img: layoutOut, the new super.layout
     * ("name start_sector sectors", the installed partitions in their order), and proofOut, Google's signed proof as it is in the
     * package (payload_metadata.bin). Both are written only after super.img checked out.
     */
    public static GoogleProof buildSuperDirect(File pkg, GoogleProof.Key key, List<String> layoutNames, PartSource src, Runner run, File work,
                                               File out, File layoutOut, File proofOut, Util.Progress p, Util.Cancel cancel) throws IOException {
        Payload pl = readPayload(pkg);
        byte[] raw = readProof(pkg, pl.offset);
        GoogleProof proof = GoogleProof.verify(raw, key);
        // the signed values only: the unsigned parse above is used for payload.bin's place
        pl.parts.clear();
        for (GoogleProof.Part gp : proof.parts) {
            PartInfo pi = new PartInfo(gp.name);
            pi.newSize = gp.newSize; pi.newSha = gp.newSha256;
            if (gp.oldSha256 != null) { pi.oldSize = gp.oldSize; pi.oldSha = gp.oldSha256; }
            pl.parts.put(gp.name, pi);
        }
        Target t = Target.of(proof, layoutNames);
        buildSuper(pkg, t, pl, src, run, work, out, p, cancel);
        if (layoutOut != null) Util.writeFile(layoutOut, layout(t.names, t.bytes).getBytes(java.nio.charset.StandardCharsets.US_ASCII));
        if (proofOut != null) Util.writeFile(proofOut, raw);
        return proof;
    }

    /** super.layout for a super.img made by SuperImage.plan(names, sizes): "name start_sector sectors" (512-byte sectors). */
    public static String layout(String[] names, long[] sizes) throws IOException {
        SuperImage plan = SuperImage.plan(names, sizes);
        StringBuilder sb = new StringBuilder();
        for (SuperImage.Placed pp : plan.parts) {
            if (pp.offset % 512 != 0 || pp.size % 512 != 0) throw new IOException(pp.name + " is not in whole sectors");
            sb.append(pp.name).append(' ').append(pp.offset / 512).append(' ').append(pp.size / 512).append('\n');
        }
        return sb.toString();
    }

    /** payload.bin's header, manifest and metadata signature (= payload_metadata.bin), read from the package at payload.bin's place. */
    static byte[] readProof(File pkg, long payloadOffset) throws IOException {
        try (RandomAccessFile f = new RandomAccessFile(pkg, "r")) {
            byte[] head = new byte[24];
            f.seek(payloadOffset);
            f.readFully(head);
            ByteBuffer hb = ByteBuffer.wrap(head);
            long ms = hb.getLong(12), ss = hb.getInt(20) & 0xffffffffL;
            if (ms <= 0 || ss <= 0 || 24 + ms + ss > GoogleProof.MAX_SIZE || payloadOffset + 24 + ms + ss > f.length())
                throw new IOException("payload.bin: bad header sizes");
            byte[] proof = new byte[(int) (24 + ms + ss)];
            f.seek(payloadOffset);
            f.readFully(proof);
            return proof;
        }
    }

    /**
     * Builds out (super.img) for t from the delta package pkg (pl: its payload, partition sources and results). work is an empty
     * folder of the app's own (the sources and results go there, one partition at a time). Throws with a plain message when anything
     * differs from what t says; out is deleted on failure.
     */
    static void buildSuper(File pkg, Target t, Payload pl, PartSource src, Runner run, File work, File out, Util.Progress p,
                           Util.Cancel cancel) throws IOException {
        int n = t.names.length;
        String[] names = t.names;
        long[] sizes = t.bytes;
        PartInfo[] infos = new PartInfo[n];
        for (int i = 0; i < n; i++) {
            String pn = names[i].endsWith("_a") ? names[i].substring(0, names[i].length() - 2) : names[i];
            PartInfo pi = pl.parts.get(pn);
            if (pi == null) throw new IOException("Google's delta has no " + pn);
            if (pi.newSize != sizes[i] || !t.sha256[i].equals(pi.newSha))
                throw new IOException("Google's delta makes a different " + pn + " than the update expects (not the same Google build)");
            if (pi.oldSize <= 0 || pi.oldSha == null) throw new IOException("Google's package has a full " + pn + ", not a delta");
            infos[i] = pi;
        }
        SuperImage plan = SuperImage.plan(names, sizes);
        if (t.superBytes >= 0 && plan.total != t.superBytes) throw new IOException("internal: the planned super.img size differs from the feed's");
        File dir = out.getAbsoluteFile().getParentFile();
        long need = plan.total + workSpace(pl);
        if (dir.getUsableSpace() < need)
            throw new IOException("not enough free space for super.img: needs " + Util.size(need) + ", " + Util.size(dir.getUsableSpace()) + " free");
        File in = new File(work, "in"), res = new File(work, "out");
        in.mkdirs();
        res.mkdirs();
        boolean ok = false;
        out.delete();
        byte[] buf = new byte[1 << 20];
        try (RandomAccessFile raf = new RandomAccessFile(out, "rw")) {
            raf.setLength(plan.total);
            plan.writeMetadata(raf);
            for (int i = 0; i < n; i++) {
                PartInfo pi = infos[i];
                SuperImage.Placed place = plan.parts.get(i);
                String step = pi.name + " (" + (i + 1) + "/" + n + ")";
                // 1. the installed partition, exactly the delta's source
                if (p != null) p.update("reading the installed " + step, 0, -1);
                File got = src.get(names[i], pi.oldSize, in);
                File srcImg = new File(in, pi.name + ".img");
                if (!got.equals(srcImg) && !got.renameTo(srcImg)) throw new IOException("cannot move " + got);
                if (srcImg.length() != pi.oldSize) throw new IOException("the installed " + names[i] + " came out " + srcImg.length() + " bytes, not " + pi.oldSize);
                if (!Util.sha256Hex(srcImg, cancel).equals(pi.oldSha))
                    throw new IOException("the installed " + names[i] + " is not the Google build this delta was made for");
                // 2. apply
                if (p != null) p.update("applying Google's changes to " + step, 0, -1);
                File r = new File(res, pi.name + ".img");
                r.delete();
                run.apply(pkg, pl.offset, in, res, pi.name, cancel);
                srcImg.delete();
                // 3. into super.img, checked on the way
                if (r.length() < pi.newSize) throw new IOException(pi.name + " came out too short");
                MessageDigest md = Util.sha256();
                raf.seek(place.offset);
                try (InputStream is = new BufferedInputStream(new FileInputStream(r), 1 << 20)) {
                    long left = pi.newSize;
                    while (left > 0) {
                        int k = is.read(buf, 0, (int) Math.min(buf.length, left));
                        if (k < 0) throw new EOFException(pi.name + " came out too short");
                        md.update(buf, 0, k);
                        raf.write(buf, 0, k);
                        left -= k;
                        if (cancel != null) cancel.check();
                    }
                }
                r.delete();
                if (!Util.hex(md.digest()).equals(pi.newSha)) throw new IOException(pi.name + " came out different from Google's (sha256)");
            }
            raf.getFD().sync();
            ok = true;
        } finally {
            if (!ok) out.delete();
            deleteTree(in);
            deleteTree(res);
            deleteTree(new File(work, "tmp"));
        }
        GoogleImage.verify(out, plan, t.sha256, t.superSha256, p, cancel);
    }

    static void deleteTree(File f) {
        if (f == null || !f.exists()) return;
        File[] k = f.isDirectory() ? f.listFiles() : null;
        if (k != null) for (File x : k) deleteTree(x);
        f.delete();
    }
}
