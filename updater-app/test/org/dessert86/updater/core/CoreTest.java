package org.dessert86.updater.core;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.RandomAccessFile;
import java.nio.file.Files;

/**
 * Plain-Java tests of the app's core (tools/test_updater_core.sh prepares the files: Google-like zips, the reference super.img made
 * by tools/fetch_google_parts.py + usb/make_super.py, signed feeds, tars, a local Range server). Prints one line per check.
 */
public class CoreTest {
    static int fails = 0;
    static File T;
    static String port;

    static void ok(String m) { System.out.println("ok - " + m); }
    static void bad(String m) { System.out.println("FAIL: " + m); fails++; }
    static void check(String m, boolean c) { if (c) ok(m); else bad(m); }
    interface Body { void run() throws Exception; }
    static void throwsWith(String m, String needle, Body b) {
        try {
            b.run();
            bad(m + " (no error)");
        } catch (Exception e) {
            if (e.getMessage() != null && e.getMessage().contains(needle)) ok(m);
            else bad(m + " (wrong error: " + e + ")");
        }
    }
    static byte[] read(String name) throws IOException { return Files.readAllBytes(new File(T, name).toPath()); }
    static String text(String name) throws IOException { return new String(read(name), "US-ASCII").trim(); }
    static String sha(File f) throws IOException { return Util.sha256Hex(f, null); }

    public static void main(String[] a) throws Exception {
        T = new File(a[0]);
        port = a[1];
        Http.allowPlainHttpForTests = true;
        String mod = text("key.mod"), other = text("other.mod");

        // ---- feed
        Feed f = Feed.parseSigned(read("feed.good"), mod);
        check("feed: parses and verifies", f.seq == 4242 && f.googleBuild == 16000001 && f.asset("full") != null && f.googleParts.size() == 2
                && f.canRebuildSuper() && f.bases.size() == 1 && f.notes.size() == 1);
        check("feed: google_version, named by build number", "CL3B.260622.276.R5".equals(f.googleVersion)
                && ("build " + f.googleBuild).equals(Feed.googleName(f.googleVersion, f.googleBuild)));
        check("googleName: build number, never the .R suffix", "build 16658739".equals(Feed.googleName(null, 16658739))
                && "build 16833189".equals(Feed.googleName("CL3B.260622.286.R2", 16833189))
                && "CL3B.260622.286.R2".equals(Feed.googleName("CL3B.260622.286.R2", 0))
                && "unknown".equals(Feed.googleName(null, 0)) && "unknown".equals(Feed.googleName("", 0)));
        check("feed: no DESSERT Update line = no number", f.number() == 0 && "update 4242".equals(f.label())
                && "Update 4242".equals(f.title()) && "Project Dessert x86 update 4242".equals(f.name()) && f.notes().size() == 1);
        {   // main-repository numbering: the first note "DESSERT Update #N" names the update and is not shown as a note
            StringBuilder nb = new StringBuilder(); int n = 0; boolean put = false;
            for (String l : new String(read("feed.good"), "US-ASCII").split("\n")) {
                if (l.startsWith("end ") || l.startsWith("rsa3072-sha256 ")) continue;
                if (!put && l.startsWith("note ")) { nb.append("note DESSERT Update #7\n"); n++; put = true; }
                nb.append(l).append('\n'); n++;
            }
            Feed g = Feed.parse(nb.append("end ").append(n).append('\n').toString());
            check("feed: DESSERT Update #7 from the first note", g.number() == 7 && "DESSERT Update #7".equals(g.label())
                    && "DESSERT Update #7".equals(g.title()) && "DESSERT Update #7".equals(g.name()));
            check("feed: the number line is not listed as a note", g.notes().size() == 1 && g.notes().get(0).equals(f.notes().get(0))
                    && g.notes.size() == 2);
            check("feed: only an exact first note counts", Feed.numberOf("DESSERT Update #0") == 0 && Feed.numberOf("DESSERT Update #12 fix") == 0
                    && Feed.numberOf("dessert update #3") == 0 && Feed.numberOf("DESSERT Update #12") == 12 && Feed.numberOf(null) == 0);
            check("label: installed seq with a remembered number", "DESSERT Update #3".equals(Feed.name(202612051200L, 3))
                    && "Project Dessert x86 update 202612051200".equals(Feed.name(202612051200L, 0)));
        }
        throwsWith("feed: a malformed google_version is refused", "google_version", () -> Feed.parseSigned(read("feed.badversion"), mod));
        throwsWith("feed: another key is refused", "signature", () -> Feed.parseSigned(read("feed.good"), other));
        byte[] t = read("feed.good");
        t[30] ^= 1;
        final byte[] tampered = t;
        throwsWith("feed: a changed byte is refused", "signature", () -> Feed.parseSigned(tampered, mod));
        throwsWith("feed: an unknown line is refused even when signed", "unknown line", () -> Feed.parseSigned(read("feed.unknown"), mod));
        throwsWith("feed: a wrong end count is refused", "end count", () -> Feed.parseSigned(read("feed.badend"), mod));
        throwsWith("feed: a non-Google zip address is refused", "bad google_zip", () -> Feed.parseSigned(read("feed.badurl"), mod));
        throwsWith("feed: no key installed", "signature", () -> Feed.parseSigned(read("feed.good"), null));

        // ---- make_super.py port
        File p1 = new File(T, "parts/system_a.img"), p2 = new File(T, "parts/vendor_a.img");
        SuperImage plan = SuperImage.plan(new String[] {"system_a", "vendor_a"}, new long[] {p1.length(), p2.length()});
        File mine = new File(T, "mine-super.img");
        try (RandomAccessFile raf = new RandomAccessFile(mine, "rw")) {
            raf.setLength(plan.total);
            plan.writeMetadata(raf);
            for (File p : new File[] {p1, p2}) {
                raf.seek(plan.part(p == p1 ? "system_a" : "vendor_a").offset);
                raf.write(Files.readAllBytes(p.toPath()));
            }
        }
        check("SuperImage: byte for byte make_super.py's super.img", sha(mine).equals(sha(new File(T, "exp/super.img"))));

        // ---- Google zip -> super.img
        File out = new File(T, "out/super.img");
        out.getParentFile().mkdirs();
        GoogleImage.buildSuper(new GoogleImage.FileSource(new File(T, "google.zip")), f, out, null, null);
        check("GoogleImage: deflated zip64 entry -> the published super.img", sha(out).equals(f.googleSuper.sha256));
        out.delete();
        GoogleImage.buildSuper(new GoogleImage.FileSource(new File(T, "google-stored.zip")), f, out, null, null);
        check("GoogleImage: stored entry -> the same super.img", sha(out).equals(f.googleSuper.sha256));
        out.delete();
        final long[] last = {0};
        GoogleImage.buildSuper(new GoogleImage.HttpSource("http://127.0.0.1:" + port + "/drop/google.zip", null), f, out,
                (ph, d, tot) -> last[0] = d, null);
        check("GoogleImage: over HTTP with a dropped connection (resumed, same Inflater) -> the same super.img",
                sha(out).equals(f.googleSuper.sha256) && last[0] > 0);
        Feed wrong = Feed.parseSigned(read("feed.wrongsize"), mod);
        throwsWith("GoogleImage: a partition of another size = another Google build, refused", "not the Google build",
                () -> GoogleImage.buildSuper(new GoogleImage.FileSource(new File(T, "google.zip")), wrong, out, null, null));
        check("GoogleImage: no half-built super.img is left after a refusal", !out.exists());
        Feed wrongData = Feed.parseSigned(read("feed.wrongsha"), mod);
        throwsWith("GoogleImage: same sizes but other data is refused, naming the partition", "vendor_a",
                () -> GoogleImage.buildSuper(new GoogleImage.FileSource(new File(T, "google.zip")), wrongData, out, null, null));
        final Util.Cancel c = new Util.Cancel();
        c.cancel();
        throwsWith("GoogleImage: stop", "stopped", () -> GoogleImage.buildSuper(new GoogleImage.FileSource(new File(T, "google.zip")), f, out, null, c));

        // ---- downloads with resume
        File dl = new File(T, "dl/bundle.tar");
        dl.getParentFile().mkdirs();
        String want = text("payload.sha");
        long size = new File(T, "payload.bin").length();
        try (FileOutputStream o = new FileOutputStream(dl.getPath() + ".part")) {
            o.write(read("payload.bin"), 0, 100000);
        }
        Http.download("http://127.0.0.1:" + port + "/payload.bin", dl, size, want, null, null);
        check("download: resumes a .part file and checks the hash", dl.isFile() && sha(dl).equals(want) && !new File(dl.getPath() + ".part").exists());
        dl.delete();
        Http.download("http://127.0.0.1:" + port + "/drop/payload.bin", dl, size, want, null, null);
        check("download: survives a dropped connection", sha(dl).equals(want));
        File dl2 = new File(T, "dl/other.tar");
        throwsWith("download: a file with another hash is refused and dropped", "damaged",
                () -> Http.download("http://127.0.0.1:" + port + "/payload.bin", dl2, size, "00" + want.substring(2), null, null));
        check("download: nothing kept after a hash mismatch", !dl2.exists() && !new File(dl2.getPath() + ".part").exists());
        throwsWith("download: https only", "non-https", () -> Http.download("http://example.com/x", dl2, 1, want, null, null));

        // ---- tar
        File ex = new File(T, "untar");
        ex.mkdirs();
        File top = Tar.extract(new File(T, "good.tar"), ex, null, null);
        check("tar: a ustar bundle (long paths) unpacks to its one top folder", top.getName().equals(text("good.top")));
        for (String evil : new String[] {"evil-symlink.tar", "evil-dotdot.tar", "evil-twotops.tar", "evil-abs.tar", "evil-hardlink.tar"}) {
            File d = new File(T, "untar-" + evil);
            d.mkdirs();
            throwsWith("tar: refuses " + evil, "tar", () -> Tar.extract(new File(T, evil), d, null, null));
        }

        // ---- RSA against openssl
        check("rsaVerify: openssl's signature checks out", Util.rsaVerify(read("msg.bin"), text("msg.sig"), mod));
        check("rsaVerify: not with another key", !Util.rsaVerify(read("msg.bin"), text("msg.sig"), other));

        // ---- bug report encryption (tools/open_report.sh decrypts it after this program: test_updater_core.sh)
        try (java.io.InputStream in = new java.io.FileInputStream(new File(T, "report.tar.gz"));
             java.io.OutputStream o = new java.io.FileOutputStream(new File(T, "report.enc"))) {
            ReportCrypto.encrypt(in, o, mod);
        }
        byte[] enc = read("report.enc");
        check("report: header and size (header + 384 + 16 + data + 32)", new String(enc, 0, ReportCrypto.HEADER.length(), "US-ASCII").equals(ReportCrypto.HEADER)
                && enc.length == ReportCrypto.HEADER.length() + 384 + 16 + read("report.tar.gz").length + 32);
        throwsWith("report: a 2048-bit key is refused", "RSA-3072", () -> ReportCrypto.encrypt(new java.io.ByteArrayInputStream(new byte[1]),
                new java.io.ByteArrayOutputStream(), mod.substring(256)));
        String url = ReportCrypto.issueUrl("owner/repo", "dessert86-0123abcd", 202611241104L, "R5", "dessert86-report-0123abcd-202611261200.zip");
        check("report: issue link names the report and the file, URL-encoded, no spaces", url.startsWith("https://github.com/owner/repo/issues/new?title=Bug%20report%20dessert86-0123abcd")
                && url.contains("dessert86-report-0123abcd-202611261200.zip") && !url.contains(" ") && !url.contains("\n"));

        // ---- the main page's PC info, memory and storage cards (SysInfo)
        SysInfo.Memory mem = SysInfo.memory("MemTotal:       16314916 kB\nMemFree:          812340 kB\nMemAvailable:    9842120 kB\n"
                + "Buffers:            1024 kB\nCached:          7000000 kB\nSwapTotal:       8157456 kB\nSwapFree:        8000000 kB\nHugePages_Total:       0\n");
        check("sysinfo: meminfo in bytes, MemAvailable preferred", mem.total == 16314916L * 1024 && mem.available == 9842120L * 1024
                && mem.used() == (16314916L - 9842120L) * 1024 && mem.swapUsed() == (8157456L - 8000000L) * 1024);
        check("sysinfo: lines without kB are counted as is", SysInfo.meminfo("HugePages_Total:       7\n").get("HugePages_Total") == 7L);
        SysInfo.Memory old = SysInfo.memory("MemTotal: 1000 kB\nMemFree: 100 kB\nCached: 300 kB\nBuffers: 50 kB\n");
        check("sysinfo: without MemAvailable, free + cached + buffers", old.available == 450L * 1024 && Math.abs(old.usedFraction() - 0.55f) < 1e-4);
        check("sysinfo: empty meminfo gives zeros, no division by zero", SysInfo.memory("").usedFraction() == 0f && SysInfo.memory(null).total == 0);
        check("sysinfo: Intel cpu name without (R)/(TM)", "11th Gen Intel Core i5-1145G7 @ 2.60GHz".equals(SysInfo.cpuName(
                "processor\t: 0\nvendor_id\t: GenuineIntel\nmodel name\t: 11th Gen Intel(R) Core(TM) i5-1145G7 @ 2.60GHz\nflags\t\t: fpu\n")));
        check("sysinfo: ARM uses Hardware before Processor, none gives null", "Qualcomm SM8250".equals(SysInfo.cpuName("Processor\t: AArch64\nHardware\t: Qualcomm SM8250\n"))
                && "AArch64".equals(SysInfo.cpuName("Processor\t: AArch64\n")) && SysInfo.cpuName("flags: x\n") == null);
        check("sysinfo: durations", SysInfo.duration(12 * 60000L).equals("12 min") && SysInfo.duration((4 * 60 + 12) * 60000L).equals("4 h 12 min")
                && SysInfo.duration((3 * 24 + 4) * 3600000L).equals("3 d 4 h"));
        check("sysinfo: clocks and percent", SysInfo.clock(4400000).equals("4.4 GHz") && SysInfo.clock(800000).equals("800 MHz")
                && SysInfo.percent(1, 3) == 33 && SysInfo.percent(5, 0) == 0 && SysInfo.percent(9, 4) == 100);

        // ---- automatic error reports (ErrorReports; the scan format is usb/sysupdate.sh errors, tools/test_error_scan.sh)
        {
            String scanOut = "current=6\nreport_url=https://relay.example/\nmodel=Latitude 7320 Detachable\n"
                    + "error boot=5 kind=app sig=ef5634663371 title=com.android.systemui crashed: java.lang.NullPointerException at com.android.systemui.Foo.bar\n"
                    + "error boot=4 kind=boot sig=7eb8ef19ff33 title=boot did not finish\n"
                    + "error boot=5 kind=native sig=7fa49ddca4b1 title=bad&title\n"
                    + "error boot=5 kind=weird sig=7fa49ddca4b2 title=x\n"
                    + "error boot=5 kind=kernel sig=XYZ title=x\nsomething else\n";
            ErrorReports.Scan sc = ErrorReports.parse(scanOut);
            check("errors: parse keeps good lines and drops a line with a bad title, kind or sig", sc.current == 6 && sc.errors.size() == 2
                    && "https://relay.example/".equals(sc.reportUrl) && "Latitude 7320 Detachable".equals(sc.model)
                    && "app".equals(sc.errors.get(0).kind) && sc.errors.get(0).boot == 5 && "ef5634663371".equals(sc.errors.get(0).sig));
            check("errors: parse of nothing", ErrorReports.parse("").errors.isEmpty() && ErrorReports.parse(null).current == 0);
            long now = 1_800_000_000_000L, day = 86_400_000L;
            ErrorReports.Found nx = ErrorReports.next(sc.errors, "", now);
            check("errors: next() picks the lowest boot", nx != null && nx.boot == 4 && "boot".equals(nx.kind));
            String log1 = ErrorReports.recordSent("", nx, now);
            ErrorReports.Found nx2 = ErrorReports.next(sc.errors, log1, now);
            check("errors: next() skips a pair already sent", nx2 != null && nx2.boot == 5 && "app".equals(nx2.kind));
            ErrorReports.Found again = new ErrorReports.Found(9, "app", "ef5634663371", "com.android.systemui crashed: x");
            String log2 = ErrorReports.recordSent(log1, nx2, now - 3 * day);
            check("errors: next() skips a signature sent 3 days ago from another boot",
                    ErrorReports.next(java.util.Collections.singletonList(again), log2, now) == null);
            String log3 = ErrorReports.recordSent(log1, nx2, now - 8 * day);
            check("errors: next() sends it again after 8 days",
                    ErrorReports.next(java.util.Collections.singletonList(again), log3, now) == again);
            check("errors: nothing left", ErrorReports.next(sc.errors, log2, now) == null);
            String big = "";
            for (int i = 0; i < 250; i++) big = ErrorReports.recordSent(big, new ErrorReports.Found(i, "boot", "7eb8ef19ff33", "boot did not finish"), now);
            check("errors: recordSent keeps 200 lines, the newest", big.split("\n").length == 200 && big.startsWith("sent 50 ") && big.contains("sent 249 "));
            check("errors: relayUrl: off, cfg URL, built-in, http refused", ErrorReports.relayUrl("off", "https://b.example/") == null
                    && "https://c.example/x".equals(ErrorReports.relayUrl("https://c.example/x", "https://b.example/"))
                    && "https://b.example/".equals(ErrorReports.relayUrl("", "https://b.example/"))
                    && "https://b.example/".equals(ErrorReports.relayUrl(null, "https://b.example/"))
                    && ErrorReports.relayUrl("", "") == null && ErrorReports.relayUrl("ftp://x", "") == null
                    && ErrorReports.relayUrl("https://x.example/a b", "") == null);
            check("errors: relayUrl: plain http only to 127.0.0.1 in tests", "http://127.0.0.1:8080/".equals(ErrorReports.relayUrl("http://127.0.0.1:8080/", ""))
                    && ErrorReports.relayUrl("http://relay.example/", "") == null);
            String[] h = ErrorReports.headers(nx2, 95, "16833189", "Latitude 7320 Detachable", "dessert86-0123abcd");
            check("errors: headers carry the 7 fields", h.length == 14 && "X-Dessert-Sig".equals(h[0]) && "ef5634663371".equals(h[1])
                    && "X-Dessert-Kind".equals(h[2]) && "app".equals(h[3]) && "X-Dessert-Title".equals(h[4]) && h[5].equals(nx2.title)
                    && "X-Dessert-Seq".equals(h[6]) && "95".equals(h[7]) && "X-Dessert-Google".equals(h[8]) && "16833189".equals(h[9])
                    && "X-Dessert-Model".equals(h[10]) && "Latitude 7320 Detachable".equals(h[11]) && "X-Dessert-Report".equals(h[12])
                    && "dessert86-0123abcd".equals(h[13]));
            check("errors: headers clean the Google build and model", "ab".equals(ErrorReports.headers(nx2, 0, "a b\n", "Mé\r\nX", "dessert86-0123abcd")[9])
                    && "MX".equals(ErrorReports.headers(nx2, 0, "", "Mé\r\nX", "dessert86-0123abcd")[11]));
            check("errors: bootsFor 8 MiB / 9 MiB with 2 / with 1", ErrorReports.bootsFor(8388608, 2) == 0 && ErrorReports.bootsFor(8388609, 2) == 1
                    && ErrorReports.bootsFor(9 << 20, 1) == -1 && ErrorReports.bootsFor(100, 1) == 0);
            check("errors: pendingExpired 6 vs 8 days", !ErrorReports.pendingExpired(now - 6 * day, now) && ErrorReports.pendingExpired(now - 8 * day, now));
            check("errors: outcome 200/400/413/429/503/-1", ErrorReports.outcome(200) == ErrorReports.Outcome.SENT
                    && ErrorReports.outcome(400) == ErrorReports.Outcome.DROP && ErrorReports.outcome(413) == ErrorReports.Outcome.DROP
                    && ErrorReports.outcome(429) == ErrorReports.Outcome.RETRY && ErrorReports.outcome(503) == ErrorReports.Outcome.RETRY
                    && ErrorReports.outcome(-1) == ErrorReports.Outcome.RETRY);
            byte[] ans = Http.post("http://127.0.0.1:" + port + "/relay/ok", new byte[1000], 4096, h);
            String as = new String(ans, "US-ASCII");
            check("errors: posting to the relay sends the headers and body", ErrorReports.issueOf(as) == 7 && as.contains("\"sig\":\"ef5634663371\"")
                    && as.contains("\"bytes\":1000"));
            int st = 0;
            try { Http.post("http://127.0.0.1:" + port + "/relay/busy", new byte[10], 4096, h); } catch (Http.StatusException e) { st = e.code; }
            check("errors: a refused post says its HTTP status (Http.StatusException)", st == 429);
            // ---- one-tap problem reports (docs/superpowers/specs/2026-12-22-one-tap-report-upload-design.md)
            ErrorReports.Found mr = ErrorReports.manual(new byte[] {(byte) 0xa1, 0x02, (byte) 0xff, 0, 0x10, 0x7f});
            String[] mh = ErrorReports.headers(mr, 95, "16833189", "Latitude 7320 Detachable", "dessert86-0123abcd");
            check("manual: fixed title, kind, 12 hex signature", "a102ff00107f".equals(mh[1]) && "manual".equals(mh[3]) && "Problem report".equals(mh[5]));
            check("manual: every failure has its own plain reason", ErrorReports.sendFailure(-1).contains("internet")
                    && ErrorReports.sendFailure(429).contains("hour") && ErrorReports.sendFailure(413).contains("too big")
                    && ErrorReports.sendFailure(400).contains("Save as file") && ErrorReports.sendFailure(502).contains("502"));
            check("errors: issue number from the relay's answer", ErrorReports.issueOf("{\"issue\":42,\"stored\":true}") == 42
                    && ErrorReports.issueOf("nonsense") == 0);
        }

        if (fails == 0) System.out.println("CORE_JAVA_PASS");
        else System.out.println(fails + " FAILED");
        System.exit(fails == 0 ? 0 : 1);
    }
}
