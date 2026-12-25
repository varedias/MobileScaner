/// Coverage Heatmap v1 — heuristic **local coverage evidence** analysis.
///
/// Pure Dart: no Flutter, no `dart:io`, only `dart:math`, `dart:typed_data`
/// and `package:vector_math`. The module never mutates, filters, dedupes or
/// removes points: the caller passes the **full raw point cloud** (viewer
/// coordinates, metres) and this module only groups it into gravity-horizontal
/// grid cells for an evidence overlay. Rendering/UI is intentionally out of
/// scope.
///
/// ## What v1 is (and is not)
///
/// Available data: raw point positions, tracked trajectory poses
/// (position + time) and the gravity direction. There are **no** per-point
/// observation counts, observation poses, incidence angles, normals, target
/// surface model or per-point quality. This module therefore reports
/// *heuristic local coverage evidence* built from four proxies:
///
/// * raw point count per vertical column (full source cloud, never a density
///   subset),
/// * local support: median raw count of the occupied 8-neighbours,
/// * proximity: horizontal distance from the cell centre to the nearest pose,
/// * repeated passes: number of distinct trajectory visits that come within the
///   evaluation range (a proxy for "repeated observation opportunity", NOT
///   true repeated point observations).
///
/// It never computes a completion percentage, and `unknown` cells must not be
/// read as "unscanned". No filters are applied and nothing is deleted.
///
/// ## Coordinate conventions
///
/// * [points] and [CoveragePose.position] are in **viewer coordinates**
///   (`viewerPoint = (source.x, source.z, -source.y)`), metres.
/// * [gravityViewer] is the world gravity acceleration **pointing down**,
///   converted with the same mapping; `up = -normalize(gravityViewer)`.
/// * Horizontal basis: let `helper = (1,0,0)` when `|up.x| <= 0.9`, otherwise
///   `(0,1,0)`; `axisU = normalize(helper - (helper·up)·up)`;
///   `axisV = up × axisU`. `(axisU, axisV, up)` is right-handed and
///   orthonormal and depends only on the gravity direction. For the common
///   `gravityViewer = (0,0,-9.81)` case this yields `up = (0,0,1)`,
///   `axisU = (1,0,0)`, `axisV = (0,1,0)`.
/// * A point `p` is projected to `u = p·axisU`, `v = p·axisV`,
///   `h = p·up`. Cell indices are `ix = floor(u / cellMeters)`,
///   `iy = floor(v / cellMeters)`; the grid origin is `(u,v) = (0,0)`.
///   The whole vertical column is aggregated into one cell.
/// * `center = axisU·((ix+0.5)·cellMeters) + axisV·((iy+0.5)·cellMeters) + up·baselineHeight`,
///   so every centre lies on the horizontal plane at height
///   [CoverageResult.baselineHeight] along `up` (the P10 of point heights, a
///   robust "floor / scan base" proxy). Overlay squares are
///   `center ± axisU·halfExtent ± axisV·halfExtent`.
///
/// ## Evaluation range `R_eval` (data-driven)
///
/// Sample every `stride`-th finite point
/// (`stride = ceil(n / CoverageConfig.evaluationRangeSampleCount)`, at most
/// ~20k samples, deterministic, starting at index 0). For each sample take the
/// **horizontal** `(u,v)` distance to the nearest tracked pose, then take the
/// [CoverageConfig.evaluationRangePercentile] (default P95) of those distances
/// and clamp it to `[minEvaluationRangeMeters, maxEvaluationRangeMeters]`
/// (default `[3, 25] m`). Horizontal distance is used because the overlay is a
/// horizontal grid and a cell aggregates a whole vertical column; it does not
/// depend on sensor or floor height. [CoverageCell.nearestPoseDistance] is
/// still reported as the 3D distance from the cell centre at baseline height
/// to the nearest pose, while all range gating uses
/// [CoverageCell.nearestPoseHorizontalDistance] against `R_eval` (and
/// `nearRangeFraction · R_eval`).
///
/// ## Passes (repeated-visit proxy)
///
/// Valid poses are sorted by time (ties keep input order). A new pass starts
/// when `time[i] - time[i-1] > passGapSeconds` (default 3 s, strict `>`).
/// No other leaving/re-entering heuristic is applied. For each cell,
/// `passCount` is the number of distinct passes with at least one pose whose
/// **horizontal** distance to the cell centre is `<= R_eval`. Because poses
/// are processed in time order this is a single linear scan per cell.
///
/// ## Classification (all tunables live in [CoverageConfig])
///
/// Let `N = pointCount`, `near = nearestPoseHorizontalDistance`,
/// `support = neighborMedianCount` (median `pointCount` of the occupied
/// 8-neighbours; `0` if none) and
/// `supportFloor = max(weakPointCount, sufficientPointCount · minNeighborSupportFraction)`.
///
/// * [CoverageClass.sufficient] ("足够", green) — occupied cell with
///   `N >= sufficientPointCount` **and** `passCount >= sufficientPassCount`
///   **and** `near <= nearRangeFraction · R_eval` **and**
///   `support >= supportFloor`. The support rule rejects isolated dense
///   "spikes" (a single dense cell whose neighbours are empty or sparse).
/// * [CoverageClass.weak] ("偏弱/证据不足", yellow) — any other occupied cell
///   (`N > 0`): sparse, far from the trajectory, single pass, or isolated.
/// * [CoverageClass.noEvidence] ("评估范围内缺少有效扫描证据", red) — **empty**
///   cell (`N == 0`) that is in the 8-neighbourhood of an occupied cell and
///   has at least one pose within `R_eval` horizontally (`passCount > 0`).
///   This means "no raw points here although the trajectory came close", not
///   "unscanned".
/// * [CoverageClass.unknown] ("无法判断", grey) — empty cell adjacent to an
///   occupied cell with no pose within `R_eval` (`passCount == 0`). Far/open
///   space that is not adjacent to any occupied cell is never enumerated and
///   stays "outside the assessed neighbourhood" (the UI treats it as unknown).
///
/// `cells` contains every occupied cell plus the 8-neighbour empty candidates
/// (red/grey), nothing else. Counts are over all evaluated candidates; when
/// `candidateCellCount > maxCells` (and `maxCells > 0`) the returned list is a
/// deterministic priority subset (sufficient → weak → noEvidence → unknown,
/// nearest first) and [CoverageResult.cellsTruncated] is `true`; counts and
/// [CoverageResult.candidateCellCount] still describe the full set.
///
/// ## Availability
///
/// `analyzeCoverage` returns `available == false`, `cells == []` and a Chinese
/// [CoverageResult.reason] when: gravity is `null` / non-finite / norm < 0.1;
/// fewer than 2 valid poses (finite position and time); or no finite points
/// remain. Non-finite points/poses are ignored (never counted, never crash).
/// Limited outliers whose horizontal cell index would not fit the internal
/// 26-bit cell key (|index| >= 2^25, i.e. tens of thousands of km at sane
/// cell sizes) are also ignored and reported via
/// [CoverageResult.ignoredPointCount].
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:vector_math/vector_math_64.dart' as vm;

/// Heuristic evidence class of one coverage cell.
///
/// There is deliberately no "complete"/"unscanned" class and no ratio: these
/// are per-cell evidence levels, not a completion judgement.
enum CoverageClass {
  /// Occupied, dense, locally supported, near the trajectory and seen on
  /// repeated passes. Green.
  sufficient,

  /// Occupied but evidence is weak (sparse, isolated, far from the trajectory
  /// or only one pass). Yellow.
  weak,

  /// Empty cell adjacent to occupied space with a pose within the evaluation
  /// range: no raw points where the trajectory came close. Red. This is
  /// "missing effective scan evidence within the assessed range", NOT "unscanned".
  noEvidence,

  /// Empty cell adjacent to occupied space with no pose within the evaluation
  /// range: the data basis is insufficient to judge. Grey. Unknown is NOT
  /// unscanned; open space outside the assessed neighbourhood is simply not
  /// enumerated.
  unknown,
}

/// Tunables for [analyzeCoverage] / [CoverageAccumulator].
///
/// Defaults are the approved 0.25 v1 plan values. They are heuristic and are
/// expected to be calibrated on real playback; every value below is used by
/// the classifier (none is a placeholder).
///
/// Invalid values are sanitised (never throw): non-finite/non-positive sizes
/// and gaps fall back to defaults, fractions are clamped to `[0, 1]`, counts
/// below 1 fall back to defaults, `cellMeters` is clamped to `[0.05, 100]`,
/// and `maxEvaluationRangeMeters` is raised to `minEvaluationRangeMeters` if
/// inverted. The effective values are visible in the returned
/// [CoverageResult.cellMeters] / [CoverageResult.evaluationRangeMeters].
class CoverageConfig {
  const CoverageConfig({
    this.cellMeters = 1.0,
    this.passGapSeconds = 3.0,
    this.sufficientPointCount = 120,
    this.sufficientPassCount = 2,
    this.nearRangeFraction = 0.6,
    this.weakPointCount = 12,
    this.minNeighborSupportFraction = 0.25,
    this.baselinePercentile = 0.10,
    this.evaluationRangePercentile = 0.95,
    this.evaluationRangeSampleCount = 20000,
    this.minEvaluationRangeMeters = 3.0,
    this.maxEvaluationRangeMeters = 25.0,
    this.maxCells = 12000,
  });

  /// Horizontal cell edge length in metres. Default `1.0` (the approved 1 m
  /// grid; 0.5–2 m is the intended calibration range). Clamped to
  /// `[0.05, 100]` m. Smaller cells → finer overlay, more cells.
  final double cellMeters;

  /// A new trajectory pass starts when the time gap between consecutive poses
  /// is strictly greater than this many seconds. Default `3.0`.
  final double passGapSeconds;

  /// Minimum raw point count `N` of the vertical column for [CoverageClass.sufficient].
  /// Default `120`: a conservative "dense column" floor for 1 m cells. A
  /// typical 275k-point scan spread over a few hundred occupied 1 m cells has
  /// hundreds to thousands of points per dense cell, so 120 admits only
  /// clearly populated columns and is expected to be calibrated on real scans.
  final int sufficientPointCount;

  /// Minimum number of distinct passes (within `R_eval`) for
  /// [CoverageClass.sufficient]. Default `2` (repeated observation
  /// opportunity proxy; one pass only yields [CoverageClass.weak]).
  final int sufficientPassCount;

  /// For [CoverageClass.sufficient] the nearest pose must be within
  /// `nearRangeFraction · R_eval` **horizontally** of the cell centre.
  /// Default `0.6`.
  final double nearRangeFraction;

  /// Absolute floor for local support: for [CoverageClass.sufficient] the
  /// median raw count of the occupied 8-neighbours must be at least
  /// `max(weakPointCount, sufficientPointCount · minNeighborSupportFraction)`.
  /// Default `12`. This is what rejects isolated dense noise spikes (a dense
  /// cell whose neighbours are empty or sparse → [CoverageClass.weak]).
  final int weakPointCount;

  /// Relative local-support floor as a fraction of [sufficientPointCount].
  /// Default `0.25` ⇒ neighbours' median must be ≥ 30 when
  /// [sufficientPointCount] is 120 (and ≥ [weakPointCount], which dominates
  /// for the defaults).
  final double minNeighborSupportFraction;

  /// Percentile of point heights along `up` used as [CoverageResult.baselineHeight]
  /// (the height plane on which overlay cell centres are drawn). Default
  /// `0.10` (P10, robust low percentile → floor / scan base). Clamped to `[0,1]`.
  final double baselinePercentile;

  /// Percentile of the sampled point→nearest-pose horizontal distance
  /// distribution used for `R_eval`. Default `0.95` (P95). Clamped to `[0,1]`.
  final double evaluationRangePercentile;

  /// Maximum number of points sampled (deterministic stride) when deriving
  /// `R_eval`. Default `20000`. Fewer samples → faster; still deterministic.
  final int evaluationRangeSampleCount;

  /// Lower clamp of `R_eval` in metres. Default `3.0`.
  final double minEvaluationRangeMeters;

  /// Upper clamp of `R_eval` in metres. Default `25.0`.
  final double maxEvaluationRangeMeters;

  /// Maximum number of cells returned in [CoverageResult.cells]. Default
  /// `12000`; `0` disables the cap (not recommended for pathological clouds).
  /// When the evaluated candidate set is larger, the list is trimmed by
  /// priority (sufficient → weak → noEvidence → unknown, then nearest first)
  /// while counts and [CoverageResult.candidateCellCount] stay accurate for
  /// the full set; [CoverageResult.cellsTruncated] is then `true`.
  final int maxCells;
}

/// A tracked trajectory pose (position + time) in viewer coordinates.
class CoveragePose {
  const CoveragePose({required this.position, required this.time});

  /// Viewer-coordinate position in metres (same frame as the points).
  final vm.Vector3 position;

  /// Pose timestamp in seconds. Only differences within a pass matter.
  final double time;
}

/// One gravity-horizontal grid cell with its evidence classification.
///
/// [pointCount], [passCount], [nearestPoseDistance] and [neighborMedianCount]
/// are raw measurements; [coverage] is the heuristic class derived from them.
/// All vectors are in viewer coordinates.
class CoverageCell {
  const CoverageCell({
    required this.ix,
    required this.iy,
    required this.center,
    required this.axisU,
    required this.axisV,
    required this.halfExtent,
    required this.coverage,
    required this.pointCount,
    required this.passCount,
    required this.nearestPoseDistance,
    required this.neighborMedianCount,
    this.nearestPoseHorizontalDistance = double.infinity,
    this.minHeight,
    this.maxHeight,
    this.meanHeight,
  });

  /// Grid index along [axisU] (`floor(u / cellMeters)`).
  final int ix;

  /// Grid index along [axisV] (`floor(v / cellMeters)`).
  final int iy;

  /// Centre of the horizontal square at [CoverageResult.baselineHeight]:
  /// `axisU·((ix+0.5)·cellMeters) + axisV·((iy+0.5)·cellMeters) + up·baselineHeight`.
  final vm.Vector3 center;

  /// Unit horizontal basis vector (viewer coords), shared by all cells of a
  /// result — treat as read-only.
  final vm.Vector3 axisU;

  /// Unit horizontal basis vector (viewer coords), `up × axisU`, shared by all
  /// cells of a result — treat as read-only.
  final vm.Vector3 axisV;

  /// `cellMeters / 2`; overlay square = `center ± axisU·halfExtent ± axisV·halfExtent`.
  final double halfExtent;

  /// Heuristic evidence class (see [CoverageClass] and the library docs).
  final CoverageClass coverage;

  /// Raw full-source points in this vertical column. Never deduped, voxelised
  /// or filtered; includes every finite raw point that maps to the cell.
  final int pointCount;

  /// Distinct trajectory passes having at least one pose within `R_eval`
  /// (horizontal cell-centre distance). For an empty cell this is > 0 exactly
  /// when the cell is [CoverageClass.noEvidence] (and 0 when
  /// [CoverageClass.unknown]).
  final int passCount;

  /// 3D Euclidean distance (metres) from [center] to the nearest tracked pose;
  /// `+infinity` if there is no pose (available results always have ≥ 2 poses).
  final double nearestPoseDistance;

  /// Horizontal distance (metres) from the cell centre to the nearest pose:
  /// `sqrt((cu - pu)² + (cv - pv)²)`. This is the distance used for `R_eval`
  /// gating, `nearRangeFraction` and pass counting. `+infinity` if no pose.
  final double nearestPoseHorizontalDistance;

  /// Median raw [pointCount] of the occupied 8-neighbours; `0` if none of the
  /// 8 neighbours is occupied. (Empty neighbours are not part of the median.)
  /// For empty candidate cells this describes their occupied neighbours.
  final double neighborMedianCount;

  /// Minimum point height (along `up`) in this column; `null` for an empty cell.
  final double? minHeight;

  /// Maximum point height (along `up`) in this column; `null` for an empty cell.
  final double? maxHeight;

  /// Mean point height (along `up`) in this column; `null` for an empty cell.
  final double? meanHeight;
}

/// Result of [analyzeCoverage] / [CoverageAccumulator.analyze].
///
/// Contains per-cell evidence and raw class counts only. There is no
/// completion percentage / coverage ratio on purpose: with raw coordinates +
/// trajectory + gravity alone the data cannot support one.
class CoverageResult {
  const CoverageResult({
    required this.available,
    required this.reason,
    required this.cellMeters,
    required this.evaluationRangeMeters,
    required this.upViewer,
    required this.baselineHeight,
    required this.cells,
    required this.sufficientCount,
    required this.weakCount,
    required this.noEvidenceCount,
    required this.unknownCount,
    required this.poseCount,
    this.trajectoryPassCount = 0,
    this.candidateCellCount = 0,
    this.cellsTruncated = false,
    this.totalPointCount = 0,
    this.ignoredPointCount = 0,
  });

  /// `false` when gravity, tracked poses or points are insufficient. The UI
  /// should show a grey "无法判断" state plus [reason]; [cells] is then empty
  /// and every count is 0.
  final bool available;

  /// Chinese explanation when [available] is `false`; `''` otherwise.
  final String reason;

  /// Effective cell edge length used (metres), after sanitising [CoverageConfig.cellMeters].
  final double cellMeters;

  /// Data-driven evaluation range `R_eval` in metres (P95 of sampled
  /// point→nearest-pose horizontal distances, clamped to the configured
  /// bounds). `0` when unavailable.
  final double evaluationRangeMeters;

  /// Unit "up" vector in viewer coordinates (`-normalize(gravityViewer)`);
  /// `null` only when gravity is missing/invalid. It may be non-null on an
  /// unavailable result whose only problem is missing poses/points.
  final vm.Vector3? upViewer;

  /// Height along `up` of the horizontal plane on which overlay cell centres
  /// are drawn (P10 of point heights). `0` when unavailable.
  final double baselineHeight;

  /// Cells to draw: every occupied cell plus the 8-neighbour empty candidates
  /// (red/grey). Possibly a priority subset when [cellsTruncated] is `true`.
  /// Empty when unavailable. Do not mutate.
  final List<CoverageCell> cells;

  /// Number of [CoverageClass.sufficient] cells in this result.
  final int sufficientCount;

  /// Number of [CoverageClass.weak] cells in this result.
  final int weakCount;

  /// Number of [CoverageClass.noEvidence] cells in this result.
  final int noEvidenceCount;

  /// Number of [CoverageClass.unknown] cells in this result.
  final int unknownCount;

  /// Number of valid tracked poses used (finite position and time).
  final int poseCount;

  /// Total number of trajectory passes after time-gap splitting (0 if unavailable).
  final int trajectoryPassCount;

  /// Number of candidate cells evaluated (occupied + adjacent empty); equals
  /// `cells.length` unless the list was truncated by [CoverageConfig.maxCells].
  /// Counts are always over this full evaluated set.
  final int candidateCellCount;

  /// `true` when [cells] is a priority subset because the evaluated set
  /// exceeded [CoverageConfig.maxCells]. In that case the four class counts
  /// still sum to [candidateCellCount], not to `cells.length`.
  final bool cellsTruncated;

  /// Number of finite raw points that were binned (all columns).
  final int totalPointCount;

  /// Number of input points skipped: non-finite coordinates, or absurd
  /// outliers outside the internal 26-bit cell-index range.
  final int ignoredPointCount;
}

/// Analyzes the full raw point cloud against tracked poses and gravity.
///
/// Pure and deterministic for identical input. Does not mutate [points],
/// [poses] or [gravityViewer]; the input lists may be unmodifiable. See the
/// library docs for the coordinate conventions, `R_eval`, pass, classification
/// and availability rules. All thresholds are in [config].
///
/// Returns an unavailable result (all counts 0, `cells == []`, Chinese
/// [CoverageResult.reason]) when gravity is missing/invalid, fewer than two
/// valid poses are given, or no finite points remain.
CoverageResult analyzeCoverage({
  required List<vm.Vector3> points,
  required List<CoveragePose> poses,
  required vm.Vector3? gravityViewer,
  CoverageConfig config = const CoverageConfig(),
}) {
  final cfg = _sanitizeConfig(config);
  final basis = _basisFromGravity(gravityViewer);
  if (basis == null) {
    final reason = gravityViewer == null
        ? '缺少重力方向，无法确定竖直轴与水平评估网格，无法判断局部覆盖'
        : '重力方向无效（模长过小或包含非有限值），无法确定竖直轴，无法判断局部覆盖';
    return _unavailable(
      reason: reason,
      cellMeters: cfg.cellMeters,
      upViewer: null,
      poseCount: _countValidPoses(poses),
    );
  }

  final ps = _buildPoseSeries(poses, basis, cfg);
  if (ps.count < 2) {
    return _unavailable(
      reason: '轨迹位姿不足（有效位姿 ${ps.count} 个，至少需要 2 个），无法评估局部覆盖',
      cellMeters: cfg.cellMeters,
      upViewer: basis.up,
      poseCount: ps.count,
    );
  }

  final grid = _GridState(
    basis: basis,
    cellMeters: cfg.cellMeters,
    capacity: points.length,
  );
  for (var i = 0; i < points.length; i++) {
    grid.addPoint(points[i]);
  }
  if (grid.pointCount == 0) {
    return _unavailable(
      reason: '没有可用的点云数据（0 个有效点），无法评估局部覆盖',
      cellMeters: cfg.cellMeters,
      upViewer: basis.up,
      poseCount: ps.count,
      trajectoryPassCount: ps.passCount,
      ignoredPointCount: grid.skippedPointCount,
    );
  }

  return _analyzeGrid(grid: grid, ps: ps, cfg: cfg, basis: basis);
}

/// Incremental helper for live scanning.
///
/// Accumulates raw points and tracked poses and reuses the per-cell point
/// aggregation between [analyze] calls: [addPoints] only buffers, and the next
/// [analyze] bins just the newly added points into the existing grid (the
/// grid is rebuilt from all accumulated points only when the gravity direction
/// or `cellMeters` changes). `R_eval`, the baseline and the pass/nearest
/// classification are recomputed on each [analyze] that follows a change;
/// repeated [analyze] calls without changes return the cached result.
///
/// The result is identical to calling [analyzeCoverage] with all accumulated
/// points and poses (same cell counts, classes and cell fields) — the
/// accumulator is a performance convenience, not a different heuristic.
///
/// Usage:
/// ```dart
/// final acc = CoverageAccumulator(gravityViewer: gravity);
/// acc.reset(gravityViewer: gravity, config: config);
/// acc.addPoints(newRawPoints); // viewer coords, full raw points
/// acc.setPoses(allTrackedPoses); // sorted by time
/// final result = acc.analyze();
/// ```
///
/// Do not mutate the [vm.Vector3] instances after adding them. [reset] clears
/// accumulated points and poses; pass the gravity for the new scan explicitly
/// (omitting it clears gravity). Omitted `config` in [reset] keeps the current
/// config; [setGravity] updates gravity without discarding data.
class CoverageAccumulator {
  CoverageAccumulator({
    CoverageConfig config = const CoverageConfig(),
    vm.Vector3? gravityViewer,
  }) : _config = config,
       _gravityViewer = gravityViewer;

  CoverageConfig _config;
  vm.Vector3? _gravityViewer;
  final List<vm.Vector3> _points = <vm.Vector3>[];
  List<CoveragePose> _poses = const <CoveragePose>[];

  _GridState? _grid;
  double? _gridUpX;
  double? _gridUpY;
  double? _gridUpZ;
  double? _gridCellMeters;

  /// Number of entries of [_points] already offered to [_grid].
  int _binnedPointCount = 0;

  int _version = 0;
  int _cachedVersion = -1;
  CoverageResult? _cachedResult;

  /// Clears accumulated points and poses and sets the gravity for the new
  /// scan. `gravityViewer == null` (or omitted) clears gravity; omitted
  /// [config] keeps the current config.
  void reset({vm.Vector3? gravityViewer, CoverageConfig? config}) {
    _points.clear();
    _poses = const <CoveragePose>[];
    _gravityViewer = gravityViewer;
    if (config != null) {
      _config = config;
    }
    _grid = null;
    _gridUpX = null;
    _gridUpY = null;
    _gridUpZ = null;
    _gridCellMeters = null;
    _binnedPointCount = 0;
    _version++;
    _cachedResult = null;
    _cachedVersion = -1;
  }

  /// Updates the gravity direction **without** discarding accumulated points
  /// or poses. The next [analyze] rebuilds the grid when the direction
  /// changed. Pass `null` to clear gravity (analysis then becomes unavailable).
  void setGravity(vm.Vector3? gravityViewer) {
    _gravityViewer = gravityViewer;
    _version++;
  }

  /// Buffers newly arrived raw points (viewer coordinates, metres). Nothing is
  /// sampled, deduped or removed. The points are binned on the next [analyze].
  void addPoints(Iterable<vm.Vector3> newPoints) {
    var changed = false;
    for (final point in newPoints) {
      _points.add(point);
      changed = true;
    }
    if (changed) {
      _version++;
    }
  }

  /// Replaces the tracked-pose set ("all tracked poses so far", sorted by
  /// time; unsorted input is sorted internally by time for pass splitting
  /// without mutating the caller's list).
  void setPoses(List<CoveragePose> poses) {
    _poses = List<CoveragePose>.of(poses, growable: false);
    _version++;
  }

  /// Returns the analysis for everything accumulated so far. Equivalent to
  /// [analyzeCoverage] on the full accumulated set. Results are cached while
  /// nothing changed; a new result is computed after [addPoints], [setPoses],
  /// [setGravity], [reset] or a config change.
  CoverageResult analyze() {
    final cached = _cachedResult;
    if (cached != null && _cachedVersion == _version) {
      return cached;
    }
    final result = _analyzeAccumulated();
    _cachedResult = result;
    _cachedVersion = _version;
    return result;
  }

  CoverageResult _analyzeAccumulated() {
    final cfg = _sanitizeConfig(_config);
    final gravity = _gravityViewer;
    final basis = _basisFromGravity(gravity);
    if (basis == null) {
      final reason = gravity == null
          ? '缺少重力方向，无法确定竖直轴与水平评估网格，无法判断局部覆盖'
          : '重力方向无效（模长过小或包含非有限值），无法确定竖直轴，无法判断局部覆盖';
      return _unavailable(
        reason: reason,
        cellMeters: cfg.cellMeters,
        upViewer: null,
        poseCount: _countValidPoses(_poses),
      );
    }

    final ps = _buildPoseSeries(_poses, basis, cfg);
    if (ps.count < 2) {
      return _unavailable(
        reason: '轨迹位姿不足（有效位姿 ${ps.count} 个，至少需要 2 个），无法评估局部覆盖',
        cellMeters: cfg.cellMeters,
        upViewer: basis.up,
        poseCount: ps.count,
      );
    }

    final up = basis.up;
    var grid = _grid;
    final reusable =
        grid != null &&
        _gridUpX == up.x &&
        _gridUpY == up.y &&
        _gridUpZ == up.z &&
        _gridCellMeters == cfg.cellMeters;
    if (!reusable) {
      grid = _GridState(
        basis: basis,
        cellMeters: cfg.cellMeters,
        capacity: _points.length,
      );
      for (var i = 0; i < _points.length; i++) {
        grid.addPoint(_points[i]);
      }
      _grid = grid;
      _gridUpX = up.x;
      _gridUpY = up.y;
      _gridUpZ = up.z;
      _gridCellMeters = cfg.cellMeters;
      _binnedPointCount = _points.length;
    } else if (_binnedPointCount < _points.length) {
      for (var i = _binnedPointCount; i < _points.length; i++) {
        grid.addPoint(_points[i]);
      }
      _binnedPointCount = _points.length;
    }

    if (grid.pointCount == 0) {
      return _unavailable(
        reason: '没有可用的点云数据（0 个有效点），无法评估局部覆盖',
        cellMeters: cfg.cellMeters,
        upViewer: up,
        poseCount: ps.count,
        trajectoryPassCount: ps.passCount,
        ignoredPointCount: grid.skippedPointCount,
      );
    }

    return _analyzeGrid(grid: grid, ps: ps, cfg: cfg, basis: basis);
  }
}

// ---------------------------------------------------------------------------
// Internal implementation.
// ---------------------------------------------------------------------------

/// Numerical slack used only for range comparisons so boundary cells are not
/// flipped by floating-point noise. Far below any physically meaningful scale.
const double _rangeEpsilon = 1e-9;

/// Bias / stride of the integer cell key: `(ix + 2^25) * 2^26 + (iy + 2^25)`.
/// Supports |ix|, |iy| < 2^25 and stays exactly representable as a JS double
/// (≤ 2^52), so the key is safe on Web as well as the VM.
const int _keyBias = 33554432; // 2^25
const int _keyStride = 67108864; // 2^26

int _cellKey(int ix, int iy) => (ix + _keyBias) * _keyStride + (iy + _keyBias);

/// Orthonormal gravity-aligned basis in viewer coordinates.
class _Basis {
  const _Basis(this.up, this.axisU, this.axisV);

  final vm.Vector3 up;
  final vm.Vector3 axisU;
  final vm.Vector3 axisV;
}

/// Builds `up = -normalize(gravity)` and the deterministic horizontal basis,
/// or returns `null` when gravity is missing, non-finite or norm < 0.1.
_Basis? _basisFromGravity(vm.Vector3? gravityViewer) {
  if (gravityViewer == null) {
    return null;
  }
  final gx = gravityViewer.x;
  final gy = gravityViewer.y;
  final gz = gravityViewer.z;
  if (!gx.isFinite || !gy.isFinite || !gz.isFinite) {
    return null;
  }
  final gLen = math.sqrt(gx * gx + gy * gy + gz * gz);
  if (!(gLen >= 0.1)) {
    return null;
  }
  final ux = -gx / gLen;
  final uy = -gy / gLen;
  final uz = -gz / gLen;

  // Deterministic horizontal helper: prefer viewer +X, fall back to +Y when
  // "up" is nearly parallel to +X. This covers every possible up direction.
  final double hx = ux.abs() <= 0.9 ? 1.0 : 0.0;
  final double hy = ux.abs() <= 0.9 ? 0.0 : 1.0;
  final double hd = hx * ux + hy * uy; // helper · up (helper.z == 0)
  var ax = hx - hd * ux;
  var ay = hy - hd * uy;
  var az = -hd * uz;
  final aLen = math.sqrt(ax * ax + ay * ay + az * az);
  if (!(aLen > 1e-9)) {
    return null; // unreachable for unit up with the helper choice above.
  }
  ax /= aLen;
  ay /= aLen;
  az /= aLen;

  // axisV = up × axisU  ⇒  axisU × axisV = up (right-handed, orthonormal).
  final vx = uy * az - uz * ay;
  final vy = uz * ax - ux * az;
  final vz = ux * ay - uy * ax;
  return _Basis(
    vm.Vector3(ux, uy, uz),
    vm.Vector3(ax, ay, az),
    vm.Vector3(vx, vy, vz),
  );
}

int _countValidPoses(List<CoveragePose> poses) {
  var count = 0;
  for (var i = 0; i < poses.length; i++) {
    final pose = poses[i];
    final p = pose.position;
    if (pose.time.isFinite && p.x.isFinite && p.y.isFinite && p.z.isFinite) {
      count++;
    }
  }
  return count;
}

/// Valid tracked poses projected into the horizontal basis, time-sorted, with
/// a pass index per pose.
class _PoseSeries {
  _PoseSeries({
    required this.us,
    required this.vs,
    required this.hs,
    required this.passOfPose,
    required this.passCount,
  });

  /// Horizontal `u` per pose (sorted by time).
  final Float64List us;

  /// Horizontal `v` per pose.
  final Float64List vs;

  /// Height along `up` per pose.
  final Float64List hs;

  /// Pass index per pose; non-decreasing with the sorted pose order.
  final Int32List passOfPose;

  /// Total number of passes (`0` when there are no valid poses).
  final int passCount;

  int get count => us.length;
}

_PoseSeries _buildPoseSeries(
  List<CoveragePose> poses,
  _Basis basis,
  CoverageConfig cfg,
) {
  final valid = <int>[];
  for (var i = 0; i < poses.length; i++) {
    final pose = poses[i];
    final p = pose.position;
    if (pose.time.isFinite && p.x.isFinite && p.y.isFinite && p.z.isFinite) {
      valid.add(i);
    }
  }
  // Time order; ties keep input order (stable, deterministic).
  valid.sort((a, b) {
    final byTime = poses[a].time.compareTo(poses[b].time);
    return byTime != 0 ? byTime : a.compareTo(b);
  });

  final n = valid.length;
  final us = Float64List(n);
  final vs = Float64List(n);
  final hs = Float64List(n);
  final passOfPose = Int32List(n);
  if (n == 0) {
    return _PoseSeries(
      us: us,
      vs: vs,
      hs: hs,
      passOfPose: passOfPose,
      passCount: 0,
    );
  }

  final ax = basis.axisU.x, ay = basis.axisU.y, az = basis.axisU.z;
  final bx = basis.axisV.x, by = basis.axisV.y, bz = basis.axisV.z;
  final ux = basis.up.x, uy = basis.up.y, uz = basis.up.z;
  var pass = 0;
  var prevTime = 0.0;
  for (var k = 0; k < n; k++) {
    final pose = poses[valid[k]];
    final p = pose.position;
    us[k] = p.x * ax + p.y * ay + p.z * az;
    vs[k] = p.x * bx + p.y * by + p.z * bz;
    hs[k] = p.x * ux + p.y * uy + p.z * uz;
    if (k > 0 && pose.time - prevTime > cfg.passGapSeconds) {
      pass++;
    }
    passOfPose[k] = pass;
    prevTime = pose.time;
  }
  return _PoseSeries(
    us: us,
    vs: vs,
    hs: hs,
    passOfPose: passOfPose,
    passCount: pass + 1,
  );
}

/// Mutable per-column aggregation for one occupied cell.
class _CellAgg {
  _CellAgg(this.ix, this.iy, double h)
    : count = 1,
      minH = h,
      maxH = h,
      sumH = h;

  final int ix;
  final int iy;
  int count;
  double minH;
  double maxH;
  double sumH;
}

/// Gravity-horizontal cell aggregation of finite raw points.
///
/// Holds the projected points (`u`, `v`, `h`) in append-only typed arrays so
/// `R_eval` sampling and the baseline can be computed without re-projecting
/// the cloud, and so the accumulator can extend the aggregation incrementally.
/// Nothing is filtered, deduped or removed from the point set; the arrays are
/// exactly the finite raw points in input order.
class _GridState {
  _GridState({
    required _Basis basis,
    required this.cellMeters,
    int capacity = 0,
  }) : _ax = basis.axisU.x,
       _ay = basis.axisU.y,
       _az = basis.axisU.z,
       _bx = basis.axisV.x,
       _by = basis.axisV.y,
       _bz = basis.axisV.z,
       _ux = basis.up.x,
       _uy = basis.up.y,
       _uz = basis.up.z,
       us = Float64List(capacity),
       vs = Float64List(capacity),
       hs = Float64List(capacity);

  final double cellMeters;
  final double _ax, _ay, _az;
  final double _bx, _by, _bz;
  final double _ux, _uy, _uz;

  /// Projected finite raw points (only indices `< pointCount` are valid;
  /// capacity may be larger). Append-only, input order.
  Float64List us;
  Float64List vs;
  Float64List hs;

  int pointCount = 0;
  int skippedPointCount = 0;

  final Map<int, _CellAgg> byKey = <int, _CellAgg>{};
  final List<_CellAgg> occupied = <_CellAgg>[];

  void addPoint(vm.Vector3 p) {
    final x = p.x;
    final y = p.y;
    final z = p.z;
    if (!x.isFinite || !y.isFinite || !z.isFinite) {
      skippedPointCount++;
      return;
    }
    final u = x * _ax + y * _ay + z * _az;
    final v = x * _bx + y * _by + z * _bz;
    final h = x * _ux + y * _uy + z * _uz;
    final ix = (u / cellMeters).floor();
    final iy = (v / cellMeters).floor();
    if (ix < -_keyBias || ix >= _keyBias || iy < -_keyBias || iy >= _keyBias) {
      // Absurd outlier: would break the 26-bit cell key. Ignored, never binned.
      skippedPointCount++;
      return;
    }

    final idx = pointCount;
    if (idx >= us.length) {
      _grow(idx + 1);
    }
    us[idx] = u;
    vs[idx] = v;
    hs[idx] = h;
    pointCount = idx + 1;

    final key = _cellKey(ix, iy);
    final existing = byKey[key];
    if (existing == null) {
      final agg = _CellAgg(ix, iy, h);
      byKey[key] = agg;
      occupied.add(agg);
    } else {
      existing.count++;
      if (h < existing.minH) existing.minH = h;
      if (h > existing.maxH) existing.maxH = h;
      existing.sumH += h;
    }
  }

  void _grow(int needed) {
    var cap = us.isEmpty ? 1024 : us.length;
    while (cap < needed) {
      cap <<= 1;
    }
    final newUs = Float64List(cap);
    final newVs = Float64List(cap);
    final newHs = Float64List(cap);
    newUs.setRange(0, pointCount, us);
    newVs.setRange(0, pointCount, vs);
    newHs.setRange(0, pointCount, hs);
    us = newUs;
    vs = newVs;
    hs = newHs;
  }
}

/// One evaluated candidate cell (occupied or adjacent empty), mutable while
/// distances / pass counts / class are filled in.
class _Candidate {
  _Candidate(this.ix, this.iy, this.agg);

  final int ix;
  final int iy;
  _CellAgg? agg;
  double nearestHorizontal = double.infinity;
  double nearest3D = double.infinity;
  int passCount = 0;
  double neighborMedian = 0.0;
  CoverageClass coverage = CoverageClass.unknown;

  int get pointCount => agg?.count ?? 0;
}

CoverageResult _unavailable({
  required String reason,
  required double cellMeters,
  required vm.Vector3? upViewer,
  required int poseCount,
  int trajectoryPassCount = 0,
  int ignoredPointCount = 0,
}) {
  return CoverageResult(
    available: false,
    reason: reason,
    cellMeters: cellMeters,
    evaluationRangeMeters: 0,
    upViewer: upViewer,
    baselineHeight: 0,
    cells: const <CoverageCell>[],
    sufficientCount: 0,
    weakCount: 0,
    noEvidenceCount: 0,
    unknownCount: 0,
    poseCount: poseCount,
    trajectoryPassCount: trajectoryPassCount,
    ignoredPointCount: ignoredPointCount,
  );
}

CoverageResult _analyzeGrid({
  required _GridState grid,
  required _PoseSeries ps,
  required CoverageConfig cfg,
  required _Basis basis,
}) {
  final baseline = _baselineHeight(grid, cfg);
  final rEval = _evaluationRange(grid, ps, cfg);
  final candidates = _buildCandidates(grid);
  _evaluateCandidates(candidates, ps, baseline, rEval, cfg);
  _classifyCandidates(candidates, grid, rEval, cfg);

  var sufficient = 0;
  var weak = 0;
  var noEvidence = 0;
  var unknown = 0;
  for (var i = 0; i < candidates.length; i++) {
    switch (candidates[i].coverage) {
      case CoverageClass.sufficient:
        sufficient++;
      case CoverageClass.weak:
        weak++;
      case CoverageClass.noEvidence:
        noEvidence++;
      case CoverageClass.unknown:
        unknown++;
    }
  }

  final totalCandidates = candidates.length;
  List<_Candidate> chosen = candidates;
  var truncated = false;
  final maxCells = cfg.maxCells;
  if (maxCells > 0 && totalCandidates > maxCells) {
    truncated = true;
    final ranked = List<_Candidate>.of(candidates)..sort(_comparePriority);
    chosen = ranked.sublist(0, maxCells);
  }
  chosen.sort(_compareGridOrder);

  final axisU = basis.axisU;
  final axisV = basis.axisV;
  final up = basis.up;
  final cell = cfg.cellMeters;
  final half = cell * 0.5;
  final cells = <CoverageCell>[];
  for (var i = 0; i < chosen.length; i++) {
    final c = chosen[i];
    final cu = (c.ix + 0.5) * cell;
    final cv = (c.iy + 0.5) * cell;
    final center = vm.Vector3(
      axisU.x * cu + axisV.x * cv + up.x * baseline,
      axisU.y * cu + axisV.y * cv + up.y * baseline,
      axisU.z * cu + axisV.z * cv + up.z * baseline,
    );
    final agg = c.agg;
    cells.add(
      CoverageCell(
        ix: c.ix,
        iy: c.iy,
        center: center,
        axisU: axisU,
        axisV: axisV,
        halfExtent: half,
        coverage: c.coverage,
        pointCount: agg?.count ?? 0,
        passCount: c.passCount,
        nearestPoseDistance: c.nearest3D,
        neighborMedianCount: c.neighborMedian,
        nearestPoseHorizontalDistance: c.nearestHorizontal,
        minHeight: agg?.minH,
        maxHeight: agg?.maxH,
        meanHeight: agg == null ? null : agg.sumH / agg.count,
      ),
    );
  }

  return CoverageResult(
    available: true,
    reason: '',
    cellMeters: cell,
    evaluationRangeMeters: rEval,
    upViewer: up,
    baselineHeight: baseline,
    cells: List<CoverageCell>.unmodifiable(cells),
    sufficientCount: sufficient,
    weakCount: weak,
    noEvidenceCount: noEvidence,
    unknownCount: unknown,
    poseCount: ps.count,
    trajectoryPassCount: ps.passCount,
    candidateCellCount: totalCandidates,
    cellsTruncated: truncated,
    totalPointCount: grid.pointCount,
    ignoredPointCount: grid.skippedPointCount,
  );
}

/// Baseline height along `up`: [CoverageConfig.baselinePercentile] percentile
/// of all finite point heights (P10 by default).
double _baselineHeight(_GridState grid, CoverageConfig cfg) {
  final n = grid.pointCount;
  if (n == 0) {
    return 0.0;
  }
  final copy = Float64List(n);
  copy.setRange(0, n, grid.hs);
  final k = ((n - 1) * cfg.baselinePercentile).round();
  return _selectKth(copy, k);
}

/// Data-driven evaluation range `R_eval` (see library docs).
double _evaluationRange(_GridState grid, _PoseSeries ps, CoverageConfig cfg) {
  final n = grid.pointCount;
  final poseCount = ps.count;
  if (n == 0 || poseCount == 0) {
    return cfg.minEvaluationRangeMeters;
  }
  final maxSamples = cfg.evaluationRangeSampleCount;
  final stride = (n + maxSamples - 1) ~/ maxSamples; // >= 1
  final sampleCount = ((n - 1) ~/ stride) + 1;
  final dists = Float64List(sampleCount);
  final us = grid.us;
  final vs = grid.vs;
  final pus = ps.us;
  final pvs = ps.vs;

  var out = 0;
  for (var i = 0; i < n; i += stride) {
    final u = us[i];
    final v = vs[i];
    var best = double.infinity;
    for (var j = 0; j < poseCount; j++) {
      final du = u - pus[j];
      final dv = v - pvs[j];
      final d2 = du * du + dv * dv;
      if (d2 < best) {
        best = d2;
      }
    }
    dists[out++] = math.sqrt(best);
  }

  final k = ((sampleCount - 1) * cfg.evaluationRangePercentile).round();
  final p = _selectKth(dists, k);
  final lo = cfg.minEvaluationRangeMeters;
  final hi = cfg.maxEvaluationRangeMeters;
  return p < lo ? lo : (p > hi ? hi : p);
}

/// In-place quickselect: returns the `k`-th smallest value of [a] (0-based).
/// Average O(n); median-of-three pivot; handles all-equal values. Finite
/// inputs only (callers filter non-finite values first).
double _selectKth(Float64List a, int k) {
  final n = a.length;
  if (n == 0) {
    return 0.0;
  }
  final target = k < 0 ? 0 : (k >= n ? n - 1 : k);
  var lo = 0;
  var hi = n - 1;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    if (a[mid] < a[lo]) {
      final t = a[lo];
      a[lo] = a[mid];
      a[mid] = t;
    }
    if (a[hi] < a[lo]) {
      final t = a[lo];
      a[lo] = a[hi];
      a[hi] = t;
    }
    if (a[hi] < a[mid]) {
      final t = a[mid];
      a[mid] = a[hi];
      a[hi] = t;
    }
    final pivot = a[mid];
    var i = lo;
    var j = hi;
    while (i <= j) {
      while (a[i] < pivot) {
        i++;
      }
      while (a[j] > pivot) {
        j--;
      }
      if (i <= j) {
        final t = a[i];
        a[i] = a[j];
        a[j] = t;
        i++;
        j--;
      }
    }
    if (target <= j) {
      hi = j;
    } else if (target >= i) {
      lo = i;
    } else {
      return a[target];
    }
  }
  return a[lo];
}

/// Occupied cells plus their empty 8-neighbours — the only cells ever
/// enumerated. Open space not touching occupied space is never materialised.
List<_Candidate> _buildCandidates(_GridState grid) {
  final map = <int, _Candidate>{};
  final occupied = grid.occupied;
  for (var i = 0; i < occupied.length; i++) {
    final agg = occupied[i];
    final key = _cellKey(agg.ix, agg.iy);
    final existing = map[key];
    if (existing != null) {
      // It was added earlier as an empty neighbour of another occupied cell.
      existing.agg = agg;
    } else {
      map[key] = _Candidate(agg.ix, agg.iy, agg);
    }
    for (var dy = -1; dy <= 1; dy++) {
      for (var dx = -1; dx <= 1; dx++) {
        if (dx == 0 && dy == 0) {
          continue;
        }
        final nk = _cellKey(agg.ix + dx, agg.iy + dy);
        if (!map.containsKey(nk)) {
          map[nk] = _Candidate(agg.ix + dx, agg.iy + dy, null);
        }
      }
    }
  }
  return map.values.toList(growable: false);
}

/// Fills nearest-pose distances (3D and horizontal) and [CoverageCell.passCount]
/// for every candidate in one pass over the time-sorted poses.
///
/// `passCount`: poses are time-ordered and pass indices are non-decreasing, so
/// counting a pass each time the within-range pose's pass index differs from
/// the last counted one yields exactly "number of distinct passes with at least
/// one pose within R_eval".
void _evaluateCandidates(
  List<_Candidate> candidates,
  _PoseSeries ps,
  double baseline,
  double rEval,
  CoverageConfig cfg,
) {
  final poseCount = ps.count;
  final pus = ps.us;
  final pvs = ps.vs;
  final phs = ps.hs;
  final ppass = ps.passOfPose;
  final cell = cfg.cellMeters;
  final r2 = rEval * rEval;

  for (var ci = 0; ci < candidates.length; ci++) {
    final c = candidates[ci];
    final cu = (c.ix + 0.5) * cell;
    final cv = (c.iy + 0.5) * cell;
    var bestH2 = double.infinity;
    var best3 = double.infinity;
    var passes = 0;
    var lastPass = -1;
    for (var j = 0; j < poseCount; j++) {
      final du = cu - pus[j];
      final dv = cv - pvs[j];
      final d2 = du * du + dv * dv;
      if (d2 < bestH2) {
        bestH2 = d2;
      }
      if (d2 <= r2) {
        final pass = ppass[j];
        if (pass != lastPass) {
          lastPass = pass;
          passes++;
        }
      }
      final dh = baseline - phs[j];
      final d3 = d2 + dh * dh;
      if (d3 < best3) {
        best3 = d3;
      }
    }
    c.nearestHorizontal = math.sqrt(bestH2);
    c.nearest3D = math.sqrt(best3);
    c.passCount = passes;
  }
}

/// Computes the median raw count of the occupied 8-neighbours of `(ix, iy)`;
/// `0` when none of the 8 neighbours is occupied.
double _neighborMedian(_GridState grid, int ix, int iy) {
  final counts = <int>[];
  for (var dy = -1; dy <= 1; dy++) {
    for (var dx = -1; dx <= 1; dx++) {
      if (dx == 0 && dy == 0) {
        continue;
      }
      final n = grid.byKey[_cellKey(ix + dx, iy + dy)];
      if (n != null) {
        counts.add(n.count);
      }
    }
  }
  if (counts.isEmpty) {
    return 0.0;
  }
  counts.sort();
  final mid = counts.length >> 1;
  if (counts.length.isOdd) {
    return counts[mid].toDouble();
  }
  return (counts[mid - 1] + counts[mid]) * 0.5;
}

/// Assigns [CoverageClass] from the measured evidence and the config rules.
void _classifyCandidates(
  List<_Candidate> candidates,
  _GridState grid,
  double rEval,
  CoverageConfig cfg,
) {
  final nearLimit = cfg.nearRangeFraction * rEval;
  final relativeSupport =
      cfg.sufficientPointCount * cfg.minNeighborSupportFraction;
  final supportFloor = math.max(cfg.weakPointCount.toDouble(), relativeSupport);
  final minPoints = cfg.sufficientPointCount;
  final minPasses = cfg.sufficientPassCount;

  for (var i = 0; i < candidates.length; i++) {
    final c = candidates[i];
    c.neighborMedian = _neighborMedian(grid, c.ix, c.iy);
    final agg = c.agg;
    if (agg == null) {
      // Empty adjacent candidate. passCount > 0 ⇔ some pose is within R_eval
      // (horizontal, cell centre). Red only inside the assessed range.
      c.coverage = c.passCount > 0
          ? CoverageClass.noEvidence
          : CoverageClass.unknown;
      continue;
    }
    final bool sufficient =
        agg.count >= minPoints &&
        c.passCount >= minPasses &&
        c.nearestHorizontal <= nearLimit + _rangeEpsilon &&
        c.neighborMedian >= supportFloor - _rangeEpsilon;
    c.coverage = sufficient ? CoverageClass.sufficient : CoverageClass.weak;
  }
}

int _classRank(CoverageClass c) {
  switch (c) {
    case CoverageClass.sufficient:
      return 0;
    case CoverageClass.weak:
      return 1;
    case CoverageClass.noEvidence:
      return 2;
    case CoverageClass.unknown:
      return 3;
  }
}

/// Trim priority: observed cells first (sufficient, then weak), then red
/// (noEvidence), then grey (unknown); within a class nearest-to-pose first,
/// then row-major. Deterministic.
int _comparePriority(_Candidate a, _Candidate b) {
  final byClass = _classRank(a.coverage).compareTo(_classRank(b.coverage));
  if (byClass != 0) {
    return byClass;
  }
  final byDistance = a.nearestHorizontal.compareTo(b.nearestHorizontal);
  if (byDistance != 0) {
    return byDistance;
  }
  final byRow = a.iy.compareTo(b.iy);
  if (byRow != 0) {
    return byRow;
  }
  return a.ix.compareTo(b.ix);
}

/// Output order: row-major (iy, then ix). Deterministic.
int _compareGridOrder(_Candidate a, _Candidate b) {
  final byRow = a.iy.compareTo(b.iy);
  if (byRow != 0) {
    return byRow;
  }
  return a.ix.compareTo(b.ix);
}

/// Returns a sanitised copy of [c] (never throws on degenerate values).
CoverageConfig _sanitizeConfig(CoverageConfig c) {
  double positive(double v, double fallback) =>
      v.isFinite && v > 0 ? v : fallback;
  double fraction(double v, double fallback) {
    if (!v.isFinite) {
      return fallback;
    }
    return v < 0 ? 0 : (v > 1 ? 1 : v);
  }

  int atLeastOne(int v, int fallback) => v < 1 ? fallback : v;
  int nonNegative(int v, int fallback) => v < 0 ? fallback : v;

  var cell = positive(c.cellMeters, 1.0);
  if (cell < 0.05) {
    cell = 0.05;
  } else if (cell > 100.0) {
    cell = 100.0;
  }
  final minRange = positive(c.minEvaluationRangeMeters, 3.0);
  var maxRange = positive(c.maxEvaluationRangeMeters, 25.0);
  if (maxRange < minRange) {
    maxRange = minRange;
  }
  return CoverageConfig(
    cellMeters: cell,
    passGapSeconds: positive(c.passGapSeconds, 3.0),
    sufficientPointCount: atLeastOne(c.sufficientPointCount, 120),
    sufficientPassCount: atLeastOne(c.sufficientPassCount, 2),
    nearRangeFraction: fraction(c.nearRangeFraction, 0.6),
    weakPointCount: nonNegative(c.weakPointCount, 12),
    minNeighborSupportFraction: fraction(c.minNeighborSupportFraction, 0.25),
    baselinePercentile: fraction(c.baselinePercentile, 0.10),
    evaluationRangePercentile: fraction(c.evaluationRangePercentile, 0.95),
    evaluationRangeSampleCount: atLeastOne(c.evaluationRangeSampleCount, 20000),
    minEvaluationRangeMeters: minRange,
    maxEvaluationRangeMeters: maxRange,
    maxCells: nonNegative(c.maxCells, 0),
  );
}
