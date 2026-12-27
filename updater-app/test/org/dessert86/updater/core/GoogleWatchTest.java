package org.dessert86.updater.core;

import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * Tests of GoogleWatch (tools/test_google_watch.sh runs it): DIR holds checkin.hex (tools/ota_check.py's request for the fingerprint
 * below), catalog.json, and ota.zip (an OTA-like zip: stored payload.bin, deflated metadata). No network.
 */
public final class GoogleWatchTest {
    static int failed;
    static final String FP = "google/lapis/lapis:16/CL3B.260622.276.R4/16833189:user/release-keys";

    static void check(String what, boolean ok, String detail) {
        System.out.println((ok ? "ok   " : "FAIL ") + what + (ok || detail == null ? "" : " (" + detail + ")"));
        if (!ok) failed++;
    }

    static String hex(byte[] b) {
        StringBuilder sb = new StringBuilder();
        for (byte x : b) sb.append(String.format("%02x", x & 255));
        return sb.toString();
    }

    static boolean refused(Runnable r) {
        try { r.run(); return false; } catch (RuntimeException e) { return true; }
    }

    public static void main(String[] a) throws Exception {
        File d = new File(a[0]);

        GoogleWatch.Fingerprint f = GoogleWatch.Fingerprint.parse(FP);
        check("fingerprint parsed", f != null && f.device.equals("lapis") && f.release.equals("16") && f.buildId.equals("CL3B.260622.276.R4")
                && f.build == 16833189, null);
        check("bad fingerprints refused", GoogleWatch.Fingerprint.parse("google/lapis/lapis:16/CL3B/x:user/release-keys") == null
                && GoogleWatch.Fingerprint.parse("lapis") == null && GoogleWatch.Fingerprint.parse(null) == null
                && GoogleWatch.Fingerprint.parse("g/l/la pis:16/CL3B.1/1:user/k") == null, null);

        String want = new String(Files.readAllBytes(new File(d, "checkin.hex").toPath()), StandardCharsets.US_ASCII).trim();
        String got = hex(GoogleWatch.checkinRequest(f, 1750000000L));
        check("check-in request equals tools/ota_check.py's, byte for byte", got.equals(want), got.length() + " vs " + want.length());

        // an answer like Google's: other settings, then update_url / update_size_value, gzipped
        String url = "https://ota.googlezip.net/packages/ota-api/package/5905045eb21d0f4581cf6cd344534f141a3a9b55.zip";
        byte[] ans = GoogleWatch.cat(GoogleWatch.field(2, 123), GoogleWatch.field(5, GoogleWatch.cat(GoogleWatch.field(1, "gms:x"), GoogleWatch.field(2, "1"))),
                GoogleWatch.field(5, GoogleWatch.cat(GoogleWatch.field(1, "update_url"), GoogleWatch.field(2, url))),
                GoogleWatch.field(5, GoogleWatch.cat(GoogleWatch.field(1, "update_size_value"), GoogleWatch.field(2, "120516481"))));
        Map<String, String> s = GoogleWatch.parseCheckin(GoogleWatch.gzip(ans));
        GoogleWatch.Offer o = GoogleWatch.offerFrom(s);
        check("check-in answer: offer read (gzipped)", o != null && o.url.equals(url) && o.size == 120516481, String.valueOf(s));
        check("check-in answer without update_url: no offer", GoogleWatch.offerFrom(GoogleWatch.parseCheckin(GoogleWatch.field(2, 1))) == null, null);
        Map<String, String> evil = new LinkedHashMap<>();
        evil.put("update_url", "https://example.com/x.zip");
        boolean refusedUrl;
        try { GoogleWatch.offerFrom(evil); refusedUrl = false; } catch (IOException e) { refusedUrl = true; }
        check("check-in answer: an address outside Google's OTA server is refused", refusedUrl, null);
        boolean refusedJunk;
        try { GoogleWatch.parseCheckin(new byte[] {(byte) 0x2a, (byte) 0xff}); refusedJunk = false; } catch (IOException e) { refusedJunk = true; }
        check("check-in answer: malformed protobuf is refused", refusedJunk, null);

        List<GoogleWatch.Image> c = GoogleWatch.parseCatalog(Files.readAllBytes(new File(d, "catalog.json").toPath()), "lapis");
        check("catalog: lapis entries only, newest first", c.size() == 2 && c.get(0).build == 17068098 && c.get(1).build == 16833189, "n=" + c.size());
        check("catalog: fields", c.get(0).version.equals("CL3B.260622.301.R2") && c.get(0).channel.equals("STABLE")
                && c.get(0).url.equals("https://dl.google.com/dl/edgedl/device/recovery/lapis-user/17068098/recovery.zip"), c.get(0).url);
        check("catalog: a non-Google URL is dropped", c.get(1).url.isEmpty(), c.get(1).url);
        boolean badJson;
        try { GoogleWatch.parseCatalog("[{\"device\": \"lapis\",".getBytes(StandardCharsets.UTF_8), "lapis"); badJson = false; } catch (IOException e) { badJson = true; }
        check("catalog: truncated JSON is refused", badJson, null);

        Map<String, String> m = GoogleWatch.packageMetadata(new GoogleImage.FileSource(new File(d, "ota.zip")));
        GoogleWatch.Offer p = new GoogleWatch.Offer();
        GoogleWatch.fillFromMetadata(p, m);
        check("package metadata read from the zip", p.delta() && p.pre.equals(FP) && p.postBuild() == 17068098
                && p.postVersion().equals("CL3B.260622.301.R2") && p.patch.equals("2026-12-01"), String.valueOf(m));

        System.out.println(failed == 0 ? "GOOGLE_WATCH_JAVA_PASS" : failed + " FAILED");
        System.exit(failed == 0 ? 0 : 1);
    }
}
