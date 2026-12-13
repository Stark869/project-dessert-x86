package org.dessert86.updater.core;

import java.io.IOException;
import java.math.BigInteger;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.regex.Pattern;

/**
 * Google's own proof of what a Googlebook OS update contains (docs/google-direct-update-study.md, phase 1): the OTA payload's
 * metadata (payload_metadata.bin, named in the OTA zip's ota-property-files): the "CrAU" version 2 header, the DeltaArchiveManifest
 * and its Signatures. Google signs SHA-256(header + manifest) with its OTA key (RSA PKCS#1 v1.5, update_engine's metadata
 * signature); the manifest names each partition's new size and sha256 and, for a delta, the ones it starts from.
 *
 * The key is dessert/google-ota.pub (tools/google_ota_key.sh, from the system's otacerts.zip; it ships in our signed set). The same
 * check runs as root in usb/sysupdate.sh (su_google_proof, `google-proof`): both must accept and refuse the same files
 * (tools/test_google_proof.sh).
 */
public final class GoogleProof {
    public static final String KEY_HEADER = "gbos86-google-ota-key 1";
    /** Larger than any real payload metadata (17068098's is 945 KB). */
    public static final int MAX_SIZE = 64 << 20;
    private static final byte[] SHA256_DIGEST_INFO = Util.unhex("3031300d060960864801650304020105000420");
    private static final Pattern NAME = Pattern.compile("[a-z0-9_]+");

    public static final class Key {
        public final int bits;
        public final BigInteger n, e;
        Key(int bits, BigInteger n, BigInteger e) { this.bits = bits; this.n = n; this.e = e; }
    }

    public static final class Part {
        public final String name, newSha256, oldSha256;
        public final long newSize, oldSize;
        Part(String name, long newSize, String newSha256, long oldSize, String oldSha256) {
            this.name = name; this.newSize = newSize; this.newSha256 = newSha256; this.oldSize = oldSize; this.oldSha256 = oldSha256;
        }
        /** "NAME NEW_SIZE NEW_SHA OLD_SIZE OLD_SHA", as sysupdate.sh google-proof prints it. */
        @Override public String toString() {
            return name + " " + newSize + " " + newSha256 + " " + (oldSha256 == null ? "- -" : oldSize + " " + oldSha256);
        }
    }

    public final List<Part> parts;
    public final long maxTimestamp;
    public final int blockSize;

    private GoogleProof(List<Part> parts, long maxTimestamp, int blockSize) {
        this.parts = Collections.unmodifiableList(parts); this.maxTimestamp = maxTimestamp; this.blockSize = blockSize;
    }

    public Part part(String name) {
        for (Part p : parts) if (p.name.equals(name)) return p;
        return null;
    }

    /** dessert/google-ota.pub: the header line, then "rsa BITS E MODULUS_HEX" (BITS 2048|3072|4096, E 3|65537); later lines are comments. */
    public static Key parseKey(String text) throws IOException {
        String[] l = text.split("\n", -1);
        if (l.length < 2 || !KEY_HEADER.equals(l[0])) throw new IOException("not a Project Dessert x86 Google OTA key file");
        String[] w = l[1].split(" ", -1);
        if (w.length != 4 || !"rsa".equals(w[0]) || !w[1].matches("2048|3072|4096") || !w[2].matches("3|65537") || !w[3].matches("[0-9A-Fa-f]+"))
            throw new IOException("bad Google OTA key line");
        int bits = Integer.parseInt(w[1]);
        BigInteger n = new BigInteger(w[3], 16);
        if (w[3].length() != bits / 4 || n.bitLength() != bits) throw new IOException("the Google OTA key is not " + bits + " bits");
        return new Key(bits, n, new BigInteger(w[2]));
    }

    /** Checks the proof's signature and reads its manifest; throws (with the reason) unless both are good. */
    public static GoogleProof verify(byte[] proof, Key key) throws IOException {
        if (proof.length < 24 || proof.length > MAX_SIZE) throw new IOException("the proof has a bad size");
        if (proof[0] != 'C' || proof[1] != 'r' || proof[2] != 'A' || proof[3] != 'U') throw new IOException("not an OTA payload (no CrAU)");
        long version = be(proof, 4, 8), ms = be(proof, 12, 8), ss = be(proof, 20, 4);
        if (version != 2) throw new IOException("OTA payload version " + version + " (only 2 is known)");
        if (ms <= 0 || ss <= 0 || 24 + ms + ss != proof.length)
            throw new IOException("the proof's sizes do not add up (manifest " + ms + ", signature " + ss + ", file " + proof.length + ")");
        int me = 24 + (int) ms;
        byte[] h;
        try {
            MessageDigest d = MessageDigest.getInstance("SHA-256");
            d.update(proof, 0, me);
            h = d.digest();
        } catch (Exception x) { throw new IOException(x); }
        List<byte[]> sigs = signatures(proof, me, proof.length, key.bits / 8);
        if (sigs.isEmpty()) throw new IOException("the proof has no " + key.bits + "-bit signature");
        boolean ok = false;
        for (byte[] s : sigs) if (rsaOk(s, h, key)) { ok = true; break; }
        if (!ok) throw new IOException("bad signature: the proof was not signed with Google's OTA key, or it was changed");
        return manifest(proof, 24, me);
    }

    static boolean rsaOk(byte[] sig, byte[] hash, Key k) {
        BigInteger s = new BigInteger(1, sig);
        if (s.compareTo(k.n) >= 0) return false;
        byte[] m = s.modPow(k.e, k.n).toByteArray();
        int w = k.bits / 8;
        byte[] got = new byte[w];
        int c = Math.min(m.length, w);
        System.arraycopy(m, m.length - c, got, w - c, c);
        if (m.length > w && m[0] != 0) return false;
        byte[] want = new byte[w];
        want[1] = 1;
        int ps = w - 3 - SHA256_DIGEST_INFO.length - 32;
        Arrays.fill(want, 2, 2 + ps, (byte) 0xff);
        System.arraycopy(SHA256_DIGEST_INFO, 0, want, 3 + ps, SHA256_DIGEST_INFO.length);
        System.arraycopy(hash, 0, want, w - 32, 32);
        return MessageDigest.isEqual(got, want);
    }

    /** Signatures { repeated Signature signatures = 1 { data = 2; fixed32 unpadded_signature_size = 3 } }: data cut to its unpadded size. */
    static List<byte[]> signatures(byte[] b, int start, int end, int want) throws IOException {
        List<byte[]> out = new ArrayList<>();
        Pb p = new Pb(b, start, end);
        while (p.more()) {
            long t = p.varint();
            if (t != 10) break;
            int e = p.lenEnd();
            byte[] d = null;
            long u = 0;
            while (p.pos < e) {
                long t2 = p.varint();
                if (t2 == 18) { int de = p.lenEnd(); d = Arrays.copyOfRange(b, p.pos, de); p.pos = de; }
                else if (t2 == 29) u = p.fixed32();
                else if (t2 == 8) p.varint();
                else return out; // as sysupdate.sh: stop at anything else
            }
            if (d == null) continue;
            if (u == 0) u = d.length;
            if (u == want && d.length >= u) out.add(Arrays.copyOf(d, (int) u));
        }
        return out;
    }

    /** DeltaArchiveManifest: block_size 3, partitions 13 (name 1, old_partition_info 6, new_partition_info 7; size 1, hash 2), max_timestamp 14. */
    static GoogleProof manifest(byte[] b, int start, int end) throws IOException {
        Pb p = new Pb(b, start, end);
        List<Part> parts = new ArrayList<>();
        Set<String> seen = new HashSet<>();
        long bs = -1, mt = -1;
        while (p.more()) {
            long t = p.varint();
            if (t == 24) bs = p.varint();
            else if (t == 112) mt = p.varint();
            else if (t == 106) {
                int e = p.lenEnd();
                String name = null;
                long[] ni = null, oi = null;
                String[] nh = new String[1], oh = new String[1];
                while (p.pos < e) {
                    long t2 = p.varint();
                    if (t2 == 10) { int ne = p.lenEnd(); name = new String(b, p.pos, ne - p.pos, StandardCharsets.ISO_8859_1); p.pos = ne; }
                    else if (t2 == 50) oi = info(p, oh);
                    else if (t2 == 58) ni = info(p, nh);
                    else p.skip(t2);
                }
                if (p.pos != e || name == null || !NAME.matcher(name).matches() || ni == null || ni[0] < 0 || nh[0] == null || nh[0].length() != 64
                        || !seen.add(name)) throw new IOException("the proof's manifest has a bad partition entry " + name);
                parts.add(new Part(name, ni[0], nh[0], oi == null ? -1 : oi[0], oi == null ? null : oh[0]));
            } else p.skip(t);
        }
        if (p.pos != end || bs <= 0 || bs > Integer.MAX_VALUE || mt < 0) throw new IOException("the proof's manifest has no block_size or max_timestamp");
        if (parts.isEmpty()) throw new IOException("the proof names no partitions");
        return new GoogleProof(parts, mt, (int) bs);
    }

    private static long[] info(Pb p, String[] hash) throws IOException {
        int e = p.lenEnd();
        long size = -1;
        while (p.pos < e) {
            long t = p.varint();
            if (t == 8) size = p.varint();
            else if (t == 18) { int he = p.lenEnd(); hash[0] = hex(p.b, p.pos, he); p.pos = he; }
            else p.skip(t);
        }
        if (p.pos != e) throw new IOException("bad partition info");
        return new long[] {size};
    }

    private static String hex(byte[] b, int from, int to) {
        StringBuilder sb = new StringBuilder();
        for (int i = from; i < to; i++) sb.append(String.format("%02x", b[i] & 255));
        return sb.toString();
    }

    private static long be(byte[] b, int off, int n) {
        long v = 0;
        for (int i = 0; i < n; i++) v = (v << 8) | (b[off + i] & 255);
        return v;
    }

    /** A minimal protobuf reader over b[pos, end). */
    private static final class Pb {
        final byte[] b;
        int pos;
        final int end;
        Pb(byte[] b, int pos, int end) { this.b = b; this.pos = pos; this.end = end; }
        boolean more() { return pos < end; }
        long varint() throws IOException {
            long v = 0;
            for (int s = 0; s < 64; s += 7) {
                if (pos >= end) throw new IOException("the proof is cut off");
                int c = b[pos++] & 255;
                v |= (long) (c & 127) << s;
                if (c < 128) return v;
            }
            throw new IOException("bad varint in the proof");
        }
        long fixed32() throws IOException {
            if (pos + 4 > end) throw new IOException("the proof is cut off");
            long v = (b[pos] & 255) | (b[pos + 1] & 255) << 8 | (b[pos + 2] & 255) << 16 | (long) (b[pos + 3] & 255) << 24;
            pos += 4;
            return v;
        }
        int lenEnd() throws IOException {
            long l = varint();
            if (l < 0 || l > end - pos) throw new IOException("the proof is cut off");
            return pos + (int) l;
        }
        void skip(long t) throws IOException {
            switch ((int) (t & 7)) {
                case 0: varint(); break;
                case 1: if (pos + 8 > end) throw new IOException("cut off"); pos += 8; break;
                case 2: pos = lenEnd(); break;
                case 5: if (pos + 4 > end) throw new IOException("cut off"); pos += 4; break;
                default: throw new IOException("bad wire type in the proof");
            }
        }
    }
}
