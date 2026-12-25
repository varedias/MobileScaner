import 'dart:io';

import 'package:vector_math/vector_math_64.dart' as vm;

/// One tracked SLAM pose parsed from the trajectory CSV (world/PCD frame).
///
/// 0.25 added optional attitude (`qx..qw`) and gravity columns
/// (`gx_mps2,gy_mps2,gz_mps2`). Old CSV files that only contain the original
/// 12 columns still parse: orientation/gravity are null and callers fall back
/// to the legacy free/position-follow behaviour.
class TrajectoryPose {
  const TrajectoryPose({
    required this.time,
    required this.position,
    this.orientation,
    this.gravityWorld,
  });

  /// `scan_s` — scan end time in seconds.
  final double time;

  /// World/PCD position, metres.
  final vm.Vector3 position;

  /// Body(IMU) → world attitude; null for old/new-invalid CSV rows.
  final vm.Quaternion? orientation;

  /// World gravity acceleration vector, m/s², pointing down; null when absent.
  final vm.Vector3? gravityWorld;

  bool get hasOrientation => orientation != null;
  bool get hasGravity => gravityWorld != null;

  /// Full device pose usable by the IMU pose camera (attitude + gravity).
  bool get hasDevicePose => orientation != null && gravityWorld != null;
}

/// Parser for the native SLAM trajectory CSV.
///
/// Columns written by `SlamPipeline`:
/// `scan_s,tracked,x_m,y_m,z_m,qx,qy,qz,qw,imu_gaps,matches,processing_ms`
/// and, since 0.25, appended `gx_mps2,gy_mps2,gz_mps2`.
/// Only rows with `tracked == 1` and finite x/y/z are used. Partial trailing
/// lines (file still being written) are ignored; the next read picks them up.
class TrajectoryCsv {
  const TrajectoryCsv._();

  static List<vm.Vector3> parse(String text) {
    final points = <vm.Vector3>[];
    for (final pose in parsePoses(text)) {
      points.add(pose.position);
    }
    return points;
  }

  /// Parses tracked rows into full pose records (position + optional attitude
  /// + optional gravity). Never throws on old/short/malformed rows — those
  /// simply yield no orientation/gravity (backward compatible).
  static List<TrajectoryPose> parsePoses(String text) {
    final poses = <TrajectoryPose>[];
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
      final time = double.tryParse(parts[0].trim()) ?? 0.0;

      vm.Quaternion? orientation;
      if (parts.length >= 9) {
        final qx = double.tryParse(parts[5].trim());
        final qy = double.tryParse(parts[6].trim());
        final qz = double.tryParse(parts[7].trim());
        final qw = double.tryParse(parts[8].trim());
        if (qx != null &&
            qy != null &&
            qz != null &&
            qw != null &&
            qx.isFinite &&
            qy.isFinite &&
            qz.isFinite &&
            qw.isFinite) {
          final q = vm.Quaternion(qx, qy, qz, qw);
          if (q.length2 > 0.25) orientation = q.normalized();
        }
      }

      vm.Vector3? gravity;
      if (parts.length >= 15) {
        final gx = double.tryParse(parts[12].trim());
        final gy = double.tryParse(parts[13].trim());
        final gz = double.tryParse(parts[14].trim());
        if (gx != null &&
            gy != null &&
            gz != null &&
            gx.isFinite &&
            gy.isFinite &&
            gz.isFinite) {
          final g = vm.Vector3(gx, gy, gz);
          if (g.length > 0.5 && g.length < 50.0) gravity = g;
        }
      }

      poses.add(
        TrajectoryPose(
          time: time.isFinite ? time : 0.0,
          position: vm.Vector3(x, y, z),
          orientation: orientation,
          gravityWorld: gravity,
        ),
      );
    }
    return poses;
  }

  /// Last tracked row that carries a complete device pose (attitude + gravity).
  static TrajectoryPose? lastDevicePose(List<TrajectoryPose> poses) {
    for (var i = poses.length - 1; i >= 0; i--) {
      if (poses[i].hasDevicePose) return poses[i];
    }
    return null;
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

  /// Full-pose variant of [readFile] (0.25); empty on missing/unreadable file.
  static Future<List<TrajectoryPose>> readPosesFile(String path) async {
    try {
      final file = File(path);
      if (!await file.exists()) return <TrajectoryPose>[];
      return parsePoses(await file.readAsString());
    } catch (_) {
      return <TrajectoryPose>[];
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
