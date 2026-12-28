import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;
import 'package:pointtrail_flutter/acquisition/capture_acquisition.dart';
import 'package:pointtrail_flutter/core/task_naming.dart';
import 'package:pointtrail_flutter/engine/engine_models.dart';
import 'package:pointtrail_flutter/task/mapping_task_controller.dart';
import 'package:pointtrail_flutter/task/task_phase.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:pointtrail_flutter/viewer/viewer_settings.dart';

import '../support/fake_capture_acquisition.dart';
import '../support/fake_mapping_bridge.dart';
import '../support/fake_pcd_parser.dart';

final DateTime _fixedStart = DateTime(2026, 12, 24, 14, 8, 31);

String _norm(String value) => value.replaceAll('\\', '/');

/// Packs source-axis points (x, y, z, intensity) exactly like native Vertex[16].
Uint8List _previewBytes(List<List<double>> points) {
  final data = ByteData(points.length * 16);
  for (var i = 0; i < points.length; i++) {
    data.setFloat32(i * 16, points[i][0], Endian.little);
    data.setFloat32(i * 16 + 4, points[i][1], Endian.little);
    data.setFloat32(i * 16 + 8, points[i][2], Endian.little);
    data.setFloat32(
      i * 16 + 12,
      points[i].length > 3 ? points[i][3] : 0,
      Endian.little,
    );
  }
  return data.buffer.asUint8List();
}

Future<void> _waitFor(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 3),
  String? reason,
}) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed > timeout) {
      fail('Timed out waiting for condition: ${reason ?? 'unknown'}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  late Directory temp;
  late Directory cacheDir;
  late Directory externalDir;
  late FakeMappingBridge bridge;
  late FakeCaptureAcquisition acquisition;
  late FakePcdParser parser;
  late PointCloudViewerController viewer;
  late MappingTaskController task;

  void buildTask({
    DateTime Function()? now,
    Duration snapshotInterval = const Duration(milliseconds: 20),
    Duration previewInterval = const Duration(milliseconds: 80),
    double replaySpeed = 0.75,
  }) {
    task = MappingTaskController(
      bridge: bridge,
      acquisition: acquisition,
      viewer: viewer,
      now: now ?? () => _fixedStart,
      snapshotInterval: snapshotInterval,
      previewInterval: previewInterval,
      pollInterval: const Duration(milliseconds: 10),
      tickInterval: const Duration(milliseconds: 20),
      settleDelay: const Duration(milliseconds: 1),
      speedWindow: const Duration(milliseconds: 100),
      replaySpeed: replaySpeed,
    );
    addTearDown(task.dispose);
  }

  setUp(() {
    temp = Directory.systemTemp.createTempSync('pointtrail_task_test_');
    cacheDir = Directory('${temp.path}/cache')..createSync(recursive: true);
    externalDir = Directory('${temp.path}/external')..createSync();
    bridge = FakeMappingBridge(
      bootstrapData: defaultMappingBootstrap(
        cacheDir: cacheDir.path,
        externalFilesDir: externalDir.path,
      ),
    );
    acquisition = FakeCaptureAcquisition();
    parser = FakePcdParser();
    viewer = PointCloudViewerController(parser: parser);
    addTearDown(viewer.dispose);
    addTearDown(() async {
      if (!temp.existsSync()) return;
      try {
        temp.deleteSync(recursive: true);
      } catch (_) {}
    });
  });

  test(
    'bootstrap reads engines/dirs and prepares the ZZ output directory',
    () async {
      buildTask();
      expect(task.bootstrapped, isFalse);
      await task.bootstrap();
      expect(task.bootstrapped, isTrue);
      expect(task.bootstrapError, isNull);
      expect(task.engines, hasLength(4));
      expect(task.engineId, 'fastlio2');
      expect(task.engineName, 'FAST-LIO2');
      expect(task.matchLabel, '有效匹配');
      expect(_norm(task.outputDirectory!), endsWith('/external/ZZ'));
      expect(Directory(task.outputDirectory!).existsSync(), isTrue);
      expect(task.version, '0.26.0');
      expect(task.phase, TaskPhase.idle);
      expect(task.viewer.hasData, isFalse);
    },
  );

  test('bootstrap failure is stored and can be retried', () async {
    bridge.failBootstrap = true;
    buildTask();
    await task.bootstrap();
    expect(task.bootstrapped, isFalse);
    expect(task.bootstrapError, '原生引擎初始化失败');
    expect(task.phase, TaskPhase.idle);

    bridge.failBootstrap = false;
    await task.bootstrap();
    expect(task.bootstrapped, isTrue);
    expect(task.bootstrapError, isNull);
  });

  test(
    'live mapping start wires engine + acquisition, polls, snapshots into the shared viewer',
    () async {
      buildTask();
      await task.bootstrap();

      await task.startTask();
      expect(task.phase, TaskPhase.capturing);
      expect(task.isActive, isTrue);
      expect(task.outputPath, isNull, reason: 'not written before stop');
      expect(task.baseName, 'L_20261224_140831_H');
      expect(bridge.startCount, 1);
      expect(bridge.lastEngine, 'fastlio2');
      expect(
        _norm(bridge.lastArchivePath!),
        endsWith('/cache/L_20261224_140831_H.ptmap'),
      );
      expect(
        _norm(bridge.lastTrajectoryPath!),
        endsWith('/cache/L_20261224_140831_H_trajectory.csv'),
      );
      expect(bridge.lastPointPort, 56311);
      expect(bridge.lastImuPort, 56411);
      expect(acquisition.configs, hasLength(1));
      final config = acquisition.configs.single;
      expect(config.mode, CaptureOutputMode.liveMapping);
      expect(
        config.archivePath,
        isNull,
        reason: 'live mapping must not write .zz',
      );
      expect(config.forwardPointPort, 56311);
      expect(config.forwardImuPort, 56411);
      expect(config.pointPort, kRadarPointPort);
      expect(config.imuPort, kRadarImuPort);
      expect(task.debugMessages, contains('开始实时建图'));

      // Throttled acquisition stats update speed/stats.
      acquisition.emitStats(
        const CaptureStats(
          pointPackets: 30,
          pointBytes: 3000,
          imuPackets: 5,
          imuBytes: 500,
        ),
      );
      await _waitFor(
        () => task.stats.totalPackets == 35,
        reason: 'capture stats',
      );

      // Telemetry poll.
      bridge.telemetry = const MappingTelemetry(
        running: true,
        tracked: true,
        totalPoints: 2048,
        mapPoints: 1800,
        matches: 77,
        milliseconds: 12.5,
        processed: 9,
      );
      await _waitFor(
        () => task.telemetry.totalPoints == 2048,
        reason: 'telemetry poll',
      );
      expect(task.waitingForRadar, isFalse);

      // Snapshot feeder: bridge.snapshotPcd(cache/live_view_snapshot.pcd) -> shared viewer.
      await _waitFor(() => viewer.hasData, reason: 'live snapshot into viewer');
      expect(bridge.snapshotPaths, isNotEmpty);
      expect(
        _norm(bridge.snapshotPaths.last),
        endsWith('/cache/live_view_snapshot.pcd'),
      );
      expect(parser.paths, contains(bridge.snapshotPaths.last));
      expect(task.lastSnapshotAt, isNotNull);
      expect(task.lastSnapshotPoints, viewer.displayPointCount);
      expect(task.lastSnapshotPoints, greaterThan(0));
      expect(viewer.settings.density, ViewerDensity.ultra);
      expect(viewer.settings.showTrajectory, isTrue);

      // Stop: acquisition stops first, then native stop saves the final PCD and
      // the same viewer is refreshed from the final file.
      bridge.stopTelemetry = const MappingTelemetry(
        running: false,
        tracked: true,
        totalPoints: 4096,
        mapPoints: 4000,
        matches: 88,
        milliseconds: 10.0,
        processed: 12,
      );
      final revisionsBefore = task.filesRevision;
      await task.stopTask();
      expect(task.phase, TaskPhase.completed);
      expect(task.error, isNull);
      expect(acquisition.started, isFalse);
      expect(acquisition.calls, contains('stop'));
      expect(bridge.stopCount, 1);
      final pcd = _norm(task.pcdPath!);
      expect(pcd, endsWith('/external/ZZ/L_20261224_140831_H.pcd'));
      expect(_norm(bridge.lastPcdPath!), pcd);
      expect(_norm(task.outputPath!), pcd);
      expect(task.outputPath, task.pcdPath);
      expect(task.telemetry.totalPoints, 4096);
      expect(task.filesRevision, revisionsBefore + 1);
      expect(_norm(parser.paths.last), pcd);
      expect(viewer.hasData, isTrue);
      expect(task.elapsed, Duration.zero, reason: 'fixed clock start == end');
      expect(task.debugMessages.last, '建图完成：L_20261224_140831_H.pcd');
      expect(task.resultNote, contains('4096'));
    },
  );

  test(
    'archive mode writes a .zz through Capture acquisition and never starts SLAM',
    () async {
      buildTask();
      await task.bootstrap();

      expect(task.mode, CaptureOutputMode.liveMapping);
      expect(task.setMode(CaptureOutputMode.saveArchive), isTrue);
      await task.startTask();
      expect(task.phase, TaskPhase.capturing);
      expect(bridge.startCount, 0, reason: 'no SLAM in archive mode');
      expect(bridge.stopCount, 0);
      expect(acquisition.configs.single.mode, CaptureOutputMode.saveArchive);
      final zzPath = _norm(acquisition.configs.single.archivePath!);
      expect(zzPath, endsWith('/external/ZZ/L_20261224_140831_H.zz'));
      expect(task.pcdPath, isNull);
      expect(task.debugMessages, contains('开始保存录包'));

      await task.stopTask();
      expect(task.phase, TaskPhase.completed);
      expect(task.error, isNull);
      expect(bridge.startCount, 0);
      expect(bridge.stopCount, 0, reason: 'nothing to stop on the SLAM side');
      final out = _norm(task.outputPath!);
      expect(out, endsWith('/external/ZZ/L_20261224_140831_H.zz'));
      expect(File(out).existsSync(), isTrue);
      expect(task.stats.pointPackets, 120);
      expect(task.debugMessages.last, '录包已保存：L_20261224_140831_H.zz');
      expect(viewer.hasData, isFalse);
    },
  );

  test(
    'live stop without any registered cloud fails with a readable message',
    () async {
      buildTask();
      await task.bootstrap();
      bridge.stopSaved = false;
      await task.startTask();
      await task.stopTask();
      expect(task.phase, TaskPhase.failed);
      expect(task.error, contains('未生成 PCD'));
      expect(task.outputPath, isNull);
      expect(task.resultNote, isNull);
      expect(bridge.stopCount, 1);
    },
  );

  test('bridge start failure cleans up and reports failed', () async {
    buildTask();
    await task.bootstrap();
    bridge.failStart = '算法启动失败：SDK 初始化失败';

    await task.startTask();
    expect(task.phase, TaskPhase.failed);
    expect(task.error, '启动失败：算法启动失败：SDK 初始化失败');
    expect(task.isActive, isFalse);
    expect(acquisition.started, isFalse);
    expect(task.debugMessages.last, contains('启动失败'));
    // A new task may be started after failure.
    bridge.failStart = null;
    await task.startTask();
    expect(task.phase, TaskPhase.capturing);
    await task.stopTask();
  });

  test(
    'fatal capture error stops the task, saves the partial cloud and reports failure',
    () async {
      buildTask();
      await task.bootstrap();

      await task.startTask();
      bridge.telemetry = const MappingTelemetry(
        totalPoints: 512,
        running: true,
      );
      acquisition.emitError('socket_read:56301 broken');
      await _waitFor(
        () => task.phase == TaskPhase.failed,
        reason: 'failure finish',
      );
      expect(task.error, contains('采集中断'));
      expect(task.error, contains('socket_read'));
      expect(acquisition.started, isFalse);
      expect(bridge.stopCount, 1);
      expect(task.outputPath, isNotNull);
      expect(_norm(task.outputPath!), endsWith('L_20261224_140831_H.pcd'));
      expect(task.resultNote, contains('失败前已保存'));
      expect(task.debugMessages.last, contains('任务失败'));
    },
  );

  test(
    'archive failure removes the partial .zz and reports one clean prefix',
    () async {
      buildTask();
      await task.bootstrap();
      expect(task.setMode(CaptureOutputMode.saveArchive), isTrue);
      await task.startTask();
      final zzPath = _norm(task.archivePath!);
      expect(zzPath, endsWith('L_20261224_140831_H.zz'));

      acquisition.emitError('file_write failed');
      await _waitFor(
        () => task.phase == TaskPhase.failed,
        reason: 'archive failure',
      );
      expect(task.error, '采集中断：file_write failed');
      expect(task.outputPath, isNull);
      expect(task.resultNote, isNull);
      expect(
        File(zzPath).existsSync(),
        isFalse,
        reason: 'partial/corrupt archive must not remain in the file library',
      );
      expect(task.debugMessages.last, '任务失败：采集中断：file_write failed');
    },
  );

  test('engine and mode cannot change while a task is active', () async {
    buildTask();
    await task.bootstrap();
    await task.startTask();
    expect(await task.selectEngine('fasterlio'), isFalse);
    expect(task.engineId, 'fastlio2');
    expect(task.setMode(CaptureOutputMode.saveArchive), isFalse);
    expect(task.mode, CaptureOutputMode.liveMapping);
    await task.stopTask();

    expect(await task.selectEngine('fasterlio'), isTrue);
    expect(task.engineId, 'fasterlio');
    expect(task.engineName, 'Faster-LIO');
    expect(task.setMode(CaptureOutputMode.saveArchive), isTrue);
    expect(task.mode, CaptureOutputMode.saveArchive);
  });

  test('waitingForRadar reflects no packets + no engine input yet', () async {
    buildTask();
    await task.bootstrap();
    await task.startTask();
    expect(task.waitingForRadar, isTrue);
    bridge.telemetry = const MappingTelemetry(
      pointAccepted: 10,
      totalPoints: 100,
    );
    await _waitFor(() => task.telemetry.pointAccepted == 10);
    expect(task.waitingForRadar, isFalse);
    await task.stopTask();
  });

  test('clearResult returns to idle without clearing the viewer', () async {
    buildTask();
    await task.bootstrap();
    await task.startTask();
    await _waitFor(() => viewer.hasData);
    await task.stopTask();
    expect(task.phase, TaskPhase.completed);
    task.clearResult();
    expect(task.phase, TaskPhase.idle);
    expect(task.outputPath, isNull);
    expect(task.baseName, isNull);
    expect(
      viewer.hasData,
      isTrue,
      reason: 'final cloud stays visible until next start',
    );
  });

  test('task naming matches L_<capture start timestamp>_H', () {
    expect(taskBaseName(_fixedStart), 'L_20261224_140831_H');
    expect(pcdFileName(_fixedStart), 'L_20261224_140831_H.pcd');
    expect(archiveFileName(_fixedStart), 'L_20261224_140831_H.zz');
    expect(archiveCacheFileName(_fixedStart), 'L_20261224_140831_H.ptmap');
    expect(
      trajectoryCacheFileName(_fixedStart),
      'L_20261224_140831_H_trajectory.csv',
    );
    // Local time is used; a UTC instant formats into the local calendar fields.
    final utc = DateTime.utc(2026, 1, 2, 3, 4, 5);
    final local = utc.toLocal();
    expect(taskBaseName(utc), contains('${local.year}'));
    expect(taskBaseName(utc), matches(RegExp(r'^L_\d{8}_\d{6}_H$')));
  });

  test(
    'dispose is safe during capture (cancels timers and stops resources)',
    () async {
      buildTask();
      await task.bootstrap();
      await task.startTask();
      task.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(acquisition.disposed, isTrue);
      expect(viewer.hasData, isFalse);
    },
  );

  group('import-test replay', () {
    late String pcapPath;

    setUp(() {
      pcapPath = '${temp.path}/imported_test.zz';
      File(pcapPath).writeAsBytesSync(<int>[1, 2, 3, 4, 5, 6, 7, 8]);
    });

    test(
      'startReplay feeds the recording through the live pipeline and auto-saves PCD at the end',
      () async {
        buildTask();
        await task.bootstrap();

        final ok = await task.startReplay(pcapPath);
        expect(ok, isTrue);
        expect(task.isReplay, isTrue);
        expect(task.replayFileName, 'imported_test.zz');
        expect(task.replayPath, pcapPath);
        expect(
          task.mode,
          CaptureOutputMode.liveMapping,
          reason: 'replay always runs the live-mapping pipeline',
        );
        expect(acquisition.configs.last.mode, CaptureOutputMode.liveMapping);
        expect(bridge.startReplayCount, 1);
        expect(
          bridge.lastReplayDirect,
          isFalse,
          reason: 'normal replay keeps the established UDP loopback path',
        );
        expect(bridge.lastReplayPath, pcapPath);
        expect(
          bridge.lastReplaySpeed,
          0.75,
          reason:
              'v0.20 default replay speed is 0.75× (tracks reliably on the emulator); adjustable 0.5–2×',
        );
        expect(task.phase, TaskPhase.capturing);
        expect(task.statusLabel, '回放建图中');
        expect(
          task.waitingForRadar,
          isFalse,
          reason: 'replay uses its own progress indicator, not the radar hint',
        );

        // End of recording → controller stops by itself, cancels the feeder and
        // saves the final PCD through the normal stopMapping path.
        bridge.replayStatus = const ReplayStatus(
          running: false,
          finished: true,
          sent: 100,
          total: 100,
          pointSent: 90,
          imuSent: 10,
        );
        await _waitFor(
          () => task.phase == TaskPhase.completed,
          reason: 'replay auto-finish',
        );
        expect(task.error, isNull);
        expect(task.outputPath, endsWith('L_20261224_140831_H.pcd'));
        expect(bridge.stopCount, 1);
        expect(bridge.cancelReplayCount, greaterThanOrEqualTo(1));
        expect(task.isReplay, isTrue);
        expect(task.statusLabel, '建图完成');
        expect(task.debugMessages, contains('开始回放测试'));

        task.clearResult();
        expect(task.phase, TaskPhase.idle);
        expect(task.isReplay, isFalse);
        expect(task.replayFileName, isNull);
        expect(
          task.lastReplayPath,
          pcapPath,
          reason: 'last replay path survives for a retry',
        );
      },
    );

    test(
      'replay error fails the task and retryReplay starts the same recording again',
      () async {
        buildTask();
        await task.bootstrap();
        await task.startReplay(pcapPath);

        bridge.replayStatus = const ReplayStatus(
          error: 'PCAP 中没有 Mid-360 点云/IMU UDP 数据',
        );
        await _waitFor(
          () => task.phase == TaskPhase.failed,
          reason: 'replay error fails task',
        );
        expect(task.error, '回放失败：PCAP 中没有 Mid-360 点云/IMU UDP 数据');
        expect(bridge.stopCount, 1);
        expect(bridge.cancelReplayCount, greaterThanOrEqualTo(1));

        await task.retryReplay();
        await _waitFor(
          () => task.phase == TaskPhase.capturing,
          reason: 'retryReplay starts again',
        );
        expect(bridge.startReplayCount, 2);
        expect(bridge.lastReplayPath, pcapPath);
        expect(task.isReplay, isTrue);
        await task.stopTask();
        expect(task.phase, TaskPhase.completed);
      },
    );

    test(
      'startReplay rejects missing and non-recording files without starting a task',
      () async {
        buildTask();
        await task.bootstrap();
        expect(await task.startReplay('${temp.path}/missing.zz'), isFalse);
        expect(task.phase, TaskPhase.idle);
        expect(await task.startReplay('${temp.path}/map.pcd'), isFalse);
        expect(task.phase, TaskPhase.idle);
        expect(bridge.startCount, 0);
        expect(bridge.startReplayCount, 0);
      },
    );

    test(
      'importAndStartReplay copies .zz/.pcap into the library, skips other picks and starts replay',
      () async {
        buildTask();
        await task.bootstrap();
        final srcPcap = '${temp.path}/existing_capture.pcap';
        File(srcPcap).writeAsBytesSync(<int>[9, 8, 7, 6, 5, 4, 3, 2, 1]);
        final txt = '${temp.path}/notes.txt';
        File(txt).writeAsStringSync('not a recording');

        final result = await task.importAndStartReplay(<String>[pcapPath, txt]);
        expect(result.importedCount, 1);
        expect(result.skippedCount, 1);
        expect(result.failedPaths, isEmpty);
        expect(result.importedNames, <String>['imported_test.zz']);
        final copied = File('${task.outputDirectory}/imported_test.zz');
        expect(copied.existsSync(), isTrue);
        expect(copied.readAsBytesSync(), <int>[1, 2, 3, 4, 5, 6, 7, 8]);
        expect(bridge.startReplayCount, 1);
        expect(bridge.lastReplayPath, copied.path);
        expect(task.isReplay, isTrue);
        expect(task.replayFileName, 'imported_test.zz');
        expect(task.phase, TaskPhase.capturing);

        await task.stopTask();
        expect(task.phase, TaskPhase.completed);
        expect(bridge.cancelReplayCount, greaterThanOrEqualTo(1));
      },
    );

    test(
      'importAndStartReplay with only unsupported picks imports and starts nothing',
      () async {
        buildTask();
        await task.bootstrap();
        final txt = '${temp.path}/notes.txt';
        File(txt).writeAsStringSync('x');
        final result = await task.importAndStartReplay(<String>[txt]);
        expect(result.importedCount, 0);
        expect(result.skippedCount, 1);
        expect(bridge.startReplayCount, 0);
        expect(task.phase, TaskPhase.idle);
      },
    );
  });

  group('smooth preview / trajectory / replay speed', () {
    late String pcapPath;

    setUp(() {
      pcapPath = '${temp.path}/speed_test.zz';
      File(pcapPath).writeAsBytesSync(<int>[1, 2, 3, 4, 5, 6, 7, 8]);
    });

    test(
      'replay speed can be chosen before start and adjusted on the fly',
      () async {
        buildTask();
        await task.bootstrap();
        expect(task.replaySpeed, 0.75);
        expect(MappingTaskController.replaySpeedOptions, <double>[
          0.5,
          0.75,
          1.0,
          1.5,
          2.0,
        ]);

        await task.setReplaySpeed(1.5);
        expect(task.replaySpeed, 1.5);
        expect(
          bridge.setReplaySpeedCount,
          0,
          reason: 'no active replay yet: just remember the choice',
        );

        await task.startReplay(pcapPath);
        expect(bridge.lastReplaySpeed, 1.5);
        await task.setReplaySpeed(2.0);
        expect(task.replaySpeed, 2.0);
        expect(bridge.setReplaySpeedCount, 1);
        expect(bridge.lastReplaySpeedSet, 2.0);
        await task.setReplaySpeed(2.0);
        expect(bridge.setReplaySpeedCount, 1, reason: 'same speed is a no-op');
        await task.stopTask();
        expect(task.phase, TaskPhase.completed);

        await task.startReplay(pcapPath);
        expect(
          bridge.lastReplaySpeed,
          2.0,
          reason: 'chosen speed is remembered for the next replay',
        );
        await task.stopTask();
      },
    );

    test(
      'preview chunks append to the shared viewer smoothly and skip heavy PCD snapshots',
      () async {
        buildTask(
          snapshotInterval: const Duration(milliseconds: 60),
          previewInterval: const Duration(milliseconds: 5),
        );
        await task.bootstrap();
        bridge.previewChunks.addAll(<PreviewChunk>[
          PreviewChunk(
            session: 7,
            sequence: 1,
            count: 3,
            revision: 0,
            begin: 0,
            total: 3,
            bytes: _previewBytes(<List<double>>[
              <double>[0, 0, 0],
              <double>[1, 2, 3],
              <double>[2, 4, 6],
            ]),
          ),
          PreviewChunk(
            session: 7,
            sequence: 2,
            count: 2,
            revision: 0,
            begin: 3,
            total: 5,
            bytes: _previewBytes(<List<double>>[
              <double>[3, 6, 9],
              <double>[4, 8, 12],
            ]),
          ),
        ]);
        await task.startReplay(pcapPath);
        await _waitFor(
          () => viewer.isLivePreview && viewer.displayPointCount == 5,
          reason: 'preview points appended',
        );
        expect(task.previewPointCount, 5);
        expect(task.previewStreaming, isTrue);
        expect(viewer.sourcePointCount, 5);
        expect(viewer.hasData, isTrue);
        expect(viewer.legend, isNotNull);
        // Keep waiting past several snapshot ticks: the heavy full-PCD snapshot
        // write/parse must be skipped while preview is delivering.
        await Future<void>.delayed(const Duration(milliseconds: 140));
        expect(
          bridge.snapshotPaths,
          isEmpty,
          reason: 'smooth preview replaces periodic full-PCD snapshots',
        );

        // Camera state is preserved across appends (no reset per chunk).
        viewer.camera.update(
          userScale: 5.5,
          rotationX: 30,
          rotationY: 200,
          translation: const Offset(12, -8),
        );
        bridge.previewChunks.add(
          PreviewChunk(
            session: 7,
            sequence: 3,
            count: 1,
            revision: 0,
            begin: 5,
            total: 6,
            bytes: _previewBytes(<List<double>>[
              <double>[5, 10, 15],
            ]),
          ),
        );
        await _waitFor(
          () => viewer.displayPointCount == 6,
          reason: 'third preview chunk appended',
        );
        expect(viewer.userScale, 5.5);
        expect(viewer.rotationX, 30);
        expect(viewer.sourcePointCount, 6);

        // A new revision means the native cloud was replaced → preview restarts
        // cleanly from begin=0 with a fresh default camera.
        bridge.previewChunks.add(
          PreviewChunk(
            session: 7,
            sequence: 4,
            count: 2,
            revision: 1,
            begin: 0,
            total: 2,
            bytes: _previewBytes(<List<double>>[
              <double>[9, 9, 9],
              <double>[10, 10, 10],
            ]),
          ),
        );
        await _waitFor(
          () => viewer.sourcePointCount == 2,
          reason: 'new revision restarts the preview',
        );
        expect(viewer.displayPointCount, 2);
        expect(
          viewer.userScale,
          kViewerDefaultUserScale,
          reason: 'session/revision reset re-centres the camera at 3.0×',
        );

        await task.stopTask();
        expect(task.phase, TaskPhase.completed);
        expect(task.outputPath, endsWith('L_20261224_140831_H.pcd'));
      },
    );

    test(
      'trajectory CSV feeds the path overlay and is saved next to the PCD',
      () async {
        buildTask(
          snapshotInterval: const Duration(seconds: 30),
          previewInterval: const Duration(milliseconds: 5),
        );
        await task.bootstrap();
        await task.startReplay(pcapPath);
        await _waitFor(() => task.phase == TaskPhase.capturing);
        final csv = File('${cacheDir.path}/L_20261224_140831_H_trajectory.csv');
        csv.writeAsStringSync(
          'scan_s,tracked,x_m,y_m,z_m,qx,qy,qz,qw,imu_gaps,matches,processing_ms\n'
          '1.0,1,0,0,0,0,0,0,1,0,1,1\n'
          '1.1,0,9,9,9,0,0,0,1,0,1,1\n'
          '1.2,1,1,2,3,0,0,0,1,0,1,1\n',
        );
        await _waitFor(
          () => viewer.trajectoryPointCount == 2,
          reason: 'trajectory overlay gets tracked poses only',
        );
        expect(viewer.hasTrajectory, isTrue);
        expect(task.trajectoryPointCount, 2);
        expect(
          viewer.trajectoryViewer[1],
          vm.Vector3(1, 3, -2),
          reason: 'trajectory source (x,y,z) → viewer (x,z,-y)',
        );

        await csv.writeAsString(
          '1.3,1,2,4,6,0,0,0,1,0,1,1\n',
          mode: FileMode.append,
        );
        await _waitFor(
          () => viewer.trajectoryPointCount == 3,
          reason: 'later tracked rows extend the path',
        );

        await task.stopTask();
        expect(task.phase, TaskPhase.completed);
        expect(
          viewer.hasTrajectory,
          isTrue,
          reason: 'final PCD load keeps the trajectory overlay',
        );
        expect(viewer.trajectoryPointCount, 3);
        final sidecar = File(
          '${externalDir.path}/ZZ/L_20261224_140831_H_trajectory.csv',
        );
        expect(
          sidecar.existsSync(),
          isTrue,
          reason: 'post viewer needs the trajectory next to the PCD',
        );
        expect(sidecar.readAsStringSync(), contains('1.2,1,1,2,3'));
      },
    );

    test(
      '快速出 PCD: native-direct + scan-queue paced (8× ceiling) with no preview/snapshot/viewer work, drains tail, auto-saves PCD, keeps user speed for normal replay',
      () async {
        buildTask();
        await task.bootstrap();
        final ok = await task.startFastPcd(pcapPath);
        expect(ok, isTrue);
        expect(task.isFastPcdMode, isTrue);
        expect(task.isReplay, isTrue);
        expect(task.mode, CaptureOutputMode.liveMapping);
        expect(task.statusLabel, '快速出图中');
        expect(bridge.startReplayCount, 1);
        expect(bridge.lastReplayPath, pcapPath);
        expect(
          bridge.lastReplaySpeed,
          MappingTaskController.fastReplaySpeed,
          reason:
              'fast mode requests the 8× bridge ceiling; direct mode is paced by native SLAM throughput, not wall clock',
        );
        expect(MappingTaskController.fastReplaySpeed, 8.0);
        expect(
          bridge.lastReplayDirect,
          isTrue,
          reason:
              'fast output must use native-direct replay, not the lossy UDP chain',
        );
        expect(
          task.replaySpeed,
          0.75,
          reason: 'user speed selection is untouched',
        );
        expect(task.replayStatus.speed, 8.0);
        expect(task.phase, TaskPhase.capturing);

        // Long enough for the normal preview (80 ms) / snapshot (20 ms) timers
        // to have fired many times: fast mode must not start either of them.
        await Future<void>.delayed(const Duration(milliseconds: 180));
        expect(bridge.previewChunkCalls, 0);
        expect(bridge.snapshotPaths, isEmpty);
        expect(bridge.calls, isNot(contains('snapshotPcd')));
        expect(
          viewer.hasData,
          isFalse,
          reason: 'no live preview / viewer load',
        );
        expect(task.previewPointCount, 0);
        expect(task.isFastPcdMode, isTrue);

        // v0.29-fix: `finished` only means the PCAP sender finished; the
        // reorder/ingest tail must drain before SLAM is stopped, otherwise the
        // saved PCD gets mis-timed outlier points. Keep telemetry growing and
        // verify the task stays capturing until native totals settle.
        bridge.telemetry = const MappingTelemetry(
          totalPoints: 100,
          processed: 9,
        );
        bridge.replayStatus = const ReplayStatus(
          running: false,
          finished: true,
          sent: 100,
          total: 100,
          pointSent: 90,
          imuSent: 10,
          speed: 8.0,
        );
        await Future<void>.delayed(const Duration(milliseconds: 160));
        expect(
          task.phase,
          TaskPhase.capturing,
          reason: 'must drain pipeline tail before stopMapping',
        );
        expect(bridge.stopCount, 0);
        bridge.telemetry = const MappingTelemetry(
          totalPoints: 120,
          processed: 10,
        );
        await Future<void>.delayed(const Duration(milliseconds: 150));
        expect(
          task.phase,
          TaskPhase.capturing,
          reason: 'late tail arrivals reset the drain-stable window',
        );
        await _waitFor(
          () => task.phase == TaskPhase.completed,
          reason: 'fast replay auto-finish after drain',
        );
        expect(task.error, isNull);
        expect(task.outputPath, endsWith('L_20261224_140831_H.pcd'));
        expect(task.pcdPath, task.outputPath);
        expect(task.statusLabel, 'PCD 已生成');
        expect(task.isFastPcdMode, isTrue);
        expect(bridge.stopCount, 1);
        expect(bridge.cancelReplayCount, greaterThanOrEqualTo(1));
        expect(
          viewer.hasData,
          isFalse,
          reason: 'viewer load skipped in fast mode',
        );
        expect(bridge.snapshotPaths, isEmpty);
        expect(task.debugMessages, contains('开始快速出 PCD'));
        expect(task.debugMessages.any((m) => m.startsWith('PCD 已生成：')), isTrue);

        // clearResult → idle, fast flag cleared, user speed restored.
        task.clearResult();
        expect(task.phase, TaskPhase.idle);
        expect(task.isFastPcdMode, isFalse);
        expect(task.replayStatus.speed, 0.75);
        expect(task.replaySpeed, 0.75);

        // A subsequent normal 回放测试 still uses the chosen 0.75× and its
        // regular live pipeline (preview/snapshot timers active again).
        await task.startReplay(pcapPath);
        expect(task.isFastPcdMode, isFalse);
        expect(task.isReplay, isTrue);
        expect(bridge.lastReplaySpeed, 0.75);
        expect(task.statusLabel, '回放建图中');
        await _waitFor(
          () => bridge.snapshotPaths.isNotEmpty || bridge.previewChunkCalls > 0,
          reason: 'normal replay still feeds the live viewer',
        );
        await task.stopTask();
        expect(task.phase, TaskPhase.completed);
      },
    );

    test(
      '快速出 PCD failure: retryReplay keeps fast direct mode (8× ceiling); failure message + fast flag survive until clear',
      () async {
        buildTask();
        await task.bootstrap();
        await task.startFastPcd(pcapPath);
        bridge.replayStatus = const ReplayStatus(
          error: 'PCAP 中没有 Mid-360 点云/IMU UDP 数据',
        );
        await _waitFor(
          () => task.phase == TaskPhase.failed,
          reason: 'fast replay error fails task',
        );
        expect(task.isFastPcdMode, isTrue);
        expect(task.error, contains('PCAP 中没有'));
        expect(task.statusLabel, isNot('PCD 已生成'));

        await task.retryReplay();
        await _waitFor(
          () => task.phase == TaskPhase.capturing,
          reason: 'retryReplay starts fast run again',
        );
        expect(bridge.startReplayCount, 2);
        expect(bridge.lastReplaySpeed, 8.0);
        expect(bridge.lastReplayDirect, isTrue);
        expect(task.isFastPcdMode, isTrue);
        expect(task.statusLabel, '快速出图中');

        await task.stopTask();
        expect(task.phase, TaskPhase.completed);
        expect(task.isFastPcdMode, isTrue);
        task.clearResult();
        expect(task.isFastPcdMode, isFalse);
      },
    );
  });

  group('live pose-follow view (v0.23)', () {
    late String pcapPath;

    setUp(() {
      pcapPath = '${temp.path}/follow_test.zz';
      File(pcapPath).writeAsBytesSync(<int>[1, 2, 3, 4, 5, 6, 7, 8]);
    });

    test(
      'follow defaults ON, tracks the latest tracked pose at local ~5 m, toggles global, survives final load and resets ON for a new task',
      () async {
        buildTask(
          snapshotInterval: const Duration(seconds: 30),
          previewInterval: const Duration(milliseconds: 5),
        );
        await task.bootstrap();
        expect(task.followPose, isTrue, reason: 'default live follow view ON');
        expect(
          viewer.followActive,
          isFalse,
          reason: 'no tracked pose before the task / warm-up',
        );

        // Preview cloud with far points (0, 60 m) so global vs local bounds differ.
        bridge.previewChunks.add(
          PreviewChunk(
            session: 7,
            sequence: 1,
            count: 3,
            revision: 0,
            begin: 0,
            total: 3,
            bytes: _previewBytes(<List<double>>[
              <double>[0, 0, 0],
              <double>[60, 0, 0],
              <double>[0, 60, 0],
            ]),
          ),
        );
        await task.startReplay(pcapPath);
        await _waitFor(
          () =>
              task.phase == TaskPhase.capturing &&
              viewer.displayPointCount == 3,
          reason: 'preview cloud shown, still global before the first pose',
        );
        expect(
          viewer.followEnabled,
          isTrue,
          reason: 'startTask enables the live follow preference',
        );
        expect(viewer.followActive, isFalse);
        expect(viewer.pivotSource, vm.Vector3.zero());

        final csv = File('${cacheDir.path}/L_20261224_140831_H_trajectory.csv');
        csv.writeAsStringSync(
          'scan_s,tracked,x_m,y_m,z_m,qx,qy,qz,qw,imu_gaps,matches,processing_ms\n'
          '1.0,1,1,2,3,0,0,0,1,0,1,1\n'
          '1.1,1,4,5,6,0,0,0,1,0,1,1\n',
        );
        await _waitFor(
          () => viewer.followActive,
          reason: 'first tracked pose turns on the local follow view',
        );
        expect(task.followPose, isTrue);
        // Old 12-column CSV (no gravity) → legacy position-follow fallback,
        // never a fabricated device pose camera.
        expect(viewer.poseCameraActive, isFalse);
        expect(viewer.hasDevicePose, isFalse);
        expect(viewer.pivotSource, vm.Vector3(4, 5, 6));
        expect(viewer.sceneBounds.max.x, closeTo(15.0, 1e-9));
        expect(
          viewer.sceneBounds.max.x / viewer.userScale,
          closeTo(kViewerFollowRangeMeters, 1e-9),
          reason: 'visible short-side radius ≈5 m at the default 3.0× zoom',
        );
        expect(viewer.userScale, kViewerDefaultUserScale);

        // Next tracked pose moves the pivot/view with the path; far 60 m cloud
        // points do NOT enlarge the local window.
        await csv.writeAsString(
          '1.2,1,7,8,9,0,0,0,1,0,1,1\n',
          mode: FileMode.append,
        );
        await _waitFor(
          () => viewer.pivotSource.x == 7,
          reason: 'pivot follows the newer pose',
        );
        expect(viewer.pivotSource, vm.Vector3(7, 8, 9));
        expect(viewer.followActive, isTrue);
        expect(viewer.sceneBounds.max.x, closeTo(15.0, 1e-9));

        // OFF → global overview: pivot origin, whole-cloud bounds (60 m).
        task.setFollowPose(false);
        expect(task.followPose, isFalse);
        expect(viewer.followActive, isFalse);
        expect(viewer.pivotSource, vm.Vector3.zero());
        expect(viewer.sceneBounds.max.x, greaterThan(50.0));
        expect(viewer.userScale, kViewerDefaultUserScale);

        // ON → immediately re-centres on the latest known pose at local 5 m.
        task.setFollowPose(true);
        expect(task.followPose, isTrue);
        expect(viewer.followActive, isTrue);
        expect(viewer.pivotSource, vm.Vector3(7, 8, 9));
        expect(viewer.sceneBounds.max.x, closeTo(15.0, 1e-9));

        // Stop: the final full PCD load keeps the follow pivot/local window.
        await task.stopTask();
        expect(task.phase, TaskPhase.completed);
        expect(viewer.followActive, isTrue);
        expect(viewer.pivotSource, vm.Vector3(7, 8, 9));
        expect(viewer.sceneBounds.max.x, closeTo(15.0, 1e-9));
        expect(viewer.userScale, kViewerDefaultUserScale);

        // A new task resets follow to ON and clears the previous pose until
        // the new trajectory supplies one.
        task.setFollowPose(false);
        expect(task.followPose, isFalse);
        await task.startReplay(pcapPath);
        await _waitFor(() => task.phase == TaskPhase.capturing);
        expect(
          task.followPose,
          isTrue,
          reason: 'new task defaults to follow ON',
        );
        expect(viewer.followEnabled, isTrue);
        expect(viewer.followActive, isFalse);
        expect(viewer.pivotSource, vm.Vector3.zero());
        await task.stopTask();
      },
    );

    test(
      'follow range modes: 室内 1m / 标准 5m / 室外 10m set bounds+radius, render cull, and the chosen range persists across a new task while follow ON resets',
      () async {
        buildTask(
          snapshotInterval: const Duration(seconds: 30),
          previewInterval: const Duration(milliseconds: 5),
        );
        await task.bootstrap();
        expect(task.followRange, ViewerFollowRange.standard);
        expect(viewer.followRange, ViewerFollowRange.standard);
        expect(task.followPose, isTrue);

        await task.startReplay(pcapPath);
        await _waitFor(() => task.phase == TaskPhase.capturing);
        final csv = File('${cacheDir.path}/L_20261224_140831_H_trajectory.csv');
        csv.writeAsStringSync(
          'scan_s,tracked,x_m,y_m,z_m,qx,qy,qz,qw,imu_gaps,matches,processing_ms\n'
          '1.0,1,4,5,6,0,0,0,1,0,1,1\n',
        );
        await _waitFor(
          () => viewer.followActive,
          reason: 'follow pose from the tracked CSV',
        );
        expect(viewer.pivotSource, vm.Vector3(4, 5, 6));
        expect(viewer.followRangeMeters, 5.0);
        expect(viewer.sceneBounds.max.x, closeTo(15.0, 1e-9));

        // 室内 1 m: visible radius 1 m, local bounds ±3 (3.0× zoom), ring 1 m.
        task.setFollowRange(ViewerFollowRange.indoor);
        expect(task.followRange, ViewerFollowRange.indoor);
        expect(viewer.followRange, ViewerFollowRange.indoor);
        expect(viewer.followRangeMeters, 1.0);
        expect(
          viewer.pivotSource,
          vm.Vector3(4, 5, 6),
          reason: 'range change keeps the current pose as pivot',
        );
        expect(viewer.sceneBounds.max.x, closeTo(3.0, 1e-9));
        expect(viewer.userScale, kViewerDefaultUserScale);

        // 室外 10 m: visible radius 10 m, local bounds ±30.
        task.setFollowRange(ViewerFollowRange.outdoor);
        expect(task.followRange, ViewerFollowRange.outdoor);
        expect(viewer.followRangeMeters, 10.0);
        expect(viewer.sceneBounds.max.x, closeTo(30.0, 1e-9));
        expect(viewer.pivotSource, vm.Vector3(4, 5, 6));

        // Stop → new task: follow ON resets true, but the operator's range
        // choice (室外 10 m) is kept for the next task.
        await task.stopTask();
        expect(task.phase, TaskPhase.completed);
        expect(
          viewer.sceneBounds.max.x,
          closeTo(30.0, 1e-9),
          reason: 'final PCD load keeps the local outdoor follow window',
        );
        await task.startReplay(pcapPath);
        await _waitFor(() => task.phase == TaskPhase.capturing);
        expect(task.followPose, isTrue, reason: 'follow resets ON per task');
        expect(
          task.followRange,
          ViewerFollowRange.outdoor,
          reason: 'range mode persists across new tasks',
        );
        expect(viewer.followRange, ViewerFollowRange.outdoor);
        expect(viewer.followRangeMeters, 10.0);

        csv.writeAsStringSync(
          'scan_s,tracked,x_m,y_m,z_m,qx,qy,qz,qw,imu_gaps,matches,processing_ms\n'
          '1.0,1,4,5,6,0,0,0,1,0,1,1\n',
        );
        await _waitFor(() => viewer.followActive);
        expect(viewer.sceneBounds.max.x, closeTo(30.0, 1e-9));
        expect(viewer.pivotSource, vm.Vector3(4, 5, 6));

        // Switching back to standard while active re-centres at 5 m / ±15.
        task.setFollowRange(ViewerFollowRange.standard);
        expect(viewer.followRangeMeters, 5.0);
        expect(viewer.sceneBounds.max.x, closeTo(15.0, 1e-9));
        expect(viewer.pivotSource, vm.Vector3(4, 5, 6));
        await task.stopTask();
      },
    );

    test(
      'v0.26: new 15-column CSV (attitude + gravity) drives live first-person device-follow: camera at the tracked device position (not the origin), pose.forward from the quaternion, persistence ring/local bounds, manual-drag handoff to the device anchor, return, and final load; all preview points remain rendered',
      () async {
        buildTask(
          snapshotInterval: const Duration(seconds: 30),
          previewInterval: const Duration(milliseconds: 5),
        );
        final t = task;
        await t.bootstrap();
        bridge.previewChunks.add(
          PreviewChunk(
            session: 7,
            sequence: 1,
            count: 3,
            revision: 0,
            begin: 0,
            total: 3,
            bytes: _previewBytes(<List<double>>[
              <double>[0, 0, 0],
              <double>[60, 0, 0],
              <double>[0, 60, 0],
            ]),
          ),
        );
        await t.startReplay(pcapPath);
        await _waitFor(
          () => t.phase == TaskPhase.capturing && viewer.displayPointCount == 3,
          reason: 'preview cloud shown',
        );
        expect(viewer.poseCameraActive, isFalse);

        // yaw +90° about world Z → source forward +Y → viewer forward (0,0,−1);
        // gravity world (0,0,−9.81) → viewer up +Y; pose source (4,0,1) →
        // viewer camera position (4,1,0).
        final csv = File('${cacheDir.path}/L_20261224_140831_H_trajectory.csv');
        csv.writeAsStringSync(
          'scan_s,tracked,x_m,y_m,z_m,qx,qy,qz,qw,imu_gaps,matches,processing_ms,gx_mps2,gy_mps2,gz_mps2\n'
          '1.0,1,4,0,1,0,0,0.7071068,0.7071068,0,1,1,0,0,-9.81\n'
          '1.1,1,4.5,0,1,0,0,0.7071068,0.7071068,0,1,1,0,0,-9.81\n',
        );
        await _waitFor(
          () => viewer.poseCameraActive,
          reason: 'gravity+attitude rows activate the first-person camera',
        );
        expect(t.followPose, isTrue);
        expect(viewer.hasDevicePose, isTrue);
        final pose = viewer.deviceCameraPose!;
        expect(pose.forward.x, closeTo(0, 1e-5));
        expect(pose.forward.y, closeTo(0, 1e-5));
        expect(pose.forward.z, closeTo(-1, 1e-5));
        expect(pose.forward.dot(pose.up), closeTo(0, 1e-6));
        // 0.26 live first-person follows the ACTUAL tracked device position
        // (source (4..4.5, 0, 1) → viewer (4..4.5, 1, 0)), not the origin.
        expect(pose.position.x, greaterThanOrEqualTo(4.0));
        expect(pose.position.x, lessThanOrEqualTo(4.5));
        expect(pose.position.y, closeTo(1.0, 1e-6));
        expect(pose.position.z, closeTo(0, 1e-6));
        expect(viewer.poseCameraActive, isTrue);
        expect(viewer.firstPersonActive, isTrue);
        expect(viewer.firstPersonFollowingDevice, isTrue);
        expect(viewer.firstPersonAtOrigin, isFalse);
        expect(viewer.followActive, isTrue);
        expect(viewer.followPoseSource, isNotNull);
        // Effective first-person camera = device position + device attitude.
        final fp = viewer.firstPersonCameraPose!;
        expect(fp.position.x, closeTo(pose.position.x, 1e-6));
        expect(fp.position.y, closeTo(1.0, 1e-6));
        expect(fp.position.z, closeTo(0, 1e-6));
        expect(fp.forward.z, closeTo(-1, 1e-5));
        // Distance-colour camera = the real device position (viewer + source),
        // never the pivot proxy or the origin.
        expect(
          viewer.cameraWorldPositionViewer.x,
          closeTo(pose.position.x, 1e-6),
        );
        expect(viewer.cameraWorldPositionViewer.y, closeTo(1.0, 1e-6));
        expect(viewer.cameraWorldPositionViewer.z, closeTo(0, 1e-6));
        expect(
          viewer.cameraWorldPositionSource.x,
          closeTo(pose.position.x, 1e-6),
        );
        expect(viewer.cameraWorldPositionSource.y, closeTo(0, 1e-6));
        expect(viewer.cameraWorldPositionSource.z, closeTo(1.0, 1e-6));
        // Pivot = device position; local range bounds = standard 5 m (±15 at
        // 3× zoom); no render cull — all three preview points stay rendered.
        expect(viewer.pivotSource.x, closeTo(pose.position.x, 1e-6));
        expect(viewer.pivotSource.y, closeTo(0, 1e-6));
        expect(viewer.pivotSource.z, closeTo(1.0, 1e-6));
        expect(viewer.pivotViewer.x, closeTo(pose.position.x, 1e-6));
        expect(viewer.pivotViewer.y, closeTo(1.0, 1e-6));
        expect(viewer.sceneBounds.max.x, closeTo(15.0, 1e-9));
        expect(viewer.userScale, kViewerDefaultUserScale);
        expect(viewer.translation, Offset.zero);
        expect(viewer.perspective, isTrue);
        expect(viewer.submittedPointCount, 3);
        expect(viewer.displayPointCount, 3);
        expect(viewer.sourcePointCount, 3);
        // 距离着色 is the dynamic camera-distance ramp: 3 opaque colours from
        // the live device position.
        final buffer = viewer.debugDynamicColorBuffer!;
        expect(buffer, hasLength(3));
        for (final argb in buffer) {
          expect((argb >> 24) & 0xFF, 0xFF);
        }

        // Manual camera drag leaves live first-person follow; the task flag
        // syncs and the pose is kept for 回到第一人称. (Zero-delta gesture
        // update = handoff only.)
        expect(t.followPose, isTrue);
        expect(viewer.firstPersonFollowingDevice, isTrue);
        viewer.onScaleStart(
          ScaleStartDetails(
            focalPoint: const Offset(300, 200),
            localFocalPoint: const Offset(300, 200),
            pointerCount: 1,
          ),
        );
        viewer.onScaleUpdate(
          ScaleUpdateDetails(
            focalPoint: const Offset(300, 200),
            localFocalPoint: const Offset(300, 200),
            scale: 1.0,
            pointerCount: 1,
          ),
        );
        expect(t.followPose, isFalse);
        expect(viewer.poseCameraActive, isFalse);
        expect(viewer.firstPersonActive, isFalse);
        expect(viewer.hasDevicePose, isTrue);
        // Orbit handoff anchors at the camera (the device position), uses the
        // whole-map bounds around it (the 60 m preview cloud, not the ±15
        // local window) and the free-orbit default projection.
        expect(viewer.followPoseSource!.x, closeTo(pose.position.x, 1e-6));
        expect(viewer.pivotSource.x, closeTo(pose.position.x, 1e-6));
        expect(viewer.pivotSource.z, closeTo(1.0, 1e-6));
        expect(viewer.sceneBounds.max.x, greaterThan(50.0));
        expect(viewer.perspective, isFalse);
        expect(viewer.userScale, kViewerDefaultUserScale);
        expect(viewer.submittedPointCount, 3);
        viewer.onScaleEnd(ScaleEndDetails());
        t.setFollowPose(true);
        expect(t.followPose, isTrue);
        expect(viewer.poseCameraActive, isTrue);
        expect(viewer.firstPersonFollowingDevice, isTrue);
        expect(viewer.firstPersonAtOrigin, isFalse);
        expect(
          viewer.cameraWorldPositionViewer.x,
          closeTo(pose.position.x, 1e-6),
        );
        expect(viewer.pivotSource.x, closeTo(pose.position.x, 1e-6));
        expect(viewer.sceneBounds.max.x, closeTo(15.0, 1e-9));
        expect(viewer.userScale, kViewerDefaultUserScale);
        expect(viewer.translation, Offset.zero);
        await t.stopTask();
        // The final full PCD load keeps the live device-follow first-person
        // camera, the device anchor and the local window (not origin / global).
        expect(viewer.hasDevicePose, isTrue);
        expect(viewer.poseCameraActive, isTrue);
        expect(viewer.firstPersonFollowingDevice, isTrue);
        expect(viewer.firstPersonAtOrigin, isFalse);
        expect(viewer.pivotSource.x, closeTo(pose.position.x, 1e-6));
        expect(
          viewer.cameraWorldPositionViewer.x,
          closeTo(pose.position.x, 1e-6),
        );
        expect(viewer.sceneBounds.max.x, closeTo(15.0, 1e-9));
      },
    );
  });
}
