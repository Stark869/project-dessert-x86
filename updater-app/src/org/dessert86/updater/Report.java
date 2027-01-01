package org.dessert86.updater;

import android.content.ContentResolver;
import android.content.ContentValues;
import android.content.Context;
import android.net.Uri;
import android.provider.MediaStore;

import org.dessert86.updater.core.ErrorReports;
import org.dessert86.updater.core.Http;
import org.dessert86.updater.core.ReportCrypto;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.Map;
import java.util.zip.ZipEntry;
import java.util.zip.ZipOutputStream;

/**
 * The Bug report card (docs/bug-report-plan.md): the root service collects and redacts the logs (sysupdate.sh report), this class
 * encrypts the result for the maintainer (dessert/report.pub) and saves it as Download/Dessert86/dessert86-report-....zip, ready to attach to
 * a GitHub issue ("Save as file"), or sends it to the relay ("Send report": prepare, send). The unencrypted .tar.gz never leaves the app's private folder and is deleted afterwards.
 */
final class Report {
    private Report() {}

    static final class Made {
        String id, fileName, issueUrl;
        Uri uri;
        long size;
    }

    /** The system share sheet with the encrypted .zip (e-mail, chat, Drive ...): only the maintainer's key opens it. */
    static android.content.Intent shareIntent(android.content.Context c, Made m) {
        android.content.Intent i = new android.content.Intent(android.content.Intent.ACTION_SEND);
        i.setType("application/zip");
        i.putExtra(android.content.Intent.EXTRA_STREAM, m.uri);
        i.putExtra(android.content.Intent.EXTRA_SUBJECT, "Project Dessert x86 bug report " + m.id);
        i.putExtra(android.content.Intent.EXTRA_TEXT, "Project Dessert x86 bug report " + m.id + " (encrypted for the Project Dessert x86 maintainer: "
                + "tools/open_report.sh open " + m.fileName + " --key report-private.pem).");
        i.setClipData(android.content.ClipData.newRawUri(m.fileName, m.uri));
        i.addFlags(android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION);
        return android.content.Intent.createChooser(i, c.getString(R.string.report_share_title));
    }

    /** The logs the root service collected and redacted (sysupdate.sh report): the unencrypted .tar.gz in the app's own folder. */
    static final class Collected {
        File tgz;
        String id, baseName;
    }

    /** Collects BOOTS (1 or 2) boots' logs with this description, the newest being lastBoot (0: the running one). The caller deletes tgz. */
    static Collected collect(Context c, String description, int boots, int lastBoot, Root.Listener l) throws Exception {
        File dir = c.getFilesDir();
        File desc = new File(dir, "report-desc.txt");
        try (FileOutputStream f = new FileOutputStream(desc)) {
            byte[] b = description.getBytes(StandardCharsets.UTF_8);
            f.write(b, 0, Math.min(b.length, 8000));
        }
        Root.Result r;
        try {
            Map<String, String> extra = new java.util.HashMap<>();
            extra.put("boots", boots == 1 ? "1" : "2");
            if (lastBoot > 0) extra.put("last", Integer.toString(lastBoot));
            r = Root.call(c, "report", extra, l);
        } finally {
            desc.delete();
        }
        if (!r.ok) throw new Exception("Collecting the logs failed: " + r.body);
        Map<String, String> m = Root.keyValues(r.body);
        String file = m.get("file");
        if (file == null || !file.matches("dessert86-report-[0-9a-f]{8}-[0-9]{12}\\.tar\\.gz")) throw new Exception("unexpected answer: " + r.body);
        Collected k = new Collected();
        k.tgz = new File(dir, "report/" + file);
        if (!k.tgz.isFile()) throw new Exception("the report file is missing");
        k.id = m.getOrDefault("id", "dessert86-unknown");
        k.baseName = file.substring(0, file.length() - ".tar.gz".length());
        return k;
    }

    /** A report encrypted and ready for the relay ("Send report"); kept so that Try again sends the same file. */
    static final class Prepared {
        File enc;
        String id, url;
        String[] headers;
    }

    /** Collects and encrypts a report for the relay. Shares AutoReport's lock: both use the root service's one report folder. */
    static Prepared prepare(Context c, Updater.Info info, String description, Root.Listener l) throws Exception {
        if (!info.hasReportKey()) throw new Exception("This system has no report key (dessert/report.pub), so reports cannot be encrypted. "
                + "Update Project Dessert x86 first.");
        Map<String, String> extra = new java.util.HashMap<>();
        extra.put("init", "1");
        Root.Result r = Root.call(c, "errors", extra, null);
        if (!r.ok) throw new Exception(r.body);
        ErrorReports.Scan scan = ErrorReports.parse(r.body);
        Prepared p = new Prepared();
        p.url = ErrorReports.relayUrl(scan.reportUrl, BuildInfo.DEFAULT_REPORT_URL);
        if (p.url == null) throw new Exception("This system has no report server. Use Save as file.");
        p.enc = new File(c.getFilesDir(), "manual-report.enc");
        synchronized (AutoReport.class) {
            for (int boots = 2; ; boots = 1) {
                Collected k = collect(c, description, boots, 0, l);
                if (l != null) l.running(c.getString(R.string.report_encrypting));
                try (InputStream in = new FileInputStream(k.tgz); OutputStream o = new FileOutputStream(p.enc)) {
                    ReportCrypto.encrypt(in, o, info.reportPub);
                } finally {
                    k.tgz.delete();
                }
                p.id = k.id;
                int fit = ErrorReports.bootsFor(p.enc.length(), boots);
                if (fit == 0) break;
                p.enc.delete();
                if (fit < 0) throw new Exception(ErrorReports.sendFailure(413));
            }
        }
        byte[] rnd = new byte[6];
        new java.security.SecureRandom().nextBytes(rnd);
        p.headers = ErrorReports.headers(ErrorReports.manual(rnd), info.seq, Long.toString(info.googleBuild), scan.model, p.id);
        return p;
    }

    /** Sends it. The answer is the relay's HTTP status (200: arrived, the file is deleted; -1: no answer). */
    static int send(Context c, Prepared p) throws java.io.IOException {
        byte[] body = java.nio.file.Files.readAllBytes(p.enc.toPath());
        String[] h = java.util.Arrays.copyOf(p.headers, p.headers.length + 2);
        h[h.length - 2] = "Content-Type";
        h[h.length - 1] = "application/octet-stream";
        try {
            int issue = ErrorReports.issueOf(new String(Http.post(p.url, body, 4096, h), StandardCharsets.UTF_8));
            Prefs.addReportHistory(c, issue > 0 ? c.getString(R.string.report_history_sent_issue, issue)
                    : c.getString(R.string.report_history_sent), c.getString(R.string.report_history_problem, p.id));
            p.enc.delete();
            return 200;
        } catch (Http.StatusException e) {
            return e.code;
        } catch (java.io.IOException e) {
            return -1;
        }
    }

    static Made make(Context c, Updater.Info info, String description, Root.Listener l) throws Exception {
        if (!info.hasReportKey()) throw new Exception("This system has no report key (dessert/report.pub), so reports cannot be encrypted. "
                + "Update Project Dessert x86 first.");
        Collected k = collect(c, description, 2, 0, l);
        File tgz = k.tgz;
        Made made = new Made();
        made.id = k.id;
        String base = k.baseName;
        made.fileName = base + ".zip";
        if (l != null) l.running(c.getString(R.string.report_encrypting));
        ContentResolver cr = c.getContentResolver();
        ContentValues v = new ContentValues();
        v.put(MediaStore.MediaColumns.DISPLAY_NAME, made.fileName);
        v.put(MediaStore.MediaColumns.MIME_TYPE, "application/zip");
        v.put(MediaStore.MediaColumns.RELATIVE_PATH, "Download/Dessert86");
        v.put(MediaStore.MediaColumns.IS_PENDING, 1);
        Uri uri = cr.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, v);
        if (uri == null) throw new Exception("cannot create the file in Downloads");
        try (OutputStream o = cr.openOutputStream(uri); ZipOutputStream z = new ZipOutputStream(o); InputStream in = new FileInputStream(tgz)) {
            z.putNextEntry(new ZipEntry("README.txt"));
            z.write(("Project Dessert x86 bug report " + made.id + ", encrypted for the Project Dessert x86 maintainer (only their key opens it).\n"
                    + "Maintainer: tools/open_report.sh open " + made.fileName + " --key report-private.pem\n").getBytes(StandardCharsets.UTF_8));
            z.closeEntry();
            z.putNextEntry(new ZipEntry(base + ".enc"));
            ReportCrypto.encrypt(in, z, info.reportPub);
            z.closeEntry();
        } catch (Exception e) {
            cr.delete(uri, null, null);
            throw e;
        } finally {
            tgz.delete();
        }
        v.clear();
        v.put(MediaStore.MediaColumns.IS_PENDING, 0);
        cr.update(uri, v, null, null);
        made.uri = uri;
        try (android.database.Cursor q = cr.query(uri, new String[] {MediaStore.MediaColumns.SIZE, MediaStore.MediaColumns.DISPLAY_NAME}, null, null, null)) {
            if (q != null && q.moveToFirst()) { made.size = q.getLong(0); String dn = q.getString(1); if (dn != null) made.fileName = dn; }
        }
        String repo = Prefs.source(c);
        made.issueUrl = repo == null || repo.isEmpty() ? null : ReportCrypto.issueUrl(repo, made.id, info.seq,
                org.dessert86.updater.core.Feed.googleName(Updater.installedGoogleVersion(info), info.googleBuild), made.fileName);
        return made;
    }
}
