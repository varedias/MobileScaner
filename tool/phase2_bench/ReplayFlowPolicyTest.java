import com.pointtrail.android.ReplayFlowPolicy;

/**
 * v0.46 simulation: compare open-loop 8x replay with the native-direct
 * queue-paced feeder against a synthetic SLAM pipeline (queue capacity 3,
 * processing slower than 8x real time). Proves the policy trade-off:
 *   - open-loop 8x: fast wall time, but many dropped scans (incomplete map);
 *   - queue-paced direct: no drops, effective speed = SLAM processing rate.
 */
public final class ReplayFlowPolicyTest {
    private static final int SCANS = 200;            // 20 s recording at 10 Hz
    private static final int POINT_PACKETS = 220;    // packets per scan
    private static final int IMU_PACKETS = 20;
    private static final double RECORDING_SCAN_MS = 100.0;
    private static final double SLAM_PROCESS_MS = 45.0; // SLAM can process ~2.22x real time
    private static final int QUEUE_CAPACITY = ReplayFlowPolicy.NATIVE_SCAN_QUEUE_CAPACITY;

    static final class Pipeline {
        int queued = 0;
        int processing = 0;
        int processed = 0;
        int dropped = 0;
        double busyUntil = 0.0;

        void submit(double now) {
            if (processing == 0 && queued == 0) {
                start(now);
                return;
            }
            if (queued >= QUEUE_CAPACITY) {
                // SlamPipeline::submit: if(scans_.size()>=3){scans_.pop_front();++dropped_;}
                dropped++;
                return;
            }
            queued++;
        }

        private void start(double now) {
            processing = 1;
            busyUntil = now + SLAM_PROCESS_MS;
            processed++;
        }

        void advance(double now) {
            while (processing == 1 && now >= busyUntil) {
                if (queued > 0) {
                    queued--;
                    processed++;
                    processing = 1;
                    busyUntil = now + SLAM_PROCESS_MS;
                } else {
                    processing = 0;
                    break;
                }
            }
        }
    }

    static final class Result {
        double wallMs;
        int processed;
        int dropped;
    }

    /** Open-loop sender: emits one scan every 100ms/8 = 12.5ms regardless of backlog. */
    static Result openLoop8x() {
        Pipeline p = new Pipeline();
        double now = 0;
        int completed = 0;
        int totalScans = SCANS;
        while (completed < totalScans) {
            p.advance(now);
            p.submit(now);
            completed++;
            now += RECORDING_SCAN_MS / 8.0;
        }
        // drain tail until SLAM has finished everything it accepted
        double end = now;
        while (p.processing == 1 || p.queued > 0) {
            p.advance(end);
            if (p.processing == 1 || p.queued > 0) end += 1.0;
        }
        Result r = new Result();
        r.wallMs = end;
        r.processed = p.processed;
        r.dropped = p.dropped;
        return r;
    }

    /**
     * Native-direct feeder: ingests a scan's packets quickly, samples the
     * native queue every 32 packets, pauses while queuedScans >= 1, resumes
     * when empty. The only feeder is this thread → queue can never exceed 1
     * completed scan; all scans are accepted.
     */
    static Result queuePacedDirect() {
        Pipeline p = new Pipeline();
        double now = 0;
        double tailTimeoutMs = ReplayFlowPolicy.TAIL_DRAIN_TIMEOUT_MS;
        int completed = 0;
        int packetsSinceSample = 0;
        int consecutiveEmpty = 0;
        while (completed < SCANS) {
            p.advance(now);
            // feed one scan's packets; per-packet work is tiny (direct JNI ingest)
            int packets = POINT_PACKETS + IMU_PACKETS;
            boolean scanSubmitted = false;
            for (int i = 0; i < packets; i++) {
                p.advance(now);
                if (p.queued >= ReplayFlowPolicy.MAX_QUEUED_SCANS || ReplayFlowPolicy.shouldPause(p.queued)) {
                    // pause before ingesting the next packet until the queue is empty
                    double waitStart = now;
                    while (ReplayFlowPolicy.shouldPause(p.queued) || p.queued > 0) {
                        p.advance(now);
                        if (p.queued == 0) break;
                        if (now - waitStart > ReplayFlowPolicy.STALL_TIMEOUT_MS) {
                            throw new IllegalStateException("stall");
                        }
                        now += 2.0; // WAIT_POLL_NANOS ~ 2ms (rounded up for simulation)
                    }
                }
                now += 0.01; // per-packet ingest cost (JNI decode + queue)
                packetsSinceSample++;
                if (!scanSubmitted && i == POINT_PACKETS - 1) {
                    // the last point packet completes the scan (IMU packets are interleaved in reality)
                    p.submit(now);
                    scanSubmitted = true;
                }
                if (packetsSinceSample >= ReplayFlowPolicy.SAMPLE_EVERY_PACKETS) {
                    packetsSinceSample = 0;
                }
            }
            completed++;
        }
        // tail: wait for two consecutive empty-queue samples, bounded
        double startTail = now;
        while (now - startTail < tailTimeoutMs) {
            p.advance(now);
            if (p.queued == 0 && p.processing == 0) {
                consecutiveEmpty++;
            } else {
                consecutiveEmpty = 0;
            }
            if (ReplayFlowPolicy.tailDrained(p.queued, consecutiveEmpty)) break;
            now += 2.0;
        }
        // finish pipeline
        while (p.processing == 1 || p.queued > 0) {
            p.advance(now);
            if (p.processing == 1 || p.queued > 0) now += 1.0;
        }
        Result r = new Result();
        r.wallMs = now;
        r.processed = p.processed;
        r.dropped = p.dropped;
        return r;
    }

    public static void main(String[] args) {
        if (ReplayFlowPolicy.shouldPause(0) || !ReplayFlowPolicy.shouldPause(1)
                || !ReplayFlowPolicy.shouldPause(QUEUE_CAPACITY)) {
            throw new AssertionError("queue pause policy mismatch");
        }
        if (!ReplayFlowPolicy.tailDrained(0, 2) || ReplayFlowPolicy.tailDrained(1, 2)
                || ReplayFlowPolicy.tailDrained(0, 1)) {
            throw new AssertionError("tail-drain policy mismatch");
        }
        Result open = openLoop8x();
        Result paced = queuePacedDirect();
        double recordingMs = SCANS * RECORDING_SCAN_MS;
        System.out.println("FLOWSIM recording=" + SCANS + " scans (" + recordingMs + " ms @10Hz), "
                + "SLAM process=" + SLAM_PROCESS_MS + " ms/scan (~" + (RECORDING_SCAN_MS / SLAM_PROCESS_MS) + "x realtime), "
                + "queue capacity=" + QUEUE_CAPACITY);
        System.out.println(String.format("FLOWSIM open-loop-8x: wall=%.0f ms, effective=%.2fx, processed=%d/%d, droppedScans=%d, complete=%s",
                open.wallMs, recordingMs / open.wallMs, open.processed, SCANS, open.dropped, open.dropped == 0 && open.processed == SCANS));
        System.out.println(String.format("FLOWSIM queue-paced-direct: wall=%.0f ms, effective=%.2fx, processed=%d/%d, droppedScans=%d, complete=%s",
                paced.wallMs, recordingMs / paced.wallMs, paced.processed, SCANS, paced.dropped, paced.dropped == 0 && paced.processed == SCANS));
        if (paced.dropped != 0 || paced.processed != SCANS) {
            throw new AssertionError("queue-paced direct must be complete with zero drops");
        }
        if (open.dropped == 0) {
            throw new AssertionError("open-loop 8x was expected to overflow this slower SLAM model");
        }
        System.out.println("FLOWSIM PASS: pacing trades blind wall speed for completeness; "
                + "effective rate = min(requested speed, SLAM throughput)");
    }
}
