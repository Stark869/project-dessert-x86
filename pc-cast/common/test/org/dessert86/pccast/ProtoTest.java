package org.dessert86.pccast;

/**
 * Plain-Java tests of the PC Cast wire protocol (pure Java, no Android, no network).
 * Run by tools/test_pccast_core.sh. Prints one line per check; any FAIL exits the suite non-zero.
 */
public class ProtoTest {
    static int fails = 0;
    static void ok(String m) { System.out.println("ok - " + m); }
    static void bad(String m) { System.out.println("FAIL: " + m); fails++; }
    static void check(String m, boolean c) { if (c) ok(m); else bad(m); }
    interface Body { void run() throws Exception; }
    static void throwsWith(String m, String needle, Body b) {
        try { b.run(); bad(m + " (no error)"); }
        catch (Exception e) {
            if (e.getMessage() != null && e.getMessage().contains(needle)) ok(m);
            else bad(m + " (wrong error: " + e + ")");
        }
    }
    static boolean eq(byte[] a, byte[] b) {
        if (a.length != b.length) return false;
        for (int i = 0; i < a.length; i++) if (a[i] != b[i]) return false;
        return true;
    }

    public static void main(String[] a) {
        // hello round-trip
        Hello h = Proto.decodeHello(Proto.encodeHello(123456, "Pixel 9 Pro"));
        check("hello version", h.version == 2);
        check("hello code", h.code == 123456);
        check("hello name", h.name.equals("Pixel 9 Pro"));
        String umlauts = new String(new char[50]).replace("\0", "\u00e4") + "x";
        check("a long name is cut between two letters", Proto.decodeHello(Proto.encodeHello(1, umlauts)).name.equals(umlauts.substring(0, 32)));
        check("line breaks in a name do not reach the laptop's screen", Proto.decodeHello(Proto.encodeHello(1, "a\nb")).name.equals("a b"));
        byte[] cut = java.util.Arrays.copyOf(Proto.encodeHello(1, "Pixel"), 14);
        throwsWith("hello with half a name rejected", "short", () -> Proto.decodeHello(cut));

        // magic prefix
        byte[] hello = Proto.encodeHello(1, "");
        byte[] magic = "DCAST1".getBytes();
        boolean pre = true;
        for (int i = 0; i < magic.length; i++) if (hello[i] != magic[i]) pre = false;
        check("hello starts with magic", pre);

        // bad magic / short / bad version
        byte[] flipped = Proto.encodeHello(7, "x"); flipped[0] ^= 0x5A;
        throwsWith("hello bad magic rejected", "bad magic", () -> Proto.decodeHello(flipped));
        throwsWith("hello short rejected", "short", () -> Proto.decodeHello(new byte[]{1, 2, 3}));
        byte[] badVer = Proto.encodeHello(7, "x"); badVer[6] = 1;
        throwsWith("hello bad version rejected", "bad version", () -> Proto.decodeHello(badVer));

        // hello reply
        Proto.HelloReply r = Proto.decodeHelloReply(Proto.encodeHelloReply(Proto.REPLY_OK, 2256, 1504));
        check("reply ok", r.answer == Proto.REPLY_OK);
        check("reply width", r.width == 2256);
        check("reply height", r.height == 1504);

        // frame header
        FrameHeader fh = Proto.decodeFrameHeader(Proto.encodeFrameHeader(Proto.TYPE_FRAME, 40000));
        check("frame header type", fh.type == Proto.TYPE_FRAME);
        check("frame header len", fh.len == 40000);

        throwsWith("a message of 2 GB is refused", "bad length", () -> Proto.decodeFrameHeader(new byte[] {2, -1, -1, -1, 127}));
        throwsWith("a negative length is refused", "bad length", () -> Proto.decodeFrameHeader(new byte[] {2, -1, -1, -1, -1}));

        // upstream sizes agree with what is sent
        check("touch size", Proto.encodeTouch(0, 0, 1, 1).length == 1 + Proto.upstreamRest(Proto.TYPE_TOUCH));
        check("ping size", Proto.encodePing(5).length == 1 + Proto.upstreamRest(Proto.TYPE_PING));
        check("unknown type has no size", Proto.upstreamRest(99) == -1);

        // frame payload
        Proto.Frame f = Proto.decodeFramePayload(Proto.encodeFramePayload(1234567L, true, new byte[]{1, 2, 3}));
        check("frame pts", f.ptsUs == 1234567L);
        check("frame keyframe", f.keyframe);
        check("frame avc", eq(f.avc, new byte[]{1, 2, 3}));

        // touch
        Touch t = Proto.decodeTouch(Proto.encodeTouch(Proto.ACTION_MOVE, 0, 1000, 0));
        check("touch action", t.action == Proto.ACTION_MOVE);
        check("touch pid", t.pointerId == 0);
        check("touch x", t.xPerMille == 1000);
        check("touch y", t.yPerMille == 0);
        throwsWith("touch short rejected", "short", () -> Proto.decodeTouch(new byte[]{1, 2, 3}));

        System.out.println(fails == 0 ? "PCCAST_PROTO_TEST_PASS" : ("PCCAST_PROTO_TEST_FAIL " + fails));
        if (fails != 0) System.exit(1);
    }
}
