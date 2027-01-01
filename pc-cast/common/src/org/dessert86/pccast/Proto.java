package org.dessert86.pccast;

/**
 * PC Cast wire protocol: encoders/decoders for the LAN connection between the laptop "PC Cast" app and the phone
 * "Dessert Cast" app, plus the laptop app -> root uinput helper inject opcode. Pure Java, no android.* imports, all
 * little-endian. Decoders validate length first and throw IllegalArgumentException("short") before indexing, so a
 * truncated read is a clean protocol error, never an ArrayIndexOutOfBounds.
 *
 * Frame layout on the wire:
 *   hello (phone->laptop):      "DCAST1"(6) + u8 version + u32 code + u8 length + the phone's name (UTF-8)
 *   helloReply (laptop->phone): u8 answer + u16 width + u16 height; the answer WAIT is followed by another reply
 *   downstream header:          u8 type + u32 len, followed by len payload bytes
 *     CONFIG payload:           raw SPS/PPS (codec config) bytes
 *     FRAME payload:            u64 ptsUs + u8 keyframe + AVC (Annex-B) bytes
 *     PONG payload:             the u32 of the ping
 *   upstream ping:              u8 TYPE_PING + u32 any number, comes back as PONG
 *   upstream refresh:           u8 TYPE_REFRESH: the phone needs a whole picture (its decoder started anew)
 *   upstream touch:             u8 TYPE_TOUCH + u8 action + u8 pid + u16 xPerMille + u16 yPerMille
 *   inject opcode (app->helper):u8 action + u8 pid + u16 absX + u16 absY   (abs in 0..32767)
 */
public final class Proto {
    private Proto() {}

    public static final byte[] MAGIC = {'D', 'C', 'A', 'S', 'T', '1'};
    public static final int VERSION = 2;

    /** Default TCP port the laptop serves on and the phone connects to. */
    public static final int DEFAULT_PORT = 7337;

    public static final int TYPE_CONFIG = 1;
    public static final int TYPE_FRAME = 2;
    public static final int TYPE_PONG = 3;

    /** The largest message a phone takes: a whole picture is far smaller, so a longer one is a broken connection. */
    public static final int MAX_PAYLOAD = 16 << 20;

    public static final int TYPE_TOUCH = 1;
    public static final int TYPE_PING = 2;
    public static final int TYPE_REFRESH = 3;

    /** Answers to a hello. */
    public static final int REPLY_WRONG_CODE = 0;
    public static final int REPLY_OK = 1;
    public static final int REPLY_WAIT = 2;
    public static final int REPLY_REFUSED = 3;

    public static final int ACTION_DOWN = 0;
    public static final int ACTION_MOVE = 1;
    public static final int ACTION_UP = 2;

    // ---- little-endian helpers ----
    private static void need(byte[] b, int n) {
        if (b == null || b.length < n) throw new IllegalArgumentException("short");
    }
    private static void putU16(byte[] b, int off, int v) {
        b[off] = (byte) (v & 0xFF); b[off + 1] = (byte) ((v >> 8) & 0xFF);
    }
    private static int getU16(byte[] b, int off) {
        return (b[off] & 0xFF) | ((b[off + 1] & 0xFF) << 8);
    }
    private static void putU32(byte[] b, int off, int v) {
        for (int i = 0; i < 4; i++) b[off + i] = (byte) ((v >> (8 * i)) & 0xFF);
    }
    static int getU32(byte[] b, int off) {
        return (b[off] & 0xFF) | ((b[off + 1] & 0xFF) << 8) | ((b[off + 2] & 0xFF) << 16) | ((b[off + 3] & 0xFF) << 24);
    }
    private static void putU64(byte[] b, int off, long v) {
        for (int i = 0; i < 8; i++) b[off + i] = (byte) ((v >> (8 * i)) & 0xFF);
    }
    private static long getU64(byte[] b, int off) {
        long v = 0;
        for (int i = 0; i < 8; i++) v |= (long) (b[off + i] & 0xFF) << (8 * i);
        return v;
    }

    // ---- hello ----
    public static final int HELLO_HEAD = 12;

    public static byte[] encodeHello(int code, String name) {
        byte[] n = name.getBytes(java.nio.charset.StandardCharsets.UTF_8);
        int len = Math.min(n.length, 64);
        while (len < n.length && len > 0 && (n[len] & 0xC0) == 0x80) len--;   // no half letter at the end
        byte[] b = new byte[HELLO_HEAD + len];
        System.arraycopy(MAGIC, 0, b, 0, MAGIC.length);
        b[MAGIC.length] = (byte) VERSION;
        putU32(b, MAGIC.length + 1, code);
        b[HELLO_HEAD - 1] = (byte) len;
        System.arraycopy(n, 0, b, HELLO_HEAD, len);
        return b;
    }

    /** How long a hello with this head is in all. Throws if it is none of ours. */
    public static int helloLength(byte[] head) {
        need(head, HELLO_HEAD);
        for (int i = 0; i < MAGIC.length; i++) if (head[i] != MAGIC[i]) throw new IllegalArgumentException("bad magic");
        int version = head[MAGIC.length] & 0xFF;
        if (version != VERSION) throw new IllegalArgumentException("bad version " + version);
        int len = head[HELLO_HEAD - 1] & 0xFF;
        if (len > 64) throw new IllegalArgumentException("name too long");
        return HELLO_HEAD + len;
    }

    public static Hello decodeHello(byte[] b) {
        int all = helloLength(b);
        need(b, all);
        String name = new String(b, HELLO_HEAD, all - HELLO_HEAD, java.nio.charset.StandardCharsets.UTF_8);
        return new Hello(VERSION, getU32(b, MAGIC.length + 1), name.replaceAll("\\p{Cntrl}", " ").trim());
    }

    // ---- hello reply ----
    public static final class HelloReply {
        public final int answer; public final int width; public final int height;
        public HelloReply(int answer, int width, int height) { this.answer = answer; this.width = width; this.height = height; }
    }
    public static byte[] encodeHelloReply(int answer, int width, int height) {
        byte[] b = new byte[1 + 2 + 2];
        b[0] = (byte) answer;
        putU16(b, 1, width); putU16(b, 3, height);
        return b;
    }
    public static HelloReply decodeHelloReply(byte[] b) {
        need(b, 5);
        return new HelloReply(b[0] & 0xFF, getU16(b, 1), getU16(b, 3));
    }

    // ---- ping ----
    public static byte[] encodePing(int number) {
        byte[] b = new byte[5];
        b[0] = (byte) TYPE_PING; putU32(b, 1, number);
        return b;
    }

    /** Bytes that follow the type of an upstream message, or -1 for a type we do not know. */
    public static int upstreamRest(int type) {
        switch (type) {
            case TYPE_TOUCH: return 6;
            case TYPE_PING: return 4;
            case TYPE_REFRESH: return 0;
            default: return -1;
        }
    }

    // ---- downstream frame header ----
    public static byte[] encodeFrameHeader(int type, int len) {
        byte[] b = new byte[1 + 4];
        b[0] = (byte) type; putU32(b, 1, len);
        return b;
    }
    public static FrameHeader decodeFrameHeader(byte[] b) {
        need(b, 5);
        int len = getU32(b, 1);
        if (len < 0 || len > MAX_PAYLOAD) throw new IllegalArgumentException("bad length " + len);
        return new FrameHeader(b[0] & 0xFF, len);
    }

    // ---- frame payload ----
    public static final class Frame {
        public final long ptsUs; public final boolean keyframe; public final byte[] avc;
        public Frame(long ptsUs, boolean keyframe, byte[] avc) { this.ptsUs = ptsUs; this.keyframe = keyframe; this.avc = avc; }
    }
    public static byte[] encodeFramePayload(long ptsUs, boolean keyframe, byte[] avc) {
        byte[] b = new byte[8 + 1 + avc.length];
        putU64(b, 0, ptsUs);
        b[8] = (byte) (keyframe ? 1 : 0);
        System.arraycopy(avc, 0, b, 9, avc.length);
        return b;
    }
    public static Frame decodeFramePayload(byte[] b) {
        need(b, 9);
        byte[] avc = new byte[b.length - 9];
        System.arraycopy(b, 9, avc, 0, avc.length);
        return new Frame(getU64(b, 0), b[8] != 0, avc);
    }

    // ---- upstream touch ----
    public static byte[] encodeTouch(int action, int pointerId, int xPerMille, int yPerMille) {
        byte[] b = new byte[1 + 1 + 1 + 2 + 2];
        b[0] = (byte) TYPE_TOUCH; b[1] = (byte) action; b[2] = (byte) pointerId;
        putU16(b, 3, xPerMille); putU16(b, 5, yPerMille);
        return b;
    }
    public static Touch decodeTouch(byte[] b) {
        need(b, 7);
        if ((b[0] & 0xFF) != TYPE_TOUCH) throw new IllegalArgumentException("not a touch packet");
        return new Touch(b[1] & 0xFF, b[2] & 0xFF, getU16(b, 3), getU16(b, 5));
    }

    // ---- inject opcode (laptop app -> root uinput helper), 6 bytes ----
    public static final class Inject {
        public final int action; public final int absX; public final int absY;
        public Inject(int action, int absX, int absY) { this.action = action; this.absX = absX; this.absY = absY; }
    }
    public static byte[] encodeInject(int action, int absX, int absY) {
        byte[] b = new byte[6];
        b[0] = (byte) action; b[1] = 0; // b[1] reserved for a pointer id (single pointer in v1)
        putU16(b, 2, absX); putU16(b, 4, absY);
        return b;
    }
    public static Inject decodeInject(byte[] b) {
        need(b, 6);
        return new Inject(b[0] & 0xFF, getU16(b, 2), getU16(b, 4));
    }
}
