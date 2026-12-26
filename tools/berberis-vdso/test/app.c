// The "ARM app" of the test: an ARM64 library as an Android app brings along. run.py explains the test.
#include <jni.h>
#include <string.h>

static jint twice(JNIEnv *env, jclass cls, jint n) {
    return 2 * n;
}

// The step that crashed: the translator prepares the JavaVM's functions for this call.
JNIEXPORT jint JNI_OnLoad(JavaVM *vm, void *unused) {
    JNIEnv *env = NULL;
    if ((*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK || !env) return -1;
    return (*env)->GetVersion(env);
}

// Text, numbers and floating point numbers in both directions, and arguments behind "...".
JNIEXPORT jint JNICALL Java_Test_values(JNIEnv *env, jclass cls, jint a, jlong b, jdouble c) {
    jclass found = (*env)->FindClass(env, "dessert/Test");
    jmethodID method = (*env)->GetStaticMethodID(env, found, "sum", "(IDJ)I");
    if (!found || !method) return -1;
    return (*env)->CallStaticIntMethod(env, found, method, a, c, b);
}

// An ARM function that Java calls later.
JNIEXPORT jint JNICALL Java_Test_register(JNIEnv *env, jclass cls) {
    const JNINativeMethod methods[] = {{"twice", "(I)I", (void *)twice}};
    return (*env)->RegisterNatives(env, cls, methods, 1);
}

// Calls the JNI function with this number in the table. The arguments only have to be addresses that can be read and written.
JNIEXPORT void JNICALL Java_Test_call(JNIEnv *env, jclass cls, jint number) {
    static char space[7][256] __attribute__((aligned(16)));
    memset(space, 0, sizeof space);
    typedef void *function(JNIEnv *, void *, void *, void *, void *, void *, void *);
    function *f = ((function *const *)*env)[number];
    f(env, space[0], space[1], space[2], space[3], space[4], space[5]);
}
