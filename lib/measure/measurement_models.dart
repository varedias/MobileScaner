// In-memory G1 measurement models (v0.36). Pure Dart, no Flutter imports.
//
// Records live only in the PCD viewer page for this session (no sidecar /
// persistence yet, per audit decision: "本轮先只做内存记录").
import 'g1_geometry.dart';
import 'measure_geometry.dart';

/// Measurement tools available in G1.
enum MeasureTool { length, angle, area, volume, section }

/// Volume calculation method.
enum VolumeMethod { obb, heightfield }

/// Heightfield base plane mode.
enum HeightBaseMode { horizontal, threePoint }

/// One completed measurement record shown in the window list / overlay.
///
/// [data] is the typed geometry result:
/// * [MeasureTool.length] → [PointPairMeasurement]
/// * [MeasureTool.angle] → [AngleMeasurement]
/// * [MeasureTool.area] → [AreaMeasurement]
/// * [MeasureTool.volume] → [ObbVolumeResult] or [HeightfieldResult]
/// * [MeasureTool.section] → [SectionMeasurement]
class MeasureRecord {
  const MeasureRecord({
    required this.id,
    required this.tool,
    required this.name,
    required this.value,
    required this.detail,
    required this.data,
  });

  final int id;
  final MeasureTool tool;

  /// e.g. `长度 1`, `角度 1`, `面积 1`, `体积 1`, `截面 1`.
  final String name;

  /// Primary value label, e.g. `5.000 m`, `90.0°`, `12.000 m²`, `1.000 m³`.
  final String value;

  /// Compact secondary detail (method/params/warnings).
  final String detail;

  final Object data;
}

/// Stable prefix / display name for each tool (used by chips and records).
extension MeasureToolLabels on MeasureTool {
  String get label => switch (this) {
    MeasureTool.length => '长度',
    MeasureTool.angle => '角度',
    MeasureTool.area => '面积',
    MeasureTool.volume => '体积',
    MeasureTool.section => '截面',
  };

  String get recordPrefix => label;
}
