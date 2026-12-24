package org.dessert86.updater;

import android.content.Context;

import org.dessert86.updater.core.ErrorReports;
import org.dessert86.updater.core.Util;

/**
 * The Bug report card's work (Send report, Save as file) and its result. It belongs to the app, not to MainActivity: Android makes a
 * new window when it is rotated, resized or changes its theme, and the report and its answer must reach that one too.
 * MainActivity shows this state twice a second (showReport).
 */
final class ReportJob {
    private ReportJob() {}

    static volatile boolean running, ok;
    /** The line under the text field: the progress, then the result. */
    static volatile String message = "";
    /** Changes with every new state, so that the card is only written when there is something new. */
    static volatile int version;
    /** Sent: the report's id and its text, and whether the "Report sent" dialog is still to be shown. */
    static volatile String sentId, sentText;
    static volatile boolean announce;
    /** Saved as a file. */
    static volatile Report.Made made;
    /** Encrypted but not sent yet, made from preparedText: Try again sends the same file. */
    static volatile Report.Prepared prepared;
    private static volatile String preparedText;

    private static synchronized boolean start(String text) {
        if (running) return false;
        running = true;
        ok = false;
        announce = false;
        sentId = null;
        made = null;
        say(text);
        return true;
    }

    private static void say(String text) {
        message = text;
        version++;
    }

    private static synchronized void end(boolean succeeded, String text) {
        ok = succeeded;
        running = false;
        say(text);
    }

    /** One tap: collect, encrypt, send. After a failure the same encrypted report is sent again, unless the text changed. */
    static void send(Context context, String text) {
        final Context c = context.getApplicationContext();
        final Report.Prepared old = prepared;
        final Report.Prepared again = old != null && text.equals(preparedText) && old.enc.isFile() ? old : null;
        if (!start(again != null ? "Sending the report ..." : "Collecting the logs (up to a minute) ...")) return;
        new Thread(() -> {
            String msg;
            int status = 0;
            Report.Prepared p = again;
            try {
                if (p == null) {
                    p = Report.prepare(c, Updater.info(c), text, ReportJob::say);
                    say("Sending the report ...");
                }
                status = Report.send(c, p);
                msg = status == 200 ? "Sent. Your report is " + p.id + ". Mention it if you also ask on Discord or GitHub."
                        : "Not sent. " + ErrorReports.sendFailure(status);
            } catch (Exception e) {
                msg = "Not sent. " + e.getMessage();
            }
            prepared = p != null && ErrorReports.outcome(status) == ErrorReports.Outcome.RETRY ? p : null;   // refused for good: no Try again
            preparedText = text;
            if (status == 200) {
                sentId = p.id;
                sentText = text;
                announce = true;
            }
            end(status == 200, msg);
        }).start();
    }

    /** The old way: an encrypted zip in Downloads, for a GitHub issue or the share sheet. */
    static void save(Context context, String text) {
        final Context c = context.getApplicationContext();
        if (!start("Collecting the logs (up to a minute) ...")) return;
        new Thread(() -> {
            String msg;
            Report.Made m = null;
            try {
                m = Report.make(c, Updater.info(c), text, ReportJob::say);
                msg = "Saved Download/Dessert86/" + m.fileName + " (" + Util.size(m.size) + ", encrypted).\n"
                        + (m.issueUrl != null ? "Tap Open GitHub issue, sign in, and attach this file before you submit, or Share it "
                                + "with any app (e-mail, chat, Drive)." : "No update source is set (Settings), so there is no issue page: "
                                + "Share it with the maintainer.");
            } catch (Exception e) {
                m = null;
                msg = "The report failed: " + e.getMessage();
            }
            made = m;
            end(m != null, msg);
        }).start();
    }
}
