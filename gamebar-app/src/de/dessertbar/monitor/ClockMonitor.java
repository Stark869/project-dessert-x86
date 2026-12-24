package de.dessertbar.monitor;

import org.lineageos.pckeymapper.R;

import java.io.File;
import android.content.Context;
import java.util.*;

/** Read online CPU frequencies. Never assume a fixed minimum or mix distinct clock sources. */
final class ClockMonitor {
    private static final File CPU=new File("/sys/devices/system/cpu");
    static final class Reading {
        final ClockMath.Stats stats;
        final int source;
        final int expected;
        final boolean policies;
        Reading(ClockMath.Stats s,int source,int expected,boolean policies){stats=s;this.source=source;this.expected=expected;this.policies=policies;}
        private String g(double khz){return HardwareMonitor.fmt(khz/1000000.0,2,"");}
        String description(Context c,String mode){
            String selected="min".equals(mode)?"Min":"max".equals(mode)?"Max":c.getString(R.string.average_short);
            String count=stats.count+(expected>0?"/"+expected:"")+(policies?c.getString(R.string.policies):c.getString(R.string.threads));
            return selected+" · "+c.getString(source)+" · "+count+"\nMin "+HardwareMonitor.localizeNumber(c,g(stats.min))+" · "+c.getString(R.string.average_short)+" "+HardwareMonitor.localizeNumber(c,g(stats.mean))+" · Max "+HardwareMonitor.localizeNumber(c,g(stats.max))+" GHz";
        }
    }
    private static Set<Integer> online(){
        Set<Integer> result=ClockMath.cpuIds(HardwareMonitor.read(new File(CPU,"online")));
        if(!result.isEmpty())return result;
        for(File d:HardwareMonitor.files(CPU)){
            if(!d.getName().matches("cpu[0-9]+")||"0".equals(HardwareMonitor.read(new File(d,"online"))))continue;
            result.addAll(ClockMath.cpuIds(d.getName().substring(3)));
        }
        return result;
    }
    private static Long freq(File f){Long n=HardwareMonitor.number(HardwareMonitor.read(f));return ClockMath.valid(n)?n:null;}
    private static Map<Integer,Long> byThread(Set<Integer> online,String attr){
        Map<Integer,Long> values=new TreeMap<>();
        for(int id:online){
            Long n=freq(new File(CPU,"cpu"+id+"/cpufreq/"+attr));
            if(n!=null)values.put(id,n);
        }
        if(!online.isEmpty()&&values.size()==online.size())return values;
        for(File policy:HardwareMonitor.files(new File(CPU,"cpufreq"))){
            if(!policy.getName().matches("policy[0-9]+"))continue;
            Set<Integer> members=ClockMath.cpuIds(HardwareMonitor.read(new File(policy,"affected_cpus")));
            if(members.isEmpty()&&!online.isEmpty()){
                members=ClockMath.cpuIds(HardwareMonitor.read(new File(policy,"related_cpus")));
                members.retainAll(online);
            }
            if(!online.isEmpty())members.retainAll(online);
            if(members.isEmpty()||values.keySet().containsAll(members))continue;
            Long n=freq(new File(policy,attr));if(n==null)continue;
            for(int id:members)values.putIfAbsent(id,n);
        }
        return values;
    }
    static Reading sample(){
        Set<Integer> online=online();
        Map<Integer,Long> hardware=byThread(online,"cpuinfo_cur_freq");
        if(!hardware.isEmpty()&&!online.isEmpty()&&hardware.size()==online.size())
            return new Reading(ClockMath.summarize(hardware.values()),R.string.clock_hw,online.size(),false);
        Map<Integer,Long> driver=byThread(online,"scaling_cur_freq");
        if(!driver.isEmpty()&&driver.size()>=hardware.size())
            return new Reading(ClockMath.summarize(driver.values()),R.string.clock_driver,online.size(),false);
        if(!hardware.isEmpty())
            return new Reading(ClockMath.summarize(hardware.values()),R.string.clock_hw,online.size(),false);
        // Last resort when thread-to-policy mapping is not readable: explicitly label the
        // average as a policy average, not as the average of all logical CPUs.
        List<Long> policyValues=new ArrayList<>();
        for(File policy:HardwareMonitor.files(new File(CPU,"cpufreq"))){
            if(policy.getName().matches("policy[0-9]+"))policyValues.add(freq(new File(policy,"scaling_cur_freq")));
        }
        ClockMath.Stats s=ClockMath.summarize(policyValues);
        return s==null?null:new Reading(s,R.string.clock_policy,policyValues.size(),true);
    }
    static Reading fromRoot(String csv){
        if(csv==null||csv.isEmpty())return null;
        List<Long> values=new ArrayList<>();
        for(String v:csv.split(","))values.add(HardwareMonitor.number(v));
        ClockMath.Stats s=ClockMath.summarize(values);
        return s==null?null:new Reading(s,R.string.clock_root,0,false);
    }
}
