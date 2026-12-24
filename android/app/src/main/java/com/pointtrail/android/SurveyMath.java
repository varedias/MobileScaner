package com.pointtrail.android;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Random;

/** Survey operations in the segment's local metric frame. */
final class SurveyMath {
    record Point(double x,double y,double z) {}
    record Distance(double length,double horizontal,double rise) {}
    record Volume(double cubicMeters,double area,double coveredArea,long points) {
        double coverage(){return coveredArea/area;}
    }
    record Sample(double station,double z) {}
    record Profile(double length,double width,long count,double minZ,double maxZ,List<Sample> samples) {}

    interface Sink {void point(float x,float y,float z);}
    interface Source {void scan(Sink sink)throws IOException;}

    static final int MAX_VERTICES=32;
    static final int PROFILE_SAMPLES=6000;
    private static final int MAX_CELLS=60000;
    private static final double EPS=1e-8;

    static Distance distance(Point a,Point b){
        double horizontal=Math.hypot(b.x-a.x,b.y-a.y),rise=b.z-a.z;
        return new Distance(Math.hypot(horizontal,rise),horizontal,rise);
    }

    /** Reads a fixed native map in bounded pages, independent of display sampling. */
    static Source map(long session,long revision,long sequence,long count){
        return sink->readMap(session,revision,sequence,count,(x,y,z,index)->sink.point(x,y,z));
    }
    interface IndexedSink {void point(float x,float y,float z,long index);}
    static void readMap(long session,long revision,long sequence,long count,IndexedSink sink)throws IOException {
        readMap(session,revision,sequence,count,count,sink);
    }
    static void readMap(long session,long revision,long sequence,long count,long end,IndexedSink sink)throws IOException {
        ByteBuffer buffer=ByteBuffer.allocateDirect(PreviewRepository.CHUNK_POINTS*16).order(ByteOrder.nativeOrder());
        for(long offset=0;offset<end;){
            if(Thread.currentThread().isInterrupted())throw new IOException("已取消");
            long[] h=NativeBridge.readPreviewChunk(buffer,session,revision,offset);
            if(h==null||h.length!=6||h[0]!=session||h[1]!=sequence||h[3]!=revision||h[4]!=offset||
                    h[2]<=0||h[2]>PreviewRepository.CHUNK_POINTS||h[2]>count-offset||h[5]!=count)
                throw new IOException("点云版本已变化或读取失败，请重新打开分段");
            for(int p=0;p<h[2]&&offset+p<end;p++){
                int i=p*16;
                sink.point(buffer.getFloat(i),buffer.getFloat(i+4),buffer.getFloat(i+8),offset+p);
            }
            offset+=h[2];
        }
    }

    static double area(List<Point> polygon){return new Footprint(polygon).area;}

    static Volume volume(List<Point> polygon,double base,double grid,Double ceiling,Source source)throws IOException {
        if(!Double.isFinite(base)||!Double.isFinite(grid)||grid<.02||grid>20||
                ceiling!=null&&(!Double.isFinite(ceiling)||ceiling<=base))
            throw new IllegalArgumentException("上限 Z 必须高于基准面，格网应在 0.02 至 20 m 之间");
        Footprint footprint=new Footprint(polygon);
        double columns=Math.ceil((footprint.maxX-footprint.minX)/grid);
        double rows=Math.ceil((footprint.maxY-footprint.minY)/grid);
        if(columns*rows>MAX_CELLS)throw new IllegalArgumentException("范围较大，请增大格网或缩小边界");
        int nx=(int)columns,ny=(int)rows;
        double[] highest=new double[nx*ny];
        Arrays.fill(highest,Double.NEGATIVE_INFINITY);
        long[] points={0};
        source.scan((x,y,z)->{
            if(!Float.isFinite(z)||ceiling!=null&&z>ceiling||x<footprint.minX||x>footprint.maxX||
                    y<footprint.minY||y>footprint.maxY||!footprint.contains(x,y))return;
            int ix=Math.min(nx-1,(int)((x-footprint.minX)/grid)),iy=Math.min(ny-1,(int)((y-footprint.minY)/grid));
            int index=iy*nx+ix;
            highest[index]=Math.max(highest[index],z);
            ++points[0];
        });
        double volume=0,covered=0;
        double[] x=new double[MAX_VERTICES*16],y=x.clone(),sx=x.clone(),sy=x.clone();
        for(int iy=0;iy<ny;iy++)for(int ix=0;ix<nx;ix++){
            double z=highest[iy*nx+ix];
            if(!Double.isFinite(z))continue;
            double x0=footprint.minX+ix*grid,y0=footprint.minY+iy*grid;
            for(int i=0;i<polygon.size();i++){x[i]=polygon.get(i).x-x0;y[i]=polygon.get(i).y-y0;}
            int n=clip(x,y,polygon.size(),sx,sy,0,0,true);
            n=clip(sx,sy,n,x,y,0,grid,false);
            n=clip(x,y,n,sx,sy,1,0,true);
            n=clip(sx,sy,n,x,y,1,grid,false);
            double cell=Math.abs(shoelace(x,y,n))*.5;
            covered+=cell;
            volume+=cell*Math.max(0,z-base);
        }
        return new Volume(volume,footprint.area,Math.min(footprint.area,covered),points[0]);
    }

    static Profile profile(Point a,Point b,double width,Source source)throws IOException {
        double length=distance(a,b).horizontal;
        if(length<.03||!Double.isFinite(width)||width<.02||width>20)
            throw new IllegalArgumentException("剖面线至少 3 cm，切片宽度应在 0.02 至 20 m 之间");
        double dx=(b.x-a.x)/length,dy=(b.y-a.y)/length;
        List<Sample> samples=new ArrayList<>();
        long[] count={0};
        double[] range={Double.POSITIVE_INFINITY,Double.NEGATIVE_INFINITY};
        Random random=new Random(1);
        source.scan((x,y,z)->{
            if(!Float.isFinite(z))return;
            double rx=x-a.x,ry=y-a.y,station=rx*dx+ry*dy;
            if(station < -EPS || station > length+EPS || Math.abs(rx*dy-ry*dx)>width*.5+EPS)return;
            range[0]=Math.min(range[0],z);range[1]=Math.max(range[1],z);
            long size=++count[0];
            long index=size<=PROFILE_SAMPLES?size-1:Math.floorMod(random.nextLong(),size);
            if(index>=PROFILE_SAMPLES)return;
            Sample sample=new Sample(Math.max(0,Math.min(length,station)),z);
            if(index==samples.size())samples.add(sample);else samples.set((int)index,sample);
        });
        return new Profile(length,width,count[0],count[0]==0?0:range[0],count[0]==0?0:range[1],samples);
    }

    private static final class Footprint {
        final List<Point> points;
        final double minX,minY,maxX,maxY,area;
        Footprint(List<Point> points){
            int n=points.size();
            if(n<3||n>MAX_VERTICES)throw new IllegalArgumentException("请选择 3 至 32 个边界点");
            this.points=points;
            double loX=Double.POSITIVE_INFINITY,loY=loX,hiX=-loX,hiY=-loX;
            double[] x=new double[n],y=new double[n];
            Point origin=points.get(0);
            for(int i=0;i<n;i++){
                Point p=points.get(i),q=points.get((i+1)%n);
                if(distance(p,q).horizontal<.001)throw new IllegalArgumentException("相邻边界点过近，请撤销后重选");
                loX=Math.min(loX,p.x);hiX=Math.max(hiX,p.x);loY=Math.min(loY,p.y);hiY=Math.max(hiY,p.y);
                x[i]=p.x-origin.x;y[i]=p.y-origin.y;
                for(int j=i+2;j<n;j++){
                    if(i==0&&j==n-1)continue;
                    if(intersects(p,q,points.get(j),points.get((j+1)%n)))
                        throw new IllegalArgumentException("边界自交，请沿边界依次选点");
                }
            }
            minX=loX;maxX=hiX;minY=loY;maxY=hiY;
            area=Math.abs(shoelace(x,y,n))*.5;
            if(!Double.isFinite(area)||area<.0001)throw new IllegalArgumentException("边界围成的面积过小");
        }
        boolean contains(double x,double y){
            boolean inside=false;
            for(int i=0,j=points.size()-1;i<points.size();j=i++){
                Point a=points.get(j),b=points.get(i);
                if(onSegment(a,b,x,y))return true;
                if((a.y>y)!=(b.y>y)&&x<(b.x-a.x)*(y-a.y)/(b.y-a.y)+a.x)inside=!inside;
            }
            return inside;
        }
    }
    private static double cross(Point a,Point b,double x,double y){return (b.x-a.x)*(y-a.y)-(b.y-a.y)*(x-a.x);}
    private static boolean onSegment(Point a,Point b,double x,double y){
        return x>=Math.min(a.x,b.x)-EPS&&x<=Math.max(a.x,b.x)+EPS&&
                y>=Math.min(a.y,b.y)-EPS&&y<=Math.max(a.y,b.y)+EPS&&Math.abs(cross(a,b,x,y))<=EPS;
    }
    private static boolean intersects(Point a,Point b,Point c,Point d){
        double abC=cross(a,b,c.x,c.y),abD=cross(a,b,d.x,d.y);
        double cdA=cross(c,d,a.x,a.y),cdB=cross(c,d,b.x,b.y);
        return abC*abD<0&&cdA*cdB<0||onSegment(a,b,c.x,c.y)||onSegment(a,b,d.x,d.y)||
                onSegment(c,d,a.x,a.y)||onSegment(c,d,b.x,b.y);
    }
    private static double shoelace(double[] x,double[] y,int n){
        double sum=0;
        for(int i=0,j=n-1;i<n;j=i++)sum+=x[j]*y[i]-x[i]*y[j];
        return sum;
    }
    private static int clip(double[] x,double[] y,int n,double[] ox,double[] oy,int axis,double edge,boolean lower){
        int m=0;
        double[] v=axis==0?x:y;
        for(int i=0,j=n-1;i<n;j=i++){
            boolean inside=lower?v[i]>=edge:v[i]<=edge,previous=lower?v[j]>=edge:v[j]<=edge;
            if(inside!=previous){
                double fraction=(edge-v[j])/(v[i]-v[j]);
                ox[m]=x[j]+fraction*(x[i]-x[j]);oy[m++]=y[j]+fraction*(y[i]-y[j]);
            }
            if(inside){ox[m]=x[i];oy[m++]=y[i];}
        }
        return m;
    }
}
