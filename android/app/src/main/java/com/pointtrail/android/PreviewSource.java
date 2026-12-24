package com.pointtrail.android;

import java.nio.ByteBuffer;
import java.util.concurrent.atomic.AtomicBoolean;

/** Rendering consumes ordered block leases, never a SLAM engine. */
interface PreviewSource {
    void resume();
    void pause();
    void interval(int milliseconds);
    Frame acquireLatest();
    default void rewind(){}
    default String error(){return "";}
    final class Frame implements AutoCloseable {
        final long session,sequence,revision,offset,total;
        final int count;
        final ByteBuffer points;
        private final Runnable release;
        private final AtomicBoolean closed=new AtomicBoolean();
        Frame(long session,long sequence,int count,long revision,long offset,long total,ByteBuffer buffer,Runnable release){this.session=session;this.sequence=sequence;this.count=count;this.revision=revision;this.offset=offset;this.total=total;this.points=buffer.asReadOnlyBuffer().order(java.nio.ByteOrder.nativeOrder());this.release=release;}
        public void close(){if(closed.compareAndSet(false,true))release.run();}
    }
}
