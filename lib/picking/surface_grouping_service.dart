// v0.40 picking architecture — phase 2: depth layering + local spatial
// clustering service.
//
// Independent of Flutter widgets and of the controller: it consumes a pool of
// existing raw point candidates (ViewerPickCandidate) plus a camera-space depth
// frame (CameraDepthAxis, source metres) and returns independent
// SurfaceCandidate groups. It does NOT fit planes and does NOT change the
// existing v0.38 confirm path.
//
// Pipeline (all thresholds in camera-space metres, never a single fixed depth):
//   1. Cap/deduplicate input deterministically (maxInputCandidates budget).
//   2. Estimate adaptive scales from the analysed candidates:
//        - spacing: median 3D nearest-neighbour distance (density + point
//          spacing + distance scale);
//        - noise: median local depth-plane residual (robust to a tilted plane).
//   3. Depth layering: sort by camera-space depth and split only at depth gaps
//      larger than
//        max(spacingFactor*spacing, noiseFactor*noise,
//            relativeFloor*medianDepth, floor).
//      Continuous tilted surfaces produce no gap larger than the adaptive
//      threshold in sorted depth (adjacent depths are sampled along the
//      surface); parallel front/back surfaces do produce a clear gap. Because
//      any cross-layer 3D distance is >= the depth gap, a split gap above this
//      threshold also guarantees that the layers are spatially separated by
//      more than spacing/noise scale — no fixed distance is used.
//   4. Local spatial clustering: inside each depth layer, connected components
//      with an adaptive 3D radius max(clusterSpacingFactor*spacing,
//      clusterNoiseFactor*noise, clusterFloor). Same-depth but spatially
//      separated structures therefore become separate groups.
//   5. Build SurfaceCandidate groups with deterministic IDs
//      `surface-l<layer+1>-g<group+1>`, representative depth (median camera
//      depth), centroid/support/quality, sorted stable member order.
import 'dart:math' as math;

import 'package:vector_math/vector_math_64.dart' as vm;

import '../viewer/point_cloud_viewer.dart' show ViewerPickCandidate;
import 'camera_depth_axis.dart';
import 'surface_candidate.dart';
import 'surface_grouping_result.dart';
import 'planar_patch_splitter.dart';
import 'surface_quality.dart';

/// Tunables for [SurfaceGroupingService]. All distance thresholds are metres.
///
/// The default multipliers were chosen so that dense/tilted single surfaces
/// stay connected, clear front/back gaps split, and noise inflates the
/// tolerance instead of causing false splits. They are adaptive formulas —
/// there is no fixed 10 cm (or any other single) depth threshold.
class SurfaceGroupingConfig {
  const SurfaceGroupingConfig({
    this.maxInputCandidates = 1024,
    this.noiseNeighborCount = 8,
    this.depthGapSpacingMultiplier = 2.0,
    this.depthGapNoiseMultiplier = 3.0,
    this.depthGapRelativeFloor = 0.01,
    this.depthGapFloorMeters = 0.01,
    this.clusterSpacingMultiplier = 2.4,
    this.clusterNoiseMultiplier = 2.4,
    this.clusterFloorMeters = 0.03,
    this.minSpacingMeters = 0.005,
    this.enablePlanarSplit = false,
  }) : assert(maxInputCandidates >= 1),
       assert(noiseNeighborCount >= 1),
       assert(depthGapSpacingMultiplier > 0),
       assert(depthGapNoiseMultiplier >= 0),
       assert(depthGapRelativeFloor >= 0),
       assert(depthGapFloorMeters >= 0),
       assert(clusterSpacingMultiplier > 0),
       assert(clusterNoiseMultiplier >= 0),
       assert(clusterFloorMeters >= 0),
       assert(minSpacingMeters > 0);

  /// Service-level input cap. Inputs larger than this are deterministically
  /// reduced (nearest screen distance first, then depth, then display index)
  /// before any O(n²) pass. 1024 bounds the neighbour/cluster budget.
  final int maxInputCandidates;

  /// Number of nearest neighbours used for local spacing / noise estimates.
  final int noiseNeighborCount;

  /// Depth-gap threshold = spacing × this multiplier.
  final double depthGapSpacingMultiplier;

  /// Depth-gap threshold = local noise × this multiplier.
  final double depthGapNoiseMultiplier;

  /// Depth-gap threshold floor relative to median camera depth (distance scale).
  final double depthGapRelativeFloor;

  /// Absolute small floor for the depth-gap threshold (metres).
  final double depthGapFloorMeters;

  /// Within-layer clustering radius = spacing × this multiplier.
  final double clusterSpacingMultiplier;

  /// Within-layer clustering radius = noise × this multiplier.
  final double clusterNoiseMultiplier;

  /// Absolute small floor for the clustering radius (metres).
  final double clusterFloorMeters;

  /// Lower bound applied to the spacing estimate (metres) so degenerate tiny
  /// inputs cannot produce zero thresholds.
  final double minSpacingMeters;

  /// Measurement path (v0.54): after depth/spatial clustering, split a cluster
  /// into distinct plane orientations (e.g. a wall and floor touching at a
  /// corner). Off by default so the generic grouping contract/tests remain the
  /// phase-2 depth+spatial model.
  final bool enablePlanarSplit;
}

class _Obs {
  _Obs({
    required this.raw,
    required this.sx,
    required this.sy,
    required this.sz,
    required this.x,
    required this.y,
    required this.depth,
    required this.screenDistance,
  }) : displayIndex = raw.displayIndex;

  final ViewerPickCandidate raw;
  final int displayIndex;
  final double sx;
  final double sy;
  final double sz;

  /// Camera-plane lateral coords (x: right, y: up) in metres.
  final double x;
  final double y;

  /// Camera-space depth in metres along camera forward.
  final double depth;
  final double screenDistance;
}

class SurfaceGroupingService {
  const SurfaceGroupingService({this.config = const SurfaceGroupingConfig()});

  final SurfaceGroupingConfig config;

  SurfaceGroupingResult analyze(
    List<ViewerPickCandidate> candidates, {
    required CameraDepthAxis camera,
  }) {
    final sw = Stopwatch()..start();
    final inputCount = candidates.length;
    final forward = camera.forwardSource;
    final origin = camera.originSource;

    // Deterministic orthonormal camera-plane basis around forward. The roll of
    // this basis is irrelevant for distances/slopes; only depth depends on
    // forward (and depth itself is basis-independent).
    final ref = forward.z.abs() < 0.9
        ? vm.Vector3(0, 0, 1)
        : vm.Vector3(1, 0, 0);
    var right = forward.cross(ref);
    if (right.length2 < 1e-18) {
      right = forward.cross(vm.Vector3(0, 1, 0));
    }
    right.normalize();
    final up = right.cross(forward)..normalize();

    // 1) Validate + camera coords for every eligible raw candidate.
    final valid = <_Obs>[];
    for (final raw in candidates) {
      final p = raw.sourcePosition;
      if (!_isFinite(p)) continue;
      final dx = p.x - origin.x;
      final dy = p.y - origin.y;
      final dz = p.z - origin.z;
      valid.add(
        _Obs(
          raw: raw,
          sx: p.x,
          sy: p.y,
          sz: p.z,
          x: right.x * dx + right.y * dy + right.z * dz,
          y: up.x * dx + up.y * dy + up.z * dz,
          depth: forward.x * dx + forward.y * dy + forward.z * dz,
          screenDistance: raw.screenDistance.isFinite
              ? raw.screenDistance
              : double.infinity,
        ),
      );
    }
    final invalidCount = inputCount - valid.length;

    // Deterministic cap: nearest screen distance first (existing candidate
    // relevance), then camera depth, then display index. Never a pre-12 cut.
    valid.sort((a, b) {
      var c = a.screenDistance.compareTo(b.screenDistance);
      if (c != 0) return c;
      c = a.depth.compareTo(b.depth);
      if (c != 0) return c;
      return a.displayIndex.compareTo(b.displayIndex);
    });
    final analyzed = valid.length > config.maxInputCandidates
        ? valid.sublist(0, config.maxInputCandidates)
        : valid;
    final cappedCount = valid.length - analyzed.length;
    final n = analyzed.length;

    if (n == 0) {
      sw.stop();
      return SurfaceGroupingResult(
        groups: const <SurfaceCandidate>[],
        layers: const <DepthLayer>[],
        stats: SurfaceGroupingStats(
          inputCandidateCount: inputCount,
          validCandidateCount: valid.length,
          analyzedCandidateCount: 0,
          invalidCandidateCount: invalidCount,
          cappedCandidateCount: cappedCount,
          layerCount: 0,
          groupCount: 0,
          spacingEstimateMeters: 0,
          noiseEstimateMeters: 0,
          depthGapThresholdMeters: 0,
          clusterRadiusMeters: 0,
          medianDepthMeters: 0,
          neighborDistanceChecks: 0,
          elapsedMicroseconds: sw.elapsedMicroseconds,
        ),
      );
    }

    var checks = 0;

    // 2) Adaptive scale estimates: nearest-neighbour spacing + local noise.
    final noiseK = math.min(config.noiseNeighborCount, n - 1);
    final nnDistances = List<double>.filled(n, 0);
    final noiseResiduals = <double>[];
    for (var i = 0; i < n; i++) {
      final nearestIdx = <int>[];
      final nearestD2 = <double>[];
      final a = analyzed[i];
      for (var j = 0; j < n; j++) {
        if (i == j) continue;
        checks++;
        final b = analyzed[j];
        final dx = a.x - b.x;
        final dy = a.y - b.y;
        final dz = a.depth - b.depth;
        final d2 = dx * dx + dy * dy + dz * dz;
        final insertCap = math.max(1, noiseK);
        if (nearestIdx.length < insertCap || d2 < nearestD2.last) {
          // Insert ascending; bounded by noiseK (or 1 when n == 2).
          var pos = nearestD2.length;
          while (pos > 0 && d2 < nearestD2[pos - 1]) {
            pos--;
          }
          if (pos < insertCap) {
            nearestIdx.insert(pos, j);
            nearestD2.insert(pos, d2);
            if (nearestD2.length > insertCap) {
              nearestIdx.removeLast();
              nearestD2.removeLast();
            }
          }
        }
      }
      if (nearestD2.isNotEmpty) nnDistances[i] = math.sqrt(nearestD2[0]);
      if (noiseK >= 3 && nearestIdx.length >= 3) {
        final rms = _localDepthResidual(analyzed, i, nearestIdx);
        if (rms.isFinite) noiseResiduals.add(rms);
      }
    }
    final rawSpacing = n >= 2 ? _median(nnDistances) : 0.0;
    final spacing = math.max(rawSpacing, config.minSpacingMeters);
    final noise = noiseResiduals.isEmpty ? 0.0 : _median(noiseResiduals);
    final depths = <double>[for (final o in analyzed) o.depth];
    final medianDepth = _median(depths);

    // 3) Depth layering (adaptive gap threshold).
    final gapThreshold = math.max(
      math.max(
        config.depthGapSpacingMultiplier * spacing,
        config.depthGapNoiseMultiplier * noise,
      ),
      math.max(
        config.depthGapRelativeFloor * medianDepth.abs(),
        config.depthGapFloorMeters,
      ),
    );
    final clusterRadius = math.max(
      math.max(
        config.clusterSpacingMultiplier * spacing,
        config.clusterNoiseMultiplier * noise,
      ),
      config.clusterFloorMeters,
    );

    final depthOrder = List<int>.generate(n, (i) => i)
      ..sort((a, b) {
        final c = analyzed[a].depth.compareTo(analyzed[b].depth);
        if (c != 0) return c;
        return analyzed[a].displayIndex.compareTo(analyzed[b].displayIndex);
      });
    final layersIdx = <List<int>>[];
    var current = <int>[depthOrder.first];
    for (var k = 1; k < depthOrder.length; k++) {
      final prev = depthOrder[k - 1];
      final idx = depthOrder[k];
      if (analyzed[idx].depth - analyzed[prev].depth > gapThreshold) {
        layersIdx.add(current);
        current = <int>[];
      }
      current.add(idx);
    }
    layersIdx.add(current);

    // 4) Local 3D connected-component clustering inside each depth layer.
    final groups = <SurfaceCandidate>[];
    final depthLayers = <DepthLayer>[];
    for (var layerIndex = 0; layerIndex < layersIdx.length; layerIndex++) {
      final layer = layersIdx[layerIndex];
      final parent = <int, int>{for (final i in layer) i: i};
      int find(int x) {
        var r = x;
        while (parent[r]! != r) {
          r = parent[r]!;
        }
        var c = x;
        while (parent[c]! != r) {
          final next = parent[c]!;
          parent[c] = r;
          c = next;
        }
        return r;
      }

      for (var ai = 0; ai < layer.length; ai++) {
        final a = analyzed[layer[ai]];
        for (var bi = ai + 1; bi < layer.length; bi++) {
          checks++;
          final b = analyzed[layer[bi]];
          final dx = a.x - b.x;
          final dy = a.y - b.y;
          final dz = a.depth - b.depth;
          if (dx * dx + dy * dy + dz * dz <= clusterRadius * clusterRadius) {
            final ra = find(layer[ai]);
            final rb = find(layer[bi]);
            if (ra != rb) parent[rb] = ra;
          }
        }
      }
      final components = <int, List<int>>{};
      for (final i in layer) {
        components.putIfAbsent(find(i), () => <int>[]).add(i);
      }
      final spatialClusters = components.values.toList();
      final clusters = <List<int>>[];
      for (final cluster in spatialClusters) {
        if (!config.enablePlanarSplit || cluster.length < 12) {
          clusters.add(cluster);
          continue;
        }
        final patchPoints = <vm.Vector3>[
          for (final i in cluster)
            vm.Vector3(analyzed[i].sx, analyzed[i].sy, analyzed[i].sz),
        ];
        final planarParts = const PlanarPatchSplitter().split(
          patchPoints,
          spacingMeters: spacing,
        );
        if (planarParts.length <= 1) {
          clusters.add(cluster);
          continue;
        }
        for (final part in planarParts) {
          clusters.add(<int>[for (final local in part) cluster[local]]);
        }
      }
      clusters.sort((a, b) {
        final ca = _centroidOf(analyzed, a);
        final cb = _centroidOf(analyzed, b);
        var c = ca.$1.compareTo(cb.$1);
        if (c != 0) return c;
        c = ca.$2.compareTo(cb.$2);
        if (c != 0) return c;
        c = ca.$3.compareTo(cb.$3);
        if (c != 0) return c;
        return _minDisplayIndex(
          analyzed,
          a,
        ).compareTo(_minDisplayIndex(analyzed, b));
      });

      final layerGroupIds = <String>[];
      for (
        var clusterIndex = 0;
        clusterIndex < clusters.length;
        clusterIndex++
      ) {
        final members = clusters[clusterIndex]
          ..sort((a, b) {
            final c = analyzed[a].displayIndex.compareTo(
              analyzed[b].displayIndex,
            );
            if (c != 0) return c;
            return a.compareTo(b);
          });
        final id = 'surface-l${layerIndex + 1}-g${clusterIndex + 1}';
        final quality = _buildQuality(analyzed, members, spacing, noise);
        final memberDepths = <double>[
          for (final i in members) analyzed[i].depth,
        ];
        final repDepth = _median(memberDepths);
        final group = SurfaceCandidate(
          id: id,
          kind: SurfaceKind.unknown,
          rawCandidates: <ViewerPickCandidate>[
            for (final i in members) analyzed[i].raw,
          ],
          label: '层 ${layerIndex + 1} · 组 ${clusterIndex + 1}',
          confidence: quality.score,
          representativeDepthMeters: repDepth,
          geometricQuality: quality,
        );
        groups.add(group);
        layerGroupIds.add(id);
      }

      final layerDepths = <double>[for (final i in layer) analyzed[i].depth];
      depthLayers.add(
        DepthLayer(
          index: layerIndex,
          candidateCount: layer.length,
          minDepthMeters: _min(layerDepths),
          maxDepthMeters: _max(layerDepths),
          medianDepthMeters: _median(layerDepths),
          groupIds: layerGroupIds,
        ),
      );
    }

    sw.stop();
    return SurfaceGroupingResult(
      groups: groups,
      layers: depthLayers,
      stats: SurfaceGroupingStats(
        inputCandidateCount: inputCount,
        validCandidateCount: valid.length,
        analyzedCandidateCount: n,
        invalidCandidateCount: invalidCount,
        cappedCandidateCount: cappedCount,
        layerCount: depthLayers.length,
        groupCount: groups.length,
        spacingEstimateMeters: spacing,
        noiseEstimateMeters: noise,
        depthGapThresholdMeters: gapThreshold,
        clusterRadiusMeters: clusterRadius,
        medianDepthMeters: medianDepth,
        neighborDistanceChecks: checks,
        elapsedMicroseconds: sw.elapsedMicroseconds,
      ),
    );
  }

  /// RMS residual of local points to `z = a*x + b*y + c` in centered camera
  /// coords. This captures local noise while remaining robust to a tilted plane
  /// (the slope is fitted, not treated as noise). Singular local geometry
  /// (collinear / vertical depth relation) contributes no noise sample.
  static double _localDepthResidual(
    List<_Obs> pts,
    int center,
    List<int> nearestIdx,
  ) {
    final indices = <int>[center, ...nearestIdx];
    final m = indices.length;
    var mx = 0.0, my = 0.0, mz = 0.0;
    for (final i in indices) {
      final p = pts[i];
      mx += p.x;
      my += p.y;
      mz += p.depth;
    }
    mx /= m;
    my /= m;
    mz /= m;
    var sxx = 0.0, sxy = 0.0, syy = 0.0, sxz = 0.0, syz = 0.0;
    for (final i in indices) {
      final p = pts[i];
      final dx = p.x - mx;
      final dy = p.y - my;
      final dz = p.depth - mz;
      sxx += dx * dx;
      sxy += dx * dy;
      syy += dy * dy;
      sxz += dx * dz;
      syz += dy * dz;
    }
    final det = sxx * syy - sxy * sxy;
    if (!det.isFinite || det <= 1e-9 * sxx * syy || sxx <= 0 || syy <= 0) {
      return 0.0;
    }
    final a = (sxz * syy - syz * sxy) / det;
    final b = (syz * sxx - sxz * sxy) / det;
    var sum = 0.0;
    for (final i in indices) {
      final p = pts[i];
      final e = (p.depth - mz) - a * (p.x - mx) - b * (p.y - my);
      sum += e * e;
    }
    final rms = math.sqrt(sum / m);
    return rms.isFinite ? rms : 0.0;
  }

  static SurfaceQuality _buildQuality(
    List<_Obs> pts,
    List<int> members,
    double spacing,
    double noise,
  ) {
    final m = members.length;
    var cx = 0.0, cy = 0.0, cz = 0.0;
    var minD = double.infinity, maxD = -double.infinity;
    for (final i in members) {
      final o = pts[i];
      cx += o.sx;
      cy += o.sy;
      cz += o.sz;
      if (o.depth < minD) minD = o.depth;
      if (o.depth > maxD) maxD = o.depth;
    }
    cx /= m;
    cy /= m;
    cz /= m;
    var sum2 = 0.0;
    var maxSpread = 0.0;
    for (final i in members) {
      final o = pts[i];
      final dx = o.sx - cx;
      final dy = o.sy - cy;
      final dz = o.sz - cz;
      final d2 = dx * dx + dy * dy + dz * dz;
      sum2 += d2;
      if (d2 > maxSpread) maxSpread = d2;
    }
    final rmsSpread = math.sqrt(sum2 / m);
    final maxSpreadM = math.sqrt(maxSpread);
    final depthThickness = maxD - minD;

    // Transparent heuristic quality (documented in MD): support saturates at
    // 8 members; compactness relates RMS spread to 3× scene spacing; noise term
    // relates local depth residual to scene spacing. Not a calibrated
    // probability and not a plane-fit score.
    final supportScore = (m / 8.0).clamp(0.0, 1.0).toDouble();
    final compactnessScore = 1.0 / (1.0 + rmsSpread / (3.0 * spacing));
    final noiseScore = 1.0 / (1.0 + noise / spacing);
    final score =
        (0.5 * supportScore + 0.25 * compactnessScore + 0.25 * noiseScore)
            .clamp(0.0, 1.0)
            .toDouble();
    return SurfaceQuality(
      score: score,
      rmsSpreadMeters: rmsSpread,
      maxSpreadMeters: maxSpreadM,
      depthThicknessMeters: depthThickness,
      planeResidualMeters: null,
    );
  }

  static (double, double, double) _centroidOf(List<_Obs> pts, List<int> idx) {
    var x = 0.0, y = 0.0, z = 0.0;
    for (final i in idx) {
      x += pts[i].sx;
      y += pts[i].sy;
      z += pts[i].sz;
    }
    final n = idx.length;
    return (x / n, y / n, z / n);
  }

  static int _minDisplayIndex(List<_Obs> pts, List<int> idx) {
    var m = pts[idx.first].displayIndex;
    for (final i in idx) {
      if (pts[i].displayIndex < m) m = pts[i].displayIndex;
    }
    return m;
  }

  static bool _isFinite(vm.Vector3 v) =>
      v.x.isFinite && v.y.isFinite && v.z.isFinite;

  static double _median(List<double> values) {
    if (values.isEmpty) return 0;
    final sorted = List<double>.of(values)..sort();
    final mid = sorted.length ~/ 2;
    if (sorted.length.isOdd) return sorted[mid];
    return (sorted[mid - 1] + sorted[mid]) / 2.0;
  }

  static double _min(List<double> values) {
    var m = values.first;
    for (final v in values) {
      if (v < m) m = v;
    }
    return m;
  }

  static double _max(List<double> values) {
    var m = values.first;
    for (final v in values) {
      if (v > m) m = v;
    }
    return m;
  }
}
