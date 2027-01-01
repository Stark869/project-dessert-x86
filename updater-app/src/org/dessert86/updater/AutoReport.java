package org.dessert86.updater;

import android.content.Context;

import org.dessert86.updater.core.ErrorReports;
import org.dessert86.updater.core.Http;
import org.dessert86.updater.core.ReportCrypto;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.HashMap;
import java.util.Map;

/**
 * Automatic error reports (docs/superpowers/specs/2026-12-15-auto-error-reports-design.md): only after the owner said yes
 * (Prefs.autoReports). One run (CheckJob.JOB_REPORT) sends at most one report: a report that could not be sent before, or else the
 * next new error the root scan (sysupdate.sh errors) found. The report is the Bug report card's (Report.collect), encrypted for the
 * maintainer; only the metadata in ErrorReports.headers travels unencrypted.
 */
final class AutoReport {
    private AutoReport() {}

    /** The owner said yes (the card or Settings): only boots from this one on are scanned. Not on the main thread (Root). */
    static void enable(Context c) throws Exception {
        Map<String, String> extra = new HashMap<>();
        extra.put("init", "1");
        Root.Result r = Root.call(c, "errors", extra, null);
        if (!r.ok) throw new Exception("The laptop could not answer: " + r.body);
        Prefs.setAutoReports(c, true, Math.max(1, ErrorReports.parse(r.body).current));
        CheckJob.scheduleReports(c, true);
    }

    /** The owner said no: nothing more is sent, not even a report collected before. */
    static synchronized void disable(Context c) {
        Prefs.setAutoReports(c, false, 0);
        CheckJob.scheduleReports(c, false);
        File dir = new File(c.getFilesDir(), "auto");
        new File(dir, "pending.enc").delete();
        new File(dir, "pending.meta").delete();
    }

    /** "Sent reports" for Settings, newest first: date · title · status. */
    static String historyText(Context c) {
        String[] ls = Prefs.reportHistory(c).split("\n");
        StringBuilder sb = new StringBuilder();
        java.text.DateFormat df = java.text.DateFormat.getDateTimeInstance(java.text.DateFormat.SHORT, java.text.DateFormat.SHORT);
        for (int i = ls.length - 1; i >= 0; i--) {
            String[] p = ls[i].split("\t", 3);
            if (p.length < 3) continue;
            long t;
            try { t = Long.parseLong(p[0]); } catch (NumberFormatException e) { continue; }
            if (sb.length() > 0) sb.append('\n');
            sb.append(df.format(new java.util.Date(t))).append(" · ").append(p[2]).append(" · ").append(p[1]);
        }
        return sb.length() == 0 ? c.getString(R.string.report_none_yet) : sb.toString();
    }

    /** synchronized: the boot job and the 6-hour job can overlap, and both use pending.enc and the sent log. */
    static synchronized void run(Context c) throws Exception {
        if (!Boolean.TRUE.equals(Prefs.autoReports(c))) return;
        File dir = new File(c.getFilesDir(), "auto");
        if (!dir.isDirectory() && !dir.mkdirs()) throw new IOException("cannot make " + dir);
        File enc = new File(dir, "pending.enc"), meta = new File(dir, "pending.meta");
        long now = System.currentTimeMillis();
        if (enc.isFile() && meta.isFile()) {
            Map<String, String> m = readMeta(meta);
            long created = parseLong(m.get("created"));
            if (ErrorReports.pendingExpired(created, now)) {
                Prefs.addReportHistory(c, c.getString(R.string.report_history_no_connection), m.getOrDefault("X-Dessert-Title", "?"));
                enc.delete(); meta.delete();
            } else {
                upload(c, enc, meta, m);
                return;
            }
        }
        enc.delete(); meta.delete();

        Map<String, String> extra = new HashMap<>();
        extra.put("since", Integer.toString(Prefs.reportsSince(c)));
        Root.Result r = Root.call(c, "errors", extra, null);
        if (!r.ok) throw new Exception("error scan failed: " + r.body);
        ErrorReports.Scan scan = ErrorReports.parse(r.body);
        String url = ErrorReports.relayUrl(scan.reportUrl, BuildInfo.DEFAULT_REPORT_URL);
        if (url == null) return;
        SharedPreferencesLog log = new SharedPreferencesLog(c);
        ErrorReports.Found f = ErrorReports.next(scan.errors, log.get(), now);
        if (f == null) return;
        Updater.Info info = Updater.info(c);
        if (!info.hasReportKey()) return;
        // recorded first: a report that cannot be made or sent is never collected twice for the same boot
        log.put(ErrorReports.recordSent(log.get(), f, now));
        String desc = "Automatic error report\nkind: " + f.kind + "\nboot: " + f.boot + "\ntitle: " + f.title + "\n";
        String reportId = null;
        for (int boots = 2; ; boots = 1) {
            Report.Collected k = Report.collect(c, desc, boots, f.boot, null);
            try (InputStream in = new FileInputStream(k.tgz); OutputStream o = new FileOutputStream(enc)) {
                ReportCrypto.encrypt(in, o, info.reportPub);
            } finally {
                k.tgz.delete();
            }
            reportId = k.id;
            int fit = ErrorReports.bootsFor(enc.length(), boots);
            if (fit == 0) break;
            enc.delete();
            if (fit < 0) { Prefs.addReportHistory(c, c.getString(R.string.report_history_too_big), f.title); return; }
        }
        String[] h = ErrorReports.headers(f, info.seq, Long.toString(info.googleBuild), scan.model, reportId);
        StringBuilder mb = new StringBuilder("url ").append(url).append("\ncreated ").append(now).append('\n');
        for (int i = 0; i + 1 < h.length; i += 2) mb.append(h[i]).append(' ').append(h[i + 1]).append('\n');
        try (FileOutputStream o = new FileOutputStream(meta)) { o.write(mb.toString().getBytes(StandardCharsets.UTF_8)); }
        upload(c, enc, meta, readMeta(meta));
    }

    private static void upload(Context c, File enc, File meta, Map<String, String> m) throws IOException {
        String title = m.getOrDefault("X-Dessert-Title", "?");
        String url = m.get("url");
        java.util.List<String> hs = new java.util.ArrayList<>();
        for (Map.Entry<String, String> e : m.entrySet()) if (e.getKey().startsWith("X-Dessert-")) { hs.add(e.getKey()); hs.add(e.getValue()); }
        hs.add("Content-Type"); hs.add("application/octet-stream");
        int status;
        String answer = "";
        try {
            answer = new String(Http.post(url, Files.readAllBytes(enc.toPath()), 4096, hs.toArray(new String[0])), StandardCharsets.UTF_8);
            status = 200;
        } catch (Http.StatusException e) {
            status = e.code;
        } catch (IOException e) {
            status = -1;
        }
        switch (ErrorReports.outcome(status)) {
            case SENT:
                int issue = ErrorReports.issueOf(answer);
                Prefs.addReportHistory(c, issue > 0 ? c.getString(R.string.report_history_sent_issue, issue)
                        : c.getString(R.string.report_history_sent), title);
                enc.delete(); meta.delete();
                break;
            case DROP:
                Prefs.addReportHistory(c, c.getString(R.string.report_history_refused, status), title);
                enc.delete(); meta.delete();
                break;
            default:
                if (!"waiting".equals(m.get("state"))) {
                    Prefs.addReportHistory(c, c.getString(R.string.report_history_waiting), title);
                    try (OutputStream o = new FileOutputStream(meta, true)) { o.write("state waiting\n".getBytes(StandardCharsets.UTF_8)); }
                }
        }
    }

    /** "key value" lines; the first space separates. */
    private static Map<String, String> readMeta(File f) throws IOException {
        Map<String, String> m = new java.util.LinkedHashMap<>();
        for (String l : new String(Files.readAllBytes(f.toPath()), StandardCharsets.UTF_8).split("\n")) {
            int sp = l.indexOf(' ');
            if (sp > 0) m.put(l.substring(0, sp), l.substring(sp + 1));
        }
        return m;
    }

    private static long parseLong(String s) {
        try { return Long.parseLong(s); } catch (Exception e) { return 0; }
    }

    /** The sent log (ErrorReports.recordSent) in Prefs. */
    private static final class SharedPreferencesLog {
        private final Context c;
        SharedPreferencesLog(Context c) { this.c = c; }
        String get() { return Prefs.get(c).getString(Prefs.REPORTS_SENT_LOG, ""); }
        void put(String v) { Prefs.get(c).edit().putString(Prefs.REPORTS_SENT_LOG, v).commit(); }
    }
}
