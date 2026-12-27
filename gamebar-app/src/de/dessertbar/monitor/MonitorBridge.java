package de.dessertbar.monitor;

import android.content.Context;

/** Dessert Game Bar's door into DessertBar's monitor classes (package-private there): one sample, and the names of the readings. */
public final class MonitorBridge {
    /** The readings, in DessertBar's order: temp, cpu, clock, ram, watt, package, fan, ssd, batteryTemp, battery, gpu. */
    public static final String[] KEYS = Prefs.KEYS;
    private final Context context;
    private final HardwareMonitor monitor;

    public MonitorBridge(Context c) {
        context = c.getApplicationContext();
        monitor = new HardwareMonitor(context);
    }

    /** One value per KEYS entry, "—" where it is not available. Reads files: never on the main thread. */
    public String[] sample(boolean root) {
        HardwareMonitor.Sample s = monitor.sample(root);
        String[] out = new String[KEYS.length];
        for (int i = 0; i < KEYS.length; i++) out[i] = s.displayValue(context, i);
        return out;
    }

    public void reset() { monitor.reset(); }

    public static String shortLabel(Context c, int i) { return c.getString(Prefs.SHORT[i]); }

    public static String title(Context c, int i) { return c.getString(Prefs.TITLES[i]); }
}
