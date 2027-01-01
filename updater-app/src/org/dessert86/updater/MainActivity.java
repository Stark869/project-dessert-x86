package org.dessert86.updater;

import android.Manifest;
import android.app.Activity;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.graphics.Typeface;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.provider.DocumentsContract;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.TextView;

import org.dessert86.updater.core.Feed;
import org.dessert86.updater.core.Util;
import org.dessert86.updater.ui.M3;
import org.dessert86.updater.ui.M3Theme;
import org.dessert86.updater.ui.FloatingBar;
import org.dessert86.updater.ui.Pager;
import org.dessert86.updater.ui.StartScreen;

import java.io.BufferedReader;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.util.List;

/**
 * Dessert Toolbox (Material 3 Edition).
 * Not a trust anchor: it never installs anything itself. It finds updates (the signed feed on the project's GitHub
 * releases), downloads them, and asks the root service (sysupdate.sh request) to copy them into DESSERTSYS's update.inbox.
 * The next boot's stage0 checks the signature and every file again before anything changes, and rolls back an update
 * that does not start. It also shows whether the installed system matches the published sources (the modification check).
 */
public class MainActivity extends Activity {
    private static final int PICK_FOLDER = 1;

    private final Handler ui = new Handler(Looper.getMainLooper());
    private TextView updateStatusTitle, updateStatusSubtitle, updateBadge, notesView, progressView;
    private TextView laptopView, integrityView, integrityBadge, folderView, folderSummaryView;
    private TextView googleTitle, googleDetail, googleStatus, googleWatch, reportStatus, actionDesc;
    private android.widget.EditText reportText;
    private Button reportSendButton, reportSaveButton, reportCopyButton, reportIssueButton, reportShareButton;
    private int reportShown = -1;   // the ReportJob.version the card shows
    private android.app.AlertDialog reportDialog;   // "Report sent"
    private Button googleCheckButton, googleInstallButton;
    private long finishingSince;
    private int columnsShown;
    private Button checkButton, installButton, stopButton, rebootButton;
    private Button auditButton, deepButton, pickButton, stageFolderButton, cancelButton;
    private ProgressBar bar, reportBar;
    private LinearLayout notesContainer, folderContainer, actionCard;

    private String relPath;
    private volatile boolean busy;
    private static volatile Updater.Info info;
    private static volatile Updater.Audit audit;
    private static volatile Updater.Decision decision;
    /** Lab: a newer Google build that can be installed straight from Google (Updater.directOffer), or null. */
    private static volatile Updater.Direct direct;
    private TextView googleDirectView;
    private Button googleDirectButton;
    private boolean visible, resumed;
    private boolean wasRunning;

    // The home's pages
    private static final int DASHBOARD = 0, UPDATES = 1, SETTINGS = 2;
    private static final String PAGE = "page", CHANGES = "changes";
    private Dashboard dash;
    private Pager pager;
    private SettingsPage settings;
    private FloatingBar pageBar;
    private long statsAt;

    @Override
    protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        M3Theme.applyWindowTheme(this);

        // Three pages (docs/superpowers/specs/2026-12-30-toolbox-dashboard-design.md): home = the laptop at a glance, root = everything about updates,
        // then the settings
        LinearLayout home = page(), root = page(), set = page();
        int first = saved != null ? saved.getInt(PAGE, DASHBOARD) : pageFor(getIntent());

        // ---------------------------------------------------------------- Top app bar (fixed, M3.screen)
        ApplyBar apply = new ApplyBar(this);
        View appBar = M3.topAppBar(this, getString(R.string.app_name), apply.status, 0, null, null, apply.undo, apply.apply, apply.restart);

        boolean wide = M3.wide(this);
        columnsShown = M3.columns(this);

        // ---------------------------------------------------------------- Card: may we send error reports? (once, until answered)
        if (Prefs.autoReports(this) == null && !BuildInfo.DEFAULT_REPORT_URL.isEmpty()) {
            final LinearLayout askCard = M3.card(this, 24);
            askCard.addView(M3.eyebrow(this, getString(R.string.main_error_reports_eyebrow)));
            TextView askTitle = M3.titleLarge(this, getString(R.string.main_send_error_reports_title));
            askTitle.setPadding(0, M3.dp(this, 4), 0, M3.dp(this, 4));
            askCard.addView(askTitle);
            askCard.addView(M3.body(this, getString(R.string.main_send_error_reports_body)));
            final TextView askStatus = M3.bodySmall(this, "");
            askCard.addView(askStatus);
            ViewGroup askActions = M3.buttonRow(this);
            askActions.setPadding(0, M3.dp(this, 12), 0, 0);
            askActions.addView(M3.filledButton(this, getString(R.string.main_send_reports), v -> new Thread(() -> {
                try {
                    AutoReport.enable(this);
                    runOnUiThread(() -> askCard.setVisibility(View.GONE));
                } catch (Exception e) {
                    runOnUiThread(() -> askStatus.setText(getString(R.string.main_could_not_turn_on, e.getMessage())));
                }
            }).start()));
            askActions.addView(M3.textButton(this, getString(R.string.main_dont_send), v -> {
                AutoReport.disable(this);
                askCard.setVisibility(View.GONE);
            }));
            askCard.addView(askActions);
            LinearLayout.LayoutParams aslp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            aslp.bottomMargin = M3.dp(this, 16);
            home.addView(askCard, aslp);
        }

        // ---------------------------------------------------------------- Hero Card: Updates
        LinearLayout updateCard = M3.card(this, 24);
        LinearLayout updateHeader = new LinearLayout(this);
        updateHeader.setOrientation(LinearLayout.HORIZONTAL);
        updateHeader.setGravity(Gravity.CENTER_VERTICAL);
        updateHeader.addView(M3.eyebrow(this, getString(R.string.main_updates_eyebrow)), new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1.0f));
        updateBadge = M3.badge(this, getString(R.string.main_checking), M3.BADGE_NEUTRAL);
        updateHeader.addView(updateBadge);
        updateCard.addView(updateHeader);

        updateStatusTitle = M3.titleLarge(this, getString(R.string.main_checking_for_updates));
        updateStatusTitle.setPadding(0, M3.dp(this, 8), 0, M3.dp(this, 4));
        updateStatusTitle.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        updateCard.addView(updateStatusTitle);

        updateStatusSubtitle = M3.body(this, "");
        updateStatusSubtitle.setTextIsSelectable(true);
        updateCard.addView(updateStatusSubtitle);

        // Notes container
        notesContainer = new LinearLayout(this);
        notesContainer.setOrientation(LinearLayout.VERTICAL);
        notesContainer.setPadding(M3.dp(this, 16), M3.dp(this, 12), M3.dp(this, 16), M3.dp(this, 12));
        notesContainer.setBackground(M3.roundRect(M3Theme.surfaceContainerHigh(this), M3.dp(this, 12)));
        LinearLayout.LayoutParams nclp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        nclp.setMargins(0, M3.dp(this, 12), 0, M3.dp(this, 4));
        notesContainer.setLayoutParams(nclp);

        TextView notesHeader = M3.titleSmall(this, getString(R.string.main_whats_new));
        notesHeader.setPadding(0, 0, 0, M3.dp(this, 4));
        notesContainer.addView(notesHeader);

        notesView = M3.body(this, "");
        notesContainer.addView(notesView);
        notesContainer.setVisibility(View.GONE);
        updateCard.addView(notesContainer);

        // Progress bar and details
        bar = M3.progressBar(this);
        LinearLayout.LayoutParams blp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, M3.dp(this, 4));
        blp.setMargins(0, M3.dp(this, 16), 0, M3.dp(this, 8));
        bar.setLayoutParams(blp);
        bar.setVisibility(View.GONE);
        updateCard.addView(bar);

        progressView = M3.bodySmall(this, "");
        progressView.setTypeface(Typeface.MONOSPACE);
        progressView.setTextIsSelectable(true);
        progressView.setPadding(0, M3.dp(this, 4), 0, 0);
        updateCard.addView(progressView);

        // Action Buttons Row inside Hero Card
        ViewGroup updateActions = M3.buttonRow(this);
        updateActions.setPadding(0, M3.dp(this, 12), 0, 0);

        checkButton = M3.tonalButton(this, getString(R.string.main_check_for_updates), v -> refresh(true));
        installButton = M3.filledButton(this, getString(R.string.main_download_and_install), v -> confirmInstall());
        stopButton = M3.outlinedButton(this, getString(R.string.main_stop_download), v -> UpdateService.stop());
        rebootButton = M3.filledButton(this, getString(R.string.main_restart_now), v -> confirmReboot());

        installButton.setVisibility(View.GONE);
        stopButton.setVisibility(View.GONE);
        rebootButton.setVisibility(View.GONE);

        updateActions.addView(checkButton);
        updateActions.addView(installButton);
        updateActions.addView(rebootButton);
        updateActions.addView(stopButton);

        updateCard.addView(updateActions);

        // ---------------------------------------------------------------- Card 2: This Laptop & Integrity
        LinearLayout deviceCard = M3.card(this, 24);
        deviceCard.addView(M3.eyebrow(this, getString(R.string.main_this_laptop)));

        TextView deviceTitle = M3.titleLarge(this, getString(R.string.main_installed_system));
        deviceTitle.setPadding(0, M3.dp(this, 4), 0, M3.dp(this, 4));
        deviceCard.addView(deviceTitle);

        laptopView = M3.body(this, getString(R.string.main_asking_system));
        laptopView.setTextIsSelectable(true);
        deviceCard.addView(laptopView);

        deviceCard.addView(M3.divider(this));

        // Integrity status header & badge
        LinearLayout intHeader = new LinearLayout(this);
        intHeader.setOrientation(LinearLayout.HORIZONTAL);
        intHeader.setGravity(Gravity.CENTER_VERTICAL);
        intHeader.addView(M3.titleMedium(this, getString(R.string.main_system_integrity)), new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1.0f));

        integrityBadge = M3.badge(this, getString(R.string.main_not_checked), M3.BADGE_NEUTRAL);
        intHeader.addView(integrityBadge);
        deviceCard.addView(intHeader);

        integrityView = M3.bodySmall(this, "");
        integrityView.setTextIsSelectable(true);
        integrityView.setPadding(0, M3.dp(this, 8), 0, M3.dp(this, 8));
        deviceCard.addView(integrityView);

        ViewGroup auditRow = M3.buttonRow(this);
        auditButton = M3.outlinedButton(this, getString(R.string.main_check_for_changes), v -> runAudit(false));
        deepButton = M3.outlinedButton(this, getString(R.string.main_full_check), v -> runAudit(true));
        auditRow.addView(auditButton);
        auditRow.addView(deepButton);
        deviceCard.addView(auditRow);

        // ---------------------------------------------------------------- Card: Googlebook OS (Google's system image)
        LinearLayout googleCard = M3.card(this, 24);
        googleCard.addView(M3.eyebrow(this, getString(R.string.main_googlebook_update_eyebrow)));
        googleTitle = M3.titleLarge(this, "Googlebook OS");
        googleTitle.setPadding(0, M3.dp(this, 4), 0, M3.dp(this, 4));
        googleCard.addView(googleTitle);
        googleDetail = M3.bodySmall(this, getString(R.string.main_asking_system));
        googleCard.addView(googleDetail);
        googleStatus = M3.body(this, "");
        googleStatus.setTextIsSelectable(true);
        googleStatus.setPadding(0, M3.dp(this, 8), 0, 0);
        googleStatus.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        googleCard.addView(googleStatus);
        // lab: GoogleCheck's last answer (did Google release a newer build than this one?)
        googleWatch = M3.bodySmall(this, "");
        googleWatch.setTextIsSelectable(true);
        googleWatch.setPadding(0, M3.dp(this, 8), 0, 0);
        googleCard.addView(googleWatch);
        showGoogleWatch();
        // lab: the direct install from Google (a build Project Dessert x86 has not published yet)
        googleDirectView = M3.bodySmall(this, "");
        googleDirectView.setTextIsSelectable(true);
        googleDirectView.setPadding(0, M3.dp(this, 8), 0, 0);
        googleDirectView.setVisibility(View.GONE);
        googleCard.addView(googleDirectView);
        ViewGroup googleActions = M3.buttonRow(this);
        googleActions.setPadding(0, M3.dp(this, 12), 0, 0);
        googleCheckButton = M3.tonalButton(this, getString(R.string.main_check_for_updates), v -> refresh(true));
        googleInstallButton = M3.filledButton(this, getString(R.string.main_download_and_install), v -> confirmInstall());
        googleInstallButton.setVisibility(View.GONE);
        googleActions.addView(googleCheckButton);
        googleActions.addView(googleInstallButton);
        googleCard.addView(googleActions);
        googleDirectButton = M3.tonalButton(this, getString(R.string.main_install_from_google), v -> confirmDirect());
        googleDirectButton.setVisibility(View.GONE);
        LinearLayout directActions = new LinearLayout(this);
        directActions.setPadding(0, M3.dp(this, 10), 0, 0);
        directActions.addView(googleDirectButton);
        googleCard.addView(directActions);

        // ---------------------------------------------------------------- Card: Bug report (docs/bug-report-plan.md)
        LinearLayout reportCard = M3.card(this, 24);
        reportCard.addView(M3.eyebrow(this, getString(R.string.main_bug_report_eyebrow)));
        TextView reportTitle = M3.titleLarge(this, getString(R.string.main_report_a_problem));
        reportTitle.setPadding(0, M3.dp(this, 4), 0, M3.dp(this, 4));
        reportCard.addView(reportTitle);
        reportCard.addView(M3.bodySmall(this, getString(R.string.main_report_body)));
        reportText = new android.widget.EditText(this);
        reportText.setId(R.id.report_text);
        reportText.setHint(getString(R.string.main_report_hint));
        reportText.setMinLines(4);
        reportText.setMaxLines(10);
        reportText.setGravity(Gravity.TOP | Gravity.START);
        reportText.setInputType(android.text.InputType.TYPE_CLASS_TEXT | android.text.InputType.TYPE_TEXT_FLAG_MULTI_LINE
                | android.text.InputType.TYPE_TEXT_FLAG_CAP_SENTENCES);
        reportText.setFilters(new android.text.InputFilter[] {new android.text.InputFilter.LengthFilter(4000)});
        LinearLayout reportField = M3.textField(this, getString(R.string.main_problem_description), reportText);
        LinearLayout.LayoutParams rtlp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        rtlp.setMargins(0, M3.dp(this, 16), 0, M3.dp(this, 8));
        reportCard.addView(reportField, rtlp);

        reportBar = M3.progressBar(this);
        reportBar.setIndeterminate(true);
        LinearLayout.LayoutParams rblp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, M3.dp(this, 4));
        rblp.setMargins(0, M3.dp(this, 4), 0, M3.dp(this, 8));
        reportBar.setLayoutParams(rblp);
        reportBar.setVisibility(View.GONE);
        reportCard.addView(reportBar);

        reportStatus = M3.bodySmall(this, "");
        reportStatus.setTextIsSelectable(true);
        reportStatus.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        reportCard.addView(reportStatus);
        ViewGroup reportActions = M3.buttonRow(this);
        reportActions.setPadding(0, M3.dp(this, 8), 0, 0);
        reportSendButton = M3.filledButton(this, getString(R.string.main_send_report), v -> sendReport());
        reportSaveButton = M3.tonalButton(this, getString(R.string.main_save_as_file), v -> saveReport());
        reportCopyButton = M3.tonalButton(this, getString(R.string.main_copy_report_id), v -> copyReportId(ReportJob.sentId));
        reportCopyButton.setVisibility(View.GONE);
        reportIssueButton = M3.tonalButton(this, getString(R.string.main_open_github_issue), v -> {
            Report.Made made = ReportJob.made;
            if (made != null && made.issueUrl != null) startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse(made.issueUrl)));
        });
        reportIssueButton.setVisibility(View.GONE);
        reportShareButton = M3.tonalButton(this, getString(R.string.main_share), v -> {
            Report.Made made = ReportJob.made;
            if (made != null && made.uri != null) startActivity(Report.shareIntent(this, made));
        });
        reportShareButton.setVisibility(View.GONE);
        reportActions.addView(reportSendButton);
        reportActions.addView(reportSaveButton);
        reportActions.addView(reportCopyButton);
        reportActions.addView(reportIssueButton);
        reportActions.addView(reportShareButton);
        reportCard.addView(reportActions);

        // ---------------------------------------------------------------- Card 3: Install from Folder
        LinearLayout localCard = M3.card(this, 24);
        localCard.addView(M3.eyebrow(this, getString(R.string.main_local_update_eyebrow)));

        TextView localTitle = M3.titleLarge(this, getString(R.string.main_install_from_folder));
        localTitle.setPadding(0, M3.dp(this, 4), 0, M3.dp(this, 4));
        localCard.addView(localTitle);

        TextView localDesc = M3.body(this, getString(R.string.main_install_from_folder_desc));
        localCard.addView(localDesc);

        folderContainer = new LinearLayout(this);
        folderContainer.setOrientation(LinearLayout.VERTICAL);
        folderContainer.setPadding(M3.dp(this, 16), M3.dp(this, 12), M3.dp(this, 16), M3.dp(this, 12));
        folderContainer.setBackground(M3.roundRect(M3Theme.surfaceContainerHigh(this), M3.dp(this, 12)));
        LinearLayout.LayoutParams fclp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        fclp.setMargins(0, M3.dp(this, 12), 0, M3.dp(this, 4));
        folderContainer.setLayoutParams(fclp);

        folderView = M3.titleSmall(this, getString(R.string.main_no_folder_selected));
        folderContainer.addView(folderView);

        folderSummaryView = M3.bodySmall(this, "");
        folderContainer.addView(folderSummaryView);
        folderContainer.setVisibility(View.GONE);
        localCard.addView(folderContainer);

        ViewGroup folderActions = M3.buttonRow(this);
        folderActions.setPadding(0, M3.dp(this, 12), 0, 0);

        pickButton = M3.tonalButton(this, getString(R.string.main_choose_update_folder), v ->
                startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE), PICK_FOLDER));
        stageFolderButton = M3.filledButton(this, getString(R.string.main_copy_to_system), v -> confirmStageFolder());
        M3.setButtonEnabled(stageFolderButton, false);

        folderActions.addView(pickButton);
        folderActions.addView(stageFolderButton);
        localCard.addView(folderActions);

        // ---------------------------------------------------------------- Card 4: Maintenance
        actionCard = M3.card(this, 24);
        actionCard.addView(M3.eyebrow(this, getString(R.string.main_maintenance_eyebrow)));

        TextView actionTitle = M3.titleLarge(this, getString(R.string.main_remove_waiting_updates));
        actionTitle.setPadding(0, M3.dp(this, 4), 0, M3.dp(this, 4));
        actionCard.addView(actionTitle);

        actionDesc = M3.body(this, getString(R.string.main_remove_waiting_desc));
        actionCard.addView(actionDesc);

        ViewGroup cancelRow = M3.buttonRow(this);
        cancelRow.setPadding(0, M3.dp(this, 12), 0, 0);
        cancelButton = M3.dangerButton(this, getString(R.string.main_remove_waiting_updates), v -> confirmCancel());
        cancelRow.addView(cancelButton);
        actionCard.addView(cancelRow);

        dash = new Dashboard(this);
        home.addView(dash.view);

        // ---------------------------------------------------------------- Layout: two columns on a laptop/tablet screen, one on a narrow window
        if (wide) {
            LinearLayout cols = new LinearLayout(this);
            cols.setOrientation(LinearLayout.HORIZONTAL);
            cols.setBaselineAligned(false);
            LinearLayout left = column(updateCard, googleCard, reportCard), right = column(deviceCard, actionCard, localCard);
            LinearLayout.LayoutParams llp = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1.0f);
            llp.setMarginEnd(M3.dp(this, 24));
            cols.addView(left, llp);
            cols.addView(right, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1.0f));
            root.addView(cols);
        } else {
            for (View card : new View[] {updateCard, actionCard, googleCard, deviceCard, localCard, reportCard}) {
                root.addView(card);
                addMarginBottom(card, 16);
            }
            M3.animateLayout(root);
        }

        // Content up to 1440dp wide on a laptop (two columns), 840dp on a medium window
        settings = new SettingsPage(this, set, apply, saved == null ? null : saved.getBundle(CHANGES));
        pager = new Pager(this, first, this::turned);
        pageBar = new FloatingBar(this, pager, new String[] {getString(R.string.main_tab_dashboard), getString(R.string.main_tab_updates), getString(R.string.main_tab_settings)}, new int[] {R.drawable.ic_dashboard, R.drawable.ic_updates, R.drawable.ic_settings});
        setContentView(M3.pagedScreen(this, appBar, pageBar, pager, wide ? 1440 : (M3.medium(this) ? 840 : 600), home, root, set));
        if (saved == null) StartScreen.play(this, pageBar, appBar, first == UPDATES ? root : home);

        Notifier.channels(this);
        if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED)
            requestPermissions(new String[] {Manifest.permission.POST_NOTIFICATIONS}, 2);
        CheckJob.schedule(this, false);
        Notifier.cancelAvailable(this);
        refresh(false);
        ui.postDelayed(dash::load, 300);
        ui.postDelayed(settings::shown, 600);   // its cards are in their places before the page is opened
    }

    private void turned(int page) {
        pageBar.select(page);
        if (page == SETTINGS) settings.shown();
        else if (page == UPDATES) showGoogleWatch();   // the switch may have changed in Settings
    }

    private LinearLayout page() {
        LinearLayout l = new LinearLayout(this);
        l.setOrientation(LinearLayout.VERTICAL);
        l.setPadding(0, M3.dp(this, 16), 0, M3.dp(this, 24));
        return l;
    }

    /** The launcher icon (the alias) opens the dashboard; a notification and Android's Settings > Software update name this activity: updates. */
    private int pageFor(Intent i) {
        if (i != null && Notifier.SHOW_UPDATES.equals(i.getAction())) return UPDATES;
        return i != null && i.getComponent() != null && MainActivity.class.getName().equals(i.getComponent().getClassName()) ? UPDATES : DASHBOARD;
    }

    @Override
    protected void onNewIntent(Intent i) {
        super.onNewIntent(i);
        setIntent(i);
        pager.go(pageFor(i));
    }

    @Override
    protected void onSaveInstanceState(Bundle out) {
        super.onSaveInstanceState(out);
        out.putInt(PAGE, pager.page());
        out.putBundle(CHANGES, settings.changes());
    }

    private LinearLayout column(View... cards) {
        LinearLayout col = new LinearLayout(this);
        col.setOrientation(LinearLayout.VERTICAL);
        for (View card : cards) {
            col.addView(card);
            addMarginBottom(card, 16);
        }
        M3.animateLayout(col);
        return col;
    }

    private void addMarginBottom(View v, int dp) {
        LinearLayout.LayoutParams lp = (LinearLayout.LayoutParams) v.getLayoutParams();
        if (lp == null) lp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.bottomMargin = M3.dp(this, dp);
        v.setLayoutParams(lp);
    }

    @Override
    protected void onResume() {
        super.onResume();
        visible = true;
        if (resumed) dash.resume();
        if (pager.page() == SETTINGS) settings.shown();   // (the developer page may have changed the options)
        resumed = true;
        tick();
    }

    @Override
    protected void onPause() {
        super.onPause();
        visible = false;
    }

    /** Twice a second while visible: the download service's progress and the buttons. */
    private void tick() {
        if (!visible) return;
        if (M3.columns(this) != columnsShown) { recreate(); return; }   // the window crossed the width for more columns, and Android did not say so
        boolean run = UpdateService.State.running;
        showReport();
        boolean busy = this.busy || ReportJob.running;
        if (run || UpdateService.State.done || UpdateService.State.failed) {
            long t = UpdateService.State.total, d = UpdateService.State.progress;
            bar.setIndeterminate(run && t <= 0);
            bar.setProgress(t > 0 ? (int) (d * 1000 / t) : (run ? 0 : 1000));
            String s = run ? UpdateService.State.phase + (t > 0 ? getString(R.string.main_progress_of, Util.size(d), Util.size(t)) : "") : UpdateService.State.message;
            if (!s.equals(progressView.getText().toString())) progressView.setText(s);
        }
        stopButton.setVisibility(run ? View.VISIBLE : View.GONE);
        bar.setVisibility(run ? View.VISIBLE : View.GONE);
        boolean waiting = UpdateService.State.done || (decision != null && decision.kind == Updater.Kind.WAITING);
        rebootButton.setVisibility(waiting ? View.VISIBLE : View.GONE);
        installButton.setVisibility(!run && decision != null && decision.kind == Updater.Kind.AVAILABLE && !UpdateService.State.done ? View.VISIBLE : View.GONE);
        googleInstallButton.setVisibility(!run && decision != null && decision.kind == Updater.Kind.AVAILABLE && decision.needsSuper
                && !UpdateService.State.done ? View.VISIBLE : View.GONE);
        googleDirectButton.setVisibility(!run && direct != null && !UpdateService.State.done ? View.VISIBLE : View.GONE);
        M3.setButtonEnabled(googleDirectButton, !busy);
        for (Button b : new Button[] {checkButton, googleCheckButton, auditButton, deepButton, pickButton, cancelButton, reportSendButton, reportSaveButton})
            M3.setButtonEnabled(b, !busy && !run);
        // the update is being confirmed in this start (sysupdate.sh boot-ok, a minute after boot_completed): look again until it is
        if (decision != null && decision.kind == Updater.Kind.FINISHING && !busy && System.currentTimeMillis() - finishingSince > 15000) {
            finishingSince = System.currentTimeMillis();
            refresh(false);
        }
        M3.setButtonEnabled(stageFolderButton, !busy && !run && relPath != null);

        if (info != null && (info.pending.equals("none") || info.pending.isEmpty()) && !waiting) {
            actionCard.setVisibility(View.GONE);
        } else {
            actionCard.setVisibility(View.VISIBLE);
            if (info != null && !info.pending.isEmpty() && !"none".equals(info.pending)) {
                actionDesc.setText(getString(R.string.main_waiting_in_inbox, info.pending));
            }
        }

        pageBar.dot(UPDATES, waiting ? getString(R.string.main_dot_restart_to_finish) : direct != null
                || (decision != null && decision.kind == Updater.Kind.AVAILABLE) ? getString(R.string.main_dot_update_ready) : null);
        if (pager.page() == DASHBOARD && System.currentTimeMillis() - statsAt >= 2000) {
            statsAt = System.currentTimeMillis();
            dash.update();
        }
        if (UpdateService.State.done && run != wasRunning) refresh(false);
        wasRunning = run;
        ui.postDelayed(this::tick, 500);
    }

    // -------------------------------------------------------------------------------- The Checks
    private void refresh(boolean userAsked) {
        if (busy) return;
        busy = true;
        if (userAsked) {
            M3.setBadge(this, updateBadge, getString(R.string.main_checking), M3.BADGE_NEUTRAL);
            updateStatusTitle.setText(getString(R.string.main_checking_for_updates));
            updateStatusSubtitle.setText("");
            googleStatus.setText(getString(R.string.main_checking_newer_version));
        }
        new Thread(() -> {
            try {
                Updater.Info i = Updater.info(this);
                info = i;
                ui.post(this::showLaptop);
                // The modification check reads every system file through root: on a USB stick that took seconds of disk time on each
                // first open (boots 16-19, 2026-11-24). It runs when asked ("Check for changes") and before an update is copied.
                ui.post(auditFresh(i) ? this::showIntegrity : this::showUnchecked);
                try {
                    Feed f = Updater.fetchFeed(this, i);
                    Updater.Decision d = Updater.decide(this, i, audit, f);
                    decision = d;
                    Prefs.get(this).edit().putString("last_check", d.message).putLong("last_check_time", System.currentTimeMillis()).apply();
                    ui.post(() -> {
                        if (d.kind == Updater.Kind.UP_TO_DATE) {
                            updateStatusTitle.setText(getString(R.string.main_system_up_to_date));
                            M3.setBadge(this, updateBadge, getString(R.string.main_up_to_date), M3.BADGE_SUCCESS);
                        } else if (d.kind == Updater.Kind.AVAILABLE) {
                            updateStatusTitle.setText(getString(R.string.main_update_available, f.number() > 0 ? f.label() : getString(R.string.main_seq_label, f.seq)));
                            M3.setBadge(this, updateBadge, getString(R.string.main_available), M3.BADGE_PRIMARY);
                        } else if (d.kind == Updater.Kind.WAITING) {
                            updateStatusTitle.setText(getString(R.string.main_update_ready_to_install));
                            M3.setBadge(this, updateBadge, getString(R.string.main_ready_to_restart), M3.BADGE_PRIMARY);
                        } else if (d.kind == Updater.Kind.FINISHING) {
                            updateStatusTitle.setText(getString(R.string.main_finishing_update));
                            M3.setBadge(this, updateBadge, getString(R.string.main_confirming), M3.BADGE_NEUTRAL);
                        } else {
                            updateStatusTitle.setText(getString(R.string.main_system_status));
                            M3.setBadge(this, updateBadge, getString(R.string.main_status), M3.BADGE_NEUTRAL);
                        }
                        updateStatusSubtitle.setText(d.message);
                        showGoogle(i, f, d);
                        if (!f.notes().isEmpty() && d.kind != Updater.Kind.UP_TO_DATE) {
                            notesView.setText("• " + String.join("\n• ", f.notes()));
                            notesContainer.setVisibility(View.VISIBLE);
                        } else {
                            notesContainer.setVisibility(View.GONE);
                        }
                    });
                } catch (Exception e) {
                    decision = null;
                    ui.post(() -> {
                        googleStatus.setText(getString(R.string.main_could_not_check_newer, e.getMessage()));
                        updateStatusTitle.setText(getString(R.string.main_unable_to_check_updates));
                        M3.setBadge(this, updateBadge, getString(R.string.main_check_failed), M3.BADGE_WARNING);
                        updateStatusSubtitle.setText(e.getMessage());
                        notesContainer.setVisibility(View.GONE);
                    });
                }
                if (GoogleCheck.enabled(this) && (userAsked || System.currentTimeMillis() - GoogleCheck.lastTime(this) > 6 * 3600 * 1000L)) {
                    ui.post(() -> googleWatch.setText(getString(R.string.main_asking_google_new_build)));
                    Updater.Decision d = decision;
                    GoogleCheck.run(this, d != null && d.feed != null ? d.feed.googleBuild : 0, true);
                    ui.post(this::showGoogleWatch);
                }
                Updater.Decision dd = decision;
                String[] why = {null};
                Updater.Direct dr = Updater.directOffer(this, i, dd != null ? dd.feed : null, why);
                direct = dr;
                ui.post(() -> showDirect(dr, why[0]));
            } catch (Root.NoService e) {
                ui.post(() -> {
                    laptopView.setText(e.getMessage());
                    dash.noSystemPartition(getString(R.string.main_only_on_installed_disk));
                    updateStatusTitle.setText(getString(R.string.main_service_unavailable));
                    M3.setBadge(this, updateBadge, getString(R.string.main_unavailable), M3.BADGE_ERROR);
                });
            } catch (Exception e) {
                ui.post(() -> {
                    laptopView.setText(getString(R.string.main_failed, e.getMessage()));
                    if (info == null) dash.noSystemPartition(getString(R.string.main_unknown));
                    updateStatusTitle.setText(getString(R.string.main_error));
                    M3.setBadge(this, updateBadge, getString(R.string.main_error), M3.BADGE_ERROR);
                });
            } finally {
                busy = false;
            }
        }).start();
    }

    private void showLaptop() {
        Updater.Info i = info;
        if (i == null) return;
        StringBuilder sb = new StringBuilder();
        sb.append(i.seq > 0 ? Feed.name(i.seq, Prefs.numberOf(this, i.seq)) : getString(R.string.main_installed_from_usb));
        sb.append(getString(R.string.main_google_build_suffix, i.googleBuild > 0 ? i.googleBuild : getString(R.string.main_unknown_lower)));
        if (i.freeKb >= 0) sb.append(getString(R.string.main_free_space, Util.size(i.freeKb * 1024)));
        if (!i.hasKey()) sb.append(getString(R.string.main_no_update_key_warning));
        if (!"ok".equals(i.hook)) sb.append(getString(R.string.main_boot_hook_missing));
        if (!i.last.isEmpty()) sb.append(getString(R.string.main_last_result, i.last));
        M3.symbols(laptopView, sb.toString());
        dash.showSystemPartition(info);
        String v = Updater.installedGoogleVersion(i);
        googleTitle.setText("Googlebook OS " + Feed.googleName(v, i.googleBuild));
        googleDetail.setText(v != null ? getString(R.string.main_version, v) : getString(R.string.main_version_unknown));
    }

    /** Lab: GoogleCheck's last answer under the Googlebook OS card, with its time. */
    private void showGoogleWatch() {
        if (!GoogleCheck.enabled(this)) { googleWatch.setVisibility(View.GONE); return; }
        googleWatch.setVisibility(View.VISIBLE);
        String t = GoogleCheck.lastText(this);
        long when = GoogleCheck.lastTime(this);
        googleWatch.setText(t.isEmpty() ? getString(R.string.main_google_builds_not_checked)
                : getString(R.string.main_google_builds_checked, android.text.format.DateUtils.getRelativeTimeSpanString(when), t));
    }

    /** Lab: the direct install's line on the Googlebook OS card. */
    private void showDirect(Updater.Direct o, String why) {
        if (o == null && why == null) { googleDirectView.setVisibility(View.GONE); return; }
        googleDirectView.setVisibility(View.VISIBLE);
        if (o == null) { googleDirectView.setText(getString(R.string.main_lab_cannot_install_from_google, why)); return; }
        googleDirectView.setText(getString(R.string.main_lab_direct_available, o.to,
                o.version.isEmpty() ? "" : getString(R.string.main_paren, o.version),
                o.patch.isEmpty() ? "" : getString(R.string.main_security_patch_suffix, o.patch), Util.size(o.size)));
        googleDirectButton.setText(getString(R.string.main_install_build_from_google, o.to));
    }

    private void confirmDirect() {
        final Updater.Direct o = direct;
        final Updater.Info i = info;
        if (o == null || i == null || UpdateService.State.running) return;
        afterAudit(() -> {
            Updater.Audit a = audit;
            if (a == null || !a.known() || !"no".equals(a.modified)) {
                M3.dialog(this, R.drawable.ic_warning, getString(R.string.main_cannot_install_from_google_title),
                        getString(R.string.main_cannot_install_from_google_body, a == null ? getString(R.string.main_files_could_not_be_checked)
                                : !a.known() ? getString(R.string.main_files_no_record) : getString(R.string.main_files_differ)),
                        getString(R.string.main_ok), null, null);
                return;
            }
            android.net.ConnectivityManager cm = getSystemService(android.net.ConnectivityManager.class);
            boolean metered = cm != null && cm.isActiveNetworkMetered();
            String msg = getString(R.string.main_direct_install_dialog_body, o.to,
                    o.version.isEmpty() ? "" : getString(R.string.main_paren, o.version), Util.size(o.size), o.from,
                    metered ? getString(R.string.main_network_metered) : "");
            M3.dialog(this, getString(R.string.main_install_build_from_google_title, o.to), msg,
                    getString(R.string.main_download_and_install), () -> { UpdateService.startDirect(this, o, i); progressView.setText(getString(R.string.main_starting)); }, getString(R.string.main_cancel));
        });
    }

    /** The Googlebook OS card: is a newer Google build published (inside a Project Dessert x86 update), and can it be downloaded from Google? */
    private void showGoogle(Updater.Info i, Feed f, Updater.Decision d) {
        String have = Feed.googleName(Updater.installedGoogleVersion(i), i.googleBuild);
        if (f.googleBuild <= i.googleBuild || i.googleBuild <= 0) {
            googleStatus.setText(d.kind == Updater.Kind.FINISHING || d.kind == Updater.Kind.WAITING ? d.message
                    : getString(R.string.main_googlebook_newest, have));
            return;
        }
        String name = Feed.googleName(f.googleVersion, f.googleBuild);
        if (d.kind == Updater.Kind.AVAILABLE && d.needsSuper) {
            long git = d.asset == null ? 0 : d.asset.size, google = f.googleSuper.bytes * 2;
            googleStatus.setText(getString(R.string.main_googlebook_available, name,
                    f.googleVersion != null ? getString(R.string.main_version_paren, f.googleVersion) : "",
                    f.name(), Util.size(google), Util.size(git)));
            googleInstallButton.setText(getString(R.string.main_download_name_and_install, name));
        } else {
            googleStatus.setText(getString(R.string.main_googlebook_published, name, d.message));
        }
    }

    private void showIntegrity() {
        Updater.Audit a = audit;
        if (a == null || info == null) return;
        String w = Updater.warning(this, a);
        String s = Updater.describe(this, a, info) + (w != null ? getString(R.string.main_warning_suffix, w) : "");
        M3.symbols(integrityView, s);

        if (w != null) {
            M3.setBadge(this, integrityBadge, getString(R.string.main_modified), M3.BADGE_WARNING);
        } else if ("ok".equals(a.manifest)) {
            M3.setBadge(this, integrityBadge, getString(R.string.main_verified), M3.BADGE_SUCCESS);
        } else {
            M3.setBadge(this, integrityBadge, getString(R.string.main_unknown), M3.BADGE_NEUTRAL);
        }
    }

    private boolean auditFresh(Updater.Info i) {
        Updater.Audit a = audit;
        return a != null && i != null && a.set.equals(i.set) && System.currentTimeMillis() - a.time <= 6 * 3600 * 1000L;
    }

    private void showUnchecked() {
        integrityView.setText(getString(R.string.main_not_checked_body));
        M3.setBadge(this, integrityBadge, getString(R.string.main_not_checked), M3.BADGE_NEUTRAL);
    }

    /** Runs the modification check first when there is no recent one, then next (on the UI thread), so the install warning is real. */
    private void afterAudit(Runnable next) {
        if (auditFresh(info)) { next.run(); return; }
        if (busy || ReportJob.running) return;
        busy = true;
        M3.setBadge(this, integrityBadge, getString(R.string.main_checking), M3.BADGE_NEUTRAL);
        integrityView.setText(getString(R.string.main_checking_modifications_before_update));
        progressView.setText(getString(R.string.main_checking_files_before_update));
        new Thread(() -> {
            try {
                audit = Updater.audit(this, false);
            } catch (Exception e) {
                audit = null;   // warning(null) says the files could not be checked, and asks before going on
                ui.post(() -> integrityView.setText(getString(R.string.main_modification_check_failed, e.getMessage())));
            } finally {
                busy = false;
            }
            ui.post(() -> {
                if (audit != null) showIntegrity();
                progressView.setText("");
                next.run();
            });
        }).start();
    }

    private void runAudit(boolean deep) {
        if (busy || ReportJob.running) return;
        busy = true;
        M3.setBadge(this, integrityBadge, getString(R.string.main_checking), M3.BADGE_NEUTRAL);
        integrityView.setText(deep ? getString(R.string.main_checking_every_file) : getString(R.string.main_checking_modifications));
        new Thread(() -> {
            try {
                audit = Updater.audit(this, deep);
                ui.post(this::showIntegrity);
            } catch (Exception e) {
                ui.post(() -> {
                    M3.setBadge(this, integrityBadge, getString(R.string.main_check_failed), M3.BADGE_ERROR);
                    integrityView.setText(getString(R.string.main_check_failed_detail, e.getMessage()));
                });
            } finally {
                busy = false;
            }
        }).start();
    }

    // -------------------------------------------------------------------------------- Bug report
    /** The description, or null (with a message) when it is too short to be useful. */
    private String reportDescription() {
        String text = reportText.getText().toString().trim();
        if (text.length() >= 10) return text;
        reportStatus.setTextColor(M3Theme.error(this));
        reportStatus.setText(getString(R.string.main_describe_problem_first));
        return null;
    }

    private void sendReport() {
        if (busy || ReportJob.running) return;
        String text = reportDescription();
        if (text == null) return;
        ReportJob.send(this, text);
        showReport();
    }

    private void saveReport() {
        if (busy || ReportJob.running) return;
        String text = reportDescription();
        if (text == null) return;
        ReportJob.save(this, text);
        showReport();
    }

    private void copyReportId(String id) {
        android.content.ClipboardManager cm = getSystemService(android.content.ClipboardManager.class);
        if (cm != null && id != null) cm.setPrimaryClip(android.content.ClipData.newPlainText(getString(R.string.main_report_id_label), id));
    }

    /** Shows the report's progress or result (ReportJob), also in a window made after the report was started. */
    private void showReport() {
        int v = ReportJob.version;
        if (v == reportShown) return;
        reportShown = v;
        boolean running = ReportJob.running, ok = ReportJob.ok;
        Report.Made made = ReportJob.made;
        reportBar.setVisibility(running ? View.VISIBLE : View.GONE);
        reportStatus.setTextColor(running || ok ? M3Theme.onSurfaceVariant(this) : M3Theme.error(this));
        reportStatus.setText(ReportJob.message);
        reportSendButton.setText(ReportJob.prepared == null ? getString(R.string.main_send_report) : getString(R.string.main_try_again));
        reportCopyButton.setVisibility(!running && ReportJob.sentId != null ? View.VISIBLE : View.GONE);
        reportIssueButton.setVisibility(!running && made != null && made.issueUrl != null ? View.VISIBLE : View.GONE);
        reportShareButton.setVisibility(!running && made != null && made.uri != null ? View.VISIBLE : View.GONE);
        if (running || !ReportJob.announce) return;
        // Only what was sent is cleared, and the dialog says so: an emptied field alone looks like a failure.
        if (reportText.getText().toString().trim().equals(ReportJob.sentText)) reportText.setText("");
        final String id = ReportJob.sentId;
        reportDialog = M3.dialog(this, R.drawable.ic_check_circle, getString(R.string.main_report_sent_title),
                getString(R.string.main_report_sent_body, id),
                getString(R.string.main_copy_report_id), () -> copyReportId(id), getString(R.string.main_close));
        reportDialog.setOnDismissListener(d -> ReportJob.announce = false);
    }

    @Override
    protected void onDestroy() {
        // Not read yet and the window is made again: the new one shows it once more.
        if (reportDialog != null) {
            reportDialog.setOnDismissListener(null);
            reportDialog.dismiss();
        }
        if (dash != null) dash.close();
        super.onDestroy();
    }

    // -------------------------------------------------------------------------------- Install Actions
    private void confirmInstall() {
        final Updater.Decision d = decision;
        if (d == null || d.kind != Updater.Kind.AVAILABLE) return;
        afterAudit(() -> confirmInstallChecked(d));
    }

    private void confirmInstallChecked(final Updater.Decision d) {
        final Updater.Audit a = audit;
        String w = Updater.warning(this, a);
        if (w != null) {
            M3.dialog(this, R.drawable.ic_warning, getString(R.string.main_modified_system), getString(R.string.main_install_anyway_body, w),
                    getString(R.string.main_install_anyway), () -> { Prefs.setAcceptedWarning(this, Updater.warningCodes(a)); confirmDownload(d); },
                    getString(R.string.main_cancel));
        } else {
            Prefs.setAcceptedWarning(this, null);
            confirmDownload(d);
        }
    }

    private void confirmDownload(Updater.Decision d) {
        if (d.needsSuper) { confirmGoogleDownload(d); return; }
        confirmDownloadNow(d);
    }

    /** A new Google build comes from Google itself: say how big, how long and what it needs, before anything starts. */
    private void confirmGoogleDownload(Updater.Decision d) {
        Feed f = d.feed;
        long sup = f.googleSuper.bytes, git = d.asset == null ? 0 : d.asset.size;
        android.net.ConnectivityManager cm = getSystemService(android.net.ConnectivityManager.class);
        boolean metered = cm != null && cm.isActiveNetworkMetered();
        String msg = getString(R.string.main_google_download_dialog_body, f.title(), f.googleBuild, Util.size(git),
                Util.size(sup * 2), Util.size(sup + git * 2 + (64L << 20)), Util.size(sup + (128L << 20)),
                metered ? getString(R.string.main_network_metered_long) : "");
        M3.dialog(this, getString(R.string.main_large_download_title, Util.size(sup * 2 + git)), msg,
                metered ? getString(R.string.main_download_anyway) : getString(R.string.main_continue), () -> confirmDownloadNow(d), getString(R.string.main_cancel));
    }

    private void confirmDownloadNow(Updater.Decision d) {
        String msg = getString(R.string.main_download_now_body, d.message);
        if (d.needsSuper)
            msg += getString(R.string.main_download_google_extra);
        M3.dialog(this, getString(R.string.main_download_title, d.feed.label()), msg,
                getString(R.string.main_download), () -> { UpdateService.start(this, d); progressView.setText(getString(R.string.main_starting)); }, getString(R.string.main_cancel));
    }

    private void confirmReboot() {
        M3.dialog(this, getString(R.string.main_restart_now_title), getString(R.string.main_restart_dialog_body),
                getString(R.string.main_restart), () -> simple("reboot"), getString(R.string.main_cancel));
    }

    private void confirmCancel() {
        M3.dialog(this, getString(R.string.main_remove_waiting_title), getString(R.string.main_remove_waiting_dialog_body),
                getString(R.string.main_remove), () -> simple("cancel"), getString(R.string.main_keep));
    }

    private void simple(String action) {
        if (busy || ReportJob.running) return;
        busy = true;
        progressView.setText(getString(R.string.main_asking_system));
        new Thread(() -> {
            String r;
            try {
                Root.Result res = Root.call(this, action, null, null);
                r = res.ok ? res.body : getString(R.string.main_failed, res.body);
            } catch (Exception e) {
                r = getString(R.string.main_failed, e.getMessage());
            }
            final String s = r;
            ui.post(() -> progressView.setText(s));
            busy = false;
            if (!"reboot".equals(action)) ui.post(() -> refresh(false));
        }).start();
    }

    // -------------------------------------------------------------------------------- Folder Picker
    @Override
    protected void onActivityResult(int code, int result, Intent data) {
        super.onActivityResult(code, result, data);
        if (code != PICK_FOLDER || result != RESULT_OK || data == null || data.getData() == null) return;
        Uri tree = data.getData();
        relPath = null;
        String docId;
        try {
            docId = DocumentsContract.getTreeDocumentId(tree);
        } catch (Exception e) {
            showFolderError(getString(R.string.main_folder_cannot_be_used, e.getMessage()));
            return;
        }
        if (!"com.android.externalstorage.documents".equals(tree.getAuthority()) || !docId.startsWith("primary:")) {
            showFolderError(getString(R.string.main_choose_own_storage_folder));
            return;
        }
        String rel = docId.substring("primary:".length());
        if (rel.isEmpty() || !rel.matches(Root.ALLOWED) || ("/" + rel + "/").contains("/../") || ("/" + rel + "/").contains("/./")) {
            showFolderError(getString(R.string.main_folder_name_not_accepted, rel));
            return;
        }
        String summary;
        try {
            summary = readManifestSummary(DocumentsContract.buildDocumentUriUsingTree(tree, docId + "/manifest"));
        } catch (Exception e) {
            showFolderError(getString(R.string.main_no_manifest_in_folder, rel));
            return;
        }
        relPath = rel;
        folderContainer.setVisibility(View.VISIBLE);
        folderView.setText(rel);
        folderSummaryView.setText(getString(R.string.main_folder_summary, summary));
        M3.setButtonEnabled(stageFolderButton, true);
    }

    private void showFolderError(String error) {
        folderContainer.setVisibility(View.VISIBLE);
        folderView.setText(getString(R.string.main_invalid_update_folder));
        folderSummaryView.setText(error);
        M3.setButtonEnabled(stageFolderButton, false);
    }

    private String readManifestSummary(Uri manifest) throws Exception {
        StringBuilder sb = new StringBuilder();
        try (InputStream in = getContentResolver().openInputStream(manifest);
             BufferedReader r = new BufferedReader(new InputStreamReader(in, StandardCharsets.US_ASCII))) {
            if (!"dessert86-system-set 1".equals(r.readLine())) throw new Exception("not a Project Dessert x86 system set");
            for (int i = 0; i < 5; i++) {
                String l = r.readLine();
                if (l == null) break;
                if (l.startsWith("seq ")) sb.append(getString(R.string.main_manifest_update, l.substring(4)));
                else if (l.startsWith("google_build ")) sb.append(getString(R.string.main_google_build, l.substring(13)));
                else if (l.startsWith("commit ")) sb.append(getString(R.string.main_manifest_commit, l.substring(7, Math.min(l.length(), 19))));
                else if (l.startsWith("created ")) sb.append(getString(R.string.main_manifest_made, l.substring(8)));
            }
        }
        return sb.toString();
    }

    private void confirmStageFolder() {
        if (relPath == null) return;
        afterAudit(this::confirmStageFolderChecked);
    }

    private void confirmStageFolderChecked() {
        if (relPath == null) return;
        final List<String> codes = Updater.warningCodes(audit);
        String w = Updater.warning(this, audit);
        M3.dialog(this, w != null ? R.drawable.ic_warning : 0, w != null ? getString(R.string.main_modified_system) : getString(R.string.main_copy_update_title),
                w != null ? getString(R.string.main_copy_update_body_warning, w) : getString(R.string.main_copy_update_body),
                w != null ? getString(R.string.main_copy_anyway) : getString(R.string.main_copy),
                () -> stageFolder(codes.isEmpty() ? null : String.join(",", codes)),
                getString(R.string.main_cancel));
    }

    private void stageFolder(final String accepted) {
        if (busy || ReportJob.running) return;
        busy = true;
        final String rel = relPath;
        progressView.setText(getString(R.string.main_asking_system));
        new Thread(() -> {
            String r;
            try {
                Root.Result res = Root.call(this, "stage", Root.extra("path", rel, "where", "shared", "prune_logs", Prefs.pruneLogs(this) ? "1" : null,
                        "accepted_warning", accepted),
                        body -> ui.post(() -> progressView.setText(body)));
                r = res.ok ? res.body : getString(R.string.main_failed_newline, res.body);
                if (res.ok) {   // CheckJob deletes the folder once this set is installed (Updater.cleanupAfterCommit)
                    java.util.regex.Matcher m = java.util.regex.Pattern.compile("dessert86-update-([0-9]{1,14})-[0-9a-f]+$").matcher(rel);
                    if (m.find()) Prefs.get(this).edit().putLong("staged_seq", Long.parseLong(m.group(1))).apply();
                }
            } catch (Exception e) {
                r = getString(R.string.main_failed, e.getMessage());
            }
            final String s = r;
            ui.post(() -> progressView.setText(s));
            busy = false;
            ui.post(() -> refresh(false));
        }).start();
    }
}
