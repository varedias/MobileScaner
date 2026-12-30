import 'dart:typed_data';

import 'chunk_manager.dart';
import 'viewer_settings.dart';
import 'visibility_manager.dart';

/// Snapshot of what the renderer should draw this frame (Phase 1 + P2.7).
///
/// Metric semantics (never mix these):
/// * [visibleChunkPointCount] — Σ pointCount of chunks passing the AABB /
///   frustum test (plus, on live-follow frames only, chunks still held by the
///   visibility hysteresis for a few plan updates). Before point-level
///   clipping, selection mask and sampling; ignores them.
/// * [submittedPointCount] — points the cloud figure will actually iterate and
///   write into the vertex buffers: visible-chunk points filtered by the
///   selection mask and selected by the stable world-cell sampler (or, on the
///   legacy path, the gesture/render stride). Excludes axes/trajectory/ring.
/// * `visiblePointCount` is NOT stored here: it can only be known after each
///   point is transformed and passed through `viewPort.isVectorVisible` during
///   the paint (ChunkedPointCloud3D callback → controller).
///
/// [allVisible] is true when culling is unavailable/unusable (null frustum,
/// zero viewport, no chunks) — metrics fall back to the full display/chunk
/// counts and nothing may be hidden on such a frame.
class ViewerRenderPlan {
  int generation = 0;
  bool usesChunkPath = false;
  bool allVisible = true;
  int visibleChunkCount = 0;

  /// P2.7: how many entries at the start of [visibleChunkIndices] passed the
  /// raw AABB/frustum test this frame. Entries after this count are chunks
  /// still held by the live visibility hysteresis (raw-invisible, out of
  /// frustum); candidates/submitted normally exclude them via quota trimming.
  int rawVisibleChunkCount = 0;

  int visibleChunkPointCount = 0;
  int submittedPointCount = 0;

  /// Effective down-sampling divisor for UI/diagnostics: 1 when every
  /// candidate is submitted, otherwise `ceil(candidates / submitted)`.
  /// P2.7: this is no longer a modulo stride applied to a global candidate
  /// ordinal; the actual submitted set is [submittedDisplayIndices] when
  /// [stableSampling] is true. Kept as a derived display divisor so the
  /// existing `画质降采样` / `交互降采样` UI remains truthful and no API breaks.
  int submittedStride = 1;

  /// Point budget applied on this frame: the interaction budget while
  /// [interacting], otherwise the persistent render-only quality budget
  /// ([kViewerStaticRenderPointLimit]). 0 when no chunk path exists.
  int pointBudget = 0;

  /// True when this plan came from an active camera gesture (interaction LOD
  /// budget); false for static / live-follow persistent-budget frames.
  bool interacting = false;

  /// P2.7: true when [submittedDisplayIndices] is the authoritative submitted
  /// set (world-cell stable sampler). Legacy / hand-built plans (tests) leave
  /// this false and the cloud figure applies the old ordinal stride itself.
  bool stableSampling = false;

  /// Number of valid entries at the start of [submittedDisplayIndices].
  int submittedIndexCount = 0;

  Uint32List _visibleChunkIndices = Uint32List(0);

  /// The first [visibleChunkCount] entries are indices into
  /// `ChunkManager.chunks` (ascending chunk index order — deterministic).
  Uint32List get visibleChunkIndices => _visibleChunkIndices;

  Uint32List _submittedDisplayIndices = Uint32List(0);

  /// P2.7 stable submitted display indices (reused buffer; valid prefix is
  /// `0 .. submittedIndexCount`). Only meaningful when [stableSampling].
  Uint32List get submittedDisplayIndices => _submittedDisplayIndices;

  void _resetMetrics() {
    usesChunkPath = false;
    allVisible = true;
    visibleChunkCount = 0;
    rawVisibleChunkCount = 0;
    visibleChunkPointCount = 0;
    submittedPointCount = 0;
    submittedStride = 1;
    pointBudget = 0;
    interacting = false;
    stableSampling = false;
    submittedIndexCount = 0;
  }
}

/// Phase 1 + P2.7 render scheduler: ChunkManager + frustum → ViewerRenderPlan.
///
/// Phase 1: cull chunks through [VisibilityManager], compute the three counter
/// inputs, reuse typed buffers.
///
/// Phase 2.7 (P1 — temporal stability): the submitted set is no longer chosen
/// by a global candidate ordinal modulo a stride. Visible chunks are stable
/// world-space cells; each chunk's `displayIndices` is kept in a fixed
/// priority order (see `ChunkManager.stablePriority`), and the render budget is
/// distributed as continuous **per-chunk quotas** (prefixes of those stable
/// orders):
///   * candidates ≤ budget → submit everything (no LOD);
///   * otherwise → 1 base point per visible non-empty chunk (coverage), then
///     fill the remaining budget proportionally to each chunk's extra count,
///     with a frontier weight for chunks touched by the latest live append;
///   * a chunk's selected prefix is independent of other chunks' order and of
///     appends elsewhere; only tail points of chunks whose quota changes (or
///     in-chunk prefix boundary shifts from new same-chunk points) can churn;
///   * live-follow only: recently visible chunks are held for
///     [kViewerLiveChunkVisibilityHoldFrames] plan updates (culling hysteresis).
/// The explicit submitted list is written to [ViewerRenderPlan] so the cloud
/// figure does not re-derive selection (no ordinal phase, paint iterates only
/// the selected points).
class PointCloudRenderScheduler {
  final VisibilityManager _visibility = VisibilityManager();
  final ViewerRenderPlan plan = ViewerRenderPlan();
  int _lastVisibleChunkCapacity = 0;

  VisibilityManager get visibility => _visibility;

  // P2.7 state (reused typed buffers; no per-frame allocations except a small
  // sort of ≤ visibleChunkCount indices for quota remainder distribution).
  int _planFrame = 0;
  int _chunkGeneration = -1;
  Int32List _lastSeenFrame = Int32List(0);
  Int32List _rawSeenFrame = Int32List(0);
  Uint32List _visibleScratch = Uint32List(0);
  Int32List _candidateCounts = Int32List(0);
  Int32List _quotas = Int32List(0);
  Float64List _remainders = Float64List(0);
  Float64List _weights = Float64List(0);
  Int32List _oldQuotas = Int32List(0);
  Uint8List _isFrontier = Uint8List(0);
  final List<int> _remainderOrder = <int>[];
  final List<int> _trimOrder = <int>[];

  // P2.7 sticky quota hysteresis: per chunk index (aligned with
  // ChunkManager.chunks) the quota selected in the previous plan update.
  // `_quotaFrame[i] == _planFrame - 1` means the value is from the previous
  // plan and may be retained; hidden chunks naturally expire (not used).
  Int32List _stickyQuota = Int32List(0);
  Int32List _quotaFrame = Int32List(0);
  Uint8List? _lastMask;

  void _ensureChunkState(int chunksLength) {
    if (_lastSeenFrame.length < chunksLength) {
      final oldLen = _lastSeenFrame.length;
      final newLen = chunksLength < 16
          ? 16
          : chunksLength + (chunksLength >> 2);
      final last = Int32List(newLen);
      final raw = Int32List(newLen);
      last.fillRange(0, newLen, -1);
      raw.fillRange(0, newLen, -1);
      last.setRange(0, oldLen, _lastSeenFrame);
      raw.setRange(0, oldLen, _rawSeenFrame);
      _lastSeenFrame = last;
      _rawSeenFrame = raw;
      final sticky = Int32List(newLen);
      final qFrame = Int32List(newLen);
      qFrame.fillRange(0, newLen, -1);
      sticky.setRange(0, oldLen, _stickyQuota);
      qFrame.setRange(0, oldLen, _quotaFrame);
      _stickyQuota = sticky;
      _quotaFrame = qFrame;
    }
  }

  void _resetStabilityState() {
    _planFrame = 0;
    _chunkGeneration = -1;
    _lastSeenFrame = Int32List(0);
    _rawSeenFrame = Int32List(0);
    _stickyQuota = Int32List(0);
    _quotaFrame = Int32List(0);
    _lastMask = null;
  }

  void _clearPlan() {
    plan._resetMetrics();
  }

  /// Recomputes [plan] in place and returns it.
  ///
  /// * [chunkManager] null / no chunks → `usesChunkPath=false` (controller
  ///   keeps the legacy full-list rendering path + fallback metrics);
  /// * [frustum] null / unusable → all chunks visible (fallback, no culling);
  /// * [selectedMask] (one entry per display index, non-zero = selected) is
  ///   optional; when present it filters candidates for both counts and the
  ///   stable submitted list; selection *computation* stays on full display;
  /// * [interacting] selects the interaction budget; static / live-follow uses
  ///   the persistent quality budget;
  /// * [visibilityHoldFrames] > 0 enables live-follow chunk culling hysteresis;
  ///   pass 0 for static/post frames (exact Phase 1 AABB culling semantics);
  /// * [frontierWeight] multiplies the quota weight of chunks touched by the
  ///   latest live append (frontier share); 1.0 disables the boost.
  /// * [uniformInteraction] (v0.32 post-result viewer): while [interacting]
  ///   and candidates exceed the budget, submit an **evenly spaced
  ///   (Bresenham) subset in arrival order** instead of the stable hash
  ///   quotas. P2.7's hash quota gives temporal stability but looks like a
  ///   random sparse pattern while orbiting the post-view; evenly spaced
  ///   sampling keeps the thinned cloud uniform. Static frames are unaffected
  ///   (post static submits everything when it fits the budget).
  ViewerRenderPlan update({
    required ChunkManager? chunkManager,
    required ViewerFrustum? frustum,
    bool interacting = false,
    int interactionPointLimit = kViewerInteractionPointLimit,
    int staticPointLimit = kViewerStaticRenderPointLimit,
    Uint8List? selectedMask,
    int visibilityHoldFrames = 0,
    double frontierWeight = kViewerLiveFrontierWeight,
    bool uniformInteraction = false,
  }) {
    plan.generation++;
    if (chunkManager == null || chunkManager.chunks.isEmpty) {
      _resetStabilityState();
      _clearPlan();
      return plan;
    }
    final chunks = chunkManager.chunks;
    final chunkCount = chunks.length;
    if (_chunkGeneration != chunkManager.generation) {
      _chunkGeneration = chunkManager.generation;
      _planFrame = 0;
      _lastSeenFrame = Int32List(0);
      _rawSeenFrame = Int32List(0);
      _ensureChunkState(chunkCount);
      _quotaFrame.fillRange(0, _quotaFrame.length, -1);
    }
    _ensureChunkState(chunkCount);
    _planFrame++;
    // Selection changes candidate counts → quota hysteresis resets (recompute).
    if (!identical(_lastMask, selectedMask)) {
      _lastMask = selectedMask;
      _quotaFrame.fillRange(0, _quotaFrame.length, -1);
    }

    // ---- 1) visibility (AABB/frustum) + live hysteresis ----------------
    final rawVisible = _visibility.selectVisible(
      frustum: frustum,
      boxes: chunkManager.boxes,
    );
    final rawBuffer = _visibility.buffer;
    final allVisible = frustum == null || !frustum.isUsable;
    plan.usesChunkPath = true;
    plan.allVisible = allVisible;
    plan.rawVisibleChunkCount = rawVisible;

    if (_visibleScratch.length < chunkCount) {
      _visibleScratch = Uint32List(chunkCount + (chunkCount >> 2) + 16);
    }
    var visCount = 0;
    for (var k = 0; k < rawVisible; k++) {
      final idx = rawBuffer[k];
      _rawSeenFrame[idx] = _planFrame;
      _lastSeenFrame[idx] = _planFrame;
      _visibleScratch[visCount++] = idx;
    }
    if (visibilityHoldFrames > 0 && !allVisible) {
      for (var idx = 0; idx < chunkCount; idx++) {
        if (_rawSeenFrame[idx] == _planFrame) continue;
        final last = _lastSeenFrame[idx];
        if (last >= 0 && _planFrame - last <= visibilityHoldFrames) {
          _visibleScratch[visCount++] = idx;
        }
      }
    }
    // Keep the raw visibility order for chunks passing the AABB/frustum test
    // (Phase 1 invariant/tests); held chunks are appended in ascending chunk
    // index order. Quota membership is per world chunk and independent of this
    // order; submitted-list order follows this chunk order.
    if (_lastVisibleChunkCapacity < visCount) {
      _lastVisibleChunkCapacity = visCount;
      plan._visibleChunkIndices = Uint32List(visCount);
    }
    plan.visibleChunkCount = visCount;
    if (_candidateCounts.length < visCount) {
      final cap = visCount + (visCount >> 2) + 16;
      _candidateCounts = Int32List(cap);
      _quotas = Int32List(cap);
      _remainders = Float64List(cap);
      _weights = Float64List(cap);
      _oldQuotas = Int32List(cap);
      _isFrontier = Uint8List(cap);
    }

    // ---- 2) candidate counts (mask-aware) ------------------------------
    final outVisible = plan._visibleChunkIndices;
    var visiblePoints = 0;
    var candidates = 0;
    final mask = selectedMask;
    for (var p = 0; p < visCount; p++) {
      final chunkIndex = _visibleScratch[p];
      outVisible[p] = chunkIndex;
      final chunk = chunks[chunkIndex];
      visiblePoints += chunk.pointCount;
      int count;
      if (mask == null) {
        count = chunk.pointCount;
      } else {
        count = 0;
        final indices = chunk.displayIndices;
        for (var j = 0; j < indices.length; j++) {
          if (mask[indices[j]] != 0) count++;
        }
      }
      _candidateCounts[p] = count;
      candidates += count;
    }
    if (candidates == 0) {
      plan
        ..visibleChunkPointCount = visiblePoints
        ..submittedPointCount = 0
        ..submittedStride = 1
        ..pointBudget = interacting
            ? (interactionPointLimit > 0
                  ? interactionPointLimit
                  : kViewerInteractionPointLimit)
            : (staticPointLimit > 0
                  ? staticPointLimit
                  : kViewerStaticRenderPointLimit)
        ..interacting = interacting
        ..stableSampling = true
        ..submittedIndexCount = 0;
      return plan;
    }

    final int limit;
    if (interacting) {
      limit = interactionPointLimit > 0
          ? interactionPointLimit
          : kViewerInteractionPointLimit;
    } else {
      limit = staticPointLimit > 0
          ? staticPointLimit
          : kViewerStaticRenderPointLimit;
    }
    if (plan._submittedDisplayIndices.length < limit) {
      plan._submittedDisplayIndices = Uint32List(
        limit < 16 ? 16 : limit + (limit >> 3),
      );
    }
    final submitted = plan._submittedDisplayIndices;
    var submittedCount = 0;

    // ---- 3) budget allocation ------------------------------------------
    if (candidates <= limit) {
      // Fast path: everything fits → submit all candidates, no LOD. Old
      // submitted points remain; appended points simply add. Arrival order is
      // kept here so all-visible output stays byte-identical to the Phase 1
      // Dynamic fallback (and all-visible tests).
      for (var p = 0; p < visCount; p++) {
        final chunkIndex = _visibleScratch[p];
        final chunk = chunks[chunkIndex];
        final indices = chunk.displayIndices;
        if (mask == null) {
          final c = indices.length;
          submitted.setRange(submittedCount, submittedCount + c, indices);
          submittedCount += c;
        } else {
          for (var j = 0; j < indices.length; j++) {
            final index = indices[j];
            if (mask[index] != 0) submitted[submittedCount++] = index;
          }
        }
        _stickyQuota[chunkIndex] = _candidateCounts[p];
        _quotaFrame[chunkIndex] = _planFrame;
      }
    } else if (interacting && uniformInteraction) {
      // v0.32 post-result interaction LOD: uniform (evenly spaced) thinning
      // in candidate/arrival order. One Bresenham accumulator over the visible
      // candidates selects exactly `limit` points spread uniformly through
      // the ordinal sequence — no hash randomness, no clustered head/tail.
      // Chunks are visited in `_visibleScratch` order and each chunk's
      // `displayIndices` is arrival order, so the thinned cloud keeps an even
      // spatial rhythm while the camera moves. This path is transient: once
      // the gesture ends, the post static plan submits ALL visible points.
      var accumulator = 0;
      for (var p = 0; p < visCount; p++) {
        final chunkIndex = _visibleScratch[p];
        final indices = chunks[chunkIndex].displayIndices;
        if (mask == null) {
          for (var j = 0; j < indices.length; j++) {
            accumulator += limit;
            if (accumulator >= candidates) {
              accumulator -= candidates;
              submitted[submittedCount++] = indices[j];
            }
          }
        } else {
          for (var j = 0; j < indices.length; j++) {
            final index = indices[j];
            if (mask[index] == 0) continue;
            accumulator += limit;
            if (accumulator >= candidates) {
              accumulator -= candidates;
              submitted[submittedCount++] = index;
            }
          }
        }
      }
    } else {
      // v0.58 post-view density normalization: cap every visible chunk at the
      // same target density, while leaving chunks that already have fewer
      // points completely unchanged. The previous proportional-by-count quota
      // kept the original dense/sparse ratio, so dense regions stayed dense and
      // sparse regions were still thinned. Water-filling the cap below gives
      // every dense chunk the same quota and keeps sparse chunks at 100%.
      if (chunkManager.hierarchicalSampling) {
        _assignDensityCapQuotas(visCount, limit);
      } else {
        // P2.7 sticky world-cell quotas (prefixes of each chunk's stable hash
        // samplingOrder) with:
        //   * coverage base: ≥1 point per raw-visible non-empty chunk;
        //   * sticky old quota: keep what was submitted last plan update (no
        //     global rebalance / no phase shift from appends elsewhere);
        //   * frontier reserve: latest-append chunks get ≥ frontier share;
        //   * headroom is grown proportionally (frontier-weighted) — additions
        //     only, so old selected prefixes are retained;
        //   * over-budget: trim held (out-of-frustum) chunks first to 0, then
        //     the largest non-frontier/old quotas down to base, then frontier
        //     quotas down to base — only tails of a few chunks are removed;
        //   * quota hysteresis = sticky retention; culling hysteresis = held
        //     chunks (visibilityHoldFrames) above.
        var nonEmpty = 0;
        for (var p = 0; p < visCount; p++) {
          if (_candidateCounts[p] > 0) nonEmpty++;
        }
        final base = nonEmpty <= limit ? 1 : 0;
        final epoch = chunkManager.appendEpoch;
        var frontierCandidates = 0;
        for (var p = 0; p < visCount; p++) {
          final idx = _visibleScratch[p];
          final count = _candidateCounts[p];
          final rawVisibleNow = _rawSeenFrame[idx] == _planFrame;
          final oldQ = _quotaFrame[idx] == _planFrame - 1
              ? _stickyQuota[idx].clamp(0, count)
              : 0;
          var q = 0;
          if (count > 0) {
            q = rawVisibleNow ? (oldQ > base ? oldQ : base) : oldQ;
            if (q > count) q = count;
          }
          _oldQuotas[p] = oldQ;
          _quotas[p] = q;
          final isFrontier =
              rawVisibleNow &&
              epoch > 0 &&
              chunks[idx].lastAppendEpoch == epoch &&
              frontierWeight.isFinite &&
              frontierWeight > 0;
          _isFrontier[p] = isFrontier ? 1 : 0;
          if (isFrontier) frontierCandidates += count;
        }
        var sumQ = 0;
        for (var p = 0; p < visCount; p++) {
          sumQ += _quotas[p];
        }

        // Frontier reserve: latest-append chunks get at least this share of the
        // budget (distributed proportionally to their candidate counts).
        if (frontierCandidates > 0 && kViewerLiveFrontierBudgetPermille > 0) {
          var frontierCount = 0;
          for (var p = 0; p < visCount; p++) {
            if (_isFrontier[p] != 0) frontierCount++;
          }
          var target = (limit * kViewerLiveFrontierBudgetPermille / 1000)
              .round();
          if (target < base * frontierCount) target = base * frontierCount;
          if (target > frontierCandidates) target = frontierCandidates;
          var frontierSum = 0;
          for (var p = 0; p < visCount; p++) {
            if (_isFrontier[p] == 0) continue;
            final count = _candidateCounts[p];
            var share = (target * count / frontierCandidates).floor();
            if (share < base) share = base;
            if (share > count) share = count;
            if (_quotas[p] < share) {
              final add = share - _quotas[p];
              _quotas[p] = share;
              sumQ += add;
            }
            frontierSum += _quotas[p];
          }
          var frontierNeed = target - frontierSum;
          // Rounding remainder: +1 round-robin over frontier chunks with room.
          if (frontierNeed > 0) {
            for (var pass = 0; pass < 2 && frontierNeed > 0; pass++) {
              for (var p = 0; p < visCount && frontierNeed > 0; p++) {
                if (_isFrontier[p] == 0) continue;
                if (_quotas[p] < _candidateCounts[p]) {
                  _quotas[p]++;
                  sumQ++;
                  frontierNeed--;
                }
              }
            }
          }
        }

        // Grow with spare headroom (additions only; old prefixes stay selected).
        if (sumQ < limit) {
          final headroom = limit - sumQ;
          var totalWeight = 0.0;
          for (var p = 0; p < visCount; p++) {
            final idx = _visibleScratch[p];
            final cap = _candidateCounts[p] - _quotas[p];
            if (cap <= 0 || _rawSeenFrame[idx] != _planFrame) {
              _weights[p] = 0.0;
              continue;
            }
            final w = cap * (_isFrontier[p] != 0 ? frontierWeight : 1.0);
            _weights[p] = w;
            totalWeight += w;
          }
          if (totalWeight > 0) {
            var added = 0;
            for (var p = 0; p < visCount; p++) {
              final w = _weights[p];
              if (w <= 0) {
                _remainders[p] = 0.0;
                continue;
              }
              final cap = _candidateCounts[p] - _quotas[p];
              final exact = headroom * w / totalWeight;
              var whole = exact.floor();
              if (whole > cap) whole = cap;
              _remainders[p] = exact - whole;
              if (whole > 0) {
                _quotas[p] += whole;
                added += whole;
              }
            }
            var leftover = headroom - added;
            if (leftover > 0) {
              _remainderOrder.clear();
              for (var p = 0; p < visCount; p++) {
                if (_quotas[p] < _candidateCounts[p]) _remainderOrder.add(p);
              }
              _remainderOrder.sort((a, b) {
                final r = _remainders[b].compareTo(_remainders[a]);
                return r != 0 ? r : a.compareTo(b);
              });
              for (var k = 0; k < _remainderOrder.length && leftover > 0; k++) {
                final p = _remainderOrder[k];
                if (_quotas[p] >= _candidateCounts[p]) continue;
                _quotas[p]++;
                leftover--;
              }
              added += headroom - added - leftover;
            }
            sumQ += added;
          }
        }

        // Over budget: trim tails, held/out-of-frustum chunks first.
        if (sumQ > limit) {
          var excess = sumQ - limit;

          void trimTo(int Function(int p) floorFor, bool Function(int p) pick) {
            if (excess <= 0) return;
            _trimOrder.clear();
            for (var p = 0; p < visCount; p++) {
              if (!pick(p)) continue;
              final floor = floorFor(p);
              if (_quotas[p] > floor) _trimOrder.add(p);
            }
            _trimOrder.sort((a, b) {
              final c = _quotas[b].compareTo(_quotas[a]);
              return c != 0 ? c : a.compareTo(b);
            });
            for (var k = 0; k < _trimOrder.length && excess > 0; k++) {
              final p = _trimOrder[k];
              final floor = floorFor(p);
              if (_quotas[p] <= floor) continue;
              var take = _quotas[p] - floor;
              if (take > excess) take = excess;
              _quotas[p] -= take;
              excess -= take;
            }
          }

          // 1) held chunks (not raw-visible this frame) → 0; off-frustum points
          //    would be clipped by the paint anyway; do not spend visible budget.
          trimTo(
            (p) => 0,
            (p) => _rawSeenFrame[_visibleScratch[p]] != _planFrame,
          );
          // 2) non-frontier raw-visible chunks → base; largest quotas first (the
          //    chunks that were previously boosted/large give back their tails;
          //    never-frontier small chunks are usually untouched).
          trimTo((p) => base, (p) => _isFrontier[p] == 0);
          // 3) frontier chunks → base if still over.
          trimTo((p) => base, (p) => _isFrontier[p] != 0);
          // 4) last resort (e.g. more chunks than budget with base 0).
          trimTo((p) => 0, (p) => true);
          sumQ = 0;
          for (var p = 0; p < visCount; p++) {
            sumQ += _quotas[p];
          }
        }
      }

      // Build the explicit submitted list: prefix of each chunk's stable order.
      for (var p = 0; p < visCount; p++) {
        final idx = _visibleScratch[p];
        final q = _quotas[p];
        _stickyQuota[idx] = q;
        _quotaFrame[idx] = _planFrame;
        if (q <= 0) continue;
        // Quota-based LOD uses the chunk's stable hash order prefix.
        final indices = chunks[idx].samplingOrder;
        if (mask == null) {
          final take = q > indices.length ? indices.length : q;
          submitted.setRange(submittedCount, submittedCount + take, indices);
          submittedCount += take;
        } else {
          var taken = 0;
          for (var j = 0; j < indices.length && taken < q; j++) {
            final index = indices[j];
            if (mask[index] != 0) {
              submitted[submittedCount++] = index;
              taken++;
            }
          }
        }
      }
    }

    plan
      ..visibleChunkPointCount = visiblePoints
      ..submittedPointCount = submittedCount
      ..submittedStride = (submittedCount > 0 && submittedCount < candidates)
          ? ((candidates + submittedCount - 1) ~/ submittedCount)
          : 1
      ..pointBudget = limit
      ..interacting = interacting
      ..stableSampling = true
      ..submittedIndexCount = submittedCount;
    return plan;
  }

  /// v0.58: water-fill a uniform per-chunk point cap for post-view hierarchical
  /// sampling. `q_i = min(count_i, cap)`; sparse chunks below the cap keep every
  /// point, dense chunks are thinned to the same absolute quota. The cap is the
  /// largest integer whose capped total fits [limit]; the sub-cap remainder is
  /// assigned one extra point to dense chunks (differences ≤1 point).
  void _assignDensityCapQuotas(int visCount, int limit) {
    var maxCount = 0;
    for (var p = 0; p < visCount; p++) {
      final count = _candidateCounts[p];
      if (count > maxCount) maxCount = count;
    }
    var low = 0;
    var high = maxCount;
    while (low < high) {
      final mid = (low + high + 1) >> 1;
      var total = 0;
      for (var p = 0; p < visCount; p++) {
        final count = _candidateCounts[p];
        total += count < mid ? count : mid;
      }
      if (total <= limit) {
        low = mid;
      } else {
        high = mid - 1;
      }
    }
    var assigned = 0;
    for (var p = 0; p < visCount; p++) {
      final count = _candidateCounts[p];
      final quota = count < low ? count : low;
      _quotas[p] = quota;
      _oldQuotas[p] = 0;
      _isFrontier[p] = 0;
      assigned += quota;
    }
    var remaining = limit - assigned;
    for (var p = 0; p < visCount && remaining > 0; p++) {
      if (_quotas[p] < _candidateCounts[p]) {
        _quotas[p]++;
        remaining--;
      }
    }
  }

  void clear() {
    _visibility.clear();
    _resetStabilityState();
    _clearPlan();
  }
}
