import 'dart:io';

import 'package:vector_math/vector_math_64.dart' as vm;

/// Parser for the native SLAM trajectory CSV.
///
/// Columns written by `SlamPipeline`:
/// `scan_s,tracked,x_m,y_m,z_m,qx,qy,qz,qw,imu_gaps,matches,processing_ms`.
/// Only rows with `tracked == 1` and finite x/y/z are used. Partial trailing
/// lines (file still being written) are ignored; the next read picks them up.
class TrajectoryCsv {
  const TrajectoryCsv._();

  static List<vm.Vector3> parse(String text) {
    final points = <vm.Vector3>[];
    for (final rawLine in text.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final parts = line.split(',');
      if (parts.length < 5) continue;
      final tracked = int.tryParse(parts[1].trim());
      if (tracked != 1) continue;
      final x = double.tryParse(parts[2].trim());
      final y = double.tryParse(parts[3].trim());
      final z = double.tryParse(parts[4].trim());
      if (x == null || y == null || z == null) continue;
      if (!x.isFinite || !y.isFinite || !z.isFinite) continue;
      points.add(vm.Vector3(x, y, z));
    }
    return points;
  }

  /// Reads and parses [path]; returns an empty list when the file does not
  /// exist yet or cannot be read (trajectory display is best-effort).
  static Future<List<vm.Vector3>> readFile(String path) async {
    try {
      final file = File(path);
      if (!await file.exists()) return <vm.Vector3>[];
      return parse(await file.readAsString());
    } catch (_) {
      return <vm.Vector3>[];
    }
  }
}

/// Sidecar trajectory file stored next to a saved map:
/// `ZZ/L_..._H.pcd` → `ZZ/L_..._H_trajectory.csv`.
String trajectorySidecarPathForPcd(String pcdPath) {
  final normalized = pcdPath.replaceAll('\\', '/');
  if (normalized.toLowerCase().endsWith('.pcd')) {
    return '${normalized.substring(0, normalized.length - 4)}_trajectory.csv';
  }
  return '${normalized}_trajectory.csv';
}
