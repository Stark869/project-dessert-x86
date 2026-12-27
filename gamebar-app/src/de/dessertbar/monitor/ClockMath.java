package de.dessertbar.monitor;

import java.util.Collection;
import java.util.Set;
import java.util.TreeSet;

/** CPU frequency statistics over readable snapshots, expressed in kHz. */
public final class ClockMath {
    private ClockMath(){}
    public static boolean valid(Long n){return n!=null&&n>0&&n<20000000;}
    public static final class Stats {
        public final long min,max;
        public final double mean;
        public final int count;
        private Stats(long min,long max,double mean,int count){this.min=min;this.max=max;this.mean=mean;this.count=count;}
        public double select(String mode){return "min".equals(mode)?min:"max".equals(mode)?max:mean;}
    }
    public static Stats summarize(Collection<Long> values){
        long sum=0,min=Long.MAX_VALUE,max=0;int count=0;
        for(Long v:values)if(valid(v)){sum+=v;min=Math.min(min,v);max=Math.max(max,v);count++;}
        return count==0?null:new Stats(min,max,sum/(double)count,count);
    }
    /** Linux CPU lists can use spaces, comma-separated IDs and inclusive ranges. */
    public static Set<Integer> cpuIds(String raw){
        Set<Integer> out=new TreeSet<>();
        if(raw==null||raw.trim().isEmpty())return out;
        try{
            for(String token:raw.trim().split("[,\\s]+")){
                String[] range=token.split("-",-1);
                if(range.length<1||range.length>2)return new TreeSet<>();
                int first=Integer.parseInt(range[0]),last=range.length==2?Integer.parseInt(range[1]):first;
                if(first<0||last<first||last>4095)return new TreeSet<>();
                for(int n=first;n<=last;n++)out.add(n);
            }
        }catch(NumberFormatException e){return new TreeSet<>();}
        return out;
    }
}
