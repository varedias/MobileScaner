// Ported from Capture (`Mid360_Pcap_Capture/test/livox_packet_timestamp_test.dart`).
// Attribution: Capture / zz_capture project. Imports updated to the fused app's
// `lib/acquisition/` module.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/acquisition/livox_packet_timestamp.dart';

void main() {
  group('LivoxPacketTimestamp', () {
    test('parses time_type and timestamp from Mid-360 header', () {
      final payload = Uint8List(36);
      final data = ByteData.sublistView(payload);
      payload[0] = 1; // 兼容非零版本
      payload[11] = 4; // 兼容更多同步模式
      data.setUint16(1, 36, Endian.little); // length
      data.setUint64(28, 1_234_567_890, Endian.little); // ns

      final parsed = LivoxPacketTimestamp.tryParse(payload);

      expect(parsed, isNotNull);
      expect(parsed!.timeType, 4);
      expect(parsed.timestampNanoseconds, 1_234_567_890);
      expect(parsed.timestampMicros, 1_234_567);
    });

    test('returns null for payload shorter than Livox header', () {
      final payload = Uint8List(20);
      expect(LivoxPacketTimestamp.tryParse(payload), isNull);
    });

    test('returns null when version is clearly invalid', () {
      final payload = Uint8List(36);
      final data = ByteData.sublistView(payload);
      payload[0] = 99;
      payload[11] = 1;
      data.setUint16(1, 36, Endian.little);
      data.setUint64(28, 123, Endian.little);

      expect(LivoxPacketTimestamp.tryParse(payload), isNull);
    });

    test('returns null when time_type is unsupported', () {
      final payload = Uint8List(36);
      final data = ByteData.sublistView(payload);
      payload[0] = 0;
      payload[11] = 99;
      data.setUint16(1, 36, Endian.little);
      data.setUint64(28, 123, Endian.little);

      expect(LivoxPacketTimestamp.tryParse(payload), isNull);
    });

    test('returns null when declared length is too small', () {
      final payload = Uint8List(36);
      final data = ByteData.sublistView(payload);
      payload[0] = 0;
      payload[11] = 0;
      data.setUint16(1, 12, Endian.little);
      data.setUint64(28, 123, Endian.little);

      expect(LivoxPacketTimestamp.tryParse(payload), isNull);
    });

    test('returns null when timestamp is zero', () {
      final payload = Uint8List(36);
      final data = ByteData.sublistView(payload);
      payload[0] = 0;
      payload[11] = 0;
      data.setUint16(1, 36, Endian.little);
      data.setUint64(28, 0, Endian.little);

      expect(LivoxPacketTimestamp.tryParse(payload), isNull);
    });
  });
}
