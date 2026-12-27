package org.dessert86.updater.core;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * The automatic error reports' decisions (docs/superpowers/specs/2026-12-15-auto-error-reports-design.md), without Android: what the
 * root scan (usb/sysupdate.sh errors) found, which error to send next, the relay's address and the clear metadata sent with a report.
 */
public final class ErrorReports {
    private ErrorReports() {}

    /** At most one report per signature per device in this time. A report that could not be sent is given up after it too. */
    public static final long WEEK_MS = 7L * 24 * 3600 * 1000;
    /** The relay refuses bigger uploads. */
    public static final long MAX_BYTES = 8L * 1024 * 1024;
    static final int SENT_LINES = 200;

    static final Pattern ERROR = Pattern.compile("error boot=([0-9]{1,9}) kind=(app|native|kernel|boot) sig=([0-9a-f]{12}) "
            + "title=([A-Za-z0-9._:$<>() /+-]{1,120})");
    static final Pattern SENT = Pattern.compile("sent ([0-9]{1,9}) ([0-9a-f]{12}) ([0-9]{1,19})");

    public static final class Found {
        public final int boot;
        public final String kind, sig, title;
        public Found(int boot, String kind, String sig, String title) { this.boot = boot; this.kind = kind; this.sig = sig; this.title = title; }
    }

    public static final class Scan {
        public int current;
        public String reportUrl = "", model = "";
        public final List<Found> errors = new ArrayList<>();
    }

    /** The root scan's answer; lines that do not match the exact format are ignored. */
    public static Scan parse(String out) {
        Scan s = new Scan();
        if (out == null) return s;
        for (String l : out.split("\n")) {
            l = l.trim();
            if (l.startsWith("current=") && l.substring(8).matches("[0-9]{1,9}")) s.current = Integer.parseInt(l.substring(8));
            else if (l.startsWith("report_url=")) s.reportUrl = l.substring(11);
            else if (l.startsWith("model=")) s.model = clean(l.substring(6), "[^A-Za-z0-9 ._()-]", 60);
            else {
                Matcher m = ERROR.matcher(l);
                if (m.matches()) s.errors.add(new Found(Integer.parseInt(m.group(1)), m.group(2), m.group(3), m.group(4)));
            }
        }
        return s;
    }

    /** The next error to send: lowest boot first, not sent from this boot before, its signature not sent in the last 7 days. */
    public static Found next(List<Found> found, String sentLog, long now) {
        Map<String, Long> lastBySig = new HashMap<>();
        java.util.Set<String> pairs = new java.util.HashSet<>();
        for (String l : lines(sentLog)) {
            Matcher m = SENT.matcher(l);
            if (!m.matches()) continue;
            pairs.add(m.group(1) + ":" + m.group(2));
            long t = Long.parseLong(m.group(3));
            Long old = lastBySig.get(m.group(2));
            if (old == null || t > old) lastBySig.put(m.group(2), t);
        }
        Found best = null;
        for (Found f : found) {
            if (pairs.contains(f.boot + ":" + f.sig)) continue;
            Long t = lastBySig.get(f.sig);
            if (t != null && now - t < WEEK_MS) continue;
            if (best == null || f.boot < best.boot) best = f;
        }
        return best;
    }

    /** sentLog with this error added; the newest SENT_LINES lines are kept. */
    public static String recordSent(String sentLog, Found f, long now) {
        List<String> ls = lines(sentLog);
        ls.add("sent " + f.boot + " " + f.sig + " " + now);
        int from = Math.max(0, ls.size() - SENT_LINES);
        StringBuilder sb = new StringBuilder();
        for (int i = from; i < ls.size(); i++) sb.append(ls.get(i)).append('\n');
        return sb.toString();
    }

    /** REPORT_URL from dessert.cfg ("off": none; empty: the address built into the app). Only https (plain http to 127.0.0.1 in tests). */
    public static String relayUrl(String cfgValue, String builtIn) {
        if (cfgValue != null && cfgValue.equals("off")) return null;
        String u = cfgValue == null || cfgValue.isEmpty() ? builtIn : cfgValue;
        if (u == null) return null;
        if (u.matches("https://[A-Za-z0-9.-]+(:[0-9]{1,5})?(/[A-Za-z0-9._~/-]*)?")) return u;
        if (Http.allowPlainHttpForTests && u.matches("http://127\\.0\\.0\\.1:[0-9]{1,5}(/[A-Za-z0-9._~/-]*)?")) return u;
        return null;
    }

    /** The clear metadata sent with a report, as Http.post's name/value pairs. */
    public static String[] headers(Found f, long seq, String googleBuild, String model, String reportId) {
        return new String[] {
            "X-Dessert-Sig", f.sig, "X-Dessert-Kind", f.kind, "X-Dessert-Title", f.title, "X-Dessert-Seq", Long.toString(Math.max(0, seq)),
            "X-Dessert-Google", clean(googleBuild, "[^A-Za-z0-9._-]", 40), "X-Dessert-Model", clean(model, "[^A-Za-z0-9 ._()-]", 60),
            "X-Dessert-Report", reportId,
        };
    }

    /** A report the user sends (one-tap upload): RND (6 random bytes) gives each its own signature, so its own issue. The relay takes no other title. */
    public static Found manual(byte[] rnd) {
        StringBuilder sig = new StringBuilder();
        for (int i = 0; i < 6; i++) sig.append(String.format(java.util.Locale.ROOT, "%02x", rnd[i] & 0xff));
        return new Found(0, "manual", sig.toString(), "Problem report");
    }

    /** Why a report the user sent did not arrive, for the relay's HTTP status (-1: no answer). */
    public static String sendFailure(int status) {
        if (status == -1) return "The report server did not answer. Check the internet connection, then try again.";
        if (status == 429) return "Too many reports were sent. Try again in an hour, or use Save as file.";
        if (status == 413) return "The logs are too big to send. Use Save as file.";
        if (status == 400) return "The report server did not accept this report. Use Save as file.";
        return "The report server has a problem (HTTP " + status + "). Try again later, or use Save as file.";
    }

    /** 0: fits; 1: collect again with one boot; -1: too big even so, give it up. */
    public static int bootsFor(long encSize, int boots) {
        if (encSize <= MAX_BYTES) return 0;
        return boots > 1 ? 1 : -1;
    }

    public static boolean pendingExpired(long createdMillis, long now) { return now - createdMillis > WEEK_MS; }

    public enum Outcome { SENT, DROP, RETRY }

    /** The relay's HTTP status (-1: no answer): 200 sent; 400/413 refused for good; anything else, try again later. */
    public static Outcome outcome(int status) {
        if (status == 200) return Outcome.SENT;
        if (status == 400 || status == 413) return Outcome.DROP;
        return Outcome.RETRY;
    }

    /** The issue number in the relay's answer {"issue":N,...}; 0 if there is none. */
    public static int issueOf(String json) {
        Matcher m = Pattern.compile("\"issue\"\\s*:\\s*([0-9]{1,9})").matcher(json == null ? "" : json);
        return m.find() ? Integer.parseInt(m.group(1)) : 0;
    }

    static String clean(String s, String drop, int max) {
        if (s == null) return "";
        String c = s.replaceAll(drop, "");
        return c.length() > max ? c.substring(0, max) : c;
    }

    static List<String> lines(String s) {
        List<String> ls = new ArrayList<>();
        if (s == null) return ls;
        for (String l : s.split("\n")) if (!l.trim().isEmpty()) ls.add(l.trim());
        return ls;
    }
}
