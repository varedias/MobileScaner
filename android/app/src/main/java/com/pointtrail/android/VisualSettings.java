package com.pointtrail.android;

import android.content.SharedPreferences;

/** Copy before editing: CloudView publishes one validated snapshot to the GL thread. */
final class VisualSettings {
    static final String PREFS="visualization";
    static final int HEIGHT=0,INTENSITY=1,FLAT=2,X_AXIS=3,Y_AXIS=4;
    boolean visible=true,grid=true,axes=true,legend=true,autoRange=true,invert=false;
    boolean clip=false,orthographic=false;
    boolean trajectory=true,trajectoryMarkers=true;
    int trajectoryColor=0xffffcb66;
    float trajectoryWidth=3;
    static final int[] BUDGETS={25000,50000,100000,500000,1000000,2000000,5000000,0};
    int mode=HEIGHT,palette=0,shape=0,background=0,view=0,budget=0;
    int flatColor=0xff63e6c4;
    float pointSize=3,alpha=1,min=-2,max=6,clipMin=-2,clipMax=6,gridStep=1,gridZ=0;

    VisualSettings(){}
    VisualSettings(VisualSettings s){
        visible=s.visible;grid=s.grid;axes=s.axes;legend=s.legend;autoRange=s.autoRange;
        invert=s.invert;clip=s.clip;orthographic=s.orthographic;mode=s.mode;palette=s.palette;
        shape=s.shape;background=s.background;view=s.view;budget=s.budget;flatColor=s.flatColor;
        pointSize=s.pointSize;alpha=s.alpha;min=s.min;max=s.max;clipMin=s.clipMin;
        clipMax=s.clipMax;gridStep=s.gridStep;gridZ=s.gridZ;
        trajectory=s.trajectory;trajectoryMarkers=s.trajectoryMarkers;
        trajectoryColor=s.trajectoryColor;trajectoryWidth=s.trajectoryWidth;
    }
    VisualSettings validated(){
        VisualSettings s=new VisualSettings(this);
        s.mode=Math.max(0,Math.min(4,mode));s.palette=Math.max(0,Math.min(2,palette));
        s.shape=shape==1?1:0;s.background=Math.max(0,Math.min(3,background));s.view=Math.max(0,Math.min(3,view));
        s.pointSize=bound(pointSize,1,12,3);s.alpha=bound(alpha,0,1,1);
        s.min=bound(min,-10000,10000,-2);s.max=bound(max,-10000,10000,6);
        if(s.max<=s.min){s.min=-2;s.max=6;}
        s.clipMin=bound(clipMin,-10000,10000,-2);s.clipMax=bound(clipMax,-10000,10000,6);
        if(s.clipMax<=s.clipMin){s.clipMin=-2;s.clipMax=6;}
        s.gridStep=bound(gridStep,.1f,20,1);s.gridZ=bound(gridZ,-10000,10000,0);
        s.trajectoryWidth=bound(trajectoryWidth,1,8,3);
        s.trajectoryColor=0xff000000|(trajectoryColor&0xffffff);
        s.budget=0;for(int valid:BUDGETS)if(budget==valid)s.budget=valid;
        s.flatColor=0xff000000|(flatColor&0xffffff);return s;
    }
    private static float bound(float v,float low,float high,float fallback){return Float.isFinite(v)?Math.max(low,Math.min(high,v)):fallback;}
    static VisualSettings load(SharedPreferences p){
        VisualSettings s=new VisualSettings();
        s.visible=p.getBoolean("visible",true);s.grid=p.getBoolean("grid",true);s.axes=p.getBoolean("axes",true);
        s.legend=p.getBoolean("legend",true);s.autoRange=p.getBoolean("autoRange",true);s.invert=p.getBoolean("invert",false);
        s.clip=p.getBoolean("clip",false);s.orthographic=p.getBoolean("ortho",false);
        s.trajectory=p.getBoolean("trajectory_visible",true);s.trajectoryMarkers=p.getBoolean("trajectory_markers",true);
        s.trajectoryColor=p.getInt("trajectory_color",0xffffcb66);s.trajectoryWidth=p.getFloat("trajectory_width",3);
        s.mode=p.getInt("mode",0);s.palette=p.getInt("palette",0);s.shape=p.getInt("shape",0);
        s.background=p.getInt("background",0);s.view=p.getInt("view",0);s.budget=p.getInt("map_budget",0);
        s.flatColor=p.getInt("flatColor",0xff63e6c4);s.pointSize=p.getFloat("pointSize",3);s.alpha=p.getFloat("alpha",1);
        s.min=p.getFloat("min",-2);s.max=p.getFloat("max",6);s.clipMin=p.getFloat("clipMin",-2);
        s.clipMax=p.getFloat("clipMax",6);s.gridStep=p.getFloat("gridStep",1);s.gridZ=p.getFloat("gridZ",0);
        return s.validated();
    }
    void save(SharedPreferences p){
        p.edit().putBoolean("visible",visible).putBoolean("grid",grid).putBoolean("axes",axes)
            .putBoolean("legend",legend).putBoolean("autoRange",autoRange).putBoolean("invert",invert)
            .putBoolean("clip",clip).putBoolean("ortho",orthographic).putInt("mode",mode).putInt("palette",palette)
            .putBoolean("trajectory_visible",trajectory).putBoolean("trajectory_markers",trajectoryMarkers)
            .putInt("trajectory_color",trajectoryColor).putFloat("trajectory_width",trajectoryWidth)
            .putInt("shape",shape).putInt("background",background).putInt("view",view).putInt("map_budget",budget)
            .putInt("flatColor",flatColor).putFloat("pointSize",pointSize).putFloat("alpha",alpha)
            .putFloat("min",min).putFloat("max",max).putFloat("clipMin",clipMin).putFloat("clipMax",clipMax)
            .putFloat("gridStep",gridStep).putFloat("gridZ",gridZ).apply();
    }
    int backgroundColor(){return new int[]{0xff09111a,0xff303030,0xff000000,0xffe3e8ed}[background];}
    String modeName(){return new String[]{"Z 高度","反射强度","单色","X 坐标","Y 坐标"}[mode];}
    String unit(){return mode==INTENSITY?"":" m";}
}
