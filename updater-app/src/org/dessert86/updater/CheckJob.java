package org.dessert86.updater;

import android.app.job.JobInfo;
import android.app.job.JobParameters;
import android.app.job.JobScheduler;
import android.app.job.JobService;
import android.content.ComponentName;
import android.content.Context;

import org.dessert86.updater.core.Feed;

/**
 * The automatic update check: once after the laptop starts (BootReceiver) and, if wanted, once a day. Waits for a network, reads
 * the signed feed, and shows a notification when an update newer than the installed one (and not announced before) is published.
 * Lab: then asks Google whether it released a newer Googlebook OS build (GoogleCheck), also when the feed could not be read.
 * It never downloads the update itself.
 */
public class CheckJob extends JobService {
    static final int JOB_BOOT = 1, JOB_DAILY = 2, JOB_CLEANUP = 3, JOB_REPORT = 4, JOB_REPORT_PERIODIC = 5;
    /** One thread per running job: the report jobs can run next to the update check, and onStopJob stops the right one. */
    private final java.util.Map<Integer, Thread> workers = new java.util.concurrent.ConcurrentHashMap<>();

    static void schedule(Context c, boolean atBoot) {
        JobScheduler js = c.getSystemService(JobScheduler.class);
        ComponentName cn = new ComponentName(c, CheckJob.class);
        // After every start, without a network: delete an installed update's bundle folders (Updater.cleanupAfterCommit).
        if (atBoot) js.schedule(new JobInfo.Builder(JOB_CLEANUP, cn).setMinimumLatency(20000).setOverrideDeadline(10 * 60 * 1000L).build());
        if (atBoot && Prefs.checkAtBoot(c)) {
            js.schedule(new JobInfo.Builder(JOB_BOOT, cn).setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                    .setMinimumLatency(30000).setOverrideDeadline(6 * 3600 * 1000L).build());
        }
        if (Prefs.checkDaily(c)) {
            if (js.getPendingJob(JOB_DAILY) == null)
                js.schedule(new JobInfo.Builder(JOB_DAILY, cn).setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                        .setPeriodic(24 * 3600 * 1000L).setPersisted(true).build());
        } else {
            js.cancel(JOB_DAILY);
        }
        if (!Prefs.checkAtBoot(c)) js.cancel(JOB_BOOT);
        scheduleReports(c, atBoot);
    }

    /** Automatic error reports (AutoReport), only after the owner said yes: 5 minutes after every start, and every 6 hours. */
    static void scheduleReports(Context c, boolean atBoot) {
        JobScheduler js = c.getSystemService(JobScheduler.class);
        ComponentName cn = new ComponentName(c, CheckJob.class);
        if (!Boolean.TRUE.equals(Prefs.autoReports(c))) {
            js.cancel(JOB_REPORT);
            js.cancel(JOB_REPORT_PERIODIC);
            return;
        }
        if (atBoot) js.schedule(new JobInfo.Builder(JOB_REPORT, cn).setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setMinimumLatency(5 * 60 * 1000L).setOverrideDeadline(6 * 3600 * 1000L).build());
        if (js.getPendingJob(JOB_REPORT_PERIODIC) == null)
            js.schedule(new JobInfo.Builder(JOB_REPORT_PERIODIC, cn).setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                    .setPeriodic(6 * 3600 * 1000L).setPersisted(true).build());
    }

    @Override
    public boolean onStartJob(JobParameters params) {
        Thread worker = new Thread(() -> {
            if (params.getJobId() == JOB_CLEANUP) {
                try {
                    String r = Updater.cleanupAfterCommit(this);
                    if (r != null) Prefs.get(this).edit().putString("last_cleanup", r).apply();
                } catch (Exception e) {
                    Prefs.get(this).edit().putString("last_cleanup", getString(R.string.updater_cleanup_failed, e.getMessage())).apply();
                }
                jobFinished(params, false);
                return;
            }
            if (params.getJobId() == JOB_REPORT || params.getJobId() == JOB_REPORT_PERIODIC) {
                try {
                    AutoReport.run(this);
                } catch (Exception e) {
                    Prefs.get(this).edit().putString("last_report_error", String.valueOf(e.getMessage())).apply();
                }
                jobFinished(params, false);
                return;
            }
            try {
                check(this);
            } catch (Exception e) {
                Prefs.get(this).edit().putString("last_check", getString(R.string.updater_automatic_check_failed, e.getMessage())).apply();
            }
            jobFinished(params, false);
        });
        workers.put(params.getJobId(), worker);   // a finished job's thread left here is harmless to interrupt
        worker.start();
        return true;
    }

    @Override
    public boolean onStopJob(JobParameters params) {
        Thread w = workers.remove(params.getJobId());
        if (w != null) w.interrupt();
        return true;
    }

    static void check(Context c) throws Exception {
        if (UpdateService.State.running) return;
        long feedBuild = 0;
        Exception feedError = null;
        try {
            Updater.Info i = Updater.info(c);
            Feed f = Updater.fetchFeed(c, i);
            feedBuild = f.googleBuild;
            Updater.Decision d = Updater.decide(c, i, null, f);
            Prefs.get(c).edit().putString("last_check", d.message).putLong("last_check_time", System.currentTimeMillis()).apply();
            long told = Prefs.get(c).getLong("notified_seq", 0);
            if ((d.kind == Updater.Kind.AVAILABLE || d.kind == Updater.Kind.BLOCKED) && f.seq > told) {
                String text = f.notes().isEmpty() ? d.message
                        : c.getString(R.string.notify_whats_new, d.message, String.join("; ", f.notes()));
                Notifier.show(c, Notifier.ID_AVAILABLE, Notifier.CH_UPDATES, c.getString(R.string.notify_available_title, f.name()), text);
                Prefs.get(c).edit().putLong("notified_seq", f.seq).apply();
            }
        } catch (Exception e) {
            feedError = e;
        }
        if (GoogleCheck.enabled(c)) GoogleCheck.run(c, feedBuild, true);
        if (feedError != null) throw feedError;
    }
}
