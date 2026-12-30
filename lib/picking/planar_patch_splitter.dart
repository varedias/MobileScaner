// Plane-aware refinement of a spatial surface cluster.
//
// The phase-2 grouper is intentionally plane-model-free: it separates depth
// layers and spatially connected components. At a wall/floor corner the two
// surfaces touch in 3D and can therefore fall into one cluster even though
// their normals differ sharply. Measurement plane selection needs each real
// plane as its own switchable option, so this splitter extracts a dominant
// plane, validates that the remainder forms another plane with a clearly
// different normal, and recurses a bounded number of times.
import 'dart:math' as math;

import 'package:vector_math/vector_math_64.dart' as vm;

import 'robust_plane_fit.dart';

/// Splits one spatial point cluster into planar patches when it contains two
/// or more surfaces with clearly different normals.
///
/// Thresholds are derived from the measured point spacing. Parallel slabs are
/// deliberately NOT split here: depth layering / spatial grouping already owns
/// those cases, and splitting them again would create duplicate layers.
class PlanarPatchSplitter {
  const PlanarPatchSplitter({
    this.minSupportPoints = 12,
    this.minSupportFraction = 0.12,
    this.minNormalAngleDegrees = 18.0,
    this.maxSplits = 4,
  }) : assert(minSupportPoints >= 3),
       assert(minSupportFraction >= 0 && minSupportFraction <= 1),
       assert(minNormalAngleDegrees > 0 && minNormalAngleDegrees < 90),
       assert(maxSplits >= 1);

  /// Absolute minimum point count for a plane patch.
  final int minSupportPoints;

  /// Minimum fraction of the original cluster for a plane patch.
  final double minSupportFraction;

  /// A split is accepted only when the two fitted normals differ by at least
  /// this angle. Parallel/noisy patches stay with their original cluster.
  final double minNormalAngleDegrees;

  /// Maximum number of successive splits for one spatial cluster.
  final int maxSplits;

  /// Returns groups of indices into [points]. Every input index appears in
  /// exactly one returned group. A planar or non-splittable cluster returns a
  /// single group.
  List<List<int>> split(
    List<vm.Vector3> points, {
    required double spacingMeters,
  }) {
    final n = points.length;
    if (n == 0) return const <List<int>>[];
    final spacing = spacingMeters.isFinite && spacingMeters > 0
        ? spacingMeters
        : 0.06;
    final minGroup = math.max(
      minSupportPoints,
      (minSupportFraction * n).ceil(),
    );
    if (n < 2 * minGroup) {
      return <List<int>>[List<int>.generate(n, (i) => i)];
    }
    final band = (spacing * 0.75).clamp(0.02, 0.08).toDouble();
    final fitConfig = RobustPlaneFitConfig(
      inlierThresholdMeters: band,
      minInlierCount: 4,
      // The first extraction may be a minority side of a corner; support is
      // checked explicitly below against minGroup.
      minInlierRatio: 0.15,
      maxInlierRmsMeters: band * 1.5,
      maxIterations: 256,
      coverageCellMeters: math.max(spacing, 0.02),
      minCoverageCells: 4,
      minInPlaneStdMeters: math.max(0.01, spacing * 0.25),
    );
    final cosLimit = math.cos(minNormalAngleDegrees * math.pi / 180.0);
    final groups = _splitRecursive(
      points,
      List<int>.generate(n, (i) => i),
      fitConfig: fitConfig,
      minGroup: minGroup,
      cosLimit: cosLimit,
      depth: 0,
    );
    for (final group in groups) {
      group.sort();
    }
    return groups;
  }

  List<List<int>> _splitRecursive(
    List<vm.Vector3> points,
    List<int> indices, {
    required RobustPlaneFitConfig fitConfig,
    required int minGroup,
    required double cosLimit,
    required int depth,
  }) {
    if (depth >= maxSplits || indices.length < 2 * minGroup) {
      return <List<int>>[List<int>.of(indices)];
    }
    final subset = <vm.Vector3>[for (final i in indices) points[i]];
    final first = RobustPlaneFit.fit(subset, config: fitConfig);
    if (!first.success) return <List<int>>[List<int>.of(indices)];
    final firstFit = first.fit!;
    if (firstFit.inlierCount < minGroup) {
      return <List<int>>[List<int>.of(indices)];
    }
    final firstSet = <int>{
      for (final local in firstFit.inlierIndices) indices[local],
    };
    final firstGroup = firstSet.toList()..sort();
    final remainder = <int>[
      for (final i in indices)
        if (!firstSet.contains(i)) i,
    ];
    if (remainder.length < minGroup) {
      return <List<int>>[List<int>.of(indices)];
    }
    final remainderPoints = <vm.Vector3>[for (final i in remainder) points[i]];
    final second = RobustPlaneFit.fit(remainderPoints, config: fitConfig);
    if (!second.success || second.fit!.inlierCount < minGroup) {
      return <List<int>>[List<int>.of(indices)];
    }
    final dot = firstFit.plane.normal.dot(second.fit!.plane.normal).abs();
    if (!dot.isFinite || dot > cosLimit) {
      // Parallel / near-parallel or degenerate normals: keep the original
      // spatially connected cluster (no duplicate parallel surfaces).
      return <List<int>>[List<int>.of(indices)];
    }
    final rest = _splitRecursive(
      points,
      remainder,
      fitConfig: fitConfig,
      minGroup: minGroup,
      cosLimit: cosLimit,
      depth: depth + 1,
    );
    return <List<int>>[firstGroup, ...rest];
  }
}
