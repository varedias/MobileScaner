import 'json_utils.dart';

/// Result of scanning the LAN for Mid-360 peers (`discover`).
class DiscoverResult {
  const DiscoverResult({this.host = '', this.peers = const <String>[]});

  /// Phone IPv4 address chosen by the native side (may be empty on failure).
  final String host;

  /// Discovered radar IPv4 addresses.
  final List<String> peers;

  bool get isEmpty => peers.isEmpty;

  factory DiscoverResult.fromJson(Object? value) {
    final json = jsonMap(value);
    final peers = <String>[];
    for (final raw in jsonList(json['peers'])) {
      final peer = jsonString(raw).trim();
      if (peer.isNotEmpty && !peers.contains(peer)) peers.add(peer);
    }
    return DiscoverResult(
      host: jsonString(json['host']).trim(),
      peers: List<String>.unmodifiable(peers),
    );
  }
}
