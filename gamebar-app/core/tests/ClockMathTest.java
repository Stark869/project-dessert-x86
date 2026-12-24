import de.dessertbar.monitor.ClockMath;
import java.util.Arrays;
import java.util.Collections;
public final class ClockMathTest {
    private static void yes(boolean condition){if(!condition)throw new AssertionError();}
    public static void main(String[] args){
        ClockMath.Stats s=ClockMath.summarize(Arrays.asList(400000L,400000L,400000L,400000L,400000L,400000L,700000L,400000L));
        yes(s.count==8&&s.select("min")==400000&&s.select("max")==700000&&s.select("mean")==437500);
        s=ClockMath.summarize(Arrays.asList(400000L,null,0L,-1L,1000000L,20000000L));
        yes(s.count==2&&s.mean==700000&&s.min==400000&&s.max==1000000);
        yes(ClockMath.summarize(Collections.emptyList())==null);
        yes(ClockMath.cpuIds("0-7").size()==8);
        yes(ClockMath.cpuIds("0 1,2-3,3").size()==4);
        yes(ClockMath.cpuIds("4-2").isEmpty());
        yes(ClockMath.cpuIds("2,x").isEmpty());
        System.out.println("PASS: minimum, arithmetic mean, maximum; missing CPU values; CPU lists");
    }
}
