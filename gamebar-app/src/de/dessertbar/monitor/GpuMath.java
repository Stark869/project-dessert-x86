package de.dessertbar.monitor;
/** Helpers for real driver percentages and the explicitly labelled RC6 activity approximation. */
public final class GpuMath {
    private GpuMath(){}
    public static Double direct(String raw){
        if(raw==null)return null;
        try{double v=Double.parseDouble(raw.trim());return Double.isFinite(v)&&v>=0&&v<=100?v:null;}
        catch(NumberFormatException e){return null;}
    }
    public static Double outsideRc6(long previousMs,long currentMs,long intervalMs){
        if(previousMs<0||currentMs<previousMs||intervalMs<250||intervalMs>20000)return null;
        long idleMs=currentMs-previousMs;
        // A small tolerance permits counter millisecond rounding and sampling skew only.
        if(idleMs>intervalMs+Math.max(3,intervalMs/100))return null;
        return 100.0*(1.0-Math.min(1.0,idleMs/(double)intervalMs));
    }
}
