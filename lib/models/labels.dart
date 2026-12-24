/// Const label tables shared by the HUD, the project list and diagnostics.
library;

/// Labels for `status.sourceKind` / `segment.kind`.
const Map<String, String> kSourceKindLabels = <String, String>{
  'pcap': '本地录包',
  'demo': '合成演示',
  'live': '实时雷达',
  'archive': '工程分段',
  'segment': '工程分段',
  'project': '工程分段',
};

/// Returns a Chinese label for [kind] (`pcap` / `demo` / `live` / `archive`).
///
/// Unknown non-empty values are returned unchanged so a future source kind is
/// still identifiable; an empty kind means "not started yet".
String sourceKindLabel(String? kind) {
  final value = (kind ?? '').trim();
  if (value.isEmpty) return '尚未开始';
  return kSourceKindLabels[value] ?? value;
}

/// Labels for `segment.state`, mirroring the original Android app.
const Map<String, String> kSegmentStateLabels = <String, String>{
  'complete': '已保存',
  'interrupted': '中断',
  'incomplete': '未生成可用地图',
  'failed': '失败',
  'importing': '导入中',
  'recording': '记录中',
};

/// Returns a Chinese label for a segment state. Unknown values fall back to
/// "记录中" (the original app's default for an in-progress segment).
String segmentStateLabel(String? state) {
  final value = (state ?? '').trim();
  if (value.isEmpty) return '记录中';
  return kSegmentStateLabels[value] ?? '记录中';
}

/// Whether a non-active segment ended in a failed or interrupted state.
bool segmentStateIsWarn(String? state) =>
    state == 'failed' || state == 'interrupted';

/// Human readable platform name for the about page.
String platformLabel(String? platform) {
  switch ((platform ?? '').trim().toLowerCase()) {
    case 'android':
      return 'Android';
    case 'ios':
      return 'iOS';
    case 'web':
      return 'Web';
    case 'windows':
      return 'Windows';
    case 'macos':
      return 'macOS';
    case 'linux':
      return 'Linux';
    case '':
      return '未知平台';
    default:
      return platform!;
  }
}
