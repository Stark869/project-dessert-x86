package de.dessertbar.monitor;

/** CPU utilization from Linux counters: guest times are already included in user/nice. */
public final class CpuMath {
    private long[] last;
    public static long[] parse(String line) {
        if(line==null) return null;
        String[] f=line.trim().split("\\s+");
        if(f.length<5 || !f[0].equals("cpu")) return null;
        try {
            long total=0,idle=0;
            for(int i=1;i<Math.min(f.length,9);i++) {
                long n=Long.parseLong(f[i]); if(n<0)return null;
                total+=n; if(i==4||i==5)idle+=n;
            }
            return new long[]{total,idle};
        }catch(NumberFormatException e){return null;}
    }
    public Double update(long[] v) {
        if(v==null){last=null;return null;}
        long[] prev=last; last=v;
        if(prev==null)return null;
        long total=v[0]-prev[0], idle=v[1]-prev[1];
        if(total<=0||idle<0||idle>total)return null;
        return 100.0*(total-idle)/total;
    }
    public void reset(){last=null;}
}
