package org.dessert86.updater;

import android.app.Activity;
import android.graphics.drawable.Drawable;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.PopupMenu;
import android.widget.TextView;

import org.dessert86.updater.core.CfgOptions;
import org.dessert86.updater.core.SoundCurve;
import org.dessert86.updater.ui.Charts;
import org.dessert86.updater.ui.M3;
import org.dessert86.updater.ui.M3Theme;

import java.io.File;
import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.Collections;

/**
 * The dashboard's Sound card: the speaker presets (SPEAKER_PROFILE in dessert.cfg) with a graph of what the shown one does. There are no bands
 * to move. The pill in the corner opens the list of presets. The choice is saved through the root service (cfg-write) and applies at the next start.
 */
final class SoundCard {
    private static final String KEY = "SPEAKER_PROFILE";
    /** Preset ids (the SPEAKER_PROFILE values) with their names and descriptions, in the current language. */
    private final String[][] presets;

    private final Activity a;
    final LinearLayout card;
    private final Charts.Equalizer graph;
    private final Button pill, use, restart;
    private final TextView about, msg;
    private String saved, choice = "auto", product;
    private boolean busy = true;

    SoundCard(Activity a, String product) {
        this.a = a;
        this.product = product;
        presets = new String[][] {
                {"auto", a.getString(R.string.sound_preset_auto), ""},
                {"balanced", a.getString(R.string.sound_preset_balanced), a.getString(R.string.sound_preset_balanced_desc)},
                {"bass", a.getString(R.string.sound_preset_bass), a.getString(R.string.sound_preset_bass_desc)},
                {"vocal", a.getString(R.string.sound_preset_vocal), a.getString(R.string.sound_preset_vocal_desc)},
                {"movie", a.getString(R.string.sound_preset_movie), a.getString(R.string.sound_preset_movie_desc)},
                {"music", a.getString(R.string.sound_preset_music), a.getString(R.string.sound_preset_music_desc)},
                {"flat", a.getString(R.string.sound_preset_flat), a.getString(R.string.sound_preset_flat_desc)}};
        card = M3.card(a, M3Theme.CORAL, R.drawable.ic_sound, a.getString(R.string.sound_equalizer), a.getString(R.string.sound_built_in_speakers));
        pill = M3.chip(a, "", M3Theme.CORAL, v -> choose());
        M3.setChip(pill, true);
        pill.setSelected(false);
        pill.setSingleLine(true);
        Drawable arrow = M3.icon(a, R.drawable.ic_open_list, M3Theme.accent(a, M3Theme.CORAL), 18);
        arrow.setBounds(0, 0, M3.dp(a, 18), M3.dp(a, 18));
        pill.setCompoundDrawablesRelative(null, null, arrow, null);
        pill.setCompoundDrawablePadding(M3.dp(a, 6));
        pill.setPadding(M3.dp(a, 14), 0, M3.dp(a, 10), 0);
        ((LinearLayout) card.getChildAt(0)).addView(pill);
        graph = new Charts.Equalizer(a, SoundCurve.BANDS, M3Theme.accent(a, M3Theme.CORAL), M3Theme.accentContainer(a, M3Theme.CORAL));
        card.addView(graph);
        about = M3.bodySmall(a, "");
        about.setPadding(0, M3.dp(a, 12), 0, M3.dp(a, 4));
        card.addView(about);
        ViewGroup acts = M3.buttonRow(a);
        acts.setPadding(0, M3.dp(a, 8), 0, 0);
        use = M3.cardButton(a, M3Theme.CORAL, a.getString(R.string.sound_use_this_sound), true, v -> save());
        restart = M3.cardButton(a, M3Theme.CORAL, a.getString(R.string.boot_restart_now), true, v -> confirmRestart());
        restart.setVisibility(View.GONE);
        acts.addView(use);
        acts.addView(restart);
        card.addView(acts);
        msg = M3.bodySmall(a, "");
        msg.setPadding(0, M3.dp(a, 4), 0, 0);
        msg.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        card.addView(msg);
        show(false);
    }

    /** The preset in use, from the root service. */
    void load() {
        call("cfg-read", null);
    }

    private void choose() {
        PopupMenu m = new PopupMenu(a, pill, Gravity.END);
        for (int i = 0; i < presets.length; i++) m.getMenu().add(1, i, i, presets[i][1]).setChecked(presets[i][0].equals(choice));
        m.getMenu().setGroupCheckable(1, true, true);
        m.setOnMenuItemClickListener(it -> { pick(presets[it.getItemId()][0]); return true; });
        m.show();
    }

    private void pick(String id) {
        choice = id;
        msg.setText("");
        show(true);
    }

    private void show(boolean move) {
        String file = SoundCurve.file(choice, product), name = choice, text = a.getString(R.string.sound_set_by_hand, choice);
        for (String[] p : presets) if (p[0].equals(choice)) { name = p[1]; text = p[2]; }
        pill.setText(a.getString(R.string.sound_preset_pill, name));
        pill.setContentDescription(a.getString(R.string.sound_preset_content_description, name));
        if (choice.equals("auto")) text = file == null ? a.getString(R.string.sound_auto_no_tuning) : a.getString(R.string.sound_auto_balanced);
        about.setText(text);
        graph.set(SoundCurve.bands(file), move);
        graph.setContentDescription(file == null ? a.getString(R.string.sound_graph_flat) : a.getString(R.string.sound_graph_preset));
        boolean news = saved != null && !choice.equals(saved);
        use.setVisibility(news ? View.VISIBLE : View.GONE);
        M3.setButtonEnabled(use, !busy);
    }

    private void save() {
        msg.setTextColor(M3Theme.onSurfaceVariant(a));
        msg.setText(a.getString(R.string.boot_saving));
        call("cfg-write", CfgOptions.changesText(Collections.singletonMap(KEY, choice)));
    }

    /** cfg-read, or cfg-write with its changes: both answer with the options as they are now. */
    private void call(final String action, final String changes) {
        busy = true;
        show(false);
        new Thread(() -> {
            String error = null, now = null, dmi = null;
            try {
                if (changes != null) {
                    File part = new File(a.getFilesDir(), "cfg-changes.txt.part"), f = new File(a.getFilesDir(), "cfg-changes.txt");
                    try (FileOutputStream o = new FileOutputStream(part)) {
                        o.write(changes.getBytes(StandardCharsets.US_ASCII));
                        o.getFD().sync();
                    }
                    if (!part.renameTo(f)) throw new Exception(a.getString(R.string.boot_cannot_write_changes));
                }
                Root.Result r = Root.call(a, action, null, null);
                if (!r.ok) error = r.body.contains("unknown action") ? null : r.body;
                else {
                    CfgOptions.Parsed p = CfgOptions.parse(r.body);
                    dmi = p.dmi;
                    for (CfgOptions.Option o : p.options) if (o.key.equals(KEY)) now = CfgOptions.value(p, o);
                }
                if (now == null && error == null) error = a.getString(R.string.sound_need_update);
            } catch (Root.NoService e) {
                error = a.getString(R.string.sound_not_installed);
            } catch (Exception e) {
                error = a.getString(R.string.boot_failed, e.getMessage());
            }
            final String err = error, value = now, model = dmi;
            a.runOnUiThread(() -> {
                busy = false;
                if (err != null) {
                    msg.setTextColor(changes == null ? M3Theme.onSurfaceVariant(a) : M3Theme.error(a));
                    msg.setText(err);
                } else {
                    boolean untouched = saved == null && choice.equals("auto");
                    saved = value;
                    if (model != null && !model.isEmpty()) product = model;
                    if (changes != null || untouched) choice = value;
                    if (changes != null) {
                        msg.setTextColor(M3Theme.success(a));
                        M3.symbols(msg, a.getString(R.string.sound_saved));
                        restart.setVisibility(View.VISIBLE);
                    }
                }
                show(changes == null);
            });
        }, "sound").start();
    }

    private void confirmRestart() {
        M3.dialog(a, a.getString(R.string.boot_restart_dialog_title), a.getString(R.string.boot_restart_dialog_body), a.getString(R.string.boot_restart), () -> new Thread(() -> {
            try {
                Root.call(a, "reboot", null, null);
            } catch (Exception e) {
                a.runOnUiThread(() -> { msg.setTextColor(M3Theme.error(a)); msg.setText(a.getString(R.string.boot_restart_failed, e.getMessage())); });
            }
        }).start(), a.getString(R.string.boot_cancel));
    }
}
