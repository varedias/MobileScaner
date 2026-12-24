import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/models/labels.dart';
import 'package:pointtrail_flutter/models/status.dart';
import 'package:pointtrail_flutter/util/formatters.dart';
import 'package:pointtrail_flutter/util/legend.dart';
import 'package:pointtrail_flutter/util/metrics.dart';
import 'package:pointtrail_flutter/util/validators.dart';

import 'support/fake_point_trail_bridge.dart';

TrailStatus _status(Map<String, dynamic> json) => TrailStatus.fromJson(json);

void main() {
  group('number & rate formatting', () {
    test('formatThousands inserts separators', () {
      expect(formatThousands(0), '0');
      expect(formatThousands(7), '7');
      expect(formatThousands(999), '999');
      expect(formatThousands(1000), '1,000');
      expect(formatThousands(1541504), '1,541,504');
      expect(formatThousands(1234567), '1,234,567');
      expect(formatThousands(-1234), '-1,234');
      expect(formatCount(null), '—');
      expect(formatCount(1541504), '1,541,504');
    });

    test('milliseconds and seconds use one decimal', () {
      expect(formatMilliseconds(18.2), '18.2 ms');
      expect(formatMilliseconds(0), '0.0 ms');
      expect(formatMilliseconds(double.nan), '—');
      expect(formatMilliseconds(double.infinity), '—');
      expect(formatSeconds(18.2), '18.2 s');
      expect(formatSeconds(0), '0.0 s');
      expect(formatSeconds(double.nan), '—');
    });

    test('rate labels', () {
      expect(formatRate(0.25), '0.25×');
      expect(formatRate(1), '1.00×');
      expect(formatRate(10), '10.00×');
      expect(formatRate(0.1), '0.10×');
      expect(formatRateCompact(0.25), '0.25×');
      expect(formatRateCompact(0.5), '0.5×');
      expect(formatRateCompact(1), '1×');
      expect(formatRateCompact(10), '10×');
      expect(formatRateCompact(1.25), '1.25×');
    });

    test('formatCompactDouble trims trailing zeros', () {
      expect(formatCompactDouble(-2), '-2');
      expect(formatCompactDouble(6.0), '6');
      expect(formatCompactDouble(6.5), '6.5');
      expect(formatCompactDouble(0.25), '0.25');
      expect(formatCompactDouble(-0.0), '0');
      expect(formatCompactDouble(double.nan), '—');
    });

    test('local date-time formatting is zero padded', () {
      final t = DateTime(2026, 2, 2, 9, 5, 3);
      expect(formatLocalDateTime(t), '2026-02-02 09:05:03');
      expect(formatLocalDate(t), '2026-02-02 09:05');
      expect(formatTimestamp(0), '—');
      final millis = t.millisecondsSinceEpoch;
      expect(formatTimestamp(millis), '2026-02-02 09:05:03');
    });

    test('parseFiniteNumber validates bounds and finiteness', () {
      expect(parseFiniteNumber('12.5'), 12.5);
      expect(parseFiniteNumber(' -2 '), -2);
      expect(parseFiniteNumber('10000'), 10000);
      expect(parseFiniteNumber('-10000'), -10000);
      expect(parseFiniteNumber('10001'), isNull);
      expect(parseFiniteNumber('NaN'), isNull);
      expect(parseFiniteNumber('Infinity'), isNull);
      expect(parseFiniteNumber('abc'), isNull);
      expect(parseFiniteNumber(''), isNull);
    });
  });

  group('metrics card readings', () {
    test('idle shows em dashes for all three columns', () {
      final m = metricsForStatus(_status(baseStatusJson()));
      expect(m.map((e) => e.label).toList(), <String>['注册点数', '有效匹配', '单帧耗时']);
      expect(m.map((e) => e.value).toList(), <String>['—', '—', '—']);
    });

    test('live replay shows registered points / matches / ms', () {
      final m = metricsForStatus(_status(activePcapStatusJson()));
      expect(m.map((e) => e.label).toList(), <String>['注册点数', '有效匹配', '单帧耗时']);
      expect(m.map((e) => e.value).toList(), <String>[
        '1,541,504',
        '155',
        '18.2 ms',
      ]);
    });

    test('archive shows registered points / valid poses / last valid', () {
      final m = metricsForStatus(_status(archiveStatusJson()));
      expect(m.map((e) => e.label).toList(), <String>['注册点数', '有效位姿', '最近有效']);
      expect(m.map((e) => e.value).toList(), <String>[
        '1,541,504',
        '155',
        '18.2 s',
      ]);
    });

    test('uses the engine matchLabel from status', () {
      final json = activePcapStatusJson();
      json['matchLabel'] = '有效关联';
      final m = metricsForStatus(_status(json));
      expect(m[1].label, '有效关联');
    });

    test('falls back to the engine matchLabel when status has none', () {
      const status = TrailStatus(
        hasPoints: true,
        telemetry: Telemetry(totalPoints: 10, matches: 4, milliseconds: 5.5),
        matchLabel: '',
      );
      final m = metricsForStatus(status, engineMatchLabel: '有效关联');
      expect(m[1].label, '有效关联');
      expect(m[1].value, '4');
    });

    test(
      'missing matches (-1) shows a dash while other columns stay filled',
      () {
        final json = activePcapStatusJson(matches: -1);
        final m = metricsForStatus(_status(json));
        expect(m[0].value, '1,541,504');
        expect(m[1].value, '—');
        expect(m[2].value, '18.2 ms');
      },
    );

    test('registered points come from telemetry.totalPoints', () {
      final json = activePcapStatusJson(totalPoints: 9876543);
      final m = metricsForStatus(_status(json));
      expect(m[0].value, '9,876,543');
    });

    test('archive with unavailable trajectory shows dashes', () {
      final json = archiveStatusJson();
      json['trajectory'] = <String, dynamic>{
        'available': false,
        'count': 0,
        'lastTime': 0,
      };
      final m = metricsForStatus(_status(json));
      expect(m[1].value, '—');
      expect(m[2].value, '—');
      expect(m[0].value, '1,541,504');
    });
  });

  group('session strip', () {
    test('session strip prefers the replay summary', () {
      final active = _status(activePcapStatusJson());
      expect(sessionStripText(active), 'PCAP 0.25× · 回放中 · 3.2 s · 412 包');
    });

    test('session strip composes a summary when replay summary is empty', () {
      final json = activePcapStatusJson();
      (json['replay'] as Map<String, dynamic>)['summary'] = '';
      (json['replay'] as Map<String, dynamic>)['rate'] = 1.5;
      (json['replay'] as Map<String, dynamic>)['elapsedSeconds'] = 4.2;
      final text = sessionStripText(_status(json));
      expect(text, 'PCAP 1.50× · 回放中 · 4.2 s');

      (json['replay'] as Map<String, dynamic>)['finished'] = true;
      expect(sessionStripText(_status(json)), contains('回放结束'));

      (json['replay'] as Map<String, dynamic>)['failed'] = true;
      expect(sessionStripText(_status(json)), contains('回放失败'));
    });

    test('session strip is null when idle', () {
      expect(sessionStripText(_status(baseStatusJson())), isNull);
    });

    test('session strip for non-replay active sessions', () {
      final demoJson = activePcapStatusJson()
        ..['replay'] = null
        ..['sourceKind'] = 'demo'
        ..['sourceName'] = '合成输入';
      expect(sessionStripText(_status(demoJson)), '合成演示 · 合成输入 · 已处理 155 帧');

      final liveJson = activePcapStatusJson()
        ..['replay'] = null
        ..['sourceKind'] = 'live'
        ..['sourceName'] = 'Mid-360 · 192.168.1.100';
      expect(
        sessionStripText(_status(liveJson)),
        '实时采集 · Mid-360 · 192.168.1.100 · 已处理 155 帧',
      );

      final pcapJson = activePcapStatusJson()
        ..['replay'] = null
        ..['sourceKind'] = 'pcap'
        ..['sourceName'] = '';
      expect(sessionStripText(_status(pcapJson)), 'PCAP 回放 · 已处理 155 帧');
    });
  });

  group('validators and labels', () {
    test('isValidIpv4', () {
      expect(isValidIpv4('192.168.1.100'), isTrue);
      expect(isValidIpv4('0.0.0.0'), isTrue);
      expect(isValidIpv4('255.255.255.255'), isTrue);
      expect(isValidIpv4(' 10.0.0.1 '), isTrue);
      expect(isValidIpv4('256.1.1.1'), isFalse);
      expect(isValidIpv4('1.2.3'), isFalse);
      expect(isValidIpv4('1.2.3.4.5'), isFalse);
      expect(isValidIpv4('a.b.c.d'), isFalse);
      expect(isValidIpv4(''), isFalse);
      expect(isValidIpv4('192.168.1.'), isFalse);
    });

    test('lidar IP is required and validated', () {
      expect(validateLidarIp(''), '请输入雷达 IP');
      expect(validateLidarIp('   '), '请输入雷达 IP');
      expect(validateLidarIp('300.1.1.1'), '请输入有效的 IPv4 地址，例如 192.168.1.100');
      expect(validateLidarIp('192.168.1.100'), isNull);
    });

    test('host IP is optional but validated when present', () {
      expect(validateOptionalHostIp(''), isNull);
      expect(validateOptionalHostIp('   '), isNull);
      expect(validateOptionalHostIp('abc'), '请输入有效的 IPv4 地址，或留空自动选择');
      expect(validateOptionalHostIp('192.168.1.23'), isNull);
    });

    test('project name must be 1–80 characters after trimming', () {
      expect(validateProjectName(''), '请输入工程名称');
      expect(validateProjectName('   '), '请输入工程名称');
      expect(validateProjectName(null), '请输入工程名称');
      expect(validateProjectName('A 区设备间巡检'), isNull);
      expect(validateProjectName('x' * 80), isNull);
      expect(validateProjectName('x' * 81), '工程名称不能超过 80 个字符');
      // Spaces around a long name are trimmed before validation.
      expect(validateProjectName('  ${'x' * 80}  '), isNull);
    });

    test('source kind labels', () {
      expect(sourceKindLabel(''), '尚未开始');
      expect(sourceKindLabel(null), '尚未开始');
      expect(sourceKindLabel('pcap'), '本地录包');
      expect(sourceKindLabel('demo'), '合成演示');
      expect(sourceKindLabel('live'), '实时雷达');
      expect(sourceKindLabel('archive'), '工程分段');
      expect(sourceKindLabel('segment'), '工程分段');
      expect(sourceKindLabel('mystery'), 'mystery');
    });

    test('segment state labels mirror the original app', () {
      expect(segmentStateLabel('complete'), '已保存');
      expect(segmentStateLabel('interrupted'), '中断');
      expect(segmentStateLabel('incomplete'), '未生成可用地图');
      expect(segmentStateLabel('failed'), '失败');
      expect(segmentStateLabel('importing'), '导入中');
      expect(segmentStateLabel('recording'), '记录中');
      expect(segmentStateLabel(''), '记录中');
      expect(segmentStateLabel('unknown'), '记录中');
      expect(segmentStateIsWarn('failed'), isTrue);
      expect(segmentStateIsWarn('interrupted'), isTrue);
      expect(segmentStateIsWarn('complete'), isFalse);
      expect(segmentStateIsWarn(null), isFalse);
    });

    test('platform labels', () {
      expect(platformLabel('android'), 'Android');
      expect(platformLabel('iOS'), 'iOS');
      expect(platformLabel('windows'), 'Windows');
      expect(platformLabel(''), '未知平台');
      expect(platformLabel('harmony'), 'harmony');
    });
  });
}
