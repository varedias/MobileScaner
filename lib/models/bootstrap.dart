import 'engine.dart';
import 'json_utils.dart';
import 'prefs.dart';
import 'visual_settings.dart';

/// Result of the `bootstrap` bridge call.
///
/// Also carries the optional automation fields (`autoPcap`, `autoEngine`,
/// `autoRate`) injected by the Android launcher intent for deterministic
/// emulator runs. Normal launches omit them.
class BootstrapData {
  const BootstrapData({
    this.engines = const <EngineInfo>[],
    this.engineId = '',
    this.visual = VisualSettings.defaults,
    this.prefs = const Prefs(),
    this.app = const AppInfo(),
    this.autoPcap,
    this.autoEngine,
    this.autoRate,
    this.cacheDir = '',
    this.filesDir = '',
  });

  final List<EngineInfo> engines;
  final String engineId;
  final VisualSettings visual;
  final Prefs prefs;
  final AppInfo app;

  /// App-private cache directory on Android (for the embedded PCD viewer's
  /// live snapshot file); empty when unavailable / in tests.
  final String cacheDir;

  /// App-private files directory on Android; empty when unavailable.
  final String filesDir;

  /// Absolute PCAP path for automated emulator replay, if launched with one.
  final String? autoPcap;

  /// Engine id requested by automation, if any.
  final String? autoEngine;

  /// Replay rate requested by automation, if any.
  final double? autoRate;

  /// Whether automation asked for an automatic replay after bootstrap.
  bool get hasAutoRun => autoPcap != null && autoPcap!.isNotEmpty;

  /// Looks up an engine by [id]; returns `null` when not advertised.
  EngineInfo? engineById(String? id) {
    if (id == null) return null;
    for (final engine in engines) {
      if (engine.id == id) return engine;
    }
    return null;
  }

  factory BootstrapData.fromJson(Object? value) {
    final json = jsonMap(value);
    final engines = <EngineInfo>[];
    for (final raw in jsonList(json['engines'])) {
      final engine = EngineInfo.fromJson(raw);
      if (engine.id.isNotEmpty) engines.add(engine);
    }
    final autoPcap = jsonString(json['autoPcap']).trim();
    final autoEngine = jsonString(json['autoEngine']).trim();
    final autoRate = jsonDoubleOrNull(json['autoRate']);
    return BootstrapData(
      engines: List<EngineInfo>.unmodifiable(engines),
      engineId: jsonString(json['engineId']),
      visual: VisualSettings.fromJson(json['visual']),
      prefs: Prefs.fromJson(json['prefs']),
      app: AppInfo.fromJson(json['app']),
      autoPcap: autoPcap.isEmpty ? null : autoPcap,
      autoEngine: autoEngine.isEmpty ? null : autoEngine,
      autoRate: autoRate == null ? null : Prefs.clampRate(autoRate),
      cacheDir: jsonString(json['cacheDir']).trim(),
      filesDir: jsonString(json['filesDir']).trim(),
    );
  }
}
