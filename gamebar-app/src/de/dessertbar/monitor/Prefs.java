package de.dessertbar.monitor;

import org.lineageos.pckeymapper.R;

import android.content.Context;
import android.content.SharedPreferences;
import android.provider.Settings;

final class Prefs {
    static final String[] KEYS = {"temp","cpu","clock","ram","watt","package","fan","ssd","batteryTemp","battery","gpu"};
    static final int[] TITLES = {R.string.metric_0,R.string.metric_1,R.string.metric_2,R.string.metric_3,R.string.metric_4,R.string.metric_5,R.string.metric_6,R.string.metric_7,R.string.metric_8,R.string.metric_9,R.string.metric_10};
    static final int[] SHORT = {R.string.short_0,R.string.short_1,R.string.short_2,R.string.short_3,R.string.short_4,R.string.short_5,R.string.short_6,R.string.short_7,R.string.short_8,R.string.short_9,R.string.short_10};
    static final int GPU=10;
    static synchronized SharedPreferences get(Context c){
        SharedPreferences p=c.getSharedPreferences("dessertbar",Context.MODE_PRIVATE);
        // 0.1.1: user requested a transparent, white status strip. Migrate once;
        // retain all selected sensors, timing, position, size, and other preferences.
        if(p.getInt("barStyleVersion",0)<1){
            p.edit().putBoolean("solid",false).putBoolean("darkText",false)
                .putInt("barStyleVersion",1).apply();
        }
        return p;
    }
    // Android owns the AccessibilityService lifecycle. The app only gates its own
    // sampling/strip, and never enables the system permission or starts an Activity at boot.
    private static volatile int cachedBootCount=-2;
    private static volatile boolean manualThisProcess=false;
    static synchronized int bootCount(Context c){
        if(cachedBootCount==-2){
            try{cachedBootCount=Settings.Global.getInt(c.getContentResolver(),Settings.Global.BOOT_COUNT,-1);}
            catch(RuntimeException denied){cachedBootCount=-1;}
        }
        return cachedBootCount;
    }
    static boolean startAllowed(Context c,SharedPreferences p){
        return StartupPolicy.allow(p.getBoolean("enabled",true),p.getBoolean("autoStart",true),
            bootCount(c),p.getInt("manualBoot",-1),manualThisProcess);
    }
    static void markManualStart(Context c,SharedPreferences p){
        int boot=bootCount(c);
        boolean first=!manualThisProcess;
        manualThisProcess=true;
        if(first||p.getInt("manualBoot",-1)!=boot){
            // A preference change wakes a waiting service; this also works if BOOT_COUNT is inaccessible.
            p.edit().putInt("manualBoot",boot).putLong("manualPulse",android.os.SystemClock.elapsedRealtime()).apply();
        }
    }
    static boolean shown(SharedPreferences p,int i){ return p.getBoolean(KEYS[i],i<5); }
    static String clockMode(SharedPreferences p){
        String mode=p.getString("clockMode","mean");
        return mode.equals("min")||mode.equals("max")?mode:"mean";
    }
    static int interval(SharedPreferences p){ return Math.max(1, Math.min(15,p.getInt("seconds",5))); }
}
