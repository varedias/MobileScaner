package com.pointtrail.android;

import android.os.SystemClock;
import java.io.*;
import java.net.*;
import java.util.concurrent.locks.LockSupport;

/** Sends original recorded SDK2 payloads through the same SDK UDP sockets used by the live app. */
final class PcapReplay implements AutoCloseable {
    private volatile boolean running=true,finished=false;
    private volatile String error="";
    private volatile int sent;
    private volatile int pointSent,imuSent;
    private volatile double elapsed;
    private final ReplayClock clock;
    private final Thread thread;
    PcapReplay(File file,File directory,double speed,double maxSeconds)throws Exception {
        this(file,directory,speed,maxSeconds,new JniSlamBackend());
    }
    PcapReplay(File file,File directory,double speed,double maxSeconds,SlamBackend backend)throws Exception {
        this(file,directory,speed,maxSeconds,backend,null);
    }
    PcapReplay(File file,File directory,double speed,double maxSeconds,SlamBackend backend,ProjectStore.Segment segment)throws Exception {
        clock=new ReplayClock(speed);
        PcapReader reader=new PcapReader(file);PcapReader.Datagram first;
        try{do{first=reader.next();}while(first!=null&&!PcapReader.sensor(first));if(first==null)throw new IOException("PCAP 中没有 Mid-360 点云/IMU UDP 数据");}
        catch(Exception e){reader.close();throw e;}
        try{
            String config=SdkConfig.write(directory,"127.0.0.1","127.0.0.2").getAbsolutePath();
            boolean started=segment==null?backend.startLive(config,"127.0.0.2"):
                    backend.startProject(config,"127.0.0.2","127.0.0.1",segment,false);
            if(!started)throw new IOException("PCAP 回放的 SDK 初始化失败："+backend.telemetry().diagnostics);
        }catch(Exception e){reader.close();throw e;}
        final PcapReader.Datagram start=first;
        thread=new Thread(()->play(reader,start,maxSeconds),"pcap-udp-replay");thread.start();
    }
    private void play(PcapReader reader,PcapReader.Datagram first,double maxSeconds){
        try(PcapReader source=reader;
            DatagramSocket points=new DatagramSocket(new InetSocketAddress("127.0.0.2",56300));
            DatagramSocket imu=new DatagramSocket(new InetSocketAddress("127.0.0.2",56400))){
            long begin=first.captureNs;clock.start(SystemClock.elapsedRealtimeNanos());PcapReader.Datagram d=first;InetAddress host=InetAddress.getByName("127.0.0.1");
            while(running&&d!=null){
                if(PcapReader.sensor(d)&&d.sourceIp==first.sourceIp){
                    double seconds=(d.captureNs-begin)*1e-9;if(maxSeconds>0&&seconds>maxSeconds)break;
                    long wait;
                    while(running&&(wait=clock.remaining(d.captureNs-begin,SystemClock.elapsedRealtimeNanos()))>0)LockSupport.parkNanos(Math.min(wait,10_000_000));
                    if(!running)break;
                    DatagramSocket socket=d.sourcePort==56300?points:imu;
                    socket.send(new DatagramPacket(d.payload,d.payload.length,host,d.sourcePort+1));++sent;elapsed=seconds;
                    if(d.sourcePort==56300)++pointSent;else ++imuSent;
                }
                d=source.next();
            }
        }catch(Exception e){if(running)error=e.toString();}finally{finished=true;}
    }
    boolean finished(){return finished;}
    boolean failed(){return !error.isEmpty();}
    int pointPackets(){return pointSent;}
    int imuPackets(){return imuSent;}
    double rate(){return clock.rate();}
    void setRate(double speed){clock.rate(speed,SystemClock.elapsedRealtimeNanos());LockSupport.unpark(thread);}
    double elapsedSeconds(){return elapsed;}
    String summary(){return String.format(java.util.Locale.ROOT,"PCAP %.2f× · %s · %.1f s · %d 包",rate(),error.isEmpty()?(finished?"发送结束":"回放中"):error,elapsed,sent);}
    @Override public void close(){running=false;thread.interrupt();try{thread.join(2000);}catch(InterruptedException e){Thread.currentThread().interrupt();}}
}
