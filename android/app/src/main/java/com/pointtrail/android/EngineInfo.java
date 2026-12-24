package com.pointtrail.android;

import org.json.JSONObject;

final class EngineInfo {
    final String id,name,description,matchLabel;
    EngineInfo(JSONObject json){id=json.optString("id");name=json.optString("name");description=json.optString("description");matchLabel=json.optString("matchLabel","有效约束");}
    @Override public String toString(){return name;}
}
