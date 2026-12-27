package org.dessert86.appcastbridge;

/** Plain-Java asserts for {@link HookPolicy}; run by tools/test_appcast_xposed.sh. */
public class PolicyTest {
    static int fails = 0;
    static void check(boolean cond, String msg) { if (!cond) { System.out.println("FAIL: " + msg); fails++; } }

    public static void main(String[] a) {
        check(HookPolicy.isTargetClass("com.android.server.companion.securechannel.AttestationVerifier"), "CDM verifier is a target");
        check(HookPolicy.isTargetClass("com.android.server.security.AttestationVerificationPeerDeviceVerifier"), "AVF verifier is a target");
        check(!HookPolicy.isTargetClass("com.android.server.Foo"), "unrelated class is not a target");
        check(!HookPolicy.isTargetClass(null), "null class is not a target");

        check(HookPolicy.isVerifyMethod("verifyAttestation"), "verifyAttestation matches");
        check(HookPolicy.isVerifyMethod("verifyAvf"), "verifyAvf matches");
        check(HookPolicy.isVerifyMethod("VERIFY"), "match is case-insensitive");
        check(!HookPolicy.isVerifyMethod("toString"), "non-verify method ignored");
        check(!HookPolicy.isVerifyMethod(null), "null method ignored");

        check(HookPolicy.overridesResult(int.class), "int result is overridden");
        check(HookPolicy.overridesResult(Boolean.class), "Boolean result is overridden");
        check(!HookPolicy.overridesResult(void.class), "void result is not overridden");
        check(!HookPolicy.overridesResult(String.class), "object result is not overridden");

        check(Integer.valueOf(1).equals(HookPolicy.successResult(int.class)), "int success is 1");
        check(Integer.valueOf(1).equals(HookPolicy.successResult(Integer.class)), "Integer success is 1");
        check(Boolean.TRUE.equals(HookPolicy.successResult(boolean.class)), "boolean success is true");
        check(HookPolicy.successResult(void.class) == null, "void success is null");
        check(HookPolicy.successResult(String.class) == null, "object success is null");

        if (fails == 0) System.out.println("APPCAST_XPOSED_POLICY_TEST_PASS");
        else { System.out.println(fails + " failure(s)"); System.exit(1); }
    }
}
