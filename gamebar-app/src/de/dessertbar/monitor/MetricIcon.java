package de.dessertbar.monitor;

import android.graphics.Canvas;
import android.graphics.ColorFilter;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.PixelFormat;
import android.graphics.Rect;
import android.graphics.drawable.Drawable;

/** Small original line icons, rendered in the same colour as their accompanying hardware value. */
final class MetricIcon extends Drawable {
    private final int index;
    private final Paint p=new Paint(Paint.ANTI_ALIAS_FLAG);
    private MetricIcon(int i,int color){
        index=i;p.setColor(color);p.setStyle(Paint.Style.STROKE);p.setStrokeWidth(1.8f);p.setStrokeCap(Paint.Cap.ROUND);p.setStrokeJoin(Paint.Join.ROUND);
    }
    static Drawable create(int i,int px,int color){
        MetricIcon d=new MetricIcon(i,color);d.setBounds(0,0,px,px);return d;
    }
    private void line(Canvas c,float x,float y,float a,float b){c.drawLine(x,y,a,b,p);}
    private void path(Canvas c,float... xy){Path a=new Path();a.moveTo(xy[0],xy[1]);for(int i=2;i<xy.length;i+=2)a.lineTo(xy[i],xy[i+1]);c.drawPath(a,p);}
    private void rect(Canvas c,float l,float t,float r,float b,float radius){c.drawRoundRect(l,t,r,b,radius,radius,p);}
    private void circle(Canvas c,float x,float y,float r){c.drawCircle(x,y,r,p);}
    private void thermometer(Canvas c){
        rect(c,10,3,14,16,2);line(c,12,8,12,17);circle(c,12,18,3);
        line(c,16,6,18,6);line(c,16,10,18,10);
    }
    private void chip(Canvas c){
        rect(c,5,5,19,19,2);rect(c,9,9,15,15,1);
        for(int i=8;i<=16;i+=4){line(c,i,2,i,5);line(c,i,19,i,22);line(c,2,i,5,i);line(c,19,i,22,i);}
    }
    private void battery(Canvas c){rect(c,2,7,20,17,2);line(c,22,10,22,14);}
    private void bolt(Canvas c,float x,float y){path(c,x+1,y,x-3,y+5,x+1,y+5,x-1,y+10,x+4,y+4,x,y+4,x+1,y);}
    @Override public void draw(Canvas c){
        Rect b=getBounds();if(b.isEmpty())return;
        c.save();c.translate(b.left,b.top);c.scale(b.width()/24f,b.height()/24f);
        switch(index){
            case 0: thermometer(c);break;
            case 1: chip(c);break;
            case 2: // clock / frequency gauge
                circle(c,12,12,9);path(c,12,6,12,12,16,14);break;
            case 3: // memory module
                rect(c,2,6,22,17,1.5f);
                for(int i=6;i<=18;i+=6)rect(c,i-2,9,i+2,14,0.5f);
                for(int i=5;i<=19;i+=3)line(c,i,17,i,20);break;
            case 4: battery(c);bolt(c,11,7);break;
            case 5: rect(c,3,3,21,21,3);bolt(c,11,7);break;
            case 6: // fan
                circle(c,12,12,2);
                for(int i=0;i<3;i++){c.save();c.rotate(i*120,12,12);Path a=new Path();a.moveTo(12,10);a.cubicTo(8,3,13,1,16,4);a.cubicTo(20,8,15,10,14,11);c.drawPath(a,p);c.restore();}
                break;
            case 7: // storage
                rect(c,3,5,21,19,3);line(c,6,14,18,14);circle(c,7,16.5f,0.6f);circle(c,11,16.5f,0.6f);break;
            case 8: // battery temperature
                battery(c);line(c,11,9,11,13);circle(c,11,13.5f,1.4f);break;
            case 9: battery(c);line(c,6,12,16,12);break;
            case 10: // graphics adapter
                rect(c,2,5,21,18,2);circle(c,9,11.5f,3.8f);circle(c,9,11.5f,1);
                line(c,15,9,18,9);line(c,15,12,18,12);line(c,5,18,5,21);line(c,8,18,8,21);line(c,11,18,11,21);break;
            default: circle(c,12,12,7);break;
        }
        c.restore();
    }
    @Override public void setAlpha(int alpha){p.setAlpha(alpha);invalidateSelf();}
    @Override public void setColorFilter(ColorFilter filter){p.setColorFilter(filter);invalidateSelf();}
    @Override public int getOpacity(){return PixelFormat.TRANSLUCENT;}
}
