package com.pointtrail.android;

import android.os.SystemClock;
import java.io.File;
import java.io.IOException;
import java.net.DatagramPacket;
import java.net.DatagramSocket;
import java.net.InetAddress;
import java.net.InetSocketAddress;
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
    private final File file;
    private volatile double speed;
    private final int pointPort;
    private final int imuPort;
    private final int total;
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

    LoopbackPcapReplay(File file, double speed, int pointPort, int imuPort) throws Exception {
        if (file == null || !file.isFile()) throw new IOException("回放文件不存在");
        if (file.length() < 24) throw new IOException("回放文件为空或不是 classic PCAP");
        this.file = file;
        this.speed = speed > 0 ? speed : 0.5;
        this.pointPort = pointPort;
        this.imuPort = imuPort;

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

    boolean isRunning() { return running; }
    boolean isFinished() { return finished; }
    String error() { return error; }
    int sent() { return sent; }
    int total() { return total; }
    int pointSent() { return pointSent; }
    int imuSent() { return imuSent; }
    double speed() { return speed; }
    double elapsedSeconds() { return elapsedSeconds; }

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
