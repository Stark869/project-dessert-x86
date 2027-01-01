package org.dessert86.dessertcast;

import android.Manifest;
import android.app.Activity;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.ActivityInfo;
import android.content.pm.PackageManager;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.text.Editable;
import android.text.InputFilter;
import android.text.InputType;
import android.text.TextWatcher;
import android.view.Gravity;
import android.view.View;
import android.view.WindowInsets;
import android.view.WindowInsetsController;
import android.view.WindowManager;
import android.view.inputmethod.EditorInfo;
import android.widget.Button;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.ImageButton;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import org.dessert86.pccast.Pairing;
import org.dessert86.pccast.Proto;
import org.dessert86.pccast.ui.Ui;

import java.util.Locale;

/**
 * Dessert Cast's two screens. Pairing: scan the laptop's code, or type its six digits and address. Viewing: the laptop's screen from
 * edge to edge, with a small handle at the top that brings back the toolbar.
 */
public class MainActivity extends Activity implements Client.Listener {
    private final Handler clock = new Handler(Looper.getMainLooper());

    private String host = "", typed = "";
    private EditText code, address;
    private final TextView[] boxes = new TextView[6];
    private TextView message;
    private Button connect;
    private LinearLayout column;
    private Scanner scanner;
    private View scanArea;

    private Client client;
    private Pairing laptop;
    private CastView view;
    private LinearLayout bar;
    private View handle;
    private Button mode;
    private TextView stats, notice;
    private LinearLayout notices;
    private boolean watching, showStats;
    private long lastShown;

    @Override protected void onCreate(Bundle b) {
        super.onCreate(b);
        String[] recent = recent();
        host = recent.length > 0 ? recent[0] : "";
        pairScreen(null, false);
        link(getIntent());
    }

    @Override protected void onNewIntent(Intent i) { super.onNewIntent(i); link(i); }

    /** A scanned code opened by the phone's own camera app. It is only filled in: any web page can hold such a link. */
    private void link(Intent i) {
        Pairing p = i == null || i.getData() == null ? null : Pairing.parseLink(i.getDataString());
        if (p == null || client != null) return;
        host = p.host + ":" + p.port;
        pairScreen("Press Connect to see the laptop at " + host + ".", false);
        code.setText(Pairing.digits(p.code));
    }

    private SharedPreferences prefs() { return getSharedPreferences("cast", MODE_PRIVATE); }

    private String[] recent() { String s = prefs().getString("recent", ""); return s.isEmpty() ? new String[0] : s.split(" "); }

    private void remember(String h) {
        StringBuilder s = new StringBuilder(h);
        int n = 1;
        for (String o : recent()) if (!o.equals(h) && n++ < 3) s.append(' ').append(o);
        prefs().edit().putString("recent", s.toString()).apply();
    }

    // ---- pairing ----

    private void pairScreen(String say, boolean bad) {
        leave();
        setRequestedOrientation(ActivityInfo.SCREEN_ORIENTATION_PORTRAIT);
        getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        ScrollView scroll = new ScrollView(this);
        scroll.setBackgroundColor(Ui.BG);
        scroll.setFillViewport(true);
        FrameLayout middle = new FrameLayout(this);
        column = Ui.column(this);
        int p = Ui.dp(this, 20);
        column.setPadding(p, p, p, p);
        column.setGravity(Gravity.CENTER_HORIZONTAL);
        column.addView(Ui.icon(this, R.mipmap.ic_launcher, 0), Ui.at(this, 76, 76, 0, 20));
        column.addView(Ui.bold(this, "Dessert Cast", 24, Ui.TEXT), Ui.wrap(this, 14));
        column.addView(Ui.text(this, "See and control your laptop over Wi-Fi", 14, Ui.DIM), Ui.wrap(this, 4));
        message = Ui.text(this, "", 14, Ui.ON_ACCENT_BOX);
        int q = Ui.dp(this, 14);
        message.setPadding(q, q, q, q);
        column.addView(message, Ui.wide(this, 18));
        say(say, bad);
        if (Scanner.hasCamera(this))
            column.addView(Ui.pill(this, "Scan QR code", R.drawable.ic_scan, Ui.ACCENT, Ui.ON_ACCENT, 54, v -> scan()), Ui.at(this, -1, 54, 0, 20));
        column.addView(manual(), Ui.wide(this, 20));
        middle.addView(column, new FrameLayout.LayoutParams(Math.min(Ui.dp(this, 460), getResources().getDisplayMetrics().widthPixels), -2, Gravity.CENTER_HORIZONTAL));
        scroll.addView(middle);
        Ui.keepClear(scroll);
        setContentView(scroll);
        Ui.darkBars(this);
    }

    private void say(String s, boolean bad) {
        if (s != null && s.contentEquals(message.getText())) return;
        message.setVisibility(s == null ? View.GONE : View.VISIBLE);
        message.setText(s);
        message.setTextColor(bad ? Ui.BAD : Ui.ON_ACCENT_BOX);
        message.setBackground(Ui.shape(this, bad ? Ui.BAD_BOX : Ui.ACCENT_BOX, 18, 0));
        if (s != null) message.announceForAccessibility(s);
    }

    private View manual() {
        LinearLayout c = Ui.card(this, Ui.CARD, 18);
        c.addView(Ui.bold(this, "Enter the 6-digit code", 15, Ui.TEXT));
        // One invisible field over six boxes: paste, delete and a screen reader work as in any field.
        FrameLayout f = new FrameLayout(this);
        LinearLayout row = Ui.row(this);
        for (int i = 0; i < 6; i++) {
            boxes[i] = Ui.mono(this, "", 22, Ui.ON_ACCENT_BOX);
            boxes[i].setGravity(Gravity.CENTER);
            LinearLayout.LayoutParams lp = Ui.share(this, i == 0 ? 0 : 7, 0);
            lp.height = Ui.dp(this, 52);
            row.addView(boxes[i], lp);
        }
        row.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
        f.addView(row);
        code = new EditText(this);
        code.setInputType(InputType.TYPE_CLASS_NUMBER);
        code.setFilters(new InputFilter[] {(s, a, b, d, x, y) -> s.toString().replaceAll("[^0-9]", ""), new InputFilter.LengthFilter(6)});
        code.setContentDescription("6-digit code");
        code.setBackground(null);
        code.setTextColor(0);
        code.setCursorVisible(false);
        code.setImeOptions(EditorInfo.IME_ACTION_DONE | EditorInfo.IME_FLAG_NO_EXTRACT_UI);
        code.setText(typed);
        code.addTextChangedListener(new TextWatcher() {
            @Override public void beforeTextChanged(CharSequence s, int a, int b, int d) {}
            @Override public void onTextChanged(CharSequence s, int a, int b, int d) {}
            @Override public void afterTextChanged(Editable e) { typed = e.toString(); digits(); }
        });
        code.setOnFocusChangeListener((v, on) -> digits());
        f.addView(code, new FrameLayout.LayoutParams(-1, Ui.dp(this, 52)));
        c.addView(f, Ui.wide(this, 12));
        c.addView(Ui.text(this, "Laptop's address", 13, Ui.DIM), Ui.wide(this, 16));
        address = new EditText(this);
        address.setText(host);
        address.setHint("192.168.1.42:" + Proto.DEFAULT_PORT);
        address.setHintTextColor(0xFF6B7080);
        address.setTextColor(Ui.TEXT);
        address.setTextSize(15);
        address.setTypeface(android.graphics.Typeface.MONOSPACE);
        address.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_URI);
        address.setSingleLine();
        address.setImeOptions(EditorInfo.IME_ACTION_GO);
        address.setOnEditorActionListener((v, a, e) -> { typedConnect(); return true; });
        address.setBackground(Ui.shape(this, Ui.FIELD, 14, Ui.LINE));
        int p = Ui.dp(this, 14);
        address.setPadding(p, p, p, p);
        c.addView(address, Ui.wide(this, 6));
        String[] recent = recent();
        if (recent.length > 0) {
            LinearLayout chips = Ui.column(this);
            chips.addView(Ui.text(this, "Recent", 13, Ui.DIM));
            for (String r : recent) {
                Button b = Ui.pill(this, r, 0, Ui.HIGH, Ui.ON_ACCENT_BOX, 34, v -> address.setText(r));
                b.setTypeface(android.graphics.Typeface.MONOSPACE);
                chips.addView(b, Ui.wrap(this, 6));
            }
            c.addView(chips, Ui.wide(this, 12));
        }
        connect = Ui.pill(this, "Connect", 0, Ui.HIGH, Ui.TEXT, 48, v -> { if (client != null) { client.close(); client = null; pairScreen(null, false); } else typedConnect(); });
        c.addView(connect, Ui.at(this, -1, 48, 0, 16));
        digits();
        return c;
    }

    private void digits() {
        for (int i = 0; i < 6; i++) {
            boolean next = code != null && code.hasFocus() && i == Math.min(5, typed.length());
            boxes[i].setText(i < typed.length() ? typed.substring(i, i + 1) : "");
            boxes[i].setBackground(Ui.shape(this, Ui.HIGH, 14, next ? Ui.ACCENT : Ui.LINE));
        }
    }

    private void typedConnect() {
        Pairing a = Pairing.parseAddress(address.getText().toString());
        int c = Pairing.parseCode(typed);
        if (c < 0) { say("Enter the six digits PC Cast shows on the laptop.", true); code.requestFocus(); return; }
        if (a == null) { say("Enter the address PC Cast shows under the code, for example 192.168.1.42:" + Proto.DEFAULT_PORT + ".", true); address.requestFocus(); return; }
        connect(new Pairing(a.host, a.port, c));
    }

    private void scan() {
        if (scanner != null) { endScan(); return; }
        if (checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) { requestPermissions(new String[] {Manifest.permission.CAMERA}, 1); return; }
        say(null, false);
        LinearLayout area = Ui.column(this);
        scanner = new Scanner(this, new Scanner.Found() {
            @Override public void found(Pairing p) { endScan(); host = p.host + ":" + p.port; connect(p); }
            @Override public void failed(String why) { if (why != null) endScan(); say(why == null ? "That is another QR code. Use the one PC Cast shows." : why, true); }
        });
        area.addView(scanner, Ui.wide(this, 0));
        LinearLayout row = Ui.row(this);
        row.setGravity(Gravity.CENTER);
        if (getPackageManager().hasSystemFeature(PackageManager.FEATURE_CAMERA_FLASH))
            row.addView(Ui.pill(this, "Light", R.drawable.ic_torch, Ui.HIGH, Ui.TEXT, 42, v -> { boolean on = scanner != null && scanner.toggleTorch();
                Ui.paintPill((Button) v, "Light", R.drawable.ic_torch, on ? Ui.ACCENT : Ui.HIGH, on ? Ui.ON_ACCENT : Ui.TEXT); }));
        row.addView(Ui.pill(this, "Cancel", 0, Ui.HIGH, Ui.TEXT, 42, v -> endScan()), Ui.at(this, -2, -2, 8, 0));
        area.addView(row, Ui.wide(this, 12));
        scanArea = area;
        column.addView(area, column.getChildCount() - 1, Ui.wide(this, 16));
    }

    private void endScan() {
        if (scanner != null) scanner.close();
        scanner = null;
        Ui.detach(scanArea);
        scanArea = null;
    }

    @Override public void onRequestPermissionsResult(int request, String[] names, int[] results) {
        if (request != 1 || results.length == 0) return;
        if (results[0] == PackageManager.PERMISSION_GRANTED) scan();
        else say("Without the camera, enter the six digits and the address instead.", false);
    }

    private void connect(Pairing p) {
        endScan();
        if (client != null) client.close();
        laptop = p;
        host = p.host + ":" + p.port;
        watching = false;
        view = new CastView(this);
        client = new Client(p, view, this);
        final Client c = client;
        view.setTouches(c::touch);
        c.start();
        if (connect != null) { step(Client.CONNECTING, null); address.setText(host); }
    }

    // ---- what the connection says ----

    @Override public void step(int step, String why) {
        if (client == null) return;
        if (step == Client.LIVE) {
            remember(host);
            typed = "";
            if (!watching) viewScreen();
            notices.setVisibility(View.GONE);
        } else if (watching) {
            notices.setVisibility(View.VISIBLE);
            notice.setText(step == Client.FAILED ? why : "Reconnecting…");
            notices.getChildAt(1).setVisibility(step == Client.FAILED ? View.VISIBLE : View.GONE);
            if (step == Client.FAILED) { client.close(); }
        } else if (step == Client.FAILED) {
            client.close(); client = null;
            pairScreen(why, true);
        } else {
            Ui.paintPill(connect, step == Client.CONNECTING ? "Connecting… (cancel)" : "Waiting for the laptop… (cancel)", 0, Ui.HIGH, Ui.TEXT);
            if (step == Client.NOT_CASTING) say("Press Start casting in PC Cast on the laptop. This phone connects by itself then.", false);
            if (step == Client.WAIT_FOR_YES) say("Another phone is connected. Answer the question on the laptop's screen.", false);
        }
    }

    // ---- viewing ----

    private void viewScreen() {
        watching = true;
        setRequestedOrientation(ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        FrameLayout all = new FrameLayout(this);
        all.setBackgroundColor(0xFF000000);
        all.addView(view, new FrameLayout.LayoutParams(-1, -1));

        stats = Ui.mono(this, "", 12, Ui.GOOD);
        stats.setBackground(Ui.shape(this, 0xB0000000, 10, 0));
        int s = Ui.dp(this, 8);
        stats.setPadding(s, s / 2, s, s / 2);
        stats.setVisibility(showStats ? View.VISIBLE : View.GONE);
        FrameLayout.LayoutParams sp = new FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM | Gravity.START);
        sp.setMargins(s, s, s, s);
        all.addView(stats, sp);

        // The handle: a thin line to see, a finger's width to hit. It is the only part of the picture that does not belong to the laptop.
        FrameLayout h = new FrameLayout(this);
        View line = new View(this);
        line.setBackground(Ui.shape(this, 0x80FFFFFF, 99, 0));
        FrameLayout.LayoutParams lp = new FrameLayout.LayoutParams(Ui.dp(this, 44), Ui.dp(this, 5), Gravity.TOP | Gravity.CENTER_HORIZONTAL);
        lp.topMargin = Ui.dp(this, 6);
        h.addView(line, lp);
        h.setContentDescription("Show toolbar");
        h.setOnClickListener(v -> toolbar(true));
        handle = h;
        all.addView(h, new FrameLayout.LayoutParams(Ui.dp(this, 96), Ui.dp(this, 26), Gravity.TOP | Gravity.CENTER_HORIZONTAL));

        bar = Ui.row(this);
        bar.setBackground(Ui.shape(this, 0xF01E222B, 99, Ui.LINE));
        bar.setPadding(s, s, s, s);
        mode = Ui.pill(this, "Touch", 0, Ui.ACCENT_BOX, Ui.ON_ACCENT_BOX, 42, v -> {
            view.setZoomMode(!view.zoomMode());
            Ui.paintPill(mode, view.zoomMode() ? "Zoom" : "Touch", 0, Ui.ACCENT_BOX, Ui.ON_ACCENT_BOX);
            mode.setContentDescription(view.zoomMode() ? "Zoom mode: fingers move the picture" : "Touch mode: fingers control the laptop");
            toolbar(true);
        });
        bar.addView(mode);
        bar.addView(Ui.round(this, R.drawable.ic_rotate, "Turn", 0, Ui.TEXT, v -> {
            boolean wide = getResources().getConfiguration().screenWidthDp > getResources().getConfiguration().screenHeightDp;
            setRequestedOrientation(wide ? ActivityInfo.SCREEN_ORIENTATION_SENSOR_PORTRAIT : ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE);
            toolbar(true);
        }), Ui.at(this, 42, 42, 4, 0));
        bar.addView(Ui.round(this, R.drawable.ic_stats, "Numbers", 0, Ui.TEXT, v -> { showStats = !showStats; stats.setVisibility(showStats ? View.VISIBLE : View.GONE); toolbar(true); }), Ui.at(this, 42, 42, 0, 0));
        ImageButton end = Ui.round(this, R.drawable.ic_close, "Disconnect", Ui.BAD_BOX, Ui.BAD, v -> pairScreen(null, false));
        bar.addView(end, Ui.at(this, 42, 42, 6, 0));
        FrameLayout.LayoutParams bp = new FrameLayout.LayoutParams(-2, -2, Gravity.TOP | Gravity.CENTER_HORIZONTAL);
        bp.topMargin = Ui.dp(this, 12);
        all.addView(bar, bp);

        notices = Ui.card(this, 0xF01E222B, 20);
        notices.setGravity(Gravity.CENTER_HORIZONTAL);
        notice = Ui.bold(this, "", 16, Ui.TEXT);
        notices.addView(notice);
        LinearLayout pills = Ui.row(this);
        pills.addView(Ui.pill(this, "Try again", 0, Ui.ACCENT, Ui.ON_ACCENT, 42, v -> { Pairing p = laptop; pairScreen(null, false); connect(p); }));
        pills.addView(Ui.pill(this, "Back", 0, Ui.HIGH, Ui.TEXT, 42, v -> pairScreen(null, false)), Ui.at(this, -2, -2, 8, 0));
        notices.addView(pills, Ui.wrap(this, 14));
        notices.setVisibility(View.GONE);
        all.addView(notices, new FrameLayout.LayoutParams(-2, -2, Gravity.CENTER));
        setContentView(all);
        connect = null;
        full();
        toolbar(true);
        lastShown = view.shown;
        clock.postDelayed(count, 1000);
    }

    private void full() {
        WindowInsetsController c = getWindow().getInsetsController();
        if (c == null) return;
        c.setSystemBarsBehavior(WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);
        c.hide(WindowInsets.Type.systemBars());
    }

    @Override public void onWindowFocusChanged(boolean has) { super.onWindowFocusChanged(has); if (has && watching) full(); }

    private final Runnable hide = () -> toolbar(false);

    private void toolbar(boolean on) {
        clock.removeCallbacks(hide);
        bar.setVisibility(on ? View.VISIBLE : View.GONE);
        handle.setVisibility(on ? View.GONE : View.VISIBLE);
        if (on) clock.postDelayed(hide, 4000);
    }

    private final Runnable count = new Runnable() {
        @Override public void run() {
            if (!watching || client == null) return;
            stats.setText(String.format(Locale.ROOT, "%d fps · %s ms · %d dropped", view.shown - lastShown, client.delayMs < 0 ? "…" : String.valueOf(client.delayMs), view.dropped));
            lastShown = view.shown;
            clock.postDelayed(this, 1000);
        }
    };

    private void leave() {
        endScan();
        clock.removeCallbacks(hide);
        clock.removeCallbacks(count);
        if (client != null) client.close();
        client = null;
        if (watching) {
            watching = false;
            WindowInsetsController c = getWindow().getInsetsController();
            if (c != null) c.show(WindowInsets.Type.systemBars());
        }
    }

    @Override public void onBackPressed() { if (watching) toolbar(bar.getVisibility() != View.VISIBLE); else if (scanner != null) endScan(); else super.onBackPressed(); }
    @Override protected void onStop() { super.onStop(); endScan(); }
    @Override protected void onDestroy() { leave(); super.onDestroy(); }
}
