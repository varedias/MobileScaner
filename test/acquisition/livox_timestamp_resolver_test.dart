// Ported from Capture (`Mid360_Pcap_Capture/test/livox_timestamp_resolver_test.dart`).
// Attribution: Capture / zz_capture project. Imports updated to the fused app's
// `lib/acquisition/` module.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/acquisition/livox_timestamp_resolver.dart';

Uint8List buildLivoxPacket({required int timeType, required int timestampNs}) {
  final payload = Uint8List(36);
  final data = ByteData.sublistView(payload);
  payload[0] = 0;
  payload[11] = timeType;
  data.setUint16(1, 36, Endian.little);
  data.setUint64(28, timestampNs, Endian.little);
  return payload;
}

void main() {
  group('LivoxTimestampResolver', () {
    test('keeps monotonic timestamps after sensor clock lock', () {
      final resolver = LivoxTimestampResolver();
      final ts1 = resolver.resolve(
        buildLivoxPacket(timeType: 4, timestampNs: 1_000_000_000),
      );
      final ts2 = resolver.resolve(
        buildLivoxPacket(timeType: 4, timestampNs: 1_000_001_000),
      );

      expect(ts2, greaterThan(ts1));
    });

    test('does not jump backwards when fallback packet appears', () {
      final resolver = LivoxTimestampResolver();
      final ts1 = resolver.resolve(
        buildLivoxPacket(timeType: 4, timestampNs: 2_000_000_000),
      );

      // 无效包会走回退路径，但仍应保持时间戳连续递增。
      final ts2 = resolver.resolve(Uint8List(8));
      expect(ts2, greaterThan(ts1));

      // 后续再次恢复有效包，也不应回退。
      final ts3 = resolver.resolve(
        buildLivoxPacket(timeType: 4, timestampNs: 2_000_002_000),
      );
      expect(ts3, greaterThan(ts2));
    });

    test('aligns first sensor timestamp after early local fallback', () {
      final resolver = LivoxTimestampResolver();

      final earlyFallback = resolver.resolve(Uint8List(8));
      final firstSensor = resolver.resolve(
        buildLivoxPacket(timeType: 4, timestampNs: 123_000_000),
      );

      expect(firstSensor, greaterThan(earlyFallback));
    });

    test('rejects implausible sensor jump and keeps timeline stable', () {
      final resolver = LivoxTimestampResolver();

      // 先用两帧建立稳定锁定。
      final ts1 = resolver.resolve(
        buildLivoxPacket(timeType: 4, timestampNs: 1_000_000_000),
      );
      final ts2 = resolver.resolve(
        buildLivoxPacket(timeType: 4, timestampNs: 1_001_000_000),
      );
      expect(ts2, greaterThan(ts1));

      // 注入一个异常的大跳变时间戳，解析器应回退而不是直接跟随跳变。
      final spike = resolver.resolve(
        buildLivoxPacket(timeType: 4, timestampNs: 20_000_000_000),
      );
      expect(spike, greaterThan(ts2));
      expect(spike - ts2, lessThan(2 * 1000 * 1000));

      // 后续恢复正常时间戳后，应继续平滑单调前进。
      final ts3 = resolver.resolve(
        buildLivoxPacket(timeType: 4, timestampNs: 1_002_000_000),
      );
      expect(ts3, greaterThan(spike));
      expect(ts3 - spike, lessThan(2 * 1000 * 1000));
    });
  });
}
