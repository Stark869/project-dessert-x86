package org.dessert86.updater;

import android.content.Context;
import android.content.SharedPreferences;
import android.os.Build;
import android.util.Log;

import org.dessert86.updater.core.GoogleImage;
import org.dessert86.updater.core.GoogleWatch;
import org.dessert86.updater.core.Util;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;

/**
 * Lab: tells the user when Google releases a newer Googlebook OS build than the running one, as a full recovery image (Google's
 * catalog) or as an update Google's server offers this build (usually a delta), before Project Dessert x86 has published an update with it
 * (GoogleWatch). Runs with the automatic checks (CheckJob: after a start, daily) and from the app's Googlebook OS card. One
 * notification per new build; none when the Project Dessert x86 feed already brings that build (its own notification says so).
 * Settings > General > "Tell me when Google releases a new build" (Prefs.GOOGLE_WATCH, on by default) turns it off.
 */
final class GoogleCheck {
    private GoogleCheck() {}

    static final String TEXT = "google_watch_text", TIME = "google_watch_time", NOTIFIED = "google_watch_notified", NOTIFIED_URL = "google_watch_url";
    private static final Object LOCK = new Object();

    static boolean enabled(Context c) { return Prefs.get(c).getBoolean(Prefs.GOOGLE_WATCH, true); }
    static String lastText(Context c) { return Prefs.get(c).getString(TEXT, ""); }
    static long lastTime(Context c) { return Prefs.get(c).getLong(TIME, 0); }

    private static String prop(String name) {
        try {
            Process p = new ProcessBuilder("/system/bin/getprop", name).redirectErrorStream(true).start();
            try (BufferedReader r = new BufferedReader(new InputStreamReader(p.getInputStream(), StandardCharsets.UTF_8))) {
                String l = r.readLine();
                p.waitFor();
                return l == null ? "" : l.trim();
            }
        } catch (Exception e) {
            return "";
        }
    }

    /** The running build as Google's update server knows it: the vendor fingerprint and build time (tools/ota_check.py's). */
    static GoogleWatch.Fingerprint running() {
        GoogleWatch.Fingerprint f = GoogleWatch.Fingerprint.parse(prop("ro.vendor.build.fingerprint"));
        return f != null ? f : GoogleWatch.Fingerprint.parse(Build.FINGERPRINT);
    }

    private static long runningTime() {
        String t = prop("ro.vendor.build.date.utc");
        if (t.matches("[1-9][0-9]{0,11}")) return Long.parseLong(t);
        return Build.TIME / 1000;
    }

    /**
     * Asks Google, saves a one-paragraph result for the app's card, and (notify) posts the notification for a build not announced
     * before. feedBuild: the Google build the Project Dessert x86 feed brings (0: unknown). Returns the paragraph. Never throws.
     */
    static String run(Context c, long feedBuild, boolean notify) {
        synchronized (LOCK) {
            String text;
            try {
                text = check(c, feedBuild, notify);
            } catch (Exception e) {
                text = c.getString(R.string.google_could_not_ask, e.getMessage());
            }
            Prefs.get(c).edit().putString(TEXT, text).putLong(TIME, System.currentTimeMillis()).apply();
            return text;
        }
    }

    private static String check(Context c, long feedBuild, boolean notify) throws Exception {
        GoogleWatch.Fingerprint fp = running();
        if (fp == null) return c.getString(R.string.google_unknown_build);
        long have = fp.build;
        List<String> found = new ArrayList<>(), errors = new ArrayList<>();
        long newest = 0;
        String newestVersion = "";

        // 1. Google's recovery catalog: a full image newer than the running build
        GoogleWatch.Image img = null;
        try {
            List<GoogleWatch.Image> cat = GoogleWatch.catalog(fp.device);
            if (!cat.isEmpty() && cat.get(0).build > have) img = cat.get(0);
        } catch (Exception e) {
            errors.add(c.getString(R.string.google_error_recovery_catalog, e.getMessage()));
        }
        if (img != null) {
            found.add(c.getString(R.string.google_full_recovery_image, img.build,
                    img.version.isEmpty() ? "" : c.getString(R.string.google_version_suffix, img.version),
                    img.channel.isEmpty() ? "" : c.getString(R.string.google_channel_suffix, img.channel.toLowerCase(java.util.Locale.ROOT)),
                    img.date.isEmpty() ? "" : c.getString(R.string.google_listed_suffix, img.date)));
            newest = img.build;
            newestVersion = img.version;
        }

        // 2. Google's update server: what it offers the running build (a delta, usually)
        GoogleWatch.Offer o = null;
        boolean answered = false;
        try {
            o = GoogleWatch.askUpdateServer(fp, runningTime());
            answered = true;
        } catch (Exception e) {
            errors.add(c.getString(R.string.google_error_update_server, e.getMessage()));
        }
        String metaError = null;
        if (o != null) {
            // the package is on Google's OTA server, which BLOCK_OTA (hook.sh) sends to nothing: lifted for these few KB only, and
            // not while a download runs (its own lift must stay until it ends)
            if (UpdateService.State.running) metaError = c.getString(R.string.google_download_running);
            else {
                boolean lifted = Updater.otaHosts(c, true);
                try {
                    GoogleWatch.fillFromMetadata(o, GoogleWatch.packageMetadata(new GoogleImage.HttpSource(o.url, null)));
                } catch (Exception e) {
                    metaError = e.getMessage();
                } finally {
                    if (lifted) Updater.otaHosts(c, false);
                }
            }
            long to = o.postBuild();
            String size = o.size > 0 ? Util.size(o.size) : "";
            String version = o.postVersion().isEmpty() ? "" : c.getString(R.string.google_version_suffix, o.postVersion());
            String patch = o.patch.isEmpty() ? "" : c.getString(R.string.google_patch_suffix, o.patch);
            if (to > have) {
                if (o.delta())
                    found.add(size.isEmpty() ? c.getString(R.string.google_delta_update, to, version, patch)
                            : c.getString(R.string.google_delta_update_size, size, to, version, patch));
                else
                    found.add(size.isEmpty() ? c.getString(R.string.google_full_update, to, version, patch)
                            : c.getString(R.string.google_full_update_size, size, to, version, patch));
                if (to > newest) { newest = to; newestVersion = o.postVersion(); }
            } else if (to == 0) {
                found.add(size.isEmpty() ? c.getString(R.string.google_update_unknown, metaError)
                        : c.getString(R.string.google_update_unknown_size, size, metaError));
            }
        }

        // the direct install (Updater.directOffer) uses a delta from this build; kept until Google's server answers otherwise
        if (answered && (o == null || metaError == null)) {
            SharedPreferences.Editor e = Prefs.get(c).edit();
            GoogleWatch.Fingerprint pre = o == null ? null : GoogleWatch.Fingerprint.parse(o.pre);
            if (o != null && o.delta() && pre != null && o.postBuild() > have)
                e.putString(Updater.OFFER_URL, o.url).putLong(Updater.OFFER_SIZE, o.size).putLong(Updater.OFFER_FROM, pre.build)
                        .putLong(Updater.OFFER_TO, o.postBuild()).putString(Updater.OFFER_VERSION, o.postVersion()).putString(Updater.OFFER_PATCH, o.patch);
            else
                e.remove(Updater.OFFER_URL).remove(Updater.OFFER_SIZE).remove(Updater.OFFER_FROM).remove(Updater.OFFER_TO)
                        .remove(Updater.OFFER_VERSION).remove(Updater.OFFER_PATCH);
            e.apply();
        }

        Log.i(Updater.TAG, "google watch: running " + have + ", catalog " + (img == null ? "-" : img.build) + ", offer "
                + (o == null ? "-" : o.postBuild() + " " + o.url) + (errors.isEmpty() ? "" : ", errors " + errors));

        StringBuilder sb = new StringBuilder();
        if (found.isEmpty()) {
            if (errors.size() == 2) return c.getString(R.string.google_could_not_ask_details, String.join("; ", errors));
            sb.append(c.getString(R.string.google_nothing_newer, have));
        } else {
            sb.append(c.getString(R.string.google_released, String.join("; ", found)));
            if (feedBuild > 0 && newest > 0 && feedBuild >= newest) sb.append(c.getString(R.string.google_feed_brings));
            else sb.append(c.getString(R.string.google_feed_not_yet));
        }
        if (!errors.isEmpty()) sb.append(c.getString(R.string.google_not_checked, String.join("; ", errors)));
        String text = sb.toString();

        if (notify && !found.isEmpty()) {
            if (newest > 0) {
                long told = Prefs.get(c).getLong(NOTIFIED, 0);
                if (newest > told) {
                    if (feedBuild < newest)
                        Notifier.show(c, Notifier.ID_GOOGLE, Notifier.CH_GOOGLE,
                                c.getString(R.string.google_notify_title, newest,
                                        newestVersion.isEmpty() ? "" : c.getString(R.string.google_version_suffix, newestVersion)), text);
                    Prefs.get(c).edit().putLong(NOTIFIED, newest).apply();
                }
            } else if (o != null && !o.url.equals(Prefs.get(c).getString(NOTIFIED_URL, ""))) {
                Notifier.show(c, Notifier.ID_GOOGLE, Notifier.CH_GOOGLE, c.getString(R.string.google_notify_title_offer), text);
                Prefs.get(c).edit().putString(NOTIFIED_URL, o.url).apply();
            }
        }
        return text;
    }
}
