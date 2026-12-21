package de.dessertbar.monitor;
/** Pure policy for the user-controlled start gate; no Android framework dependency. */
public final class StartupPolicy {
    private StartupPolicy(){}
    public static boolean allow(boolean enabled,boolean autoStart,int bootCount,int manualBoot,boolean startedThisProcess){
        return enabled&&(autoStart||startedThisProcess||(bootCount>=0&&bootCount==manualBoot));
    }
}
