package org.dessert86.updater;

import android.content.Context;
import java.util.List;
import android.content.SharedPreferences;

/** Settings (Settings screen) and small caches. */
final class Prefs {
    private Prefs() {}

    static final String CHECK_BOOT = "check_boot", CHECK_DAILY = "check_daily", PRUNE_LOGS = "prune_logs", SOURCE = "source";
    static final String EXP_GOOGLE = "exp_google_direct";
    /** Lab: GoogleCheck (tell the user when Google releases a newer build), on by default. */
    static final String GOOGLE_WATCH = "google_watch";

    static SharedPreferences get(Context c) { return c.getSharedPreferences("settings", Context.MODE_PRIVATE); }

    static boolean checkAtBoot(Context c) { return get(c).getBoolean(CHECK_BOOT, true); }
    static boolean checkDaily(Context c) { return get(c).getBoolean(CHECK_DAILY, true); }
    static boolean pruneLogs(Context c) { return get(c).getBoolean(PRUNE_LOGS, false); }
    /** Rebuild super.img from Google's own download when an update brings a new Google build (Settings > General > Google builds). */
    /** The warning codes the user accepted with "Install anyway" for the download in progress (null: there was no warning). */
    static String acceptedWarning(Context c) { return get(c).getString("accepted_warning", null); }
    static void setAcceptedWarning(Context c, List<String> codes) {
        get(c).edit().putString("accepted_warning", codes == null || codes.isEmpty() ? null : String.join(",", codes)).apply();
    }
    /** On by default since 2026-11-23 (was an experimental opt-in); a user who turned it off keeps it off. */
    static final boolean GOOGLE_DIRECT_DEFAULT = true;
    static boolean googleDirect(Context c) { return get(c).getBoolean(EXP_GOOGLE, GOOGLE_DIRECT_DEFAULT); }

    /** OWNER/NAME of the GitHub repository whose releases hold the feed. Default: the repository the app was built from. */
    static String source(Context c) {
        String s = get(c).getString(SOURCE, "");
        return s.isEmpty() ? BuildInfo.DEFAULT_REPO : s;
    }

    /** The number ("DESSERT Update #N") of each update seq this app has seen in a feed, so the laptop card can name the installed one. */
    static void rememberNumber(Context c, org.dessert86.updater.core.Feed f) {
        long n = f.number();
        if (n > 0 && get(c).getLong("number_" + f.seq, 0) != n) get(c).edit().putLong("number_" + f.seq, n).apply();
    }
    static long numberOf(Context c, long seq) { return seq > 0 ? get(c).getLong("number_" + seq, 0) : 0; }

    // ---- automatic error reports (AutoReport): unset = the owner was not asked yet, which means no
    static final String AUTO_REPORTS = "auto_reports", REPORTS_SINCE = "reports_since", REPORTS_SENT_LOG = "reports_sent_log",
            REPORTS_HISTORY = "reports_history";
    static Boolean autoReports(Context c) { return get(c).contains(AUTO_REPORTS) ? get(c).getBoolean(AUTO_REPORTS, false) : null; }
    /** sinceBoot: the boot the owner said yes in (every time they do); only that boot and later ones are scanned. */
    static void setAutoReports(Context c, boolean on, int sinceBoot) {
        SharedPreferences.Editor e = get(c).edit().putBoolean(AUTO_REPORTS, on);
        if (on && sinceBoot > 0) e.putInt(REPORTS_SINCE, sinceBoot);
        if (!on) e.remove(REPORTS_SINCE);
        e.commit();
    }
    static int reportsSince(Context c) { return get(c).getInt(REPORTS_SINCE, 0); }
    /** "Sent reports" in Settings: the newest 20 lines, millis TAB status TAB title, newest last. */
    static void addReportHistory(Context c, String status, String title) {
        String h = get(c).getString(REPORTS_HISTORY, "") + System.currentTimeMillis() + "\t" + status.replace('\t', ' ').replace('\n', ' ')
                + "\t" + title.replace('\t', ' ').replace('\n', ' ') + "\n";
        String[] ls = h.split("\n");
        StringBuilder sb = new StringBuilder();
        for (int i = Math.max(0, ls.length - 20); i < ls.length; i++) if (!ls[i].isEmpty()) sb.append(ls[i]).append('\n');
        get(c).edit().putString(REPORTS_HISTORY, sb.toString()).apply();
    }
    static String reportHistory(Context c) { return get(c).getString(REPORTS_HISTORY, ""); }

    static boolean validSource(String s) { return s.matches("[A-Za-z0-9_.-]{1,100}/[A-Za-z0-9_.-]{1,100}"); }

    static String feedUrl(Context c) {
        String s = source(c);
        return validSource(s) ? "https://github.com/" + s + "/releases/download/sysupdate-feed/dessert86-update.feed" : null;
    }

    /** The signed list of Google delta OTAs (GoogleDelta), next to the feed. */
    static String googleDeltaUrl(Context c) {
        String s = source(c);
        return validSource(s) ? "https://github.com/" + s + "/releases/download/sysupdate-feed/dessert86-google-delta.feed" : null;
    }
}
