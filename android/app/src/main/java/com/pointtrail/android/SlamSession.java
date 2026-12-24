package com.pointtrail.android;

import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.util.List;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.function.LongConsumer;
import android.os.SystemClock;
import org.json.JSONObject;

/** Serialized source lifecycle. Preview pause/resume has no route to processing start/stop. */
final class SlamSession implements AutoCloseable {
    private final SlamBackend backend;
    private final List<EngineInfo> engines;
    private final PreviewRepository preview;
    private final TrajectoryRepository trajectory;
    private volatile PcapReplay replay;
    private volatile boolean active;
    private volatile String engineId;
    private volatile ProjectStore.Segment segment;
    private ProjectStore store;
    private QualityLog quality;
    private long replayFinishedAt=-1;
    private final AtomicBoolean busy=new AtomicBoolean();
    volatile String sourceKind="",sourceName="",importProgress,error="";
    SlamSession(SlamBackend backend,String engineId){this.backend=backend;this.engines=java.util.Collections.unmodifiableList(new java.util.ArrayList<>(backend.engines()));preview=new PreviewRepository(backend::readPreviewChunk);if(!backend.selectEngine(engineId))throw new IllegalArgumentException("不可用的 SLAM 引擎："+engineId);this.engineId=engineId;
        trajectory=new TrajectoryRepository(this::trajectorySource);
    }

    private synchronized TrajectoryRepository.Source trajectorySource(){
        EngineStatus status=backend.telemetry();
        return new TrajectoryRepository.Source(status.session,segment==null?null:segment.trajectory(),active,status);
    }

    TrajectoryRepository trajectory(){return trajectory;}
    List<EngineInfo> engines(){return engines;}
    String engineId(){return engineId;}
    EngineInfo engine(){for(EngineInfo info:engines())if(info.id.equals(engineId))return info;throw new IllegalStateException("当前引擎已不可用");}
    synchronized boolean selectEngine(String id){
        if(active||!backend.selectEngine(id))return false;
        boolean changed=!id.equals(engineId);
        engineId=id;
        if(changed){
            segment=null;
            sourceName="";
            sourceKind="";
        }
        preview.invalidate();
        return true;
    }
    synchronized boolean startLive(String config,String ip){stop();segment=null;sourceKind="live";active=backend.startLive(config,ip);preview.invalidate();return active;}
    synchronized boolean startDemo(){stop();segment=null;sourceKind="demo";sourceName="";active=backend.startDemo();preview.invalidate();return active;}
    synchronized PcapReplay startReplay(File file,File directory,double rate)throws Exception{return startReplay(file,directory,rate,0);}
    synchronized PcapReplay startReplay(File file,File directory,double rate,double seconds)throws Exception{stop();segment=null;sourceKind="pcap";try{replay=new PcapReplay(file,directory,rate,seconds,backend);active=true;preview.invalidate();return replay;}catch(Exception e){backend.stop();preview.invalidate();throw e;}}

    ProjectStore.Segment segment(){return segment;}

    private void prepare(ProjectStore store,ProjectStore.Segment segment){
        this.store=store;
        this.segment=segment;
        quality=new QualityLog(segment.quality());
        sourceKind=segment.kind();
        sourceName=segment.source();
        replayFinishedAt=-1;
        preview.invalidate();
    }

    synchronized void startProjectReplay(ProjectStore store,ProjectStore.Project project,String source,
                                         InputStream input,double rate,LongConsumer progress)throws Exception {
        stop();
        ProjectStore.Segment next;
        try{
            next=store.begin(project,engineId,"pcap",source,ProjectStore.object("initialReplayRate",rate));
        }catch(Exception e){
            if(input!=null)input.close();
            throw e;
        }
        prepare(store,next);
        try{
            store.importPcap(next,input,progress);
            replay=new PcapReplay(next.raw(),next.dir,rate,0,backend,next);
            active=true;
            quality.write("start","pcap",backend.telemetry().data,replay);
        }catch(Exception e){
            abortStart(e);
            throw e;
        }
    }

    synchronized void startProjectLive(ProjectStore store,ProjectStore.Project project,String host,String lidar,
                                       String transport)throws Exception {
        stop();
        ProjectStore.Segment next=store.begin(project,engineId,"live","Mid-360 "+lidar,
                ProjectStore.object("host",host,"lidar",lidar,"transport",transport));
        prepare(store,next);
        try{
            String config=SdkConfig.write(next.dir,host,lidar).getAbsolutePath();
            if(!backend.startProject(config,lidar,host,next,true))throw new IOException(backend.telemetry().diagnostics);
            active=true;
            quality.write("start",transport,backend.telemetry().data,null);
        }catch(Exception e){
            abortStart(e);
            throw e;
        }
    }

    private void abortStart(Exception cause){
        // Import can fail before JNI starts. Avoid attributing the previous map to the new segment.
        if(!segment.map().isFile()){
            try{
                quality.write("end","start_failed",ProjectStore.object("error",cause.toString()),null);
                store.finish(segment,"failed","start_failed",ProjectStore.object("error",cause.toString()));
            }catch(IOException e){cause.addSuppressed(e);}
            quality=null;
            segment=null;
            backend.stop();
            active=false;
        }else{
            error=cause.toString();
            finish("failed","start_failed");
        }
    }

    synchronized void openArchive(ProjectStore.Segment saved)throws IOException {
        if(active)throw new IOException("请先停止当前分段");
        int result=backend.openArchive(saved);
        if(result<0)throw new IOException("工程点云未生成或文件不可读");
        segment=saved;
        sourceName=saved.source();
        sourceKind="archive";
        error="";
        preview.invalidate();
        if(result>0)ProjectStore.recordMapRecovery(saved,backend.telemetry().totalPoints);
    }

    synchronized void tick(){
        if(!active||quality==null)return;
        EngineStatus state=backend.telemetry();
        if(!state.running||state.data.optBoolean("recordingFailed")){
            error=state.error.isEmpty()?"采集或录包写入失败":state.error;
            finish("failed","processing_or_recording_failed");
            return;
        }
        if(sourceKind.equals("live")&&state.stalled&&
                Math.max(state.data.optLong("pointSilenceMs"),state.data.optLong("imuSilenceMs"))>=10000){
            error="点云或 IMU 已中断 10 秒，分段已保存，可重新连接";
            finish("interrupted","stream_timeout");
            return;
        }
        if(replay!=null&&replay.finished()){
            long now=SystemClock.elapsedRealtime();
            if(replayFinishedAt<0)replayFinishedAt=now;
            if(now-replayFinishedAt>=500){
                if(replay.failed())error=replay.summary();
                finish(replay.failed()?"failed":"complete",replay.failed()?"pcap_read_failed":"pcap_eof");
                return;
            }
        }
        try{quality.sample(state.data,replay);}
        catch(IOException e){error="质量记录写入失败 · "+e.getMessage();finish("failed","quality_write_failed");}
    }

    synchronized void stop(){finish("complete","user_stop");}
    synchronized void interrupt(String reason){finish("interrupted",reason);}
    private void finish(String state,String reason){
        PcapReplay old=replay;
        replay=null;
        if(old!=null)old.close();
        backend.stop();
        QualityLog log=quality;
        quality=null;
        if(log==null){active=false;return;}
        EngineStatus status=backend.telemetry();
        if(!status.error.isEmpty()||status.data.optBoolean("recordingFailed")){
            state="failed";
            if(error.isEmpty())error=status.error.isEmpty()?"实时录包写入失败":status.error;
        }
        if(reason.equals("user_stop")&&status.processed==0)state=sourceKind.equals("pcap")?"interrupted":"incomplete";
        if(reason.equals("pcap_eof")&&status.processed==0)state="incomplete";
        JSONObject summary=ProjectStore.object("telemetry",status.data);
        IOException failure=null;
        try{summary=log.write("end",reason,status.data,old);}
        catch(IOException e){failure=e;state="failed";reason="quality_write_failed";}
        try{store.finish(segment,state,reason,summary);}
        catch(IOException e){failure=e;}
        if(failure!=null)error="工程落盘失败 · "+failure.getMessage();
        active=false;
    }
    PcapReplay replay(){return replay;}
    void setReplayRate(double rate){PcapReplay current=replay;if(current!=null)current.setRate(rate);}
    boolean active(){return active;}
    boolean busy(){return busy.get();}
    boolean beginOperation(){return busy.compareAndSet(false,true);}
    void finishOperation(){busy.set(false);}
    EngineStatus telemetry(){return backend.telemetry();}
    PreviewSource preview(){return preview;}
    boolean save(String path){return backend.save(path);}
    public synchronized void close(){stop();trajectory.close();preview.close();}
}
