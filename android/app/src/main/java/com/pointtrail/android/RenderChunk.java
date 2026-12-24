package com.pointtrail.android;

import android.opengl.GLES30;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.Arrays;

/** One CPU recovery block and one GPU block; appends never re-upload earlier blocks. */
final class RenderChunk {
    final ByteBuffer points=ByteBuffer.allocateDirect(PreviewRepository.CHUNK_POINTS*16).order(ByteOrder.nativeOrder());
    final long offset;
    final float[] low=new float[4],high=new float[4];
    int count,vbo;
    private VisualSettings boundsSettings;
    RenderChunk(long offset){this.offset=offset;createBuffer();}
    void createBuffer(){int[] id={0};GLES30.glGenBuffers(1,id,0);vbo=id[0];GLES30.glBindBuffer(GLES30.GL_ARRAY_BUFFER,vbo);GLES30.glBufferData(GLES30.GL_ARRAY_BUFFER,points.capacity(),null,GLES30.GL_DYNAMIC_DRAW);if(count>0){ByteBuffer data=points.duplicate();data.position(0);data.limit(count*16);GLES30.glBufferSubData(GLES30.GL_ARRAY_BUFFER,0,count*16,data);}check();}
    void append(ByteBuffer source,int n){ByteBuffer data=source.slice();data.limit(n*16);points.position(count*16);points.put(data);data=points.duplicate();data.position(count*16);data.limit((count+n)*16);GLES30.glBindBuffer(GLES30.GL_ARRAY_BUFFER,vbo);GLES30.glBufferSubData(GLES30.GL_ARRAY_BUFFER,count*16,n*16,data);check();count+=n;source.position(source.position()+n*16);boundsSettings=null;}
    void bounds(VisualSettings settings){if(boundsSettings==settings)return;Arrays.fill(low,Float.POSITIVE_INFINITY);Arrays.fill(high,Float.NEGATIVE_INFINITY);for(int i=0;i<count;i++){int p=i*16;float z=points.getFloat(p+8);if(settings.clip&&(z<settings.clipMin||z>settings.clipMax))continue;for(int axis=0;axis<4;axis++){float v=points.getFloat(p+axis*4);low[axis]=Math.min(low[axis],v);high[axis]=Math.max(high[axis],v);}}boundsSettings=settings;}
    void close(){GLES30.glDeleteBuffers(1,new int[]{vbo},0);}
    private static void check(){int error=GLES30.glGetError();if(error!=GLES30.GL_NO_ERROR)throw new IllegalStateException("GPU 点云上传失败（"+error+"）；完整建图结果仍可导出");}
}
