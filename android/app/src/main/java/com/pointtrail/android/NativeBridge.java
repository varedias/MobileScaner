package com.pointtrail.android;
import java.nio.ByteBuffer;
final class NativeBridge {
    static { System.loadLibrary("pointtrail_jni"); }
    static native boolean start(String configPath,String lidarIp);
    static native boolean startProject(String config,String ip,String map,String trajectory,String raw,String host);
    static native int openArchive(String map,String engine);
    static native byte[] discoveryRequest(int sequence);
    static native boolean isMid360Discovery(byte[] response,int length,int sequence);
    static native boolean demo();
    /** External live source: start SLAM without opening Livox SDK sockets (feed via ingest). */
    static native boolean startIngest(String map,String trajectory);
    /** Push one raw Livox SDK2 UDP payload (points or IMU) into the external live pipeline. */
    static native void ingest(int handle,byte[] data,int size,boolean imu);
    static native void stop();
    static native String status();
    static native String telemetry();
    static native String engines();
    static native boolean selectEngine(String id);
    static native long[] readPreview(ByteBuffer destination,long session,long sequence);
    static native long[] readPreviewChunk(ByteBuffer destination,long session,long revision,long offset);
    static native int copyPoints(ByteBuffer destination);
    static native boolean save(String path);
}
