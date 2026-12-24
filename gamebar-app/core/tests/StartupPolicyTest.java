import de.dessertbar.monitor.StartupPolicy;
public final class StartupPolicyTest {
    private static void check(boolean expected,boolean enabled,boolean auto,int boot,int manual,boolean process){
        if(StartupPolicy.allow(enabled,auto,boot,manual,process)!=expected)throw new AssertionError("Unexpected start policy");
    }
    public static void main(String[] args){
        check(true,true,true,15,-1,false); // default automatic start
        check(false,true,false,15,14,false); // reboot with autostart off
        check(true,true,false,15,15,false); // user manually opened app, process restarted
        check(false,true,false,15,-1,false); // off, no manual launch
        check(true,true,false,15,-1,true); // manual launch during current process
        check(false,true,false,-1,-1,false); // missing boot count is not mistaken for match
        check(true,true,false,-1,-1,true); // process-local fallback
        check(false,false,true,15,15,true); // main hardware switch always wins
        System.out.println("PASS: 8 start-policy cases");
    }
}
