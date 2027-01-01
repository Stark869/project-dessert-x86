package org.dessert86.pccast;

import android.Manifest;
import android.app.Activity;
import android.app.Dialog;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.res.Configuration;
import android.media.projection.MediaProjectionConfig;
import android.media.projection.MediaProjectionManager;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.text.InputType;
import android.view.Gravity;
import android.view.View;
import android.view.Window;
import android.widget.Button;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.Switch;
import android.widget.TextView;
import android.widget.Toast;

import org.dessert86.pccast.ui.Ui;

import java.util.Locale;

/**
 * PC Cast's window. Ready or waiting: the QR code and the six digits on the left, on the right what casting needs and the big button.
 * Connected: the phone's name, what goes over the line and where it touches. Everything it shows is read from Session.
 */
public class MainActivity extends Activity {
    private static final int REQ_CAPTURE = 1;

    private final Handler clock = new Handler(Looper.getMainLooper());
    private final Runnable tick = new Runnable() { @Override public void run() { refresh(); clock.postDelayed(this, 500); } };

    private FrameLayout body;
    private TextView chip;
    /** What the window is built for; it is built anew only when this changes. */
    private String built = "";
    private String helper = "check";           // check, ready or missing
    private boolean checking;

    private QrView qr;
    private TextView digits, address, network;
    private TextView name, session, resolution, fps, bitrate, touchRate, lastTouch;
    private TouchPreview preview;
    private long seenAt, seenFrames, seenBytes, seenTouches;

    @Override protected void onCreate(Bundle b) {
        super.onCreate(b);
        Session.load(this);
        LinearLayout root = Ui.column(this);
        root.setBackgroundColor(Ui.BG);
        LinearLayout head = Ui.row(this);
        int p = Ui.dp(this, 20);
        head.setPadding(p, Ui.dp(this, 14), p, Ui.dp(this, 6));
        ImageView icon = Ui.icon(this, R.mipmap.ic_launcher, 0);
        head.addView(icon, Ui.at(this, 40, 40, 0, 0));
        head.addView(Ui.bold(this, "PC Cast", 20, Ui.TEXT), Ui.at(this, -2, -2, 12, 0));
        chip = Ui.chip(this, "Ready", Ui.HIGH, Ui.DIM);
        head.addView(chip, Ui.at(this, -2, -2, 12, 0));
        LinearLayout.LayoutParams gap = Ui.share(this, 0, 0);
        gap.height = 1;                              // (a plain View would take all the height there is)
        head.addView(new View(this), gap);
        head.addView(Ui.round(this, R.drawable.ic_settings, "Settings", 0, Ui.DIM, v -> settings()), Ui.at(this, 44, 44, 0, 0));
        root.addView(head);
        ScrollView scroll = new ScrollView(this);
        scroll.setFillViewport(true);
        body = new FrameLayout(this);
        body.setPadding(p, Ui.dp(this, 8), p, p);
        scroll.addView(body);
        root.addView(scroll, new LinearLayout.LayoutParams(-1, 0, 1));
        Ui.keepClear(root);
        setContentView(root);
        Ui.darkBars(this);
        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED)
            requestPermissions(new String[] {Manifest.permission.POST_NOTIFICATIONS}, 2);
    }

    @Override protected void onStart() { super.onStart(); checkHelper(); clock.post(tick); }
    @Override protected void onStop() { super.onStop(); clock.removeCallbacks(tick); }
    @Override public void onConfigurationChanged(Configuration c) { super.onConfigurationChanged(c); refresh(); }

    private void checkHelper() {
        if (checking) return;
        checking = true;
        new Thread(() -> {
            boolean ok = Session.inject.ready();
            if (Session.status != Session.LIVE) Session.inject.close();
            runOnUiThread(() -> { checking = false; helper = ok ? "ready" : "missing"; refresh(); });
        }).start();
    }

    private void refresh() {
        boolean wide = getResources().getConfiguration().screenWidthDp >= 760;
        String want = Session.status + " " + wide + " " + helper + " " + Session.asking + " " + Session.problem + " " + Session.touchOn + " " + Session.wantFps + " " + Session.wantSize + " " + (Session.status != Session.LIVE && Session.lan() != null);
        if (!want.equals(built)) {
            built = want;
            body.removeAllViews();
            LinearLayout all = Ui.column(this);
            if (Session.asking != null) all.addView(takeover(), Ui.wide(this, 0));
            all.addView(Session.status == Session.LIVE ? live(wide) : ready(wide), Ui.wide(this, Session.asking != null ? 14 : 0));
            body.addView(all, new FrameLayout.LayoutParams(wide ? Math.min(Ui.dp(this, 1180), getResources().getDisplayMetrics().widthPixels) : -1, -2, Gravity.CENTER_HORIZONTAL));
            if (Session.status == Session.LIVE) Ui.paintChip(chip, "Streaming", Ui.GOOD_BOX, Ui.GOOD);
            else if (Session.status == Session.WAITING) Ui.paintChip(chip, "Waiting for phone", Ui.ACCENT_BOX, Ui.ON_ACCENT_BOX);
            else Ui.paintChip(chip, "Ready", Ui.HIGH, Ui.DIM);
        }
        if (Session.status == Session.LIVE) numbers(); else pairing();
    }

    // ---- ready and waiting ----

    private View ready(boolean wide) {
        LinearLayout panes = wide ? new LinearLayout(this) : Ui.column(this);
        panes.addView(pairCard(), wide ? Ui.share(this, 0, 0) : Ui.wide(this, 0));
        panes.addView(checksCard(), wide ? Ui.share(this, 16, 0) : Ui.wide(this, 16));
        return panes;
    }

    private View pairCard() {
        LinearLayout c = Ui.card(this, Ui.CARD, 20);
        LinearLayout top = Ui.row(this);
        top.addView(Ui.bold(this, "Pair phone", 15, Ui.DIM), Ui.share(this, 0, 0));
        top.addView(Ui.pill(this, "Refresh", R.drawable.ic_refresh, Ui.HIGH, Ui.TEXT, 36, v -> { Session.code = Session.newCode(); refresh(); }));
        c.addView(top);
        qr = new QrView(this);
        LinearLayout.LayoutParams q = Ui.at(this, 232, 232, 0, 16);
        q.gravity = Gravity.CENTER_HORIZONTAL;
        c.addView(qr, q);
        LinearLayout code = Ui.row(this);
        code.setBackground(Ui.shape(this, Ui.HIGH, 18, Ui.LINE));
        code.setPadding(Ui.dp(this, 18), Ui.dp(this, 8), Ui.dp(this, 8), Ui.dp(this, 8));
        digits = Ui.mono(this, "", 30, Ui.ON_ACCENT_BOX);
        digits.setLetterSpacing(0.12f);
        digits.setTypeface(digits.getTypeface(), android.graphics.Typeface.BOLD);
        code.addView(digits, Ui.share(this, 0, 0));
        code.addView(Ui.round(this, R.drawable.ic_copy, "Copy code", 0xFF383D4B, Ui.TEXT, v -> {
            CastService.copyCode(this);
            if (Build.VERSION.SDK_INT < 33) Toast.makeText(this, "Code copied", Toast.LENGTH_SHORT).show();
        }), Ui.at(this, 44, 44, 0, 0));
        c.addView(code, Ui.wide(this, 18));
        address = Ui.mono(this, "", 13, Ui.DIM);
        address.setGravity(Gravity.CENTER);
        c.addView(address, Ui.wide(this, 14));
        return c;
    }

    private View checksCard() {
        boolean waiting = Session.status == Session.WAITING;
        LinearLayout c = Ui.card(this, Ui.SURFACE, 20);
        c.addView(Ui.bold(this, waiting ? "Waiting for your phone" : "Ready to cast", 22, Ui.TEXT));
        c.addView(Ui.text(this, waiting ? "Scan the QR code in Dessert Cast, or enter the address and the six digits there. The phone has to be in the same network."
                : "Press Start casting. Android asks what to share: choose the screen, then Share. Then scan the QR code in the Dessert Cast app on your phone.", 14, Ui.DIM), Ui.wide(this, 6));
        if (Session.problem != null) c.addView(banner(Session.problem, Ui.BAD_BOX, Ui.BAD), Ui.wide(this, 14));

        LinearLayout rows = Ui.card(this, Ui.CARD, 0);
        boolean missing = helper.equals("missing");
        Button again = missing ? Ui.pill(this, "Try again", 0, Ui.HIGH, Ui.TEXT, 36, v -> checkHelper()) : null;
        rows.addView(check(missing ? R.drawable.ic_warn : R.drawable.ic_check, missing ? Ui.WARN_BOX : Ui.GOOD_BOX, missing ? Ui.WARN : Ui.GOOD, "Input helper",
                missing ? "Not running: the phone can watch, but not control" : helper.equals("ready") ? "Ready: the phone can control this laptop" : "Checking…", again, null));
        LinearLayout choices = Ui.row(this);
        choices.addView(Ui.choice(this, new String[] {"30", "60 fps"}, Session.wantFps == 30 ? 0 : 1, i -> { Session.wantFps = i == 0 ? 30 : 60; Session.save(this); refresh(); }));
        final int[] sizes = {0, 1080, 720};
        choices.addView(Ui.choice(this, new String[] {"Auto", "1080p", "720p"}, Session.wantSize == 0 ? 0 : Session.wantSize == 1080 ? 1 : 2,
                i -> { Session.wantSize = sizes[i]; Session.save(this); refresh(); }), Ui.at(this, -2, -2, 8, 0));
        rows.addView(line());
        rows.addView(check(R.drawable.ic_video, Ui.ACCENT_BOX, Ui.ACCENT, "Video", waiting ? String.format(Locale.ROOT, "H.264, %d×%d at %d fps", Session.width, Session.height, Session.fps)
                : "H.264, smaller or slower if this laptop cannot keep up", null, waiting ? null : choices));
        rows.addView(line());
        boolean lan = Session.lan() != null;
        LinearLayout net = check(lan ? R.drawable.ic_wifi : R.drawable.ic_warn, lan ? Ui.GOOD_BOX : Ui.WARN_BOX, lan ? Ui.GOOD : Ui.WARN, "Network", "", null, null);
        network = (TextView) net.findViewWithTag("detail");
        rows.addView(net);
        c.addView(rows, Ui.wide(this, 18));

        if (missing && !waiting) c.addView(banner("View only: you can cast, but taps on the phone do nothing until the input helper runs. A restart of the laptop starts it.", Ui.WARN_BOX, Ui.WARN), Ui.wide(this, 14));
        Button go = waiting ? Ui.pill(this, "Stop casting", R.drawable.ic_close, Ui.BAD_BOX, Ui.BAD, 54, v -> stop())
                : Ui.pill(this, "Start casting", R.drawable.ic_cast, Ui.ACCENT, Ui.ON_ACCENT, 54, v -> start());
        c.addView(go, Ui.at(this, -1, 54, 0, 20));
        if (!waiting) go.requestFocus();
        return c;
    }

    private View line() {
        View v = new View(this);
        v.setBackgroundColor(Ui.LINE);
        v.setLayoutParams(new LinearLayout.LayoutParams(-1, Math.max(1, Ui.dp(this, 1))));
        return v;
    }

    private LinearLayout check(int icon, int fill, int colour, String title, String detail, View button, View below) {
        LinearLayout c = Ui.column(this), r = Ui.row(this), words = Ui.column(this);
        int p = Ui.dp(this, 14);
        c.setPadding(p, p, p, p);
        r.addView(Ui.disc(this, icon, fill, colour, 99), Ui.at(this, 40, 40, 0, 0));
        words.addView(Ui.bold(this, title, 15, Ui.TEXT));
        TextView d = Ui.text(this, detail, 13, colour == Ui.ACCENT ? Ui.DIM : colour);
        d.setTag("detail");
        words.addView(d);
        r.addView(words, Ui.share(this, 14, 0));
        if (button != null) r.addView(button, Ui.at(this, -2, -2, 8, 0));
        c.addView(r);
        if (below != null) c.addView(below, Ui.wrap(this, 12));
        return c;
    }

    private View banner(String s, int fill, int colour) {
        TextView t = Ui.text(this, s, 14, colour);
        int p = Ui.dp(this, 14);
        t.setPadding(p, p, p, p);
        t.setBackground(Ui.shape(this, fill, 18, 0));
        return t;
    }

    private void pairing() {
        String[] lan = Session.lan();
        digits.setText(Session.spacedCode());
        digits.setContentDescription("Code " + Pairing.digits(Session.code).replace("", " ").trim());
        qr.show(lan == null ? null : new Pairing(lan[1], Session.port, Session.code).link());
        address.setText(lan == null ? "no network" : lan[0] + " · " + lan[1] + ":" + Session.port);
        network.setText(lan == null ? "Connect this laptop to the Wi-Fi your phone uses" : Session.status == Session.WAITING ? "Listening for one phone" : "Connected");
    }

    // ---- connected ----

    private View live(boolean wide) {
        LinearLayout c = Ui.card(this, Ui.SURFACE, 20);
        LinearLayout top = Ui.row(this), words = Ui.column(this), pills = Ui.row(this);
        top.addView(Ui.disc(this, R.drawable.ic_phone, Ui.GOOD_BOX, Ui.GOOD, 16), Ui.at(this, 48, 48, 0, 0));
        name = Ui.bold(this, Session.phone, 18, Ui.TEXT);
        session = Ui.mono(this, "", 13, Ui.DIM);
        words.addView(name); words.addView(session);
        top.addView(words, Ui.share(this, 14, 0));
        boolean on = Session.touchOn;
        pills.addView(Ui.pill(this, on ? "Remote touch: on" : "Remote touch: off", 0, on ? Ui.ACCENT_BOX : Ui.HIGH, on ? Ui.ON_ACCENT_BOX : Ui.DIM, 42, v -> { CastService.setTouch(!Session.touchOn); refresh(); }));
        pills.addView(Ui.pill(this, "Disconnect", 0, Ui.BAD_BOX, Ui.BAD, 42, v -> CastService.disconnectPhone()), Ui.at(this, -2, -2, 8, 0));
        pills.addView(Ui.pill(this, "Stop casting", 0, Ui.HIGH, Ui.TEXT, 42, v -> stop()), Ui.at(this, -2, -2, 8, 0));
        if (wide) top.addView(pills);
        c.addView(top);
        if (!wide) c.addView(pills, Ui.wrap(this, 16));
        if (helper.equals("missing")) c.addView(banner("View only: the input helper is not running, so taps on the phone do nothing.", Ui.WARN_BOX, Ui.WARN), Ui.wide(this, 16));

        resolution = Ui.mono(this, "", 17, Ui.TEXT); fps = Ui.mono(this, "", 17, Ui.TEXT);
        bitrate = Ui.mono(this, "", 17, Ui.ACCENT); touchRate = Ui.mono(this, "", 17, Ui.GOOD);
        View[] tiles = {tile("RESOLUTION", resolution), tile("FPS", fps), tile("BITRATE", bitrate), tile("TOUCH EVENTS/S", touchRate)};
        for (int i = 0; i < 4; i += wide ? 4 : 2) {
            LinearLayout r = Ui.row(this);
            for (int k = i; k < i + (wide ? 4 : 2); k++) r.addView(tiles[k], Ui.share(this, k == i ? 0 : 10, 0));
            c.addView(r, Ui.wide(this, i == 0 ? 18 : 10));
        }
        LinearLayout cap = Ui.row(this);
        cap.addView(Ui.text(this, "Where the phone touches this screen", 13, Ui.DIM), Ui.share(this, 0, 0));
        lastTouch = Ui.mono(this, "", 13, Ui.ACCENT);
        cap.addView(lastTouch);
        c.addView(cap, Ui.wide(this, 18));
        preview = new TouchPreview(this);
        int w = wide ? 560 : Math.min(560, getResources().getConfiguration().screenWidthDp - 80);
        LinearLayout.LayoutParams p = Ui.at(this, w, Math.max(120, w * Session.height / Math.max(1, Session.width)), 0, 10);
        p.gravity = Gravity.CENTER_HORIZONTAL;
        c.addView(preview, p);
        seenAt = 0;
        return c;
    }

    private View tile(String title, TextView value) {
        LinearLayout t = Ui.card(this, Ui.CARD, 14);
        TextView n = Ui.text(this, title, 11, Ui.DIM);
        n.setLetterSpacing(0.08f);
        t.addView(n);
        t.addView(value, Ui.wrap(this, 4));
        return t;
    }

    private void numbers() {
        long now = SystemClock.elapsedRealtime(), s = (now - Session.since) / 1000, f = Session.frames, b = Session.bytes, t = Session.touches;
        name.setText(Session.phone);
        session.setText(String.format(Locale.ROOT, "%02d:%02d · code %s", s / 60, s % 60, Session.spacedCode()));
        resolution.setText(Session.width + "×" + Session.height);
        if (seenAt == 0 || f < seenFrames) { fps.setText("…"); bitrate.setText("…"); touchRate.setText("0"); }
        else if (now - seenAt < 950) { preview.invalidate(); return; }
        else {
            double sec = (now - seenAt) / 1000.0;
            fps.setText(String.format(Locale.ROOT, "%.0f of %d", (f - seenFrames) / sec, Session.fps));
            bitrate.setText(String.format(Locale.ROOT, "%.1f Mbps", (b - seenBytes) * 8 / sec / 1e6));
            touchRate.setText(String.format(Locale.ROOT, "%.0f", (t - seenTouches) / sec));
        }
        seenAt = now; seenFrames = f; seenBytes = b; seenTouches = t;
        lastTouch.setText(Session.lastX < 0 ? "no touch yet" : String.format(Locale.ROOT, "%.1f %% · %.1f %%", Session.lastX / 10.0, Session.lastY / 10.0));
        preview.invalidate();
    }

    private View takeover() {
        LinearLayout c = Ui.card(this, Ui.ACCENT_BOX, 16);
        c.addView(Ui.bold(this, Session.asking + " wants to connect", 17, Ui.ON_ACCENT_BOX));
        c.addView(Ui.text(this, "It knows the code. Only one phone can be connected: if you let it in, " + Session.phone + " is disconnected.", 14, Ui.ON_ACCENT_BOX), Ui.wide(this, 4));
        LinearLayout r = Ui.row(this);
        r.addView(Ui.pill(this, "Let it in", 0, Ui.ACCENT, Ui.ON_ACCENT, 40, v -> CastService.answerPhone(true)));
        r.addView(Ui.pill(this, "No", 0, Ui.HIGH, Ui.TEXT, 40, v -> CastService.answerPhone(false)), Ui.at(this, -2, -2, 8, 0));
        c.addView(r, Ui.wrap(this, 12));
        return c;
    }

    // ---- start, stop, settings ----

    private void start() {
        MediaProjectionManager m = getSystemService(MediaProjectionManager.class);
        // The whole screen, not one app: touches are for the whole screen too.
        startActivityForResult(Build.VERSION.SDK_INT >= 34 ? m.createScreenCaptureIntent(MediaProjectionConfig.createConfigForDefaultDisplay())
                : m.createScreenCaptureIntent(), REQ_CAPTURE);
    }

    private void stop() { stopService(new Intent(this, CastService.class)); }

    @Override protected void onActivityResult(int request, int result, Intent data) {
        super.onActivityResult(request, result, data);
        if (request != REQ_CAPTURE) return;
        if (result != RESULT_OK || data == null) { Session.problem = "Casting needs your permission to record the screen."; refresh(); return; }
        startForegroundService(new Intent(this, CastService.class).putExtra(CastService.EXTRA_RESULT_CODE, result).putExtra(CastService.EXTRA_RESULT_DATA, data));
    }

    private void settings() {
        Dialog d = new Dialog(this);
        d.requestWindowFeature(Window.FEATURE_NO_TITLE);
        LinearLayout c = Ui.card(this, Ui.CARD, 22);
        c.addView(Ui.bold(this, "PC Cast settings", 20, Ui.TEXT));
        c.addView(Ui.bold(this, "TCP port", 15, Ui.TEXT), Ui.wide(this, 18));
        EditText port = new EditText(this);
        port.setInputType(InputType.TYPE_CLASS_NUMBER);
        port.setText(String.valueOf(Session.port));
        port.setTypeface(android.graphics.Typeface.MONOSPACE);
        port.setTextColor(Ui.TEXT);
        port.setBackground(Ui.shape(this, Ui.FIELD, 14, Ui.LINE));
        int p = Ui.dp(this, 14);
        port.setPadding(p, p, p, p);
        port.setEnabled(Session.status == Session.IDLE);
        c.addView(port, Ui.wide(this, 8));
        TextView note = Ui.text(this, Session.status == Session.IDLE ? "1024 to 65535. The QR code contains it; enter it on the phone if you type the address." : "Stop casting to change it.", 13, Ui.DIM);
        c.addView(note, Ui.wide(this, 6));
        LinearLayout cross = Ui.row(this), words = Ui.column(this);
        cross.setBackground(Ui.shape(this, Ui.HIGH, 18, 0));
        cross.setPadding(p, p, p, p);
        words.addView(Ui.bold(this, "Show touch crosshair", 15, Ui.TEXT));
        words.addView(Ui.text(this, "Lines through the last touch, to check that it lands where it should", 13, Ui.DIM));
        cross.addView(words, Ui.share(this, 0, 0));
        Switch s = new Switch(this);
        s.setChecked(Session.crosshair);
        s.setContentDescription("Show touch crosshair");
        cross.addView(s, Ui.at(this, -2, -2, 12, 0));
        cross.setOnClickListener(v -> s.toggle());
        c.addView(cross, Ui.wide(this, 18));
        LinearLayout sound = Ui.row(this), w2 = Ui.column(this);
        sound.setBackground(Ui.shape(this, Ui.SURFACE, 18, Ui.LINE));
        sound.setPadding(p, p, p, p);
        sound.setAlpha(0.6f);
        w2.addView(Ui.bold(this, "Sound", 15, Ui.TEXT));
        w2.addView(Ui.text(this, "The laptop's sound stays on the laptop for now", 13, Ui.DIM));
        sound.addView(w2, Ui.share(this, 0, 0));
        sound.addView(Ui.chip(this, "Coming later", Ui.HIGH, Ui.DIM));
        c.addView(sound, Ui.wide(this, 10));
        LinearLayout.LayoutParams right = Ui.wrap(this, 20);
        right.gravity = Gravity.END;
        c.addView(Ui.pill(this, "Done", 0, Ui.ACCENT, Ui.ON_ACCENT, 44, v -> {
            int n = Pairing.number(port.getText().toString().trim(), 5);
            if (!Pairing.validPort(n)) { note.setText("Choose a number from 1024 to 65535."); note.setTextColor(Ui.BAD); return; }
            Session.port = n;
            Session.crosshair = s.isChecked();
            Session.save(this);
            d.dismiss();
            refresh();
        }), right);
        ScrollView scroll = new ScrollView(this);
        scroll.addView(c);
        d.setContentView(scroll);
        d.getWindow().setBackgroundDrawableResource(android.R.color.transparent);
        d.show();
        d.getWindow().setLayout(Math.min(Ui.dp(this, 480), getResources().getDisplayMetrics().widthPixels - Ui.dp(this, 24)), -2);
    }
}
