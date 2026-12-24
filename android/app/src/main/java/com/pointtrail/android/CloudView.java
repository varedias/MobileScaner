package com.pointtrail.android;

import android.content.Context;
import android.opengl.GLES30;
import android.opengl.GLSurfaceView;
import android.opengl.Matrix;
import android.view.MotionEvent;
import android.view.ScaleGestureDetector;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.FloatBuffer;
import java.util.Locale;
import java.util.ArrayList;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.Consumer;
import javax.microedition.khronos.egl.EGLConfig;
import javax.microedition.khronos.opengles.GL10;

/** Renderer-only visualization: filters and display budgets never modify native mapping/export data. */
final class CloudView extends GLSurfaceView implements GLSurfaceView.Renderer {
    private final ArrayList<RenderChunk> chunks=new ArrayList<>();
    private final float[] projection=new float[16],viewMatrix=new float[16],mvp=new float[16];
    private int program,lineProgram,lineVbo,indexVbo,indexStride=-1,width=1,height=1,bufferWidth,bufferHeight,lineCount;
    private volatile long count,total,drawn;
    private long previewRevision=-1;
    private volatile String renderError="";
    private volatile int glGeneration;
    private final PreviewSource source;
    private volatile boolean previewPaused;
    private volatile long previewSession=-1,previewSequence=-1;
    private volatile int frameInterval=100;
    private record Pose(float yaw,float pitch,float distance,float x,float y,float z) {}
    private final AtomicReference<Pose> pose=new AtomicReference<>(new Pose(.6f,.6f,24,0,0,0));
    private float orbitYaw=.6f,orbitPitch=.6f;
    private volatile boolean fitRequested=true;
    private volatile VisualSettings settings;
    private VisualSettings lastBoundsSettings;
    private float rangeMin=-2,rangeMax=6,gridStep=Float.NaN,gridZ=Float.NaN;
    private int gridBackground=-1;
    private volatile String rangeLabel="等待点云";
    private volatile boolean clippedEmpty;
    private float touchX,touchY,downX,downY,centroidX,centroidY;
    private boolean mapTap;
    private volatile boolean navigating;
    Runnable onCameraMove;
    Runnable onMapTap;
    interface SurveyTap {void tap(float x,float y);}
    SurveyTap onSurveyTap;
    interface PinTap {boolean open(float x,float y);}
    PinTap onPinTap;
    private volatile SurveyCamera surveyCamera;
    SurveyCamera surveyCamera(){return surveyCamera;}
    private final SurveyOverlay overlay=new SurveyOverlay();
    private volatile SurveyOverlay.Frame overlayFrame=SurveyOverlay.Frame.EMPTY;
    private final TrajectoryRenderer trajectoryRenderer=new TrajectoryRenderer();
    private volatile TrajectoryRepository trajectory;
    private volatile TrajectoryRepository.Frame trajectoryFrame=TrajectoryRepository.Frame.EMPTY;
    void setTrajectorySource(TrajectoryRepository repository){trajectory=repository;requestRender();}
    TrajectoryRepository.Frame displayedTrajectory(){return trajectoryFrame;}
    String trajectorySummary(){
        TrajectoryRepository.Frame frame=trajectoryFrame;
        return frame.session()==previewSession?frame.status():"等待当前地图的运动轨迹";
    }
    void setSurveyOverlay(SurveyOverlay.Frame frame){overlayFrame=frame;requestRender();}
    boolean isCurrentView(SurveyCamera frame){
        return frame!=null&&frame.poseToken==pose.get()&&frame.settings==settings&&
                frame.viewWidth==getWidth()&&frame.viewHeight==getHeight()&&!navigating&&!frame.navigating;
    }
    private final ScaleGestureDetector scale;
    private final android.os.Handler handler=new android.os.Handler(android.os.Looper.getMainLooper());
    private final Runnable save=()->settings.save(getContext().getSharedPreferences(VisualSettings.PREFS,0));
    private final Runnable refreshFrame=new Runnable(){@Override public void run(){requestRender();handler.postDelayed(this,frameInterval);}};

    CloudView(Context c,PreviewSource source){
        super(c);this.source=source;source.rewind();settings=VisualSettings.load(c.getSharedPreferences(VisualSettings.PREFS,0));setCameraAngles(settings.view);
        setEGLContextClientVersion(3);setRenderer(this);setRenderMode(RENDERMODE_WHEN_DIRTY);
        setContentDescription("三维点云预览，单指旋转，双指缩放");
        scale=new ScaleGestureDetector(c,new ScaleGestureDetector.SimpleOnScaleGestureListener(){
            @Override public boolean onScale(ScaleGestureDetector d){
                float factor=d.getScaleFactor();
                if(Float.isFinite(factor)&&factor>0)
                    pose.updateAndGet(p->new Pose(p.yaw,p.pitch,Math.max(.5f,Math.min(1000000,p.distance/factor)),p.x,p.y,p.z));
                return true;
            }
        });
        scale.setQuickScaleEnabled(false);
    }
    VisualSettings visualSettings(){return new VisualSettings(settings);}
    void updateVisuals(Consumer<VisualSettings> change){VisualSettings next=new VisualSettings(settings);change.accept(next);settings=next.validated();handler.removeCallbacks(save);handler.postDelayed(save,350);requestRender();}
    void restoreVisualDefaults(){settings=new VisualSettings();orbitYaw=orbitPitch=.6f;setCameraAngles(0);fitRequested=true;settings.save(getContext().getSharedPreferences(VisualSettings.PREFS,0));cameraMoved();}
    void setViewPreset(int preset){
        if(settings.view==0&&preset!=0){Pose p=pose.get();orbitYaw=p.yaw;orbitPitch=p.pitch;}
        setCameraAngles(preset);
        updateVisuals(s->{s.view=preset;s.orthographic=preset!=0;});
        cameraMoved();
    }
    private void setCameraAngles(int preset){
        float yaw=preset==3?0:preset==0?orbitYaw:-(float)Math.PI/2;
        float pitch=preset==1?(float)Math.PI/2-.001f:preset==0?orbitPitch:.001f;
        pose.updateAndGet(p->new Pose(yaw,pitch,p.distance,p.x,p.y,p.z));
    }
    void fitVisible(){fitRequested=true;requestRender();}
    // Optional camera action only. Keep full bounds, color scale and every map point intact.
    void focusMainCloud(){
        queueEvent(()->{
            if(count==0||navigating)return;
            Pose p=pose.get();
            VisualSettings s=settings;
            int step=(int)Math.max(1,(count+16383)/16384);
            float[][] xyz=new float[3][(int)((count+step-1)/step)];
            int size=0;
            for(RenderChunk chunk:chunks){
                int first=(int)((step-chunk.offset%step)%step);
                for(int i=first;i<chunk.count;i+=step){
                    int at=16*i;
                    float z=chunk.points.getFloat(at+8);
                    if(s.clip&&(z<s.clipMin||z>s.clipMax))continue;
                    for(int axis=0;axis<3;axis++)xyz[axis][size]=chunk.points.getFloat(at+4*axis);
                    size++;
                }
            }
            if(size<50){fitVisible();return;}
            float[] center=new float[3];
            float radiusSquared=0;
            for(int axis=0;axis<3;axis++){
                float[] values=xyz[axis];
                java.util.Arrays.sort(values,0,size);
                float low=values[size/50],high=values[size-1-size/50];
                center[axis]=(low+high)*.5f;
                radiusSquared+=(high-low)*(high-low)*.25f;
            }
            float distance=fitDistance((float)Math.sqrt(radiusSquared));
            if(!navigating&&settings==s)pose.compareAndSet(p,new Pose(p.yaw,p.pitch,distance,center[0],center[1],center[2]));
        });
        requestRender();
    }
    private float fitDistance(float radius){
        double vertical=Math.toRadians(27.5),horizontal=Math.atan(Math.tan(vertical)*width/height);
        return Math.max(2,Math.min(1000000,(float)(Math.max(.5,radius)*1.08/Math.sin(Math.min(vertical,horizontal)))));
    }
    void centerOrigin(){centerOn(0,0,0);}
    void centerOn(float x,float y,float z){pose.updateAndGet(p->new Pose(p.yaw,p.pitch,p.distance,x,y,z));cameraMoved();}
    void resetCamera(){orbitYaw=orbitPitch=.6f;setCameraAngles(0);setViewPreset(0);fitVisible();}
    void toggleColor(){updateVisuals(s->s.mode=s.mode==VisualSettings.INTENSITY?VisualSettings.HEIGHT:VisualSettings.INTENSITY);}
    boolean isIntensity(){return settings.mode==VisualSettings.INTENSITY;}
    boolean isSoftwareRenderer(){return frameInterval==250;}
    boolean isPreviewPaused(){return previewPaused;}
    void setPreviewPaused(boolean value){previewPaused=value;if(value)source.pause();else source.resume();requestRender();}
    long previewSequence(){return previewSequence;}
    long loadedPoints(){return count;}
    long renderedPoints(){return drawn;}
    long totalPoints(){return total;}
    int glGeneration(){return glGeneration;}
    String colorLegend(){String error=!renderError.isEmpty()?renderError:source.error();if(!error.isEmpty())return error;return colorCaption()+String.format(Locale.ROOT," · 已载入 %,d / %,d 点%s",count,total,settings.budget==0?" · 全部点":" · 全图抽样");}
    String mapLegend(){
        if(!renderError.isEmpty()||!source.error().isEmpty())return colorLegend();
        String caption=colorCaption();
        if(count<total)caption+=String.format(Locale.ROOT,"\n已载入 %,d / %,d 点",count,total);
        else if(settings.budget>0&&drawn>0&&drawn<count)caption+=String.format(Locale.ROOT,"\n抽样显示 %,d 点",drawn);
        return caption;
    }
    private String colorCaption(){VisualSettings s=settings;if(previewPaused)return "预览已暂停";if(!s.visible)return "点云已隐藏";if(s.alpha<=0)return "不透明度为 0% · 点云不可见";if(s.clip&&clippedEmpty)return "裁剪范围内没有点 · 调整 Z 范围";if(s.mode==VisualSettings.FLAT)return String.format(Locale.ROOT,"单色 · #%06X",s.flatColor&0xffffff);return s.modeName()+" · "+rangeLabel+(s.clip?" · 高度裁剪":"");}
    @Override public void onResume(){super.onResume();if(!previewPaused)source.resume();handler.removeCallbacks(refreshFrame);handler.post(refreshFrame);}
    @Override public void onPause(){navigating=false;handler.removeCallbacks(refreshFrame);handler.removeCallbacks(save);source.pause();super.onPause();settings.save(getContext().getSharedPreferences(VisualSettings.PREFS,0));}
    @Override protected void onSizeChanged(int w,int h,int oldw,int oldh){
        super.onSizeChanged(w,h,oldw,oldh);if(w<=0||h<=0)return;float factor=Math.min(1f,720f/Math.min(w,h));
        int bw=Math.max(1,Math.round(w*factor)),bh=Math.max(1,Math.round(h*factor));
        if(bw!=bufferWidth||bh!=bufferHeight){bufferWidth=bw;bufferHeight=bh;getHolder().setFixedSize(bw,bh);}
    }
    private void cameraMoved(){requestRender();if(onCameraMove!=null)onCameraMove.run();}
    private void pan(float dx,float dy){
        if(dx==0&&dy==0)return;
        float screenScale=2*(float)Math.tan(Math.toRadians(27.5))/Math.max(1,getHeight());
        pose.updateAndGet(p->{
            float units=p.distance*screenScale,sy=(float)Math.sin(p.yaw),cy=(float)Math.cos(p.yaw),
                    sp=(float)Math.sin(p.pitch),cp=(float)Math.cos(p.pitch);
            return new Pose(p.yaw,p.pitch,p.distance,p.x+units*(dx*sy-dy*sp*cy),
                    p.y+units*(-dx*cy-dy*sp*sy),p.z+units*dy*cp);
        });
    }
    @Override public boolean onTouchEvent(MotionEvent e){
        int action=e.getActionMasked();
        if(action==MotionEvent.ACTION_DOWN){downX=touchX=e.getX();downY=touchY=e.getY();mapTap=true;navigating=false;}
        int slop=android.view.ViewConfiguration.get(getContext()).getScaledTouchSlop();
        if(e.getPointerCount()>1||Math.abs(e.getX()-downX)>slop||Math.abs(e.getY()-downY)>slop)mapTap=false;
        boolean moved=e.getPointerCount()>1||action==MotionEvent.ACTION_MOVE&&!mapTap;
        if(moved)navigating=true;
        scale.onTouchEvent(e);
        int lifted=action==MotionEvent.ACTION_POINTER_UP?e.getActionIndex():-1;
        int first=lifted==0?1:0,second=lifted==1||lifted==0?2:1;
        int remaining=e.getPointerCount()-(lifted>=0?1:0);
        if(remaining>=2){
            float cx=(e.getX(first)+e.getX(second))*.5f,cy=(e.getY(first)+e.getY(second))*.5f;
            if(action==MotionEvent.ACTION_MOVE)pan(cx-centroidX,cy-centroidY);
            centroidX=cx;centroidY=cy;
        }else if(action==MotionEvent.ACTION_MOVE&&!scale.isInProgress()&&!mapTap){
            float dx=e.getX()-touchX,dy=e.getY()-touchY;
            if(settings.view!=0)pan(dx,dy);
            else pose.updateAndGet(p->new Pose(p.yaw-dx*.008f,Math.max(.001f,Math.min(1.569f,p.pitch+dy*.008f)),
                    p.distance,p.x,p.y,p.z));
        }
        // Use the surviving finger as the next origin so lifting either finger cannot jump the map.
        if(!mapTap||action==MotionEvent.ACTION_DOWN){touchX=e.getX(first);touchY=e.getY(first);}
        if(action==MotionEvent.ACTION_UP||action==MotionEvent.ACTION_CANCEL)navigating=false;
        if(moved||action==MotionEvent.ACTION_CANCEL)cameraMoved();else requestRender();
        if(action==MotionEvent.ACTION_UP&&mapTap){
            if(onSurveyTap!=null)onSurveyTap.tap(e.getX(),e.getY());
            else if(onPinTap==null||!onPinTap.open(e.getX(),e.getY()))performClick();
        }
        return true;
    }
    @Override public boolean performClick(){super.performClick();if(onMapTap!=null)onMapTap.run();return true;}
    private int shader(int type,String source){int id=GLES30.glCreateShader(type);GLES30.glShaderSource(id,source);GLES30.glCompileShader(id);int[] ok={0};GLES30.glGetShaderiv(id,GLES30.GL_COMPILE_STATUS,ok,0);if(ok[0]==0)throw new IllegalStateException(GLES30.glGetShaderInfoLog(id));return id;}
    private int link(String vs,String fs){int v=shader(GLES30.GL_VERTEX_SHADER,vs),f=shader(GLES30.GL_FRAGMENT_SHADER,fs),id=GLES30.glCreateProgram();GLES30.glAttachShader(id,v);GLES30.glAttachShader(id,f);GLES30.glLinkProgram(id);int[] ok={0};GLES30.glGetProgramiv(id,GLES30.GL_LINK_STATUS,ok,0);if(ok[0]==0)throw new IllegalStateException(GLES30.glGetProgramInfoLog(id));GLES30.glDeleteShader(v);GLES30.glDeleteShader(f);return id;}
    @Override public void onSurfaceCreated(GL10 unused,EGLConfig config){
        ++glGeneration;
        String name=GLES30.glGetString(GLES30.GL_RENDERER);name=name==null?"":name.toLowerCase(Locale.ROOT);frameInterval=name.contains("swiftshader")||name.contains("llvmpipe")?250:100;source.interval(frameInterval);
        program=link("#version 300 es\nlayout(location=0) in vec4 point;uniform mat4 mvp;uniform int mode,palette,invertColor,clipEnabled;uniform vec2 limits,clipLimits;uniform float pointSize;uniform vec3 flatColor;out vec3 color;flat out int visible;void main(){visible=clipEnabled==0||(point.z>=clipLimits.x&&point.z<=clipLimits.y)?1:0;gl_Position=visible==1?mvp*vec4(point.xyz,1.):vec4(2.,2.,2.,1.);gl_PointSize=pointSize;float value=mode==1?point.w:mode==3?point.x:mode==4?point.y:point.z;float t=clamp((value-limits.x)/max(.0001,limits.y-limits.x),0.,1.);if(invertColor==1)t=1.-t;vec3 ramp=palette==1?clamp(vec3(1.5)-abs(4.*t-vec3(3.,2.,1.)),0.,1.):palette==2?vec3(t):mix(vec3(.12,.78,.85),vec3(1.,.65,.23),t);color=mode==2?flatColor:ramp;}",
            "#version 300 es\nprecision mediump float;in vec3 color;flat in int visible;uniform int shape;uniform float alpha;out vec4 frag;void main(){if(visible==0)discard;vec2 p=gl_PointCoord-.5;if(shape==0&&dot(p,p)>.25)discard;frag=vec4(color,alpha);}");
        lineProgram=link("#version 300 es\nlayout(location=0) in vec3 position;layout(location=1) in vec3 colorIn;uniform mat4 mvp;out vec3 color;void main(){gl_Position=mvp*vec4(position,1.);color=colorIn;}","#version 300 es\nprecision mediump float;in vec3 color;out vec4 frag;void main(){frag=vec4(color,1.);}");
        overlay.initialize(link(SurveyOverlay.VERTEX,SurveyOverlay.FRAGMENT));
        trajectoryRenderer.initialize(link(TrajectoryRenderer.VERTEX,TrajectoryRenderer.FRAGMENT));
        int[] buffers=new int[2];GLES30.glGenBuffers(2,buffers,0);lineVbo=buffers[0];indexVbo=buffers[1];indexStride=-1;gridStep=Float.NaN;lastBoundsSettings=null;GLES30.glEnable(GLES30.GL_DEPTH_TEST);
        try{for(RenderChunk chunk:chunks)chunk.createBuffer();}catch(OutOfMemoryError|RuntimeException e){renderFailure(e);}
    }
    @Override public void onSurfaceChanged(GL10 unused,int w,int h){width=w;height=Math.max(1,h);GLES30.glViewport(0,0,w,h);}
    private void bounds(VisualSettings s,boolean fit){
        float lo=Float.POSITIVE_INFINITY,hi=Float.NEGATIVE_INFINITY,minX=lo,minY=lo,minZ=lo,maxX=hi,maxY=hi,maxZ=hi;
        int axis=s.mode==1?3:s.mode==3?0:s.mode==4?1:2;
        for(RenderChunk chunk:chunks){chunk.bounds(s);lo=Math.min(lo,chunk.low[axis]);hi=Math.max(hi,chunk.high[axis]);
            if(fit){minX=Math.min(minX,chunk.low[0]);maxX=Math.max(maxX,chunk.high[0]);minY=Math.min(minY,chunk.low[1]);maxY=Math.max(maxY,chunk.high[1]);minZ=Math.min(minZ,chunk.low[2]);maxZ=Math.max(maxZ,chunk.high[2]);}
        }
        clippedEmpty=count>0&&s.clip&&!Float.isFinite(lo);
        if(s.autoRange&&Float.isFinite(lo)){rangeMin=lo;rangeMax=hi>lo?hi:lo+1;}else{rangeMin=s.min;rangeMax=s.max;}
        rangeLabel=String.format(Locale.ROOT,"%.2f ~ %.2f%s",rangeMin,rangeMax,s.unit());
        if(fit&&Float.isFinite(minX)){
            float radius=.5f*(float)Math.sqrt((maxX-minX)*(maxX-minX)+(maxY-minY)*(maxY-minY)+(maxZ-minZ)*(maxZ-minZ));
            float distance=fitDistance(radius);
            Pose p=pose.get();
            if(!navigating)pose.compareAndSet(p,new Pose(p.yaw,p.pitch,distance,(minX+maxX)/2,(minY+maxY)/2,(minZ+maxZ)/2));
        }
    }
    private void vertex(FloatBuffer b,float x,float y,float z,float r,float g,float blue){b.put(x).put(y).put(z).put(r).put(g).put(blue);}
    private void updateGrid(VisualSettings s){
        if(s.gridStep==gridStep&&s.gridZ==gridZ&&s.background==gridBackground)return;gridStep=s.gridStep;gridZ=s.gridZ;gridBackground=s.background;
        FloatBuffer lines=ByteBuffer.allocateDirect(90*24).order(ByteOrder.nativeOrder()).asFloatBuffer();float extent=10*s.gridStep;float shade=s.background==3?.5f:.25f;
        for(int i=-10;i<=10;i++){float p=i*s.gridStep;vertex(lines,p,-extent,s.gridZ,shade,shade,shade);vertex(lines,p,extent,s.gridZ,shade,shade,shade);vertex(lines,-extent,p,s.gridZ,shade,shade,shade);vertex(lines,extent,p,s.gridZ,shade,shade,shade);}
        vertex(lines,0,0,0,1,.2f,.2f);vertex(lines,3,0,0,1,.2f,.2f);vertex(lines,0,0,0,.2f,1,.3f);vertex(lines,0,3,0,.2f,1,.3f);vertex(lines,0,0,0,.3f,.5f,1);vertex(lines,0,0,3,.3f,.5f,1);
        lineCount=lines.position()/6;lines.flip();GLES30.glBindBuffer(GLES30.GL_ARRAY_BUFFER,lineVbo);GLES30.glBufferData(GLES30.GL_ARRAY_BUFFER,lineCount*24,lines,GLES30.GL_STATIC_DRAW);
    }
    private void drawGrid(VisualSettings s){
        if(!s.grid&&!s.axes)return;updateGrid(s);GLES30.glUseProgram(lineProgram);GLES30.glUniformMatrix4fv(GLES30.glGetUniformLocation(lineProgram,"mvp"),1,false,mvp,0);GLES30.glBindBuffer(GLES30.GL_ARRAY_BUFFER,lineVbo);
        GLES30.glEnableVertexAttribArray(0);GLES30.glEnableVertexAttribArray(1);GLES30.glVertexAttribPointer(0,3,GLES30.GL_FLOAT,false,24,0);GLES30.glVertexAttribPointer(1,3,GLES30.GL_FLOAT,false,24,12);GLES30.glLineWidth(1);
        if(s.grid)GLES30.glDrawArrays(GLES30.GL_LINES,0,lineCount-6);if(s.axes)GLES30.glDrawArrays(GLES30.GL_LINES,lineCount-6,6);GLES30.glDisableVertexAttribArray(1);
    }
    @Override public void onDrawFrame(GL10 unused){
        VisualSettings s=settings;int bg=s.backgroundColor();GLES30.glClearColor(((bg>>16)&255)/255f,((bg>>8)&255)/255f,(bg&255)/255f,1);GLES30.glClear(GLES30.GL_COLOR_BUFFER_BIT|GLES30.GL_DEPTH_BUFFER_BIT);
        boolean copied=false;
        for(int batch=0;batch<3&&!previewPaused;batch++)try(PreviewSource.Frame frame=source.acquireLatest()){
            if(frame==null)break;
            if(previewSession!=frame.session||previewRevision!=frame.revision||(frame.offset==0&&count>0)){for(RenderChunk chunk:chunks)chunk.close();chunks.clear();count=0;fitRequested=true;renderError="";}
            previewSession=frame.session;previewRevision=frame.revision;previewSequence=frame.sequence;total=frame.total;
            if(frame.offset!=count)throw new IllegalStateException("点云分块不连续，请重新打开预览");
            ByteBuffer data=frame.points.duplicate();while(data.hasRemaining()){RenderChunk tail=chunks.isEmpty()?null:chunks.get(chunks.size()-1);if(tail==null||tail.count==PreviewRepository.CHUNK_POINTS){tail=new RenderChunk(count);chunks.add(tail);}int n=Math.min(data.remaining()/16,PreviewRepository.CHUNK_POINTS-tail.count);tail.append(data,n);count+=n;}copied=true;
        }catch(OutOfMemoryError|RuntimeException e){renderFailure(e);break;}
        boolean fit=fitRequested&&count>0;if(fit)fitRequested=false;
        if((copied&&(s.autoRange||s.clip))||lastBoundsSettings!=s||fit){bounds(s,fit);lastBoundsSettings=s;}
        Pose p=pose.get();
        float aspect=(float)width/height,far=Math.max(1200,p.distance*4);
        if(s.orthographic){float half=p.distance*(float)Math.tan(Math.toRadians(27.5));Matrix.orthoM(projection,0,-half*aspect,half*aspect,-half,half,.05f,far);}
        else Matrix.perspectiveM(projection,0,55,aspect,.05f,far);
        float cp=(float)Math.cos(p.pitch),sp=(float)Math.sin(p.pitch);
        Matrix.setLookAtM(viewMatrix,0,p.x+p.distance*cp*(float)Math.cos(p.yaw),p.y+p.distance*cp*(float)Math.sin(p.yaw),p.z+p.distance*sp,p.x,p.y,p.z,0,0,1);
        Matrix.multiplyMM(mvp,0,projection,0,viewMatrix,0);
        boolean moving=navigating;
        int budget=s.budget;
        int stride=budget==0?1:(int)Math.max(1,(count+budget-1)/budget);
        SurveyCamera frame=new SurveyCamera(previewSession,previewRevision,previewSequence,total,count,mvp,s,stride,p,getWidth(),getHeight(),moving);
        drawGrid(s);
        if(s.visible&&s.alpha>0&&count>0)drawCloud(s,stride);
        drawn=s.visible&&s.alpha>0?(count+stride-1)/stride:0;
        float displayScale=getResources().getDisplayMetrics().density*height/Math.max(1f,frame.viewHeight);
        if(!previewPaused&&trajectory!=null)trajectoryFrame=trajectory.latest();
        trajectoryRenderer.draw(trajectoryFrame,frame,s,width,height,displayScale);
        overlay.draw(overlayFrame,frame,width,height,displayScale);
        surveyCamera=frame;
    }
    private void drawCloud(VisualSettings s,int stride){
        GLES30.glUseProgram(program);GLES30.glUniformMatrix4fv(GLES30.glGetUniformLocation(program,"mvp"),1,false,mvp,0);
        uniform("mode",s.mode);uniform("palette",s.palette);uniform("shape",s.shape);uniform("invertColor",s.invert?1:0);uniform("clipEnabled",s.clip?1:0);
        GLES30.glUniform2f(GLES30.glGetUniformLocation(program,"limits"),rangeMin,rangeMax);GLES30.glUniform2f(GLES30.glGetUniformLocation(program,"clipLimits"),s.clipMin,s.clipMax);
        GLES30.glUniform1f(GLES30.glGetUniformLocation(program,"pointSize"),s.pointSize);GLES30.glUniform1f(GLES30.glGetUniformLocation(program,"alpha"),s.alpha);GLES30.glUniform3f(GLES30.glGetUniformLocation(program,"flatColor"),((s.flatColor>>16)&255)/255f,((s.flatColor>>8)&255)/255f,(s.flatColor&255)/255f);
        if(stride>1&&indexStride!=stride){java.nio.IntBuffer indices=ByteBuffer.allocateDirect(((PreviewRepository.CHUNK_POINTS+stride-1)/stride)*4).order(ByteOrder.nativeOrder()).asIntBuffer();for(int i=0;i<PreviewRepository.CHUNK_POINTS;i+=stride)indices.put(i);indices.flip();GLES30.glBindBuffer(GLES30.GL_ELEMENT_ARRAY_BUFFER,indexVbo);GLES30.glBufferData(GLES30.GL_ELEMENT_ARRAY_BUFFER,indices.remaining()*4,indices,GLES30.GL_DYNAMIC_DRAW);indexStride=stride;}
        GLES30.glEnableVertexAttribArray(0);GLES30.glEnable(GLES30.GL_BLEND);GLES30.glBlendFunc(GLES30.GL_SRC_ALPHA,GLES30.GL_ONE_MINUS_SRC_ALPHA);GLES30.glDepthMask(s.alpha>=.99f);
        for(RenderChunk chunk:chunks){int phase=(int)((stride-chunk.offset%stride)%stride);if(phase>=chunk.count)continue;GLES30.glBindBuffer(GLES30.GL_ARRAY_BUFFER,chunk.vbo);GLES30.glVertexAttribPointer(0,4,GLES30.GL_FLOAT,false,16,phase*16);int n=(chunk.count-phase+stride-1)/stride;if(stride==1)GLES30.glDrawArrays(GLES30.GL_POINTS,0,n);else{GLES30.glBindBuffer(GLES30.GL_ELEMENT_ARRAY_BUFFER,indexVbo);GLES30.glDrawElements(GLES30.GL_POINTS,n,GLES30.GL_UNSIGNED_INT,0);}}
        GLES30.glDepthMask(true);GLES30.glDisable(GLES30.GL_BLEND);
    }
    private void renderFailure(Throwable error){renderError=error instanceof OutOfMemoryError?"点云内存不足；完整建图结果仍可导出":error.getMessage();previewPaused=true;source.pause();}
    private void uniform(String name,int value){GLES30.glUniform1i(GLES30.glGetUniformLocation(program,name),value);}
}
