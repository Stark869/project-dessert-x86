package org.dessert86.updater;

import android.app.Activity;
import android.os.Bundle;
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
 * The cards on the Settings page and on the Developer settings page (CfgOptions.isDevelopment), one for each group: the dessert.cfg options
 * tagged with "#@" lines (usb/dessert.cfg, shipped as dessert.cfg.default), read and written through the root service (sysupdate.sh
 * cfg-read / cfg-write, which checks every value again). Design: docs/superpowers/specs/2026-12-02-dessert-cfg-editor-design.md.
 */
final class BootOptions {
    private final Activity a;
    /** This card shows the options for development; else all the others. */
    private final boolean dev;
    /** Where the cards go, and after how many of the page's own. */
    private final ViewGroup page;
    private final int at;
    private final ApplyBar bar;
    private final List<View> cards = new ArrayList<>();
    private CfgOptions.Parsed parsed;
    /** The value each shown option had when the screen was drawn, and the user's changes that differ from it. */
    private final Map<String, String> loaded = new LinkedHashMap<>(), edits = new LinkedHashMap<>();
    /** Changed text values that their pattern refuses (they block Save). */
    private final Set<String> invalid = new HashSet<>();
    private boolean busy;
    /** Changes from before the window was made again (another size, another theme), until they are drawn. */
    private final Map<String, String> kept = new LinkedHashMap<>();

    BootOptions(Activity a, boolean dev, ViewGroup page, int at, ApplyBar bar, Bundle saved) {
        this.a = a;
        this.dev = dev;
        this.page = page;
        this.at = at;
        this.bar = bar;
        if (saved != null) for (String k : saved.keySet()) kept.put(k, saved.getString(k));
        bar.actions(this::draw, this::save);
        load();
    }

    /** The changes that are not saved, for the next window. */
    Bundle changes() {
        Bundle b = new Bundle();
        for (Map.Entry<String, String> e : (parsed == null ? kept : edits).entrySet()) b.putString(e.getKey(), e.getValue());
        return b;
    }

    private void clear() {
        for (View v : cards) page.removeView(v);
        cards.clear();
    }

    private void add(View card) {
        page.addView(card, at + cards.size());
        cards.add(card);
    }

    private LinearLayout card(String label, String title) {
        LinearLayout c = M3.card(a, 24);
        c.addView(M3.eyebrow(a, label));
        TextView t = M3.titleLarge(a, title);
        t.setAccessibilityHeading(true);
        t.setPadding(0, M3.dp(a, 4), 0, M3.dp(a, 8));
        c.addView(t);
        add(c);
        return c;
    }

    private String label() { return a.getString(dev ? R.string.boot_development_options : R.string.boot_laptop_options); }

    // ---------------------------------------------------------------- loading and drawing
    /** Reads the options again, unless there are changes that are not saved yet. */
    void reload() {
        if (!busy && edits.isEmpty()) load();
    }

    private void load() {
        busy = true;
        refreshButtons();
        if (parsed == null) {
            clear();
            LinearLayout body = card(label(), a.getString(R.string.boot_on_this_laptop));
            android.widget.ProgressBar pb = M3.progressBar(a);
            pb.setIndeterminate(true);
            LinearLayout.LayoutParams plp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, M3.dp(a, 4));
            plp.setMargins(0, M3.dp(a, 8), 0, M3.dp(a, 8));
            body.addView(pb, plp);
            body.addView(M3.bodySmall(a, a.getString(R.string.boot_reading_options)));
        }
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
                error = a.getString(R.string.boot_could_not_read_options, e.getMessage());
            }
            final String err = error;
            final CfgOptions.Parsed res = p;
            a.runOnUiThread(() -> {
                busy = false;
                if (err != null) { showOnly(err); return; }
                if ("none".equals(res.source)) { showOnly(needUpdate()); return; }
                if (!edits.isEmpty()) { refreshButtons(); return; }   // changed while it was read again
                parsed = res;
                draw();
            });
        }).start();
    }

    private String needUpdate() { return a.getString(R.string.boot_need_update); }
    private String notInstalled() { return a.getString(R.string.boot_not_installed); }

    /** A message instead of the controls (live USB, an older system, an error). */
    private void showOnly(String text) {
        clear();
        card(label(), a.getString(R.string.boot_on_this_laptop)).addView(M3.body(a, text));
        parsed = null;
        loaded.clear();
        edits.clear();
        invalid.clear();
        refreshButtons();
    }

    /** (Re)draws the controls from the last answer; drops unsaved changes. */
    private void draw() {
        if (parsed == null) return;
        clear();
        loaded.clear();
        edits.clear();
        invalid.clear();
        Map<String, List<CfgOptions.Option>> groups = new LinkedHashMap<>();
        for (CfgOptions.Option o : parsed.options) {
            if (!CfgOptions.shown(o, parsed.dmi) || CfgOptions.isDevelopment(o) != dev) continue;
            String g = o.group.isEmpty() ? a.getString(R.string.boot_other_group) : o.group;
            if (!groups.containsKey(g)) groups.put(g, new ArrayList<>());
            groups.get(g).add(o);
        }
        if (!dev) addRestore();   // (it restores all of them)
        if (groups.isEmpty()) card(label(), a.getString(R.string.boot_on_this_laptop)).addView(M3.body(a, a.getString(R.string.boot_no_options)));
        for (Map.Entry<String, List<CfgOptions.Option>> g : groups.entrySet()) {
            LinearLayout body = card(label(), g.getKey());
            for (CfgOptions.Option o : g.getValue()) {
                String value = CfgOptions.value(parsed, o), change = kept.get(o.key);
                loaded.put(o.key, value);
                if (change != null && !change.equals(value) && CfgOptions.check(o, change) == null) edits.put(o.key, value = change);
                body.addView(control(o, value));
            }
        }
        kept.clear();
        refreshButtons();
    }

    /** The stick's menu 1 replaced dessert.cfg and kept the old one (dessert.cfg.before-update): offer its values back (cfg-restore). */
    private void addRestore() {
        Map<String, String> rs = CfgOptions.restorable(parsed);
        if (rs.isEmpty()) return;
        LinearLayout c = M3.card(a, 16);
        c.setBackground(M3.roundRectBorder(M3Theme.warningContainer(a), M3Theme.warning(a), M3.dp(a, 1), M3.dp(a, 16)));
        TextView t = M3.titleMedium(a, a.getString(R.string.boot_restore_title));
        t.setTextColor(M3Theme.onWarningContainer(a));
        c.addView(t);
        StringBuilder sb = new StringBuilder(a.getString(R.string.boot_restore_intro));
        for (Map.Entry<String, String> e : rs.entrySet()) {
            CfgOptions.Option o = option(e.getKey());
            sb.append(a.getString(R.string.boot_restore_entry, o.label, display(o, e.getValue()), display(o, CfgOptions.value(parsed, o))));
        }
        List<String> bad = new ArrayList<>();
        for (String k : parsed.savedBad) { CfgOptions.Option o = option(k); bad.add(o != null ? o.label : k); }
        if (!bad.isEmpty()) sb.append(a.getString(R.string.boot_not_restored, String.join(", ", bad)));
        TextView b = M3.bodySmall(a, sb.toString());
        b.setTextColor(M3Theme.onWarningContainer(a));
        b.setPadding(0, M3.dp(a, 4), 0, M3.dp(a, 4));
        c.addView(b);
        ViewGroup row = M3.buttonRow(a);
        Button restore = M3.filledButton(a, a.getString(R.string.boot_restore), v -> run("cfg-restore", null, true));
        restore.setEnabled(!busy);
        row.addView(restore);
        Button keep = M3.outlinedButton(a, a.getString(R.string.boot_keep_current), v -> run("cfg-restore-dismiss", null, false));
        keep.setEnabled(!busy);
        row.addView(keep);
        c.addView(row);
        add(c);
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
            entries.add(new String[] {o.on, a.getString(R.string.boot_on)});
            entries.add(new String[] {o.off, a.getString(R.string.boot_off)});
        } else {
            entries.addAll(o.values);
        }
        int sel = -1;
        for (int i = 0; i < entries.size(); i++) if (entries.get(i)[0].equals(value)) sel = i;
        if (sel < 0) {
            entries.add(new String[] {value, a.getString(R.string.boot_custom_value, value.isEmpty() ? a.getString(R.string.boot_empty_value) : value)});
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
            err.setText(why == null ? "" : a.getString(R.string.boot_invalid_value, checkText(why)));
            err.setVisibility(why == null ? View.GONE : View.VISIBLE);
        }
        refreshButtons();
    }

    private void refreshButtons() {
        bar.set(parsed == null ? 0 : edits.size(), !invalid.isEmpty(), busy);
    }

    // ---------------------------------------------------------------- saving and restarting
    private void save() {
        if (edits.isEmpty() || !invalid.isEmpty()) return;
        run("cfg-write", CfgOptions.changesText(new LinkedHashMap<>(edits)), true);
    }

    /**
     * A root request that changes dessert.cfg (or, cfg-restore-dismiss, only sets the saved copy aside) and answers like cfg-read.
     * text: the cfg-write changes file, else null. restart: what it changed is used from the next start on.
     */
    private void run(final String action, final String text, final boolean restart) {
        if (busy) return;
        busy = true;
        refreshButtons();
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
                    if (!part.renameTo(f)) throw new Exception(a.getString(R.string.boot_cannot_write_changes));
                }
                Root.Result r = Root.call(a, action, null, null);
                if (r.ok) p = CfgOptions.parse(r.body);
                else error = r.body.contains("unknown action") ? needUpdate() : r.body;
            } catch (Root.NoService e) {
                error = notInstalled();
            } catch (Exception e) {
                error = a.getString(R.string.boot_failed, e.getMessage());
            }
            final String err = error;
            final CfgOptions.Parsed res = p;
            a.runOnUiThread(() -> {
                busy = false;
                if (err != null) {
                    if (text == null) draw(); else refreshButtons();
                    bar.failed(err);
                    return;
                }
                parsed = res;
                draw();
                if (restart) bar.saved();
            });
        }).start();
    }

    /** CfgOptions.display, with its own words (On/Off/(empty)) in the app's language; choice labels come from dessert.cfg. */
    private String display(CfgOptions.Option o, String v) {
        String d = CfgOptions.display(o, v);
        if (d.equals("On")) return a.getString(R.string.boot_on);
        if (d.equals("Off")) return a.getString(R.string.boot_off);
        if (d.equals("(empty)")) return a.getString(R.string.boot_empty_value);
        return d;
    }

    /** CfgOptions.check's reason (core, English) in the app's language, as the predicate of boot_invalid_value. */
    private String checkText(String why) {
        switch (why) {
            case "has characters that are not allowed": return a.getString(R.string.boot_check_characters);
            case "is longer than 100 characters": return a.getString(R.string.boot_check_too_long_100);
            case "is not one of its choices": return a.getString(R.string.boot_check_not_a_choice);
            case "is too long": return a.getString(R.string.boot_check_too_long);
            case "is not in the expected form": return a.getString(R.string.boot_check_form);
            case "has an unknown type": return a.getString(R.string.boot_check_unknown_type);
            default: return why;
        }
    }
}
