package org.dessert86.updater;

import android.content.ComponentName;
import android.content.Context;
import android.content.pm.PackageManager;
import android.graphics.drawable.Icon;
import android.service.quicksettings.Tile;
import android.service.quicksettings.TileService;

import java.io.File;
import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;

/**
 * Quick Settings "Flashlight" for a camera flash LED that Android's own torch cannot reach: Google's USB camera HAL reports no
 * flash, so the system tile never appears. The LED is the Linux LED "white:torch" (kernel/dessert_torch, HP Elite x2 1012 G2's rear
 * camera flash); hwdetect.sh makes its brightness file writable. The tile is disabled in the manifest and enabled at boot only where
 * that LED exists (sync()), so other machines never list it. The kernel module keeps the LED within HP's own torch limit.
 */
public class FlashlightTile extends TileService {
    static final String LED = "/sys/class/leds/white:torch";

    static boolean present() { return new File(LED + "/brightness").exists(); }

    /** Lists the tile in Quick Settings' edit panel where the LED exists, hides it elsewhere. */
    static void sync(Context c) {
        int want = present() ? PackageManager.COMPONENT_ENABLED_STATE_ENABLED : PackageManager.COMPONENT_ENABLED_STATE_DISABLED;
        ComponentName cn = new ComponentName(c, FlashlightTile.class);
        PackageManager pm = c.getPackageManager();
        if (pm.getComponentEnabledSetting(cn) != want) pm.setComponentEnabledSetting(cn, want, PackageManager.DONT_KILL_APP);
    }

    static int brightness() {
        try {
            return Integer.parseInt(new String(Files.readAllBytes(new File(LED + "/brightness").toPath()), StandardCharsets.US_ASCII).trim());
        } catch (Exception e) {
            return -1;
        }
    }

    static boolean set(boolean on) {
        int max = 1;
        try {
            max = Integer.parseInt(new String(Files.readAllBytes(new File(LED + "/max_brightness").toPath()), StandardCharsets.US_ASCII).trim());
        } catch (Exception ignored) {
        }
        try (FileOutputStream o = new FileOutputStream(LED + "/brightness")) {
            o.write(String.valueOf(on ? max : 0).getBytes(StandardCharsets.US_ASCII));
            return true;
        } catch (Exception e) {
            return false;
        }
    }

    @Override public void onStartListening() { show(); }

    @Override public void onClick() {
        set(brightness() <= 0);
        show();
    }

    private void show() {
        Tile t = getQsTile();
        if (t == null) return;
        int b = brightness();
        t.setIcon(Icon.createWithResource(this, R.drawable.ic_flashlight));
        t.setLabel(getString(R.string.flashlight_label));
        t.setState(b < 0 ? Tile.STATE_UNAVAILABLE : b > 0 ? Tile.STATE_ACTIVE : Tile.STATE_INACTIVE);
        t.updateTile();
    }
}
