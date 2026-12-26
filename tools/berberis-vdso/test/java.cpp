// Plays Android's Java machine for Google's ARM translator: opens libndk_translation.so the way ART does, loads the ARM library
// app.c through it, and hands it a JNIEnv whose functions are the ones below. run.py explains the test.
#include <dlfcn.h>
#include <jni.h>
#include <stdio.h>
#include <string.h>

#include <array>
#include <utility>

#include "nativebridge.h"

namespace {

constexpr int kFirst = 4, kCount = 233;      // JNI functions 0 to 3 do not exist; this translator knows those up to 232
int failed, arrived;
JNINativeMethod registered;
JavaVM vm;
JNIEnv env;
const jclass kClass = reinterpret_cast<jclass>(0x1234);
const jmethodID kSum = reinterpret_cast<jmethodID>(0x5678);

void check(bool good, const char* what) {
    printf("%s %s\n", good ? "PASS" : "FAIL", what);
    failed += !good;
}

// every JNI function, unless main() puts another there: notes its number
template <int N> void* noted(JNIEnv*, ...) { arrived = N; return nullptr; }
template <int... N> constexpr std::array<void*, sizeof...(N)> table(std::integer_sequence<int, N...>) {
    return {reinterpret_cast<void*>(&noted<N>)...};
}
auto functions = table(std::make_integer_sequence<int, kCount>());
JNINativeInterface* jni = reinterpret_cast<JNINativeInterface*>(functions.data());

const char* shorty(JNIEnv*, jmethodID method) { return method == kSum ? "IIDJ" : "I"; }

// NewObject, Call...Method, CallNonvirtual...Method and CallStatic...Method exist three times: with "...", a va_list, an array.
// The translator may use another of the three.
int family(int n) {
    for (auto [first, last] : {std::pair{28, 30}, {34, 63}, {64, 93}, {114, 143}})
        if (n >= first && n <= last) return first + (n - first) / 3 * 3;
    return n;
}

}  // namespace

int main(int, char** argv) {
    setvbuf(stdout, nullptr, _IONBF, 0);
    void* library = dlopen("libndk_translation.so", RTLD_NOW);
    if (!library) { printf("FAIL %s\n", dlerror()); return 1; }
    auto* bridge = static_cast<android::NativeBridgeCallbacks*>(dlsym(library, "NativeBridgeItf"));
    const android::NativeBridgeRuntimeCallbacks callbacks = {
        shorty, [](JNIEnv*, jclass) -> uint32_t { return 0; }, [](JNIEnv*, jclass, JNINativeMethod*, uint32_t) -> uint32_t { return 0; }};
    check(bridge && bridge->initialize(&callbacks, "/data", "arm64"), "the translator starts");
    if (failed) return 1;

    JNIInvokeInterface invoke = {};
    invoke.GetEnv = [](JavaVM*, void** out, jint) -> jint { *out = &env; return JNI_OK; };
    invoke.DestroyJavaVM = invoke.DetachCurrentThread = [](JavaVM*) -> jint { return JNI_OK; };
    invoke.AttachCurrentThread = invoke.AttachCurrentThreadAsDaemon = [](JavaVM*, JNIEnv** out, void*) -> jint { *out = &env; return JNI_OK; };
    vm.functions = &invoke;
    env.functions = jni;

    void* app = bridge->loadLibrary(argv[1], RTLD_NOW);
    if (!app) printf("%s\n", bridge->getError());
    check(app, "it loads an ARM library");
    if (failed) return 1;
    auto find = [&](const char* name, const char* types) {
        return bridge->getTrampolineWithJNICallType(app, name, types, types ? strlen(types) : 0, android::kJNICallTypeRegular);
    };

    jni->GetVersion = [](JNIEnv*) -> jint { return JNI_VERSION_1_6; };
    auto on_load = reinterpret_cast<jint (*)(JavaVM*, void*)>(find("JNI_OnLoad", nullptr)       /* like ART: no types */);
    check(on_load && on_load(&vm, nullptr) == JNI_VERSION_1_6, "JNI_OnLoad runs and reaches JavaVM and JNIEnv");

    void* const before[] = {functions[6], functions[113], functions[129], functions[130], functions[131]};
    jni->FindClass = [](JNIEnv*, const char* name) { return strcmp(name, "dessert/Test") ? nullptr : kClass; };
    jni->GetStaticMethodID = [](JNIEnv*, jclass c, const char* name, const char* types) {
        return c == kClass && !strcmp(name, "sum") && !strcmp(types, "(IDJ)I") ? kSum : nullptr; };
    jni->CallStaticIntMethodV = [](JNIEnv*, jclass, jmethodID, va_list list) -> jint {
        jint i = va_arg(list, jint); jdouble d = va_arg(list, jdouble); return i + int(d * 10) + int(va_arg(list, jlong) >> 32); };
    jni->CallStaticIntMethodA = [](JNIEnv*, jclass, jmethodID, const jvalue* v) -> jint {
        return v[0].i + int(v[1].d * 10) + int(v[2].j >> 32); };
    auto values = reinterpret_cast<jint (*)(JNIEnv*, jclass, jint, jlong, jdouble)>(find("Java_Test_values", "IIJD"));
    check(values && values(&env, kClass, 7, 300ll << 32, 2.5) == 332, "numbers, text and \"...\" arguments arrive unchanged");
    functions[6] = before[0]; functions[113] = before[1];
    functions[129] = before[2]; functions[130] = before[3]; functions[131] = before[4];

    jni->RegisterNatives = [](JNIEnv*, jclass, const JNINativeMethod* m, jint n) -> jint { registered = n == 1 ? *m : JNINativeMethod{}; return 0; };
    auto do_register = reinterpret_cast<jint (*)(JNIEnv*, jclass)>(find("Java_Test_register", "I"));
    bool good = do_register && do_register(&env, kClass) == 0 && registered.fnPtr;
    if (good) {
        void* twice = registered.fnPtr;
        if (bridge->isNativeBridgeFunctionPointer(twice))
            twice = bridge->getTrampolineForFunctionPointer(twice, "II", 2, android::kJNICallTypeRegular);
        good = twice && reinterpret_cast<jint (*)(JNIEnv*, jclass, jint)>(twice)(&env, kClass, 21) == 42;
    }
    check(good, "an ARM function given to RegisterNatives can be called");

    jni->GetJavaVM = [](JNIEnv*, JavaVM** out) -> jint { arrived = 219; *out = &vm; return 0; };
    auto call = reinterpret_cast<void (*)(JNIEnv*, jclass, jint)>(find("Java_Test_call", "VI"));
    int reached = 0;
    functions[4] = reinterpret_cast<void*>(&noted<4>);
    for (int n = kFirst; call && n < kCount; n++) {
        if (n == 215) { reached++; continue; }      // RegisterNatives, above
        arrived = -1;
        call(&env, kClass, n);
        if (family(arrived) == family(n)) reached++;
        else printf("JNI function %d: %d was called instead\n", n, arrived);
    }
    printf("%d of %d\n", reached, kCount - kFirst);
    check(reached == kCount - kFirst, "every JNI function can be called from ARM code");
    printf("java: done\n");
    return failed != 0;
}
