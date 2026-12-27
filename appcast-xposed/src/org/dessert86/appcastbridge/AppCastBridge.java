package org.dessert86.appcastbridge;

import java.lang.reflect.Member;
import java.lang.reflect.Method;

import de.robv.android.xposed.IXposedHookLoadPackage;
import de.robv.android.xposed.XC_MethodHook;
import de.robv.android.xposed.XposedBridge;
import de.robv.android.xposed.XposedHelpers;
import de.robv.android.xposed.callbacks.XC_LoadPackage;

/**
 * Makes a rooted phone accept a Project Dessert x86 laptop as an App Cast (phone app streaming) target.
 *
 * <p>When the phone links to the laptop it opens a CompanionDeviceManager secure channel and verifies the laptop's
 * peer-device attestation. The laptop has no TEE, so it can only present a software-rooted certificate chain, and the
 * phone's system_server rejects it (AttestationVerificationException / result 4) and tears the transport down, so
 * App Cast never streams.
 *
 * <p>This module runs ONLY in system_server (the {@code android} package) and forces that one peer-device check to
 * report success. It does not touch the phone's own attestation to others, Play Integrity, keystore, SafetyNet, or the
 * lock screen, and it uses no Google keys or binaries. It is meant for interop between a phone and a laptop the same
 * person owns; the owner chooses to install it on their own rooted phone.
 *
 * <p>Honest limitation: at this hook point the module cannot cheaply prove the peer is a Dessert laptop, so it accepts
 * any companion peer that reaches this check. Each accepted call is logged (visible with {@code logcat -s LSPosed} or in
 * the LSPosed log) so the owner can see what connected.
 */
public final class AppCastBridge implements IXposedHookLoadPackage {
    private static final String TAG = "AppCastBridge";

    @Override
    public void handleLoadPackage(XC_LoadPackage.LoadPackageParam lp) {
        if (lp == null || !"android".equals(lp.packageName)) return;   // system_server only

        int hooked = 0;
        for (String className : HookPolicy.TARGET_CLASSES) {
            Class<?> cls = XposedHelpers.findClassIfExists(className, lp.classLoader);
            if (cls == null) continue;
            for (Method m : cls.getDeclaredMethods()) {
                if (!HookPolicy.isVerifyMethod(m.getName())) continue;
                try {
                    XposedBridge.hookMethod(m, ACCEPT);
                    hooked++;
                    XposedBridge.log(TAG + ": hooked " + className + "#" + m.getName());
                } catch (Throwable t) {
                    XposedBridge.log(TAG + ": could not hook " + className + "#" + m.getName() + ": " + t);
                }
            }
        }
        XposedBridge.log(TAG + ": " + (hooked > 0
                ? hooked + " attestation check(s) neutralised; a Dessert laptop can now pair for App Cast"
                : "found no known attestation verifier on this build; nothing hooked. Please report the phone's Android version."));
    }

    /** After each verify call: drop any rejection it raised, and report success through its return value. */
    private static final XC_MethodHook ACCEPT = new XC_MethodHook() {
        @Override
        protected void afterHookedMethod(MethodHookParam param) {
            Member m = param.method;
            String name = (m != null) ? m.getName() : "?";
            Throwable thrown = param.getThrowable();
            if (thrown != null) {
                param.setThrowable(null);
                XposedBridge.log(TAG + ": " + name + " rejected the peer (" + thrown.getClass().getSimpleName()
                        + "); overriding to accept");
            }
            Class<?> ret = (m instanceof Method) ? ((Method) m).getReturnType() : void.class;
            if (HookPolicy.overridesResult(ret)) param.setResult(HookPolicy.successResult(ret));
            // A void method that no longer throws has already succeeded; an object-returning one is left untouched.
        }
    };
}
