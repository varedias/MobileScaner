package com.pointtrail.android;

import android.app.*;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.IBinder;
import android.os.PowerManager;

/** Keeps the live session visible while the operator switches apps or locks the phone. */
public final class CaptureService extends Service {
    private static final String CHANNEL="live_capture";
    static final String STOP="com.pointtrail.android.STOP_CAPTURE";
    static final String HOST="host",LIDAR="lidar",WIFI="wifi";
    private PowerManager.WakeLock wakeLock;

    @Override public int onStartCommand(Intent intent,int flags,int startId){
        if(intent!=null&&STOP.equals(intent.getAction())){
            PointTrailApplication app=(PointTrailApplication)getApplication();
            app.control.execute(app::stopCapture);
            return START_NOT_STICKY;
        }
        PointTrailApplication app=(PointTrailApplication)getApplication();
        if(intent==null||intent.getStringExtra(LIDAR)==null){stopSelf();return START_NOT_STICKY;}
        NotificationManager manager=getSystemService(NotificationManager.class);
        manager.createNotificationChannel(new NotificationChannel(CHANNEL,"Mid-360 实时采集",NotificationManager.IMPORTANCE_LOW));
        int immutable=PendingIntent.FLAG_IMMUTABLE|PendingIntent.FLAG_UPDATE_CURRENT;
        PendingIntent open=PendingIntent.getActivity(this,0,new Intent(this,MainActivity.class)
                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP|Intent.FLAG_ACTIVITY_CLEAR_TOP),immutable);
        PendingIntent stop=PendingIntent.getService(this,1,new Intent(this,CaptureService.class).setAction(STOP),immutable);
        Notification notification=new Notification.Builder(this,CHANNEL).setSmallIcon(android.R.drawable.ic_menu_mylocation)
                .setContentTitle("PointTrail · Mid-360 采集").setContentText("正在记录点云、IMU 和工程质量")
                .setContentIntent(open).setOngoing(true).addAction(new Notification.Action.Builder(
                        android.graphics.drawable.Icon.createWithResource(this,android.R.drawable.ic_menu_close_clear_cancel),"停止采集",stop).build()).build();
        if(Build.VERSION.SDK_INT>=29)startForeground(31,notification,ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE);
        else startForeground(31,notification);
        if(wakeLock==null){
            wakeLock=getSystemService(PowerManager.class).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK,"PointTrail:LiveCapture");
            wakeLock.acquire();
        }
        String requested=intent.getStringExtra(HOST),peer=intent.getStringExtra(LIDAR);
        boolean wifi=intent.getBooleanExtra(WIFI,true);
        app.control.execute(()->{
            SlamSession session=app.session();
            try{
                LidarLan.Link link=app.lan.find(wifi,requested,LidarLan.ipv4(peer));
                app.startCapture(link,peer);
            }catch(Exception e){
                session.error="连接失败 · "+e.getMessage();
                app.releaseCapture();
            }finally{session.finishOperation();}
        });
        return START_NOT_STICKY;
    }
    @Override public void onDestroy(){
        if(wakeLock!=null){wakeLock.release();wakeLock=null;}
        super.onDestroy();
    }
    @Override public IBinder onBind(Intent intent){return null;}
}
