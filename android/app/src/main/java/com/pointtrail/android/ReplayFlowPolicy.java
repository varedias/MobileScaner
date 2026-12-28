package com.pointtrail.android;

/**
 * v0.46 fast-PCD completeness: pure, Android-free backpressure policy shared by
 * the native-direct PCAP feeder and the {@code tool/phase2_bench/ReplayFlowPolicyTest}
 * simulation harness.
 *
 * <p>Why this exists: the old fast path replayed the PCAP through an open-loop
 * UDP chain (PCAP sender -> Dart capture isolate -> loopback UDP -> Java ingest
 * receiver -> native SLAM). At a fixed 4×/8× the native SLAM scan queue
 * ({@code SlamPipeline::submit}, capacity 3 in {@code native/src/slam_pipeline.cpp})
 * can overflow and silently drop the oldest scans ({@code inputDropped}); UDP
 * socket buffers can also silently drop datagrams. No stage signalled the
 * PCAP sender to slow down.</p>
 *
 * <p>The new fast path feeds packets directly into {@code NativeBridge.ingest}
 * and pauses when the native scan queue already has a pending scan. The only
 * feeder is the replay thread, so sampling every 32 sensor packets (well below
 * one scan's ~hundreds of packets) plus waiting for {@code queuedScans == 0}
 * keeps the queue below capacity without dropping scans. Effective replay
 * speed therefore becomes the SLAM's real processing rate (fastest safe), not
 * an arbitrary wall-clock multiplier.</p>
 */
public final class ReplayFlowPolicy {
    private ReplayFlowPolicy() {}

    /** How often to sample NativeBridge.telemetry() while feeding directly. */
    public static final int SAMPLE_EVERY_PACKETS = 32;

    /** Pause direct ingest whenever at least this many scans are queued. */
    public static final int MAX_QUEUED_SCANS = 1;

    /** Poll interval while waiting for the native scan queue to drain. */
    public static final long WAIT_POLL_NANOS = 2_000_000L; // 2 ms

    /**
     * While paused for a pending scan, the replay thread keeps reading the PCAP:
     * IMU packets are still ingested (a queued scan needs its trailing IMU to be
     * processable — pausing everything deadlocks: observed on-device v0.46
     * first build, sent=160/39170, queuedScans=1 for 20 s). Point packets read
     * during this pause are held in-order in a bounded queue and flushed as soon
     * as the scan queue has room. 512 point packets ≈ 2+ scans of look-ahead.
     */
    public static final int MAX_HELD_POINT_PACKETS = 512;

    /** Maximum wait for a drained tail before finishing (finish still saves the map). */
    public static final long TAIL_DRAIN_TIMEOUT_MS = 8_000L;

    /** If SLAM stops consuming for this long while we are paused, fail instead of hanging. */
    public static final long STALL_TIMEOUT_MS = 20_000L;

    /** SlamPipeline::submit capacity (kept here for the simulation harness). */
    public static final int NATIVE_SCAN_QUEUE_CAPACITY = 3;

    /** True when the direct feeder must wait for the native scan queue to drain. */
    public static boolean shouldPause(int queuedScans) {
        return queuedScans >= MAX_QUEUED_SCANS;
    }

    /** True when the tail wait has seen two consecutive empty-queue samples. */
    public static boolean tailDrained(int queuedScans, int consecutiveEmptySamples) {
        return queuedScans == 0 && consecutiveEmptySamples >= 2;
    }
}
