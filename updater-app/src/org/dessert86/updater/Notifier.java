package org.dessert86.updater;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;

/** The notification channels: "Updates available" (the check at startup / daily), "Download progress" (the download service) and
 *  (lab) "Google releases" (GoogleCheck: Google released a newer Googlebook OS build). */
final class Notifier {
    private Notifier() {}

    static final String CH_UPDATES = "updates", CH_PROGRESS = "progress", CH_GOOGLE = "google";
    static final int ID_AVAILABLE = 1, ID_PROGRESS = 2, ID_DONE = 3, ID_GOOGLE = 4, ID_ALL = 5;
    /** What a click on a notification asks MainActivity for, whatever its window showed before. */
    static final String SHOW_UPDATES = "org.dessert86.updater.SHOW_UPDATES";
    private static final String GROUP = "updates";

    static void channels(Context c) {
        NotificationManager nm = c.getSystemService(NotificationManager.class);
        NotificationChannel a = new NotificationChannel(CH_UPDATES, c.getString(R.string.notify_channel_updates), NotificationManager.IMPORTANCE_DEFAULT);
        a.setDescription(c.getString(R.string.notify_channel_updates_desc));
        NotificationChannel b = new NotificationChannel(CH_PROGRESS, c.getString(R.string.notify_channel_progress), NotificationManager.IMPORTANCE_LOW);
        b.setDescription(c.getString(R.string.notify_channel_progress_desc));
        NotificationChannel g = new NotificationChannel(CH_GOOGLE, c.getString(R.string.notify_channel_google), NotificationManager.IMPORTANCE_DEFAULT);
        g.setDescription(c.getString(R.string.notify_channel_google_desc));
        nm.createNotificationChannel(a);
        nm.createNotificationChannel(b);
        nm.createNotificationChannel(g);
    }

    static PendingIntent openApp(Context c) {
        Intent i = new Intent(SHOW_UPDATES).setClass(c, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        return PendingIntent.getActivity(c, 0, i, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
    }

    static void cancelAvailable(Context c) {
        NotificationManager nm = c.getSystemService(NotificationManager.class);
        nm.cancel(ID_AVAILABLE);
        nm.cancel(ID_ALL);
    }

    static void show(Context c, int id, String channel, String title, String text) {
        channels(c);
        Notification n = new Notification.Builder(c, channel)
                .setSmallIcon(android.R.drawable.stat_sys_download_done)
                .setContentTitle(title)
                .setContentText(text)
                .setStyle(new Notification.BigTextStyle().bigText(text))
                .setContentIntent(openApp(c))
                .setAutoCancel(true)
                .setGroup(GROUP)
                .build();
        try {
            NotificationManager nm = c.getSystemService(NotificationManager.class);
            nm.notify(id, n);
            // Two or more: Android shows them as one. Without this one it makes its own, and a click on that does nothing.
            int others = 0;
            for (android.service.notification.StatusBarNotification s : nm.getActiveNotifications())
                if (s.getId() != id && (s.getId() == ID_AVAILABLE || s.getId() == ID_DONE || s.getId() == ID_GOOGLE)) others++;
            if (others > 0) nm.notify(ID_ALL, new Notification.Builder(c, channel)
                    .setSmallIcon(android.R.drawable.stat_sys_download_done)
                    .setContentTitle(c.getString(R.string.notify_dessert_updates))
                    .setContentIntent(openApp(c))
                    .setAutoCancel(true)
                    .setGroup(GROUP)
                    .setGroupSummary(true)
                    .setGroupAlertBehavior(Notification.GROUP_ALERT_CHILDREN)
                    .build());
        } catch (SecurityException e) {
            // notifications not allowed: the app shows the same on its screen
        }
    }
}
