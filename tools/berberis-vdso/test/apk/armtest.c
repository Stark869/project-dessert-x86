/* The ARM64 half of the test app: JNI_OnLoad registers machine(), which reads an array, calls back into Java and returns text. */
#include <jni.h>
#include <stdio.h>
#ifndef __aarch64__
#error "must be built for ARM64"
#endif

static jstring machine(JNIEnv *env, jclass cls, jstring greeting, jintArray numbers) {
    jint n = (*env)->GetArrayLength(env, numbers), sum = 0, *v = (*env)->GetIntArrayElements(env, numbers, NULL);
    for (jint i = 0; i < n; i++) sum += v[i];
    (*env)->ReleaseIntArrayElements(env, numbers, v, JNI_ABORT);
    jmethodID m = (*env)->GetStaticMethodID(env, cls, "fromJava", "(I)Ljava/lang/String;");
    jstring back = (*env)->CallStaticObjectMethod(env, cls, m, sum);
    const char *a = (*env)->GetStringUTFChars(env, greeting, NULL), *b = (*env)->GetStringUTFChars(env, back, NULL);
    unsigned long tpidr;
    __asm__("mrs %0, tpidr_el0" : "=r"(tpidr));   /* an ARM instruction: only ARM code can get here */
    char out[128];
    snprintf(out, sizeof out, "ARM64 code ran: %s, %s%s", a, b, tpidr ? "" : " (no thread pointer)");
    (*env)->ReleaseStringUTFChars(env, greeting, a);
    (*env)->ReleaseStringUTFChars(env, back, b);
    return (*env)->NewStringUTF(env, out);
}

jint JNI_OnLoad(JavaVM *vm, void *unused) {
    JNIEnv *env;
    (void)unused;
    if ((*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return JNI_ERR;
    jclass c = (*env)->FindClass(env, "org/dessert86/armtest/Main");
    JNINativeMethod m = {"machine", "(Ljava/lang/String;[I)Ljava/lang/String;", (void *)machine};
    return c && (*env)->RegisterNatives(env, c, &m, 1) == JNI_OK ? JNI_VERSION_1_6 : JNI_ERR;
}
