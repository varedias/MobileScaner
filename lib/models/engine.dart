import 'json_utils.dart';

/// A selectable SLAM engine advertised by `bootstrap.engines`.
class EngineInfo {
  const EngineInfo({
    required this.id,
    required this.name,
    this.description = '',
    this.matchLabel = '有效匹配',
  });

  final String id;
  final String name;
  final String description;

  /// Label for the "matches" metric column (e.g. "有效匹配" / "有效关联").
  final String matchLabel;

  factory EngineInfo.fromJson(Object? value) {
    final json = jsonMap(value);
    final id = jsonString(json['id']);
    final name = jsonString(json['name']);
    final matchLabel = jsonString(json['matchLabel']);
    return EngineInfo(
      id: id,
      name: name.isNotEmpty ? name : (id.isNotEmpty ? id : 'SLAM 引擎'),
      description: jsonString(json['description']),
      matchLabel: matchLabel.isNotEmpty ? matchLabel : '有效匹配',
    );
  }

  @override
  bool operator ==(Object other) =>
      other is EngineInfo &&
      other.id == id &&
      other.name == name &&
      other.description == description &&
      other.matchLabel == matchLabel;

  @override
  int get hashCode => Object.hash(id, name, description, matchLabel);

  @override
  String toString() => 'EngineInfo($id, $name)';
}

/// Application metadata from `bootstrap.app`.
class AppInfo {
  const AppInfo({
    this.name = '点迹 · PointTrail',
    this.version = '0.12.0',
    this.platform = '',
    this.build = 0,
  });

  final String name;
  final String version;
  final String platform;
  final int build;

  /// Version text for the about page (e.g. `0.12.0 (21)`).
  String get versionLabel => build > 0 ? '$version ($build)' : version;

  factory AppInfo.fromJson(Object? value) {
    final json = jsonMap(value);
    final name = jsonString(json['name']);
    final version = jsonString(json['version']);
    return AppInfo(
      name: name.isNotEmpty ? name : '点迹 · PointTrail',
      version: version.isNotEmpty ? version : '0.12.0',
      platform: jsonString(json['platform']),
      build: jsonInt(json['build']),
    );
  }
}
