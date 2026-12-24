import 'dart:async';
import 'dart:io';

import 'package:pointtrail_flutter/acquisition/capture_acquisition.dart';

/// In-memory [CaptureAcquisition] for task/UI tests. Writes a minimal fake
/// `.zz` file in save-archive mode so the task controller's output checks pass.
class FakeCaptureAcquisition implements CaptureAcquisition {
  final StreamController<CaptureStats> _stats =
      StreamController<CaptureStats>.broadcast();
  final StreamController<String> _errors = StreamController<String>.broadcast();

  final List<CaptureStartConfig> configs = <CaptureStartConfig>[];
  final List<String> calls = <String>[];

  String? failStart;
  bool failStop = false;
  bool writeArchive = true;
  int archiveBytes = 64;
  CaptureStats finalStats = const CaptureStats(
    pointPackets: 120,
    pointBytes: 240000,
    imuPackets: 20,
    imuBytes: 6000,
  );

  bool started = false;
  bool disposed = false;

  @override
  Stream<CaptureStats> get statsStream => _stats.stream;

  @override
  Stream<String> get errorStream => _errors.stream;

  @override
  Future<void> start(CaptureStartConfig config) async {
    calls.add('start');
    if (failStart != null) throw StateError(failStart!);
    configs.add(config);
    started = true;
    _stats.add(const CaptureStats(pointPackets: 10, pointBytes: 1000));
  }

  @override
  Future<CaptureStats> stop() async {
    calls.add('stop');
    started = false;
    if (failStop) throw StateError('采集收尾失败');
    final config = configs.isNotEmpty ? configs.last : null;
    if (config != null &&
        config.mode == CaptureOutputMode.saveArchive &&
        writeArchive) {
      final path = config.archivePath;
      if (path != null) {
        final file = File(path);
        await file.parent.create(recursive: true);
        await file.writeAsBytes(<int>[
          0xd4,
          0xc3,
          0xb2,
          0xa1,
          0x02,
          0x00,
          0x04,
          0x00,
          ...List<int>.filled(archiveBytes - 8, 0),
        ]);
      }
    }
    return finalStats;
  }

  /// Simulates a fatal capture error (socket/write failure) while mapping.
  void emitError(String message) {
    if (!_errors.isClosed) _errors.add(message);
  }

  /// Simulates throttled stats from the isolate.
  void emitStats(CaptureStats stats) {
    if (!_stats.isClosed) _stats.add(stats);
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await _stats.close();
    await _errors.close();
  }
}
