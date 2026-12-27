import de.dessertbar.monitor.GpuMath;
public final class GpuMathTest {
    private static void eq(Double v,double expected){if(v==null||Math.abs(v-expected)>0.001)throw new AssertionError("Expected "+expected+" got "+v);}
    private static void missing(Double v){if(v!=null)throw new AssertionError("Expected unavailable, got "+v);}
    public static void main(String[] args){
        eq(GpuMath.direct("0"),0);eq(GpuMath.direct("100"),100);eq(GpuMath.direct("38.5"),38.5);
        missing(GpuMath.direct("-1"));missing(GpuMath.direct("101"));missing(GpuMath.direct("NaN"));missing(GpuMath.direct("N/A"));
        eq(GpuMath.outsideRc6(1000,1950,1000),5);eq(GpuMath.outsideRc6(1000,1100,1000),90);
        eq(GpuMath.outsideRc6(1000,2000,1000),0);eq(GpuMath.outsideRc6(1000,1000,1000),100);
        missing(GpuMath.outsideRc6(-1,2000,1000));missing(GpuMath.outsideRc6(1000,900,1000));
        missing(GpuMath.outsideRc6(1000,2500,1000));missing(GpuMath.outsideRc6(1000,1100,100));
        missing(GpuMath.outsideRc6(1000,21000,25000));
        System.out.println("PASS: real GPU percentages and RC6 activity with reset, invalid counter and interval handling");
    }
}
