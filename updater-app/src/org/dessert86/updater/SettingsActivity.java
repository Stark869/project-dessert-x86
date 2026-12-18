package org.dessert86.updater;

import android.app.Activity;
import android.os.Bundle;
import android.text.InputType;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.Switch;
import android.widget.TextView;

import org.dessert86.updater.ui.M3;
import org.dessert86.updater.ui.M3Theme;

/**
 * Settings (Material 3): a top app bar with Back, General, System flags and Experimental tabs, and cards of switch list items.
 */
public class SettingsActivity extends Activity {
    private LinearLayout contentCol;
    private static final int GENERAL = 0, FLAGS = 1, EXPERIMENTAL = 2;
    private int tab;

    @Override
    protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        M3Theme.applyWindowTheme(this);

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setPadding(0, 0, 0, M3.dp(this, 24));

        // ---------------------------------------------------------------- Top app bar with Back
        View appBar = M3.topAppBar(this, "Settings", R.drawable.ic_arrow_back, "Back", v -> finish());

        // ---------------------------------------------------------------- Primary tabs
        int first = saved != null ? saved.getInt("tab", GENERAL) : GENERAL;
        LinearLayout tabs = M3.tabs(this, new String[] {"General", "System flags", "Experimental"}, first, this::show);
        root.addView(tabs);
        addMarginBottom(tabs, 16);

        // ---------------------------------------------------------------- Content Container
        contentCol = new LinearLayout(this);
        contentCol.setOrientation(LinearLayout.VERTICAL);
        root.addView(contentCol);

        // ---------------------------------------------------------------- Credit, under every tab
        TextView credit = M3.bodySmall(this, "Created by Stark619");
        credit.setGravity(android.view.Gravity.CENTER_HORIZONTAL);
        credit.setPadding(0, M3.dp(this, 24), 0, 0);
        root.addView(credit, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));

        setContentView(M3.screen(this, appBar, root, 720));
        show(first);
    }

    private void addMarginBottom(View v, int dp) {
        LinearLayout.LayoutParams lp = (LinearLayout.LayoutParams) v.getLayoutParams();
        if (lp == null) lp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.bottomMargin = M3.dp(this, dp);
        v.setLayoutParams(lp);
    }

    @Override
    protected void onSaveInstanceState(Bundle out) {
        super.onSaveInstanceState(out);
        out.putInt("tab", tab);
    }

    private void show(int index) {
        tab = index;
        contentCol.removeAllViews();
        if (index == EXPERIMENTAL) experimental();
        else if (index == FLAGS) contentCol.addView(BootOptions.flagsCard(this));
        else general();
    }

    private LinearLayout card(String label, String title) {
        LinearLayout card = M3.card(this, 24);
        card.addView(M3.eyebrow(this, label));
        TextView t = M3.titleLarge(this, title);
        t.setPadding(0, M3.dp(this, 4), 0, M3.dp(this, 8));
        card.addView(t);
        return card;
    }

    // ---------------------------------------------------------------- General Settings Tab
    private void general() {
        // Card 1: Automated Checks
        LinearLayout schedCard = card("Automatic checks", "Background updates");
        schedCard.addView(checkTile("Check for updates at boot", Prefs.CHECK_BOOT, true,
                "Checks the signed feed automatically when the laptop finishes starting."));
        schedCard.addView(checkTile("Check once a day", Prefs.CHECK_DAILY, true,
                "Schedules a low-power background check every 24 hours."));
        schedCard.addView(M3.divider(this));
        schedCard.addView(checkTile("Tell me when Google releases a new build", Prefs.GOOGLE_WATCH, true,
                "With the checks above, asks Google whether it released a newer Googlebook OS build than this laptop runs: Google's "
                        + "recovery image list (dl.google.com) and Google's update server, which tells this build about a new version "
                        + "first (usually a ~120 MB delta). The update server receives this build's name and date only (no serial "
                        + "number, address or account). One notification per new build; nothing is downloaded or installed."));
        contentCol.addView(schedCard);
        addMarginBottom(schedCard, 16);

        // Card: automatic error reports (AutoReport)
        LinearLayout errCard = card("Error reports", "Automatic error reports");
        final TextView sent = M3.bodySmall(this, AutoReport.historyText(this));
        sent.setTextIsSelectable(true);
        errCard.addView(M3.switchTile(this, "Send error reports", Boolean.TRUE.equals(Prefs.autoReports(this)),
                "Encrypted reports when Project Dessert x86 crashes", (sw, on) -> {
                    if (!on) { AutoReport.disable(this); return; }
                    new Thread(() -> {
                        try {
                            AutoReport.enable(this);
                        } catch (Exception e) {
                            runOnUiThread(() -> { sw.setChecked(false); sent.setText("Could not turn it on: " + e.getMessage()); });
                        }
                    }).start();
                }, null, null));
        errCard.addView(M3.divider(this));
        TextView sentTitle = M3.titleSmall(this, "Sent reports");
        sentTitle.setPadding(0, M3.dp(this, 8), 0, M3.dp(this, 4));
        errCard.addView(sentTitle);
        errCard.addView(sent);
        contentCol.addView(errCard);
        addMarginBottom(errCard, 16);

        // Card 2: Storage Maintenance
        LinearLayout storageCard = card("Storage", "Disk maintenance");
        storageCard.addView(checkTile("Prune old boot logs when space is tight", Prefs.PRUNE_LOGS, false,
                "Deletes older boot logs from DESSERTSYS if needed before staging an update. The newest 3 boots' logs are always kept."));
        contentCol.addView(storageCard);
        addMarginBottom(storageCard, 16);

        // Card: Google builds (the Android system image, super.img), from Google's own download
        LinearLayout featCard = card("Google builds", "Google system image");
        featCard.addView(checkTile("Download new Google builds from Google", Prefs.EXP_GOOGLE, Prefs.GOOGLE_DIRECT_DEFAULT,
                "Some updates bring a new Google build (the Android system image, super.img). It is Google's, so it is not on GitHub: "
                        + "the app reads Google's official recovery image from dl.google.com, takes only the partitions it needs, and "
                        + "rebuilds super.img on this laptop. The update's own patches for that build come signed with the update.\n\n"
                        + "Before it starts, the app shows how much it will download and asks you.\n"
                        + "• Network: several GB (Google's file is about 7.7 GB; it is read up to the last partition needed). Use Wi-Fi "
                        + "without a data limit.\n"
                        + "• Storage: about 4 GB free on this laptop's data partition while it works, and about 3.8 GB on DESSERTSYS.\n"
                        + "• Time: often an hour or more. Keep the laptop plugged in and awake; if the app is closed, Google's part starts over.\n"
                        + "• Safety: every partition and the result must match the hashes in the signed update before anything is installed.\n\n"
                        + "Turned off, an update that needs a new Google build is installed with the USB stick (menu 1)."));
        contentCol.addView(featCard);
        addMarginBottom(featCard, 16);

        // Card: Appearance (Project Dessert's colors, or the system's wallpaper colors)
        LinearLayout lookCard = card("Appearance", "Colors");
        lookCard.addView(checkTile("Use the system colors", M3Theme.SYSTEM_COLORS, false,
                "Follows your wallpaper's colors, like Google's own apps (Android 12 and later). Off: Project Dessert's own colors."));
        contentCol.addView(lookCard);
        addMarginBottom(lookCard, 16);

        // Card: where the app appears (launcher icon / Google's Settings entry)
        LinearLayout appCard = card("App access", "Where Dessert Toolbox appears");
        final boolean entry = Launcher.settingsEntry(this);
        final boolean[] quiet = {false};   // true while the switch is set to the real state (not a user's tap)
        final Switch[] hideSw = new Switch[1];
        final TextView[] hideMsg = new TextView[1];
        final LinearLayout hideTile = M3.switchTile(this, "Hide from the app list", Launcher.hidden(this), entry
                ? "Settings > System > Software update > Project Dessert x86 updates opens this app, so its icon can be hidden."
                : "Not available: Settings has no \"Project Dessert x86 updates\" entry on this system (it comes with Project Dessert x86's boot hook; "
                        + "SETTINGS_UPDATER=0 in dessert.cfg turns it off). The icon stays so the app remains reachable.",
                (sw, on) -> {
                    if (quiet[0]) return;
                    View tile = (View) sw.getParent();
                    M3.setTileEnabled(tile, false);
                    new Thread(() -> {
                        String m = Launcher.setHidden(this, on);
                        runOnUiThread(() -> {
                            hideMsg[0].setText(m);
                            quiet[0] = true;
                            hideSw[0].setChecked(Launcher.hidden(this));
                            quiet[0] = false;
                            M3.setTileEnabled(tile, Launcher.settingsEntry(this) || Launcher.hidden(this));
                        });
                    }).start();
                }, hideSw, hideMsg);
        M3.setTileEnabled(hideTile, entry || Launcher.hidden(this));
        appCard.addView(hideTile);
        contentCol.addView(appCard);
        addMarginBottom(appCard, 16);

        // Card 3: Update Source Feed
        LinearLayout sourceCard = card("Update source", "Release repository");
        TextView srcDesc = M3.body(this, "The GitHub repository whose releases hold Project Dessert x86's updates (OWNER/NAME). Whatever the source, this laptop "
                + "installs only updates signed with the key in its dessert/sysupdate.pub.");
        srcDesc.setPadding(0, 0, 0, M3.dp(this, 16));
        sourceCard.addView(srcDesc);

        final EditText src = new EditText(this);
        src.setSingleLine(true);
        src.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
        src.setText(Prefs.source(this));
        src.setHint("OWNER/NAME");
        sourceCard.addView(M3.textField(this, "Repository", src));

        final TextView srcMsg = M3.bodySmall(this, "");
        srcMsg.setPadding(0, M3.dp(this, 8), 0, 0);
        srcMsg.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);

        ViewGroup btnRow = M3.buttonRow(this);
        btnRow.setPadding(0, M3.dp(this, 12), 0, 0);

        Button saveBtn = M3.filledButton(this, "Save source", v -> {
            String s = src.getText().toString().trim();
            if (!Prefs.validSource(s)) {
                srcMsg.setText("Enter as OWNER/NAME, for example the project's own repository.");
                srcMsg.setTextColor(M3Theme.error(this));
                return;
            }
            Prefs.get(this).edit().putString(Prefs.SOURCE, s.equals(BuildInfo.DEFAULT_REPO) ? "" : s).apply();
            M3.symbols(srcMsg, "✓ Saved.");
            srcMsg.setTextColor(M3Theme.success(this));
        });

        Button defBtn = M3.outlinedButton(this, "Restore default", v -> {
            Prefs.get(this).edit().remove(Prefs.SOURCE).apply();
            src.setText(Prefs.source(this));
            srcMsg.setText(BuildInfo.DEFAULT_REPO.isEmpty() ? "This app was built without a default source." : "Restored to default source.");
            srcMsg.setTextColor(M3Theme.onSurfaceVariant(this));
        });

        btnRow.addView(saveBtn);
        btnRow.addView(defBtn);
        sourceCard.addView(btnRow);
        sourceCard.addView(srcMsg);

        contentCol.addView(sourceCard);
    }

    // ---------------------------------------------------------------- Experimental Tab
    private void experimental() {
        // Warning Banner Card
        LinearLayout warnCard = M3.card(this, 24);
        warnCard.setBackground(M3.roundRectBorder(M3Theme.warningContainer(this), M3Theme.warning(this), M3.dp(this, 1), M3.dp(this, 20)));

        TextView warnEyebrow = M3.eyebrow(this, "Experimental features");
        warnEyebrow.setTextColor(M3Theme.onWarningContainer(this));
        warnCard.addView(warnEyebrow);

        TextView warnTitle = M3.titleLarge(this, "Proceed with caution");
        warnTitle.setTextColor(M3Theme.onWarningContainer(this));
        warnTitle.setPadding(0, M3.dp(this, 4), 0, M3.dp(this, 8));
        warnCard.addView(warnTitle);

        TextView warn = M3.body(this, "These features are new and less tested. They can consume substantial network data and disk space. "
                + "Leave them disabled unless you specifically require them.");
        warn.setTextColor(M3Theme.onWarningContainer(this));
        warnCard.addView(warn);
        contentCol.addView(warnCard);
        addMarginBottom(warnCard, 16);

        contentCol.addView(BootOptions.card(this));
    }

    // ---------------------------------------------------------------- UI Helpers
    private View checkTile(String label, final String key, boolean def, String help) {
        return M3.switchTile(this, label, Prefs.get(this).getBoolean(key, def), help, (sw, on) -> {
            Prefs.get(this).edit().putBoolean(key, on).apply();
            if (key.equals(Prefs.CHECK_BOOT) || key.equals(Prefs.CHECK_DAILY)) CheckJob.schedule(this, false);
            if (key.equals(M3Theme.SYSTEM_COLORS)) recreate();     // redraw this screen in the new colors
        }, null, null);
    }
}
