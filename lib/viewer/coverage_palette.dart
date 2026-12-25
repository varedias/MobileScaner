import 'coverage_analyzer.dart';

/// Shared colours/labels for the Coverage Heatmap overlay + legend.
class CoveragePalette {
  const CoveragePalette._();

  static const int sufficientArgb = 0xFF35C879; // green: enough evidence
  static const int weakArgb = 0xFFF2C14E; // yellow: observed but weak
  static const int noEvidenceArgb = 0xFFEF5B5B; // red: evaluated area, no data
  static const int unknownArgb = 0xFF94A3B8; // grey: cannot judge

  static int solidArgb(CoverageClass c) {
    switch (c) {
      case CoverageClass.sufficient:
        return sufficientArgb;
      case CoverageClass.weak:
        return weakArgb;
      case CoverageClass.noEvidence:
        return noEvidenceArgb;
      case CoverageClass.unknown:
        return unknownArgb;
    }
  }

  static String label(CoverageClass c) {
    switch (c) {
      case CoverageClass.sufficient:
        return '证据充分';
      case CoverageClass.weak:
        return '覆盖不足';
      case CoverageClass.noEvidence:
        return '无有效点';
      case CoverageClass.unknown:
        return '无法判断';
    }
  }

  static String meaning(CoverageClass c) {
    switch (c) {
      case CoverageClass.sufficient:
        return '局部点云密集、距离较近且有多次经过机会';
      case CoverageClass.weak:
        return '有观测点，但数量/距离/经过次数或邻域支持不足';
      case CoverageClass.noEvidence:
        return '已确认的评估范围内（轨迹可达且邻近已观测点）无有效点，建议复核';
      case CoverageClass.unknown:
        return '缺少重力/轨迹依据，或邻近已观测点但轨迹未覆盖，无法判断';
    }
  }
}
