import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/models/prefs.dart';
import 'package:pointtrail_flutter/models/quality.dart';
import 'package:pointtrail_flutter/models/visual_settings.dart';
import 'package:pointtrail_flutter/services/point_trail_bridge.dart';

const MethodChannel _channel = MethodChannel('com.pointtrail/bridge');

/// Routes mock replies and records every Dart → native call.
class _Native {
  final List<MethodCall> calls = <MethodCall>[];
  final Map<String, Object?> replies = <String, Object?>{};

  Future<Object?> handle(MethodCall call) async {
    calls.add(call);
    if (!replies.containsKey(call.method)) {
      return jsonEncode(<String, dynamic>{'ok': true});
    }
    final reply = replies[call.method];
    if (reply is Exception) throw reply;
    if (reply is String) return reply;
    return jsonEncode(reply);
  }

  MethodCall last(String method) =>
      calls.lastWhere((call) => call.method == method);

  int count(String method) => calls.where((c) => c.method == method).length;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Native native;
  late MethodChannelPointTrailBridge bridge;
  late TestDefaultBinaryMessenger messenger;

  setUp(() {
    native = _Native();
    messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, native.handle);
    bridge = MethodChannelPointTrailBridge();
  });

  tearDown(() {
    bridge.dispose();
    messenger.setMockMethodCallHandler(_channel, null);
  });

  Future<void> nativeCallback(String method, [Object? args]) async {
    final data = const StandardMethodCodec().encodeMethodCall(
      MethodCall(method, args),
    );
    await messenger.handlePlatformMessage('com.pointtrail/bridge', data, null);
    // Let the sync→async stream delivery complete.
    await Future<void>.delayed(Duration.zero);
  }

  group('bootstrap & status decoding', () {
    test(
      'bootstrap returns typed engines, visual, prefs, app and automation',
      () async {
        native.replies['bootstrap'] = <String, dynamic>{
          'ok': true,
          'engines': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'fastlio2',
              'name': 'FAST-LIO2',
              'description': '紧耦合激光惯性里程计',
              'matchLabel': '有效匹配',
            },
            <String, dynamic>{
              'id': 'vtlio',
              'name': 'VT-LIO',
              'description': '体素地图',
              'matchLabel': '有效关联',
            },
          ],
          'engineId': 'fastlio2',
          'visual': <String, dynamic>{
            ...VisualSettings.defaults.toJson(),
            'pointSize': 6.0,
            'mode': 3,
          },
          'prefs': <String, dynamic>{
            'replayRate': 1.5,
            'lidar': '10.0.0.7',
            'wifi': false,
          },
          'app': <String, dynamic>{
            'name': '点迹 · PointTrail',
            'version': '0.12.0',
            'platform': 'android',
            'build': 21,
          },
          'autoPcap': '/sdcard/auto.zz',
          'autoEngine': 'vtlio',
          'autoRate': 2.0,
        };

        final data = await bridge.bootstrap();
        expect(native.last('bootstrap').arguments, isNull);
        expect(data.engines, hasLength(2));
        expect(data.engines[0].name, 'FAST-LIO2');
        expect(data.engines[1].matchLabel, '有效关联');
        expect(data.engineId, 'fastlio2');
        expect(data.visual.pointSize, 6.0);
        expect(data.visual.mode, ColorMode.x);
        expect(data.prefs.replayRate, 1.5);
        expect(data.prefs.lidar, '10.0.0.7');
        expect(data.prefs.wifi, isFalse);
        expect(data.app.version, '0.12.0');
        expect(data.app.build, 21);
        expect(data.app.versionLabel, '0.12.0 (21)');
        expect(data.autoPcap, '/sdcard/auto.zz');
        expect(data.autoEngine, 'vtlio');
        expect(data.autoRate, 2.0);
        expect(data.hasAutoRun, isTrue);
        expect(data.engineById('vtlio')?.name, 'VT-LIO');
        expect(data.engineById('missing'), isNull);
      },
    );

    test('bootstrap without automation fields has no auto run', () async {
      native.replies['bootstrap'] = <String, dynamic>{
        'ok': true,
        'engines': <Map<String, dynamic>>[],
        'engineId': '',
        'visual': VisualSettings.defaults.toJson(),
        'prefs': <String, dynamic>{},
        'app': <String, dynamic>{},
      };
      final data = await bridge.bootstrap();
      expect(data.hasAutoRun, isFalse);
      expect(data.autoPcap, isNull);
      expect(data.autoEngine, isNull);
      expect(data.autoRate, isNull);
      expect(data.engines, isEmpty);
      expect(data.visual, VisualSettings.defaults);
      expect(data.prefs, const Prefs());
      expect(data.app.name, '点迹 · PointTrail');
    });

    test('status decodes the full contract snapshot', () async {
      native.replies['status'] = activePcapJson();
      final status = await bridge.status();
      expect(native.last('status').arguments, isNull);
      expect(status.engineName, 'FAST-LIO2');
      expect(status.matchLabel, '有效匹配');
      expect(status.active, isTrue);
      expect(status.hasPoints, isTrue);
      expect(status.sourceKind, 'pcap');
      expect(status.sourceName, 'recording.zz');
      expect(status.telemetry.matches, 155);
      expect(status.metrics.tracked, isTrue);
      expect(status.metrics.processed, 155);
      expect(status.replay?.rate, 0.25);
      expect(status.replay?.summary, contains('回放中'));
      expect(status.segment?.id, 'segment-1');
      expect(status.segment?.projectId, 'project-1');
      expect(status.segment?.displayStateLabel, '已保存');
      expect(status.trajectory.available, isTrue);
      expect(status.trajectory.count, 155);
      expect(status.map.loaded, 1541504);
      expect(status.prefs.lidar, '192.168.1.100');
      expect(status.isDemo, isFalse);
      expect(status.isPcap, isTrue);
      expect(status.isIdleEmpty, isFalse);
    });
  });

  group('argument shapes follow the contract', () {
    test('single-value methods pass primitives', () async {
      native.replies['selectEngine'] = <String, dynamic>{
        'ok': true,
        'engineId': 'vtlio',
      };
      native.replies['setReplayRate'] = <String, dynamic>{
        'ok': true,
        'rate': 1.25,
      };
      native.replies['setPreviewPaused'] = <String, dynamic>{
        'ok': true,
        'paused': false,
      };
      native.replies['newProject'] = <String, dynamic>{
        'ok': true,
        'projectId': 'p-new',
      };

      expect(await bridge.selectEngine('vtlio'), 'vtlio');
      expect(native.last('selectEngine').arguments, 'vtlio');
      expect(await bridge.setReplayRate(1.25), 1.25);
      expect(native.last('setReplayRate').arguments, 1.25);
      expect(await bridge.setPreviewPaused(true), isFalse);
      expect(native.last('setPreviewPaused').arguments, isTrue);
      await bridge.savePcd('/data/out.pcd');
      expect(native.last('savePcd').arguments, '/data/out.pcd');
      native.replies['snapshotPcd'] = <String, dynamic>{
        'ok': true,
        'path': '/data/cache/viewer.pcd',
        'bytes': 4096,
      };
      await bridge.snapshotPcd('/data/cache/viewer.pcd');
      expect(native.last('snapshotPcd').arguments, <String, dynamic>{
        'path': '/data/cache/viewer.pcd',
      });
      expect(await bridge.newProject('工程 A'), 'p-new');
      expect(native.last('newProject').arguments, '工程 A');
      await bridge.selectProject('p-new');
      expect(native.last('selectProject').arguments, 'p-new');
    });

    test(
      'setVisual passes the whole camelCase map and returns the validated one',
      () async {
        final input = VisualSettings.defaults.copyWith(
          visible: false,
          mode: ColorMode.intensity,
          palette: ColorPalette.rainbow,
          pointSize: 7,
          view: CameraView.top,
          budget: 500000,
        );
        final validated = input.copyWith(orthographic: true);
        native.replies['setVisual'] = <String, dynamic>{
          'ok': true,
          'visual': validated.toJson(),
        };
        final result = await bridge.setVisual(input);
        final args = native.last('setVisual').arguments;
        expect(args, isA<Map>());
        expect(Map<String, dynamic>.from(args as Map), input.toJson());
        expect(args.keys, hasLength(27));
        expect(result, validated);
        expect(result.orthographic, isTrue);
      },
    );

    test('visual & resetVisual return maps', () async {
      final custom = VisualSettings.defaults.copyWith(grid: false, gridZ: 2.5);
      native.replies['visual'] = <String, dynamic>{
        'ok': true,
        'visual': custom.toJson(),
      };
      native.replies['resetVisual'] = <String, dynamic>{
        'ok': true,
        'visual': VisualSettings.defaults.toJson(),
      };
      expect(await bridge.visual(), custom);
      expect(native.last('visual').arguments, isNull);
      expect(await bridge.resetVisual(), VisualSettings.defaults);
      expect(native.last('resetVisual').arguments, isNull);
    });

    test('multi-value methods pass named maps', () async {
      await bridge.openSegment('p1', 's1');
      expect(native.last('openSegment').arguments, <String, dynamic>{
        'projectId': 'p1',
        'segmentId': 's1',
      });
      await bridge.rerunSegment('p2', 's2');
      expect(native.last('rerunSegment').arguments, <String, dynamic>{
        'projectId': 'p2',
        'segmentId': 's2',
      });
      await bridge.exportSegment('p3', 's3');
      expect(native.last('exportSegment').arguments, <String, dynamic>{
        'projectId': 'p3',
        'segmentId': 's3',
      });
      await bridge.exportQuality('p4', 's4');
      expect(native.last('exportQuality').arguments, <String, dynamic>{
        'projectId': 'p4',
        'segmentId': 's4',
      });
    });

    test('importPcapPath includes name only when provided', () async {
      await bridge.importPcapPath('/data/a.zz');
      expect(native.last('importPcapPath').arguments, <String, dynamic>{
        'path': '/data/a.zz',
      });
      // `.pcap` is first-class too: both suffixes are forwarded unchanged and
      // the native bridge validates the suffix / file content.
      await bridge.importPcapPath('/data/rec.pcap');
      expect(native.last('importPcapPath').arguments, <String, dynamic>{
        'path': '/data/rec.pcap',
      });
      await bridge.importPcapPath(
        '/data/RECORDING.PCAP',
        name: 'RECORDING.PCAP',
      );
      expect(native.last('importPcapPath').arguments, <String, dynamic>{
        'path': '/data/RECORDING.PCAP',
        'name': 'RECORDING.PCAP',
      });
      await bridge.importPcapPath('/data/b.zz', name: '  b.zz  ');
      expect(native.last('importPcapPath').arguments, <String, dynamic>{
        'path': '/data/b.zz',
        'name': 'b.zz',
      });
      await bridge.importPcapPath('/data/c.zz', name: '   ');
      expect(native.last('importPcapPath').arguments, <String, dynamic>{
        'path': '/data/c.zz',
      });
    });

    test('discover and startLive pass named maps', () async {
      native.replies['discover'] = <String, dynamic>{
        'ok': true,
        'host': '192.168.1.23',
        'peers': <String>['192.168.1.100', '192.168.1.101'],
      };
      final result = await bridge.discover(wifi: false, host: '192.168.1.23');
      expect(native.last('discover').arguments, <String, dynamic>{
        'wifi': false,
        'host': '192.168.1.23',
      });
      expect(result.host, '192.168.1.23');
      expect(result.peers, <String>['192.168.1.100', '192.168.1.101']);
      await bridge.discover(wifi: true);
      expect(native.last('discover').arguments, <String, dynamic>{
        'wifi': true,
        'host': '',
      });

      await bridge.startLive(wifi: true, host: '', lidar: '192.168.1.100');
      expect(native.last('startLive').arguments, <String, dynamic>{
        'wifi': true,
        'host': '',
        'lidar': '192.168.1.100',
      });
    });

    test('no-argument methods send null arguments', () async {
      await bridge.startDemo();
      await bridge.stop();
      await bridge.fit();
      await bridge.focusMainCloud();
      await bridge.resetCamera();
      await bridge.exportPcd();
      await bridge.pickPcap();
      for (final method in <String>[
        'startDemo',
        'stop',
        'fit',
        'focusMainCloud',
        'resetCamera',
        'exportPcd',
        'pickPcap',
      ]) {
        expect(native.last(method).arguments, isNull, reason: method);
      }
    });
  });

  group('typed results', () {
    test('projects returns selected project and parsed segments', () async {
      native.replies['projects'] = <String, dynamic>{
        'ok': true,
        'selectedProjectId': 'p1',
        'projects': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'p1',
            'name': '工程一',
            'created': 1770000000000,
            'segments': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 's1',
                'projectId': 'p1',
                'projectName': '工程一',
                'source': 'a.zz',
                'kind': 'pcap',
                'engine': 'fastlio2',
                'state': 'complete',
                'created': 1770000100000,
                'hasMap': true,
                'hasRaw': true,
                'hasQuality': false,
                'current': true,
              },
            ],
          },
        ],
      };
      final data = await bridge.projects();
      expect(data.selectedProjectId, 'p1');
      expect(data.projects.single.name, '工程一');
      expect(data.projects.single.segments.single.id, 's1');
      expect(data.projects.single.segments.single.current, isTrue);
      expect(data.projects.single.segments.single.hasQuality, isFalse);
    });

    test('quality returns typed events', () async {
      native.replies['quality'] = <String, dynamic>{
        'ok': true,
        'events': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'event',
            'reason': 'imuGaps +1 · tracking_lost',
            'wallTimeMs': 1770000300000,
            'telemetry': <String, dynamic>{
              'scanSeconds': 18.2,
              'tracked': false,
              'position': <double>[1.0, 2.0, 3.0],
              'inputDropped': 2,
            },
          },
        ],
      };
      final events = await bridge.quality('p1', 's1');
      expect(native.last('quality').arguments, <String, dynamic>{
        'projectId': 'p1',
        'segmentId': 's1',
      });
      expect(events, hasLength(1));
      expect(events.single, isA<QualityEvent>());
      expect(events.single.reason, 'imuGaps +1 · tracking_lost');
      expect(events.single.telemetry.scanSeconds, 18.2);
      expect(events.single.telemetry.inputDropped, 2);
      expect(events.single.telemetry.position, <double>[1.0, 2.0, 3.0]);
    });

    test('quality tolerates malformed events list', () async {
      native.replies['quality'] = <String, dynamic>{
        'ok': true,
        'events': 'oops',
      };
      expect(await bridge.quality('p1', 's1'), isEmpty);
    });

    test('notices returns the text', () async {
      native.replies['notices'] = <String, dynamic>{
        'ok': true,
        'text': '许可文本\n第二行',
      };
      expect(await bridge.notices(), '许可文本\n第二行');
    });
  });

  group('failures & cancellation', () {
    test(
      'ok:false surfaces the native Chinese error as BridgeException',
      () async {
        native.replies['startDemo'] = <String, dynamic>{
          'ok': false,
          'error': '当前会话尚未停止',
        };
        await expectLater(
          bridge.startDemo(),
          throwsA(
            isA<BridgeException>().having(
              (e) => e.message,
              'message',
              '当前会话尚未停止',
            ),
          ),
        );
      },
    );

    test('ok:false without error uses a Chinese fallback', () async {
      native.replies['fit'] = <String, dynamic>{'ok': false};
      await expectLater(
        bridge.fit(),
        throwsA(
          isA<BridgeException>().having(
            (e) => e.message,
            'message',
            '操作失败，请稍后重试',
          ),
        ),
      );
    });

    test('cancelled picker/export is not an error', () async {
      const cancelled = <String, dynamic>{
        'ok': false,
        'cancelled': true,
        'error': '已取消选择',
      };
      for (final entry in <String, Future<ActionOutcome> Function()>{
        'pickPcap': bridge.pickPcap,
        'importPcapPath': () => bridge.importPcapPath('/x.zz'),
        'exportPcd': bridge.exportPcd,
        'exportSegment': () => bridge.exportSegment('p', 's'),
        'exportQuality': () => bridge.exportQuality('p', 's'),
      }.entries) {
        native.replies[entry.key] = cancelled;
        expect(await entry.value(), ActionOutcome.cancelled, reason: entry.key);
      }
    });

    test('completed actions return ActionOutcome.completed', () async {
      expect(await bridge.pickPcap(), ActionOutcome.completed);
      expect(await bridge.importPcapPath('/x.zz'), ActionOutcome.completed);
      expect(await bridge.exportPcd(), ActionOutcome.completed);
      expect(await bridge.exportSegment('p', 's'), ActionOutcome.completed);
      expect(await bridge.exportQuality('p', 's'), ActionOutcome.completed);
    });

    test(
      'a cancelled error without the cancelled flag is still a failure',
      () async {
        native.replies['exportPcd'] = <String, dynamic>{
          'ok': false,
          'error': '存储空间不足',
        };
        await expectLater(
          bridge.exportPcd(),
          throwsA(
            isA<BridgeException>().having(
              (e) => e.message,
              'message',
              '存储空间不足',
            ),
          ),
        );
      },
    );

    test(
      'ok:false with cancelled:true is still an error for non-cancellable methods',
      () async {
        native.replies['stop'] = <String, dynamic>{
          'ok': false,
          'cancelled': true,
          'error': '已取消',
        };
        await expectLater(bridge.stop(), throwsA(isA<BridgeException>()));
      },
    );

    test('PlatformException becomes a Chinese BridgeException', () async {
      native.replies['status'] = PlatformException(
        code: 'TIMEOUT',
        message: 'native timeout',
      );
      await expectLater(
        bridge.status(),
        throwsA(
          isA<BridgeException>()
              .having((e) => e.message, 'message', contains('原生服务调用失败'))
              .having((e) => e.message, 'message', contains('native timeout'))
              .having((e) => e.code, 'code', 'TIMEOUT'),
        ),
      );
    });

    test(
      'PlatformException without a message still yields Chinese text',
      () async {
        native.replies['status'] = PlatformException(code: 'E_NATIVE');
        await expectLater(
          bridge.status(),
          throwsA(
            isA<BridgeException>().having(
              (e) => e.message,
              'message',
              '原生服务调用失败（E_NATIVE）',
            ),
          ),
        );
      },
    );

    test('MissingPluginException becomes a Chinese BridgeException', () async {
      native.replies['bootstrap'] = MissingPluginException('no implementation');
      await expectLater(
        bridge.bootstrap(),
        throwsA(
          isA<BridgeException>().having(
            (e) => e.message,
            'message',
            '当前平台未接入点迹原生服务（仅 Android 可用）',
          ),
        ),
      );
    });

    test('malformed JSON and wrong shapes become Chinese errors', () async {
      native.replies['status'] = 'not json at all';
      await expectLater(
        bridge.status(),
        throwsA(
          isA<BridgeException>().having(
            (e) => e.message,
            'message',
            '原生服务返回的数据格式异常',
          ),
        ),
      );
      native.replies['status'] = jsonEncode(<int>[1, 2, 3]);
      await expectLater(
        bridge.status(),
        throwsA(
          isA<BridgeException>().having(
            (e) => e.message,
            'message',
            '原生服务返回的数据格式异常',
          ),
        ),
      );
    });

    test('empty or null reply becomes a Chinese error', () async {
      native.replies['status'] = '';
      await expectLater(
        bridge.status(),
        throwsA(
          isA<BridgeException>().having(
            (e) => e.message,
            'message',
            '原生服务未返回数据，请稍后重试',
          ),
        ),
      );
      native.replies['status'] = null;
      await expectLater(bridge.status(), throwsA(isA<BridgeException>()));
    });

    test('newProject without a projectId is an error', () async {
      native.replies['newProject'] = <String, dynamic>{'ok': true};
      await expectLater(
        bridge.newProject('工程'),
        throwsA(
          isA<BridgeException>().having(
            (e) => e.message,
            'message',
            contains('工程 ID'),
          ),
        ),
      );
    });
  });

  group('native callbacks', () {
    test(
      'onMapTap and onNewMap are delivered through the method call handler',
      () async {
        final taps = <void>[];
        final fresh = <void>[];
        final tapSub = bridge.onMapTap.listen(taps.add);
        final newSub = bridge.onNewMap.listen(fresh.add);
        addTearDown(() async {
          await tapSub.cancel();
          await newSub.cancel();
        });

        await nativeCallback('onMapTap');
        expect(taps, hasLength(1));
        expect(fresh, isEmpty);

        await nativeCallback('onNewMap');
        expect(taps, hasLength(1));
        expect(fresh, hasLength(1));

        await nativeCallback('onMapTap');
        expect(taps, hasLength(2));
      },
    );

    test('unknown native callbacks are ignored without error', () async {
      final taps = <void>[];
      final sub = bridge.onMapTap.listen(taps.add);
      addTearDown(sub.cancel);
      await nativeCallback('somethingElse', <String, dynamic>{'x': 1});
      expect(taps, isEmpty);
    });

    test('dispose stops delivering callbacks', () async {
      final taps = <void>[];
      final sub = bridge.onMapTap.listen(taps.add);
      addTearDown(sub.cancel);
      bridge.dispose();
      await nativeCallback('onMapTap');
      expect(taps, isEmpty);
    });
  });
}

/// A minimal active-PCAP status map (kept local to avoid coupling the bridge
/// test to the widget fixtures).
Map<String, dynamic> activePcapJson() => <String, dynamic>{
  'ok': true,
  'engineId': 'fastlio2',
  'engineName': 'FAST-LIO2',
  'matchLabel': '有效匹配',
  'active': true,
  'busy': false,
  'hasPoints': true,
  'archive': false,
  'sourceKind': 'pcap',
  'sourceName': 'recording.zz',
  'error': '',
  'importProgress': null,
  'telemetry': <String, dynamic>{
    'running': true,
    'tracked': true,
    'stalled': false,
    'error': '',
    'diagnostics': '诊断内容',
    'totalPoints': 1541504,
    'mapPoints': 1541504,
    'matches': 155,
    'milliseconds': 18.2,
    'processed': 155,
    'imuGaps': 0,
    'crcWarnings': 0,
    'previewDropped': 0,
    'session': 3,
    'data': <String, dynamic>{
      'scanSeconds': 18.2,
      'tracked': true,
      'processed': 155,
      'inputDropped': 0,
      'imuGaps': 0,
      'position': <double>[1, 2, 3],
    },
  },
  'metrics': <String, dynamic>{
    'scanSeconds': 18.2,
    'tracked': true,
    'processed': 155,
    'inputDropped': 0,
    'imuGaps': 0,
    'position': <double>[1, 2, 3],
  },
  'replay': <String, dynamic>{
    'rate': 0.25,
    'finished': false,
    'failed': false,
    'elapsedSeconds': 3.2,
    'summary': 'PCAP 0.25× · 回放中 · 3.2 s · 412 包',
  },
  'segment': <String, dynamic>{
    'projectId': 'project-1',
    'projectName': 'A 区设备间巡检',
    'segmentId': 'segment-1',
    'source': 'recording.zz',
    'kind': 'pcap',
    'engine': 'fastlio2',
    'state': 'complete',
    'created': 1770000000000,
    'hasMap': true,
    'hasRaw': true,
    'hasQuality': true,
    'canOpen': false,
    'canRerun': false,
  },
  'trajectory': <String, dynamic>{
    'available': true,
    'count': 155,
    'lastTime': 18.2,
    'status': '轨迹 155 个位姿 · 已记录路程 42.10 m',
  },
  'map': <String, dynamic>{
    'legend': 'Z 高度 · -4.46 ~ 37.91 m · 已载入 1,541,504 / 1,541,504 点',
    'loaded': 1541504,
    'rendered': 1541504,
    'total': 1541504,
    'paused': false,
    'softwareRenderer': true,
  },
  'prefs': <String, dynamic>{
    'replayRate': 0.25,
    'lidar': '192.168.1.100',
    'wifi': true,
  },
  'selectedProjectId': 'project-1',
  'selectedProjectName': 'A 区设备间巡检',
};
