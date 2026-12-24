package com.pointtrail.android;

import android.opengl.GLES30;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.FloatBuffer;
import java.util.Collections;
import java.util.List;

/** Pixel-width trajectory drawn with the point cloud's exact frame transform. */
final class TrajectoryRenderer {
    static final String VERTEX="""
            #version 300 es
            layout(location=0) in vec3 start;
            layout(location=1) in vec3 end;
            layout(location=2) in vec2 corner;
            uniform mat4 mvp;
            uniform vec2 viewport;
            uniform float thickness;
            uniform highp int marker;
            uniform vec3 anchor;
            out vec2 local;
            void main(){
                local=corner;
                if(marker==1){
                    vec4 p=mvp*vec4(anchor,1.);
                    gl_Position=p;p.xy+=corner*thickness*2./viewport*p.w;
                    gl_Position=p.w>0.?p:vec4(2.,2.,2.,1.);return;
                }
                vec4 a=mvp*vec4(start,1.),b=mvp*vec4(end,1.);
                float da=a.z+a.w,db=b.z+b.w;
                if(da<=0.&&db<=0.){gl_Position=vec4(2.,2.,2.,1.);return;}
                if(da<=0.)a=mix(a,b,da/(da-db));
                else if(db<=0.)b=mix(b,a,db/(db-da));
                vec2 delta=(b.xy/b.w-a.xy/a.w)*viewport;
                float magnitude=length(delta);
                vec2 normal=magnitude>0.0001?vec2(-delta.y,delta.x)/magnitude:vec2(0.);
                vec4 p=corner.x<0.?a:b;
                p.xy+=normal*corner.y*thickness/viewport*p.w;gl_Position=p;
            }
            """;
    static final String FRAGMENT="""
            #version 300 es
            precision mediump float;
            in vec2 local;
            uniform vec3 color;
            uniform highp int marker;
            out vec4 frag;
            void main(){if(marker==1&&dot(local,local)>1.)discard;frag=vec4(color,1.);}
            """;
    private int program,vbo,cornerVbo,segments;
    private List<TrajectoryRepository.Sample> uploaded=Collections.emptyList();

    void initialize(int program){
        this.program=program;
        int[] buffers=new int[2];GLES30.glGenBuffers(2,buffers,0);vbo=buffers[0];cornerVbo=buffers[1];
        FloatBuffer corners=ByteBuffer.allocateDirect(48).order(ByteOrder.nativeOrder()).asFloatBuffer();
        corners.put(new float[]{-1,-1,1,-1,-1,1,-1,1,1,-1,1,1}).flip();
        GLES30.glBindBuffer(GLES30.GL_ARRAY_BUFFER,cornerVbo);
        GLES30.glBufferData(GLES30.GL_ARRAY_BUFFER,48,corners,GLES30.GL_STATIC_DRAW);
        uploaded=Collections.emptyList();segments=0;
    }

    void draw(TrajectoryRepository.Frame frame,SurveyCamera camera,VisualSettings settings,int width,int height,float scale){
        if(!settings.trajectory||frame==null||frame.session()!=camera.session||frame.samples().isEmpty())return;
        List<TrajectoryRepository.Sample> samples=frame.samples();
        GLES30.glBindBuffer(GLES30.GL_ARRAY_BUFFER,vbo);
        if(uploaded!=samples){
            int count=0;
            for(int i=1;i<samples.size();i++)if(samples.get(i).connected())count++;
            FloatBuffer vertices=ByteBuffer.allocateDirect(count*24).order(ByteOrder.nativeOrder()).asFloatBuffer();
            for(int i=1;i<samples.size();i++){
                TrajectoryRepository.Sample end=samples.get(i);
                if(!end.connected())continue;
                put(vertices,samples.get(i-1));put(vertices,end);
            }
            vertices.flip();
            GLES30.glBufferData(GLES30.GL_ARRAY_BUFFER,vertices.remaining()*4,vertices,GLES30.GL_DYNAMIC_DRAW);
            uploaded=samples;segments=count;
        }
        GLES30.glUseProgram(program);
        GLES30.glUniformMatrix4fv(location("mvp"),1,false,camera.matrix,0);
        GLES30.glUniform2f(location("viewport"),width,height);
        GLES30.glDisable(GLES30.GL_DEPTH_TEST);
        GLES30.glUniform1i(location("marker"),0);
        GLES30.glUniform1f(location("thickness"),settings.trajectoryWidth*scale);
        color(settings.trajectoryColor);
        for(int i=0;i<2;i++){
            GLES30.glEnableVertexAttribArray(i);
            GLES30.glVertexAttribPointer(i,3,GLES30.GL_FLOAT,false,24,i*12);
            GLES30.glVertexAttribDivisor(i,1);
        }
        // A per-vertex corner array keeps instanced drawing valid on OpenGL ES implementations.
        GLES30.glBindBuffer(GLES30.GL_ARRAY_BUFFER,cornerVbo);
        GLES30.glEnableVertexAttribArray(2);
        GLES30.glVertexAttribPointer(2,2,GLES30.GL_FLOAT,false,8,0);
        if(segments>0)GLES30.glDrawArraysInstanced(GLES30.GL_TRIANGLES,0,6,segments);
        for(int i=0;i<2;i++){
            GLES30.glVertexAttribDivisor(i,0);GLES30.glDisableVertexAttribArray(i);
        }
        if(settings.trajectoryMarkers){
            GLES30.glUniform1i(location("marker"),1);
            marker(samples.get(0),0xff63e6c4,5*scale);
            marker(samples.get(samples.size()-1),0xffff8b83,6*scale);
        }
        GLES30.glDisableVertexAttribArray(2);
        GLES30.glEnable(GLES30.GL_DEPTH_TEST);
    }

    private static void put(FloatBuffer buffer,TrajectoryRepository.Sample point){buffer.put(point.x()).put(point.y()).put(point.z());}
    private int location(String name){return GLES30.glGetUniformLocation(program,name);}
    private void color(int color){GLES30.glUniform3f(location("color"),(color>>16&255)/255f,(color>>8&255)/255f,(color&255)/255f);}
    private void marker(TrajectoryRepository.Sample point,int color,float radius){
        color(color);
        GLES30.glUniform3f(location("anchor"),point.x(),point.y(),point.z());
        GLES30.glUniform1f(location("thickness"),radius);
        GLES30.glDrawArrays(GLES30.GL_TRIANGLES,0,6);
    }
}
