package com.pointtrail.android;

import android.os.SystemClock;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.List;

final class QualityLog {
    private static final String[] COUNTERS={"crcWarnings","imuGaps","invalid","outOfOrder","reordered",
            "imuDuplicateTimestamps","pointDuplicatePackets",
            "inputDropped","recordingDropped","previewDropped"};
    private final File file;
    private final long start=SystemClock.elapsedRealtime();
    private JSONObject previous=new JSONObject();

    QualityLog(File file){this.file=file;}

    JSONObject write(String type,String reason,JSONObject data,PcapReplay replay)throws IOException {
        JSONObject row=ProjectStore.object("type",type,"reason",reason,"wallTimeMs",System.currentTimeMillis(),
                "elapsedMs",SystemClock.elapsedRealtime()-start,"telemetry",data);
        if(replay!=null)ProjectStore.put(row,"replay",ProjectStore.object(
                "pointSent",replay.pointPackets(),"imuSent",replay.imuPackets(),
                "seconds",replay.elapsedSeconds(),"rate",replay.rate()));
        ProjectStore.append(file,row);
        return row;
    }

    void sample(JSONObject data,PcapReplay replay)throws IOException {
        List<String> changes=new ArrayList<>();
        for(String key:COUNTERS){
            long delta=data.optLong(key)-previous.optLong(key);
            if(delta>0)changes.add(key+" +"+delta);
        }
        boolean stalled=data.optBoolean("stalled");
        if(stalled!=previous.optBoolean("stalled"))changes.add(stalled?"stream_stalled":"stream_resumed");
        boolean tracked=data.optBoolean("tracked");
        if(tracked!=previous.optBoolean("tracked"))changes.add(tracked?"tracking_acquired":"tracking_lost");
        String command=data.optString("command");
        if(!command.isEmpty()&&!command.equals(previous.optString("command")))changes.add(command);
        write(changes.isEmpty()?"sample":"event",String.join(" · ",changes),data,replay);
        previous=data;
    }

    /** Keep recent events and the latest sample without loading the complete timeline into memory. */
    static List<JSONObject> recent(File file,int limit)throws IOException {
        ArrayDeque<JSONObject> events=new ArrayDeque<>();
        JSONObject lastSample=null;
        if(!file.isFile())return new ArrayList<>();
        try(BufferedReader in=new BufferedReader(new InputStreamReader(new FileInputStream(file),StandardCharsets.UTF_8))){
            String line;
            while((line=in.readLine())!=null){
                try{
                    JSONObject row=new JSONObject(line);
                    if(row.optString("type").equals("sample")){lastSample=row;continue;}
                    if(events.size()==limit)events.removeFirst();
                    events.addLast(row);
                }catch(JSONException ignored){/* A process interruption can truncate the last row. */}
            }
        }
        if(lastSample!=null&&(events.isEmpty()||lastSample.optLong("wallTimeMs")>events.getLast().optLong("wallTimeMs")))events.addLast(lastSample);
        List<JSONObject> result=new ArrayList<>(events);
        java.util.Collections.reverse(result);
        return result;
    }
}
