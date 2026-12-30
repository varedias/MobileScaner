// Deterministic, robust local plane fitting for surface locking.
//
// The earlier lock path performed one ordinary least-squares PCA over every
// member of the selected depth/spatial group. A single adjacent wall, edge or
// rough point could therefore tilt the plane beyond the lock RMS gate. This
// module fits the dominant local plane with deterministic RANSAC (fixed seed,
// no wall-clock/random state), then refits PCA using inliers only.
import 'dart:math' as math;

import 'package:vector_math/vector_math_64.dart' as vm;

import 'surface_model.dart';

enum RobustPlaneFitFailure {
  insufficientPoints,
  degenerateSamples,
  noConsensus,
  lowInlierRatio,
  lowCoverage,
  highResidual,
}

extension RobustPlaneFitFailureLabels on RobustPlaneFitFailure {
  String get label => switch (this) {
    RobustPlaneFitFailure.insufficientPoints => '有效点不足',
    RobustPlaneFitFailure.degenerateSamples => '点集退化',
    RobustPlaneFitFailure.noConsensus => '未找到一致平面',
    RobustPlaneFitFailure.lowInlierRatio => '平面内点比例不足',
    RobustPlaneFitFailure.lowCoverage => '平面覆盖范围不足',
    RobustPlaneFitFailure.highResidual => '平面拟合残差过大',
  };
}

/// Confidence grade of a locked plane. The geometry is always fitted from the
/// tightest (core) band; grading records how much of the local neighborhood
/// agrees with that plane once the band is widened for rougher ground.
enum PlaneFitQuality { high, medium, low }

extension PlaneFitQualityLabels on PlaneFitQuality {
  /// Compact grade shown in the measurement HUD.
  String get label => switch (this) {
    PlaneFitQuality.high => '高',
    PlaneFitQuality.medium => '中',
    PlaneFitQuality.low => '低',
  };

  String get description => switch (this) {
    PlaneFitQuality.high => '高精度',
    PlaneFitQuality.medium => '中等',
    PlaneFitQuality.low => '粗略',
  };
}

/// One acceptance tier for [RobustPlaneFit.fitGraded]. [inlierThresholdMeters]
/// is the half-width of the plane band, [minInlierRatio] the required share of
/// all local points inside that band, and [maxInlierRmsMeters] the RMS ceiling
/// of the accepted band.
class RobustPlaneFitTier {
  const RobustPlaneFitTier({
    required this.quality,
    required this.inlierThresholdMeters,
    required this.minInlierRatio,
    required this.maxInlierRmsMeters,
  }) : assert(inlierThresholdMeters > 0),
       assert(minInlierRatio > 0 && minInlierRatio <= 1),
       assert(maxInlierRmsMeters > 0);

  final PlaneFitQuality quality;
  final double inlierThresholdMeters;
  final double minInlierRatio;
  final double maxInlierRmsMeters;
}

/// Default grading policy (engineering defaults calibrated on the 1 GB
/// long-recording ground patches): the tolerance widens 3 → 5 → 8 cm while a
/// clear majority of the local neighborhood must still agree (60% / 55% / 55%)
/// and the RMS ceiling stays bounded (3 / 4 / 5 cm). This lets rough ground
/// lock with an explicit lower grade without turning isolated noise or a 50/50
/// two-plane mix into a lockable surface.
const List<RobustPlaneFitTier> kRobustPlaneFitTiers = <RobustPlaneFitTier>[
  RobustPlaneFitTier(
    quality: PlaneFitQuality.high,
    inlierThresholdMeters: 0.03,
    minInlierRatio: 0.60,
    maxInlierRmsMeters: 0.03,
  ),
  RobustPlaneFitTier(
    quality: PlaneFitQuality.medium,
    inlierThresholdMeters: 0.05,
    minInlierRatio: 0.55,
    maxInlierRmsMeters: 0.04,
  ),
  RobustPlaneFitTier(
    quality: PlaneFitQuality.low,
    inlierThresholdMeters: 0.08,
    minInlierRatio: 0.55,
    maxInlierRmsMeters: 0.05,
  ),
];

class RobustPlaneFitConfig {
  const RobustPlaneFitConfig({
    this.inlierThresholdMeters = 0.03,
    this.seedToleranceMeters = 0.12,
    this.minInlierCount = 4,
    this.minInlierRatio = 0.60,
    this.maxInlierRmsMeters = 0.03,
    this.maxIterations = 768,
    this.coverageCellMeters = 0.10,
    this.minCoverageCells = 4,
    this.minInPlaneStdMeters = 0.015,
  }) : assert(inlierThresholdMeters > 0),
       assert(seedToleranceMeters >= 0),
       assert(minInlierCount >= 3),
       assert(minInlierRatio > 0 && minInlierRatio <= 1),
       assert(maxInlierRmsMeters > 0),
       assert(maxIterations > 0),
       assert(coverageCellMeters > 0),
       assert(minCoverageCells >= 1),
       assert(minInPlaneStdMeters >= 0);

  /// Maximum point-to-plane distance that still counts as an inlier.
  final double inlierThresholdMeters;

  /// A hypothesis must also pass within this distance of the lock seed. This
  /// keeps a larger background wall inside the local patch from winning while
  /// still tolerating a small noisy/edge anchor point.
  final double seedToleranceMeters;

  final int minInlierCount;
  final double minInlierRatio;
  final double maxInlierRmsMeters;
  final int maxIterations;

  /// Board coverage in the fitted plane is counted with occupied cells; this
  /// prevents a dense clump of points from masquerading as a broad surface.
  final double coverageCellMeters;
  final int minCoverageCells;
  final double minInPlaneStdMeters;
}

class RobustPlaneFitResult {
  const RobustPlaneFitResult({
    required this.plane,
    required this.centroid,
    required this.inlierIndices,
    required this.inputCount,
    required this.inlierCount,
    required this.inlierRatio,
    required this.rmsMeters,
    required this.p95ResidualMeters,
    required this.maxResidualMeters,
    required this.coverageCells,
    required this.inPlaneStdMinMeters,
    required this.inPlaneStdMaxMeters,
    required this.iterations,
    required this.thresholdMeters,
    this.quality,
  });

  final PlaneModel plane;
  final vm.Vector3 centroid;

  /// Indices into the finite input points passed to [RobustPlaneFit.fit].
  final List<int> inlierIndices;
  final int inputCount;
  final int inlierCount;
  final double inlierRatio;
  final double rmsMeters;
  final double p95ResidualMeters;
  final double maxResidualMeters;
  final int coverageCells;
  final double inPlaneStdMinMeters;
  final double inPlaneStdMaxMeters;
  final int iterations;
  final double thresholdMeters;

  /// Set only by [RobustPlaneFit.fitGraded]; null for the strict single-band
  /// [RobustPlaneFit.fit] path.
  final PlaneFitQuality? quality;
}

class RobustPlaneFitOutcome {
  const RobustPlaneFitOutcome.success(RobustPlaneFitResult this.fit)
    : failure = null,
      detail = null;

  const RobustPlaneFitOutcome.failure(this.failure, this.detail) : fit = null;

  final RobustPlaneFitResult? fit;
  final RobustPlaneFitFailure? failure;
  final String? detail;

  bool get success => fit != null;
}

class RobustPlaneFit {
  const RobustPlaneFit._();

  static RobustPlaneFitOutcome fit(
    List<vm.Vector3> points, {
    RobustPlaneFitConfig config = const RobustPlaneFitConfig(),
    vm.Vector3? requiredPoint,
    PlaneFitQuality? quality,
  }) {
    final valid = <vm.Vector3>[];
    final originalIndices = <int>[];
    for (var i = 0; i < points.length; i++) {
      final p = points[i];
      if (!_finite(p)) continue;
      valid.add(p);
      originalIndices.add(i);
    }
    final n = valid.length;
    if (n < config.minInlierCount || n < 3) {
      return RobustPlaneFitOutcome.failure(
        RobustPlaneFitFailure.insufficientPoints,
        '有效点 $n < ${math.max(3, config.minInlierCount)}',
      );
    }
    final seed = requiredPoint != null && _finite(requiredPoint)
        ? requiredPoint
        : null;

    final rng = _DeterministicRng(0x51A7E);
    vm.Vector3? bestNormal;
    var bestOffset = 0.0;
    var bestScore = -1.0;
    var bestCount = 0;
    var bestSum2 = double.infinity;
    var iterations = 0;
    var degenerateSamples = 0;

    for (var it = 0; it < config.maxIterations; it++) {
      iterations++;
      final i = rng.next() % n;
      final j = rng.next() % n;
      final k = rng.next() % n;
      if (i == j || j == k || i == k) continue;
      final a = valid[i], b = valid[j], c = valid[k];
      final ab = b - a;
      final ac = c - a;
      final cross = ab.cross(ac);
      if (!_finite(cross) || cross.length2 < 1e-12) {
        degenerateSamples++;
        continue;
      }
      final normal = cross.normalized();
      final offset = -normal.dot(a);
      if (seed != null &&
          (normal.dot(seed) + offset).abs() > config.seedToleranceMeters) {
        continue;
      }
      final (u, v) = _basis(normal);
      final cells = <int>{};
      var count = 0;
      var sum2 = 0.0;
      final cell = config.coverageCellMeters;
      for (final p in valid) {
        final delta = p - a;
        final d = normal.dot(delta);
        if (d.abs() > config.inlierThresholdMeters) continue;
        count++;
        sum2 += d * d;
        final cx = (delta.dot(u) / cell).floor();
        final cy = (delta.dot(v) / cell).floor();
        cells.add((cx + 100000) * 200000 + (cy + 100000));
      }
      if (count < config.minInlierCount) continue;
      // Both support and spatial coverage matter: a dense clump in one cell
      // must not beat a broad, coherent plane.
      final score = count * (1.0 + cells.length);
      if (score > bestScore ||
          (score == bestScore && sum2 / count < bestSum2 / bestCount)) {
        bestScore = score;
        bestCount = count;
        bestSum2 = sum2;
        bestNormal = normal;
        bestOffset = offset;
      }
      if (count == n) break;
    }

    if (bestNormal == null) {
      return RobustPlaneFitOutcome.failure(
        degenerateSamples == iterations
            ? RobustPlaneFitFailure.degenerateSamples
            : RobustPlaneFitFailure.noConsensus,
        '未找到覆盖足够的平面假设（样本 $n，degenerate=$degenerateSamples）',
      );
    }

    // Collect best-plane inliers, then refine with PCA/least squares on those
    // inliers only. Repeat classification once to avoid a fixed random subset.
    List<int> inliers = <int>[
      for (var i = 0; i < n; i++)
        if ((bestNormal.dot(valid[i]) + bestOffset).abs() <=
            config.inlierThresholdMeters + 1e-12)
          i,
    ];
    _PcaPlane? refined;
    for (var round = 0; round < 3; round++) {
      if (inliers.length < config.minInlierCount) break;
      refined = _pcaPlane(valid, inliers);
      if (refined == null) break;
      final next = <int>[
        for (var i = 0; i < n; i++)
          if ((valid[i] - refined.centroid).dot(refined.normal).abs() <=
              config.inlierThresholdMeters + 1e-12)
            i,
      ];
      if (next.length < config.minInlierCount) {
        inliers = next;
        break;
      }
      if (_sameIndices(inliers, next)) {
        inliers = next;
        break;
      }
      inliers = next;
    }
    refined ??= inliers.length >= 3 ? _pcaPlane(valid, inliers) : null;
    if (refined == null || inliers.length < config.minInlierCount) {
      return const RobustPlaneFitOutcome.failure(
        RobustPlaneFitFailure.noConsensus,
        '内点数量回退到阈值以下，无法拟合平面',
      );
    }
    inliers.sort();
    final inlierRatio = inliers.length / n;
    if (inlierRatio < config.minInlierRatio) {
      return RobustPlaneFitOutcome.failure(
        RobustPlaneFitFailure.lowInlierRatio,
        '${inliers.length}/$n = ${_fmt(inlierRatio * 100, 1)}% < '
        '${_fmt(config.minInlierRatio * 100, 1)}%',
      );
    }

    final residuals = <double>[];
    final (u, v) = _basis(refined.normal);
    final cells = <int>{};
    final cell = config.coverageCellMeters;
    var sumU = 0.0, sumV = 0.0, sumUU = 0.0, sumUV = 0.0, sumVV = 0.0;
    for (final i in inliers) {
      final p = valid[i];
      final delta = p - refined.centroid;
      residuals.add(refined.normal.dot(delta).abs());
      final x = delta.dot(u), y = delta.dot(v);
      sumU += x;
      sumV += y;
      sumUU += x * x;
      sumUV += x * y;
      sumVV += y * y;
      final cx = (x / cell).floor();
      final cy = (y / cell).floor();
      cells.add((cx + 100000) * 200000 + (cy + 100000));
    }
    final m = inliers.length;
    final muU = sumU / m, muV = sumV / m;
    final varU = math.max(0.0, sumUU / m - muU * muU);
    final varV = math.max(0.0, sumVV / m - muV * muV);
    final cov = sumUV / m - muU * muV;
    final trace = varU + varV;
    final det = varU * varV - cov * cov;
    final disc = math.sqrt(math.max(0.0, trace * trace / 4 - det));
    final stdMin = math.sqrt(math.max(0.0, trace / 2 - disc));
    final stdMax = math.sqrt(math.max(0.0, trace / 2 + disc));
    if (stdMin < config.minInPlaneStdMeters - 1e-12) {
      return RobustPlaneFitOutcome.failure(
        RobustPlaneFitFailure.lowCoverage,
        '面内最小展布 ${_fmt(stdMin)} m < ${_fmt(config.minInPlaneStdMeters)} m',
      );
    }
    if (cells.length < config.minCoverageCells) {
      return RobustPlaneFitOutcome.failure(
        RobustPlaneFitFailure.lowCoverage,
        '覆盖格 ${cells.length} < ${config.minCoverageCells}',
      );
    }
    residuals.sort();
    final p95 = residuals[math.max(0, (0.95 * m).ceil() - 1)];
    final rms = math.sqrt(
      residuals.fold<double>(0.0, (sum, value) => sum + value * value) / m,
    );
    if (rms > config.maxInlierRmsMeters + 1e-12) {
      return RobustPlaneFitOutcome.failure(
        RobustPlaneFitFailure.highResidual,
        '内点 RMS ${_fmt(rms)} m > ${_fmt(config.maxInlierRmsMeters)} m',
      );
    }

    return RobustPlaneFitOutcome.success(
      RobustPlaneFitResult(
        plane: PlaneModel(
          pointOnPlane: vm.Vector3.copy(refined.centroid),
          normal: vm.Vector3.copy(refined.normal),
        ),
        centroid: vm.Vector3.copy(refined.centroid),
        inlierIndices: List<int>.unmodifiable(<int>[
          for (final i in inliers) originalIndices[i],
        ]),
        inputCount: n,
        inlierCount: inliers.length,
        inlierRatio: inlierRatio,
        rmsMeters: rms,
        p95ResidualMeters: p95,
        maxResidualMeters: residuals.last,
        coverageCells: cells.length,
        inPlaneStdMinMeters: stdMin,
        inPlaneStdMaxMeters: stdMax,
        iterations: iterations,
        thresholdMeters: config.inlierThresholdMeters,
        quality: quality,
      ),
    );
  }

  /// Fits the plane once from the tightest tier's core points, then grades the
  /// result against [tiers] from highest to lowest quality. The returned plane
  /// (and centroid) always comes from that core fit; only the accepted inlier
  /// snapshot, statistics and [PlaneFitQuality] follow the passing tier.
  ///
  /// This is the production lock path. It still returns null/failure when even
  /// the loosest tier has too few consistent points, too much RMS, degenerate
  /// coverage, or no consensus. [RobustPlaneFit.fit] keeps the strict
  /// single-band behavior for existing callers/tests.
  static RobustPlaneFitOutcome fitGraded(
    List<vm.Vector3> points, {
    RobustPlaneFitConfig config = const RobustPlaneFitConfig(),
    vm.Vector3? requiredPoint,
    List<RobustPlaneFitTier> tiers = kRobustPlaneFitTiers,
  }) {
    if (tiers.isEmpty) {
      return const RobustPlaneFitOutcome.failure(
        RobustPlaneFitFailure.noConsensus,
        '未配置平面拟合质量分档',
      );
    }
    var coreTier = tiers.first;
    for (final tier in tiers) {
      if (tier.inlierThresholdMeters < coreTier.inlierThresholdMeters) {
        coreTier = tier;
      }
    }
    // Locate the dominant plane with the loosest acceptance gates so a rough
    // but real surface reaches grading. Coverage/spread are checked below for
    // each tier's actual inlier set.
    final coreOutcome = fit(
      points,
      requiredPoint: requiredPoint,
      config: RobustPlaneFitConfig(
        inlierThresholdMeters: coreTier.inlierThresholdMeters,
        seedToleranceMeters: config.seedToleranceMeters,
        minInlierCount: config.minInlierCount,
        minInlierRatio: 0.01,
        maxInlierRmsMeters: coreTier.inlierThresholdMeters,
        maxIterations: config.maxIterations,
        coverageCellMeters: config.coverageCellMeters,
        minCoverageCells: 1,
        minInPlaneStdMeters: 0,
      ),
    );
    final core = coreOutcome.fit;
    if (!coreOutcome.success || core == null) return coreOutcome;

    final finite = <vm.Vector3>[];
    final originalIndices = <int>[];
    for (var i = 0; i < points.length; i++) {
      if (!_finite(points[i])) continue;
      finite.add(points[i]);
      originalIndices.add(i);
    }
    final n = finite.length;
    final normal = core.plane.normal;
    final centroid = core.centroid;
    final (u, v) = _basis(normal);
    final cell = config.coverageCellMeters;
    final notes = <String>[];
    RobustPlaneFitFailure? lastFailure;

    for (final tier in tiers) {
      final band = tier.inlierThresholdMeters;
      final residuals = <double>[];
      final finiteIndices = <int>[];
      for (var i = 0; i < n; i++) {
        final d = (finite[i] - centroid).dot(normal).abs();
        if (d <= band + 1e-12) {
          finiteIndices.add(i);
          residuals.add(d);
        }
      }
      final count = finiteIndices.length;
      final ratio = n == 0 ? 0.0 : count / n;
      final bandCm = _fmt(band * 100, 1);
      if (count < config.minInlierCount ||
          ratio < tier.minInlierRatio - 1e-12) {
        lastFailure = RobustPlaneFitFailure.lowInlierRatio;
        notes.add(
          '$bandCm cm 内 ${_fmt(ratio * 100, 1)}% < '
          '${_fmt(tier.minInlierRatio * 100, 1)}%',
        );
        continue;
      }

      residuals.sort();
      final rms = math.sqrt(
        residuals.fold<double>(0.0, (sum, value) => sum + value * value) /
            count,
      );
      if (rms > tier.maxInlierRmsMeters + 1e-12) {
        lastFailure = RobustPlaneFitFailure.highResidual;
        notes.add(
          '$bandCm cm 内 RMS ${_fmt(rms)} m > '
          '${_fmt(tier.maxInlierRmsMeters)} m',
        );
        continue;
      }

      final cells = <int>{};
      var sumU = 0.0, sumV = 0.0, sumUU = 0.0, sumUV = 0.0, sumVV = 0.0;
      for (final i in finiteIndices) {
        final delta = finite[i] - centroid;
        final x = delta.dot(u), y = delta.dot(v);
        sumU += x;
        sumV += y;
        sumUU += x * x;
        sumUV += x * y;
        sumVV += y * y;
        final cx = (x / cell).floor();
        final cy = (y / cell).floor();
        cells.add((cx + 100000) * 200000 + (cy + 100000));
      }
      final muU = sumU / count, muV = sumV / count;
      final varU = math.max(0.0, sumUU / count - muU * muU);
      final varV = math.max(0.0, sumVV / count - muV * muV);
      final cov = sumUV / count - muU * muV;
      final trace = varU + varV;
      final det = varU * varV - cov * cov;
      final disc = math.sqrt(math.max(0.0, trace * trace / 4 - det));
      final stdMin = math.sqrt(math.max(0.0, trace / 2 - disc));
      final stdMax = math.sqrt(math.max(0.0, trace / 2 + disc));
      if (stdMin < config.minInPlaneStdMeters - 1e-12) {
        lastFailure = RobustPlaneFitFailure.lowCoverage;
        notes.add('$bandCm cm 内面内展布 ${_fmt(stdMin)} m 过小');
        continue;
      }
      if (cells.length < config.minCoverageCells) {
        lastFailure = RobustPlaneFitFailure.lowCoverage;
        notes.add(
          '$bandCm cm 内覆盖格 ${cells.length} < ${config.minCoverageCells}',
        );
        continue;
      }

      return RobustPlaneFitOutcome.success(
        RobustPlaneFitResult(
          plane: PlaneModel(
            pointOnPlane: vm.Vector3.copy(centroid),
            normal: vm.Vector3.copy(normal),
          ),
          centroid: vm.Vector3.copy(centroid),
          inlierIndices: List<int>.unmodifiable(<int>[
            for (final i in finiteIndices) originalIndices[i],
          ]),
          inputCount: n,
          inlierCount: count,
          inlierRatio: ratio,
          rmsMeters: rms,
          p95ResidualMeters: residuals[math.max(0, (0.95 * count).ceil() - 1)],
          maxResidualMeters: residuals.last,
          coverageCells: cells.length,
          inPlaneStdMinMeters: stdMin,
          inPlaneStdMaxMeters: stdMax,
          iterations: core.iterations,
          thresholdMeters: band,
          quality: tier.quality,
        ),
      );
    }

    return RobustPlaneFitOutcome.failure(
      lastFailure ?? RobustPlaneFitFailure.lowInlierRatio,
      notes.isEmpty ? '所有质量档均未通过' : notes.join('；'),
    );
  }

  /// Forced-quality fit used by the manual precision selector. Unlike
  /// [fitGraded], this runs the whole RANSAC/PCA fit with exactly [quality]'s
  /// band and acceptance thresholds and labels the result with that quality —
  /// it never upgrades clean data to a higher grade or falls back to a lower
  /// one when [quality] fails. Seeded selection, coverage and spread gates
  /// come from [config]; band/ratio/RMS come from the matching [tiers] entry.
  static RobustPlaneFitOutcome fitForQuality(
    List<vm.Vector3> points, {
    required PlaneFitQuality quality,
    RobustPlaneFitConfig config = const RobustPlaneFitConfig(),
    vm.Vector3? requiredPoint,
    List<RobustPlaneFitTier> tiers = kRobustPlaneFitTiers,
  }) {
    RobustPlaneFitTier? tier;
    for (final candidate in tiers) {
      if (candidate.quality == quality) {
        tier = candidate;
        break;
      }
    }
    if (tier == null) {
      return RobustPlaneFitOutcome.failure(
        RobustPlaneFitFailure.noConsensus,
        '未配置平面拟合质量档：${quality.label}',
      );
    }
    return fit(
      points,
      requiredPoint: requiredPoint,
      quality: tier.quality,
      config: RobustPlaneFitConfig(
        inlierThresholdMeters: tier.inlierThresholdMeters,
        seedToleranceMeters: config.seedToleranceMeters,
        minInlierCount: config.minInlierCount,
        minInlierRatio: tier.minInlierRatio,
        maxInlierRmsMeters: tier.maxInlierRmsMeters,
        maxIterations: config.maxIterations,
        coverageCellMeters: config.coverageCellMeters,
        minCoverageCells: config.minCoverageCells,
        minInPlaneStdMeters: config.minInPlaneStdMeters,
      ),
    );
  }
}

class _DeterministicRng {
  _DeterministicRng(int seed) : _state = seed & 0x7fffffff;
  int _state;
  int next() {
    _state = (1103515245 * _state + 12345) & 0x7fffffff;
    return _state;
  }
}

class _PcaPlane {
  const _PcaPlane(this.centroid, this.normal);
  final vm.Vector3 centroid;
  final vm.Vector3 normal;
}

_PcaPlane? _pcaPlane(List<vm.Vector3> points, List<int> indices) {
  if (indices.length < 3) return null;
  final c = vm.Vector3.zero();
  for (final i in indices) {
    c.add(points[i]);
  }
  c.scale(1.0 / indices.length);
  var xx = 0.0, xy = 0.0, xz = 0.0, yy = 0.0, yz = 0.0, zz = 0.0;
  for (final i in indices) {
    final p = points[i];
    final dx = p.x - c.x, dy = p.y - c.y, dz = p.z - c.z;
    xx += dx * dx;
    xy += dx * dy;
    xz += dx * dz;
    yy += dy * dy;
    yz += dy * dz;
    zz += dz * dz;
  }
  final n = _smallestEigenvector(xx, xy, xz, yy, yz, zz);
  if (n == null || !_finite(n) || n.length2 < 1e-18) return null;
  n.normalize();
  return _PcaPlane(c, n);
}

(vm.Vector3, vm.Vector3) _basis(vm.Vector3 normal) {
  final ref = normal.x.abs() < 0.8 ? vm.Vector3(1, 0, 0) : vm.Vector3(0, 1, 0);
  final u = ref.cross(normal);
  if (!_finite(u) || u.length2 < 1e-18) {
    final alt = vm.Vector3(0, 0, 1);
    final fallback = alt.cross(normal)..normalize();
    return (fallback, normal.cross(fallback)..normalize());
  }
  u.normalize();
  return (u, normal.cross(u)..normalize());
}

vm.Vector3? _smallestEigenvector(
  double xx,
  double xy,
  double xz,
  double yy,
  double yz,
  double zz,
) {
  final a = <List<double>>[
    <double>[xx, xy, xz],
    <double>[xy, yy, yz],
    <double>[xz, yz, zz],
  ];
  final v = <List<double>>[
    <double>[1, 0, 0],
    <double>[0, 1, 0],
    <double>[0, 0, 1],
  ];
  for (var iter = 0; iter < 24; iter++) {
    var p = 0, q = 1;
    var maxOff = a[0][1].abs();
    if (a[0][2].abs() > maxOff) {
      maxOff = a[0][2].abs();
      p = 0;
      q = 2;
    }
    if (a[1][2].abs() > maxOff) {
      maxOff = a[1][2].abs();
      p = 1;
      q = 2;
    }
    if (maxOff < 1e-18) break;
    final app = a[p][p], aqq = a[q][q], apq = a[p][q];
    final phi = 0.5 * math.atan2(2 * apq, aqq - app);
    final cs = math.cos(phi), sn = math.sin(phi);
    for (var k = 0; k < 3; k++) {
      if (k == p || k == q) continue;
      final akp = a[k][p], akq = a[k][q];
      final np = cs * akp - sn * akq;
      final nq = sn * akp + cs * akq;
      a[k][p] = np;
      a[p][k] = np;
      a[k][q] = nq;
      a[q][k] = nq;
    }
    final newPP = cs * cs * app - 2 * sn * cs * apq + sn * sn * aqq;
    final newQQ = sn * sn * app + 2 * sn * cs * apq + cs * cs * aqq;
    a[p][p] = newPP;
    a[q][q] = newQQ;
    a[p][q] = 0;
    a[q][p] = 0;
    for (var k = 0; k < 3; k++) {
      final vkp = v[k][p], vkq = v[k][q];
      v[k][p] = cs * vkp - sn * vkq;
      v[k][q] = sn * vkp + cs * vkq;
    }
  }
  var idx = 0;
  if (a[1][1] < a[idx][idx]) idx = 1;
  if (a[2][2] < a[idx][idx]) idx = 2;
  final n = vm.Vector3(v[0][idx], v[1][idx], v[2][idx]);
  if (!n.x.isFinite || !n.y.isFinite || !n.z.isFinite || n.length2 < 1e-24) {
    return null;
  }
  return n;
}

bool _sameIndices(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _finite(vm.Vector3 v) => v.x.isFinite && v.y.isFinite && v.z.isFinite;

String _fmt(double value, [int digits = 4]) => value
    .toStringAsFixed(digits)
    .replaceFirst(RegExp(r'0+$'), '')
    .replaceFirst(RegExp(r'\.$'), '');
