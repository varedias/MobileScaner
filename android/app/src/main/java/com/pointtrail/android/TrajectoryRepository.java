package com.pointtrail.android;

import org.json.JSONArray;
import java.io.File;
import java.io.IOException;
import java.io.FileInputStream;
import java.io.BufferedInputStream;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;
import java.util.function.Supplier;

/** Reads committed trajectory rows independently of the UI and SLAM worker. */
final class TrajectoryRepository implements AutoCloseable {
    record Sample(double time,float x,float y,float z,boolean connected) {}
    record Frame(long session,List<Sample> samples,double length,String status) {
        static final Frame EMPTY=new Frame(-1,Collections.emptyList(),0,"等待运动轨迹");
    }
    record Source(long session,File csv,boolean running,EngineStatus telemetry) {}
    private final Supplier<Source> source;
    private final ScheduledExecutorService worker=Executors.newSingleThreadScheduledExecutor(
            r->new Thread(r,"pointtrail-trajectory"));
    private volatile Frame frame=Frame.EMPTY;
    private final List<Sample> samples=new ArrayList<>();
    private long session=-1,offset;
    private File csv;
    private double previousTime=Double.NEGATIVE_INFINITY,lastSampleTime=Double.NaN,length;
    private boolean connected,headerRead,changed;
    private int invalid;

    TrajectoryRepository(Supplier<Source> source){
        this.source=source;
        worker.scheduleWithFixedDelay(this::poll,0,250,TimeUnit.MILLISECONDS);
    }

    Frame latest(){return frame;}

    private void reset(long epoch,File file){
        session=epoch;csv=file;offset=0;headerRead=false;connected=false;changed=true;
        previousTime=Double.NEGATIVE_INFINITY;lastSampleTime=Double.NaN;length=0;invalid=0;samples.clear();
    }

    private void poll(){
        try{
            Source current=source.get();
            if(current.session()!=session||!java.util.Objects.equals(current.csv(),csv))reset(current.session(),current.csv());
            if(csv!=null){
                if(csv.isFile())readCsv();
            }else if(current.telemetry()!=null){
                EngineStatus status=current.telemetry();
                double time=status.data.optDouble("scanSeconds",Double.NaN);
                if(Double.isFinite(time)&&time!=lastSampleTime){
                    lastSampleTime=time;
                    JSONArray position=status.data.optJSONArray("position");
                    if(position!=null&&position.length()==3)accept(time,status.tracked,
                            position.optDouble(0),position.optDouble(1),position.optDouble(2));
                }
            }
            String message=samples.isEmpty()?(csv!=null&&!csv.isFile()&&!current.running()?"该分段没有轨迹记录":"等待有效跟踪位姿"):
                    String.format(Locale.ROOT,"轨迹 %,d 个位姿 · 已记录路程 %.2f m",samples.size(),length);
            if(invalid>0)message+=" · 已跳过 "+invalid+" 条无效记录";
            publish(message);
        }catch(IOException|RuntimeException error){
            connected=false;
            publish("轨迹读取失败 · "+error.getMessage());
        }
    }

    private void readCsv()throws IOException {
        try(FileInputStream stream=new FileInputStream(csv)){
            long size=stream.getChannel().size();
            if(size<offset)reset(session,csv);
            stream.getChannel().position(offset);
            BufferedInputStream input=new BufferedInputStream(stream,64*1024);
            long position=offset;
            for(int rows=0;rows<4096&&position<size;rows++){
                long begin=position;
                StringBuilder line=new StringBuilder();
                boolean complete=false;
                while(position<size){
                    int value=input.read();
                    if(value<0)break;
                    position++;
                    if(value=='\n'){complete=true;break;}
                    if(line.length()>=4096)throw new IOException("轨迹记录行过长");
                    if(value!='\r')line.append((char)value);
                }
                if(!complete){offset=begin;break;}
                offset=position;
                if(!headerRead){
                    if(!line.toString().startsWith("scan_s,tracked,x_m,y_m,z_m,")){
                        offset=begin;throw new IOException("不支持的轨迹表头");
                    }
                    headerRead=true;continue;
                }
                String[] fields=line.toString().split(",",6);
                try{
                    if(fields.length<6||!fields[1].equals("0")&&!fields[1].equals("1"))throw new NumberFormatException();
                    accept(Double.parseDouble(fields[0]),fields[1].equals("1"),Double.parseDouble(fields[2]),
                            Double.parseDouble(fields[3]),Double.parseDouble(fields[4]));
                }catch(NumberFormatException error){invalid++;connected=false;changed=true;}
            }
        }
    }

    private void accept(double time,boolean tracked,double x,double y,double z){
        boolean valid=Double.isFinite(time)&&Float.isFinite((float)x)&&Float.isFinite((float)y)&&Float.isFinite((float)z);
        if(!valid){invalid++;connected=false;changed=true;return;}
        if(time<=previousTime){invalid++;connected=false;changed=true;return;}
        boolean join=connected&&time-previousTime<=1;
        previousTime=time;
        connected=tracked;
        if(!tracked)return;
        Sample next=new Sample(time,(float)x,(float)y,(float)z,join);
        if(join&&!samples.isEmpty()){
            Sample before=samples.get(samples.size()-1);
            length+=Math.sqrt(Math.pow(x-before.x(),2)+Math.pow(y-before.y(),2)+Math.pow(z-before.z(),2));
        }
        samples.add(next);changed=true;
    }

    private void publish(String status){
        if(!changed&&frame.status().equals(status))return;
        List<Sample> snapshot=changed?Collections.unmodifiableList(new ArrayList<>(samples)):frame.samples();
        frame=new Frame(session,snapshot,length,status);
        changed=false;
    }

    @Override public void close(){worker.shutdownNow();}
}
