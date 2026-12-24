package com.pointtrail.android;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.database.Cursor;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.provider.OpenableColumns;
import android.util.Log;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/**
 * Flutter 迁移层：把原来的 Android 会话/工程/回放能力暴露给 Dart UI。
 * 算法、OpenGL 预览与文件格式沿用 0.11.1 的生产实现；本类只做线程编排与 JSON 契约。
 */
final class PointTrailBridge implements MethodChannel.MethodCallHandler {
    private static final String TAG = "PointTrailBridge";
    static final String CHANNEL = "com.pointtrail/bridge";
    private static final String PREFS = "pointtrail_flutter";
    private static final int REQ_PCAP = 22;
    private static final int REQ_EXPORT = 21;
    private static final int REQ_NOTIFICATIONS = 23;
    private static final double MIN_RATE = 0.10, MAX_RATE = 10.0;

    private final Activity activity;
    private final PointTrailApplication app;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService io = Executors.newSingleThreadExecutor(r -> {
        Thread t = new Thread(r, "pointtrail-flutter-io");
        t.setDaemon(true);
        return t;
    });
    private CloudView cloud;
    private MethodChannel channel;
    private MethodChannel.Result pendingPcapResult;
    private MethodChannel.Result pendingExportResult;
    private File pendingExportFile;
    private boolean disposed;

    PointTrailBridge(Activity activity, PointTrailApplication app) {
        this.activity = activity;
        this.app = app;
    }

    void attachChannel(MethodChannel value) {
        channel = value;
    }

    void setCloud(CloudView value) {
        cloud = value;
    }

    CloudView cloud() {
        return cloud;
    }

    void notifyMapTap() {
        if (channel != null && !disposed) {
            channel.invokeMethod("onMapTap", null);
        }
    }

    void notifyNewMap() {
        if (channel != null && !disposed) {
            channel.invokeMethod("onNewMap", null);
        }
    }

    private SharedPreferences prefs() {
        return activity.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
    }

    private float replayRate() {
        float value = prefs().getFloat("replay_rate", 0.25f);
        return (float) Math.max(MIN_RATE, Math.min(MAX_RATE, value));
    }

    private static String error(String message) {
        JSONObject o = new JSONObject();
        try {
            o.put("ok", false);
            o.put("error", message == null || message.isEmpty() ? "未知错误" : message);
        } catch (JSONException ignored) {
        }
        return o.toString();
    }

    private static String error(Throwable t) {
        String message = t.getMessage();
        return error(message == null || message.isEmpty() ? t.getClass().getSimpleName() : message);
    }

    private void reply(MethodChannel.Result result, String json) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            result.success(json);
        } else {
            main.post(() -> result.success(json));
        }
    }

    @Override
    public void onMethodCall(MethodCall call, MethodChannel.Result result) {
        if (!"status".equals(call.method)) Log.i(TAG, "call " + call.method + " args=" + call.arguments);
        try {
            switch (call.method) {
                case "bootstrap":
                    result.success(bootstrap().toString());
                    break;
                case "status":
                    result.success(status().toString());
                    break;
                case "engines":
                    result.success(enginesPayload().toString());
                    break;
                case "selectEngine":
                    selectEngine(stringArg(call.arguments), result);
                    break;
                case "startDemo":
                    startDemo(result);
                    break;
                case "pickPcap":
                    pickPcap(result);
                    break;
                case "importPcapPath":
                    importPcapPath(call.arguments, result);
                    break;
                case "stop":
                    stop(result);
                    break;
                case "setReplayRate":
                    setReplayRate(call.arguments, result);
                    break;
                case "visual":
                    result.success(visualPayload().toString());
                    break;
                case "setVisual":
                    setVisual(call.arguments, result);
                    break;
                case "resetVisual":
                    resetVisual(result);
                    break;
                case "fit":
                    cloudAction("fit", result);
                    break;
                case "focusMainCloud":
                    cloudAction("focus", result);
                    break;
                case "resetCamera":
                    cloudAction("resetCamera", result);
                    break;
                case "setPreviewPaused":
                    setPreviewPaused(call.arguments, result);
                    break;
                case "exportPcd":
                    exportPcd(result);
                    break;
                case "savePcd":
                    savePcd(stringArg(call.arguments), result);
                    break;
                case "snapshotPcd":
                    snapshotPcd(call.arguments, result);
                    break;
                case "projects":
                    projects(result);
                    break;
                case "newProject":
                    newProject(stringArg(call.arguments), result);
                    break;
                case "selectProject":
                    selectProject(stringArg(call.arguments), result);
                    break;
                case "openSegment":
                    segmentAction(call.arguments, "open", result);
                    break;
                case "rerunSegment":
                    segmentAction(call.arguments, "rerun", result);
                    break;
                case "quality":
                    quality(call.arguments, result);
                    break;
                case "exportSegment":
                    segmentAction(call.arguments, "exportSegment", result);
                    break;
                case "exportQuality":
                    segmentAction(call.arguments, "exportQuality", result);
                    break;
                case "discover":
                    discover(call.arguments, result);
                    break;
                case "startLive":
                    startLive(call.arguments, result);
                    break;
                case "notices":
                    notices(result);
                    break;
                default:
                    result.notImplemented();
            }
        } catch (Throwable t) {
            Log.w(TAG, "bridge call failed: " + call.method, t);
            result.success(error(t));
        }
    }

    // ---------------------------------------------------------------------------------------
    // Argument helpers

    private static String stringArg(Object arguments) {
        if (arguments == null) return "";
        if (arguments instanceof String) return (String) arguments;
        if (arguments instanceof Map) {
            Object value = ((Map<?, ?>) arguments).get("value");
            if (value == null) value = ((Map<?, ?>) arguments).get("id");
            if (value == null) value = ((Map<?, ?>) arguments).get("name");
            if (value == null) value = ((Map<?, ?>) arguments).get("path");
            if (value == null) value = ((Map<?, ?>) arguments).get("projectId");
            return value == null ? "" : String.valueOf(value);
        }
        return String.valueOf(arguments);
    }

    @SuppressWarnings("unchecked")
    private static Map<String, Object> mapArg(Object arguments) {
        if (arguments instanceof Map) return (Map<String, Object>) arguments;
        return null;
    }

    private static String mapString(Map<String, Object> map, String key, String fallback) {
        if (map == null) return fallback;
        Object value = map.get(key);
        return value == null ? fallback : String.valueOf(value);
    }

    private static boolean mapBool(Map<String, Object> map, String key, boolean fallback) {
        if (map == null) return fallback;
        Object value = map.get(key);
        return value instanceof Boolean ? (Boolean) value : fallback;
    }

    private static double clampRate(double value) {
        if (!Double.isFinite(value)) return 0.25;
        return Math.max(MIN_RATE, Math.min(MAX_RATE, value));
    }

    // ---------------------------------------------------------------------------------------
    // Bootstrap / payloads

    private static JSONObject engineJson(EngineInfo info) throws JSONException {
        JSONObject o = new JSONObject();
        o.put("id", info.id);
        o.put("name", info.name);
        o.put("description", info.description);
        o.put("matchLabel", info.matchLabel);
        return o;
    }

    private JSONObject enginesPayload() throws JSONException {
        SlamSession session = app.session();
        JSONArray engines = new JSONArray();
        for (EngineInfo info : session.engines()) engines.put(engineJson(info));
        JSONObject o = new JSONObject();
        o.put("ok", true);
        o.put("engines", engines);
        o.put("engineId", session.engineId());
        return o;
    }

    private JSONObject prefsJson() throws JSONException {
        JSONObject o = new JSONObject();
        o.put("replayRate", replayRate());
        o.put("lidar", prefs().getString("lidar", "192.168.1.100"));
        o.put("wifi", prefs().getBoolean("wifi", true));
        return o;
    }

    private JSONObject visualPayload() throws JSONException {
        JSONObject o = new JSONObject();
        o.put("ok", true);
        // Bootstrap runs before the Flutter platform view exists, so fall back to the
        // persisted CloudView settings instead of defaults. Otherwise the Dart UI would
        // drift from the native renderer after a process restart and could overwrite
        // saved display choices (e.g. colour mode) the next time a panel edits a field.
        VisualSettings settings = cloud != null
                ? cloud.visualSettings()
                : VisualSettings.load(activity.getSharedPreferences(VisualSettings.PREFS, Context.MODE_PRIVATE));
        o.put("visual", VisualCodec.toJson(settings));
        return o;
    }

    private JSONObject bootstrap() throws JSONException {
        SlamSession session = app.session();
        JSONObject o = enginesPayload();
        JSONObject visual = visualPayload().getJSONObject("visual");
        o.put("visual", visual);
        o.put("prefs", prefsJson());
        JSONObject appInfo = new JSONObject();
        appInfo.put("name", "点迹 · PointTrail");
        appInfo.put("version", BuildConfig.VERSION_NAME);
        appInfo.put("build", BuildConfig.VERSION_CODE);
        appInfo.put("platform", "android");
        o.put("app", appInfo);
        // App-private directories for the embedded PCD viewer's live snapshots.
        o.put("cacheDir", activity.getCacheDir().getAbsolutePath());
        o.put("filesDir", activity.getFilesDir().getAbsolutePath());
        o.put("engineName", session.engine().name);
        o.put("visualDefaults", VisualCodec.toJson(new VisualSettings()));
        // 自动化验证钩子：adb am start --es pcap_path <path> [--es engine <id>] [--es rate <speed>]
        Intent launch = activity.getIntent();
        if (launch != null) {
            String autoPcap = launch.getStringExtra("pcap_path");
            if (autoPcap != null && !autoPcap.isEmpty()) {
                Log.i(TAG, "bootstrap autoPcap=" + autoPcap + " engine=" + launch.getStringExtra("engine") + " rate=" + launch.getStringExtra("rate"));
                o.put("autoPcap", autoPcap);
                String autoEngine = launch.getStringExtra("engine");
                if (autoEngine != null && !autoEngine.isEmpty()) o.put("autoEngine", autoEngine);
                String autoRate = launch.getStringExtra("rate");
                if (autoRate != null && !autoRate.isEmpty()) {
                    try {
                        o.put("autoRate", clampRate(Double.parseDouble(autoRate)));
                    } catch (NumberFormatException ignored) {
                    }
                }
            }
        }
        return o;
    }

    // ---------------------------------------------------------------------------------------
    // Status

    private static String stateLabel(String value) {
        if (value == null) return "";
        switch (value) {
            case "complete": return "已保存";
            case "interrupted": return "中断";
            case "incomplete": return "未生成可用地图";
            case "failed": return "失败";
            case "importing": return "导入中";
            case "recording": return "记录中";
            default: return value;
        }
    }

    private JSONObject segmentJson(ProjectStore.Segment segment, boolean current) throws JSONException {
        JSONObject o = new JSONObject();
        o.put("projectId", segment.project.dir.getName());
        o.put("projectName", segment.project.name);
        o.put("segmentId", segment.dir.getName());
        o.put("source", segment.source());
        o.put("kind", segment.kind());
        o.put("engine", segment.engine());
        o.put("state", segment.state());
        o.put("stateLabel", stateLabel(segment.state()));
        o.put("created", segment.created());
        o.put("hasMap", segment.map().isFile());
        o.put("hasRaw", segment.raw().isFile());
        o.put("hasQuality", segment.quality().isFile());
        o.put("current", current);
        o.put("canOpen", !current && segment.map().isFile());
        o.put("canRerun", !current && segment.raw().isFile());
        return o;
    }

    private static JSONObject telemetryJson(EngineStatus state) throws JSONException {
        JSONObject tel = new JSONObject();
        tel.put("running", state.running);
        tel.put("tracked", state.tracked);
        tel.put("stalled", state.stalled);
        tel.put("error", state.error);
        tel.put("diagnostics", state.diagnostics);
        tel.put("totalPoints", state.totalPoints);
        tel.put("mapPoints", state.mapPoints);
        tel.put("matches", state.matches);
        tel.put("milliseconds", state.milliseconds);
        tel.put("processed", state.processed);
        tel.put("imuGaps", state.imuGaps);
        tel.put("crcWarnings", state.crcWarnings);
        tel.put("previewDropped", state.previewDropped);
        tel.put("session", state.session);
        tel.put("data", state.data == null ? new JSONObject() : state.data);
        return tel;
    }

    private JSONObject status() throws JSONException {
        SlamSession session = app.session();
        EngineStatus state = session.telemetry();
        EngineInfo engine = session.engine();
        ProjectStore.Segment segment = session.segment();
        PcapReplay replay = session.replay();
        JSONObject o = new JSONObject();
        o.put("ok", true);
        o.put("engineId", session.engineId());
        o.put("engineName", engine.name);
        o.put("matchLabel", engine.matchLabel);
        o.put("active", session.active());
        o.put("busy", session.busy());
        boolean hasPoints = state.totalPoints > 0 || (cloud != null && cloud.loadedPoints() > 0);
        o.put("hasPoints", hasPoints);
        boolean archive = "archive".equals(session.sourceKind);
        o.put("archive", archive);
        o.put("sourceKind", session.sourceKind);
        o.put("sourceName", session.sourceName);
        String error = !session.error.isEmpty() ? session.error : (state.error == null ? "" : state.error);
        o.put("error", error);
        if (session.importProgress != null) o.put("importProgress", session.importProgress);
        o.put("telemetry", telemetryJson(state));

        // Original UI substitutes the saved summary telemetry for archive sessions.
        JSONObject metrics = state.data == null ? new JSONObject() : state.data;
        if (archive && segment != null) {
            JSONObject summary = segment.meta.optJSONObject("summary");
            JSONObject saved = summary == null ? null : summary.optJSONObject("telemetry");
            if (saved != null) metrics = saved;
        }
        o.put("metrics", metrics);

        if (replay != null) {
            JSONObject r = new JSONObject();
            r.put("rate", replay.rate());
            r.put("finished", replay.finished());
            r.put("failed", replay.failed());
            r.put("elapsedSeconds", replay.elapsedSeconds());
            r.put("summary", replay.summary());
            r.put("pointPackets", replay.pointPackets());
            r.put("imuPackets", replay.imuPackets());
            o.put("replay", r);
        }
        if (segment != null) {
            JSONObject seg = segmentJson(segment, true);
            seg.put("canOpen", !session.active() && !session.busy() && segment.map().isFile());
            seg.put("canRerun", !session.active() && !session.busy() && segment.raw().isFile());
            o.put("segment", seg);
        }
        JSONObject trajectory = new JSONObject();
        TrajectoryRepository.Frame frame = session.trajectory().latest();
        boolean available = frame.session() == state.session && !frame.samples().isEmpty();
        trajectory.put("available", available);
        trajectory.put("count", available ? frame.samples().size() : 0);
        trajectory.put("lastTime", available ? frame.samples().get(frame.samples().size() - 1).time() : 0.0);
        trajectory.put("status", frame.status());
        o.put("trajectory", trajectory);

        JSONObject map = new JSONObject();
        if (cloud != null) {
            map.put("legend", cloud.mapLegend());
            map.put("loaded", cloud.loadedPoints());
            map.put("rendered", cloud.renderedPoints());
            map.put("total", cloud.totalPoints());
            map.put("paused", cloud.isPreviewPaused());
            map.put("softwareRenderer", cloud.isSoftwareRenderer());
        } else {
            map.put("legend", "");
            map.put("loaded", 0);
            map.put("rendered", 0);
            map.put("total", state.totalPoints);
            map.put("paused", false);
            map.put("softwareRenderer", false);
        }
        o.put("map", map);
        o.put("prefs", prefsJson());
        if (app.selectedProject != null) {
            o.put("selectedProjectId", app.selectedProject.dir.getName());
            o.put("selectedProjectName", app.selectedProject.name);
        }
        return o;
    }

    // ---------------------------------------------------------------------------------------
    // Engines / demo / stop

    private void selectEngine(String id, MethodChannel.Result result) {
        SlamSession session = app.session();
        if (session.active() || session.busy()) {
            reply(result, error("请先停止当前会话再切换引擎"));
            return;
        }
        if (!session.selectEngine(id)) {
            reply(result, error("引擎不可用或当前会话尚未停止"));
            return;
        }
        activity.getSharedPreferences("session", 0).edit().putString("engine_id", id).apply();
        session.error = "";
        JSONObject o = new JSONObject();
        try {
            o.put("ok", true);
            o.put("engineId", session.engineId());
            o.put("engineName", session.engine().name);
        } catch (JSONException e) {
            reply(result, error(e));
            return;
        }
        reply(result, o.toString());
    }

    private void startDemo(MethodChannel.Result result) {
        final SlamSession session = app.session();
        if (!session.beginOperation()) {
            reply(result, error("当前有操作正在进行，请稍候"));
            return;
        }
        session.error = "";
        app.control.execute(() -> {
            JSONObject o = new JSONObject();
            try {
                app.stopCapture();
                if (!session.startDemo()) throw new IOException(session.telemetry().diagnostics);
                main.post(() -> {
                    cloudNewMap();
                });
                o.put("ok", true);
            } catch (Throwable e) {
                session.error = "启动失败 · " + (e.getMessage() == null ? e.getClass().getSimpleName() : e.getMessage());
                try {
                    o.put("ok", false);
                    o.put("error", session.error);
                } catch (JSONException ignored) {
                }
            } finally {
                session.finishOperation();
            }
            reply(result, o.toString());
        });
    }

    private void stop(MethodChannel.Result result) {
        final SlamSession session = app.session();
        if (!session.beginOperation()) {
            reply(result, error("当前有操作正在进行，请稍候"));
            return;
        }
        app.control.execute(() -> {
            try {
                app.stopCapture();
            } catch (Throwable e) {
                Log.w(TAG, "stop failed", e);
            } finally {
                session.finishOperation();
            }
            main.post(() -> reply(result, "{\"ok\":true}"));
        });
    }

    private void cloudNewMap() {
        CloudView view = cloud;
        if (view != null) {
            view.setPreviewPaused(false);
            view.fitVisible();
        }
        notifyNewMap();
    }

    // ---------------------------------------------------------------------------------------
    // Recording import / replay. Accepted suffixes: .pcap and .zz (a classic PCAP recording that
    // was simply renamed to .zz). The file body is still validated by PcapReader's PCAP magic.

    private static final String[] SUPPORTED_RECORDING_SUFFIXES = {".pcap", ".zz"};

    /** True when the display name is missing/extensionless or ends in .pcap/.zz (case-insensitive). */
    private static boolean isSupportedRecordingName(String name) {
        if (name == null) return true;
        String trimmed = name.trim();
        if (trimmed.isEmpty()) return true;
        String lower = trimmed.toLowerCase(Locale.ROOT);
        // A name without any dot has no suffix to judge; let PcapReader validate the content.
        if (lower.lastIndexOf('.') < 0) return true;
        for (String suffix : SUPPORTED_RECORDING_SUFFIXES) {
            if (lower.endsWith(suffix)) return true;
        }
        return false;
    }

    private static String unsupportedSuffixError() {
        return "仅支持 .pcap 或 .zz 后缀的录包文件（.zz 为 PCAP 格式）";
    }

    private void pickPcap(MethodChannel.Result result) {
        SlamSession session = app.session();
        if (session.busy() || pendingPcapResult != null) {
            reply(result, error("当前有操作正在进行，请稍候"));
            return;
        }
        pendingPcapResult = result;
        try {
            Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT);
            intent.addCategory(Intent.CATEGORY_OPENABLE);
            // Keep the picker unfiltered: Android has no reliable MIME type for .zz and some
            // providers report .pcap as application/octet-stream. The suffix is validated after
            // selection in startReplayFromUri, and the PCAP structure is validated by PcapReader.
            intent.setType("*/*");
            activity.startActivityForResult(intent, REQ_PCAP);
        } catch (RuntimeException e) {
            pendingPcapResult = null;
            reply(result, error("手机没有可用的文件选择器"));
        }
    }

    @SuppressWarnings("unchecked")
    private void importPcapPath(Object arguments, MethodChannel.Result result) {
        String path;
        String name = null;
        if (arguments instanceof Map) {
            Map<String, Object> map = (Map<String, Object>) arguments;
            path = mapString(map, "path", "");
            name = map.get("name") == null ? null : String.valueOf(map.get("name"));
        } else {
            path = stringArg(arguments);
        }
        if (path == null || path.isEmpty()) {
            reply(result, error("未提供 PCAP 路径"));
            return;
        }
        File file = new File(path);
        Log.i(TAG, "importPcapPath path=" + path + " exists=" + file.exists() + " isFile=" + file.isFile()
                + " canRead=" + file.canRead() + " length=" + file.length());
        if (!file.isFile()) {
            reply(result, error("找不到录包文件：" + path));
            return;
        }
        String displayName = name == null || name.isEmpty() ? file.getName() : name;
        if (!isSupportedRecordingName(displayName)) {
            reply(result, error(unsupportedSuffixError()));
            return;
        }
        replayFromSource(result, null, file, displayName, -1);
    }

    private void startReplayFromUri(MethodChannel.Result result, Uri uri) {
        String name = null;
        long size = -1;
        try (Cursor cursor = activity.getContentResolver().query(uri,
                new String[]{OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE}, null, null, null)) {
            if (cursor != null && cursor.moveToFirst()) {
                int n = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME);
                int s = cursor.getColumnIndex(OpenableColumns.SIZE);
                if (n >= 0 && !cursor.isNull(n)) name = cursor.getString(n);
                if (s >= 0 && !cursor.isNull(s)) size = cursor.getLong(s);
            }
        } catch (RuntimeException ignored) {
        }
        if (name == null || name.isEmpty()) name = uri.getLastPathSegment();
        if (name != null && !name.isEmpty() && !isSupportedRecordingName(name)) {
            Log.i(TAG, "rejected unsupported recording suffix: " + name);
            reply(result, error(unsupportedSuffixError()));
            return;
        }
        replayFromSource(result, uri, null, name == null || name.isEmpty() ? "本地录包" : name, size);
    }

    private void replayFromSource(MethodChannel.Result result, Uri uri, File file, String name, long total) {
        final SlamSession session = app.session();
        if (!session.beginOperation()) {
            reply(result, error("当前有操作正在进行，请稍候"));
            return;
        }
        session.error = "";
        session.importProgress = "正在打开录包…";
        io.execute(() -> {
            JSONObject o = new JSONObject();
            try {
                app.stopCapture();
                ProjectStore.Project project = app.captureProject();
                InputStream input;
                if (uri != null) {
                    input = activity.getContentResolver().openInputStream(uri);
                } else {
                    input = new FileInputStream(file);
                }
                final long knownSize = total;
                Log.i(TAG, "replayFromSource begin name=" + name + " rate=" + replayRate() + " project=" + project.dir);
                session.startProjectReplay(app.projects, project, name, input, replayRate(),
                        copied -> session.importProgress = knownSize > 0
                                ? String.format(Locale.ROOT, "正在读取 · %.1f / %.1f MB", copied / 1000000.0, knownSize / 1000000.0)
                                : String.format(Locale.ROOT, "正在读取 · %.1f MB", copied / 1000000.0));
                Log.i(TAG, "replayFromSource started name=" + name + " active=" + session.active());
                main.post(this::cloudNewMap);
                o.put("ok", true);
                o.put("name", name);
            } catch (Throwable e) {
                Log.e(TAG, "replayFromSource failed", e);
                String message = e.getMessage() == null || e.getMessage().isEmpty() ? e.getClass().getSimpleName() : e.getMessage();
                session.error = "录包回放失败：" + message;
                try {
                    o.put("ok", false);
                    o.put("error", session.error);
                } catch (JSONException ignored) {
                }
            } finally {
                session.importProgress = null;
                session.finishOperation();
            }
            reply(result, o.toString());
        });
    }

    private void setReplayRate(Object arguments, MethodChannel.Result result) {
        double rate;
        if (arguments instanceof Number) {
            rate = ((Number) arguments).doubleValue();
        } else if (arguments instanceof Map) {
            Object value = ((Map<?, ?>) arguments).get("rate");
            rate = value instanceof Number ? ((Number) value).doubleValue() : 0.25;
        } else {
            rate = replayRate();
        }
        final double applied = clampRate(rate);
        SlamSession session = app.session();
        session.setReplayRate(applied);
        prefs().edit().putFloat("replay_rate", (float) applied).apply();
        JSONObject o = new JSONObject();
        try {
            PcapReplay replay = session.replay();
            o.put("ok", true);
            o.put("rate", replay == null ? applied : replay.rate());
        } catch (JSONException e) {
            reply(result, error(e));
            return;
        }
        reply(result, o.toString());
    }

    // ---------------------------------------------------------------------------------------
    // Visual settings and camera / preview controls

    private void setVisual(Object arguments, MethodChannel.Result result) {
        CloudView view = cloud;
        if (view == null) {
            reply(result, error("地图视图尚未就绪，请稍候重试"));
            return;
        }
        JSONObject patch;
        if (arguments instanceof String) {
            try {
                patch = new JSONObject((String) arguments);
            } catch (JSONException e) {
                reply(result, error("显示设置格式无效"));
                return;
            }
        } else if (arguments instanceof Map) {
            patch = new JSONObject((Map<?, ?>) arguments);
        } else {
            reply(result, error("显示设置格式无效"));
            return;
        }
        VisualSettings before = view.visualSettings();
        int newView = Math.max(0, Math.min(3, patch.optInt("view", before.view)));
        boolean viewChanged = newView != before.view;
        if (viewChanged) view.setViewPreset(newView);
        final boolean applyOrthographicFromPatch = !viewChanged;
        view.updateVisuals(s -> {
            s.visible = patch.optBoolean("visible", s.visible);
            s.grid = patch.optBoolean("grid", s.grid);
            s.axes = patch.optBoolean("axes", s.axes);
            s.legend = patch.optBoolean("legend", s.legend);
            s.autoRange = patch.optBoolean("autoRange", s.autoRange);
            s.invert = patch.optBoolean("invert", s.invert);
            s.clip = patch.optBoolean("clip", s.clip);
            if (applyOrthographicFromPatch) s.orthographic = patch.optBoolean("orthographic", s.orthographic);
            else s.orthographic = newView != 0;
            s.trajectory = patch.optBoolean("trajectory", s.trajectory);
            s.trajectoryMarkers = patch.optBoolean("trajectoryMarkers", s.trajectoryMarkers);
            s.trajectoryColor = patch.optInt("trajectoryColor", s.trajectoryColor);
            s.trajectoryWidth = (float) patch.optDouble("trajectoryWidth", s.trajectoryWidth);
            s.mode = patch.optInt("mode", s.mode);
            s.palette = patch.optInt("palette", s.palette);
            s.shape = patch.optInt("shape", s.shape);
            s.background = patch.optInt("background", s.background);
            s.view = newView;
            s.budget = patch.optInt("budget", s.budget);
            s.flatColor = patch.optInt("flatColor", s.flatColor);
            s.pointSize = (float) patch.optDouble("pointSize", s.pointSize);
            s.alpha = (float) patch.optDouble("alpha", s.alpha);
            s.min = (float) patch.optDouble("min", s.min);
            s.max = (float) patch.optDouble("max", s.max);
            s.clipMin = (float) patch.optDouble("clipMin", s.clipMin);
            s.clipMax = (float) patch.optDouble("clipMax", s.clipMax);
            s.gridStep = (float) patch.optDouble("gridStep", s.gridStep);
            s.gridZ = (float) patch.optDouble("gridZ", s.gridZ);
        });
        try {
            reply(result, visualPayload().toString());
        } catch (JSONException e) {
            reply(result, error(e));
        }
    }

    private void resetVisual(MethodChannel.Result result) {
        CloudView view = cloud;
        if (view == null) {
            reply(result, error("地图视图尚未就绪，请稍候重试"));
            return;
        }
        view.restoreVisualDefaults();
        try {
            reply(result, visualPayload().toString());
        } catch (JSONException e) {
            reply(result, error(e));
        }
    }

    private void cloudAction(String action, MethodChannel.Result result) {
        CloudView view = cloud;
        if (view == null) {
            reply(result, error("地图视图尚未就绪，请稍候重试"));
            return;
        }
        view.post(() -> {
            switch (action) {
                case "fit":
                    view.fitVisible();
                    break;
                case "focus":
                    view.focusMainCloud();
                    break;
                case "resetCamera":
                    view.resetCamera();
                    break;
                default:
                    break;
            }
            reply(result, "{\"ok\":true}");
        });
    }

    private void setPreviewPaused(Object arguments, MethodChannel.Result result) {
        CloudView view = cloud;
        if (view == null) {
            reply(result, error("地图视图尚未就绪，请稍候重试"));
            return;
        }
        boolean paused = arguments instanceof Boolean && (Boolean) arguments;
        view.setPreviewPaused(paused);
        JSONObject o = new JSONObject();
        try {
            o.put("ok", true);
            o.put("paused", view.isPreviewPaused());
        } catch (JSONException e) {
            reply(result, error(e));
            return;
        }
        reply(result, o.toString());
    }

    // ---------------------------------------------------------------------------------------
    // Export

    private void exportPcd(MethodChannel.Result result) {
        final SlamSession session = app.session();
        if (pendingExportResult != null) {
            reply(result, error("已有导出任务正在进行"));
            return;
        }
        if (!session.beginOperation()) {
            reply(result, error("当前有操作正在进行，请稍候"));
            return;
        }
        io.execute(() -> {
            File temp = null;
            try {
                temp = File.createTempFile("pointtrail-", ".pcd", activity.getCacheDir());
                if (!session.save(temp.getAbsolutePath())) {
                    throw new IOException("暂无可导出的点云或存储空间不足");
                }
                final File ready = temp;
                main.post(() -> {
                    session.finishOperation();
                    beginExport(result, ready, "application/octet-stream", "pointtrail-" + System.currentTimeMillis() + ".pcd");
                });
            } catch (Throwable e) {
                if (temp != null) //noinspection ResultOfMethodCallIgnored
                    temp.delete();
                session.finishOperation();
                reply(result, error(e));
            }
        });
    }

    private void savePcd(String path, MethodChannel.Result result) {
        final SlamSession session = app.session();
        if (path == null || path.isEmpty()) {
            reply(result, error("未提供导出路径"));
            return;
        }
        if (!session.beginOperation()) {
            reply(result, error("当前有操作正在进行，请稍候"));
            return;
        }
        io.execute(() -> {
            JSONObject o = new JSONObject();
            try {
                File target = new File(path);
                File parent = target.getParentFile();
                if (parent != null && !parent.isDirectory() && !parent.mkdirs()) throw new IOException("无法创建导出目录");
                if (!session.save(target.getAbsolutePath())) throw new IOException("暂无可导出的点云或存储空间不足");
                o.put("ok", true);
                o.put("path", target.getAbsolutePath());
                o.put("bytes", target.length());
            } catch (Throwable e) {
                try {
                    o = new JSONObject(error(e));
                } catch (JSONException ignored) {
                }
            } finally {
                session.finishOperation();
            }
            reply(result, o.toString());
        });
    }

    /**
     * Live viewer snapshot: lets the embedded PCD viewer (Capture's ditredi viewer) read the
     * algorithm's current registered cloud without touching the export dialogs or the UI's busy
     * flag. It calls {@link SlamSession#save(Path)} directly (native PreviewFrame::savePcd works
     * on a shared immutable preview snapshot) and runs on the bridge's single io thread.
     * Unlike savePcd/exportPcd this is silent: failures are returned as {ok:false,error} only.
     */
    private void snapshotPcd(Object arguments, MethodChannel.Result result) {
        String path;
        if (arguments instanceof Map) {
            path = mapString((Map<String, Object>) arguments, "path", "");
        } else {
            path = stringArg(arguments);
        }
        if (path == null || path.isEmpty()) {
            reply(result, error("未提供快照路径"));
            return;
        }
        final String targetPath = path;
        io.execute(() -> {
            JSONObject o = new JSONObject();
            try {
                File target = new File(targetPath);
                File parent = target.getParentFile();
                if (parent != null && !parent.isDirectory() && !parent.mkdirs()) {
                    throw new IOException("无法创建快照目录");
                }
                boolean ok = app.session().save(target.getAbsolutePath());
                if (!ok) throw new IOException("暂无可导出的点云或存储空间不足");
                o.put("ok", true);
                o.put("path", target.getAbsolutePath());
                o.put("bytes", target.length());
            } catch (Throwable e) {
                try {
                    o = new JSONObject(error(e));
                } catch (JSONException ignored) {
                }
            }
            reply(result, o.toString());
        });
    }

    /** Caller must already have called session.finishOperation(). */
    private void beginExport(MethodChannel.Result result, File file, String mime, String title) {
        if (pendingExportResult != null || pendingExportFile != null) {
            if (file != null) //noinspection ResultOfMethodCallIgnored
                file.delete();
            reply(result, error("已有导出任务正在进行"));
            return;
        }
        pendingExportResult = result;
        pendingExportFile = file;
        try {
            Intent intent = new Intent(Intent.ACTION_CREATE_DOCUMENT);
            intent.addCategory(Intent.CATEGORY_OPENABLE);
            intent.setType(mime);
            intent.putExtra(Intent.EXTRA_TITLE, title);
            activity.startActivityForResult(intent, REQ_EXPORT);
        } catch (RuntimeException e) {
            pendingExportResult = null;
            pendingExportFile = null;
            //noinspection ResultOfMethodCallIgnored
            file.delete();
            reply(result, error("手机没有可用的文件保存器"));
        }
    }

    private interface FileWriter {
        void write(File target) throws Exception;
    }

    /** Shared temp-file → SAF create-document flow for quality JSONL and segment ZIP. */
    private void prepareExport(MethodChannel.Result result, String suffix, String mime, FileWriter writer) {
        final SlamSession session = app.session();
        if (pendingExportResult != null || pendingExportFile != null) {
            reply(result, error("已有导出任务正在进行"));
            return;
        }
        if (!session.beginOperation()) {
            reply(result, error("当前有操作正在进行，请稍候"));
            return;
        }
        io.execute(() -> {
            File temp = null;
            try {
                temp = File.createTempFile("pointtrail-", suffix, activity.getCacheDir());
                writer.write(temp);
                final File ready = temp;
                main.post(() -> {
                    session.finishOperation();
                    beginExport(result, ready, mime, "pointtrail-" + System.currentTimeMillis() + suffix);
                });
            } catch (Throwable e) {
                if (temp != null) //noinspection ResultOfMethodCallIgnored
                    temp.delete();
                session.finishOperation();
                reply(result, error(e));
            }
        });
    }

    private ProjectStore.Segment findSegment(String projectId, String segmentId) {
        if (projectId == null || segmentId == null) return null;
        for (ProjectStore.Project project : app.projects.projects()) {
            if (!project.dir.getName().equals(projectId)) continue;
            for (ProjectStore.Segment segment : app.projects.segments(project)) {
                if (segment.dir.getName().equals(segmentId)) return segment;
            }
        }
        return null;
    }

    private void exportQuality(String projectId, String segmentId, MethodChannel.Result result) {
        io.execute(() -> {
            try {
                ProjectStore.Segment segment = findSegment(projectId, segmentId);
                if (segment == null) throw new IOException("所选分段已不可用");
                if (!segment.quality().isFile()) throw new IOException("该分段没有质量记录");
                main.post(() -> prepareExport(result, ".jsonl", "application/octet-stream", target -> {
                    try (InputStream in = new FileInputStream(segment.quality()); OutputStream out = new FileOutputStream(target)) {
                        copy(in, out);
                    }
                }));
            } catch (Throwable e) {
                reply(result, error(e));
            }
        });
    }

    private void exportSegmentZip(String projectId, String segmentId, MethodChannel.Result result) {
        io.execute(() -> {
            try {
                ProjectStore.Segment segment = findSegment(projectId, segmentId);
                if (segment == null) throw new IOException("所选分段已不可用");
                main.post(() -> prepareExport(result, ".zip", "application/zip", target -> ProjectStore.exportSegment(segment, target)));
            } catch (Throwable e) {
                reply(result, error(e));
            }
        });
    }

    private static void copy(InputStream in, OutputStream out) throws IOException {
        byte[] buffer = new byte[128 * 1024];
        int count;
        while ((count = in.read(buffer)) != -1) out.write(buffer, 0, count);
    }

    // ---------------------------------------------------------------------------------------
    // Projects / segments / quality

    private JSONObject projectJson(ProjectStore.Project project, ProjectStore.Segment current) throws JSONException {
        JSONObject o = new JSONObject();
        o.put("id", project.dir.getName());
        o.put("name", project.name);
        o.put("created", project.created);
        JSONArray segments = new JSONArray();
        for (ProjectStore.Segment segment : app.projects.segments(project)) {
            boolean isCurrent = current != null && current.dir.equals(segment.dir);
            segments.put(segmentJson(segment, isCurrent));
        }
        o.put("segments", segments);
        return o;
    }

    private void projects(MethodChannel.Result result) {
        io.execute(() -> {
            JSONObject o = new JSONObject();
            try {
                ProjectStore.Segment current = app.session().segment();
                JSONArray projects = new JSONArray();
                for (ProjectStore.Project project : app.projects.projects()) {
                    projects.put(projectJson(project, current));
                }
                o.put("ok", true);
                o.put("projects", projects);
                if (app.selectedProject != null) o.put("selectedProjectId", app.selectedProject.dir.getName());
            } catch (Throwable e) {
                try {
                    o = new JSONObject(error(e));
                } catch (JSONException ignored) {
                }
            }
            reply(result, o.toString());
        });
    }

    private void newProject(String rawName, MethodChannel.Result result) {
        String name = rawName == null ? "" : rawName.trim();
        if (name.isEmpty()) {
            reply(result, error("请输入工程名称"));
            return;
        }
        if (name.length() > 80) {
            reply(result, error("工程名称不能超过 80 个字符"));
            return;
        }
        io.execute(() -> {
            JSONObject o = new JSONObject();
            try {
                ProjectStore.Project project = app.projects.create(name);
                app.selectedProject = project;
                o.put("ok", true);
                o.put("projectId", project.dir.getName());
                o.put("name", project.name);
            } catch (Throwable e) {
                try {
                    o = new JSONObject(error(e));
                } catch (JSONException ignored) {
                }
            }
            reply(result, o.toString());
        });
    }

    private void selectProject(String projectId, MethodChannel.Result result) {
        SlamSession session = app.session();
        if (session.active() || session.busy()) {
            reply(result, error("请先停止当前会话"));
            return;
        }
        io.execute(() -> {
            JSONObject o = new JSONObject();
            try {
                for (ProjectStore.Project project : app.projects.projects()) {
                    if (project.dir.getName().equals(projectId)) {
                        app.selectedProject = project;
                        o.put("ok", true);
                        o.put("projectId", project.dir.getName());
                        o.put("name", project.name);
                        reply(result, o.toString());
                        return;
                    }
                }
                throw new IOException("所选工程已不可用");
            } catch (Throwable e) {
                try {
                    o = new JSONObject(error(e));
                } catch (JSONException ignored) {
                }
                reply(result, o.toString());
            }
        });
    }

    private void segmentAction(Object arguments, String action, MethodChannel.Result result) {
        if (arguments instanceof Map) {
            Map<String, Object> map = (Map<String, Object>) arguments;
            String projectId = mapString(map, "projectId", "");
            String segmentId = mapString(map, "segmentId", "");
            handleSegmentAction(action, projectId, segmentId, result);
            return;
        }
        if (arguments instanceof List && ((List<?>) arguments).size() >= 2) {
            List<?> list = (List<?>) arguments;
            handleSegmentAction(action, String.valueOf(list.get(0)), String.valueOf(list.get(1)), result);
            return;
        }
        reply(result, error("缺少分段标识"));
    }

    private void handleSegmentAction(String action, String projectId, String segmentId, MethodChannel.Result result) {
        switch (action) {
            case "open":
                openSegment(projectId, segmentId, result);
                break;
            case "rerun":
                rerunSegment(projectId, segmentId, result);
                break;
            case "exportSegment":
                exportSegmentZip(projectId, segmentId, result);
                break;
            case "exportQuality":
                exportQuality(projectId, segmentId, result);
                break;
            default:
                reply(result, error("未知操作"));
        }
    }

    private void openSegment(String projectId, String segmentId, MethodChannel.Result result) {
        final SlamSession session = app.session();
        if (session.active()) {
            reply(result, error("请先停止当前分段"));
            return;
        }
        if (!session.beginOperation()) {
            reply(result, error("当前有操作正在进行，请稍候"));
            return;
        }
        io.execute(() -> {
            JSONObject o = new JSONObject();
            try {
                ProjectStore.Segment segment = findSegment(projectId, segmentId);
                if (segment == null) throw new IOException("所选分段已不可用");
                session.error = "";
                session.openArchive(segment);
                app.selectedProject = segment.project;
                main.post(this::cloudNewMap);
                o.put("ok", true);
            } catch (Throwable e) {
                try {
                    o = new JSONObject(error(e));
                } catch (JSONException ignored) {
                }
            } finally {
                session.finishOperation();
            }
            reply(result, o.toString());
        });
    }

    private void rerunSegment(String projectId, String segmentId, MethodChannel.Result result) {
        final SlamSession session = app.session();
        if (session.active()) {
            reply(result, error("请先停止当前分段"));
            return;
        }
        if (!session.beginOperation()) {
            reply(result, error("当前有操作正在进行，请稍候"));
            return;
        }
        session.error = "";
        session.importProgress = "正在复制工程录包…";
        io.execute(() -> {
            JSONObject o = new JSONObject();
            try {
                ProjectStore.Segment previous = findSegment(projectId, segmentId);
                if (previous == null) throw new IOException("所选分段已不可用");
                if (!previous.raw().isFile()) throw new IOException("该分段没有原始录包");
                app.stopCapture();
                app.selectedProject = previous.project;
                session.startProjectReplay(app.projects, previous.project, previous.source(),
                        new FileInputStream(previous.raw()), replayRate(), bytes -> {
                        });
                main.post(this::cloudNewMap);
                o.put("ok", true);
            } catch (Throwable e) {
                String message = e.getMessage() == null || e.getMessage().isEmpty() ? e.getClass().getSimpleName() : e.getMessage();
                session.error = "重跑失败 · " + message;
                try {
                    o.put("ok", false);
                    o.put("error", session.error);
                } catch (JSONException ignored) {
                }
            } finally {
                session.importProgress = null;
                session.finishOperation();
            }
            reply(result, o.toString());
        });
    }

    private void quality(Object arguments, MethodChannel.Result result) {
        String projectId = "";
        String segmentId = "";
        if (arguments instanceof Map) {
            Map<String, Object> map = (Map<String, Object>) arguments;
            projectId = mapString(map, "projectId", "");
            segmentId = mapString(map, "segmentId", "");
        } else if (arguments instanceof List && ((List<?>) arguments).size() >= 2) {
            projectId = String.valueOf(((List<?>) arguments).get(0));
            segmentId = String.valueOf(((List<?>) arguments).get(1));
        }
        final String pid = projectId, sid = segmentId;
        io.execute(() -> {
            JSONObject o = new JSONObject();
            try {
                ProjectStore.Segment segment = findSegment(pid, sid);
                if (segment == null) throw new IOException("所选分段已不可用");
                List<JSONObject> events = QualityLog.recent(segment.quality(), 30);
                JSONArray rows = new JSONArray();
                for (JSONObject event : events) rows.put(event);
                o.put("ok", true);
                o.put("events", rows);
                o.put("segment", segmentJson(segment, app.session().segment() != null && app.session().segment().dir.equals(segment.dir)));
            } catch (Throwable e) {
                try {
                    o = new JSONObject(error(e));
                } catch (JSONException ignored) {
                }
            }
            reply(result, o.toString());
        });
    }

    // ---------------------------------------------------------------------------------------
    // Live Mid-360

    @SuppressWarnings("unchecked")
    private void discover(Object arguments, MethodChannel.Result result) {
        final SlamSession session = app.session();
        if (!session.beginOperation()) {
            reply(result, error("当前有操作正在进行，请稍候"));
            return;
        }
        boolean wifi = true;
        String requested = "";
        if (arguments instanceof Map) {
            Map<String, Object> map = (Map<String, Object>) arguments;
            wifi = mapBool(map, "wifi", true);
            requested = mapString(map, "host", "").trim();
        }
        final boolean finalWifi = wifi;
        final String finalRequested = requested;
        io.execute(() -> {
            JSONObject o = new JSONObject();
            try {
                LidarLan.Link link = app.lan.find(finalWifi, finalRequested, null);
                List<String> peers = app.lan.discover(link);
                o.put("ok", true);
                o.put("host", link.host());
                o.put("peers", new JSONArray(peers));
            } catch (Throwable e) {
                try {
                    o = new JSONObject(error(e));
                } catch (JSONException ignored) {
                }
            } finally {
                session.finishOperation();
            }
            reply(result, o.toString());
        });
    }

    @SuppressWarnings("unchecked")
    private void startLive(Object arguments, MethodChannel.Result result) {
        final SlamSession session = app.session();
        if (session.active()) {
            reply(result, error("请先停止当前分段"));
            return;
        }
        if (session.busy()) {
            reply(result, error("当前有操作正在进行，请稍候"));
            return;
        }
        boolean wifi = true;
        String requested = "", peer = "";
        if (arguments instanceof Map) {
            Map<String, Object> map = (Map<String, Object>) arguments;
            wifi = mapBool(map, "wifi", true);
            requested = mapString(map, "host", "").trim();
            peer = mapString(map, "lidar", "").trim();
        }
        try {
            LidarLan.ipv4(peer);
        } catch (IOException e) {
            reply(result, error(e.getMessage()));
            return;
        }
        session.error = "";
        if (!session.beginOperation()) {
            reply(result, error("当前有操作正在进行，请稍候"));
            return;
        }
        try {
            Intent intent = new Intent(activity, CaptureService.class)
                    .putExtra(CaptureService.HOST, requested)
                    .putExtra(CaptureService.LIDAR, peer)
                    .putExtra(CaptureService.WIFI, wifi);
            activity.startForegroundService(intent);
        } catch (RuntimeException e) {
            session.finishOperation();
            reply(result, error(e));
            return;
        }
        prefs().edit().putString("lidar", peer).putBoolean("wifi", wifi).apply();
        requestNotificationPermissionIfNeeded();
        reply(result, "{\"ok\":true}");
    }

    private void requestNotificationPermissionIfNeeded() {
        if (Build.VERSION.SDK_INT < 33) return;
        try {
            if (prefs().getBoolean("asked_notifications", false)) return;
            if (activity.checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS)
                    == android.content.pm.PackageManager.PERMISSION_GRANTED) return;
            prefs().edit().putBoolean("asked_notifications", true).apply();
            activity.requestPermissions(new String[]{android.Manifest.permission.POST_NOTIFICATIONS}, REQ_NOTIFICATIONS);
        } catch (RuntimeException e) {
            Log.w(TAG, "notification permission request failed", e);
        }
    }

    // ---------------------------------------------------------------------------------------
    // Notices

    private void notices(MethodChannel.Result result) {
        io.execute(() -> {
            JSONObject o = new JSONObject();
            try (InputStream in = activity.getAssets().open("NOTICES.txt")) {
                java.io.ByteArrayOutputStream out = new java.io.ByteArrayOutputStream();
                byte[] buffer = new byte[8192];
                int n;
                while ((n = in.read(buffer)) != -1) out.write(buffer, 0, n);
                o.put("ok", true);
                o.put("text", out.toString("UTF-8"));
            } catch (Throwable e) {
                try {
                    o = new JSONObject(error("无法读取许可证：" + e.getMessage()));
                } catch (JSONException ignored) {
                }
            }
            reply(result, o.toString());
        });
    }

    // ---------------------------------------------------------------------------------------
    // Activity results / lifecycle

    void onActivityResult(int requestCode, int resultCode, Intent data) {
        if (requestCode == REQ_PCAP) {
            MethodChannel.Result result = pendingPcapResult;
            pendingPcapResult = null;
            if (result == null) return;
            if (resultCode != Activity.RESULT_OK || data == null || data.getData() == null) {
                reply(result, "{\"ok\":false,\"cancelled\":true,\"error\":\"已取消选择\"}");
                return;
            }
            startReplayFromUri(result, data.getData());
            return;
        }
        if (requestCode == REQ_EXPORT) {
            MethodChannel.Result result = pendingExportResult;
            File temp = pendingExportFile;
            pendingExportResult = null;
            pendingExportFile = null;
            if (result == null) {
                if (temp != null) //noinspection ResultOfMethodCallIgnored
                    temp.delete();
                return;
            }
            if (resultCode != Activity.RESULT_OK || data == null || data.getData() == null) {
                if (temp != null) //noinspection ResultOfMethodCallIgnored
                    temp.delete();
                reply(result, "{\"ok\":false,\"cancelled\":true,\"error\":\"已取消导出\"}");
                return;
            }
            final Uri uri = data.getData();
            final File source = temp;
            final MethodChannel.Result finalResult = result;
            io.execute(() -> {
                JSONObject o = new JSONObject();
                try {
                    OutputStream out = activity.getContentResolver().openOutputStream(uri);
                    if (out == null) throw new IOException("无法打开目标文件");
                    try (InputStream in = new FileInputStream(source); OutputStream stream = out) {
                        copy(in, stream);
                        stream.flush();
                    }
                    o.put("ok", true);
                    o.put("saved", true);
                } catch (Throwable e) {
                    try {
                        o = new JSONObject(error("导出失败 · " + (e.getMessage() == null ? e.getClass().getSimpleName() : e.getMessage())));
                    } catch (JSONException ignored) {
                    }
                } finally {
                    //noinspection ResultOfMethodCallIgnored
                    source.delete();
                }
                reply(finalResult, o.toString());
            });
        }
    }

    void dispose() {
        disposed = true;
        if (pendingPcapResult != null) {
            reply(pendingPcapResult, error("应用已关闭，操作已取消"));
            pendingPcapResult = null;
        }
        if (pendingExportResult != null) {
            reply(pendingExportResult, error("应用已关闭，导出已取消"));
            pendingExportResult = null;
        }
        if (pendingExportFile != null) {
            //noinspection ResultOfMethodCallIgnored
            pendingExportFile.delete();
            pendingExportFile = null;
        }
        io.shutdownNow();
        main.removeCallbacksAndMessages(null);
    }

    /** JSON mapping for VisualSettings used by the Dart display panel. */
    static final class VisualCodec {
        private VisualCodec() {
        }

        static JSONObject toJson(VisualSettings s) throws JSONException {
            JSONObject o = new JSONObject();
            o.put("visible", s.visible);
            o.put("grid", s.grid);
            o.put("axes", s.axes);
            o.put("legend", s.legend);
            o.put("autoRange", s.autoRange);
            o.put("invert", s.invert);
            o.put("clip", s.clip);
            o.put("orthographic", s.orthographic);
            o.put("trajectory", s.trajectory);
            o.put("trajectoryMarkers", s.trajectoryMarkers);
            o.put("trajectoryColor", s.trajectoryColor);
            o.put("trajectoryWidth", s.trajectoryWidth);
            o.put("mode", s.mode);
            o.put("palette", s.palette);
            o.put("shape", s.shape);
            o.put("background", s.background);
            o.put("view", s.view);
            o.put("budget", s.budget);
            o.put("flatColor", s.flatColor);
            o.put("pointSize", s.pointSize);
            o.put("alpha", s.alpha);
            o.put("min", s.min);
            o.put("max", s.max);
            o.put("clipMin", s.clipMin);
            o.put("clipMax", s.clipMax);
            o.put("gridStep", s.gridStep);
            o.put("gridZ", s.gridZ);
            return o;
        }
    }
}
