import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/models/status.dart';
import 'package:pointtrail_flutter/models/status_label.dart';

import 'support/fake_point_trail_bridge.dart';

TrailStatus _status(Map<String, dynamic> json) => TrailStatus.fromJson(json);

Map<String, dynamic> _idle() => baseStatusJson();

Map<String, dynamic> _active() => activePcapStatusJson();

void main() {
  group('describeStatus precedence (contract order)', () {
    test('importing wins over everything else', () {
      final json = _active();
      json['importProgress'] = '正在读取 · 12.3 / 68.3 MB';
      json['error'] = '不应出现';
      final d = describeStatus(_status(json));
      expect(d.label, '正在导入');
      expect(d.warn, isFalse);
      expect(d.destination, StatusDestination.diagnostics);
    });

    test('status.error → 处理失败 (warn, diagnostics)', () {
      final json = _active()..['error'] = '回放失败：文件损坏';
      final d = describeStatus(_status(json));
      expect(d, const StatusDescriptor(label: '处理失败', warn: true));
      expect(d.destination, StatusDestination.diagnostics);
    });

    test('telemetry.error alone → 处理失败', () {
      final json = _active();
      (json['telemetry'] as Map<String, dynamic>)['error'] = '解码器初始化失败';
      expect(describeStatus(_status(json)).label, '处理失败');
    });

    test('replay.failed alone → 处理失败', () {
      final json = _active();
      (json['replay'] as Map<String, dynamic>)['failed'] = true;
      final d = describeStatus(_status(json));
      expect(d.label, '处理失败');
      expect(d.warn, isTrue);
    });

    test('active + stalled → 数据中断 (warn → quality)', () {
      final json = _active();
      (json['telemetry'] as Map<String, dynamic>)['stalled'] = true;
      final d = describeStatus(_status(json));
      expect(d.label, '数据中断');
      expect(d.warn, isTrue);
      expect(d.destination, StatusDestination.quality);
    });

    test('stalled only matters while active', () {
      final json = _active();
      json['active'] = false;
      (json['telemetry'] as Map<String, dynamic>)['stalled'] = true;
      // Not active → falls through to the stopped/saved branch.
      expect(describeStatus(_status(json)).label, '分段已保存');
    });

    test('untracked with processed frames → 暂未跟踪 while active', () {
      final json = _active();
      (json['telemetry'] as Map<String, dynamic>)['tracked'] = false;
      json['metrics'] = <String, dynamic>{
        'tracked': false,
        'processed': 42,
        'inputDropped': 0,
        'imuGaps': 0,
      };
      json['trajectory'] = <String, dynamic>{'available': false};
      (json['replay'] as Map<String, dynamic>)['finished'] = false;
      final d = describeStatus(_status(json));
      expect(d.label, '暂未跟踪');
      expect(d.warn, isTrue);
      expect(d.destination, StatusDestination.quality);
    });

    test('untracked with processed frames → 末帧未跟踪 while idle', () {
      final json = _active();
      json['active'] = false;
      json['archive'] = false;
      (json['telemetry'] as Map<String, dynamic>)['tracked'] = false;
      json['metrics'] = <String, dynamic>{'tracked': false, 'processed': 42};
      final d = describeStatus(_status(json));
      expect(d.label, '末帧未跟踪');
      expect(d.warn, isTrue);
    });

    test('tracked=false with processed=0 is not "untracked"', () {
      final json = _active();
      json['metrics'] = <String, dynamic>{'tracked': false, 'processed': 0};
      // Active + tracked (top-level telemetry.tracked=true) → 跟踪中.
      expect(describeStatus(_status(json)).label, '跟踪中');
    });

    test('inputDropped → 处理丢弃 N (warn → quality)', () {
      final json = _active();
      json['metrics'] = <String, dynamic>{
        'tracked': true,
        'processed': 10,
        'inputDropped': 7,
        'imuGaps': 0,
      };
      final d = describeStatus(_status(json));
      expect(d.label, '处理丢弃 7');
      expect(d.warn, isTrue);
      expect(d.destination, StatusDestination.quality);
    });

    test('untracked takes precedence over inputDropped', () {
      final json = _active();
      json['metrics'] = <String, dynamic>{
        'tracked': false,
        'processed': 10,
        'inputDropped': 7,
      };
      expect(describeStatus(_status(json)).label, '暂未跟踪');
    });

    test('inactive imuGaps → IMU 间隙 N (warn → quality)', () {
      final json = _idle()
        ..['hasPoints'] = true
        ..['active'] = false
        ..['metrics'] = <String, dynamic>{'tracked': true, 'imuGaps': 9};
      final d = describeStatus(_status(json));
      expect(d.label, 'IMU 间隙 9');
      expect(d.warn, isTrue);
      expect(d.destination, StatusDestination.quality);
    });

    test('imuGaps is ignored while active', () {
      final json = _active();
      json['metrics'] = <String, dynamic>{
        'tracked': true,
        'processed': 10,
        'imuGaps': 9,
      };
      expect(describeStatus(_status(json)).label, '跟踪中');
    });

    test('failed segment → 分段失败 (inactive, warn → quality)', () {
      final json = _idle();
      json['segment'] = segmentJson(
        state: 'failed',
        hasMap: false,
        hasRaw: false,
        hasQuality: false,
      );
      final d = describeStatus(_status(json));
      expect(d.label, '分段失败');
      expect(d.warn, isTrue);
      expect(d.destination, StatusDestination.quality);
    });

    test('interrupted segment → 分段中断', () {
      final json = _idle();
      json['segment'] = segmentJson(state: 'interrupted', hasQuality: false);
      expect(describeStatus(_status(json)).label, '分段中断');
    });

    test('complete segment does not trigger the failed branch', () {
      final json = _idle();
      json['segment'] = segmentJson(state: 'complete');
      expect(describeStatus(_status(json)).label, 'FAST-LIO2');
    });

    test('archive → 工程已打开 (normal)', () {
      final d = describeStatus(_status(archiveStatusJson()));
      expect(d.label, '工程已打开');
      expect(d.warn, isFalse);
      expect(d.destination, StatusDestination.diagnostics);
    });

    test('stopped without a segment → 已停止', () {
      final json = _active();
      json['active'] = false;
      json['replay'] = null;
      json['archive'] = false;
      json['segment'] = null;
      json['metrics'] = <String, dynamic>{'tracked': true};
      final d = describeStatus(_status(json));
      expect(d.label, '已停止');
      expect(d.warn, isFalse);
    });

    test('stopped with a segment → 分段已保存', () {
      final json = _active();
      json['active'] = false;
      json['replay'] = null;
      json['archive'] = false;
      json['metrics'] = <String, dynamic>{'tracked': true};
      final d = describeStatus(_status(json));
      expect(d.label, '分段已保存');
      expect(d.warn, isFalse);
    });

    test('active + tracked demo → 合成演示', () {
      final json = _active();
      json['sourceKind'] = 'demo';
      json['sourceName'] = '合成输入';
      expect(describeStatus(_status(json)).label, '合成演示');
    });

    test('active + tracked live/pcap → 跟踪中', () {
      final json = _active();
      json['sourceKind'] = 'live';
      json['sourceName'] = 'Mid-360 · 192.168.1.100';
      expect(describeStatus(_status(json)).label, '跟踪中');
    });

    test('active without tracking → 初始化中', () {
      final json = _idle()
        ..['active'] = true
        ..['sourceKind'] = 'live';
      final d = describeStatus(_status(json));
      expect(d.label, '初始化中');
      expect(d.warn, isFalse);
    });

    test('idle → engine name', () {
      expect(describeStatus(_status(_idle())).label, 'FAST-LIO2');
    });

    test('idle with blank engine name → 就绪', () {
      final s = TrailStatus.fromJson(_idle());
      const blank = TrailStatus(engineName: '');
      expect(s.engineName, 'FAST-LIO2');
      expect(describeStatus(blank).label, '就绪');
    });
  });

  group('metrics source (status.metrics ?? telemetry.data)', () {
    test('archive warnings come from metrics, not raw telemetry.data', () {
      final json = archiveStatusJson();
      (json['telemetry'] as Map<String, dynamic>)['data'] = <String, dynamic>{
        'tracked': false,
        'processed': 50,
        'inputDropped': 7,
        'imuGaps': 9,
      };
      json['metrics'] = <String, dynamic>{
        'tracked': true,
        'processed': 50,
        'inputDropped': 0,
        'imuGaps': 0,
      };
      final d = describeStatus(_status(json));
      expect(d.label, '工程已打开');
      expect(d.warn, isFalse);
    });

    test('archive saved metrics can raise 处理丢弃 / IMU 间隙 warnings', () {
      final json = archiveStatusJson();
      json['metrics'] = <String, dynamic>{
        'tracked': true,
        'processed': 50,
        'inputDropped': 3,
        'imuGaps': 4,
      };
      expect(describeStatus(_status(json)).label, '处理丢弃 3');

      final json2 = archiveStatusJson();
      json2['active'] = false;
      json2['segment'] = null;
      json2['archive'] = false;
      json2['hasPoints'] = true;
      json2['metrics'] = <String, dynamic>{'tracked': true, 'imuGaps': 4};
      expect(describeStatus(_status(json2)).label, 'IMU 间隙 4');
    });

    test('falls back to telemetry.data when metrics is absent', () {
      final json = _idle()
        ..['hasPoints'] = true
        ..['active'] = false;
      json.remove('metrics');
      (json['telemetry'] as Map<String, dynamic>)['data'] = <String, dynamic>{
        'tracked': true,
        'imuGaps': 2,
      };
      expect(describeStatus(_status(json)).label, 'IMU 间隙 2');
    });

    test('an empty metrics object does not fall back to telemetry.data', () {
      final json = _idle()
        ..['hasPoints'] = true
        ..['active'] = false;
      json['metrics'] = <String, dynamic>{};
      (json['telemetry'] as Map<String, dynamic>)['data'] = <String, dynamic>{
        'tracked': true,
        'imuGaps': 2,
      };
      // Empty metrics means "no counters"; imuGaps is 0 → not a warning.
      expect(describeStatus(_status(json)).label, '已停止');
    });
  });
}
