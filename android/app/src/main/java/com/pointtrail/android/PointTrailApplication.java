package com.pointtrail.android;

import android.app.Application;
import android.content.Intent;
import android.net.ConnectivityManager;
import java.io.File;
import java.io.IOException;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.Locale;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;

/** A recreated Activity reattaches to the same session and control queue, not a second engine. */
public final class PointTrailApplication extends Application {
    final ScheduledExecutorService control=Executors.newSingleThreadScheduledExecutor(r->new Thread(r,"pointtrail-control"));
    private SlamSession session;
    ProjectStore projects;
    LidarLan lan;
    volatile ProjectStore.Project selectedProject;
    private LidarLan.Link liveLink;
    @Override public void onCreate(){
        super.onCreate();
        SlamBackend backend=new JniSlamBackend();
        java.util.List<EngineInfo> engines=backend.engines();
        if(engines.isEmpty())throw new IllegalStateException("没有可用的 SLAM 引擎");
        String saved=getSharedPreferences("session",0).getString("engine_id",engines.get(0).id);
        boolean found=false;
        for(EngineInfo e:engines)if(e.id.equals(saved))found=true;
        session=new SlamSession(backend,found?saved:engines.get(0).id);
        projects=new ProjectStore(new File(getFilesDir(),"projects"));
        lan=new LidarLan(getSystemService(ConnectivityManager.class));
        control.execute(projects::recover);
        control.scheduleWithFixedDelay(()->{
            try{session.tick();}
            catch(RuntimeException e){session.error="工程记录失败 · "+e.getMessage();session.interrupt("monitor_failed");}
            if(!session.active()&&liveLink!=null)releaseCapture();
        },250,500,TimeUnit.MILLISECONDS);
    }
    SlamSession session(){return session;}

    ProjectStore.Project captureProject()throws IOException {
        if(selectedProject==null)selectedProject=projects.create("工程 "+new SimpleDateFormat("yyyy-MM-dd HH:mm:ss",Locale.ROOT).format(new Date()));
        return selectedProject;
    }

    void startCapture(LidarLan.Link link,String lidar)throws Exception {
        // The UI has already started the foreground service while visible.
        session.stop();
        if(liveLink!=null)lan.release();
        liveLink=link;
        try{
            lan.bind(link,()->control.execute(()->{
                if(liveLink!=link)return;
                session.error="局域网已断开或手机 IP 已变化，请重新连接以开始新分段";
                session.interrupt("lan_lost");
                releaseCapture();
            }));
            session.startProjectLive(projects,captureProject(),link.host(),lidar,link.wifi?"wifi":"ethernet");
        }catch(Exception e){releaseCapture();throw e;}
    }

    void stopCapture(){
        session.stop();
        releaseCapture();
    }
    void releaseCapture(){
        liveLink=null;
        lan.release();
        stopService(new Intent(this,CaptureService.class));
    }
    @Override public void onTerminate(){control.execute(()->{stopCapture();session.close();});control.shutdown();super.onTerminate();}
}
