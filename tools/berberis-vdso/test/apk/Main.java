package org.dessert86.armtest;

/** Loads the ARM64 library (its JNI_OnLoad runs) and calls into it both ways. The result goes to the screen and to the log. */
public class Main extends android.app.Activity {
    static native String machine(String greeting, int[] numbers);   // registered by JNI_OnLoad

    static String fromJava(int sum) { return "sum " + sum; }

    @Override protected void onCreate(android.os.Bundle state) {
        super.onCreate(state);
        System.loadLibrary("armtest");
        String s = machine("hello", new int[] {1, 2, 39});
        android.util.Log.i("ArmTest", s);
        android.widget.TextView t = new android.widget.TextView(this);
        t.setText(s); t.setTextSize(32); setContentView(t);
    }
}
