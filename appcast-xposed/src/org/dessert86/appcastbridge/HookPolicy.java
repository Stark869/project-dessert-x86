package org.dessert86.appcastbridge;

import java.util.Locale;

/**
 * The module's decisions, written as pure functions so they can be unit-tested on a plain computer, with no
 * Android framework and no Xposed. {@link AppCastBridge} is the thin Xposed glue around these.
 */
public final class HookPolicy {
    private HookPolicy() {}

    /** The companion secure-channel "attestation accepted" result code (AVF RESULT_SUCCESS; the logs show "result: 1"). */
    public static final int RESULT_SUCCESS = 1;

    /**
     * The system_server classes that refuse a Project Dessert x86 laptop's software-rooted peer-device attestation.
     * The first is the one the CompanionDeviceManager secure channel names in the logs; the second is the framework
     * verifier it delegates to, hooked as well so the module keeps working on builds that shift the check between them.
     */
    public static final String[] TARGET_CLASSES = {
        "com.android.server.companion.securechannel.AttestationVerifier",
        "com.android.server.security.AttestationVerificationPeerDeviceVerifier",
    };

    public static boolean isTargetClass(String name) {
        if (name == null) return false;
        for (String c : TARGET_CLASSES) if (c.equals(name)) return true;
        return false;
    }

    /** Which methods on a target class to neutralise: any attestation-verification entry point, across version renames. */
    public static boolean isVerifyMethod(String methodName) {
        if (methodName == null) return false;
        return methodName.toLowerCase(Locale.ROOT).contains("verify");
    }

    /** True when a verify method reports its verdict through its return value (so the module must override it). */
    public static boolean overridesResult(Class<?> returnType) {
        return returnType == int.class || returnType == Integer.class
            || returnType == boolean.class || returnType == Boolean.class;
    }

    /** The return value that reads as "accepted" for the given return type ({@code null} for void / an object result). */
    public static Object successResult(Class<?> returnType) {
        if (returnType == int.class || returnType == Integer.class) return Integer.valueOf(RESULT_SUCCESS);
        if (returnType == boolean.class || returnType == Boolean.class) return Boolean.TRUE;
        return null;
    }
}
