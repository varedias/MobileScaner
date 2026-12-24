// Ported from Capture
// (`Mid360_Pcap_Capture/lib/utils/livox_timestamp_resolver.dart`).
// Attribution: Capture / zz_capture project. Adapted unchanged for PointTrail's
// self-contained fused acquisition module (imports the local
// `livox_packet_timestamp.dart`).
import 'dart:math' as math;
import 'dart:typed_data';

import 'livox_packet_timestamp.dart';

/// 将 Livox 数据包时间戳稳定映射为单调递增的 PCAP 时间戳。
///
/// 设计目标：
/// 1. 优先使用雷达原始时间戳，保持传感器时序语义。
/// 2. 当个别包解析失败时，继续沿用已锁定的雷达时基，避免回退到手机时钟。
/// 3. 始终保证输出单调递增，减少后端时序抖动。
class LivoxTimestampResolver {
  final int _fallbackEpochUs;
  final Stopwatch _fallbackClock;

  static const int _maxBootstrapGapUs = 3 * 1000 * 1000;
  static const int _maxBackwardJumpUs = 500 * 1000;

  bool _sensorClockLocked = false;
  int _sensorClockOffsetUs = 0;
  int _pendingSensorSeedUs = -1;
  int _lastSensorTimestampUs = -1;
  int _lastOutputTimestampUs = -1;
  int _lastLocalTimestampUs = -1;

  LivoxTimestampResolver({int? fallbackEpochUs, Stopwatch? fallbackClock})
    : _fallbackEpochUs =
          fallbackEpochUs ?? DateTime.now().microsecondsSinceEpoch,
      _fallbackClock = fallbackClock ?? (Stopwatch()..start()) {
    if (!_fallbackClock.isRunning) {
      _fallbackClock.start();
    }
  }

  int _localNowUs() => _fallbackEpochUs + _fallbackClock.elapsedMicroseconds;

  int? _resolveFromSensorClock(int rawSensorUs, int localNowUs) {
    if (!_sensorClockLocked) {
      if (_pendingSensorSeedUs < 0) {
        _pendingSensorSeedUs = rawSensorUs;
        return null;
      }

      final bootstrapDeltaUs = rawSensorUs - _pendingSensorSeedUs;
      if (bootstrapDeltaUs > 0 && bootstrapDeltaUs <= _maxBootstrapGapUs) {
        if (_lastOutputTimestampUs >= 0) {
          _sensorClockOffsetUs = (_lastOutputTimestampUs + 1) - rawSensorUs;
        }
        _sensorClockLocked = true;
        _pendingSensorSeedUs = -1;
        _lastSensorTimestampUs = rawSensorUs;
        return rawSensorUs + _sensorClockOffsetUs;
      }

      // 重置种子并继续等待下一对稳定样本，避免单个异常包导致时基误锁。
      _pendingSensorSeedUs = rawSensorUs;
      return null;
    }

    if (_lastSensorTimestampUs >= 0) {
      final sensorDeltaUs = rawSensorUs - _lastSensorTimestampUs;
      final localDeltaUs = _lastLocalTimestampUs >= 0
          ? localNowUs - _lastLocalTimestampUs
          : 1;
      final safeLocalDeltaUs = localDeltaUs > 0 ? localDeltaUs : 1;
      final maxForwardJumpUs = math.max(
        2 * 1000 * 1000,
        safeLocalDeltaUs * 4 + 500 * 1000,
      );

      if (sensorDeltaUs < -_maxBackwardJumpUs ||
          sensorDeltaUs > maxForwardJumpUs) {
        return null;
      }
    }

    _lastSensorTimestampUs = rawSensorUs;
    return rawSensorUs + _sensorClockOffsetUs;
  }

  int resolve(Uint8List payload) {
    final localNowUs = _localNowUs();
    final livoxTs = LivoxPacketTimestamp.tryParse(payload);

    int candidateUs;
    if (livoxTs != null) {
      final rawSensorUs = livoxTs.timestampMicros;
      final sensorCandidateUs = _resolveFromSensorClock(
        rawSensorUs,
        localNowUs,
      );
      if (sensorCandidateUs != null) {
        candidateUs = sensorCandidateUs;
      } else if (_sensorClockLocked &&
          _lastOutputTimestampUs >= 0 &&
          _lastLocalTimestampUs >= 0) {
        final deltaUs = localNowUs - _lastLocalTimestampUs;
        final safeDeltaUs = deltaUs > 0 ? deltaUs : 1;
        candidateUs = _lastOutputTimestampUs + safeDeltaUs;
      } else {
        candidateUs = localNowUs;
      }
    } else if (_sensorClockLocked &&
        _lastOutputTimestampUs >= 0 &&
        _lastLocalTimestampUs >= 0) {
      final deltaUs = localNowUs - _lastLocalTimestampUs;
      final safeDeltaUs = deltaUs > 0 ? deltaUs : 1;
      candidateUs = _lastOutputTimestampUs + safeDeltaUs;
    } else {
      candidateUs = localNowUs;
    }

    if (_lastOutputTimestampUs >= 0 && candidateUs <= _lastOutputTimestampUs) {
      candidateUs = _lastOutputTimestampUs + 1;
    }

    _lastOutputTimestampUs = candidateUs;
    _lastLocalTimestampUs = localNowUs;
    return candidateUs;
  }
}
