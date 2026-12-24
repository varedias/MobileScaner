import 'package:pointtrail_flutter/engine/engine_models.dart';
import 'package:pointtrail_flutter/engine/mapping_bridge.dart';

/// In-memory [MappingBridge] for task/UI tests. No platform channel, no I/O.
class FakeMappingBridge implements MappingBridge {
  FakeMappingBridge({
    MappingBootstrap? bootstrapData,
    MappingTelemetry? telemetry,
  }) : bootstrapData = bootstrapData ?? defaultMappingBootstrap(),
       telemetry = telemetry ?? MappingTelemetry.idle;

  MappingBootstrap bootstrapData;
  MappingTelemetry telemetry;

  final List<String> calls = <String>[];
  final List<String> snapshotPaths = <String>[];

  int startCount = 0;
  String? lastEngine;
  String? lastArchivePath;
  String? lastTrajectoryPath;
  int? lastPointPort;
  int? lastImuPort;
  bool active = false;

  bool failBootstrap = false;
  String bootstrapError = '原生引擎初始化失败';
  String? failStart;
  bool failStop = false;
  String failStopMessage = '停止算法失败';
  bool stopSaved = true;
  bool failSnapshot = false;
  int snapshotBytes = 4 * 1024 * 1024;
  MappingTelemetry? stopTelemetry;
  int? stopBytesOverride;

  int stopCount = 0;
  String? lastPcdPath;

  // --- replay (import test) hooks -------------------------------------------------------------
  int startReplayCount = 0;
  int cancelReplayCount = 0;
  String? lastReplayPath;
  double? lastReplaySpeed;
  ReplayStatus replayStatus = ReplayStatus.idle;
  bool failStartReplay = false;
  String failStartReplayMessage = '回放启动失败';

  @override
  Future<MappingBootstrap> bootstrap() async {
    calls.add('bootstrap');
    if (failBootstrap) throw MappingBridgeException(bootstrapError);
    return bootstrapData;
  }

  @override
  Future<String> selectEngine(String id) async {
    calls.add('selectEngine:$id');
    if (active) throw const MappingBridgeException('正在采集中，停止后才能切换引擎');
    bootstrapData = MappingBootstrap(
      engines: bootstrapData.engines,
      engineId: id,
      cacheDir: bootstrapData.cacheDir,
      filesDir: bootstrapData.filesDir,
      externalFilesDir: bootstrapData.externalFilesDir,
      version: bootstrapData.version,
      build: bootstrapData.build,
      defaultPointPort: bootstrapData.defaultPointPort,
      defaultImuPort: bootstrapData.defaultImuPort,
    );
    return id;
  }

  @override
  Future<void> startMapping({
    required String engine,
    required String archivePath,
    required String trajectoryPath,
    int pointPort = 56311,
    int imuPort = 56411,
  }) async {
    calls.add('startMapping');
    if (failStart != null) throw MappingBridgeException(failStart!);
    startCount++;
    lastEngine = engine;
    lastArchivePath = archivePath;
    lastTrajectoryPath = trajectoryPath;
    lastPointPort = pointPort;
    lastImuPort = imuPort;
    active = true;
  }

  @override
  Future<MappingStopResult> stopMapping({String? pcdPath}) async {
    calls.add('stopMapping');
    stopCount++;
    lastPcdPath = pcdPath;
    active = false;
    if (failStop) throw MappingBridgeException(failStopMessage);
    final saved = stopSaved && pcdPath != null && pcdPath.trim().isNotEmpty;
    final finalTelemetry = stopTelemetry ?? telemetry;
    return MappingStopResult(
      saved: saved,
      pcdPath: saved ? pcdPath : '',
      bytes: saved ? (stopBytesOverride ?? 4 * 1024 * 1024) : 0,
      telemetry: finalTelemetry,
    );
  }

  @override
  Future<MappingStatus> status() async {
    calls.add('status');
    return MappingStatus(
      active: active,
      engineId: bootstrapData.engineId,
      telemetry: telemetry,
      replay: replayStatus,
    );
  }

  @override
  Future<void> startReplay({required String path, double speed = 0.5}) async {
    calls.add('startReplay');
    startReplayCount++;
    lastReplayPath = path;
    lastReplaySpeed = speed;
    if (failStartReplay) throw MappingBridgeException(failStartReplayMessage);
    replayStatus = ReplayStatus(
      running: true,
      finished: false,
      sent: 0,
      total: 100,
      speed: speed,
    );
  }

  @override
  Future<void> cancelReplay() async {
    calls.add('cancelReplay');
    cancelReplayCount++;
    replayStatus = ReplayStatus(
      running: false,
      finished: replayStatus.finished,
      error: replayStatus.error,
      sent: replayStatus.sent,
      total: replayStatus.total,
      pointSent: replayStatus.pointSent,
      imuSent: replayStatus.imuSent,
      speed: replayStatus.speed,
    );
  }

  @override
  Future<MappingSnapshot> snapshotPcd(String path) async {
    calls.add('snapshotPcd');
    if (failSnapshot) throw const MappingBridgeException('暂无可显示的已注册点云');
    snapshotPaths.add(path);
    return MappingSnapshot(path: path, bytes: snapshotBytes);
  }
}

/// Bootstrap with four engines and overridable directories (tests pass temp dirs).
MappingBootstrap defaultMappingBootstrap({
  String? cacheDir,
  String? filesDir,
  String? externalFilesDir,
  String engineId = 'fastlio2',
}) {
  return MappingBootstrap(
    engines: const <EngineInfo>[
      EngineInfo(
        id: 'fastlio2',
        name: 'FAST-LIO2',
        description: '紧耦合激光惯性里程计',
        matchLabel: '有效匹配',
      ),
      EngineInfo(
        id: 'fasterlio',
        name: 'Faster-LIO',
        description: '稀疏增量式体素地图',
        matchLabel: '有效匹配',
      ),
      EngineInfo(
        id: 'smallpointlio',
        name: 'Point-LIO',
        description: '高带宽点级惯性里程计',
        matchLabel: '有效匹配',
      ),
      EngineInfo(
        id: 'twofast2lamaa',
        name: 'VT-LIO',
        description: '体素地图实时激光惯性里程计',
        matchLabel: '有效关联',
      ),
    ],
    engineId: engineId,
    cacheDir: cacheDir ?? '',
    filesDir: filesDir ?? '',
    externalFilesDir: externalFilesDir ?? '',
    version: '0.16.0',
    build: 25,
  );
}
