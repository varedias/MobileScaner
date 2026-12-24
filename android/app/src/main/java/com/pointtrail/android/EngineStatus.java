package com.pointtrail.android;

import org.json.JSONObject;

/** Typed, backend-neutral UI telemetry; diagnostic prose is never parsed for algorithm state. */
final class EngineStatus {
    final String engineId,error,diagnostics;
    final boolean running,tracked,stalled;
    final long crcWarnings,imuGaps,mapPoints,totalPoints,matches,processed,previewDropped,session;
    final double milliseconds;
    final JSONObject data;
    EngineStatus(JSONObject json){data=json;crcWarnings=json.optLong("crcWarnings");imuGaps=json.optLong("imuGaps");engineId=json.optString("engineId");error=json.optString("error");diagnostics=json.optString("status");running=json.optBoolean("running");tracked=json.optBoolean("tracked");stalled=json.optBoolean("stalled");mapPoints=json.optLong("mapPoints");totalPoints=json.optLong("totalPoints",mapPoints);matches=json.optLong("matches",-1);processed=json.optLong("processed");previewDropped=json.optLong("previewDropped");session=json.optLong("session");milliseconds=json.optDouble("milliseconds",0);}
}
