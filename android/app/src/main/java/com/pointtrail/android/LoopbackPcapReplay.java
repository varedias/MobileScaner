package com.pointtrail.android;

import android.os.SystemClock;
import android.util.Log;

import org.json.JSONObject;

import java.io.File;
import java.io.IOException;
import java.net.DatagramPacket;
import java.net.DatagramSocket;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.util.ArrayDeque;
import java.util.concurrent.locks.LockSupport;

/**
 * Import-test replay: reads a classic PCAP recording (.zz / .pcap) and sends
 * the raw Mid-360 payloads back into the device's radar loopback ports
 * (56301/56401) at a configurable speed.
 *
 * <p>This deliberately does NOT touch the SLAM engine: the normal Dart capture
 * receiver listens on those ports, applies its own buffering/alignment/reorder
 * and forwards the packets to {@link LiveIngestReceiver}. Imported recordings
 * therefore exercise the exact same pipeline as a live sensor (real-time
 * viewer, auto stop, final PCD).</p>
 *
 * <p>Accepted sensor datagrams: destination UDP port 56301/56401 (recordings
 * saved by this app), or source port 56300/56400 with a Livox payload
 * (Capture-style recordings, mapped to source+1). All other UDP traffic in the
 * PCAP is ignored.</p>
 */
final class LoopbackPcapReplay {
    private static final String TAG = "PcapReplay";
    private final File file;
    private volatile double speed;
    private final int pointPort;
    private final int imuPort;
    private final int total;
    /**
     * v0.46 fast-output path: when true, PCAP sensor payloads are fed DIRECTLY
     * into NativeBridge.ingest on this thread (no UDP hops / Dart capture /
     * Java receiver) and paused whenever the native SLAM scan queue has a
     * pending scan, so the replay runs at the SLAM's real processing rate and
     * never overflows the 3-scan native queue. See ReplayFlowPolicy.
     */
    private final boolean direct;
    private volatile int lastQueuedScans;
    private volatile int lastInputDropped = -1;
    private volatile int observedScanDrops;
    private volatile long lastProgressMs;
    private final long firstNs;
    /** Pacing anchor: at anchorWallNs the recording position was anchorOffsetNs. */
    private long anchorWallNs;
    private long anchorOffsetNs;

    private volatile boolean running;
    private volatile boolean finished;
    private volatile String error = "";
    private volatile int sent;
    private volatile int pointSent;
    private volatile int imuSent;
    private volatile double elapsedSeconds;
    private Thread thread;

    LoopbackPcapReplay(File file, double speed, int pointPort, int imuPort, boolean direct) throws Exception {
        if (file == null || !file.isFile()) throw new IOException("回放文件不存在");
        if (file.length() < 24) throw new IOException("回放文件为空或不是 classic PCAP");
        this.file = file;
        this.speed = speed > 0 ? speed : 0.5;
        this.pointPort = pointPort;
        this.imuPort = imuPort;
        this.direct = direct;

        // Pass 1: validate the PCAP and count sensor packets for progress.
        int count = 0;
        long first = -1;
        try (PcapReader reader = new PcapReader(file)) {
            PcapReader.Datagram d;
            while ((d = reader.next()) != null) {
                if (!isSensor(d)) continue;
                if (first < 0) first = d.captureNs;
                count++;
            }
        } catch (IOException e) {
            throw new IOException(describe(e));
        } catch (RuntimeException e) {
            throw new IOException("无法解析回放文件：" + e.getClass().getSimpleName());
        }
        if (count == 0 || first < 0) {
            throw new IOException("PCAP 中没有 Mid-360 点云/IMU UDP 数据");
        }
        this.total = count;
        this.firstNs = first;
    }

    private static String describe(Throwable e) {
        String m = e.getMessage();
        return m == null || m.isEmpty() ? e.getClass().getSimpleName() : m;
    }

    /** True for radar payloads in either Capture-style or app-archive PCAPs. */
    private static boolean isSensor(PcapReader.Datagram d) {
        if (d == null || d.payload == null) return false;
        if ((d.sourcePort == 56300 || d.sourcePort == 56400) && d.payload.length >= 36) return true;
        if (d.destinationPort != 56301 && d.destinationPort != 56401) return false;
        return d.payload.length >= 20;
    }

    private int targetPort(PcapReader.Datagram d) {
        if (d.destinationPort == 56301 || d.destinationPort == 56401) return d.destinationPort == 56301 ? pointPort : imuPort;
        return d.sourcePort == 56300 ? pointPort : imuPort;
    }

    void start() {
        if (thread != null) throw new IllegalStateException("回放已启动");
        running = true;
        thread = new Thread(this::play, "pcap-loopback-replay");
        thread.setDaemon(true);
        thread.start();
    }

    private void play() {
        if (direct) {
            playDirect();
            return;
        }
        InetAddress host;
        try {
            host = InetAddress.getByName("127.0.0.1");
        } catch (Exception e) {
            error = "无法解析回环地址";
            running = false;
            finished = true;
            return;
        }
        try (PcapReader reader = new PcapReader(file);
             DatagramSocket points = new DatagramSocket(new InetSocketAddress("127.0.0.2", 0));
             DatagramSocket imu = new DatagramSocket(new InetSocketAddress("127.0.0.2", 0))) {
            synchronized (this) {
                anchorWallNs = SystemClock.elapsedRealtimeNanos();
                anchorOffsetNs = 0L;
            }
            PcapReader.Datagram d;
            while (running && (d = reader.next()) != null) {
                if (!isSensor(d)) continue;
                final long offsetNs = Math.max(0L, d.captureNs - firstNs);
                final long targetNs;
                synchronized (this) {
                    targetNs = anchorWallNs + (long) ((offsetNs - anchorOffsetNs) / speed);
                }
                long waitNs;
                while (running && (waitNs = targetNs - SystemClock.elapsedRealtimeNanos()) > 0) {
                    LockSupport.parkNanos(Math.min(waitNs, 10_000_000L));
                }
                if (!running) break;
                final int port = targetPort(d);
                DatagramSocket socket = port == pointPort ? points : imu;
                socket.send(new DatagramPacket(d.payload, d.payload.length, host, port));
                sent++;
                if (port == pointPort) pointSent++; else imuSent++;
                elapsedSeconds = offsetNs * 1e-9;
            }
        } catch (Exception e) {
            if (running) error = describe(e);
        } finally {
            running = false;
            finished = true;
        }
    }

    // ---------------------------------------------------------------------
    // v0.46 native-direct fast replay with closed-loop scan-queue pacing
    // ---------------------------------------------------------------------

    private static final class NativeFlow {
        final int queuedScans;
        final int inputDropped;
        final int processed;
        NativeFlow(int queuedScans, int inputDropped, int processed) {
            this.queuedScans = queuedScans;
            this.inputDropped = inputDropped;
            this.processed = processed;
        }
    }

    /** Samples native telemetry cheaply (called every 32 packets / while paused). */
    private NativeFlow sampleNativeFlow() {
        try {
            JSONObject t = new JSONObject(NativeBridge.telemetry());
            return new NativeFlow(
                    t.optInt("queuedScans", 0),
                    t.optInt("inputDropped", -1),
                    t.optInt("processed", 0));
        } catch (Throwable e) {
            // Telemetry is best-effort; fail open (never deadlock the replay on
            // a transient telemetry error). The queue gate will retry next sample.
            return new NativeFlow(0, -1, 0);
        }
    }

    private void observeFlow(NativeFlow flow) {
        lastQueuedScans = flow.queuedScans;
        if (flow.inputDropped >= 0) {
            if (lastInputDropped >= 0 && flow.inputDropped > lastInputDropped) {
                observedScanDrops += flow.inputDropped - lastInputDropped;
                Log.w(TAG, "direct replay observed native inputDropped=" + flow.inputDropped
                        + " (delta +" + (flow.inputDropped - lastInputDropped)
                        + "); queue=" + flow.queuedScans + " processed=" + flow.processed);
            }
            lastInputDropped = flow.inputDropped;
        }
    }

    /**
     * Native-direct feeder: skips the lossy open-loop UDP chain for fast output.
     *
     * <p>For each PCAP sensor payload we call {@code NativeBridge.ingest(0,...)}
     * (the same native entry the Java ingest receiver uses). Because this
     * replay thread is the ONLY feeder, pausing when the native scan queue has
     * >= 1 pending scan (sampled every 32 packets, well below one scan's ~220
     * point packets) guarantees the 3-slot SlamPipeline queue can never fill:
     * no scans are dropped by {@code inputDropped}. Feeding is as fast as the
     * native SLAM consumes → effective speed = max safe throughput, not a
     * blind wall-clock 4×/8× multiplier. Archived PCAP records are already
     * timestamp-ordered (and native still runs its 20 ms reorder window), so
     * bypassing Dart's 80 ms reorder does not lose ordering.</p>
     */
    /** Ingests one sensor payload directly and updates progress/diagnostics. */
    private void ingestDirect(PcapReader.Datagram d, boolean imu) {
        final long offsetNs = Math.max(0L, d.captureNs - firstNs);
        NativeBridge.ingest(0, d.payload, d.payload.length, imu);
        sent++;
        if (imu) imuSent++; else pointSent++;
        elapsedSeconds = offsetNs * 1e-9;
        lastProgressMs = SystemClock.elapsedRealtime();
    }

    private void playDirect() {
        synchronized (this) {
            anchorWallNs = SystemClock.elapsedRealtimeNanos();
            anchorOffsetNs = 0L;
        }
        lastProgressMs = SystemClock.elapsedRealtime();
        int packetsSinceSample = 0;
        int tailEmptySamples = 0;
        // v0.46 direct-build fix (real-device deadlock): while the native scan
        // queue is paused we must keep feeding IMU packets — a queued scan waits
        // in SlamPipeline::processLoop until its trailing IMU is present. Point
        // packets read during the pause are held in original order and flushed
        // once the queue has room. First build paused everything at queued==1
        // after ~160 packets (one scan) and stalled for 20 s with
        // inputDropped=0 / queuedScans=1.
        final ArrayDeque<PcapReader.Datagram> heldPoints = new ArrayDeque<>();
        boolean inputDone = false;
        try (PcapReader reader = new PcapReader(file)) {
            while (running && !inputDone) {
                // ---- paused on a pending scan ----
                if (!heldPoints.isEmpty() && ReplayFlowPolicy.shouldPause(lastQueuedScans)) {
                    // Feed IMU ahead (needed to make the queued scan processable);
                    // hold point packets in order (bounded look-ahead).
                    if (heldPoints.size() < ReplayFlowPolicy.MAX_HELD_POINT_PACKETS) {
                        final PcapReader.Datagram nd = reader.next();
                        if (nd == null) {
                            inputDone = true;
                            break;
                        }
                        if (!isSensor(nd)) continue;
                        if (targetPort(nd) == imuPort) {
                            ingestDirect(nd, true);
                            packetsSinceSample++;
                            if (packetsSinceSample >= ReplayFlowPolicy.SAMPLE_EVERY_PACKETS) {
                                packetsSinceSample = 0;
                                observeFlow(sampleNativeFlow());
                            }
                        } else {
                            heldPoints.addLast(nd);
                        }
                        // Refresh the queue state often while paused (every held
                        // packet / every IMU) so we resume as soon as it drains.
                        if (heldPoints.size() % 4 == 0 || targetPort(nd) == imuPort) {
                            observeFlow(sampleNativeFlow());
                        }
                    } else {
                        // Look-ahead bound reached: only poll the queue.
                        LockSupport.parkNanos(ReplayFlowPolicy.WAIT_POLL_NANOS);
                        observeFlow(sampleNativeFlow());
                    }
                    if (SystemClock.elapsedRealtime() - lastProgressMs
                            > ReplayFlowPolicy.STALL_TIMEOUT_MS) {
                        error = "算法处理停滞，已停止回放";
                        running = false;
                        break;
                    }
                    continue;
                }

                // ---- flush held point packets in PCAP order ----
                if (!heldPoints.isEmpty()) {
                    final PcapReader.Datagram hp = heldPoints.removeFirst();
                    ingestDirect(hp, false);
                    packetsSinceSample++;
                    if (packetsSinceSample >= ReplayFlowPolicy.SAMPLE_EVERY_PACKETS) {
                        packetsSinceSample = 0;
                        observeFlow(sampleNativeFlow());
                    }
                    continue;
                }

                // ---- normal sequential read ----
                final PcapReader.Datagram d = reader.next();
                if (d == null) {
                    inputDone = true;
                    break;
                }
                if (!isSensor(d)) continue;
                final boolean imu = targetPort(d) == imuPort;
                if (!imu && ReplayFlowPolicy.shouldPause(lastQueuedScans)) {
                    // Hold this point, refresh the queue, then the paused branch
                    // above feeds IMU / holds more points until the queue drains.
                    heldPoints.addLast(d);
                    observeFlow(sampleNativeFlow());
                    continue;
                }
                ingestDirect(d, imu);
                packetsSinceSample++;
                if (packetsSinceSample >= ReplayFlowPolicy.SAMPLE_EVERY_PACKETS) {
                    packetsSinceSample = 0;
                    observeFlow(sampleNativeFlow());
                }
            }

            // ---- tail: flush held points as room appears, then wait for the
            // native scan queue to drain (bounded). Pending reorder packets are
            // flushed by NativeBridge.stop() later. ----
            if (running) {
                final long tailStart = SystemClock.elapsedRealtime();
                while (running
                        && SystemClock.elapsedRealtime() - tailStart < ReplayFlowPolicy.TAIL_DRAIN_TIMEOUT_MS) {
                    if (!heldPoints.isEmpty()) {
                        if (!ReplayFlowPolicy.shouldPause(lastQueuedScans)) {
                            final PcapReader.Datagram hp = heldPoints.removeFirst();
                            ingestDirect(hp, false);
                            packetsSinceSample++;
                            if (packetsSinceSample >= ReplayFlowPolicy.SAMPLE_EVERY_PACKETS) {
                                packetsSinceSample = 0;
                                observeFlow(sampleNativeFlow());
                            }
                            continue;
                        }
                        // Queue paused: poll only (all remaining IMU already fed
                        // before/while the paused branch read ahead; if the PCAP
                        // ended first, NativeBridge.stop() flushes the rest).
                        observeFlow(sampleNativeFlow());
                    } else {
                        observeFlow(sampleNativeFlow());
                        tailEmptySamples = lastQueuedScans == 0 ? tailEmptySamples + 1 : 0;
                        if (ReplayFlowPolicy.tailDrained(lastQueuedScans, tailEmptySamples)) {
                            break;
                        }
                    }
                    LockSupport.parkNanos(ReplayFlowPolicy.WAIT_POLL_NANOS);
                }
            }
        } catch (Exception e) {
            if (running) error = describe(e);
        } finally {
            Log.i(TAG, "direct replay finished sent=" + sent + "/" + total
                    + " processedQueue=" + lastQueuedScans
                    + " observedScanDrops=" + observedScanDrops
                    + " heldPoints=" + heldPoints.size());
            running = false;
            finished = true;
        }
    }

    boolean isRunning() { return running; }
    boolean isFinished() { return finished; }
    String error() { return error; }
    int sent() { return sent; }
    int total() { return total; }
    int pointSent() { return pointSent; }
    int imuSent() { return imuSent; }
    double speed() { return speed; }
    double elapsedSeconds() { return elapsedSeconds; }
    boolean isDirect() { return direct; }
    int queuedScans() { return lastQueuedScans; }
    int observedScanDrops() { return observedScanDrops; }

    /**
     * Changes playback speed on the fly. The current recording position is
     * preserved and the remaining timeline is re-paced from "now".
     */
    synchronized void setSpeed(double next) {
        if (next <= 0 || Double.isNaN(next) || Double.isInfinite(next)) return;
        final long now = SystemClock.elapsedRealtimeNanos();
        final long elapsed = now - anchorWallNs;
        if (elapsed > 0) anchorOffsetNs += (long) (elapsed * speed);
        anchorWallNs = now;
        speed = next;
    }

    /** Cancels playback; may be called from any thread. Idempotent. */
    void close() {
        running = false;
        Thread t = thread;
        if (t != null) {
            t.interrupt();
            try {
                t.join(1500);
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
            }
        }
    }
}
