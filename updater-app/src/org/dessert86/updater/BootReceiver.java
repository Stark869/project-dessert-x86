package org.dessert86.updater;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/**
 * The laptop started: Android's BOOT_COMPLETED (once the app was opened), or org.dessert86.updater.BOOT_CHECK sent by the Project Dessert x86
 * boot service (sysupdate.sh install-app) on every start, which also reaches an app that was never opened. Schedules the update
 * check (CheckJob), which waits for the network, and lists the Flashlight tile where its LED exists (FlashlightTile). Sending BOOT_CHECK can only cause a harmless extra check.
 */
public class BootReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context c, Intent i) {
        String a = i.getAction();
        Launcher.ensureReachable(c);
        FlashlightTile.sync(c);
        if (Intent.ACTION_BOOT_COMPLETED.equals(a) || "org.dessert86.updater.BOOT_CHECK".equals(a)) CheckJob.schedule(c, true);
        else if (Intent.ACTION_MY_PACKAGE_REPLACED.equals(a)) CheckJob.schedule(c, false);
    }
}
