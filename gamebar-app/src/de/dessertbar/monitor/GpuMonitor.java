package de.dessertbar.monitor;

import org.lineageos.pckeymapper.R;

import android.os.SystemClock;
import android.content.Context;
import java.io.File;
import java.util.Objects;

/** Unprivileged, bounded sysfs reads only. Direct GPU percent preferred; RC6 is not engine utilisation. */
final class GpuMonitor {
    private static final String DRM="/sys/class/drm/";
    private File busy,rc6;
    private long nextDiscovery,previousMs=-1,previousAt=-1;
    private boolean rc6Observed=false;
    private static Double direct(File f){return f==null?null:GpuMath.direct(HardwareMonitor.read(f));}
    private static Long counter(File f){
        Long n=f==null?null:HardwareMonitor.number(HardwareMonitor.read(f));
        return n!=null&&n>=0?n:null;
    }
    private void discover(long now){
        nextDiscovery=now+60000;
        File foundBusy=null,foundRc6=null;
        // Fixed card paths also work on systems that permit file reads but not directory listing.
        for(int i=0;i<8;i++){
            File card=new File(DRM+"card"+i);
            if(foundBusy==null)for(String path:new String[]{"device/gpu_busy_percent","gpu_busy_percent"}){
                File f=new File(card,path);if(direct(f)!=null){foundBusy=f;break;}
            }
            if(foundRc6==null){
                // If present, a disabled legacy RC6 bitmask is not a valid residency source.
                String enabled=HardwareMonitor.read(new File(card,"power/rc6_enable"));
                if(enabled!=null&&(enabled.equals("0")||enabled.equalsIgnoreCase("0x0")||enabled.equalsIgnoreCase("0x00")))continue;
                for(String path:new String[]{"gt/gt0/rc6_residency_ms","power/rc6_residency_ms"}){
                    File f=new File(card,path);if(counter(f)!=null){foundRc6=f;break;}
                }
            }
        }
        busy=foundBusy;
        if(!Objects.equals(rc6,foundRc6)){reset();rc6=foundRc6;}
    }
    void reset(){previousMs=-1;previousAt=-1;rc6Observed=false;}
    void sample(Context c,HardwareMonitor.Sample sample){
        long now=SystemClock.elapsedRealtime();
        if(now>=nextDiscovery)discover(now);
        Double percentage=direct(busy);
        if(percentage!=null){
            sample.put(Prefs.GPU,HardwareMonitor.fmt(percentage,0,"%"),c.getString(R.string.gpu_driver));
            reset();return;
        }
        Long current=counter(rc6);
        if(current==null){
            reset();sample.sources[Prefs.GPU]=c.getString(R.string.gpu_no_counters);return;
        }
        long at=SystemClock.elapsedRealtime();
        Double activity=GpuMath.outsideRc6(previousMs,current,at-previousAt);
        if(activity==null)rc6Observed=false;
        else if(current>previousMs)rc6Observed=true;
        previousMs=current;previousAt=at;
        if(activity!=null&&rc6Observed)sample.put(Prefs.GPU,"≈"+HardwareMonitor.fmt(activity,0,"%"),c.getString(R.string.gpu_rc6));
        else sample.sources[Prefs.GPU]=c.getString(R.string.gpu_wait);
    }
}
