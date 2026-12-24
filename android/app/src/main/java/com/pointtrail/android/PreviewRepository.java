package com.pointtrail.android;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.ScheduledFuture;
import java.util.concurrent.TimeUnit;

/** Bounded chunk transfer. Backpressure pauses copying; native history remains complete. */
final class PreviewRepository implements PreviewSource,AutoCloseable {
    static final int CHUNK_POINTS=65536;
    interface Reader {long[] read(ByteBuffer destination,long session,long revision,long offset);}
    private final Reader reader;
    private final ScheduledExecutorService executor=Executors.newSingleThreadScheduledExecutor(r->new Thread(r,"pointtrail-preview"));
    private final ArrayBlockingQueue<ByteBuffer> pool=new ArrayBlockingQueue<>(3);
    private final ArrayBlockingQueue<Frame> pending=new ArrayBlockingQueue<>(3);
    private ScheduledFuture<?> task;
    private boolean closed,active;
    private int interval=100;
    private long session=-1,sequence=-1,revision=-1,offset=0;
    private volatile String error="";
    PreviewRepository(Reader reader){this.reader=reader;for(int i=0;i<3;i++)pool.add(ByteBuffer.allocateDirect(CHUNK_POINTS*16).order(ByteOrder.nativeOrder()));}
    public synchronized void resume(){if(closed)return;active=true;schedule();}
    public synchronized void pause(){active=false;if(task!=null)task.cancel(false);task=null;}
    public synchronized void interval(int value){value=Math.max(50,Math.min(1000,value));if(interval!=value){interval=value;if(active)schedule();}}
    private void schedule(){if(task!=null)task.cancel(false);task=executor.scheduleWithFixedDelay(this::poll,0,interval,TimeUnit.MILLISECONDS);}
    synchronized void invalidate(){if(closed)return;executor.execute(()->{session=sequence=revision=-1;offset=0;Frame old;while((old=pending.poll())!=null)old.close();poll();});}
    public void rewind(){invalidate();}
    private void poll(){ByteBuffer buffer=pool.poll();if(buffer==null)return;boolean owned=true;try{
        for(int batch=0;batch<3;batch++){
            if(batch>0){buffer=pool.poll();if(buffer==null)return;owned=true;}
            buffer.clear();long[] h=reader.read(buffer,session,revision,offset);if(h==null||h.length!=6||h[2]<0||h[2]>CHUNK_POINTS||h[4]<0||h[4]+h[2]>h[5])throw new IllegalStateException("预览分块格式无效");
            if(h[0]==session&&h[3]==revision&&h[2]==0&&h[1]==sequence)return;
            buffer.limit((int)h[2]*16);buffer.position(0);ByteBuffer leased=buffer;
            Frame frame=new Frame(h[0],h[1],(int)h[2],h[3],h[4],h[5],buffer,()->pool.offer(leased));
            synchronized(this){if(closed)return;if(!pending.offer(frame))throw new IllegalStateException("预览分块队列已满");owned=false;}
            session=h[0];sequence=h[1];revision=h[3];offset=h[4]+h[2];error="";
            if(offset>=h[5])return;
        }
    }catch(Exception e){error=e.toString();}finally{if(owned)pool.offer(buffer);}}
    public Frame acquireLatest(){return pending.poll();}
    public String error(){return error;}
    public synchronized void close(){if(closed)return;pause();closed=true;executor.shutdown();Frame old;while((old=pending.poll())!=null)old.close();}
}
