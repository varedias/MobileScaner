import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ditredi/ditredi.dart';

import 'visibility_manager.dart';

/// Phase 1 provisional chunk tuning.
///
/// These are **experimental starting values**, not final: the Phase 1
/// calibration step runs real 279k + synthetic 1M display sets through
/// several cell/target candidates and records chunk count, avg / P95 / max
/// points and AABB cull rates; final defaults are chosen from that table and
/// documented in `ViewerChunkConfig` (the `cbrt` formula below is only ONE
/// candidate generator, not the decision rule).
class ViewerChunkConfig {
  /// Phase 1 / P1-8 calibrated default (see `docs/evidence/phase1/p1-8.md`
  /// and `build/phase1_bench/chunk_calibration.json`): a fixed 2.0 m grid on
  /// both accepted datasets. Measured over 17 camera scenarios (6 post-origin
  /// first-person yaws + 6 live device-follow poses + 5 free-orbit):
  ///   real 279k (111,841 display): 583 chunks, avg 191.8 / P95 811 / max 2,738
  ///     points, build ~39 ms, first-person+live AABB point cull avg 57.2%
  ///     (worst 35.4%);
  ///   synthetic 1M (509,544 display): 1,048 chunks, avg 486.2 / P95 969 /
  ///     max 1,448 points, build ~158 ms, first-person+live cull avg 78.2%.
  /// vs fixed 4 m: 171 / 216 chunks, avg 654 / 2,359, max 7,031 / 6,809,
  ///   cull 48.9% / 72.9%; vs the old auto-cbrt candidate (minChunks 128):
  ///   only 62 / 48 chunks (occupied cells ≪ minChunks³), avg 1,804 / 10,616,
  ///   max 12,462 / 23,426, cull 40.9% / 65.6%; fixed 1 m exceeded maxChunks
  ///   on the 1M set (4,153 > 2,048) and built slower (~132 ms).
  /// Free-orbit whole-map framing culls ~0% by design (it frames the whole
  /// cloud); the cull numbers above are first-person + live follow. The auto
  /// cbrt candidate remains available when `cellSizeMeters` is explicitly
  /// null (tests/calibration).
  const ViewerChunkConfig({
    this.cellSizeMeters = 2.0,
    this.minCellMeters = 0.75,
    this.maxCellMeters = 8.0,
    this.targetPointsPerChunk = 12000,
    this.minChunks = 128,
    this.maxChunks = 2048,
    this.maxPointsPerChunk = 24000,
    this.liveCellMeters = 2.0,
  });

  /// Fixed cell size in metres. `null` = auto candidate (cbrt of target
  /// chunks). Explicit values are still clamped to min/max cell.
  final double? cellSizeMeters;
  final double minCellMeters;
  final double maxCellMeters;

  /// Auto candidate: target display points per chunk (drives target chunk
  /// count, and therefore the cbrt cell estimate).
  final int targetPointsPerChunk;
  final int minChunks;
  final int maxChunks;

  /// Diagnostic / future hybrid-split threshold; Phase 1 pure fixed grid does
  /// not split overfull cells (calibration reports max/P95 instead).
  final int maxPointsPerChunk;

  /// Cell used while a live preview starts from an empty display (auto cell
  /// cannot know the final extent/count yet). Configurable; calibration
  /// reports live-segment chunk stats separately.
  final double liveCellMeters;

  ViewerChunkConfig copyWith({
    double? cellSizeMeters,
    double? minCellMeters,
    double? maxCellMeters,
    int? targetPointsPerChunk,
    int? minChunks,
    int? maxChunks,
    int? maxPointsPerChunk,
    double? liveCellMeters,
  }) => ViewerChunkConfig(
    cellSizeMeters: cellSizeMeters ?? this.cellSizeMeters,
    minCellMeters: minCellMeters ?? this.minCellMeters,
    maxCellMeters: maxCellMeters ?? this.maxCellMeters,
    targetPointsPerChunk: targetPointsPerChunk ?? this.targetPointsPerChunk,
    minChunks: minChunks ?? this.minChunks,
    maxChunks: maxChunks ?? this.maxChunks,
    maxPointsPerChunk: maxPointsPerChunk ?? this.maxPointsPerChunk,
    liveCellMeters: liveCellMeters ?? this.liveCellMeters,
  );

  /// Initial cbrt candidate for a fully loaded display set.
  double resolveCellSize({
    required int displayPointCount,
    required double maxExtentMeters,
  }) {
    final explicit = cellSizeMeters;
    if (explicit != null && explicit.isFinite && explicit > 0) {
      return explicit.clamp(minCellMeters, maxCellMeters).toDouble();
    }
    final extent = maxExtentMeters.isFinite && maxExtentMeters > 0
        ? maxExtentMeters
        : 1.0;
    final target = (displayPointCount / targetPointsPerChunk).ceil().clamp(
      minChunks,
      maxChunks,
    );
    final raw = extent / math.pow(target.toDouble(), 1.0 / 3.0);
    return raw.clamp(minCellMeters, maxCellMeters).toDouble();
  }
}

/// One spatial chunk: a group of display-point indices + tight AABB.
///
/// Chunks only own `Uint32List` indices into the controller's full
/// `_displayPoints`; they never copy or mutate `Point3D`/raw data. `AABB` is
/// computed from the actual points in the chunk (tight), not from full grid
/// cell extents.
class ViewerChunk {
  ViewerChunk({
    required this.id,
    required this.ix,
    required this.iy,
    required this.iz,
    required this.bounds,
    required this.displayIndices,
    Uint32List? samplingOrder,
    this.lastAppendEpoch = 0,
  }) : samplingOrder = samplingOrder ?? displayIndices;

  /// Stable id for the lifetime of this chunk (existing chunks keep their id
  /// across live appends; new chunks get new increasing ids).
  final int id;
  final int ix, iy, iz;
  ViewerAabb bounds;

  /// Display indices in arrival/registration order (unchanged Phase 1
  /// semantics: all-visible fast path submits in this order, legacy fallback
  /// and chunk tests rely on it).
  Uint32List displayIndices;

  /// P2.7 stable sampling order. Live mapping uses the deterministic hash order
  /// (see ChunkManager `stablePriority`), with later appends merged by the same
  /// hash (old relative order never changes). Post-PCD viewing switches this to
  /// the v0.56 hierarchical octree order: each prefix first fills every
  /// occupied spatial cell at the current level before going finer. Quota-based
  /// LOD submits prefixes of this order; all-visible fast path keeps
  /// [displayIndices] order.
  Uint32List samplingOrder;

  /// P2.7: epoch of the latest live append touching this chunk (0 = initial
  /// build / not touched since). Used for the frontier quota boost.
  int lastAppendEpoch = 0;

  int get pointCount => displayIndices.length;

  @override
  String toString() =>
      'ViewerChunk#$id($ix,$iy,$iz, n=$pointCount, '
      'bounds=${bounds.minX}..${bounds.maxX})';
}

/// Summary statistics for calibration / diagnostics. Computed on demand
/// (sorting chunk counts) — never used in the per-frame path.
class ViewerChunkStats {
  const ViewerChunkStats({
    required this.chunkCount,
    required this.pointCount,
    required this.cellSizeMeters,
    required this.minPoints,
    required this.averagePoints,
    required this.p95Points,
    required this.maxPoints,
    required this.estimatedIndexBytes,
  });

  final int chunkCount;
  final int pointCount;
  final double cellSizeMeters;
  final int minPoints;
  final double averagePoints;
  final int p95Points;
  final int maxPoints;
  final int estimatedIndexBytes;
}

/// Fixed-grid spatial chunk index over the viewer's display points.
///
/// * `buildFromDisplayPoints`: full spatial re-bucket (load / density change /
///   preview session reset). O(display points), no `Point3D` copies.
/// * `appendDisplayRange`: local-only update for live preview appends — only
///   the new indices are bucketed, only touched chunks get a new index array
///   and AABB; untouched chunks keep object identity and data.
/// * `clear`: drops the index (raw/display data lifecycle stays in the
///   controller).
///
/// Cell size is configurable (`ViewerChunkConfig.cellSizeMeters`) or derived
/// from the loaded display set by [ViewerChunkConfig.resolveCellSize]; a live
/// preview starting from an empty display uses `liveCellMeters` until the next
/// full rebuild (load / density change / new preview session).
class ChunkManager {
  ChunkManager({ViewerChunkConfig config = const ViewerChunkConfig()})
    : _config = config;

  final ViewerChunkConfig _config;

  ViewerChunkConfig get config => _config;

  final List<ViewerChunk> _chunks = <ViewerChunk>[];
  final List<ViewerAabb> _boxes = <ViewerAabb>[];

  /// Grid key → index in [_chunks]/[_boxes] (O(1) lookup for local appends).
  final Map<int, int> _indexByKey = <int, int>{};
  double _cellSize = 1.0;
  int _nextId = 0;
  int _displayCount = 0;
  int _buildCount = 0;
  int _generation = 0;
  int _appendEpoch = 0;
  bool _hierarchicalSampling = false;

  /// Increments on every full rebuild or clear (chunk ids/order reset).
  int get generation => _generation;

  /// Increments on every non-empty `appendDisplayRange` (one live tick).
  int get appendEpoch => _appendEpoch;
  bool get hierarchicalSampling => _hierarchicalSampling;

  /// v0.56: switches the per-chunk LOD sampling order between the live hash
  /// order and a hierarchical world-space (octree breadth-first) order.
  ///
  /// Post-PCD viewing uses the hierarchy so a budget prefix samples every
  /// occupied spatial cell at the current level before going to finer levels:
  /// the thinned cloud is spatially uniform instead of random/hash-patched.
  /// Live mapping keeps the hash order. If [displayPoints] is supplied and the
  /// mode changes after data exists, chunks/orders are rebuilt with the new
  /// ordering.
  void setHierarchicalSampling(bool enabled, {List<Point3D>? displayPoints}) {
    if (_hierarchicalSampling == enabled) return;
    _hierarchicalSampling = enabled;
    if (displayPoints != null && displayPoints.isNotEmpty) {
      buildFromDisplayPoints(displayPoints);
    }
  }

  /// P2.7 stable sampling order: fixed deterministic hash of the display index
  /// (odd 32-bit multiplicative hash = permutation on 32 bits → uniform,
  /// unique, no ties). Independent of chunk/arrival order and recomputed only
  /// within the touched chunk; a point's rank can change only when new points
  /// are inserted into its own chunk.
  static int stablePriority(int displayIndex) =>
      (displayIndex * 0x9E3779B1) & 0xFFFFFFFF;

  static int _comparePriority(int a, int b) {
    final pa = stablePriority(a);
    final pb = stablePriority(b);
    if (pa != pb) return pa.compareTo(pb);
    return a.compareTo(b);
  }

  /// Merge two stable-priority-sorted index sequences (linear, no re-sort of
  /// the old sequence). Returns a new Uint32List; old sequence is untouched.
  static Uint32List _mergeStable(Uint32List oldIndices, List<int> added) {
    final b = List<int>.of(added)..sort(_comparePriority);
    final out = Uint32List(oldIndices.length + b.length);
    var i = 0, j = 0, k = 0;
    while (i < oldIndices.length && j < b.length) {
      final a = oldIndices[i];
      final c = b[j];
      if (_comparePriority(a, c) <= 0) {
        out[k++] = a;
        i++;
      } else {
        out[k++] = c;
        j++;
      }
    }
    while (i < oldIndices.length) {
      out[k++] = oldIndices[i++];
    }
    while (j < b.length) {
      out[k++] = b[j++];
    }
    return out;
  }

  List<ViewerChunk> get chunks => _chunks;

  /// AABBs aligned with [chunks]; read by VisibilityManager. Entries are
  /// replaced when a chunk's bounds change (append touches only that chunk).
  List<ViewerAabb> get boxes => _boxes;

  double get cellSizeMeters => _cellSize;
  int get displayPointCount => _displayCount;
  bool get hasChunks => _chunks.isNotEmpty;

  /// Number of full rebuilds (diagnostics/tests: live append must not bump).
  int get debugBuildCount => _buildCount;

  static const int _gridLimit = 1 << 20;

  static int _gridKey(int ix, int iy, int iz) =>
      ((ix + _gridLimit) << 42) | ((iy + _gridLimit) << 21) | (iz + _gridLimit);

  static int _gridCoord(double v, double cell) {
    final c = (v / cell).floor();
    return c.clamp(-_gridLimit, _gridLimit - 1);
  }

  static double _maxExtentOf(List<Point3D> points, int start, int count) {
    if (count <= 0) return 0;
    var minX = double.infinity, minY = double.infinity, minZ = double.infinity;
    var maxX = double.negativeInfinity;
    var maxY = double.negativeInfinity;
    var maxZ = double.negativeInfinity;
    for (var i = start; i < start + count; i++) {
      final p = points[i].position;
      if (p.x < minX) minX = p.x;
      if (p.x > maxX) maxX = p.x;
      if (p.y < minY) minY = p.y;
      if (p.y > maxY) maxY = p.y;
      if (p.z < minZ) minZ = p.z;
      if (p.z > maxZ) maxZ = p.z;
    }
    return math.max(maxX - minX, math.max(maxY - minY, maxZ - minZ));
  }

  /// Full rebuild from the complete display list (viewer-space `Point3D`).
  void buildFromDisplayPoints(List<Point3D> displayPoints) {
    _buildCount++;
    _generation++;
    _appendEpoch = 0;
    _chunks.clear();
    _boxes.clear();
    _indexByKey.clear();
    _nextId = 0;
    _displayCount = displayPoints.length;
    if (displayPoints.isEmpty) {
      _cellSize = _config.cellSizeMeters ?? _config.liveCellMeters;
      return;
    }
    final maxExtent = _maxExtentOf(displayPoints, 0, displayPoints.length);
    _cellSize = _config.resolveCellSize(
      displayPointCount: displayPoints.length,
      maxExtentMeters: maxExtent,
    );
    // Bucket indices by spatial cell (spatial, not array-order based).
    final buckets = <int, _ChunkBuild>{};
    for (var i = 0; i < displayPoints.length; i++) {
      final p = displayPoints[i].position;
      final ix = _gridCoord(p.x, _cellSize);
      final iy = _gridCoord(p.y, _cellSize);
      final iz = _gridCoord(p.z, _cellSize);
      final key = _gridKey(ix, iy, iz);
      final b = buckets.putIfAbsent(
        key,
        () => _ChunkBuild(ix: ix, iy: iy, iz: iz),
      );
      b.add(i, p.x, p.y, p.z);
    }
    // Deterministic chunk order: sort by grid key (x, then y, then z).
    final sortedKeys = buckets.keys.toList()..sort();
    for (final key in sortedKeys) {
      final b = buckets[key]!;
      // P2.7: displayIndices keeps arrival order (Phase 1 all-visible order
      // invariant), while a separate hash-sorted samplingOrder drives LOD
      // prefixes (any prefix = uniform subset of this world cell).
      final arrival = Uint32List.fromList(b.indices);
      final ordered = _hierarchicalSampling
          ? _hierarchicalOrder(displayPoints, b.indices, b.toAabb())
          : Uint32List.fromList(
              List<int>.of(b.indices)..sort(_comparePriority),
            );
      final chunk = ViewerChunk(
        id: _nextId++,
        ix: b.ix,
        iy: b.iy,
        iz: b.iz,
        bounds: b.toAabb(),
        displayIndices: arrival,
        samplingOrder: ordered,
      );
      _indexByKey[key] = _chunks.length;
      _chunks.add(chunk);
      _boxes.add(chunk.bounds);
    }
  }

  /// Live local append: buckets ONLY [startIndex, startIndex + count) of
  /// [displayPoints] (which must already contain the newly appended points and
  /// have length >= startIndex + count). Existing chunks' index arrays are
  /// copied only when the chunk is touched; untouched chunk objects, AABBs and
  /// index arrays are preserved. No full rebuild, no point copies.
  void appendDisplayRange(
    List<Point3D> displayPoints, {
    required int startIndex,
    required int count,
  }) {
    _displayCount = displayPoints.length;
    if (count <= 0) return;
    final end = startIndex + count;
    assert(startIndex >= 0 && end <= displayPoints.length);
    if (_chunks.isEmpty) {
      // A live preview started from an empty display: choose the configured
      // live cell once; existing chunks keep their cell on later appends.
      _cellSize = _config.cellSizeMeters ?? _config.liveCellMeters;
    }
    // Collect new indices per cell key (usually a handful of keys per tick).
    _appendEpoch++;
    final touched = <int, _ChunkBuild>{};
    for (var i = startIndex; i < end; i++) {
      final p = displayPoints[i].position;
      final ix = _gridCoord(p.x, _cellSize);
      final iy = _gridCoord(p.y, _cellSize);
      final iz = _gridCoord(p.z, _cellSize);
      final key = _gridKey(ix, iy, iz);
      // P2-3: explicit lookup instead of putIfAbsent closure — live ticks append
      // thousands of points; avoids allocating a closure per raw point.
      var build = touched[key];
      if (build == null) {
        build = _ChunkBuild(ix: ix, iy: iy, iz: iz);
        touched[key] = build;
      }
      build.add(i, p.x, p.y, p.z);
    }
    for (final entry in touched.entries) {
      final key = entry.key;
      final add = entry.value;
      final existingIndex = _indexByKey[key] ?? -1;
      if (existingIndex >= 0) {
        final old = _chunks[existingIndex];
        // P2.7: displayIndices appends new indices at the end (arrival order,
        // old prefix stable); samplingOrder merges this chunk's old stable
        // order with the NEW points only. Old points keep relative order;
        // other chunks untouched; no global re-stride. Only a touched chunk
        // gets new index arrays + AABB.
        final mergedArrival = Uint32List(
          old.displayIndices.length + add.indices.length,
        );
        mergedArrival.setRange(
          0,
          old.displayIndices.length,
          old.displayIndices,
        );
        mergedArrival.setRange(
          old.displayIndices.length,
          mergedArrival.length,
          add.indices,
        );
        old.displayIndices = mergedArrival;
        old.lastAppendEpoch = _appendEpoch;
        old.bounds = _unionBounds(old.bounds, add);
        old.samplingOrder = _hierarchicalSampling
            ? _hierarchicalOrder(displayPoints, old.displayIndices, old.bounds)
            : _mergeStable(old.samplingOrder, add.indices);
        _boxes[existingIndex] = old.bounds;
      } else {
        final arrival = Uint32List.fromList(add.indices);
        final ordered = _hierarchicalSampling
            ? _hierarchicalOrder(displayPoints, add.indices, add.toAabb())
            : Uint32List.fromList(
                List<int>.of(add.indices)..sort(_comparePriority),
              );
        final chunk = ViewerChunk(
          id: _nextId++,
          ix: add.ix,
          iy: add.iy,
          iz: add.iz,
          bounds: add.toAabb(),
          displayIndices: arrival,
          samplingOrder: ordered,
          lastAppendEpoch: _appendEpoch,
        );
        _indexByKey[key] = _chunks.length;
        _chunks.add(chunk);
        _boxes.add(chunk.bounds);
      }
    }
  }

  static ViewerAabb _unionBounds(ViewerAabb a, _ChunkBuild add) => ViewerAabb(
    minX: math.min(a.minX, add.minX),
    minY: math.min(a.minY, add.minY),
    minZ: math.min(a.minZ, add.minZ),
    maxX: math.max(a.maxX, add.maxX),
    maxY: math.max(a.maxY, add.maxY),
    maxZ: math.max(a.maxZ, add.maxZ),
  );

  /// Hierarchical (octree breadth-first) order: at every level one
  /// centre-nearest representative is emitted per occupied sub-cell, then that
  /// cell splits into 8 children for the next level. A prefix therefore has at
  /// most one selected point per occupied cell at each spatial scale; denser
  /// regions do not get more points until every coarser cell has a
  /// representative. This is what makes post-view LOD evenly sparse.
  static Uint32List _hierarchicalOrder(
    List<Point3D> points,
    List<int> indices,
    ViewerAabb bounds,
  ) {
    if (indices.isEmpty) return Uint32List(0);
    if (indices.length == 1) return Uint32List.fromList(indices);
    final out = Uint32List(indices.length);
    var outLen = 0;
    var current = <_UniformCell>[
      _UniformCell(bounds, 0, 0, 0, 0, List<int>.of(indices)),
    ];
    const maxDepth = 14;
    while (current.isNotEmpty) {
      final next = <_UniformCell>[];
      for (final cell in current) {
        final members = cell.members;
        if (members.isEmpty) continue;
        final b = cell.bounds;
        final cx = (b.minX + b.maxX) * 0.5;
        final cy = (b.minY + b.maxY) * 0.5;
        final cz = (b.minZ + b.maxZ) * 0.5;
        var bestPos = 0;
        var bestDist = double.infinity;
        var bestIndex = members[0];
        for (var j = 0; j < members.length; j++) {
          final index = members[j];
          final p = points[index].position;
          final dx = p.x - cx, dy = p.y - cy, dz = p.z - cz;
          final d2 = dx * dx + dy * dy + dz * dz;
          if (d2 < bestDist - 1e-18 ||
              ((d2 - bestDist).abs() <= 1e-18 && index < bestIndex)) {
            bestDist = d2;
            bestIndex = index;
            bestPos = j;
          }
        }
        out[outLen++] = members[bestPos];
        if (members.length == 1) continue;
        if (cell.level >= maxDepth) {
          for (var j = 0; j < members.length; j++) {
            if (j != bestPos) out[outLen++] = members[j];
          }
          continue;
        }
        final buckets = <List<int>?>[
          null,
          null,
          null,
          null,
          null,
          null,
          null,
          null,
        ];
        for (var j = 0; j < members.length; j++) {
          if (j == bestPos) continue;
          final index = members[j];
          final p = points[index].position;
          final octant =
              (p.x >= cx ? 4 : 0) | (p.y >= cy ? 2 : 0) | (p.z >= cz ? 1 : 0);
          (buckets[octant] ??= <int>[]).add(index);
        }
        for (var octant = 0; octant < 8; octant++) {
          final bucket = buckets[octant];
          if (bucket == null || bucket.isEmpty) continue;
          final upperX = (octant & 4) != 0;
          final upperY = (octant & 2) != 0;
          final upperZ = (octant & 1) != 0;
          next.add(
            _UniformCell(
              ViewerAabb(
                minX: upperX ? cx : b.minX,
                minY: upperY ? cy : b.minY,
                minZ: upperZ ? cz : b.minZ,
                maxX: upperX ? b.maxX : cx,
                maxY: upperY ? b.maxY : cy,
                maxZ: upperZ ? b.maxZ : cz,
              ),
              cell.level + 1,
              (cell.ix << 1) | (upperX ? 1 : 0),
              (cell.iy << 1) | (upperY ? 1 : 0),
              (cell.iz << 1) | (upperZ ? 1 : 0),
              bucket,
            ),
          );
        }
      }
      // A level may be only partially selected by the chunk quota. Visit its
      // cells in bit-reversed Morton order (least-significant coordinate bits
      // first) so a prefix spreads across the whole chunk instead of filling
      // one spatial corner; without this, whole regions looked missing.
      if (next.length > 1) {
        next.sort((a, b) {
          final c = _levelOrderKey(
            a,
            a.level,
          ).compareTo(_levelOrderKey(b, b.level));
          if (c != 0) return c;
          final x = a.ix.compareTo(b.ix);
          if (x != 0) return x;
          final y = a.iy.compareTo(b.iy);
          if (y != 0) return y;
          return a.iz.compareTo(b.iz);
        });
      }
      current = next;
    }
    assert(outLen == indices.length);
    return out;
  }

  /// Bit-reversed Morton order used below: for level L and cell bits
  /// (z0,y0,x0,z1,y1,x1,...), the LSB of z is the most significant key bit,
  /// etc. Prefixes therefore alternate across opposite octants/spatial cells.
  static int _levelOrderKey(_UniformCell cell, int level) {
    var key = 0;
    for (var i = 0; i < level; i++) {
      final octant =
          (((cell.iz >> i) & 1) << 2) |
          (((cell.iy >> i) & 1) << 1) |
          ((cell.ix >> i) & 1);
      key = (key << 3) | _spreadOctant(octant);
    }
    return key;
  }

  /// Complementary corner order for one 3-bit octant. Round-robin prefixes
  /// therefore alternate opposite corners and both halves of every axis; raw
  /// 0..7 order would put the first four extra points only in the lower-z half.
  static int _spreadOctant(int octant) => switch (octant) {
    0 => 0,
    7 => 1,
    4 => 2,
    3 => 3,
    2 => 4,
    5 => 5,
    6 => 6,
    1 => 7,
    _ => octant,
  };

  void clear() {
    _generation++;
    _appendEpoch = 0;
    _chunks.clear();
    _boxes.clear();
    _indexByKey.clear();
    _displayCount = 0;
    _nextId = 0;
  }

  /// Calibration / diagnostics only (allocates + sorts chunk counts).
  ViewerChunkStats stats() {
    final n = _chunks.length;
    if (n == 0) {
      return ViewerChunkStats(
        chunkCount: 0,
        pointCount: 0,
        cellSizeMeters: _cellSize,
        minPoints: 0,
        averagePoints: 0,
        p95Points: 0,
        maxPoints: 0,
        estimatedIndexBytes: 0,
      );
    }
    final counts = <int>[for (final c in _chunks) c.pointCount]..sort();
    final total = counts.fold<int>(0, (a, b) => a + b);
    // Nearest-rank P95: ceil(0.95*n)-1 (documented in the Phase 1 report).
    final p95Index = (0.95 * n).ceil() - 1;
    return ViewerChunkStats(
      chunkCount: n,
      pointCount: total,
      cellSizeMeters: _cellSize,
      minPoints: counts.first,
      averagePoints: total / n,
      p95Points: counts[p95Index.clamp(0, n - 1)],
      maxPoints: counts.last,
      // Uint32 indices + approximate per-chunk object overhead is not included
      // here; this is the exact index payload only.
      estimatedIndexBytes: total * 4,
    );
  }
}

class _ChunkBuild {
  _ChunkBuild({required this.ix, required this.iy, required this.iz});

  final int ix, iy, iz;
  final List<int> indices = <int>[];
  double minX = double.infinity, minY = double.infinity, minZ = double.infinity;
  double maxX = double.negativeInfinity;
  double maxY = double.negativeInfinity;
  double maxZ = double.negativeInfinity;

  void add(int index, double x, double y, double z) {
    indices.add(index);
    if (x < minX) minX = x;
    if (x > maxX) maxX = x;
    if (y < minY) minY = y;
    if (y > maxY) maxY = y;
    if (z < minZ) minZ = z;
    if (z > maxZ) maxZ = z;
  }

  ViewerAabb toAabb() => ViewerAabb(
    minX: minX,
    minY: minY,
    minZ: minZ,
    maxX: maxX,
    maxY: maxY,
    maxZ: maxZ,
  );
}

class _UniformCell {
  const _UniformCell(
    this.bounds,
    this.level,
    this.ix,
    this.iy,
    this.iz,
    this.members,
  );

  final ViewerAabb bounds;
  final int level;
  final int ix, iy, iz;
  final List<int> members;
}
