package com.pointtrail.android;

import java.io.IOException;

/** The transform and sampling rules from one displayed frame. */
final class SurveyCamera {
    final long session,revision,sequence,count,visibleCount;
    final boolean visible;
    final float[] matrix;
    final Object poseToken;
    final VisualSettings settings;
    final int viewWidth,viewHeight;
    final boolean navigating;
    private final int stride;
    private final boolean clip;
    private final float clipMin,clipMax;

    SurveyCamera(long session,long revision,long sequence,long count,long visibleCount,
                 float[] matrix,VisualSettings settings,int stride,Object poseToken,int viewWidth,int viewHeight,boolean navigating){
        this.session=session;this.revision=revision;this.sequence=sequence;
        this.count=count;this.visibleCount=visibleCount;this.matrix=matrix.clone();this.stride=stride;
        this.poseToken=poseToken;this.settings=settings;this.viewWidth=viewWidth;this.viewHeight=viewHeight;this.navigating=navigating;
        visible=settings.visible&&settings.alpha>0;
        clip=settings.clip;clipMin=settings.clipMin;clipMax=settings.clipMax;
    }

    // x/y in view pixels, depth in clip coordinates. No allocation per point.
    boolean project(double x,double y,double z,int width,int height,float[] result){
        float[] m=matrix;
        double w=m[3]*x+m[7]*y+m[11]*z+m[15];
        if(!(w>0)||!Double.isFinite(w))return false;
        double u=(m[0]*x+m[4]*y+m[8]*z+m[12])/w;
        double v=(m[1]*x+m[5]*y+m[9]*z+m[13])/w;
        double depth=(m[2]*x+m[6]*y+m[10]*z+m[14])/w;
        if(!(Math.abs(u)<=1&&Math.abs(v)<=1&&Math.abs(depth)<=1))return false;
        result[0]=(float)((1+u)*width*.5);result[1]=(float)((1-v)*height*.5);result[2]=(float)depth;
        return true;
    }

    SurveyMath.Point pick(float px,float py,int width,int height,float radius,float foregroundRadius)throws IOException {
        if(!visible||visibleCount==0)return null;
        class Closest implements SurveyMath.IndexedSink {
            final float[] projected=new float[3];
            float best=radius*radius,depth=Float.POSITIVE_INFINITY;
            final float near=foregroundRadius*foregroundRadius;
            SurveyMath.Point point;
            public void point(float x,float y,float z,long index){
                if(index%stride!=0||clip&&(z<clipMin||z>clipMax)||
                        !project(x,y,z,width,height,projected))return;
                float dx=projected[0]-px,dy=projected[1]-py,d=dx*dx+dy*dy;
                boolean better=d<=near&&best<=near?projected[2]<depth:d<best;
                if(!better)return;
                point=new SurveyMath.Point(x,y,z);best=d;depth=projected[2];
            }
        }
        Closest closest=new Closest();
        SurveyMath.readMap(session,revision,sequence,count,visibleCount,closest);
        return closest.point;
    }

    SurveyMath.Source source(){return SurveyMath.map(session,revision,sequence,count);}
}
