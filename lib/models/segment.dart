import 'json_utils.dart';
import 'labels.dart';

/// A saved or in-progress capture segment.
///
/// The same shape is used for `status.segment` (current session) and for the
/// entries nested in `projects[].segments`. The wire key differs: status uses
/// `segmentId`, the project list uses `id` — both are accepted.
class SegmentInfo {
  const SegmentInfo({
    required this.id,
    required this.projectId,
    this.projectName = '',
    this.source = '',
    this.kind = '',
    this.engine = '',
    this.state = '',
    this.stateLabel = '',
    this.createdMs = 0,
    this.hasMap = false,
    this.hasRaw = false,
    this.hasQuality = false,
    this.canOpen = false,
    this.canRerun = false,
    this.current = false,
  });

  final String id;
  final String projectId;
  final String projectName;

  /// Source display name (PCAP filename, "合成输入", or capture description).
  final String source;

  /// `pcap` / `demo` / `live` / `archive`.
  final String kind;

  /// SLAM engine id that produced the segment.
  final String engine;

  /// Raw state value (`complete`, `interrupted`, `incomplete`, `failed`, …).
  final String state;

  /// Optional human label supplied by the native side (`status.segment`).
  final String stateLabel;

  /// Creation time in milliseconds since epoch.
  final int createdMs;

  final bool hasMap;
  final bool hasRaw;
  final bool hasQuality;

  /// Whether the segment can currently be opened for viewing.
  final bool canOpen;

  /// Whether the raw recording is available for a rerun.
  final bool canRerun;

  /// Whether this is the currently selected session segment.
  final bool current;

  /// Chinese state label, preferring the native `stateLabel` when provided.
  String get displayStateLabel {
    final native = stateLabel.trim();
    if (native.isNotEmpty) return native;
    return segmentStateLabel(state);
  }

  /// Whether the state is a warning state (failed / interrupted).
  bool get isWarn => segmentStateIsWarn(state);

  /// Human label for [kind].
  String get kindLabel => sourceKindLabel(kind);

  /// Creation time as a local [DateTime] (may be epoch 0 when absent).
  DateTime get createdLocal =>
      DateTime.fromMillisecondsSinceEpoch(createdMs, isUtc: false);

  /// Whether there is a saved map that can be opened/exported while idle.
  bool get canViewMap => hasMap;

  factory SegmentInfo.fromJson(
    Object? value, {
    String fallbackProjectId = '',
    String fallbackProjectName = '',
    bool currentFallback = false,
  }) {
    final json = jsonMap(value);
    final idCandidates = <String>[
      jsonString(json['segmentId']),
      jsonString(json['id']),
    ];
    final projectIdCandidates = <String>[
      jsonString(json['projectId']),
      fallbackProjectId,
    ];
    final projectNameCandidates = <String>[
      jsonString(json['projectName']),
      fallbackProjectName,
    ];
    String firstNonEmpty(List<String> values) {
      for (final candidate in values) {
        if (candidate.trim().isNotEmpty) return candidate;
      }
      return '';
    }

    return SegmentInfo(
      id: firstNonEmpty(idCandidates),
      projectId: firstNonEmpty(projectIdCandidates),
      projectName: firstNonEmpty(projectNameCandidates),
      source: jsonString(json['source']),
      kind: jsonString(json['kind']),
      engine: jsonString(json['engine']),
      state: jsonString(json['state']),
      stateLabel: jsonString(json['stateLabel']),
      createdMs: jsonInt(json['created']),
      hasMap: jsonBool(json['hasMap']),
      hasRaw: jsonBool(json['hasRaw']),
      hasQuality: jsonBool(json['hasQuality']),
      canOpen: jsonBool(json['canOpen']),
      canRerun: jsonBool(json['canRerun']),
      current: jsonBool(json['current'], fallback: currentFallback),
    );
  }

  /// Returns a copy with the session-only flags filled in from [status].
  SegmentInfo mergeStatusFlags({bool? current, bool? canOpen, bool? canRerun}) {
    return SegmentInfo(
      id: id,
      projectId: projectId,
      projectName: projectName,
      source: source,
      kind: kind,
      engine: engine,
      state: state,
      stateLabel: stateLabel,
      createdMs: createdMs,
      hasMap: hasMap,
      hasRaw: hasRaw,
      hasQuality: hasQuality,
      canOpen: canOpen ?? this.canOpen,
      canRerun: canRerun ?? this.canRerun,
      current: current ?? this.current,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SegmentInfo &&
      other.id == id &&
      other.projectId == projectId &&
      other.projectName == projectName &&
      other.source == source &&
      other.kind == kind &&
      other.engine == engine &&
      other.state == state &&
      other.stateLabel == stateLabel &&
      other.createdMs == createdMs &&
      other.hasMap == hasMap &&
      other.hasRaw == hasRaw &&
      other.hasQuality == hasQuality &&
      other.canOpen == canOpen &&
      other.canRerun == canRerun &&
      other.current == current;

  @override
  int get hashCode => Object.hash(
    id,
    projectId,
    projectName,
    source,
    kind,
    engine,
    state,
    stateLabel,
    createdMs,
    hasMap,
    hasRaw,
    hasQuality,
    canOpen,
    canRerun,
    current,
  );

  @override
  String toString() => 'SegmentInfo($projectId/$id, $displayStateLabel)';
}
