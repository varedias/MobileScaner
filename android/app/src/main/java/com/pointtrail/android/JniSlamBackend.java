package com.pointtrail.android;

import java.nio.ByteBuffer;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import org.json.JSONArray;
import org.json.JSONObject;

final class JniSlamBackend implements SlamBackend {
    public List<EngineInfo> engines(){try{JSONArray values=new JSONArray(NativeBridge.engines());List<EngineInfo> list=new ArrayList<>();for(int i=0;i<values.length();i++)list.add(new EngineInfo(values.getJSONObject(i)));return Collections.unmodifiableList(list);}catch(Exception e){throw new IllegalStateException("无法读取 SLAM 引擎目录",e);}}
    public boolean selectEngine(String id){return NativeBridge.selectEngine(id);}
    public boolean startLive(String config,String ip){return NativeBridge.start(config,ip);}
    public boolean startProject(String config,String ip,String host,ProjectStore.Segment segment,boolean record){
        return NativeBridge.startProject(config,ip,segment.map().getAbsolutePath(),segment.trajectory().getAbsolutePath(),
                record?segment.raw().getAbsolutePath():"",host);
    }
    public int openArchive(ProjectStore.Segment segment){
        return NativeBridge.openArchive(segment.map().getAbsolutePath(),segment.engine());
    }
    public boolean startDemo(){return NativeBridge.demo();}
    public void stop(){NativeBridge.stop();}
    public EngineStatus telemetry(){try{return new EngineStatus(new JSONObject(NativeBridge.telemetry()));}catch(Exception e){throw new IllegalStateException("SLAM 状态数据无效",e);}}
    public long[] readPreview(ByteBuffer destination,long session,long sequence){return NativeBridge.readPreview(destination,session,sequence);}
    public long[] readPreviewChunk(ByteBuffer destination,long session,long revision,long offset){return NativeBridge.readPreviewChunk(destination,session,revision,offset);}
    public boolean save(String path){return NativeBridge.save(path);}
}
