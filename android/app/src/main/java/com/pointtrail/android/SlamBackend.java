package com.pointtrail.android;

import java.nio.ByteBuffer;
import java.util.List;

/** Algorithm/session port; it has no Android View, OpenGL or camera dependency. */
interface SlamBackend {
    List<EngineInfo> engines();
    boolean selectEngine(String id);
    boolean startLive(String config,String lidarIp);
    boolean startProject(String config,String lidarIp,String host,ProjectStore.Segment segment,boolean record);
    int openArchive(ProjectStore.Segment segment);
    boolean startDemo();
    void stop();
    EngineStatus telemetry();
    long[] readPreview(ByteBuffer destination,long session,long sequence);
    long[] readPreviewChunk(ByteBuffer destination,long session,long revision,long offset);
    boolean save(String path);
}
