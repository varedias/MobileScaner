package com.pointtrail.android;

import android.app.Activity;
import android.os.Handler;
import android.os.Looper;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import java.io.File;
import java.net.DatagramPacket;
import java.net.DatagramSocket;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.SocketException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * Flutter bridge for the fused live-mapping pipeline.
 *
 * <p>Data flow: Capture's Dart UDP receiver (single owner of radar ports 56301/56401) forwards the
 * raw Livox SDK2 payloads after its own reorder window to loopback ports 56311/56411. This bridge
 * owns {@link LiveIngestReceiver} (two loopback sockets -> {@code NativeBridge.ingest}) and drives
 * the native SLAM runtime through {@link NativeBridge}. The engine never opens the Livox SDK
 * network stack itself, so the capture and the algorithm share exactly one input stream.</p>
 *
 * <p>All native mutations are serialised on one control thread; replies are posted to the Android
 * main thread as required by MethodChannel. This class is a thin adapter: task lifecycle, naming,
 * snapshot cadence and UI state live in Dart ({@code lib/task/}).</p>
 */
public final class MappingBridge implements MethodChannel.MethodCallHandler {
    public static final String CHANNEL = "pointtrail/mapping";
    private static final String TAG = "MappingBridge";

    private static final int DEFAULT_POINT_PORT = 56311;
    private static final int DEFAULT_IMU_PORT = 56411;

    private final Activity activity;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService control = Executors.newSingleThreadExecutor(
            r -> new Thread(r, "pointtrail-mapping-control"));
    /**
     * Dedicated lane for incremental preview reads (atomic PreviewFrame snapshots).
     * Keeps 10 Hz preview streaming off the control thread so it never queues behind
     * start/stop/snapshot commands.
     */
    private final ExecutorService previewExec = Executors.newSingleThreadExecutor(
            r -> new Thread(r, "pointtrail-preview"));
    /** Reused direct buffer for preview reads (single preview thread; avoids per-tick 512 KB churn). */
    private ByteBuffer previewDirect;
    private final Object lifecycle = new Object();

    private volatile boolean active;
    private volatile String engineId = "fastlio2";
    private LiveIngestReceiver receiver;
    private LoopbackPcapReplay replay;
    private boolean disposed;

    public MappingBridge(Activity activity) {
        this.activity = activity;
    }

    @Override
    public void onMethodCall(MethodCall call, MethodChannel.Result result) {
        if (disposed) {
            replyError(result, "应用已退出");
            return;
        }
        if (!"status".equals(call.method) && !"readPreviewChunk".equals(call.method)) {
            android.util.Log.i(TAG, "call " + call.method);
        }
        switch (call.method) {
            case "bootstrap":
                control.execute(() -> guarded(result, this::bootstrap));
                break;
            case "selectEngine":
                control.execute(() -> guarded(result, () -> selectEngine(stringArg(call.arguments))));
                break;
            case "startMapping":
                control.execute(() -> guarded(result, () -> startMapping(args(call.arguments))));
                break;
            case "stopMapping":
                control.execute(() -> guarded(result, () -> stopMapping(args(call.arguments))));
                break;
            case "status":
                control.execute(() -> guarded(result, this::status));
                break;
            case "snapshotPcd":
                control.execute(() -> guarded(result, () -> snapshotPcd(stringArg(call.arguments), args(call.arguments))));
                break;
            case "startReplay":
                control.execute(() -> guarded(result, () -> startReplay(args(call.arguments))));
                break;
            case "cancelReplay":
                control.execute(() -> guarded(result, this::cancelReplay));
                break;
            case "setReplaySpeed":
                control.execute(() -> guarded(result, () -> setReplaySpeed(args(call.arguments))));
                break;
            case "readPreviewChunk":
                previewExec.execute(() -> readPreviewChunkResult(result, args(call.arguments)));
                break;
            default:
                main.post(() -> result.notImplemented());
        }
    }

    // ---------------------------------------------------------------------------------------------
    // Commands
    // ---------------------------------------------------------------------------------------------

    private JSONObject bootstrap() throws Exception {
        JSONArray engines = new JSONArray(NativeBridge.engines());
        String saved = activity.getSharedPreferences("mapping", 0).getString("engine_id", "");
        if (hasEngine(engines, saved)) engineId = saved;
        if (!hasEngine(engines, engineId)) engineId = engines.length() > 0 ? engines.getJSONObject(0).getString("id") : "";
        if (!active && !engineId.isEmpty()) NativeBridge.selectEngine(engineId);

        JSONObject out = ok();
        out.put("engines", engines);
        out.put("engineId", engineId);
        out.put("cacheDir", activity.getCacheDir().getAbsolutePath());
        out.put("filesDir", activity.getFilesDir().getAbsolutePath());
        File external = activity.getExternalFilesDir(null);
        out.put("externalFilesDir", (external != null ? external : activity.getFilesDir()).getAbsolutePath());
        out.put("version", BuildConfig.VERSION_NAME);
        out.put("build", BuildConfig.VERSION_CODE);
        out.put("defaultPointPort", DEFAULT_POINT_PORT);
        out.put("defaultImuPort", DEFAULT_IMU_PORT);
        return out;
    }

    private JSONObject selectEngine(String id) throws Exception {
        if (active) throw new IllegalStateException("正在采集中，停止后才能切换引擎");
        JSONArray engines = new JSONArray(NativeBridge.engines());
        if (!hasEngine(engines, id)) throw new IllegalArgumentException("不可用的 SLAM 引擎：" + id);
        if (!NativeBridge.selectEngine(id)) throw new IllegalStateException("引擎切换失败，请先停止当前任务");
        engineId = id;
        activity.getSharedPreferences("mapping", 0).edit().putString("engine_id", id).apply();
        JSONObject out = ok();
        out.put("engineId", id);
        return out;
    }

    private JSONObject startMapping(JSONObject args) throws Exception {
        if (active) throw new IllegalStateException("已有任务正在运行，请先停止");
        stopReplayLocked();
        String engine = optString(args, "engine", engineId);
        String archivePath = optString(args, "archivePath", "");
        String trajectoryPath = optString(args, "trajectoryPath", "");
        int pointPort = optInt(args, "pointPort", DEFAULT_POINT_PORT);
        int imuPort = optInt(args, "imuPort", DEFAULT_IMU_PORT);
        if (archivePath.isEmpty()) throw new IllegalArgumentException("缺少地图缓存路径");
        if (pointPort <= 0 || pointPort > 65535 || imuPort <= 0 || imuPort > 65535) {
            throw new IllegalArgumentException("入站端口无效");
        }
        if (pointPort == imuPort) throw new IllegalArgumentException("点云与 IMU 入站端口不能相同");
        File archive = new File(archivePath);
        File archiveParent = archive.getParentFile();
        if (archiveParent != null && !archiveParent.isDirectory() && !archiveParent.mkdirs()) {
            throw new IllegalStateException("无法创建地缓存目录");
        }
        if (!trajectoryPath.isEmpty()) {
            File trajParent = new File(trajectoryPath).getParentFile();
            if (trajParent != null && !trajParent.isDirectory() && !trajParent.mkdirs()) {
                throw new IllegalStateException("无法创建轨迹缓存目录");
            }
        }
        JSONArray engines = new JSONArray(NativeBridge.engines());
        if (!hasEngine(engines, engine)) throw new IllegalArgumentException("不可用的 SLAM 引擎：" + engine);
        if (!NativeBridge.selectEngine(engine)) throw new IllegalStateException("引擎切换失败，请稍后重试");

        // Bind the loopback sockets first so no datagram can be lost between start and receive.
        LiveIngestReceiver next = new LiveIngestReceiver(pointPort, imuPort);
        next.start();
        boolean started = false;
        try {
            started = NativeBridge.startIngest(archivePath, trajectoryPath);
            if (!started) throw new IllegalStateException("算法启动失败：" + NativeBridge.status());
        } finally {
            if (!started) next.close();
        }
        synchronized (lifecycle) {
            receiver = next;
            engineId = engine;
            active = true;
        }
        activity.getSharedPreferences("mapping", 0).edit().putString("engine_id", engine).apply();
        android.util.Log.i(TAG, "started engine=" + engine + " ingest=" + pointPort + "/" + imuPort);
        JSONObject out = ok();
        out.put("started", true);
        out.put("engineId", engine);
        out.put("pointPort", pointPort);
        out.put("imuPort", imuPort);
        return out;
    }

    private JSONObject stopMapping(JSONObject args) throws Exception {
        // Make sure a test replay (if any) stops feeding the receiver first.
        stopReplayLocked();
        LiveIngestReceiver toClose;
        synchronized (lifecycle) {
            toClose = receiver;
            receiver = null;
            active = false;
        }
        if (toClose != null) toClose.close();
        NativeBridge.stop();
        String pcdPath = optString(args, "pcdPath", "");
        boolean saved = false;
        long bytes = 0;
        if (!pcdPath.isEmpty()) {
            File target = new File(pcdPath);
            File parent = target.getParentFile();
            if (parent != null && !parent.isDirectory() && !parent.mkdirs()) {
                throw new IllegalStateException("无法创建点云输出目录");
            }
            saved = NativeBridge.save(target.getAbsolutePath());
            if (saved) bytes = target.length();
        }
        final String telemetryJson = NativeBridge.telemetry();
        android.util.Log.i(TAG, "stopped saved=" + saved + " bytes=" + bytes + " path=" + pcdPath);
        android.util.Log.i(TAG, "final telemetry=" + telemetryJson);
        JSONObject out = ok();
        out.put("active", false);
        out.put("saved", saved);
        out.put("pcdPath", pcdPath);
        out.put("bytes", bytes);
        out.put("telemetry", new JSONObject(telemetryJson));
        return out;
    }

    private JSONObject status() throws Exception {
        JSONObject out = ok();
        out.put("active", active);
        out.put("engineId", engineId);
        try {
            out.put("telemetry", new JSONObject(NativeBridge.telemetry()));
        } catch (Exception e) {
            out.put("telemetry", new JSONObject());
        }
        out.put("replay", replayJson());
        return out;
    }

    // ---------------------------------------------------------------------------------------------
    // Import-test replay (classic PCAP -> radar loopback -> normal capture pipeline)
    // ---------------------------------------------------------------------------------------------

    private JSONObject startReplay(JSONObject args) throws Exception {
        if (!active) throw new IllegalStateException("请先开始建图，再回放测试文件");
        String path = optString(args, "path", "");
        if (path.isEmpty()) throw new IllegalArgumentException("缺少回放文件路径");
        double speed = optDouble(args, "speed", 0.5);
        if (speed <= 0 || speed > 8) throw new IllegalArgumentException("回放速度无效");
        // v0.46 fast output: direct native ingest + scan-queue backpressure
        // (bypasses the open-loop UDP chain; effective speed = SLAM throughput).
        boolean direct = args.optBoolean("direct", false);
        stopReplayLocked();
        LoopbackPcapReplay next = new LoopbackPcapReplay(new File(path), speed, 56301, 56401, direct);
        next.start();
        replay = next;
        android.util.Log.i(TAG, "replay started path=" + path + " speed=" + speed
                + " direct=" + direct + " total=" + next.total());
        JSONObject out = ok();
        out.put("started", true);
        out.put("total", next.total());
        out.put("speed", speed);
        out.put("direct", direct);
        return out;
    }

    private JSONObject cancelReplay() throws Exception {
        stopReplayLocked();
        JSONObject out = ok();
        out.put("cancelled", true);
        return out;
    }

    private void stopReplayLocked() {
        LoopbackPcapReplay current = replay;
        replay = null;
        if (current != null) {
            current.close();
            android.util.Log.i(TAG, "replay closed sent=" + current.sent() + "/" + current.total()
                    + " finished=" + current.isFinished()
                    + " direct=" + current.isDirect()
                    + " queuedScans=" + current.queuedScans()
                    + " observedScanDrops=" + current.observedScanDrops());
        }
    }

    private JSONObject replayJson() throws Exception {
        LoopbackPcapReplay current = replay;
        JSONObject out = new JSONObject();
        if (current == null) {
            out.put("running", false);
            out.put("finished", false);
            out.put("error", "");
            out.put("sent", 0);
            out.put("total", 0);
            out.put("pointSent", 0);
            out.put("imuSent", 0);
            out.put("speed", 0.5);
            out.put("direct", false);
            out.put("queuedScans", 0);
            out.put("observedScanDrops", 0);
            return out;
        }
        out.put("running", current.isRunning());
        out.put("finished", current.isFinished());
        out.put("error", current.error());
        out.put("sent", current.sent());
        out.put("total", current.total());
        out.put("pointSent", current.pointSent());
        out.put("imuSent", current.imuSent());
        out.put("speed", current.speed());
        out.put("direct", current.isDirect());
        out.put("queuedScans", current.queuedScans());
        out.put("observedScanDrops", current.observedScanDrops());
        return out;
    }

    /**
     * Writes the current registered cloud to [path] for the live viewer. Silent: never changes the
     * task state, active session, busy flag, or error message. Safe while mapping is running.
     */
    private JSONObject snapshotPcd(String rawPath, JSONObject args) throws Exception {
        String path = rawPath;
        if (path.isEmpty()) path = optString(args, "path", "");
        path = path.trim();
        if (path.isEmpty()) throw new IllegalArgumentException("缺少快照路径");
        File target = new File(path);
        File parent = target.getParentFile();
        if (parent != null && !parent.isDirectory() && !parent.mkdirs()) {
            throw new IllegalStateException("无法创建快照目录");
        }
        boolean saved = NativeBridge.save(target.getAbsolutePath());
        if (!saved) throw new IllegalStateException("暂无可显示的已注册点云");
        JSONObject out = ok();
        out.put("saved", true);
        out.put("path", target.getAbsolutePath());
        out.put("bytes", target.length());
        return out;
    }

    // ---------------------------------------------------------------------------------------------
    // Live preview streaming (incremental) + on-the-fly replay speed
    // ---------------------------------------------------------------------------------------------

    /** Adjusts playback speed of the running replay without restarting it. */
    private JSONObject setReplaySpeed(JSONObject args) throws Exception {
        double speed = optDouble(args, "speed", -1);
        if (speed < 0.1 || speed > 8) throw new IllegalArgumentException("回放速度无效");
        LoopbackPcapReplay current = replay;
        if (current == null) throw new IllegalStateException("当前没有正在回放的文件");
        current.setSpeed(speed);
        JSONObject out = ok();
        out.put("speed", current.speed());
        out.put("running", current.isRunning());
        return out;
    }

    /**
     * Incremental preview read: copies new registered points since [offset] of
     * the native PreviewFrame revision into a fresh byte[] and replies with a raw
     * Map (not JSON) so the 16-byte-per-point payload is not base64-expanded.
     * Header: session, sequence, count, revision, begin, total + points bytes.
     */
    private void readPreviewChunkResult(MethodChannel.Result result, JSONObject args) {
        try {
            long session = optLong(args, "session", -1);
            long revision = optLong(args, "revision", -1);
            long offset = optLong(args, "offset", 0);
            int maxPoints = optInt(args, "maxPoints", 32768);
            if (maxPoints < 256) maxPoints = 256;
            if (maxPoints > 65536) maxPoints = 65536;
            ByteBuffer direct = previewDirect;
            final int needed = maxPoints * 16;
            if (direct == null || direct.capacity() < needed) {
                direct = ByteBuffer.allocateDirect(needed).order(ByteOrder.nativeOrder());
                previewDirect = direct;
            }
            direct.clear();
            final ByteBuffer slice = direct.duplicate();
            slice.limit(needed);
            final ByteBuffer view = slice.slice(); // capacity == needed exactly
            long[] h = NativeBridge.readPreviewChunk(view, session, revision, offset);
            if (h == null || h.length != 6) throw new IllegalStateException("预览数据不可用");
            int n = (int) h[2];
            if (n < 0 || n > maxPoints) throw new IllegalStateException("预览分块格式无效");
            byte[] bytes = new byte[n * 16];
            direct.position(0);
            direct.get(bytes, 0, bytes.length);
            Map<String, Object> out = new HashMap<>();
            out.put("session", h[0]);
            out.put("sequence", h[1]);
            out.put("count", n);
            out.put("revision", h[3]);
            out.put("begin", h[4]);
            out.put("total", h[5]);
            out.put("points", bytes);
            main.post(() -> result.success(out));
        } catch (Throwable t) {
            String message = t.getMessage();
            if (message == null || message.isEmpty()) message = t.getClass().getSimpleName();
            android.util.Log.w(TAG, "preview chunk failed: " + message, t);
            replyError(result, message);
        }
    }

    public void dispose() {
        synchronized (lifecycle) {
            if (disposed) return;
            disposed = true;
        }
        try {
            control.execute(() -> {
                stopReplayLocked();
                LiveIngestReceiver toClose;
                synchronized (lifecycle) {
                    toClose = receiver;
                    receiver = null;
                    active = false;
                }
                if (toClose != null) toClose.close();
                NativeBridge.stop();
            });
        } catch (Exception ignored) {
        }
        control.shutdown();
        previewExec.shutdownNow();
        previewDirect = null;
    }

    // ---------------------------------------------------------------------------------------------
    // Helpers
    // ---------------------------------------------------------------------------------------------

    private interface Command {
        JSONObject run() throws Exception;
    }

    private void guarded(MethodChannel.Result result, Command command) {
        try {
            JSONObject out = command.run();
            main.post(() -> result.success(out.toString()));
        } catch (Exception e) {
            String message = e.getMessage();
            if (message == null || message.isEmpty()) message = e.getClass().getSimpleName();
            android.util.Log.w(TAG, "command failed: " + message);
            replyError(result, message);
        } catch (Throwable t) {
            replyError(result, "原生引擎异常：" + t.getClass().getSimpleName());
        }
    }

    private void replyError(MethodChannel.Result result, String message) {
        try {
            JSONObject out = new JSONObject();
            out.put("ok", false);
            out.put("error", message);
            main.post(() -> result.success(out.toString()));
        } catch (Exception ignored) {
            main.post(() -> result.error("mapping", message, null));
        }
    }

    private static JSONObject ok() throws Exception {
        JSONObject out = new JSONObject();
        out.put("ok", true);
        return out;
    }

    private static boolean hasEngine(JSONArray engines, String id) {
        if (id == null || id.isEmpty()) return false;
        for (int i = 0; i < engines.length(); i++) {
            JSONObject engine = engines.optJSONObject(i);
            if (engine != null && id.equals(engine.optString("id"))) return true;
        }
        return false;
    }

    @SuppressWarnings("unchecked")
    private static JSONObject args(Object raw) {
        if (raw instanceof java.util.Map) return new JSONObject((java.util.Map<String, Object>) raw);
        return new JSONObject();
    }

    private static String stringArg(Object raw) {
        if (raw instanceof String) return ((String) raw).trim();
        if (raw instanceof java.util.Map) {
            Object value = ((java.util.Map<?, ?>) raw).get("path");
            if (value instanceof String) return ((String) value).trim();
            value = ((java.util.Map<?, ?>) raw).get("id");
            if (value instanceof String) return ((String) value).trim();
        }
        return "";
    }

    private static String optString(JSONObject args, String key, String fallback) {
        String value = args.optString(key, fallback);
        return value == null ? fallback : value.trim();
    }

    private static long optLong(JSONObject args, String key, long fallback) {
        Object value = args.opt(key);
        if (value instanceof Number) return ((Number) value).longValue();
        if (value instanceof String) {
            try {
                return Long.parseLong(((String) value).trim());
            } catch (NumberFormatException ignored) {
            }
        }
        return fallback;
    }

    private static double optDouble(JSONObject args, String key, double fallback) {
        Object value = args.opt(key);
        if (value instanceof Number) return ((Number) value).doubleValue();
        if (value instanceof String) {
            try {
                return Double.parseDouble(((String) value).trim());
            } catch (NumberFormatException ignored) {
            }
        }
        return fallback;
    }

    private static int optInt(JSONObject args, String key, int fallback) {
        Object value = args.opt(key);
        if (value instanceof Number) return ((Number) value).intValue();
        if (value instanceof String) {
            try {
                return Integer.parseInt(((String) value).trim());
            } catch (NumberFormatException ignored) {
            }
        }
        return fallback;
    }

    /**
     * Loopback receiver for the Capture UDP isolate's forwarded raw payloads. It is deliberately
     * tiny: two blocking sockets, two high-priority threads, no queues (the native runtime owns the
     * 20 ms reorder window and drop accounting). Closing the sockets unblocks receive().
     */
    private static final class LiveIngestReceiver implements AutoCloseable {
        private final int pointPort;
        private final int imuPort;
        private DatagramSocket pointSocket;
        private DatagramSocket imuSocket;
        private Thread pointThread;
        private Thread imuThread;
        private volatile boolean running;
        private volatile long pointPackets;
        private volatile long imuPackets;

        LiveIngestReceiver(int pointPort, int imuPort) {
            this.pointPort = pointPort;
            this.imuPort = imuPort;
        }

        void start() throws Exception {
            InetAddress loopback = InetAddress.getByName("127.0.0.1");
            pointSocket = bind(loopback, pointPort);
            try {
                imuSocket = bind(loopback, imuPort);
            } catch (Exception e) {
                pointSocket.close();
                pointSocket = null;
                throw e;
            }
            running = true;
            pointThread = new Thread(() -> loop(pointSocket, false), "mapping-ingest-point");
            imuThread = new Thread(() -> loop(imuSocket, true), "mapping-ingest-imu");
            pointThread.setPriority(Thread.MAX_PRIORITY);
            imuThread.setPriority(Thread.MAX_PRIORITY);
            pointThread.start();
            imuThread.start();
        }

        private static DatagramSocket bind(InetAddress loopback, int port) throws Exception {
            DatagramSocket socket = new DatagramSocket(null);
            socket.setReuseAddress(true);
            try {
                socket.setReceiveBufferSize(4 * 1024 * 1024);
            } catch (SocketException ignored) {
            }
            try {
                socket.bind(new InetSocketAddress(loopback, port));
            } catch (Exception e) {
                socket.close();
                throw new IllegalStateException("无法绑定算法入站端口 " + port + "：" + e.getMessage());
            }
            return socket;
        }

        private void loop(DatagramSocket socket, boolean imu) {
            byte[] buffer = new byte[65535];
            DatagramPacket packet = new DatagramPacket(buffer, buffer.length);
            while (running) {
                try {
                    packet.setLength(buffer.length);
                    socket.receive(packet);
                    int n = packet.getLength();
                    if (n <= 0) continue;
                    NativeBridge.ingest(0, buffer, n, imu);
                    if (imu) imuPackets++; else pointPackets++;
                } catch (SocketException e) {
                    if (running) android.util.Log.w("MappingBridge", "ingest socket stopped: " + e.getMessage());
                    break;
                } catch (Throwable t) {
                    if (running) android.util.Log.w("MappingBridge", "ingest failed: " + t);
                }
            }
        }

        long pointPackets() {
            return pointPackets;
        }

        long imuPackets() {
            return imuPackets;
        }

        @Override
        public void close() {
            running = false;
            closeQuietly(pointSocket);
            closeQuietly(imuSocket);
            join(pointThread);
            join(imuThread);
            android.util.Log.i(TAG, "ingest receiver closed: pointPackets=" + pointPackets + " imuPackets=" + imuPackets);
            pointSocket = null;
            imuSocket = null;
            pointThread = null;
            imuThread = null;
        }

        private static void closeQuietly(DatagramSocket socket) {
            if (socket != null) {
                try {
                    socket.close();
                } catch (Exception ignored) {
                }
            }
        }

        private static void join(Thread thread) {
            if (thread == null) return;
            try {
                thread.join(1500);
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
            }
        }
    }
}
