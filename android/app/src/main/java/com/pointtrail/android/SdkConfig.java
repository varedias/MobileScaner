package com.pointtrail.android;

import org.json.JSONArray;
import org.json.JSONObject;
import java.io.File;
import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;

/** Configuration shared by the app and SDK transport instrumentation. */
final class SdkConfig {
    static File write(File directory,String phoneIp,String lidarIp)throws Exception{
        JSONObject net=new JSONObject();net.put("cmd_data_port",56100);net.put("push_msg_port",56200);net.put("point_data_port",56300);net.put("imu_data_port",56400);net.put("log_data_port",56500);
        JSONObject local=new JSONObject();local.put("host_ip",phoneIp);local.put("lidar_ip",new JSONArray().put(lidarIp));local.put("cmd_data_port",56101);local.put("push_msg_port",56201);local.put("point_data_port",56301);local.put("imu_data_port",56401);local.put("log_data_port",56501);
        JSONObject mid=new JSONObject();mid.put("lidar_net_info",net);mid.put("host_net_info",new JSONArray().put(local));
        JSONObject all=new JSONObject();all.put("MID360",mid);
        // These keys are at the document root in the pinned SDK2 ParseCfgFile implementation.
        all.put("lidar_log_enable",false);all.put("lidar_log_cache_size_MB",0);all.put("lidar_log_path",directory.getAbsolutePath());
        File f=new File(directory,"mid360.json");try(FileOutputStream out=new FileOutputStream(f)){out.write(all.toString(2).getBytes(StandardCharsets.UTF_8));}return f;
    }
}
