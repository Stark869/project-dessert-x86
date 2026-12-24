import de.dessertbar.monitor.CpuMath;
public class CpuMathTest {
    private static void eq(Double actual,double expected){if(actual==null||Math.abs(actual-expected)>0.001)throw new AssertionError("Expected "+expected+", got "+actual);}
    public static void main(String[] args){
        CpuMath m=new CpuMath();
        if(m.update(CpuMath.parse("cpu 100 0 0 900 0 0 0 0 10 0"))!=null)throw new AssertionError("first sample must be missing");
        eq(m.update(CpuMath.parse("cpu 105 0 0 995 0 0 0 0 11 0")),5);
        eq(m.update(CpuMath.parse("cpu 115 0 0 1085 0 0 0 0 20 0")),10);
        eq(m.update(CpuMath.parse("cpu 195 0 0 1105 0 0 0 0 20 0")),80);
        eq(m.update(CpuMath.parse("cpu 195 0 0 1205 0 0 0 0")),0);
        if(m.update(CpuMath.parse("cpu 1 0 0 1 0 0 0 0"))!=null)throw new AssertionError("counter reset must be missing");
        if(CpuMath.parse("cpu invalid")!=null||CpuMath.parse("cpu0 1 2 3 4")!=null)throw new AssertionError("invalid input");
        System.out.println("PASS: CPU first reading, 5%, 10%, 80%, 0%, counter reset, malformed input, guest exclusion");
    }
}
