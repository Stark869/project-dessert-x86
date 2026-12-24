package de.dessertbar.monitor;

import org.lineageos.pckeymapper.R;

import android.app.ActivityManager;
import android.content.*;
import android.os.*;
import java.io.*;
import java.util.*;
import java.util.concurrent.TimeUnit;
import java.util.regex.Pattern;

/** Read-only telemetry. No shell inputs are derived from editable values; all commands are fixed. */
final class HardwareMonitor {
    static final class Sample {
        final String[] values=new String[Prefs.KEYS.length];
        final String[] sources=new String[Prefs.KEYS.length];
        String languageTag="";
        Sample(){Arrays.fill(values,"—");}
        boolean matchesLanguage(Context c){return languageTag.equals(language(c));}
        String displayValue(Context c,int i){return localizeNumber(c,values[i]);}
        String sourceText(Context c,int i){return sources[i]==null||!matchesLanguage(c)?c.getString(R.string.not_available):sources[i];}
        void put(int i,String v,String src){if(v!=null){values[i]=v;sources[i]=src;}}
    }
    private static final File CPU=new File("/sys/devices/system/cpu");
    private static final Pattern CORE=Pattern.compile("cpu[0-9]+");
    private final Context context;
    private final CpuMath cpuMath=new CpuMath();
    private final GpuMonitor gpuMonitor=new GpuMonitor();
    private Map<String,Long> previousIdle; private long previousAt; private long rootRetryAt;
    private Long raplLast; private long raplAt; private String raplPath;
    HardwareMonitor(Context c){context=c.getApplicationContext();}
    static String read(File f){try(BufferedReader r=new BufferedReader(new FileReader(f))){String s=r.readLine();return s==null?null:s.trim();}catch(Exception e){return null;}}
    static Long number(String s){try{return s==null?null:Long.parseLong(s.trim());}catch(Exception e){return null;}}
    static File[] files(File d){File[] a=d.listFiles();if(a==null)return new File[0];Arrays.sort(a,Comparator.comparing(File::getName));return a;}
    static String language(Context c){return c.getString(R.string.resolved_language);}
    static String localizeNumber(Context c,String str){return language(c).equals("de")?str:str.replace(',', '.');}
    static String fmt(double v,int decimals,String unit){return String.format(Locale.GERMANY,"%."+decimals+"f%s",v,unit);}
    static Long thermal(String text){Long n=number(text);return n!=null&&n>=-10000&&n<=130000?n:null;}
    static boolean cpuZone(String s){if(s==null)return false;s=s.toLowerCase(Locale.ROOT);return s.equals("x86_pkg_temp")||s.equals("cpu-thermal")||s.equals("cpu_thermal")||s.equals("cpu")||s.startsWith("cpu_package");}
    /** "cpu" for the processor's own temperature, "core" for the next best, null for anything else. Intel: coretemp, AMD: k10temp. */
    static String cpuSensor(String chip,String label){
        if(chip==null||label==null)return null;
        if(chip.equals("coretemp"))return label.toLowerCase(Locale.ROOT).startsWith("package")?"cpu":label.startsWith("Core")?"core":null;
        if(chip.equals("k10temp"))return label.equals("Tdie")?"cpu":label.equals("Tctl")?"core":null;
        return null;
    }
    static final class Sensors {Long cpu,fan,ssd,energy,energyMax;String energyPath,fanSource;}
    static Sensors localSensors(){
        Sensors s=new Sensors();Long coreMax=null;
        for(File d:files(new File("/sys/class/hwmon"))){
            String name=read(new File(d,"name"));
            for(File f:files(d)){
                String n=f.getName();
                if(n.matches("fan[0-9]+_input")){
                    Long v=number(read(f));if(v!=null&&v>=0&&v<100000&&(s.fan==null||v>s.fan)){
                        s.fan=v;
                        String label=read(new File(d,n.replace("_input","_label")));
                        s.fanSource=(name==null?"hwmon":name)+" · "+d.getName()+"/"+n+(label==null||label.isEmpty()?"":" · "+label);
                    }
                }
                if(!n.matches("temp[0-9]+_input"))continue;
                String label=read(new File(d,n.replace("_input","_label"))); Long v=thermal(read(f));
                if(v==null)continue;
                String kind=cpuSensor(name,label);
                if("cpu".equals(kind))s.cpu=s.cpu==null?v:Math.max(s.cpu,v);
                else if("core".equals(kind))coreMax=coreMax==null?v:Math.max(coreMax,v);
                else if("nvme".equals(name)&&(label==null||label.equalsIgnoreCase("Composite")))s.ssd=s.ssd==null?v:Math.max(s.ssd,v);
            }
        }
        if(s.cpu==null){for(File d:files(new File("/sys/class/thermal"))){if(d.getName().startsWith("thermal_zone")&&cpuZone(read(new File(d,"type")))){Long v=thermal(read(new File(d,"temp")));if(v!=null)s.cpu=s.cpu==null?v:Math.max(s.cpu,v);}}}
        if(s.cpu==null)s.cpu=coreMax;
        for(File d:files(new File("/sys/class/powercap"))){if(d.getName().matches("intel-rapl:[0-9]+")){
            String name=read(new File(d,"name"));Long e=number(read(new File(d,"energy_uj")));
            if(name!=null&&name.startsWith("package-")&&e!=null&&e>=0){s.energy=e;s.energyMax=number(read(new File(d,"max_energy_range_uj")));s.energyPath=d.getName();break;}
        }}
        return s;
    }
    private Double idleLoad(long now){
        Map<String,Long> current=new TreeMap<>();
        for(File d:files(CPU)){
            if(!CORE.matcher(d.getName()).matches())continue;
            if("0".equals(read(new File(d,"online"))))continue;
            long sum=0;boolean any=false;
            for(File st:files(new File(d,"cpuidle"))){if(!st.getName().matches("state[0-9]+"))continue;Long t=number(read(new File(st,"time")));if(t==null||t<0){any=false;break;}any=true;sum+=t;}
            if(!any){previousIdle=null;return null;}current.put(d.getName(),sum);
        }
        Map<String,Long> p=previousIdle;long dt=now-previousAt;previousIdle=current;previousAt=now;
        if(p==null||current.isEmpty()||!p.keySet().equals(current.keySet())||dt<250000||dt>20000000)return null;
        double idle=0;for(String c:current.keySet()){long delta=current.get(c)-p.get(c);if(delta<0)return null;idle+=delta;}
        double fraction=idle/(dt*(double)current.size());
        // Missing/lagging residency cannot honestly be reported as a real workload.
        if(fraction<=0||fraction>1.10)return null;
        return 100.0*(1.0-Math.min(1.0,fraction));
    }
    private static final String ROOT_READ =
        "if [ -r /proc/stat ]; then IFS= read -r line < /proc/stat; printf 'stat=%s\\n' \"$line\"; fi\n" +
        "for d in /sys/class/hwmon/hwmon*; do\n" +
        "  [ -d \"$d\" ] || continue; name=$(cat \"$d/name\" 2>/dev/null)\n" +
        "  for f in \"$d\"/temp*_input; do\n" +
        "    [ -r \"$f\" ] || continue; v=$(cat \"$f\" 2>/dev/null); label=$(cat \"${f%_input}_label\" 2>/dev/null)\n" +
        "    case \"$name:$label\" in coretemp:Package*|k10temp:Tdie) printf 'cpu=%s\\n' \"$v\";; coretemp:Core*|k10temp:Tctl) printf 'core=%s\\n' \"$v\";; nvme:Composite|nvme:) printf 'ssd=%s\\n' \"$v\";; esac\n" +
        "  done\n" +
        "  for f in \"$d\"/fan*_input; do [ -r \"$f\" ] && printf 'fan=%s\\n' \"$(cat \"$f\" 2>/dev/null)\"; done\n" +
        "done\n" +
        "for d in /sys/class/thermal/thermal_zone*; do\n" +
        "  [ -r \"$d/type\" ] || continue; name=$(cat \"$d/type\" 2>/dev/null)\n" +
        "  case \"$name\" in x86_pkg_temp|cpu-thermal|cpu_thermal|cpu|cpu_package*) printf 'zone=%s\\n' \"$(cat \"$d/temp\" 2>/dev/null)\";; esac\n" +
        "done\n" +
        "for d in /sys/class/powercap/intel-rapl:*; do\n" +
        "  [ -r \"$d/name\" ] || continue; name=$(cat \"$d/name\" 2>/dev/null)\n" +
        "  case \"$name\" in package-*) printf 'energy=%s\\nmaxenergy=%s\\nrapl=%s\\n' \"$(cat \"$d/energy_uj\" 2>/dev/null)\" \"$(cat \"$d/max_energy_range_uj\" 2>/dev/null)\" \"${d##*/}\"; break;; esac\n" +
        "done\n" +
        "for d in /sys/devices/system/cpu/cpu[0-9]*; do\n" +
        "  [ -d \"$d/cpufreq\" ] || continue; [ \"$(cat \"$d/online\" 2>/dev/null)\" = 0 ] && continue\n" +
        "  [ -r \"$d/cpufreq/scaling_cur_freq\" ] && printf 'clock=%s\\n' \"$(cat \"$d/cpufreq/scaling_cur_freq\" 2>/dev/null)\"\n" +
        "done\n" +
        "exit 0\n";
    // Fixed scripts, no write, no passed user paths. A short timeout limits any denied or stalled root call.
    private static String runRoot(String command,int seconds){
        java.lang.Process p=null;try{
            p=new ProcessBuilder("su","-c",command).redirectErrorStream(true).start();
            if(!p.waitFor(seconds,TimeUnit.SECONDS)){p.destroyForcibly();return null;}
            if(p.exitValue()!=0)return null;
            try(InputStream in=p.getInputStream()){ByteArrayOutputStream o=new ByteArrayOutputStream();byte[] b=new byte[2048];int n;while((n=in.read(b))>0){o.write(b,0,n);if(o.size()>65536)return null;}return o.toString("UTF-8");}
        }catch(Exception e){return null;}finally{if(p!=null)p.destroy();}
    }
    static boolean testRoot(){String r=runRoot("id -u",25);return r!=null&&r.trim().equals("0");}
    private static Map<String,String> rootData(){String out=runRoot(ROOT_READ,3);if(out==null)return null;Map<String,String> m=new HashMap<>();
        for(String line:out.split("\\r?\\n")){int eq=line.indexOf('=');if(eq<1)continue;String k=line.substring(0,eq),v=line.substring(eq+1);if("clock".equals(k)){Long n=number(v);if(ClockMath.valid(n))m.merge("clock_list",Long.toString(n),(a,b)->a+","+b);continue;}if(Arrays.asList("cpu","zone","core","ssd","fan").contains(k)){Long a=number(m.get(k)),b=number(v);if(b!=null&&(a==null||b>a))m.put(k,v);}else m.put(k,v);}
        return m;
    }
    private static String temp(Long n){return n==null?null:fmt(n/1000.0,0,"°C");}
    Sample sample(boolean root){
        Sample s=new Sample();s.languageTag=language(context);long now=SystemClock.elapsedRealtimeNanos()/1000;
        String stat=read(new File("/proc/stat")); Sensors local=localSensors();ClockMonitor.Reading clock=ClockMonitor.sample();
        Map<String,String> r=null;
        boolean rootNeeded=stat==null||local.cpu==null||local.fan==null||local.ssd==null||local.energy==null||clock==null;
        if(root&&rootNeeded&&SystemClock.elapsedRealtime()>=rootRetryAt){r=rootData();if(r==null||r.isEmpty())rootRetryAt=SystemClock.elapsedRealtime()+60000;}
        if(r==null)r=Collections.emptyMap();
        String cpuSource="/proc/stat";if(stat==null&&r.get("stat")!=null){stat=r.get("stat");cpuSource="/proc/stat · Root";}
        long[] counters=CpuMath.parse(stat);Double usage=cpuMath.update(counters);
        if(counters==null){usage=idleLoad(now);cpuSource=context.getString(R.string.estimate);}else previousIdle=null;
        if(usage!=null)s.put(1,fmt(usage,0,"%"),cpuSource);
        else s.sources[1]=counters!=null?context.getString(R.string.first_sample):context.getString(R.string.unreliable);
        Long t=local.cpu;String tSrc=context.getString(R.string.temp_sysfs);if(t==null){t=thermal(r.get("cpu"));if(t==null)t=thermal(r.get("zone"));if(t==null)t=thermal(r.get("core"));tSrc=context.getString(R.string.temp_root);}s.put(0,temp(t),tSrc);
                if(clock==null)clock=ClockMonitor.fromRoot(r.get("clock_list"));
        if(clock!=null){
            String mode=Prefs.clockMode(Prefs.get(context));
            s.put(2,fmt(clock.stats.select(mode)/1000000.0,2," GHz"),clock.description(context,mode));
        }
        ActivityManager am=context.getSystemService(ActivityManager.class);if(am!=null){ActivityManager.MemoryInfo mi=new ActivityManager.MemoryInfo();am.getMemoryInfo(mi);if(mi.totalMem>0&&mi.availMem>=0&&mi.availMem<=mi.totalMem)s.put(3,fmt(100.0*(mi.totalMem-mi.availMem)/mi.totalMem,0,"%"),localizeNumber(context,fmt((mi.totalMem-mi.availMem)/1073741824.0,1," GiB")+" / "+fmt(mi.totalMem/1073741824.0,1," GiB")));}
        Intent b=context.registerReceiver(null,new IntentFilter(Intent.ACTION_BATTERY_CHANGED));BatteryManager bm=context.getSystemService(BatteryManager.class);
        if(b!=null){int voltage=b.getIntExtra(BatteryManager.EXTRA_VOLTAGE,-1),level=b.getIntExtra(BatteryManager.EXTRA_LEVEL,-1),scale=b.getIntExtra(BatteryManager.EXTRA_SCALE,-1),bt=b.getIntExtra(BatteryManager.EXTRA_TEMPERATURE,Integer.MIN_VALUE);
            if(level>=0&&scale>0)s.put(9,fmt(100.0*level/scale,0,"%"),"Android BatteryManager");
            if(bt>-1000&&bt<1500&&bt!=0)s.put(8,fmt(bt/10.0,0,"°C"),context.getString(R.string.battery_sensor));
            if(bm!=null&&voltage>0){long current=bm.getLongProperty(BatteryManager.BATTERY_PROPERTY_CURRENT_NOW);if(current!=Long.MIN_VALUE&&Math.abs((double)current)<50000000){double power=current/1000000.0*voltage/1000.0;int status=b.getIntExtra(BatteryManager.EXTRA_STATUS,BatteryManager.BATTERY_STATUS_UNKNOWN);if(status==BatteryManager.BATTERY_STATUS_CHARGING)power=Math.abs(power);else if(status==BatteryManager.BATTERY_STATUS_DISCHARGING)power=-Math.abs(power);if(current!=0||status==BatteryManager.BATTERY_STATUS_FULL||status==BatteryManager.BATTERY_STATUS_NOT_CHARGING)s.put(4,fmt(power,1," W"),context.getString(R.string.battery_power_info));}}
        }
        Long f=local.fan;String fSrc=local.fanSource==null?"hwmon":local.fanSource;if(f==null){f=number(r.get("fan"));fSrc="hwmon · Root";}if(f!=null&&f>=0&&f<100000)s.put(6,f+" rpm",fSrc);
        Long nv=local.ssd;String nSrc="NVMe · hwmon";if(nv==null){nv=thermal(r.get("ssd"));nSrc+=" · Root";}s.put(7,temp(nv),nSrc);
        Long e=local.energy,eMax=local.energyMax;String ep=local.energyPath,eSrc="Intel RAPL";if(e==null){e=number(r.get("energy"));eMax=number(r.get("maxenergy"));ep=r.get("rapl");eSrc+=" · Root";}
        if(e!=null&&e>=0&&ep!=null){if(raplLast!=null&&ep.equals(raplPath)&&now-raplAt>=250000&&now-raplAt<=20000000){long de=e-raplLast;if(de<0&&eMax!=null&&eMax>0)de+=eMax;double w=de/(double)(now-raplAt);if(de>=0&&w>=0&&w<=300)s.put(5,fmt(w,1," W"),eSrc+context.getString(R.string.interval_mean));}raplLast=e;raplAt=now;raplPath=ep;}else raplLast=null;
        try{gpuMonitor.sample(context,s);}catch(RuntimeException denied){s.sources[Prefs.GPU]=context.getString(R.string.gpu_unavailable);}
        return s;
    }
    void reset(){cpuMath.reset();previousIdle=null;raplLast=null;gpuMonitor.reset();}
}
