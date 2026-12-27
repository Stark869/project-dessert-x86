// Project Dessert x86: runs the GPU self-test (native/android/gpu_probe.cc) when linux_check.sh asks at boot, so the boot log says
// whether Linux apps get GPU buffers without a copy before anyone opens one. The native side logs each line (dessert-gpu).
package org.lineageos.pcwayland

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class GpuProbeReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val pending = goAsync()
        Thread {
            try {
                NativeCompositor.nativeProbeGpu()
            } finally {
                pending.finish()
            }
        }.start()
    }
}
