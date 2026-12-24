package com.pointtrail.android;

import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.opengl.GLES30;
import android.opengl.GLUtils;
import android.text.TextPaint;
import android.text.TextUtils;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.FloatBuffer;
import java.util.*;

/** Pins and labels share the point cloud's projection and EGL buffer. */
final class SurveyOverlay {
    record Mark(SurveyMath.Point point,String label,int color) {}
    record Frame(long session,List<Mark> marks,List<SurveyMath.Point> line,boolean closed,boolean reticle) {
        static final Frame EMPTY=new Frame(-1,Collections.emptyList(),Collections.emptyList(),false,false);
    }
    private record Label(float u0,float v0,float u1,float v1,int width,int height) {}
    static final String VERTEX="#version 300 es\nlayout(location=0) in vec2 xy;layout(location=1) in vec4 rgba;layout(location=2) in vec2 uvIn;uniform float size;out vec4 tint;out vec2 uv;void main(){gl_Position=vec4(xy,0.,1.);gl_PointSize=size;tint=rgba;uv=uvIn;}";
    static final String FRAGMENT="#version 300 es\nprecision mediump float;in vec4 tint;in vec2 uv;uniform sampler2D atlas;uniform int mode;out vec4 frag;void main(){if(mode==1&&distance(gl_PointCoord,vec2(.5))>.5)discard;frag=mode==2?texture(atlas,uv):tint;}";
    private final TextPaint paint=new TextPaint(Paint.ANTI_ALIAS_FLAG);
    private final float[] screen=new float[3];
    private final Map<String,Label> labels=new LinkedHashMap<>();
    private Set<String> keys=Collections.emptySet();
    private List<Mark> labelMarks=Collections.emptyList();
    private FloatBuffer vertices=buffer(4096);
    private int program,vbo,texture,mode,size,width,height;
    private float atlasScale;

    void initialize(int program){
        this.program=program;
        int[] ids=new int[1];
        GLES30.glGenBuffers(1,ids,0);vbo=ids[0];
        GLES30.glGenTextures(1,ids,0);texture=ids[0];
        mode=GLES30.glGetUniformLocation(program,"mode");size=GLES30.glGetUniformLocation(program,"size");
        keys=Collections.emptySet();labels.clear();atlasScale=0;labelMarks=Collections.emptyList();
    }

    void draw(Frame frame,SurveyCamera camera,int width,int height,float scale){
        if(frame.session()!=camera.session||(frame.marks().isEmpty()&&frame.line().isEmpty()&&!frame.reticle()))return;
        this.width=width;this.height=height;
        GLES30.glUseProgram(program);
        GLES30.glDisable(GLES30.GL_DEPTH_TEST);
        GLES30.glEnable(GLES30.GL_BLEND);
        GLES30.glBlendFunc(GLES30.GL_ONE,GLES30.GL_ONE_MINUS_SRC_ALPHA);
        GLES30.glBindBuffer(GLES30.GL_ARRAY_BUFFER,vbo);
        for(int i=0;i<3;i++)GLES30.glEnableVertexAttribArray(i);
        GLES30.glVertexAttribPointer(0,2,GLES30.GL_FLOAT,false,32,0);
        GLES30.glVertexAttribPointer(1,4,GLES30.GL_FLOAT,false,32,8);
        GLES30.glVertexAttribPointer(2,2,GLES30.GL_FLOAT,false,32,24);
        drawLine(frame,camera,scale);
        for(Mark mark:frame.marks())
            if(project(camera,mark.point()))vertex(screen[0],screen[1],0xff0a1720,0,0);
        flush(GLES30.GL_POINTS,1,16*scale);
        for(Mark mark:frame.marks())
            if(project(camera,mark.point()))vertex(screen[0],screen[1],mark.color(),0,0);
        flush(GLES30.GL_POINTS,1,10*scale);
        drawLabels(frame,camera,scale);
        if(frame.reticle()){
            float x=width*.5f,y=height*.5f;
            cross(x,y,scale,4*scale,0xff0a1720);
            cross(x,y,scale,1.5f*scale,0xfff4ffff);
            flush(GLES30.GL_TRIANGLES,0,1);
            vertex(x,y,0xfff4ffff,0,0);flush(GLES30.GL_POINTS,1,3*scale);
        }
        GLES30.glDisableVertexAttribArray(1);
        GLES30.glDisableVertexAttribArray(2);
        GLES30.glDisable(GLES30.GL_BLEND);
        GLES30.glEnable(GLES30.GL_DEPTH_TEST);
    }

    private void drawLine(Frame frame,SurveyCamera camera,float scale){
        if(frame.line().size()<2)return;
        boolean connected=false,all=true;
        float firstX=0,firstY=0,previousX=0,previousY=0;
        for(SurveyMath.Point point:frame.line()){
            if(!project(camera,point)){connected=false;all=false;continue;}
            if(connected)stroke(previousX,previousY,screen[0],screen[1],2*scale,0xff63e6c4);
            else {firstX=screen[0];firstY=screen[1];}
            previousX=screen[0];previousY=screen[1];connected=true;
        }
        if(all&&frame.closed())stroke(previousX,previousY,firstX,firstY,2*scale,0xff63e6c4);
        flush(GLES30.GL_TRIANGLES,0,1);
    }

    private void drawLabels(Frame frame,SurveyCamera camera,float scale){
        if(frame.marks().isEmpty())return;
        if(frame.marks()!=labelMarks||scale!=atlasScale){
            labelMarks=frame.marks();
            Set<String> next=new LinkedHashSet<>();
            for(Mark mark:frame.marks())next.add(mark.label());
            if(!keys.equals(next)||scale!=atlasScale)uploadAtlas(next,scale);
        }
        GLES30.glActiveTexture(GLES30.GL_TEXTURE0);GLES30.glBindTexture(GLES30.GL_TEXTURE_2D,texture);
        for(Mark mark:frame.marks()){
            Label label=labels.get(mark.label());
            if(label==null||!project(camera,mark.point()))continue;
            float x=screen[0]+7*scale,y=screen[1]-label.height()-4*scale,r=x+label.width(),b=y+label.height();
            vertex(x,y,-1,label.u0(),label.v0());vertex(x,b,-1,label.u0(),label.v1());vertex(r,y,-1,label.u1(),label.v0());
            vertex(r,y,-1,label.u1(),label.v0());vertex(x,b,-1,label.u0(),label.v1());vertex(r,b,-1,label.u1(),label.v1());
        }
        flush(GLES30.GL_TRIANGLES,2,1);
    }

    private void uploadAtlas(Set<String> next,float scale){
        keys=next;atlasScale=scale;labels.clear();
        // Rasterize only when label text or viewport scale changes.
        int cellHeight=Math.min(64,Math.max(16,(int)Math.ceil(21*scale)));
        int rowsLimit=2048/cellHeight;
        int columns=(next.size()+rowsLimit-1)/rowsLimit;
        int cellWidth=Math.min(512,2048/columns);
        int usedWidth=cellWidth*columns,usedHeight=((next.size()+columns-1)/columns)*cellHeight;
        Bitmap bitmap=Bitmap.createBitmap(usedWidth,usedHeight,Bitmap.Config.ARGB_8888);
        try{
            Canvas canvas=new Canvas(bitmap);int i=0;
            float padding=Math.max(3,4*scale);
            paint.setTextSize(Math.min(cellHeight*.63f,12*scale));
            for(String text:next){
                int x=i%columns*cellWidth,y=i/columns*cellHeight;i++;
                String label=TextUtils.ellipsize(text,paint,cellWidth-2*padding,TextUtils.TruncateAt.END).toString();
                int w=Math.min(cellWidth,(int)Math.ceil(paint.measureText(label)+2*padding));
                paint.setColor(0xec0a1720);canvas.drawRoundRect(x,y,x+w,y+cellHeight-1,padding,padding,paint);
                paint.setColor(Color.WHITE);canvas.drawText(label,x+padding,y+(cellHeight-paint.ascent()-paint.descent())/2,paint);
                labels.put(text,new Label((float)x/usedWidth,(float)y/usedHeight,(float)(x+w)/usedWidth,
                        (float)(y+cellHeight-1)/usedHeight,w,cellHeight-1));
            }
            GLES30.glActiveTexture(GLES30.GL_TEXTURE0);GLES30.glBindTexture(GLES30.GL_TEXTURE_2D,texture);
            GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D,GLES30.GL_TEXTURE_MIN_FILTER,GLES30.GL_LINEAR);
            GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D,GLES30.GL_TEXTURE_MAG_FILTER,GLES30.GL_LINEAR);
            GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D,GLES30.GL_TEXTURE_WRAP_S,GLES30.GL_CLAMP_TO_EDGE);
            GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D,GLES30.GL_TEXTURE_WRAP_T,GLES30.GL_CLAMP_TO_EDGE);
            GLUtils.texImage2D(GLES30.GL_TEXTURE_2D,0,bitmap,0);
        }finally{bitmap.recycle();}
    }

    private void cross(float x,float y,float scale,float weight,int color){
        float gap=5*scale,end=16*scale;
        stroke(x-end,y,x-gap,y,weight,color);stroke(x+gap,y,x+end,y,weight,color);
        stroke(x,y-end,x,y-gap,weight,color);stroke(x,y+gap,x,y+end,weight,color);
    }
    private boolean project(SurveyCamera camera,SurveyMath.Point point){
        return camera.project(point.x(),point.y(),point.z(),width,height,screen);
    }
    private void stroke(float ax,float ay,float bx,float by,float weight,int color){
        float dx=bx-ax,dy=by-ay,length=(float)Math.hypot(dx,dy);
        if(length<.01f)return;
        float x=-dy*weight*.5f/length,y=dx*weight*.5f/length;
        vertex(ax+x,ay+y,color,0,0);vertex(ax-x,ay-y,color,0,0);vertex(bx+x,by+y,color,0,0);
        vertex(bx+x,by+y,color,0,0);vertex(ax-x,ay-y,color,0,0);vertex(bx-x,by-y,color,0,0);
    }
    private void vertex(float x,float y,int color,float u,float v){
        if(vertices.remaining()<8){
            FloatBuffer larger=buffer(vertices.capacity()*2);
            vertices.flip();larger.put(vertices);vertices=larger;
        }
        vertices.put(2*x/width-1).put(1-2*y/height)
                .put(((color>>16)&255)/255f).put(((color>>8)&255)/255f).put((color&255)/255f)
                .put((color>>>24)/255f).put(u).put(v);
    }
    private static FloatBuffer buffer(int size){
        return ByteBuffer.allocateDirect(size*4).order(ByteOrder.nativeOrder()).asFloatBuffer();
    }
    private void flush(int primitive,int style,float pointSize){
        if(vertices.position()==0)return;
        vertices.flip();
        GLES30.glUniform1i(mode,style);GLES30.glUniform1f(size,pointSize);
        GLES30.glBufferData(GLES30.GL_ARRAY_BUFFER,vertices.remaining()*4,vertices,GLES30.GL_STREAM_DRAW);
        GLES30.glDrawArrays(primitive,0,vertices.remaining()/8);
        vertices.clear();
    }
}
