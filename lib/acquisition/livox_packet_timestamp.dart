// Ported from Capture
// (`Mid360_Pcap_Capture/lib/utils/livox_packet_timestamp.dart`).
// Attribution: Capture / zz_capture project. Adapted unchanged for PointTrail's
// self-contained fused acquisition module.
import 'dart:typed_data';

/// Mid-360 UDP 数据包时间戳解析。
///
/// 协议参考（Livox Mid-360 通信协议）：
/// - version: offset 0, 1 byte
/// - length: offset 1, 2 bytes (little-endian)
/// - time_type: offset 11, 1 byte
/// - timestamp: offset 28, 8 bytes (little-endian, unit: ns)
class LivoxPacketTimestamp {
  static const int _minHeaderLength = 36;

  final int timeType;
  final int timestampNanoseconds;

  const LivoxPacketTimestamp({
    required this.timeType,
    required this.timestampNanoseconds,
  });

  int get timestampMicros => timestampNanoseconds ~/ 1000;

  static LivoxPacketTimestamp? tryParse(Uint8List payload) {
    if (payload.length < _minHeaderLength) {
      return null;
    }

    final version = payload[0];
    // 容错处理：不同固件可能出现非 0 版本号。
    if (version > 15) {
      return null;
    }

    final data = ByteData.sublistView(payload);
    final declaredLength = data.getUint16(1, Endian.little);
    // 容错处理：只拒绝明显非法长度，避免误判导致时间戳回退。
    if (declaredLength > 0 && declaredLength < _minHeaderLength) {
      return null;
    }

    final timeType = payload[11];
    // 兼容更多同步模式，避免把合法包误判为无效。
    if (timeType > 15) {
      return null;
    }

    final timestampNs = data.getUint64(28, Endian.little);
    if (timestampNs == 0) {
      return null;
    }

    return LivoxPacketTimestamp(
      timeType: timeType,
      timestampNanoseconds: timestampNs,
    );
  }
}
