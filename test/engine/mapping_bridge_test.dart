import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/engine/engine_models.dart';
import 'package:pointtrail_flutter/engine/mapping_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('pointtrail/mapping');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  final calls = <MethodCall>[];
  void reply(Object Function(MethodCall call) handler) {
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return jsonEncode(handler(call));
    });
  }

  setUp(calls.clear);
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('bootstrap decodes engines, directories and engine selection', () async {
    reply((call) {
      expect(call.method, 'bootstrap');
      return <String, dynamic>{
        'ok': true,
        'engines': [
          {
            'id': 'fastlio2',
            'name': 'FAST-LIO2',
            'description': '紧耦合',
            'matchLabel': '有效匹配',
          },
          {
            'id': 'fasterlio',
            'name': 'Faster-LIO',
            'description': '体素',
            'matchLabel': '有效匹配',
          },
        ],
        'engineId': 'fasterlio',
        'cacheDir': '/cache',
        'filesDir': '/files',
        'externalFilesDir': '/ext',
        'version': '0.26.0',
        'build': 25,
        'defaultPointPort': 56311,
        'defaultImuPort': 56411,
      };
    });
    final bridge = MethodChannelMappingBridge(channel: channel);
    final data = await bridge.bootstrap();
    expect(data.engines.map((e) => e.id), ['fastlio2', 'fasterlio']);
    expect(data.engineId, 'fasterlio');
    expect(data.cacheDir, '/cache');
    expect(data.externalFilesDir, '/ext');
    expect(data.version, '0.26.0');
    expect(data.build, 25);
    expect(data.defaultPointPort, 56311);
    expect(data.defaultImuPort, 56411);
  });

  test('startMapping sends engine, cache paths and loopback ports', () async {
    reply((call) => {'ok': true, 'started': true});
    final bridge = MethodChannelMappingBridge(channel: channel);
    await bridge.startMapping(
      engine: 'fastlio2',
      archivePath: '/cache/L_1_H.ptmap',
      trajectoryPath: '/cache/L_1_H_trajectory.csv',
      pointPort: 56311,
      imuPort: 56411,
    );
    expect(calls.single.method, 'startMapping');
    expect(calls.single.arguments, <String, dynamic>{
      'engine': 'fastlio2',
      'archivePath': '/cache/L_1_H.ptmap',
      'trajectoryPath': '/cache/L_1_H_trajectory.csv',
      'pointPort': 56311,
      'imuPort': 56411,
    });
  });

  test(
    'selectEngine / status / snapshotPcd / stopMapping decode replies',
    () async {
      reply((call) {
        switch (call.method) {
          case 'selectEngine':
            return {'ok': true, 'engineId': 'fasterlio'};
          case 'status':
            return {
              'ok': true,
              'active': true,
              'engineId': 'fastlio2',
              'telemetry': {
                'running': true,
                'tracked': true,
                'totalPoints': 12345,
                'matches': 9,
                'milliseconds': 12.5,
                'processed': 3,
                'inputDropped': 1,
                'overRangePoints': 7,
                'unsupportedFarPoints': 5,
                'invalidInputPoints': 3,
                'filteredPoints': 15,
                'queuedScans': 0,
                'invalid': 2,
                'pointAccepted': 456,
                'imuAccepted': 20,
                'position': [1.0, 2.0, 3.0],
              },
              'replay': {
                'running': true,
                'finished': false,
                'error': '',
                'sent': 1200,
                'total': 52000,
                'pointSent': 1100,
                'imuSent': 100,
                'speed': 0.5,
              },
            };
          case 'snapshotPcd':
            return {
              'ok': true,
              'saved': true,
              'path': '/cache/live_view_snapshot.pcd',
              'bytes': 4096,
            };
          case 'stopMapping':
            return {
              'ok': true,
              'active': false,
              'saved': true,
              'pcdPath': '/ext/ZZ/L_1_H.pcd',
              'bytes': 9000,
              'telemetry': {'running': false, 'totalPoints': 12345},
            };
          default:
            return {'ok': false, 'error': 'unexpected ${call.method}'};
        }
      });
      final bridge = MethodChannelMappingBridge(channel: channel);
      expect(await bridge.selectEngine('fasterlio'), 'fasterlio');
      final status = await bridge.status();
      expect(status.active, isTrue);
      expect(status.telemetry.totalPoints, 12345);
      expect(status.telemetry.tracked, isTrue);
      expect(status.telemetry.matches, 9);
      expect(status.telemetry.milliseconds, 12.5);
      expect(status.telemetry.inputDropped, 1);
      expect(status.telemetry.overRangePoints, 7);
      expect(status.telemetry.unsupportedFarPoints, 5);
      expect(status.telemetry.invalidInputPoints, 3);
      expect(status.telemetry.filteredPoints, 15);
      expect(status.telemetry.invalid, 2);
      expect(status.telemetry.pointAccepted, 456);
      expect(status.telemetry.position, [1.0, 2.0, 3.0]);
      expect(status.replay.running, isTrue);
      expect(status.replay.finished, isFalse);
      expect(status.replay.error, isEmpty);
      expect(status.replay.sent, 1200);
      expect(status.replay.total, 52000);
      expect(status.replay.pointSent, 1100);
      expect(status.replay.imuSent, 100);
      expect(status.replay.speed, 0.5);

      final snapshot = await bridge.snapshotPcd(
        '/cache/live_view_snapshot.pcd',
      );
      expect(snapshot.path, '/cache/live_view_snapshot.pcd');
      expect(snapshot.bytes, 4096);
      expect(calls.last.arguments, {'path': '/cache/live_view_snapshot.pcd'});

      final stopped = await bridge.stopMapping(pcdPath: '/ext/ZZ/L_1_H.pcd');
      expect(stopped.saved, isTrue);
      expect(stopped.pcdPath, '/ext/ZZ/L_1_H.pcd');
      expect(stopped.bytes, 9000);
      expect(stopped.telemetry.totalPoints, 12345);
      expect(stopped.telemetry.running, isFalse);
      expect(calls.last.arguments, {'pcdPath': '/ext/ZZ/L_1_H.pcd'});
    },
  );

  test(
    'startReplay sends path/speed and cancelReplay is a plain command',
    () async {
      reply((call) => {'ok': true, 'started': true, 'cancelled': true});
      final bridge = MethodChannelMappingBridge(channel: channel);
      await bridge.startReplay(path: '/ext/ZZ/L_1_H.zz', speed: 0.5);
      expect(calls.last.method, 'startReplay');
      expect(calls.last.arguments, <String, dynamic>{
        'path': '/ext/ZZ/L_1_H.zz',
        'speed': 0.5,
        'direct': false,
      });
      // v0.46 fast output: explicit native-direct flag reaches the native side.
      await bridge.startReplay(
        path: '/ext/ZZ/L_1_H.zz',
        speed: 8.0,
        direct: true,
      );
      expect(calls.last.arguments, <String, dynamic>{
        'path': '/ext/ZZ/L_1_H.zz',
        'speed': 8.0,
        'direct': true,
      });
      await bridge.cancelReplay();
      expect(calls.last.method, 'cancelReplay');
    },
  );

  test('MappingStatus without replay key defaults to idle replay state', () {
    final status = MappingStatus.fromJson(<String, Object?>{
      'ok': true,
      'active': false,
      'engineId': 'fastlio2',
      'telemetry': <String, Object?>{},
    });
    expect(status.replay.running, isFalse);
    expect(status.replay.finished, isFalse);
    expect(status.replay.error, isEmpty);
    expect(status.replay.sent, 0);
    expect(status.replay.total, 0);
    expect(status.replay.speed, 0.5);
  });

  test(
    'readPreviewChunk decodes raw map bytes; setReplaySpeed sends speed',
    () async {
      final rawCalls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        rawCalls.add(call);
        if (call.method == 'readPreviewChunk') {
          return <String, Object?>{
            'session': 7,
            'sequence': 12,
            'count': 2,
            'revision': 3,
            'begin': 4,
            'total': 6,
            'points': Uint8List.fromList(List<int>.generate(32, (i) => i)),
          };
        }
        if (call.method == 'setReplaySpeed') {
          return jsonEncode(<String, Object?>{'ok': true, 'speed': 1.5});
        }
        return jsonEncode(<String, Object?>{
          'ok': false,
          'error': 'unexpected',
        });
      });
      final bridge = MethodChannelMappingBridge(channel: channel);
      final chunk = await bridge.readPreviewChunk(
        session: 7,
        revision: 3,
        offset: 4,
        maxPoints: 16,
      );
      expect(rawCalls.last.method, 'readPreviewChunk');
      expect(rawCalls.last.arguments, <String, dynamic>{
        'session': 7,
        'revision': 3,
        'offset': 4,
        'maxPoints': 16,
      });
      expect(chunk.session, 7);
      expect(chunk.sequence, 12);
      expect(chunk.count, 2);
      expect(chunk.revision, 3);
      expect(chunk.begin, 4);
      expect(chunk.total, 6);
      expect(chunk.bytes, hasLength(32));
      expect(chunk.isEmpty, isFalse);

      await bridge.setReplaySpeed(1.5);
      expect(rawCalls.last.method, 'setReplaySpeed');
      expect(rawCalls.last.arguments, <String, dynamic>{'speed': 1.5});
    },
  );

  test(
    'readPreviewChunk converts a JSON error string into MappingBridgeException',
    () async {
      reply((call) => <String, Object?>{'ok': false, 'error': '预览数据不可用'});
      final bridge = MethodChannelMappingBridge(channel: channel);
      await expectLater(
        bridge.readPreviewChunk(session: 0, revision: 0, offset: 0),
        throwsA(
          isA<MappingBridgeException>().having(
            (e) => e.message,
            'message',
            contains('预览数据不可用'),
          ),
        ),
      );
    },
  );

  test('ok:false becomes a readable MappingBridgeException', () async {
    reply(
      (call) => {
        'ok': false,
        'error': '无法绑定算法入站端口 56311：Address already in use',
      },
    );
    final bridge = MethodChannelMappingBridge(channel: channel);
    await expectLater(
      bridge.startMapping(
        engine: 'fastlio2',
        archivePath: '/a',
        trajectoryPath: '/b',
      ),
      throwsA(
        isA<MappingBridgeException>().having(
          (e) => e.message,
          'message',
          contains('无法绑定算法入站端口 56311'),
        ),
      ),
    );
  });

  test('PlatformException becomes a MappingBridgeException', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'mapping', message: '原生通道异常');
    });
    final bridge = MethodChannelMappingBridge(channel: channel);
    await expectLater(
      bridge.status(),
      throwsA(
        isA<MappingBridgeException>().having(
          (e) => e.message,
          'message',
          '原生通道异常',
        ),
      ),
    );
  });

  test('MappingTelemetry defaults and tolerance for missing fields', () {
    final telemetry = MappingTelemetry.fromJson(<String, dynamic>{
      'running': true,
      'totalPoints': '42',
    });
    expect(telemetry.running, isTrue);
    expect(telemetry.totalPoints, 42);
    expect(telemetry.tracked, isFalse);
    expect(telemetry.matches, 0);
    expect(telemetry.position, isEmpty);
    expect(MappingTelemetry.fromJson(null).totalPoints, 0);
    // Old native telemetry (before 0.25) has no attitude/gravity keys.
    expect(telemetry.orientation, isEmpty);
    expect(telemetry.gravityWorld, isEmpty);
    expect(telemetry.gravityValid, isFalse);
    expect(telemetry.hasPoseAttitudeAndGravity, isFalse);
  });

  test('0.25 telemetry decodes orientation + gravityWorld + gravityValid', () {
    final t = MappingTelemetry.fromJson(<String, dynamic>{
      'running': true,
      'tracked': true,
      'position': <double>[1.5, -2.0, 0.25],
      'orientation': <double>[0.0, 0.0, 0.3826834, 0.9238795],
      'gravityWorld': <double>[0.0, 0.0, -9.81],
      'gravityValid': true,
      'totalPoints': 100,
    });
    expect(t.tracked, isTrue);
    expect(t.position, <double>[1.5, -2.0, 0.25]);
    expect(t.orientation, hasLength(4));
    expect(t.orientation[2], closeTo(0.3826834, 1e-9));
    expect(t.orientation[3], closeTo(0.9238795, 1e-9));
    expect(t.gravityWorld, <double>[0.0, 0.0, -9.81]);
    expect(t.gravityValid, isTrue);
    expect(t.hasPoseAttitudeAndGravity, isTrue);

    // gravityValid=false / non-finite / short arrays are rejected safely.
    final invalid = MappingTelemetry.fromJson(<String, dynamic>{
      'tracked': true,
      'orientation': <double>[0, 0, 0, 1],
      'gravityWorld': <double>[0, 0, 0],
      'gravityValid': false,
    });
    expect(invalid.gravityValid, isFalse);
    expect(invalid.hasPoseAttitudeAndGravity, isFalse);
    final nonFinite = MappingTelemetry.fromJson(<String, dynamic>{
      'tracked': true,
      'orientation': <double>[0, 0, 0, 1],
      'gravityWorld': <double>[0, 0, -9.81],
      'gravityValid': true,
    });
    expect(nonFinite.hasPoseAttitudeAndGravity, isTrue);
    final untracked = MappingTelemetry.fromJson(<String, dynamic>{
      'tracked': false,
      'orientation': <double>[0, 0, 0, 1],
      'gravityWorld': <double>[0, 0, -9.81],
      'gravityValid': true,
    });
    expect(untracked.hasPoseAttitudeAndGravity, isFalse);
  });
}
