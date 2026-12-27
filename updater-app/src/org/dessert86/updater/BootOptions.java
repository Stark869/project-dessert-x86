package org.dessert86.updater;

import android.app.Activity;
import android.text.Editable;
import android.text.InputType;
import android.text.TextWatcher;
import android.view.View;
import android.view.ViewGroup;
import android.widget.AdapterView;
import android.widget.ArrayAdapter;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.Spinner;
import android.widget.TextView;

import org.dessert86.updater.core.CfgOptions;
import org.dessert86.updater.ui.M3;
import org.dessert86.updater.ui.M3Theme;

import java.io.File;
import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * Settings > Experimental > Boot options, and Settings > System flags (the options of the group "System flags"): the dessert.cfg options
 * tagged with "#@" lines (usb/dessert.cfg, shipped as dessert.cfg.default), read and written through the root service (sysupdate.sh
 * cfg-read / cfg-write, which checks every value again). Design: docs/superpowers/specs/2026-12-02-dessert-cfg-editor-design.md.
 */
final class BootOptions {
    private final Activity a;
    /** This card shows the group CfgOptions.FLAGS (the System flags tab); else every other group. */
    private final boolean flags;
    private final LinearLayout card, body, restartCard;
    private final Button save, undo;
    private final TextView msg;
    private CfgOptions.Parsed parsed;
    /** The value each shown option had when the screen was drawn, and the user's changes that differ from it. */
    private final Map<String, String> loaded = new LinkedHashMap<>(), edits = new LinkedHashMap<>();
    /** Changed text values that their pattern refuses (they block Save). */
    private final Set<String> invalid = new HashSet<>();
    private boolean busy;

    static View card(Activity a) { return new BootOptions(a, false).card; }
    static View flagsCard(Activity a) { return new BootOptions(a, true).card; }

    private BootOptions(Activity a, boolean flags) {
        this.a = a;
        this.flags = flags;
        card = M3.card(a, 24);
        TextView title = M3.titleLarge(a, flags ? "System flags" : "Boot options");
        title.setPadding(0, 0, 0, M3.dp(a, 4));
        card.addView(title);
        TextView intro = M3.body(a, flags ? "Hidden Android switches. Changes apply the next time the laptop starts."
                : "Saved in dessert.cfg on this laptop. Changes apply the next time it starts.");
        intro.setPadding(0, 0, 0, M3.dp(a, 8));
        card.addView(intro);

        body = new LinearLayout(a);
        body.setOrientation(LinearLayout.VERTICAL);
        card.addView(body);

        ViewGroup row = M3.buttonRow(a);
        row.setPadding(0, M3.dp(a, 12), 0, 0);
        save = M3.filledButton(a, "Save", v -> save());
        undo = M3.outlinedButton(a, "Undo changes", v -> draw());
        row.addView(save);
        row.addView(undo);
        card.addView(row);
        msg = M3.bodySmall(a, "");
        msg.setPadding(0, M3.dp(a, 8), 0, 0);
        msg.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        card.addView(msg);

        restartCard = M3.card(a, 16);
        restartCard.setBackground(M3.roundRectBorder(M3Theme.warningContainer(a), M3Theme.warning(a), M3.dp(a, 1), M3.dp(a, 16)));
        TextView rt = M3.titleMedium(a, "Restart to apply");
        rt.setTextColor(M3Theme.onWarningContainer(a));
        restartCard.addView(rt);
        TextView rb = M3.bodySmall(a, "The new settings are used the next time the laptop starts.");
        rb.setTextColor(M3Theme.onWarningContainer(a));
        rb.setPadding(0, M3.dp(a, 4), 0, M3.dp(a, 4));
        restartCard.addView(rb);
        restartCard.addView(M3.tonalButton(a, "Restart now", v -> confirmRestart()));
        restartCard.setVisibility(View.GONE);
        LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        rlp.topMargin = M3.dp(a, 12);
        card.addView(restartCard, rlp);

        load();
    }

    // ---------------------------------------------------------------- loading and drawing
    private void load() {
        busy = true;
        refreshButtons();
        body.removeAllViews();
        android.widget.ProgressBar pb = M3.progressBar(a);
        pb.setIndeterminate(true);
        LinearLayout.LayoutParams plp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, M3.dp(a, 4));
        plp.setMargins(0, M3.dp(a, 8), 0, M3.dp(a, 8));
        body.addView(pb, plp);
        body.addView(M3.bodySmall(a, "Reading the options …"));
        new Thread(() -> {
            String error = null;
            CfgOptions.Parsed p = null;
            try {
                Root.Result r = Root.call(a, "cfg-read", null, null);
                if (r.ok) p = CfgOptions.parse(r.body);
                else error = r.body.contains("unknown action") ? needUpdate() : r.body;
            } catch (Root.NoService e) {
                error = notInstalled();
            } catch (Exception e) {
                error = "Could not read the options: " + e.getMessage();
            }
            final String err = error;
            final CfgOptions.Parsed res = p;
            a.runOnUiThread(() -> {
                busy = false;
                if (err != null) { showOnly(err); return; }
                if ("none".equals(res.source)) { showOnly(needUpdate()); return; }
                parsed = res;
                draw();
            });
        }).start();
    }

    private static String needUpdate() { return "Update Project Dessert x86 to change these options here."; }
    private static String notInstalled() { return "These options can be changed only on Project Dessert x86 installed on the laptop's disk."; }

    /** A message instead of the controls (live USB, an older system, an error). */
    private void showOnly(String text) {
        body.removeAllViews();
        body.addView(M3.body(a, text));
        parsed = null;
        loaded.clear();
        edits.clear();
        invalid.clear();
        refreshButtons();
    }

    /** (Re)draws the controls from the last answer; drops unsaved changes. */
    private void draw() {
        if (parsed == null) return;
        body.removeAllViews();
        loaded.clear();
        edits.clear();
        invalid.clear();
        Map<String, List<CfgOptions.Option>> groups = new LinkedHashMap<>();
        for (CfgOptions.Option o : parsed.options) {
            if (!CfgOptions.shown(o, parsed.dmi) || CfgOptions.isFlag(o) != flags) continue;
            String g = o.group.isEmpty() ? "Other" : o.group;
            if (!groups.containsKey(g)) groups.put(g, new ArrayList<>());
            groups.get(g).add(o);
        }
        if (!flags) addRestore();   // (it restores the flags too)
        if (groups.isEmpty()) body.addView(M3.body(a, flags ? needUpdate() : "There are no boot options for this laptop."));
        boolean first = true;
        for (Map.Entry<String, List<CfgOptions.Option>> g : groups.entrySet()) {
            if (!flags) {   // (one group there, named by the card's title)
                TextView eb = M3.eyebrow(a, g.getKey());
                eb.setAccessibilityHeading(true);
                eb.setPadding(0, M3.dp(a, first ? 8 : 24), 0, M3.dp(a, 4));
                body.addView(eb);
            }
            first = false;
            for (CfgOptions.Option o : g.getValue()) {
                loaded.put(o.key, CfgOptions.value(parsed, o));
                body.addView(control(o, CfgOptions.value(parsed, o)));
            }
        }
        refreshButtons();
    }

    /** The stick's menu 1 replaced dessert.cfg and kept the old one (dessert.cfg.before-update): offer its values back (cfg-restore). */
    private void addRestore() {
        Map<String, String> rs = CfgOptions.restorable(parsed);
        if (rs.isEmpty()) return;
        LinearLayout c = M3.card(a, 16);
        c.setBackground(M3.roundRectBorder(M3Theme.warningContainer(a), M3Theme.warning(a), M3.dp(a, 1), M3.dp(a, 16)));
        TextView t = M3.titleMedium(a, "Restore your boot options?");
        t.setTextColor(M3Theme.onWarningContainer(a));
        c.addView(t);
        StringBuilder sb = new StringBuilder("The last Update from the USB stick replaced them. Your previous values:");
        for (Map.Entry<String, String> e : rs.entrySet()) {
            CfgOptions.Option o = option(e.getKey());
            sb.append("\n• ").append(o.label).append(": ").append(CfgOptions.display(o, e.getValue()))
              .append("  (now ").append(CfgOptions.display(o, CfgOptions.value(parsed, o))).append(")");
        }
        List<String> bad = new ArrayList<>();
        for (String k : parsed.savedBad) { CfgOptions.Option o = option(k); bad.add(o != null ? o.label : k); }
        if (!bad.isEmpty()) sb.append("\nNot restored (no longer a valid value): ").append(String.join(", ", bad)).append(".");
        TextView b = M3.bodySmall(a, sb.toString());
        b.setTextColor(M3Theme.onWarningContainer(a));
        b.setPadding(0, M3.dp(a, 4), 0, M3.dp(a, 4));
        c.addView(b);
        ViewGroup row = M3.buttonRow(a);
        Button restore = M3.filledButton(a, "Restore", v -> run("cfg-restore", null, "✓ Restored."));
        restore.setEnabled(!busy);
        row.addView(restore);
        Button keep = M3.outlinedButton(a, "Keep current", v -> run("cfg-restore-dismiss", null, "Kept the current boot options."));
        keep.setEnabled(!busy);
        row.addView(keep);
        c.addView(row);
        LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        clp.bottomMargin = M3.dp(a, 12);
        body.addView(c, clp);
    }

    private CfgOptions.Option option(String key) {
        for (CfgOptions.Option o : parsed.options) if (o.key.equals(key)) return o;
        return null;
    }

    private View control(CfgOptions.Option o, String value) {
        boolean plainSwitch = o.type.equals("switch") && (value.equals(o.on) || value.equals(o.off));
        if (plainSwitch) {
            return M3.switchTile(a, o.label, value.equals(o.on), o.help,
                    (sw, on) -> changed(o.key, on ? o.on : o.off, null), null, null);
        }
        LinearLayout l = new LinearLayout(a);
        l.setOrientation(LinearLayout.VERTICAL);
        l.setPadding(0, M3.dp(a, 8), 0, M3.dp(a, 8));
        TextView label = M3.bodyLarge(a, o.label);
        l.addView(label);
        addHelp(l, o, 0);
        if (o.type.equals("text")) {
            final EditText e = new EditText(a);
            e.setSingleLine(true);
            e.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
            e.setText(value);
            e.setHint(o.hint);
            M3.styleEditText(a, e);
            e.setId(View.generateViewId());
            label.setLabelFor(e.getId());
            final TextView err = M3.bodySmall(a, "");
            err.setTextColor(M3Theme.error(a));
            err.setVisibility(View.GONE);
            e.addTextChangedListener(new TextWatcher() {
                @Override public void beforeTextChanged(CharSequence s, int st, int c, int af) {}
                @Override public void onTextChanged(CharSequence s, int st, int b, int c) {}
                @Override public void afterTextChanged(Editable s) { changed(o.key, s.toString(), err); }
            });
            l.addView(e);
            l.addView(err);
            return l;
        }
        // a choice, or a switch whose value in dessert.cfg is neither on nor off (set by hand)
        final List<String[]> entries = new ArrayList<>();
        if (o.type.equals("switch")) {
            entries.add(new String[] {o.on, "On"});
            entries.add(new String[] {o.off, "Off"});
        } else {
            entries.addAll(o.values);
        }
        int sel = -1;
        for (int i = 0; i < entries.size(); i++) if (entries.get(i)[0].equals(value)) sel = i;
        if (sel < 0) {
            entries.add(new String[] {value, "Custom: " + (value.isEmpty() ? "(empty)" : value)});
            sel = entries.size() - 1;
        }
        List<String> labels = new ArrayList<>();
        for (String[] x : entries) labels.add(x[1]);
        Spinner sp = new Spinner(a);
        ArrayAdapter<String> ad = new ArrayAdapter<String>(a, android.R.layout.simple_spinner_item, labels) {
            @Override public View getView(int pos, View cv, ViewGroup parent) {
                View v = super.getView(pos, cv, parent);
                if (v instanceof TextView) ((TextView) v).setTextColor(M3Theme.onSurface(a));
                return v;
            }
        };
        ad.setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item);
        sp.setAdapter(ad);
        sp.setSelection(sel);
        sp.setOnItemSelectedListener(new AdapterView.OnItemSelectedListener() {
            @Override public void onItemSelected(AdapterView<?> parent, View v, int pos, long id) { changed(o.key, entries.get(pos)[0], null); }
            @Override public void onNothingSelected(AdapterView<?> parent) {}
        });
        sp.setContentDescription(o.label);
        l.addView(sp);
        return l;
    }

    private void addHelp(LinearLayout l, CfgOptions.Option o, int indent) {
        if (o.help.isEmpty()) return;
        TextView h = M3.bodySmall(a, o.help);
        h.setPadding(indent, 0, 0, M3.dp(a, 4));
        l.addView(h);
    }

    /** A control changed: remember it when it differs from the loaded value; err (text only) shows why a value is refused. */
    private void changed(String key, String value, TextView err) {
        if (value.equals(loaded.get(key))) edits.remove(key);
        else edits.put(key, value);
        invalid.remove(key);
        if (err != null) {
            String why = null;
            if (edits.containsKey(key)) for (CfgOptions.Option o : parsed.options) if (o.key.equals(key)) why = CfgOptions.check(o, value);
            if (why != null) invalid.add(key);
            err.setText(why == null ? "" : "This value " + why + ".");
            err.setVisibility(why == null ? View.GONE : View.VISIBLE);
        }
        if (edits.containsKey(key)) msg.setText("");   // (a spinner reports its first selection after drawing: keep "Saved" then)
        refreshButtons();
    }

    private void refreshButtons() {
        M3.setButtonEnabled(save, !busy && parsed != null && !edits.isEmpty() && invalid.isEmpty());
        M3.setButtonEnabled(undo, !busy && !edits.isEmpty());
    }

    // ---------------------------------------------------------------- saving and restarting
    private void save() {
        if (edits.isEmpty() || !invalid.isEmpty()) return;
        run("cfg-write", CfgOptions.changesText(new LinkedHashMap<>(edits)), "✓ Saved.");
    }

    /**
     * A root request that changes dessert.cfg (or, cfg-restore-dismiss, only sets the saved copy aside) and answers like cfg-read.
     * text: the cfg-write changes file, else null.
     */
    private void run(final String action, final String text, final String okMsg) {
        if (busy) return;
        busy = true;
        refreshButtons();
        msg.setTextColor(M3Theme.onSurfaceVariant(a));
        msg.setText(text != null ? "Saving …" : "Working …");
        if (text == null) draw();   // (redraws the restore card with its buttons disabled; also drops unsaved changes)
        new Thread(() -> {
            String error = null;
            CfgOptions.Parsed p = null;
            try {
                if (text != null) {
                    File dir = a.getFilesDir(), part = new File(dir, "cfg-changes.txt.part"), f = new File(dir, "cfg-changes.txt");
                    try (FileOutputStream o = new FileOutputStream(part)) {
                        o.write(text.getBytes(StandardCharsets.US_ASCII));
                        o.getFD().sync();
                    }
                    if (!part.renameTo(f)) throw new Exception("cannot write the changes file");
                }
                Root.Result r = Root.call(a, action, null, null);
                if (r.ok) p = CfgOptions.parse(r.body);
                else error = r.body.contains("unknown action") ? needUpdate() : r.body;
            } catch (Root.NoService e) {
                error = notInstalled();
            } catch (Exception e) {
                error = "Failed: " + e.getMessage();
            }
            final String err = error;
            final CfgOptions.Parsed res = p;
            a.runOnUiThread(() -> {
                busy = false;
                if (err != null) {
                    msg.setTextColor(M3Theme.error(a));
                    msg.setText(err);
                    if (text == null) draw(); else refreshButtons();
                    return;
                }
                parsed = res;
                draw();
                msg.setTextColor(M3Theme.success(a));
                M3.symbols(msg, okMsg);
                if (!action.equals("cfg-restore-dismiss")) restartCard.setVisibility(View.VISIBLE);
            });
        }).start();
    }

    private void confirmRestart() {
        M3.dialog(a, "Restart the laptop now?", "Save your work in other apps first.", "Restart", () -> new Thread(() -> {
            try {
                Root.call(a, "reboot", null, null);
            } catch (Exception e) {
                a.runOnUiThread(() -> { msg.setTextColor(M3Theme.error(a)); msg.setText("Restart failed: " + e.getMessage()); });
            }
        }).start(), "Cancel");
    }
}
