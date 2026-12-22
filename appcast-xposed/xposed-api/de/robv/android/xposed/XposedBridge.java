package de.robv.android.xposed;
import java.lang.reflect.Member;
public final class XposedBridge {
    private XposedBridge() {}
    public static int log(String text) { return 0; }
    public static void log(Throwable t) {}
    public static XC_MethodHook.Unhook hookMethod(Member method, XC_MethodHook callback) { return null; }
}
