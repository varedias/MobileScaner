import 'dart:convert';

import 'package:flutter/services.dart';

import 'engine_models.dart';

/// Error thrown when the native mapping bridge rejects a command.
class MappingBridgeException implements Exception {
  const MappingBridgeException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Thin abstraction over the `pointtrail/mapping` platform channel.
///
/// One implementation for Android ([MethodChannelMappingBridge]) and in-memory
/// fakes for unit/widget tests. All methods are commands; task lifecycle,
/// timers, naming and retries belong to the controller, not the bridge.
abstract class MappingBridge {
  /// Engines, directories, version and saved engine selection.
  Future<MappingBootstrap> bootstrap();

  /// Persist the engine used for the next mapping task (idle only).
  Future<String> selectEngine(String id);

  /// Start the native SLAM pipeline in "external ingest" mode.
  ///
  /// [archivePath]/[trajectoryPath] are internal cache paths (the archive keeps
  /// the native incremental map format, not the final PCD). Raw radar packets
  /// are expected on loopback [pointPort]/[imuPort] from the acquisition layer.
  Future<void> startMapping({
    required String engine,
    required String archivePath,
    required String trajectoryPath,
    int pointPort = 56311,
    int imuPort = 56411,
  });

  /// Stop the pipeline, optionally write the final map to [pcdPath], and
  /// return the last telemetry snapshot.
  Future<MappingStopResult> stopMapping({String? pcdPath});

  /// Current active flag, selected engine and telemetry (polls while mapping).
  Future<MappingStatus> status();

  /// Silent live-viewer snapshot: writes the current registered cloud to [path].
  Future<MappingSnapshot> snapshotPcd(String path);

  /// Starts replaying a classic PCAP (`.zz` / `.pcap`) at [speed]× capture
  /// timing (normal replay: loopback UDP → capture → native ingest). Only valid
  /// while a mapping session is active; progress/finish state is reported
  /// through [MappingStatus.replay]. Used by the in-app import-test flow.
  ///
  /// v0.46: [direct] = true is the fast-output path — native-direct ingest with
  /// scan-queue backpressure (bypasses the lossy open-loop UDP chain; effective
  /// speed = native SLAM processing rate, not a blind multiplier). [speed] is
  /// still reported/validated for compatibility but direct mode is paced by the
  /// consumer, not by wall-clock ×speed.
  Future<void> startReplay({
    required String path,
    double speed = 0.5,
    bool direct = false,
  });

  /// Cancels a running replay (idempotent). The mapping session stays active;
  /// the controller follows with its normal stop/save flow.
  Future<void> cancelReplay();

  /// Changes the playback speed of the running replay on the fly.
  Future<void> setReplaySpeed(double speed);

  /// Incremental live-preview fetch (smooth rendering).
  ///
  /// Returns the new registered points of the current native preview frame
  /// since [offset] (16 bytes per point: float32 x,y,z,intensity).
  /// [session]/[revision] change → client restarts from `begin == 0`.
  Future<PreviewChunk> readPreviewChunk({
    required int session,
    required int revision,
    required int offset,
    int maxPoints = 32768,
  });
}

/// Platform-channel implementation (Android: `MappingBridge.java`).
class MethodChannelMappingBridge implements MappingBridge {
  MethodChannelMappingBridge({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('pointtrail/mapping');

  final MethodChannel _channel;

  Future<Map<String, Object?>> _call(String method, [Object? arguments]) async {
    try {
      final raw = await _channel.invokeMethod<String>(method, arguments);
      if (raw == null || raw.isEmpty) {
        throw const MappingBridgeException('原生引擎没有返回结果');
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        throw const MappingBridgeException('原生引擎返回了无法识别的数据');
      }
      final map = decoded.cast<String, Object?>();
      if (map['ok'] != true) {
        final message = (map['error'] ?? '').toString().trim();
        throw MappingBridgeException(message.isEmpty ? '原生引擎执行失败' : message);
      }
      return map;
    } on MappingBridgeException {
      rethrow;
    } on PlatformException catch (error) {
      final message = error.message?.trim();
      throw MappingBridgeException(
        message != null && message.isNotEmpty ? message : '原生引擎通信失败',
      );
    } on MissingPluginException {
      throw const MappingBridgeException('当前平台未接入实时建图原生引擎');
    } on FormatException {
      throw const MappingBridgeException('原生引擎返回了无法解析的数据');
    }
  }

  @override
  Future<MappingBootstrap> bootstrap() async {
    final map = await _call('bootstrap');
    return MappingBootstrap.fromJson(map);
  }

  @override
  Future<String> selectEngine(String id) async {
    final map = await _call('selectEngine', <String, Object?>{'id': id});
    return (map['engineId'] ?? id).toString();
  }

  @override
  Future<void> startMapping({
    required String engine,
    required String archivePath,
    required String trajectoryPath,
    int pointPort = 56311,
    int imuPort = 56411,
  }) async {
    await _call('startMapping', <String, Object?>{
      'engine': engine,
      'archivePath': archivePath,
      'trajectoryPath': trajectoryPath,
      'pointPort': pointPort,
      'imuPort': imuPort,
    });
  }

  @override
  Future<MappingStopResult> stopMapping({String? pcdPath}) async {
    final map = await _call('stopMapping', <String, Object?>{
      if (pcdPath != null && pcdPath.trim().isNotEmpty) 'pcdPath': pcdPath,
    });
    return MappingStopResult.fromJson(map);
  }

  @override
  Future<MappingStatus> status() async {
    final map = await _call('status');
    return MappingStatus.fromJson(map);
  }

  @override
  Future<MappingSnapshot> snapshotPcd(String path) async {
    final map = await _call('snapshotPcd', <String, Object?>{'path': path});
    return MappingSnapshot.fromJson(map);
  }

  @override
  Future<void> startReplay({
    required String path,
    double speed = 0.5,
    bool direct = false,
  }) async {
    await _call('startReplay', <String, Object?>{
      'path': path,
      'speed': speed,
      'direct': direct,
    });
  }

  @override
  Future<void> cancelReplay() async {
    await _call('cancelReplay');
  }

  @override
  Future<void> setReplaySpeed(double speed) async {
    await _call('setReplaySpeed', <String, Object?>{'speed': speed});
  }

  @override
  Future<PreviewChunk> readPreviewChunk({
    required int session,
    required int revision,
    required int offset,
    int maxPoints = 32768,
  }) async {
    try {
      final raw = await _channel
          .invokeMethod<Object>('readPreviewChunk', <String, Object?>{
            'session': session,
            'revision': revision,
            'offset': offset,
            'maxPoints': maxPoints,
          });
      if (raw is Map) {
        return PreviewChunk.fromMap(raw.cast<Object?, Object?>());
      }
      if (raw is String) {
        // Error replies from the Java side use the normal {"ok":false} JSON.
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map && decoded['ok'] == false) {
            final message = (decoded['error'] ?? '').toString().trim();
            throw MappingBridgeException(
              message.isEmpty ? '原生引擎执行失败' : message,
            );
          }
        } on MappingBridgeException {
          rethrow;
        } catch (_) {}
      }
      throw const MappingBridgeException('原生引擎返回了无法识别的预览数据');
    } on MappingBridgeException {
      rethrow;
    } on PlatformException catch (error) {
      final message = error.message?.trim();
      throw MappingBridgeException(
        message != null && message.isNotEmpty ? message : '原生引擎通信失败',
      );
    } on MissingPluginException {
      throw const MappingBridgeException('当前平台未接入实时建图原生引擎');
    }
  }
}
