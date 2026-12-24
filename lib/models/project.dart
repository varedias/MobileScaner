import 'json_utils.dart';
import 'segment.dart';

/// A capture project with its segments.
class ProjectInfo {
  const ProjectInfo({
    required this.id,
    required this.name,
    this.createdMs = 0,
    this.segments = const <SegmentInfo>[],
  });

  final String id;
  final String name;
  final int createdMs;
  final List<SegmentInfo> segments;

  /// Creation time as a local [DateTime].
  DateTime get createdLocal =>
      DateTime.fromMillisecondsSinceEpoch(createdMs, isUtc: false);

  factory ProjectInfo.fromJson(Object? value) {
    final json = jsonMap(value);
    final id = jsonString(json['id']);
    final name = jsonString(json['name']);
    final segments = <SegmentInfo>[];
    for (final raw in jsonList(json['segments'])) {
      final segment = SegmentInfo.fromJson(
        raw,
        fallbackProjectId: id,
        fallbackProjectName: name,
      );
      if (segment.id.isNotEmpty) segments.add(segment);
    }
    segments.sort((a, b) => b.createdMs.compareTo(a.createdMs));
    return ProjectInfo(
      id: id,
      name: name.isNotEmpty ? name : '未命名工程',
      createdMs: jsonInt(json['created']),
      segments: List<SegmentInfo>.unmodifiable(segments),
    );
  }
}

/// Result of the `projects` bridge method.
class ProjectListData {
  const ProjectListData({
    this.selectedProjectId,
    this.projects = const <ProjectInfo>[],
  });

  final String? selectedProjectId;
  final List<ProjectInfo> projects;

  factory ProjectListData.fromJson(Object? value) {
    final json = jsonMap(value);
    final selectedRaw = jsonString(json['selectedProjectId']).trim();
    final projects = <ProjectInfo>[];
    for (final raw in jsonList(json['projects'])) {
      final project = ProjectInfo.fromJson(raw);
      if (project.id.isNotEmpty) projects.add(project);
    }
    projects.sort((a, b) => b.createdMs.compareTo(a.createdMs));
    return ProjectListData(
      selectedProjectId: selectedRaw.isEmpty ? null : selectedRaw,
      projects: List<ProjectInfo>.unmodifiable(projects),
    );
  }
}
