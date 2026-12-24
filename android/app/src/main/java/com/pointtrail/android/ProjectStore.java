package com.pointtrail.android;

import android.util.AtomicFile;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.*;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.*;
import java.util.function.LongConsumer;

/** An app-private project index and independent, recoverable acquisition segments. */
final class ProjectStore {
    static final class Project {
        final File dir;
        final String name;
        final long created;
        Project(File dir,JSONObject meta){
            this.dir=dir;
            name=meta.optString("name",dir.getName());
            created=meta.optLong("createdMs");
        }
    }

    static final class Segment {
        final File dir;
        final Project project;
        final JSONObject meta;
        Segment(Project project,File dir,JSONObject meta){
            this.project=project;
            this.dir=dir;
            this.meta=meta;
        }
        File map(){return new File(dir,"map.ptm");}
        File trajectory(){return new File(dir,"trajectory.csv");}
        File quality(){return new File(dir,"quality.jsonl");}
        File raw(){return new File(dir,"capture.pcap");}
        File metadata(){return new File(dir,"segment.json");}
        String engine(){return meta.optString("engine");}
        String source(){return meta.optString("source");}
        String state(){return meta.optString("state");}
        String kind(){return meta.optString("kind");}
        long created(){return meta.optLong("createdMs");}
    }

    private final File root;
    ProjectStore(File root){this.root=root;}

    synchronized Project create(String name)throws IOException {
        File dir=new File(root,UUID.randomUUID().toString());
        if(!dir.mkdirs())throw new IOException("无法建立工程目录");
        JSONObject meta=object("version",1,"name",name,"createdMs",System.currentTimeMillis());
        write(new File(dir,"project.json"),meta);
        return new Project(dir,meta);
    }

    synchronized Segment begin(Project project,String engine,String kind,String source,JSONObject input)throws IOException {
        File dir=new File(new File(project.dir,"segments"),UUID.randomUUID().toString());
        if(!dir.mkdirs())throw new IOException("无法建立分段目录");
        Segment segment=new Segment(project,dir,object("version",1,"id",dir.getName(),"engine",engine,
                "appVersion",BuildConfig.VERSION_NAME,"appBuild",BuildConfig.VERSION_CODE,
                "deviceProfile","livox_mid360","imuCrcPolicy","compatible_nonzero",
                "kind",kind,"source",source,"input",input,"createdMs",System.currentTimeMillis(),
                "frame","segment_local_m","state",kind.equals("pcap")?"importing":"recording"));
        write(segment.metadata(),segment.meta);
        return segment;
    }

    synchronized void importPcap(Segment segment,InputStream source,LongConsumer progress)throws IOException {
        if(source==null)throw new IOException("无法读取 PCAP");
        File partial=new File(segment.dir,"capture.pcap.partial");
        MessageDigest digest;
        try{digest=MessageDigest.getInstance("SHA-256");}
        catch(java.security.NoSuchAlgorithmException e){throw new IllegalStateException(e);}
        long copied=0;
        try{
            try(InputStream in=source;FileOutputStream out=new FileOutputStream(partial)){
                byte[] buffer=new byte[256*1024];
                int count;
                while((count=in.read(buffer))!=-1){
                    out.write(buffer,0,count);
                    digest.update(buffer,0,count);
                    copied+=count;
                    progress.accept(copied);
                }
                out.getFD().sync();
            }
            if(!partial.renameTo(segment.raw()))throw new IOException("无法提交原始 PCAP");
        }finally{
            if(partial.exists())partial.delete();
        }
        StringBuilder hash=new StringBuilder(64);
        for(byte b:digest.digest())hash.append(String.format(Locale.ROOT,"%02x",b&255));
        put(segment.meta,"inputBytes",copied);
        put(segment.meta,"inputSha256",hash.toString());
        put(segment.meta,"state","recording");
        write(segment.metadata(),segment.meta);
    }

    synchronized void finish(Segment segment,String state,String reason,JSONObject summary)throws IOException {
        IOException syncFailure=null;
        for(File file:new File[]{segment.map(),segment.trajectory(),segment.quality(),segment.raw()}){
            if(!file.isFile())continue;
            try(RandomAccessFile out=new RandomAccessFile(file,"rw")){out.getFD().sync();}
            catch(IOException e){if(syncFailure==null)syncFailure=e;}
        }
        put(segment.meta,"state",syncFailure==null?state:"failed");
        put(segment.meta,"endReason",syncFailure==null?reason:"disk_sync_failed");
        put(segment.meta,"endedMs",System.currentTimeMillis());
        put(segment.meta,"summary",summary);
        write(segment.metadata(),segment.meta);
        if(syncFailure!=null)throw syncFailure;
    }

    synchronized List<Project> projects(){
        List<Project> result=new ArrayList<>();
        File[] dirs=root.listFiles(File::isDirectory);
        if(dirs!=null)for(File dir:dirs){
            try{result.add(new Project(dir,read(new File(dir,"project.json"))));}
            catch(IOException|JSONException e){android.util.Log.w("PointTrail","读取工程失败 "+dir,e);}
        }
        result.sort(Comparator.comparingLong((Project p)->p.created).reversed());
        return result;
    }

    synchronized List<Segment> segments(Project project){
        List<Segment> result=new ArrayList<>();
        File[] dirs=new File(project.dir,"segments").listFiles(File::isDirectory);
        if(dirs!=null)for(File dir:dirs){
            try{result.add(new Segment(project,dir,read(new File(dir,"segment.json"))));}
            catch(IOException|JSONException e){android.util.Log.w("PointTrail","读取分段失败 "+dir,e);}
        }
        result.sort(Comparator.comparingLong(Segment::created).reversed());
        return result;
    }

    synchronized void recover(){
        for(Project project:projects())for(Segment segment:segments(project)){
            if(!segment.state().equals("importing")&&!segment.state().equals("recording"))continue;
            try{
                new File(segment.dir,"capture.pcap.partial").delete();
                endPartialLine(segment.quality());
                append(segment.quality(),object("type","interrupted","wallTimeMs",System.currentTimeMillis(),
                        "reason","process_restart"));
                finish(segment,"interrupted","process_restart",new JSONObject());
            }catch(IOException e){android.util.Log.w("PointTrail","标记中断工程失败 "+segment.dir,e);}
        }
    }

    private static void endPartialLine(File file)throws IOException {
        if(!file.isFile())return;
        try(RandomAccessFile out=new RandomAccessFile(file,"rw")){
            long length=out.length();
            if(length==0)return;
            out.seek(length-1);
            if(out.read()!='\n')out.write('\n');
        }
    }

    static void append(File file,JSONObject row)throws IOException {
        try(FileOutputStream out=new FileOutputStream(file,true)){
            out.write((row.toString()+"\n").getBytes(StandardCharsets.UTF_8));
        }
    }

    static void recordMapRecovery(Segment segment,long points)throws IOException {
        if(segment.meta.optBoolean("mapTailIgnored"))return;
        append(segment.quality(),object("type","recovery","reason","map_tail_ignored",
                "wallTimeMs",System.currentTimeMillis(),"telemetry",object("totalPoints",points)));
        JSONObject meta;
        try{meta=read(segment.metadata());}
        catch(JSONException e){throw new IOException("分段元数据无法读取",e);}
        put(meta,"mapTailIgnored",true);
        put(meta,"recoveredPoints",points);
        write(segment.metadata(),meta);
        put(segment.meta,"mapTailIgnored",true);
        put(segment.meta,"recoveredPoints",points);
    }

    /**
     * Flutter 迁移阶段一只打包核心分段数据（工程元数据、点云、轨迹、质量记录、原始录包）。
     * 巡检标注与现场证据属于第二阶段，不在此 ZIP 中伪造。
     */
    static void exportSegment(Segment segment,File destination)throws IOException {
        try(java.util.zip.ZipOutputStream zip=new java.util.zip.ZipOutputStream(new BufferedOutputStream(new FileOutputStream(destination)))){
            for(File file:new File[]{new File(segment.project.dir,"project.json"),segment.metadata(),
                    segment.map(),segment.trajectory(),segment.quality(),segment.raw()}){
                if(!file.isFile())continue;
                zip.putNextEntry(new java.util.zip.ZipEntry(file.getName()));
                try(InputStream in=new FileInputStream(file)){
                    byte[] buffer=new byte[128*1024];int count;
                    while((count=in.read(buffer))!=-1)zip.write(buffer,0,count);
                }
                zip.closeEntry();
            }
        }
    }

    private static JSONObject read(File file)throws IOException,JSONException {
        return new JSONObject(new String(new AtomicFile(file).readFully(),StandardCharsets.UTF_8));
    }

    private static void write(File file,JSONObject meta)throws IOException {
        AtomicFile atomic=new AtomicFile(file);
        FileOutputStream out=atomic.startWrite();
        try{out.write(meta.toString().getBytes(StandardCharsets.UTF_8));atomic.finishWrite(out);}
        catch(IOException|RuntimeException e){atomic.failWrite(out);throw e;}
    }

    static JSONObject object(Object... entries){
        JSONObject json=new JSONObject();
        for(int i=0;i<entries.length;i+=2)put(json,(String)entries[i],entries[i+1]);
        return json;
    }

    static void put(JSONObject target,String key,Object value){
        try{target.put(key,value);}
        catch(JSONException e){throw new IllegalArgumentException(key,e);}
    }
}
