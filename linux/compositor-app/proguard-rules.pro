# Dessert Linux apps: the JNI library registers natives by class and method name (native/android/jni.cc) and calls
# back into Kotlin by name: keep the whole app's classes and members as they are.
-keep class org.lineageos.pcwayland.** { *; }
