package org.dessert86.updater;

import android.app.Notification;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.os.IBinder;

import org.dessert86.updater.core.Util;

/**
 * Downloads and stages an update in the foreground (with a progress notification), so it carries on when the app's window is
 * closed. The screen reads State. Started only by a tap on "Download and install".
 */
public class UpdateService extends Service {
    /** What the screen shows. Written by the worker thread only. */
    static final class State {
        static volatile boolean running, done, failed;
        static volatile String phase = "", message = "";
        static volatile long progress, total;
        static volatile Updater.Decision decision;
        /** Lab: a direct install from Google instead of a Project Dessert x86 update (Updater.installDirect), with the laptop's info. */
        static volatile Updater.Direct direct;
        static volatile Updater.Info info;
        static volatile Util.Cancel cancel;
    }

    static final String STOP = "org.dessert86.updater.STOP";

    static void start(Context c, Updater.Decision d) { start(c, d, null, null); }

    static void startDirect(Context c, Updater.Direct o, Updater.Info i) { start(c, null, o, i); }

    private static void start(Context c, Updater.Decision d, Updater.Direct o, Updater.Info i) {
        if (State.running) return;
        State.decision = d;
        State.direct = o;
        State.info = i;
        State.done = false;
        State.failed = false;
        State.message = "";
        State.phase = c.getString(R.string.service_starting);
        State.progress = 0;
        State.total = -1;
        State.cancel = new Util.Cancel();
        State.running = true;
        c.startForegroundService(new Intent(c, UpdateService.class));
    }

    static void stop() {
        Util.Cancel c = State.cancel;
        if (c != null) c.cancel();
    }

    private long lastNote;

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        if (intent != null && STOP.equals(intent.getAction())) { stop(); return START_NOT_STICKY; }
        Notifier.channels(this);
        startForeground(Notifier.ID_PROGRESS, progressNote(getString(R.string.service_starting), 0, -1), ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC);
        final Updater.Decision d = State.decision;
        final Updater.Direct o = State.direct;
        final Updater.Info info = State.info;
        if (d == null && (o == null || info == null)) { State.running = false; stopSelf(); return START_NOT_STICKY; }
        final String what = d != null ? d.feed.name() : getString(R.string.service_google_build, o.to);
        new Thread(() -> {
            try {
                Util.Progress prog = (ph, done, total) -> {
                    State.phase = ph;
                    State.progress = done;
                    State.total = total;
                    long now = System.currentTimeMillis();
                    if (now - lastNote > 2000) {
                        lastNote = now;
                        getSystemService(NotificationManager.class).notify(Notifier.ID_PROGRESS, progressNote(ph, done, total));
                    }
                };
                String r = d != null ? Updater.install(this, d, prog, State.cancel) : Updater.installDirect(this, o, info, prog, State.cancel);
                State.message = r;
                State.done = true;
                Notifier.show(this, Notifier.ID_DONE, Notifier.CH_UPDATES, getString(R.string.service_ready_title, what),
                        getString(R.string.service_ready_text));
            } catch (Util.Cancelled e) {
                State.message = getString(d != null && d.needsSuper ? R.string.service_stopped_google : R.string.service_stopped);
                State.failed = true;
            } catch (Exception e) {
                State.message = getString(R.string.service_failed, e.getMessage());
                State.failed = true;
                Notifier.show(this, Notifier.ID_DONE, Notifier.CH_UPDATES, getString(R.string.service_failed_title, what), String.valueOf(e.getMessage()));
            } finally {
                State.running = false;
                stopForeground(STOP_FOREGROUND_REMOVE);
                stopSelf();
            }
        }).start();
        return START_NOT_STICKY;
    }

    /** Android 15 stops dataSync services after 6 hours a day. */
    @Override
    public void onTimeout(int startId, int fgsType) {
        stop();
    }

    private Notification progressNote(String text, long done, long total) {
        Intent stop = new Intent(this, UpdateService.class).setAction(STOP);
        PendingIntent ps = PendingIntent.getService(this, 1, stop, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
        Notification.Builder b = new Notification.Builder(this, Notifier.CH_PROGRESS)
                .setSmallIcon(android.R.drawable.stat_sys_download)
                .setContentTitle(getString(R.string.service_progress_title))
                .setContentText(total > 0 ? getString(R.string.service_progress_size, text, Util.size(done), Util.size(total)) : text)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setContentIntent(Notifier.openApp(this))
                .addAction(new Notification.Action.Builder(null, getString(R.string.service_stop), ps).build());
        if (total > 0) b.setProgress(1000, (int) (done * 1000 / total), false);
        else b.setProgress(0, 0, true);
        return b.build();
    }

    @Override
    public IBinder onBind(Intent intent) { return null; }
}
