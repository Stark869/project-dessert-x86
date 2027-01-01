package org.dessert86.updater;

import android.app.Activity;
import android.content.Intent;
import android.content.IntentFilter;
import android.net.ConnectivityManager;
import android.net.NetworkCapabilities;
import android.net.wifi.WifiInfo;
import android.opengl.EGL14;
import android.opengl.EGLConfig;
import android.opengl.EGLContext;
import android.opengl.EGLDisplay;
import android.opengl.EGLSurface;
import android.opengl.GLES20;
import android.os.BatteryManager;
import android.os.SystemClock;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.LinearLayout;
import android.widget.TextView;

import org.dessert86.updater.core.CpuStats;
import org.dessert86.updater.core.SysInfo;
import org.dessert86.updater.core.Util;
import org.dessert86.updater.ui.Charts;
import org.dessert86.updater.ui.M3;
import org.dessert86.updater.ui.M3Theme;

import java.io.File;
import java.io.RandomAccessFile;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * The home's first page: the laptop at a glance. Everything is read as an app, without root and without serial numbers; what a laptop does
 * not report is hidden. update() is called every 2 s while the page shows. Only the sound and the icons go through the root service.
 */
final class Dashboard {
    private static final File CPU = new File("/sys/devices/system/cpu");
    private static final int KEEP = 31;   // a minute, a value every 2 s
    /** The last minute; it outlives the window (a new size or theme makes the window again). */
    private static final float[] cpuPast = none(), ramPast = none();
    private static long pastAt;

    private final Activity a;
    final LinearLayout view;
    private final SoundCard sound;
    private final DiskCard disk;
    private final LinearLayout iconSlot;
    private IconPacks icons;

    private TextView battery, network, uptime, pcGpu, pcMemory, pcBattery, cpuNow, cpuClock, cpuNone, ramSummary, swapText;
    private TextView pcBatteryMore, secureBoot, turbo, bluetooth;
    private View batteryPanel;
    private Charts.Battery batteryArt;
    private LinearLayout cpuBox, swapBox;
    private Charts.Line cpuLine, ramLine;
    private Charts.Cores coreBars;
    private Charts.Ring ramRing;
    private Charts.Legend ramUsed, ramFree, ramTotal;
    private Charts.Bar swapBar;

    // the processor is read on its own thread: a clock can take a moment to answer
    private final ExecutorService reader = Executors.newSingleThreadExecutor();
    private final CpuStats stats = new CpuStats();
    private RandomAccessFile stat;
    private boolean statClosed, reading;
    private int[] cpus, cores;
    private int misses;

    Dashboard(Activity a) {
        this.a = a;
        view = new LinearLayout(a);
        view.setOrientation(LinearLayout.VERTICAL);

        ViewGroup pills = M3.buttonRow(a);
        battery = M3.pill(a, R.drawable.ic_battery, M3Theme.GREEN, "");
        network = M3.pill(a, R.drawable.ic_network, M3Theme.BLUE, "");
        uptime = M3.pill(a, R.drawable.ic_clock, M3Theme.PURPLE, "");
        battery.setVisibility(View.GONE);
        network.setVisibility(View.GONE);
        pills.addView(battery);
        pills.addView(network);
        pills.addView(uptime);
        pills.setPadding(0, 0, 0, M3.dp(a, 16));
        view.addView(pills);

        String product = SysInfo.firstLine(readText("/sys/class/dmi/id/product_name"));
        sound = new SoundCard(a, product);
        iconSlot = new LinearLayout(a);
        iconSlot.setOrientation(LinearLayout.VERTICAL);
        disk = new DiskCard(a);
        View pc = pcCard(product), ram = ramCard(), cpu = cpuCard();
        int n = M3.columns(a);
        if (n == 1) view.addView(column(pc, cpu, disk.card, sound.card, ram, iconSlot));
        else if (n == 2) view.addView(sideBySide(column(pc, disk.card, ram), column(cpu, sound.card, iconSlot)));
        else view.addView(sideBySide(column(pc, disk.card), column(cpu, ram), column(sound.card, iconSlot)));
        new Thread(() -> {
            final String gpu = SysInfo.gpuName(renderer());
            a.runOnUiThread(() -> { pcGpu.setText(gpu != null ? gpu : a.getString(R.string.dash_unknown)); });
        }, "gpu-name").start();
    }

    /** What asks the root service; after the update card's own question, which matters more. */
    void load() {
        sound.load();
        resume();
    }

    /** The icon card again when Settings showed one of its own meanwhile (or the first time). */
    void resume() {
        showFeatures();
        if (icons != null && IconPacks.isShown(icons)) return;
        icons = IconPacks.dashboard(a);
        iconSlot.removeAllViews();
        iconSlot.addView(icons.card);
    }

    void close() {
        reader.execute(() -> { try { if (stat != null) stat.close(); } catch (Exception e) { /* closed is closed */ } disk.close(); });
        reader.shutdown();
    }

    private LinearLayout sideBySide(View... columns) {
        LinearLayout row = new LinearLayout(a);
        row.setBaselineAligned(false);
        for (int i = 0; i < columns.length; i++) {
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
            if (i > 0) lp.setMarginStart(M3.dp(a, 16));
            row.addView(columns[i], lp);
        }
        return row;
    }

    private LinearLayout column(View... cards) {
        LinearLayout col = new LinearLayout(a);
        col.setOrientation(LinearLayout.VERTICAL);
        for (View c : cards) {
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            lp.bottomMargin = M3.dp(a, 16);
            col.addView(c, lp);
        }
        return col;
    }

    // ---------------------------------------------------------------- the cards
    private View pcCard(String product) {
        LinearLayout card = M3.card(a, M3Theme.BLUE, R.drawable.ic_laptop, a.getString(R.string.dash_pc_info), a.getString(R.string.dash_device_specs));
        TextView[] v = pair(card, a.getString(R.string.dash_laptop), a.getString(R.string.dash_system));
        v[0].setText(model(product));
        v[1].setText("Android " + android.os.Build.VERSION.RELEASE);
        card.addView(batteryPanel());
        v = pair(card, a.getString(R.string.dash_graphics), a.getString(R.string.dash_memory));
        pcGpu = v[0];
        pcMemory = v[1];
        v = pair(card, a.getString(R.string.dash_processor), "BIOS");
        String cpu = SysInfo.cpuName(readText("/proc/cpuinfo")), bios = SysInfo.firstLine(readText("/sys/class/dmi/id/bios_version")), k = System.getProperty("os.version", "");
        long max = Math.max(0, CpuStats.number(new File(CPU, "cpu0/cpufreq/cpuinfo_max_freq")));
        String cpuName = cpu != null ? cpu : a.getString(R.string.dash_unknown);
        v[0].setText(max > 0 ? a.getString(R.string.dash_cpu_threads_up_to, cpuName, Runtime.getRuntime().availableProcessors(), SysInfo.clock(max))
                : a.getString(R.string.dash_cpu_threads, cpuName, Runtime.getRuntime().availableProcessors()));
        v[1].setText(bios.isEmpty() ? a.getString(R.string.dash_unknown) : bios);
        v = pair(card, a.getString(R.string.dash_display), a.getString(R.string.dash_kernel));
        android.view.Display d = a.getDisplay();
        if (d != null) {
            android.view.Display.Mode m = d.getMode();
            v[0].setText(m.getPhysicalWidth() + " × " + m.getPhysicalHeight() + ", " + Math.round(m.getRefreshRate()) + " Hz");
        }
        v[1].setText(k.isEmpty() ? a.getString(R.string.dash_unknown) : k);
        ViewGroup row = M3.buttonRow(a);
        row.setPadding(0, M3.dp(a, 8), 0, 0);
        secureBoot = M3.pill(a, R.drawable.ic_shield, M3Theme.BLUE, "");
        turbo = M3.pill(a, R.drawable.ic_bolt, M3Theme.BLUE, "");
        bluetooth = M3.pill(a, R.drawable.ic_bluetooth, M3Theme.BLUE, "");
        row.addView(secureBoot);
        row.addView(turbo);
        row.addView(bluetooth);
        card.addView(row);
        showFeatures();
        return card;
    }

    private View batteryPanel() {
        LinearLayout p = new LinearLayout(a);
        p.setGravity(Gravity.CENTER_VERTICAL);
        p.setPadding(M3.dp(a, 12), 0, 0, 0);
        android.graphics.drawable.GradientDrawable g = new android.graphics.drawable.GradientDrawable(android.graphics.drawable.GradientDrawable.Orientation.LEFT_RIGHT,
                new int[] {M3Theme.surfaceContainerHigh(a), M3Theme.surfaceContainer(a), M3Theme.accentCard(a, M3Theme.GREEN)});
        g.setCornerRadius(M3.dp(a, 12));
        g.setStroke(M3.dp(a, 1), M3Theme.outlineVariant(a));
        p.setBackground(g);
        p.setClipToOutline(true);
        LinearLayout words = new LinearLayout(a);
        words.setOrientation(LinearLayout.VERTICAL);
        words.setPadding(0, M3.dp(a, 10), 0, M3.dp(a, 10));
        words.addView(M3.bodySmall(a, a.getString(R.string.dash_battery)));
        pcBattery = M3.titleSmall(a, "");
        words.addView(pcBattery);
        pcBatteryMore = M3.bodySmall(a, "");
        words.addView(pcBatteryMore);
        p.addView(words, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        batteryArt = new Charts.Battery(a, M3Theme.accent(a, M3Theme.GREEN));
        p.addView(batteryArt, new LinearLayout.LayoutParams(M3.dp(a, 112), M3.dp(a, 76)));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.topMargin = lp.bottomMargin = M3.dp(a, 8);
        p.setLayoutParams(lp);
        p.setVisibility(View.GONE);
        batteryPanel = p;
        return p;
    }

    /** What is on in this laptop; what cannot be read is not shown. */
    private void showFeatures() {
        Boolean sb = null;
        try (java.io.FileInputStream in = new java.io.FileInputStream("/sys/kernel/boot_params/data")) {
            byte[] b = new byte[4096];
            int n = 0, r;
            while (n < b.length && (r = in.read(b, n, b.length - n)) > 0) n += r;
            sb = SysInfo.secureBoot(b, n);
        } catch (Exception e) {
            // not told
        }
        feature(secureBoot, sb, a.getString(R.string.dash_secure_boot));
        String no = SysInfo.firstLine(readText(CPU + "/intel_pstate/no_turbo")), boost = SysInfo.firstLine(readText(CPU + "/cpufreq/boost"));
        feature(turbo, !no.isEmpty() ? Boolean.valueOf(no.equals("0")) : !boost.isEmpty() ? Boolean.valueOf(boost.equals("1")) : null, "Turbo");
        boolean has = a.getPackageManager().hasSystemFeature(android.content.pm.PackageManager.FEATURE_BLUETOOTH);
        feature(bluetooth, has ? Boolean.valueOf(android.provider.Settings.Global.getInt(a.getContentResolver(), "bluetooth_on", 0) != 0) : null, a.getString(R.string.dash_bluetooth));
    }

    private void feature(TextView v, Boolean on, String name) {
        v.setVisibility(on == null ? View.GONE : View.VISIBLE);
        if (on == null) return;
        text(v, a.getString(on ? R.string.dash_feature_on : R.string.dash_feature_off, name));
        v.setAlpha(on ? 1f : 0.6f);
    }

    private View cpuCard() {
        LinearLayout card = M3.card(a, M3Theme.TEAL, R.drawable.ic_chip, a.getString(R.string.dash_processor), a.getString(R.string.dash_last_minute));
        cpuBox = new LinearLayout(a);
        cpuBox.setOrientation(LinearLayout.VERTICAL);
        LinearLayout top = new LinearLayout(a);
        top.setGravity(Gravity.CENTER_VERTICAL);
        cpuNow = M3.headline(a, "…");
        cpuNow.setTextColor(M3Theme.accent(a, M3Theme.TEAL));
        top.addView(cpuNow, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        cpuClock = M3.bodySmall(a, "");
        cpuClock.setGravity(Gravity.END);
        top.addView(cpuClock);
        cpuBox.addView(top);
        cpuLine = new Charts.Line(a, M3Theme.accent(a, M3Theme.TEAL), 104);
        ((LinearLayout.LayoutParams) cpuLine.getLayoutParams()).setMargins(0, M3.dp(a, 8), 0, M3.dp(a, 16));
        cpuBox.addView(cpuLine);
        TextView each = M3.bodySmall(a, a.getString(R.string.dash_each_core));
        each.setPadding(0, 0, 0, M3.dp(a, 8));
        cpuBox.addView(each);
        coreBars = new Charts.Cores(a, M3Theme.accent(a, M3Theme.TEAL), M3Theme.accentContainer(a, M3Theme.TEAL));
        cpuBox.addView(coreBars);
        card.addView(cpuBox);
        cpuNone = M3.body(a, a.getString(R.string.dash_cpu_hidden));
        cpuNone.setVisibility(View.GONE);
        card.addView(cpuNone);
        return card;
    }

    private View ramCard() {
        int c = M3Theme.accent(a, M3Theme.PURPLE), t = M3Theme.accentContainer(a, M3Theme.PURPLE);
        LinearLayout card = M3.card(a, M3Theme.PURPLE, R.drawable.ic_memory, "RAM", a.getString(R.string.dash_memory_in_use));
        LinearLayout row = new LinearLayout(a);
        row.setGravity(Gravity.CENTER_VERTICAL);
        ramRing = new Charts.Ring(a, a.getString(R.string.dash_in_use), c, t);
        LinearLayout.LayoutParams rlp = (LinearLayout.LayoutParams) ramRing.getLayoutParams();
        rlp.setMarginEnd(M3.dp(a, 24));
        row.addView(ramRing, rlp);
        LinearLayout side = new LinearLayout(a);
        side.setOrientation(LinearLayout.VERTICAL);
        ramUsed = new Charts.Legend(a, c, a.getString(R.string.dash_used));
        ramFree = new Charts.Legend(a, t, a.getString(R.string.dash_available));
        ramTotal = new Charts.Legend(a, 0, a.getString(R.string.dash_total));
        side.addView(ramUsed.view);
        side.addView(ramFree.view);
        side.addView(ramTotal.view);
        row.addView(side, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        card.addView(row);
        ramLine = new Charts.Line(a, c, 64);
        ((LinearLayout.LayoutParams) ramLine.getLayoutParams()).topMargin = M3.dp(a, 16);
        card.addView(ramLine);
        ramSummary = M3.bodySmall(a, "");
        ramSummary.setPadding(0, M3.dp(a, 8), 0, 0);
        card.addView(ramSummary);

        swapBox = new LinearLayout(a);
        swapBox.setOrientation(LinearLayout.VERTICAL);
        swapBox.setPadding(0, M3.dp(a, 16), 0, 0);
        swapBox.addView(M3.titleSmall(a, a.getString(R.string.dash_swap_title)));
        swapBar = new Charts.Bar(a, c, t);
        ((LinearLayout.LayoutParams) swapBar.getLayoutParams()).topMargin = M3.dp(a, 8);
        swapBox.addView(swapBar);
        swapText = M3.bodySmall(a, "");
        swapText.setPadding(0, M3.dp(a, 8), 0, 0);
        swapBox.addView(swapText);
        swapBox.setVisibility(View.GONE);
        card.addView(swapBox);
        return card;
    }

    /** Two names with their values under them, side by side; the values can be selected. */
    private TextView[] pair(LinearLayout card, String left, String right) {
        LinearLayout row = new LinearLayout(a);
        row.setBaselineAligned(false);
        row.setPadding(0, M3.dp(a, 4), 0, M3.dp(a, 4));
        TextView[] r = new TextView[2];
        for (int i = 0; i < 2; i++) {
            LinearLayout box = new LinearLayout(a);
            box.setOrientation(LinearLayout.VERTICAL);
            box.setPadding(0, 0, M3.dp(a, i == 0 ? 12 : 0), 0);
            box.addView(M3.bodySmall(a, i == 0 ? left : right));
            r[i] = M3.titleSmall(a, "…");
            r[i].setTextIsSelectable(true);
            box.addView(r[i]);
            row.addView(box, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        }
        card.addView(row);
        return r;
    }

    // ---------------------------------------------------------------- every 2 s
    void update() {
        long now = SystemClock.elapsedRealtime();
        if (now - pastAt > 10000) { Arrays.fill(cpuPast, -1f); Arrays.fill(ramPast, -1f); }   // the app was away: do not join the two times
        pastAt = now;
        text(uptime, a.getString(R.string.dash_uptime, SysInfo.duration(now)));
        showBattery();
        showNetwork();
        showMemory();
        disk.update();
        if (!reading) { reading = true; reader.execute(() -> { readCpu(); disk.read(); }); }
    }

    private void showMemory() {
        SysInfo.Memory m = SysInfo.memory(readText("/proc/meminfo"));
        if (m.total <= 0) { ramSummary.setText(a.getString(R.string.dash_memory_hidden)); return; }
        float f = m.usedFraction();
        ramRing.setValue(f);
        ramRing.setContentDescription(a.getString(R.string.dash_memory_cd, SysInfo.percent(m.used(), m.total)));
        push(ramPast, f);
        ramLine.set(ramPast);
        text(ramUsed.value, Util.size(m.used()));
        text(ramFree.value, Util.size(m.available));
        text(ramTotal.value, Util.size(m.total));
        text(ramSummary, f >= Charts.HIGH ? a.getString(R.string.dash_memory_almost_full) : a.getString(R.string.dash_last_minute));
        ramSummary.setTextColor(f >= Charts.HIGH ? M3Theme.error(a) : M3Theme.onSurfaceVariant(a));
        text(pcMemory, a.getString(R.string.dash_memory_usable, Util.size(m.total)));
        swapBox.setVisibility(m.swapTotal > 0 ? View.VISIBLE : View.GONE);
        if (m.swapTotal > 0) {
            swapBar.setValue(m.swapUsed() / (float) m.swapTotal);
            swapBar.setContentDescription(a.getString(R.string.dash_swap_cd, SysInfo.percent(m.swapUsed(), m.swapTotal)));
            text(swapText, a.getString(R.string.dash_swap_used, Util.size(m.swapUsed()), Util.size(m.swapTotal)));
        }
    }

    private void showBattery() {
        Intent b = a.registerReceiver(null, new IntentFilter(Intent.ACTION_BATTERY_CHANGED));
        int level = b == null ? -1 : b.getIntExtra(BatteryManager.EXTRA_LEVEL, -1), scale = b == null ? 0 : b.getIntExtra(BatteryManager.EXTRA_SCALE, 100);
        boolean there = level >= 0 && scale > 0 && b.getBooleanExtra(BatteryManager.EXTRA_PRESENT, true);
        battery.setVisibility(there ? View.VISIBLE : View.GONE);
        batteryPanel.setVisibility(battery.getVisibility());
        if (!there) return;
        int st = b.getIntExtra(BatteryManager.EXTRA_STATUS, 0);
        int pct = level * 100 / scale;
        int pill = st == BatteryManager.BATTERY_STATUS_CHARGING ? R.string.dash_battery_pill_charging
                : st == BatteryManager.BATTERY_STATUS_FULL ? R.string.dash_battery_pill_full
                : b.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) != 0 ? R.string.dash_battery_pill_plugged : R.string.dash_battery_pill;
        int state = st == BatteryManager.BATTERY_STATUS_CHARGING ? R.string.dash_battery_state_charging
                : st == BatteryManager.BATTERY_STATUS_FULL ? R.string.dash_battery_state_full
                : b.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) != 0 ? R.string.dash_battery_state_plugged : R.string.dash_battery_state;
        text(battery, a.getString(pill, pct));
        text(pcBattery, a.getString(state, pct));
        batteryArt.set(level / (float) scale);
        BatteryManager m = a.getSystemService(BatteryManager.class);
        long left = st == BatteryManager.BATTERY_STATUS_CHARGING ? m.computeChargeTimeRemaining() : -1;
        boolean full = left > 0;
        if (st == BatteryManager.BATTERY_STATUS_DISCHARGING && android.os.Build.VERSION.SDK_INT >= 31) {
            java.time.Duration d = a.getSystemService(android.os.PowerManager.class).getBatteryDischargePrediction();
            if (d != null) left = d.toMillis();
        }
        int turns = android.os.Build.VERSION.SDK_INT >= 34 ? b.getIntExtra(BatteryManager.EXTRA_CYCLE_COUNT, 0) : 0;
        String watts = st == BatteryManager.BATTERY_STATUS_CHARGING || st == BatteryManager.BATTERY_STATUS_DISCHARGING
                ? SysInfo.watts(m.getIntProperty(BatteryManager.BATTERY_PROPERTY_CURRENT_NOW), b.getIntExtra(BatteryManager.EXTRA_VOLTAGE, 0)) : "";
        StringBuilder more = new StringBuilder();
        if (left > 0) more.append(a.getString(full ? R.string.dash_battery_full_in : R.string.dash_battery_time_left, SysInfo.duration(left)));
        if (!watts.isEmpty()) { if (more.length() > 0) more.append(" • "); more.append(watts); }
        if (turns > 0) { if (more.length() > 0) more.append(" • "); more.append(a.getString(R.string.dash_battery_cycles, turns)); }
        text(pcBatteryMore, more.toString());
        pcBatteryMore.setVisibility(more.length() == 0 ? View.GONE : View.VISIBLE);
    }

    private void showNetwork() {
        String s = null;
        try {
            ConnectivityManager cm = a.getSystemService(ConnectivityManager.class);
            NetworkCapabilities n = cm.getNetworkCapabilities(cm.getActiveNetwork());
            if (n == null) s = a.getString(R.string.dash_offline);
            else if (n.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) {
                WifiInfo w = n.getTransportInfo() instanceof WifiInfo ? (WifiInfo) n.getTransportInfo() : null;
                int std = w == null ? 0 : w.getWifiStandard();
                s = "Wi-Fi" + (std >= 4 && std <= 6 ? " " + std : std == 8 ? " 7" : "") + (w != null && w.getLinkSpeed() > 0 ? ", " + w.getLinkSpeed() + " Mbps" : "");
            }
            else if (n.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)) s = a.getString(R.string.dash_network_cable);
            else if (n.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)) s = a.getString(R.string.dash_mobile_network);
            else s = a.getString(R.string.dash_online);
        } catch (Exception e) {
            // no answer: no pill
        }
        network.setVisibility(s == null ? View.GONE : View.VISIBLE);
        if (s != null) text(network, s);
    }

    /** On the reader's thread. */
    private void readCpu() {
        float[] load = null;
        long khz = 0;
        int degrees = 0;
        int[] c = null;
        try {
            if (cpus == null) { cpus = CpuStats.cpus(CPU); cores = CpuStats.cores(CPU, cpus); }
            if (stat == null && !statClosed) {
                try { stat = new RandomAccessFile("/proc/stat", "r"); } catch (Exception e) { statClosed = true; }   // SELinux blocks
            }
            // the file stays open: with SELinux only watching, every opening would be a line in the log
            load = stat != null ? stats.fromStat(readAll(stat)) : stats.fromIdle(CPU, cpus, System.nanoTime() / 1000);
            c = load != null && load.length == cores.length ? cores : null;
            khz = CpuStats.fastest(CPU, cpus);
            degrees = temperature();
        } catch (Exception e) {
            // this round has no answer
        }
        final float[] l = load;
        final int[] co = c;
        final long k = khz;
        final int t = degrees;
        a.runOnUiThread(() -> showCpu(l, co, k, t));
    }

    /** A file of /proc from its start; it stays open. */
    static String readAll(RandomAccessFile f) throws Exception {
        f.seek(0);
        byte[] b = new byte[65536];
        int n = 0, r;
        while (n < b.length && (r = f.read(b, n, b.length - n)) > 0) n += r;
        return new String(b, 0, n, StandardCharsets.US_ASCII);
    }

    private void showCpu(float[] load, int[] c, long khz, int degrees) {
        reading = false;
        text(cpuClock, (khz > 0 ? a.getString(R.string.dash_fastest_core, SysInfo.clock(khz)) : "") + (khz > 0 && degrees > 0 ? "\n" : "") + (degrees > 0 ? degrees + " °C" : ""));
        if (load == null) {
            if (++misses == 4) { cpuBox.setVisibility(View.GONE); cpuNone.setVisibility(View.VISIBLE); }
            return;
        }
        if (misses >= 4) { cpuBox.setVisibility(View.VISIBLE); cpuNone.setVisibility(View.GONE); }
        misses = 0;
        float all = CpuStats.average(load);
        push(cpuPast, all);
        cpuLine.set(cpuPast);
        text(cpuNow, a.getString(R.string.dash_cpu_busy, Math.round(all * 100)));
        float[] each = c == null ? load : CpuStats.byCore(load, c);
        coreBars.set(each);
        StringBuilder say = new StringBuilder(a.getString(R.string.dash_busy_cores));
        for (int i = 0; i < each.length; i++) say.append(' ').append(i + 1).append(": ").append(Math.round(each[i] * 100)).append("%.");
        coreBars.setContentDescription(say);
    }

    /** The processor's temperature in °C, 0 when the laptop does not tell apps. */
    private static int temperature() {
        long t = sensor("/sys/class/thermal", "thermal_zone", "type", "temp", "x86_pkg_temp");
        if (t <= 0) t = sensor("/sys/class/hwmon", "hwmon", "name", "temp1_input", "k10temp", "coretemp", "zenpower");
        return t > 1000 && t < 150000 ? Math.round(t / 1000f) : 0;
    }

    private static long sensor(String dir, String prefix, String name, String value, String... wanted) {
        File[] all = new File(dir).listFiles((d, n) -> n.startsWith(prefix));
        if (all != null) for (File f : all) if (Arrays.asList(wanted).contains(SysInfo.firstLine(readText(new File(f, name).getPath())))) return CpuStats.number(new File(f, value));
        return 0;
    }

    void showSystemPartition(Updater.Info i) { disk.showSystemPartition(i); }

    void noSystemPartition(String why) { disk.noSystemPartition(why); }

    // ---------------------------------------------------------------- helpers
    /** The laptop's maker and model from the firmware (DMI) when the system lets an app read it, else Android's own name. */
    private static String model(String product) {
        String vendor = SysInfo.firstLine(readText("/sys/class/dmi/id/sys_vendor"));
        if (!product.isEmpty()) {
            if (vendor.toLowerCase(java.util.Locale.ROOT).startsWith("dell")) vendor = "Dell";
            return (vendor.isEmpty() || product.startsWith(vendor) ? "" : vendor + " ") + product;
        }
        String mf = android.os.Build.MANUFACTURER, md = android.os.Build.MODEL;
        return mf.isEmpty() || md.toLowerCase(java.util.Locale.ROOT).startsWith(mf.toLowerCase(java.util.Locale.ROOT)) ? md
                : Character.toUpperCase(mf.charAt(0)) + mf.substring(1) + " " + md;
    }

    /** What the graphics driver calls itself (GL_RENDERER), or null. */
    private static String renderer() {
        EGLDisplay d = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY);
        int[] n = new int[2];
        if (d == EGL14.EGL_NO_DISPLAY || !EGL14.eglInitialize(d, n, 0, n, 1)) return null;
        EGLConfig[] cf = new EGLConfig[1];
        int[] want = {EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT, EGL14.EGL_SURFACE_TYPE, EGL14.EGL_PBUFFER_BIT, EGL14.EGL_NONE};
        if (!EGL14.eglChooseConfig(d, want, 0, cf, 0, 1, n, 0) || n[0] < 1) return null;
        EGLContext c = EGL14.eglCreateContext(d, cf[0], EGL14.EGL_NO_CONTEXT, new int[] {EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE}, 0);
        EGLSurface s = EGL14.eglCreatePbufferSurface(d, cf[0], new int[] {EGL14.EGL_WIDTH, 1, EGL14.EGL_HEIGHT, 1, EGL14.EGL_NONE}, 0);
        String r = null;
        if (EGL14.eglMakeCurrent(d, s, s, c)) r = GLES20.glGetString(GLES20.GL_RENDERER);
        EGL14.eglMakeCurrent(d, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT);
        EGL14.eglDestroySurface(d, s);
        EGL14.eglDestroyContext(d, c);
        EGL14.eglReleaseThread();
        return r;
    }

    private static float[] none() {
        float[] f = new float[KEEP];
        Arrays.fill(f, -1f);
        return f;
    }

    private static void push(float[] past, float v) {
        System.arraycopy(past, 1, past, 0, past.length - 1);
        past[past.length - 1] = v;
    }

    /** Sets a text only when it changed (a new layout every 2 s would undo a selection). */
    static void text(TextView v, String s) {
        if (!s.contentEquals(v.getText())) v.setText(s);
    }

    /** A small text file (at most 64 KB), or "" if it cannot be read. */
    static String readText(String path) {
        try (java.io.FileInputStream in = new java.io.FileInputStream(path)) {
            byte[] b = new byte[65536];
            int n = 0, r;
            while (n < b.length && (r = in.read(b, n, b.length - n)) > 0) n += r;
            return new String(b, 0, n, StandardCharsets.UTF_8);
        } catch (Exception e) {
            return "";
        }
    }
}
