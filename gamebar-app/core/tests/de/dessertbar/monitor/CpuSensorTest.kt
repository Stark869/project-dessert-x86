package de.dessertbar.monitor

import org.junit.Assert.assertEquals
import org.junit.Test

class CpuSensorTest {
    private fun kind(chip: String?, label: String?) = HardwareMonitor.cpuSensor(chip, label)

    @Test fun intel() {
        assertEquals("cpu", kind("coretemp", "Package id 0"))
        assertEquals("core", kind("coretemp", "Core 3"))
    }

    // Tctl can carry an offset on some Ryzen CPUs, so the real die temperature wins when both are there.
    @Test fun amd() {
        assertEquals("cpu", kind("k10temp", "Tdie"))
        assertEquals("core", kind("k10temp", "Tctl"))
        assertEquals(null, kind("k10temp", "Tccd1"))
    }

    @Test fun otherChipsAreNotTheCpu() {
        assertEquals(null, kind("nvme", "Composite"))
        assertEquals(null, kind("coretemp", null))
        assertEquals(null, kind(null, null))
    }
}
