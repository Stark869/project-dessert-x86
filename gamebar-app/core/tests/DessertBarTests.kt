import org.junit.Test

/** DessertBar's own checks (its tests folder, main() style), run with the rest. Each throws AssertionError on a failure. */
class DessertBarTests {
    @Test fun clockMath() = ClockMathTest.main(arrayOf())
    @Test fun cpuMath() = CpuMathTest.main(arrayOf())
    @Test fun gpuMath() = GpuMathTest.main(arrayOf())
    @Test fun startupPolicy() = StartupPolicyTest.main(arrayOf())
}
