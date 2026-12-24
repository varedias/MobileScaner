import 'json_utils.dart';

/// User preferences mirrored from the bridge (`prefs`).
class Prefs {
  const Prefs({
    this.replayRate = 0.25,
    this.lidar = '192.168.1.100',
    this.wifi = true,
  });

  /// Default radar IP shown when the native prefs are missing.
  static const String defaultLidarIp = '192.168.1.100';

  /// Default replay rate.
  static const double defaultReplayRate = 0.25;

  /// Allowed replay-rate bounds from the contract.
  static const double minReplayRate = 0.10;
  static const double maxReplayRate = 10.00;

  /// PCAP replay speed (0.10–10.00).
  final double replayRate;

  /// Last used Mid-360 IPv4 address.
  final String lidar;

  /// Whether discovery / live capture uses Wi‑Fi (false = Ethernet).
  final bool wifi;

  /// Clamps [value] into the supported replay-rate range.
  static double clampRate(double value) {
    if (!value.isFinite) return defaultReplayRate;
    if (value < minReplayRate) return minReplayRate;
    if (value > maxReplayRate) return maxReplayRate;
    return value;
  }

  factory Prefs.fromJson(Object? value) {
    final json = jsonMap(value);
    final rateRaw = jsonDoubleOrNull(json['replayRate']);
    final lidar = jsonString(json['lidar']).trim();
    return Prefs(
      replayRate: clampRate(rateRaw ?? defaultReplayRate),
      lidar: lidar.isNotEmpty ? lidar : defaultLidarIp,
      wifi: jsonBool(json['wifi'], fallback: true),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'replayRate': replayRate,
    'lidar': lidar,
    'wifi': wifi,
  };

  Prefs copyWith({double? replayRate, String? lidar, bool? wifi}) => Prefs(
    replayRate: clampRate(replayRate ?? this.replayRate),
    lidar: lidar ?? this.lidar,
    wifi: wifi ?? this.wifi,
  );

  @override
  bool operator ==(Object other) =>
      other is Prefs &&
      other.replayRate == replayRate &&
      other.lidar == lidar &&
      other.wifi == wifi;

  @override
  int get hashCode => Object.hash(replayRate, lidar, wifi);

  @override
  String toString() => 'Prefs(${toJson()})';
}
