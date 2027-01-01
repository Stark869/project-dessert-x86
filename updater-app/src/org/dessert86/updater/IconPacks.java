package org.dessert86.updater;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.graphics.Bitmap;
import android.net.Uri;
import android.view.View;
import android.view.ViewGroup;
import android.widget.AdapterView;
import android.widget.ArrayAdapter;
import android.widget.Button;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.Spinner;
import android.widget.TextView;

import org.dessert86.icons.Preview;
import org.dessert86.updater.ui.M3;
import org.dessert86.updater.ui.M3Theme;

import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;

/** Settings > General > Icon pack: pick an installed icon pack; the root service (sysupdate.sh "icons", usb/icons.sh) puts its icons on the apps. */
final class IconPacks {
    private static final String[] MARKS = {"org.adw.launcher.THEMES", "com.gau.go.launcherex.theme", "com.novalauncher.THEME", "com.anddoes.launcher.THEME"};

    private static final int PREVIEW = 6;

    /** Android redraws this screen while icons change (our own icon is one of them): what runs and what it said outlives the activity. */
    private static boolean running;
    private static String said;
    private static boolean saidOk;
    private static IconPacks shown;

    private final Activity a;
    final LinearLayout card;
    private final Spinner list;
    private final Button use;
    private final TextView msg;
    private final LinearLayout preview;
    private int previewNo;
    private final List<String> names = new ArrayList<>(), pkgs = new ArrayList<>();

    /** The card of the dashboard. */
    static IconPacks dashboard(Activity a) { return new IconPacks(a); }

    /** Whether p is the card that shows the results (the newest one). */
    static boolean isShown(IconPacks p) { return p == shown; }

    private IconPacks(Activity a) {
        this.a = a;
        card = M3.card(a, M3Theme.AMBER, R.drawable.ic_palette, a.getString(R.string.icons_title), a.getString(R.string.icons_pack));
        TextView intro = M3.body(a, a.getString(R.string.icons_intro));
        intro.setPadding(0, 0, 0, M3.dp(a, 12));
        card.addView(intro);

        names.add(a.getString(R.string.icons_own_icon));
        pkgs.add("none");
        PackageManager pm = a.getPackageManager();
        for (Map.Entry<String, String> e : installed(pm).entrySet()) { names.add(e.getKey()); pkgs.add(e.getValue()); }
        list = new Spinner(a);
        M3.styleSpinner(a, list, M3Theme.AMBER);
        ArrayAdapter<String> ad = new ArrayAdapter<>(a, android.R.layout.simple_spinner_item, names);
        ad.setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item);
        list.setAdapter(ad);
        list.setContentDescription(a.getString(R.string.icons_pack));
        card.addView(list, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, M3.dp(a, 56)));

        preview = new LinearLayout(a);
        preview.setPadding(0, M3.dp(a, 12), 0, 0);
        preview.setFocusable(true);   // one thing for TalkBack: "Preview of ..."
        for (int i = 0; i < PREVIEW; i++) {
            ImageView v = new ImageView(a);
            v.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
            preview.addView(v, new LinearLayout.LayoutParams(0, M3.dp(a, 44), 1f));
        }
        card.addView(preview);
        list.setOnItemSelectedListener(new AdapterView.OnItemSelectedListener() {
            @Override public void onItemSelected(AdapterView<?> p, View v, int i, long id) { showPreview(i); }
            @Override public void onNothingSelected(AdapterView<?> p) { }
        });

        ViewGroup row = M3.buttonRow(a);
        row.setPadding(0, M3.dp(a, 12), 0, 0);
        use = M3.cardButton(a, M3Theme.AMBER, a.getString(R.string.icons_use), true, v -> apply());
        row.addView(use);
        row.addView(M3.cardButton(a, M3Theme.AMBER, a.getString(R.string.icons_find), false, v -> store()));
        card.addView(row);
        msg = M3.bodySmall(a, "");
        msg.setPadding(0, M3.dp(a, 8), 0, 0);
        msg.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        card.addView(msg);
        shown = this;
        refresh();
        if (!running) readCurrent();
    }

    /** Some of this laptop's apps with the icons that choice i gives them; nothing is changed yet. */
    private void showPreview(int i) {
        final int no = ++previewNo, size = M3.dp(a, 44);
        final String pkg = pkgs.get(i), name = names.get(i);
        new Thread(() -> {
            List<Bitmap> got = null;
            try {
                got = Preview.of(a, pkg.equals("none") ? null : pkg, PREVIEW, size);
            } catch (Exception | OutOfMemoryError e) {
                android.util.Log.w("IconPacks", "no preview of " + pkg, e);
            }
            final List<Bitmap> icons = got;
            a.runOnUiThread(() -> {
                if (no != previewNo) return;   // another one was chosen meanwhile
                preview.setVisibility(icons == null || icons.isEmpty() ? View.GONE : View.VISIBLE);
                if (icons == null) { say(a.getString(R.string.icons_unreadable), false, false); return; }
                if (a.getString(R.string.icons_unreadable).contentEquals(msg.getText())) msg.setText("");
                preview.setContentDescription(a.getString(R.string.icons_preview_cd, name));
                for (int k = 0; k < PREVIEW; k++) {
                    ImageView v = (ImageView) preview.getChildAt(k);
                    v.setImageBitmap(k < icons.size() ? icons.get(k) : null);
                    v.setAlpha(0f);
                    v.animate().alpha(1f).setStartDelay(k * 30L).setDuration(200);
                }
            });
        }, "icons-preview").start();
    }

    /** Label -> package. */
    private static Map<String, String> installed(PackageManager pm) {
        Map<String, String> m = new TreeMap<>(String.CASE_INSENSITIVE_ORDER);
        List<Intent> ask = new ArrayList<>();
        for (String s : MARKS) ask.add(new Intent(s));
        ask.add(new Intent(Intent.ACTION_MAIN).addCategory("com.anddoes.launcher.THEME"));
        for (Intent i : ask) for (ResolveInfo r : pm.queryIntentActivities(i, 0)) {
            String p = r.activityInfo.packageName, l = String.valueOf(r.activityInfo.applicationInfo.loadLabel(pm));
            if (m.containsValue(p)) continue;
            m.put(m.containsKey(l) ? l + " (" + p + ")" : l, p);
        }
        return m;
    }

    private void refresh() {
        M3.setButtonEnabled(use, !running);
        list.setEnabled(!running);
        if (running) { say(a.getString(R.string.icons_changing), true, false); return; }
        if (said != null) say(said, saidOk, true);
        else if (pkgs.size() == 1) say(a.getString(R.string.icons_none_installed), true, false);
    }

    private void say(String s, boolean ok, boolean result) {
        msg.setText(s);
        msg.setTextColor(!ok ? M3Theme.error(a) : result ? M3Theme.success(a) : M3Theme.onSurfaceVariant(a));
    }

    private static void onScreen(Runnable r) {
        IconPacks s = shown;
        if (s != null) s.a.runOnUiThread(r);
    }

    private void readCurrent() {
        new Thread(() -> {
            try {
                Root.Result r = Root.call(a, "icons", null, null);
                String now = r.ok ? Root.keyValues(r.body).get("pack") : null;
                onScreen(() -> { if (now != null && pkgs.contains(now)) list.setSelection(pkgs.indexOf(now)); });
            } catch (Exception e) {
                onScreen(() -> {
                    M3.setButtonEnabled(use, false);
                    say(e instanceof Root.NoService ? a.getString(R.string.icons_need_internal) : a.getString(R.string.icons_read_failed, e.getMessage()), false, false);
                });
            }
        }, "icons-read").start();
    }

    private void apply() {
        final String pkg = pkgs.get(list.getSelectedItemPosition()), name = names.get(list.getSelectedItemPosition());
        running = true;
        said = null;
        refresh();
        final android.content.Context app = a.getApplicationContext();
        new Thread(() -> {
            String text;
            boolean ok = false;
            try {
                Root.Result r = Root.call(app, "icons", Root.extra("pack", pkg), null);
                ok = r.ok;
                Map<String, String> v = Root.keyValues(r.body);
                if (!ok) text = r.body.contains("not unlocked") ? r.body : app.getString(R.string.icons_not_changed, v.containsKey("error") ? v.get("error") : r.body);
                else if (pkg.equals("none")) text = app.getString(R.string.icons_restored);
                else text = "0".equals(v.get("kept")) ? app.getString(R.string.icons_applied, v.get("icons"), name)
                            : app.getString(R.string.icons_applied_kept, v.get("icons"), name, v.get("kept"));
            } catch (Exception e) {
                text = app.getString(R.string.icons_not_changed, e.getMessage());
            }
            said = text;
            saidOk = ok;
            running = false;
            onScreen(() -> { if (shown != null) shown.refresh(); });
        }, "icons").start();
    }

    private void store() {
        try {
            a.startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse("market://search?q=icon%20pack&c=apps")));
        } catch (ActivityNotFoundException e) {
            say(a.getString(R.string.icons_store_unavailable), false, false);
        }
    }
}
