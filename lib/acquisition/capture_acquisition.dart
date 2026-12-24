import 'dart:async';

/// Radar data ports used by the Mid-360 once it targets this phone (Capture's
/// original defaults). The UDP receiver owns these exclusively.
const int kRadarPointPort = 56301;
const int kRadarImuPort = 56401;

/// Loopback ports where the acquisition isolate forwards raw payloads to the
/// Java `LiveIngestReceiver`, which pushes them into the native SLAM runtime.
/// Kept separate from the radar ports so capture and algorithm never compete
/// for the same socket.
const int kEnginePointPort = 56311;
const int kEngineImuPort = 56411;

/// The two ways a capture session can terminate. This is the user's choice in
/// the live page; [liveMapping] is the default.
enum CaptureOutputMode {
  liveMapping('实时建图', '采集数据直接进入 SLAM，结束后保存 PCD'),
  saveArchive('保存录包', '仅保存为 .zz（classic PCAP），不启动 SLAM');

  const CaptureOutputMode(this.label, this.description);

  final String label;
  final String description;
}

/// Immutable configuration of one capture session.
class CaptureStartConfig {
  const CaptureStartConfig({
    required this.mode,
    this.archivePath,
    this.pointPort = kRadarPointPort,
    this.imuPort = kRadarImuPort,
    this.forwardPointPort = kEnginePointPort,
    this.forwardImuPort = kEngineImuPort,
    this.receiveBufferBytes = 2 * 1024 * 1024,
    this.flushInterval = const Duration(milliseconds: 500),
  });

  final CaptureOutputMode mode;

  /// Destination `.zz` PCAP path. Required for [CaptureOutputMode.saveArchive],
  /// ignored for live mapping.
  final String? archivePath;

  final int pointPort;
  final int imuPort;

  /// Loopback targets used in live-mapping mode. Ignored in save-archive mode.
  final int forwardPointPort;
  final int forwardImuPort;

  final int receiveBufferBytes;
  final Duration flushInterval;
}

/// Statistics emitted by the receiver (at most a few times per second).
class CaptureStats {
  const CaptureStats({
    this.pointPackets = 0,
    this.pointBytes = 0,
    this.imuPackets = 0,
    this.imuBytes = 0,
    this.droppedPackets = 0,
  });

  static const CaptureStats zero = CaptureStats();

  /// Packets emitted to the active sink: forwarded to the engine (live
  /// mapping) or written to the `.zz` file (save archive).
  final int pointPackets;
  final int pointBytes;
  final int imuPackets;
  final int imuBytes;

  /// Packets discarded by the bounded acquisition buffers. Some loss is
  /// tolerated and surfaced in the task status panel.
  final int droppedPackets;

  int get totalPackets => pointPackets + imuPackets;
  int get totalBytes => pointBytes + imuBytes;
}

/// Acquisition abstraction consumed by the task controller.
///
/// The production implementation is `UdpCaptureService` (Capture's isolate
/// receiver, adapted to feed either the engine or a PCAP file). Tests inject a
/// fake. The service has its own lifecycle: [stop] flushes and joins the
/// isolate before returning, and [dispose] releases all resources.
abstract class CaptureAcquisition {
  /// Throttled capture statistics while running.
  Stream<CaptureStats> get statsStream;

  /// Fatal capture errors (socket bind failure, write failure, ...).
  Stream<String> get errorStream;

  /// Starts receiving. Throws on invalid config or bind failure.
  Future<void> start(CaptureStartConfig config);

  /// Stops receiving, drains buffers, flushes the PCAP sink (archive mode) and
  /// waits for the isolate to finish. Returns the final statistics.
  Future<CaptureStats> stop();

  /// Releases subscriptions and isolate resources. Idempotent.
  Future<void> dispose();
}
