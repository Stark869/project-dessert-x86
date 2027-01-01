package org.dessert86.updater;

import android.app.Activity;
import android.os.Environment;
import android.os.StatFs;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;

import org.dessert86.updater.core.DiskStats;
import org.dessert86.updater.core.SysInfo;
import org.dessert86.updater.core.Util;
import org.dessert86.updater.ui.Charts;
import org.dessert86.updater.ui.M3;
import org.dessert86.updater.ui.M3Theme;

import java.io.File;
import java.io.RandomAccessFile;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.Set;

/** The dashboard's Disk card: how full it is, what it reads and writes now, what takes the space, and a button that clears the apps' caches. */
final class DiskCard {
    private static final File BLOCK = new File("/sys/block");
    /** Bytes per second in the last minute, read and written together; it outlives the window. */
    private static final float[] past = new float[31];
    private static long pastAt;
    static { Arrays.fill(past, -1f); }

    private final Activity a;
    final LinearLayout card;
    private final Charts.Ring ring;
    private final Charts.Bar bar;
    private final Charts.Line line;
    private final TextView space, speed, apps, system, logs, note;
    private final View speedRow, systemBox, logsBox;
    private final Button clean;
    // on the dashboard's reader thread
    private final DiskStats stats = new DiskStats();
    private Set<String> disks;
    private RandomAccessFile file;
    private boolean closed;

    DiskCard(Activity a) {
        this.a = a;
        int c = M3Theme.accent(a, M3Theme.GREEN), t = M3Theme.accentContainer(a, M3Theme.GREEN);
        card = M3.card(a, M3Theme.GREEN, R.drawable.ic_disk, a.getString(R.string.disk_title), model());

        LinearLayout top = new LinearLayout(a);
        top.setGravity(Gravity.CENTER_VERTICAL);
        ring = new Charts.Ring(a, "", c, t);
        ((LinearLayout.LayoutParams) ring.getLayoutParams()).setMarginEnd(M3.dp(a, 16));
        top.addView(ring);
        LinearLayout side = new LinearLayout(a);
        side.setOrientation(LinearLayout.VERTICAL);
        space = M3.titleSmall(a, "");
        side.addView(space);
        bar = new Charts.Bar(a, c, t);
        ((LinearLayout.LayoutParams) bar.getLayoutParams()).topMargin = M3.dp(a, 8);
        bar.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);   // the ring says it
        side.addView(bar);
        LinearLayout sp = new LinearLayout(a);
        sp.setGravity(Gravity.CENTER_VERTICAL);
        sp.setPadding(0, M3.dp(a, 12), 0, 0);
        speed = M3.bodySmall(a, "");
        sp.addView(speed);
        line = new Charts.Line(a, c, 32);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, M3.dp(a, 32), 1f);
        lp.setMarginStart(M3.dp(a, 12));
        sp.addView(line, lp);
        sp.setVisibility(View.INVISIBLE);
        speedRow = sp;
        side.addView(sp);
        top.addView(side, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        card.addView(top);

        View div = new View(a);
        div.setBackgroundColor(M3Theme.outlineVariant(a));
        LinearLayout.LayoutParams dlp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, M3.dp(a, 1));
        dlp.topMargin = dlp.bottomMargin = M3.dp(a, 12);
        card.addView(div, dlp);

        LinearLayout row = new LinearLayout(a);
        row.setGravity(Gravity.CENTER_VERTICAL);
        apps = figure(row, a.getString(R.string.disk_apps_files));
        system = figure(row, a.getString(R.string.disk_system));
        logs = figure(row, a.getString(R.string.disk_logs));
        systemBox = (View) system.getParent();
        logsBox = (View) logs.getParent();
        systemBox.setVisibility(View.GONE);
        logsBox.setVisibility(View.GONE);
        row.addView(new View(a), new LinearLayout.LayoutParams(0, 1, 1f));
        clean = M3.cardButton(a, M3Theme.GREEN, a.getString(R.string.disk_clean_up), true, v -> ask());
        clean.setSingleLine(true);
        row.addView(clean);
        card.addView(row);
        note = M3.bodySmall(a, "");
        note.setPadding(0, M3.dp(a, 4), 0, 0);
        note.setVisibility(View.GONE);
        note.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        card.addView(note);
    }

    /** A name over its number. */
    private TextView figure(LinearLayout row, String name) {
        LinearLayout box = new LinearLayout(a);
        box.setOrientation(LinearLayout.VERTICAL);
        box.setPadding(0, 0, M3.dp(a, 14), 0);
        TextView n = M3.bodySmall(a, name), v = M3.titleSmall(a, "");
        n.setSingleLine(true);
        v.setSingleLine(true);
        box.addView(n);
        box.addView(v);
        row.addView(box);
        return v;
    }

    /** The disk's own name when there is one disk and the system lets an app read it. */
    private String model() {
        Set<String> d = DiskStats.internal(BLOCK);
        String m = "";
        if (d.size() == 1) for (String f : new String[] {"device/model", "device/name"}) if (m.isEmpty()) m = SysInfo.firstLine(Dashboard.readText(BLOCK + "/" + d.iterator().next() + "/" + f));
        return m.isEmpty() ? a.getString(R.string.disk_builtin_storage) : m;
    }

    /** The space for apps and files. */
    void update() {
        try {
            StatFs st = new StatFs(Environment.getDataDirectory().getPath());
            long total = st.getTotalBytes(), free = st.getAvailableBytes(), used = Math.max(0, total - free);
            float f = total > 0 ? used / (float) total : 0f;
            ring.setLabel(a.getString(R.string.disk_free, Util.size(free)));
            ring.setValue(f);
            ring.setContentDescription(a.getString(R.string.disk_cd, SysInfo.percent(used, total), Util.size(free)));
            bar.setValue(f);
            Dashboard.text(space, a.getString(R.string.disk_space_used, Util.size(used), Util.size(total)));
            Dashboard.text(apps, Util.size(used));
        } catch (Exception e) {
            Dashboard.text(space, a.getString(R.string.disk_unknown));
        }
    }

    /** On the dashboard's reader thread: what the disk does now. The file stays open, as /proc/stat does. */
    void read() {
        long[] r = null;
        try {
            if (disks == null) disks = DiskStats.internal(BLOCK);
            if (file == null && !closed) {
                try { file = new RandomAccessFile("/proc/diskstats", "r"); } catch (Exception e) { closed = true; }
            }
            if (file != null) r = stats.rate(Dashboard.readAll(file), disks, System.nanoTime());
        } catch (Exception e) {
            // this round has no answer
        }
        final long[] now = r;
        if (now != null) a.runOnUiThread(() -> showSpeed(now[0], now[1]));
    }

    private void showSpeed(long read, long written) {
        long t = android.os.SystemClock.elapsedRealtime();
        if (t - pastAt > 10000) Arrays.fill(past, -1f);
        pastAt = t;
        System.arraycopy(past, 1, past, 0, past.length - 1);
        past[past.length - 1] = read + written;
        float top = 1 << 20;    // 1 MB/s fills the graph at least, so that a quiet disk looks quiet
        for (float p : past) top = Math.max(top, p);
        float[] v = new float[past.length];
        for (int i = 0; i < v.length; i++) v[i] = past[i] < 0 ? -1f : past[i] / top;
        line.set(v);
        Dashboard.text(speed, a.getString(R.string.disk_speed, DiskStats.speed(read), DiskStats.speed(written)));
        speedRow.setVisibility(View.VISIBLE);
    }

    /** DESSERTSYS from the root service's answer. */
    void showSystemPartition(Updater.Info i) {
        if (i == null) return;
        boolean size = i.freeKb >= 0 && i.totalKb > 0 && i.totalKb >= i.freeKb;
        systemBox.setVisibility(size ? View.VISIBLE : View.GONE);
        if (size) {
            long used = i.totalKb - i.freeKb;
            system.setText(Util.size(used * 1024));
            system.setTextColor(used > i.totalKb * 0.9 ? M3Theme.error(a) : M3Theme.onSurface(a));
            systemBox.setContentDescription(a.getString(R.string.disk_system_cd, Util.size(used * 1024), Util.size(i.totalKb * 1024)));
        }
        logsBox.setVisibility(i.logsKb > 0 ? View.VISIBLE : View.GONE);
        if (i.logsKb > 0) logs.setText(Util.size(i.logsKb * 1024));
    }

    void noSystemPartition(String why) {
        systemBox.setVisibility(View.GONE);
        logsBox.setVisibility(View.GONE);
        M3.setButtonEnabled(clean, false);
        say(why, M3Theme.onSurfaceVariant(a));
    }

    private void say(String s, int colour) {
        note.setText(s);
        note.setTextColor(colour);
        note.setVisibility(View.VISIBLE);
    }

    private void ask() {
        M3.dialog(a, a.getString(R.string.disk_clear_title), a.getString(R.string.disk_clear_body),
                a.getString(R.string.disk_clean_up), this::clean, a.getString(R.string.disk_cancel));
    }

    private void clean() {
        M3.setButtonEnabled(clean, false);
        say(a.getString(R.string.disk_clearing), M3Theme.onSurfaceVariant(a));
        new Thread(() -> {
            String text;
            boolean ok = false;
            try {
                Root.Result r = Root.call(a, "clear-cache", null, null);
                ok = r.ok;
                String mb = r.body.trim();
                text = !ok ? a.getString(R.string.disk_not_cleared, mb) : mb.matches("[1-9][0-9]*") ? a.getString(R.string.disk_freed, mb) : a.getString(R.string.disk_nothing_to_clear);
            } catch (Exception e) {
                text = a.getString(R.string.disk_not_cleared, e.getMessage());
            }
            final String s = text;
            final boolean good = ok;
            a.runOnUiThread(() -> {
                M3.setButtonEnabled(clean, true);
                say(s, good ? M3Theme.success(a) : M3Theme.error(a));
                update();
            });
        }, "clear-cache").start();
    }

    /** After the last read(), on the reader thread. */
    void close() {
        closed = true;
        try { if (file != null) file.close(); } catch (java.io.IOException e) { /* gone anyway */ }
        file = null;
    }
}
