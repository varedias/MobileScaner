// v0.42 picking architecture — phase 4: Auto Surface Snap lock state machine.
//
// Unified pick service for the UI: wraps the phase-3 SurfacePickService (AUTO
// recommendation/manual target/options) and adds the formal lock state machine:
//
//   AUTO     : auto recommendation follows the crosshair; prev/next changes the
//              manual target; `lockSurface()` locks the current target.
//   LOCKED   : a self-contained world-space constraint (SurfaceLockConstraint:
//              fitted source plane + member source points + patch radius) is
//              saved. Preview/confirm use ONLY the intersection of the current
//              crosshair camera ray with that original plane/patch. Auto never
//              jumps to another surface, even if new/closer candidates appear.
//   SWITCH   : user switches to another SurfaceCandidate while LOCKED. Old
//              constraint/preview are cleared before attempting the new target.
//              Success → LOCKED(new). Failure → SWITCH with preview=null and a
//              reason (old surface coordinates are never reused as new result).
//
// All surface choice/order/preview/confirm targets come from this service;
// page/widgets only read the immutable SurfaceSnapState and call its actions.
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset, Size;

import 'package:vector_math/vector_math_64.dart' as vm;

import '../viewer/point_cloud_viewer.dart'
    show PointCloudViewerController, ViewerPickCandidate;
import '../viewer/connected_plane_region.dart';
import 'camera_depth_axis.dart';
import 'geometric_pick_result.dart';
import 'surface_candidate.dart';
import 'surface_geometry_snap.dart';
import 'surface_grouping_service.dart';
import 'surface_grouping_result.dart';
import 'surface_lock.dart';
import 'surface_pick_service.dart';
import 'robust_plane_fit.dart';

/// Explicit phase-4 state.
enum SurfaceSnapMode { auto, locked, switching }

extension SurfaceSnapModeLabels on SurfaceSnapMode {
  String get label => switch (this) {
    SurfaceSnapMode.auto => '自动',
    SurfaceSnapMode.locked => '已锁定',
    SurfaceSnapMode.switching => '切换中',
  };
}

/// Why no reliable preview position exists (confirm must be disabled).
enum SurfacePreviewIssue {
  noReliableSurface,
  noCameraRay,
  rayParallel,
  intersectionBehindCamera,
  outsideLockedPatch,
  noPlanePointNearRay,
  surfaceNotPlanar,
  switchTargetMissing,
  switchTargetNotPlanar,
  rayIncidenceTooShallow,
  insufficientLocalSupport,
  localGeometryDegenerate,
  localFitResidualTooHigh,
}

extension SurfacePreviewIssueLabels on SurfacePreviewIssue {
  String get label => switch (this) {
    SurfacePreviewIssue.noReliableSurface => '无可靠表面',
    SurfacePreviewIssue.noCameraRay => '相机射线不可用',
    SurfacePreviewIssue.rayParallel => '准星射线与锁定表面平行',
    SurfacePreviewIssue.intersectionBehindCamera => '准星未指向前方锁定表面',
    SurfacePreviewIssue.outsideLockedPatch => '准星已移出锁定表面范围',
    SurfacePreviewIssue.noPlanePointNearRay => '准星附近没有选定平面上的点',
    SurfacePreviewIssue.surfaceNotPlanar => '表面拟合质量不足，无法锁定',
    SurfacePreviewIssue.switchTargetMissing => '目标表面不在当前候选范围内',
    SurfacePreviewIssue.switchTargetNotPlanar => '目标表面拟合质量不足，无法锁定',
    SurfacePreviewIssue.rayIncidenceTooShallow => '射线与锁定表面夹角过小，无法几何吸附',
    SurfacePreviewIssue.insufficientLocalSupport => '局部支持点不足，无法几何吸附',
    SurfacePreviewIssue.localGeometryDegenerate => '局部点集退化，无法拟合平面',
    SurfacePreviewIssue.localFitResidualTooHigh => '局部拟合残差过大（曲面/边缘/噪声）',
  };
}

/// Current reliable preview: final geometric target + surface/anchor for UI.
class SurfaceSnapPreview {
  const SurfaceSnapPreview({
    required this.result,
    required this.surface,
    required this.anchor,
    this.associationDisplayIndices = const <int>{},
  });

  final GeometricPickResult result;
  final SurfaceCandidate surface;
  final ViewerPickCandidate anchor;

  /// Display ids of the original selected group, used for UI association when
  /// the fitted inlier snapshot also contains extra local-display points.
  final Set<int> associationDisplayIndices;

  vm.Vector3 get position => result.position;
}

/// Result of lock/unlock/switch action; UI shows [message] on failure.
class SurfaceLockOutcome {
  const SurfaceLockOutcome.success()
    : success = true,
      issue = null,
      message = null;
  const SurfaceLockOutcome.failure(this.issue, this.message) : success = false;

  final bool success;
  final SurfacePreviewIssue? issue;
  final String? message;
}

/// Immutable phase-4 UI state (auto options + explicit mode/lock/preview).
class SurfaceSnapState {
  SurfaceSnapState({
    required this.autoState,
    required this.mode,
    required this.preview,
    this.lockedConstraint,
    this.lockedSurfaceId,
    this.lockedSurfaceLabel,
    this.switchTargetSurfaceId,
    this.switchTargetLabel,
    this.previewIssue,
    this.previewErrorMessage,
    this.snapNotice,
    this.switchableTargetCount = 0,
    this.rawCandidates = const <ViewerPickCandidate>[],
    this.rawCandidateIndex = 0,
    this.poolCandidates = const <ViewerPickCandidate>[],
    this.revision = 0,
  });

  const SurfaceSnapState.empty()
    : autoState = const SurfacePickState.empty(),
      mode = SurfaceSnapMode.auto,
      preview = null,
      lockedConstraint = null,
      lockedSurfaceId = null,
      lockedSurfaceLabel = null,
      switchTargetSurfaceId = null,
      switchTargetLabel = null,
      previewIssue = null,
      previewErrorMessage = null,
      snapNotice = null,
      switchableTargetCount = 0,
      rawCandidates = const <ViewerPickCandidate>[],
      rawCandidateIndex = 0,
      poolCandidates = const <ViewerPickCandidate>[],
      revision = 0;

  /// Phase-3 AUTO data: valid options front-to-back, evaluations, auto/manual
  /// target ids, adaptive grouping stats.
  final SurfacePickState autoState;
  final SurfaceSnapMode mode;

  /// Current reliable preview (null when no reliable position).
  final SurfaceSnapPreview? preview;
  final SurfacePreviewIssue? previewIssue;
  final String? previewErrorMessage;

  /// v0.43: user-facing notice when a reliable preview exists via fallback
  /// (e.g. `原始点回退：局部拟合残差过大…`). Null for geometry snaps/AUTO.
  final String? snapNotice;

  /// True when the current preview is a locked-surface raw fallback.
  bool get isRawFallback =>
      preview?.result.snapType == GeometricSnapType.lockedRawFallback;

  /// Locked world constraint / target id / label (LOCKED only).
  final SurfaceLockConstraint? lockedConstraint;
  final String? lockedSurfaceId;
  final String? lockedSurfaceLabel;

  /// Target while SWITCHING (failure or pending retry).
  final String? switchTargetSurfaceId;
  final String? switchTargetLabel;
  final int switchableTargetCount;

  /// v0.44 (phase 6): legacy raw candidates for the sparse "无可靠表面" fallback,
  /// derived from the SAME collected pool (legacy inner/depth/screen ordering,
  /// cap 12) — the page no longer calls pickCandidatesAt directly. The list is
  /// empty when there were no raw candidates near the crosshair.
  final List<ViewerPickCandidate> rawCandidates;

  /// Index of the selected raw fallback candidate (0 when list empty).
  final int rawCandidateIndex;

  /// v0.56: current crosshair candidate pool from the latest refresh. The
  /// measurement radar uses this view-local list (not the selected surface's
  /// static snapshot) so its dot layout follows the crosshair as the user aims.
  final List<ViewerPickCandidate> poolCandidates;

  /// Monotonic state revision: incremented on every real recompute/action, kept
  /// unchanged on the tiny-motion cache hit. Confirm always forces a fresh
  /// update and rejects a result that is not newer than the rendered revision.
  final int revision;

  bool get isRawFallbackMode =>
      mode == SurfaceSnapMode.auto &&
      options.isEmpty &&
      !hasReliableSurface &&
      rawCandidates.isNotEmpty;

  ViewerPickCandidate? get selectedRawCandidate {
    if (rawCandidates.isEmpty) return null;
    return rawCandidates[rawCandidateIndex.clamp(0, rawCandidates.length - 1)];
  }

  /// Copy with another raw fallback selection; increments [revision].
  SurfaceSnapState withRawSelection(int index) {
    final i = rawCandidates.isEmpty
        ? 0
        : index.clamp(0, rawCandidates.length - 1);
    return SurfaceSnapState(
      autoState: autoState,
      mode: mode,
      preview: preview,
      lockedConstraint: lockedConstraint,
      lockedSurfaceId: lockedSurfaceId,
      lockedSurfaceLabel: lockedSurfaceLabel,
      switchTargetSurfaceId: switchTargetSurfaceId,
      switchTargetLabel: switchTargetLabel,
      previewIssue: previewIssue,
      previewErrorMessage: previewErrorMessage,
      snapNotice: snapNotice,
      switchableTargetCount: switchableTargetCount,
      rawCandidates: rawCandidates,
      rawCandidateIndex: i,
      poolCandidates: poolCandidates,
      revision: revision + 1,
    );
  }

  // ---- delegated AUTO data ----
  List<SurfacePickOption> get options => autoState.options;
  List<SurfacePickEvaluation> get evaluations => autoState.evaluations;
  String? get autoRecommendedSurfaceId => autoState.autoRecommendedSurfaceId;
  String? get manualSelectedSurfaceId => autoState.manualSelectedSurfaceId;
  SurfacePickOption? get autoRecommendedOption =>
      autoState.autoRecommendedOption;
  SurfacePickOption? get manualSelectedOption => autoState.manualSelectedOption;
  SurfaceSelectionOrigin get origin => mode == SurfaceSnapMode.auto
      ? autoState.origin
      : (autoRecommendedSurfaceId != null
            ? SurfaceSelectionOrigin.auto
            : SurfaceSelectionOrigin.none);
  bool get isManualOverride =>
      mode == SurfaceSnapMode.auto && autoState.isManualOverride;
  int get validSurfaceCount => options.length;
  int get analyzedCandidateCount => autoState.analyzedCandidateCount;
  SurfaceGroupingStats? get groupingStats => autoState.groupingStats;

  bool get isLocked => mode == SurfaceSnapMode.locked;
  bool get isSwitching => mode == SurfaceSnapMode.switching;
  bool get hasReliablePreview => preview != null;
  bool get hasReliableSurface => options.isNotEmpty || preview != null;
  bool get isEmpty => options.isEmpty && preview == null;
  bool get canSwitch => mode == SurfaceSnapMode.auto
      ? autoState.canSwitch
      : switchableTargetCount > 0;

  String? get activeSurfaceId => mode == SurfaceSnapMode.switching
      ? switchTargetSurfaceId
      : mode == SurfaceSnapMode.locked
      ? lockedSurfaceId
      : autoState.activeSurfaceId;

  SurfacePickOption? get activeOption {
    final id = activeSurfaceId;
    if (id == null) return null;
    for (final o in options) {
      if (o.surface.id == id) return o;
    }
    return null;
  }

  /// Target/active index in current options; -1 if the locked/target surface is
  /// not among today's candidate groups (lock still survives by geometry).
  int get activeIndex {
    final id = activeSurfaceId;
    if (id == null) return -1;
    for (var i = 0; i < options.length; i++) {
      if (options[i].surface.id == id) return i;
    }
    return -1;
  }

  SurfaceCandidate? get activeSurface => preview?.surface;
  ViewerPickCandidate? get anchorRawCandidate => preview?.anchor;

  /// Final geometric target; in SWITCH failure preview is null → this is null
  /// (never the old locked surface's coordinates).
  GeometricPickResult? get snapResult => preview?.result;

  @override
  String toString() =>
      'SurfaceSnapState(mode=${mode.name}, valid=${options.length}, '
      'active=$activeSurfaceId, locked=$lockedSurfaceId, '
      'switchTarget=$switchTargetSurfaceId, preview=${preview != null}, '
      'issue=$previewIssue, auto=$autoRecommendedSurfaceId, '
      'manual=$manualSelectedSurfaceId)';
}

class _ViewSignature {
  const _ViewSignature({
    required this.eye,
    required this.forward,
    required this.viewerSize,
    required this.center,
    required this.poolRadius,
    required this.maxPoolCandidates,
    required this.maxScanPoints,
    required this.displayPointCount,
    required this.selectedCount,
    required this.hasSelection,
  });

  factory _ViewSignature.capture(
    PointCloudViewerController c, {
    required vm.Vector3 eye,
    required vm.Vector3 forward,
    required Offset center,
    required double poolRadius,
    required int maxPoolCandidates,
    required int maxScanPoints,
  }) => _ViewSignature(
    eye: eye,
    forward: forward,
    viewerSize: c.viewerSize,
    center: center,
    poolRadius: poolRadius,
    maxPoolCandidates: maxPoolCandidates,
    maxScanPoints: maxScanPoints,
    displayPointCount: c.displayPointCount,
    selectedCount: c.selectedCount,
    hasSelection: c.hasSelection,
  );

  final vm.Vector3 eye;
  final vm.Vector3 forward;
  final Size viewerSize;
  final Offset center;
  final double poolRadius;
  final int maxPoolCandidates;
  final int maxScanPoints;
  final int displayPointCount;
  final int selectedCount;
  final bool hasSelection;

  /// Same data/selection/params and only an imperceptible camera motion:
  /// eye moved < 0.5 mm and view direction rotated < 0.09°. Such a hit keeps
  /// the previous preview (hysteresis) without scanning/regrouping; confirm
  /// always bypasses this cache with force=true.
  bool nearlySame(_ViewSignature o) {
    if (viewerSize != o.viewerSize ||
        center != o.center ||
        poolRadius != o.poolRadius ||
        maxPoolCandidates != o.maxPoolCandidates ||
        maxScanPoints != o.maxScanPoints ||
        displayPointCount != o.displayPointCount ||
        selectedCount != o.selectedCount ||
        hasSelection != o.hasSelection) {
      return false;
    }
    if ((eye - o.eye).length > 0.0005) return false;
    final dot = forward.dot(o.forward);
    return dot >= math.cos(0.0016); // ~0.09 degrees
  }
}

class _LockedAttempt {
  const _LockedAttempt.preview(SurfaceSnapPreview this.preview, {this.notice})
    : issue = null,
      message = null;
  const _LockedAttempt.failure(SurfacePreviewIssue this.issue, this.message)
    : preview = null,
      notice = null;

  final SurfaceSnapPreview? preview;
  final SurfacePreviewIssue? issue;
  final String? message;
  final String? notice;
}

class SurfaceSnapService {
  SurfaceSnapService({
    SurfacePickConfig pickConfig = const SurfacePickConfig(),
    this.geometryConfig = const SurfaceGeometrySnapConfig(),
    this.planeFitConfig = const RobustPlaneFitConfig(),
    this.lockPatchRadiusFactor = 1.15,
    this.lockPatchMarginMeters = 0.02,
    this.lockLocalMinRadiusMeters = 0.25,
    this.lockLocalMaxRadiusMeters = 0.50,
    this.lockLocalSpacingFactor = 4.0,
  }) : _pick = SurfacePickService(
         config: pickConfig,
         groupingService: const SurfaceGroupingService(
           config: SurfaceGroupingConfig(enablePlanarSplit: true),
         ),
       ),
       _pickConfig = pickConfig,
       _geometry = SurfaceGeometrySnapper(config: geometryConfig);

  final SurfacePickService _pick;
  final SurfacePickConfig _pickConfig;
  final SurfaceGeometrySnapConfig geometryConfig;
  final RobustPlaneFitConfig planeFitConfig;
  final SurfaceGeometrySnapper _geometry;
  final double lockPatchRadiusFactor;
  final double lockPatchMarginMeters;
  final double lockLocalMinRadiusMeters;
  final double lockLocalMaxRadiusMeters;
  final double lockLocalSpacingFactor;

  SurfaceSnapState _state = const SurfaceSnapState.empty();
  SurfaceSnapMode _mode = SurfaceSnapMode.auto;
  SurfaceLockConstraint? _lockConstraint;
  SurfaceLockConstraint? _pendingSwitchConstraint;
  SurfaceCandidate? _pendingSwitchSurface;
  String? _pendingSwitchFitError;
  String? _lockedSurfaceId;
  String? _lockedSurfaceLabel;
  String? _switchTargetId;
  String? _switchTargetLabel;
  CameraRay? _lastRay;
  String? _lastActionMessage;
  List<ViewerPickCandidate> _rawCandidates = const <ViewerPickCandidate>[];
  int _rawIndex = 0;
  int? _rawSelectedDisplayIndex;
  int _revision = 0;
  _ViewSignature? _lastView;
  PointCloudViewerController? _lastController;

  /// Crosshair candidate pool from the latest update. In LOCKED v0.52 mode it
  /// is filtered by the locked plane band to find the nearest real point to
  /// the current ray (allowing picks anywhere the plane region is visible).
  List<ViewerPickCandidate> _lastPoolCandidates = const <ViewerPickCandidate>[];

  /// Manual precision override (null = automatic highest passing grade).
  /// Applies to the next lock/switch/surface fit; a reset keeps this user
  /// preference so the measurement HUD's precision selector stays in sync.
  PlaneFitQuality? forcedQuality;

  SurfaceSnapState get state => _state;
  String? get lastActionMessage => _lastActionMessage;

  double get _lockMaxPlaneRms =>
      _pickConfig.fitResidualToleranceMeters *
      (1.0 - _pickConfig.minFitQuality);

  /// Graded production locks carry their own per-tier RMS ceiling (already
  /// enforced by [RobustPlaneFit.fitGraded]); only the legacy all-points PCA
  /// constraint falls back to the pick-service residual gate.
  bool _withinLockRms(SurfaceLockConstraint constraint) =>
      constraint.quality != null ||
      constraint.planeRmsMeters <= _lockMaxPlaneRms + 1e-12;

  void reset() {
    _pick.reset();
    _mode = SurfaceSnapMode.auto;
    _lockConstraint = null;
    _pendingSwitchConstraint = null;
    _pendingSwitchSurface = null;
    _pendingSwitchFitError = null;
    _lockedSurfaceId = null;
    _lockedSurfaceLabel = null;
    _switchTargetId = null;
    _switchTargetLabel = null;
    _lastRay = null;
    _lastActionMessage = null;
    _rawCandidates = const <ViewerPickCandidate>[];
    _rawIndex = 0;
    _rawSelectedDisplayIndex = null;
    _lastView = null;
    _lastController = null;
    _lastPoolCandidates = const <ViewerPickCandidate>[];
    _state = const SurfaceSnapState.empty();
  }

  /// Collect pool near crosshair + camera depth axis + crosshair camera ray,
  /// then run auto recommendation and state machine.
  SurfaceSnapState updateFromController(
    PointCloudViewerController controller, {
    Offset? center,
    double poolRadius = 16.0,
    int maxPoolCandidates = 512,
    int maxScanPoints = 500000,
    bool force = false,
  }) {
    final c = center ?? controller.viewerSize.center(Offset.zero);
    _lastController = controller;
    // v0.55: use the ray through the actual screen centre (projection-inverse),
    // not the pivot-pointing camera-rig direction. Free-orbit panning moves the
    // visual crosshair; using the old pivot ray made selection snap to the axis
    // origin instead of the point under the crosshair.
    final centeredRay = controller.cameraRayThroughScreen(c);
    final eye =
        centeredRay?.originSource ?? controller.cameraWorldPositionSource;
    final forward =
        centeredRay?.directionSource ?? controller.cameraForwardSource;
    final sig = _ViewSignature.capture(
      controller,
      eye: eye,
      forward: forward,
      center: c,
      poolRadius: poolRadius,
      maxPoolCandidates: maxPoolCandidates,
      maxScanPoints: maxScanPoints,
    );
    // Preview hysteresis: skip the full display scan + grouping + local fit
    // when nothing but an imperceptible camera jitter changed. Confirm/lock
    // always pass force=true so no stale preview can ever be committed.
    if (!force &&
        _lastView != null &&
        _lastView!.nearlySame(sig) &&
        _state.revision > 0) {
      return _state;
    }
    final pool = controller.collectPickCandidatesAt(
      c,
      radius: poolRadius,
      maxCandidates: maxPoolCandidates,
      maxScanPoints: maxScanPoints,
    );
    final axis = CameraDepthAxis(originSource: eye, forwardSource: forward);
    final ray = CameraRay(originSource: eye, directionSource: forward);
    // "换一个" raw selection is preserved only while the view is effectively
    // unchanged. A significant camera/pivot move resets it to the candidate
    // nearest the NEW crosshair (index 0) — never keeps a stale old-view
    // candidate position/index as the target.
    final preserveRaw = _lastView != null && _lastView!.nearlySame(sig);
    _lastView = sig;
    return _update(
      pool,
      axis,
      ray,
      rawRadius: poolRadius,
      preserveRawSelection: preserveRaw,
    );
  }

  SurfaceSnapState updateFromCandidates(
    List<ViewerPickCandidate> candidates, {
    required CameraDepthAxis camera,
    CameraRay? ray,
  }) {
    _lastController = null;
    return _update(candidates, camera, ray, rawRadius: 16.0);
  }

  /// Fixture/dynamic-group entry: use an already computed grouping result.
  SurfaceSnapState updateFromGrouping(
    SurfaceGroupingResult grouping, {
    CameraRay? ray,
  }) {
    if (ray != null) _lastRay = ray;
    _lastController = null;
    _lastPoolCandidates = const <ViewerPickCandidate>[];
    _rawCandidates = const <ViewerPickCandidate>[];
    _rawIndex = 0;
    _rawSelectedDisplayIndex = null;
    _pick.updateFromGrouping(grouping);
    _state = _buildState();
    return _state;
  }

  SurfaceSnapState _update(
    List<ViewerPickCandidate> candidates,
    CameraDepthAxis camera,
    CameraRay? ray, {
    required double rawRadius,
    bool preserveRawSelection = true,
  }) {
    if (ray != null) _lastRay = ray;
    _lastPoolCandidates = List<ViewerPickCandidate>.unmodifiable(candidates);
    _rebuildRawCandidates(
      candidates,
      rawRadius,
      preserveSelection: preserveRawSelection,
    );
    _pick.updateFromCandidates(candidates, camera: camera);
    _state = _buildState();
    return _state;
  }

  /// Legacy raw fallback ordering (same as the old pickCandidatesAt): inner
  /// radius (min(6px, 0.4×radius)) first by depth then screen distance, then
  /// screen distance then depth; cap 12. Built from the SAME pool as grouping —
  /// one full-display scan per real refresh, not two.
  void _rebuildRawCandidates(
    List<ViewerPickCandidate> pool,
    double radius, {
    required bool preserveSelection,
  }) {
    final r = radius.isFinite ? radius.clamp(1.0, 200.0).toDouble() : 16.0;
    final innerR = math.min(6.0, 0.4 * r);
    final sorted = List<ViewerPickCandidate>.of(pool);
    sorted.sort((a, b) {
      final ai = a.screenDistance <= innerR;
      final bi = b.screenDistance <= innerR;
      if (ai != bi) return ai ? -1 : 1;
      if (ai) {
        final d = a.depth.compareTo(b.depth);
        if (d != 0) return d;
        return a.screenDistance.compareTo(b.screenDistance);
      }
      final sd = a.screenDistance.compareTo(b.screenDistance);
      if (sd != 0) return sd;
      return a.depth.compareTo(b.depth);
    });
    final take = math.min(12, sorted.length);
    _rawCandidates = List<ViewerPickCandidate>.unmodifiable(sorted.take(take));
    if (_rawCandidates.isEmpty) {
      _rawIndex = 0;
      _rawSelectedDisplayIndex = null;
      return;
    }
    final prevId = preserveSelection ? _rawSelectedDisplayIndex : null;
    var idx = prevId == null
        ? 0
        : _rawCandidates.indexWhere((c) => c.displayIndex == prevId);
    if (idx < 0) idx = 0;
    _rawIndex = idx;
    _rawSelectedDisplayIndex = _rawCandidates[idx].displayIndex;
  }

  // ---- raw fallback candidate selection (only in AUTO no-reliable mode) ----

  bool selectNextRawCandidate() => _stepRaw(1);
  bool selectPreviousRawCandidate() => _stepRaw(-1);

  bool selectRawCandidate(int index) {
    if (_rawCandidates.isEmpty) return false;
    if (_mode != SurfaceSnapMode.auto || _pick.state.options.isNotEmpty) {
      return false;
    }
    final i = index.clamp(0, _rawCandidates.length - 1);
    _rawIndex = i;
    _rawSelectedDisplayIndex = _rawCandidates[i].displayIndex;
    _state = _state.withRawSelection(i);
    _revision = _state.revision;
    return true;
  }

  bool _stepRaw(int delta) {
    if (_rawCandidates.isEmpty) return false;
    if (_mode != SurfaceSnapMode.auto || _pick.state.options.isNotEmpty) {
      return false;
    }
    final n = _rawCandidates.length;
    final next = (_rawIndex + delta + n) % n;
    return selectRawCandidate(next);
  }

  /// Recompute the whole state from the phase-3 options/auto data + the current
  /// mode/lock/pending switch + latest camera ray.
  SurfaceSnapState _buildState() {
    final auto = _pick.state;
    final rev = ++_revision;
    final rawIdx = _rawCandidates.isEmpty
        ? 0
        : _rawIndex.clamp(0, _rawCandidates.length - 1);
    if (_mode == SurfaceSnapMode.locked) {
      final constraint = _lockConstraint;
      if (constraint == null) {
        _mode = SurfaceSnapMode.auto;
      } else {
        final idx = _matchOptionIndex(
          auto.options,
          constraint.associationDisplayIndices,
        );
        if (idx >= 0) {
          _lockedSurfaceLabel = '表面 ${idx + 1}/${auto.options.length}';
        }
        final att = _lockedAttempt(
          constraint,
          _lastRay,
          lockId: constraint.identityKey,
          label: _lockedSurfaceLabel ?? '锁定表面',
        );
        return SurfaceSnapState(
          autoState: auto,
          mode: SurfaceSnapMode.locked,
          lockedConstraint: constraint,
          lockedSurfaceId: _lockedSurfaceId,
          lockedSurfaceLabel: _lockedSurfaceLabel,
          preview: att.preview,
          previewIssue: att.preview == null ? att.issue : null,
          previewErrorMessage: att.preview == null ? att.message : null,
          snapNotice: att.preview != null ? att.notice : null,
          switchableTargetCount: _otherOptionCount(
            auto.options,
            constraint.associationDisplayIndices,
          ),
          rawCandidates: _rawCandidates,
          rawCandidateIndex: rawIdx,
          poolCandidates: _lastPoolCandidates,
          revision: rev,
        );
      }
    }
    if (_mode == SurfaceSnapMode.switching) {
      _attemptSwitch();
      if (_mode == SurfaceSnapMode.locked) return _buildState();
      final pendingIds = _pendingSwitchSurface?.displayIndices.toSet();
      final idx = pendingIds == null
          ? -1
          : _matchOptionIndex(auto.options, pendingIds);
      if (idx >= 0) {
        _switchTargetLabel = '表面 ${idx + 1}/${auto.options.length}';
      }
      SurfaceSnapPreview? preview;
      SurfacePreviewIssue? issue;
      String? errorMessage;
      String? notice;
      final constraint = _pendingSwitchConstraint;
      if (constraint == null) {
        if (_pendingSwitchSurface != null && _pendingSwitchFitError != null) {
          issue = SurfacePreviewIssue.switchTargetNotPlanar;
          errorMessage = _pendingSwitchFitError;
        } else {
          issue = SurfacePreviewIssue.switchTargetMissing;
          errorMessage = issue.label;
        }
      } else if (!_withinLockRms(constraint)) {
        issue = SurfacePreviewIssue.switchTargetNotPlanar;
        errorMessage = issue.label;
      } else {
        final att = _lockedAttempt(
          constraint,
          _lastRay,
          lockId: constraint.identityKey,
          label: _switchTargetLabel ?? '切换目标',
        );
        preview = att.preview;
        issue = att.issue;
        errorMessage = att.message;
        notice = att.notice;
      }
      return SurfaceSnapState(
        autoState: auto,
        mode: SurfaceSnapMode.switching,
        switchTargetSurfaceId: _switchTargetId,
        switchTargetLabel: _switchTargetLabel,
        preview: preview,
        previewIssue: preview == null ? issue : null,
        previewErrorMessage: preview == null
            ? (errorMessage ?? issue?.label)
            : null,
        snapNotice: preview != null ? notice : null,
        switchableTargetCount: _otherOptionCount(
          auto.options,
          _pendingSwitchSurface?.displayIndices.toSet(),
        ),
        rawCandidates: _rawCandidates,
        rawCandidateIndex: rawIdx,
        poolCandidates: _lastPoolCandidates,
        revision: rev,
      );
    }
    // AUTO
    final opt = auto.activeOption;
    final preview = opt == null
        ? null
        : SurfaceSnapPreview(
            result: opt.snapResult,
            surface: opt.surface,
            anchor: opt.anchor,
            associationDisplayIndices: opt.surface.displayIndices.toSet(),
          );
    return SurfaceSnapState(
      autoState: auto,
      mode: SurfaceSnapMode.auto,
      preview: preview,
      previewIssue: preview == null
          ? (auto.options.isEmpty
                ? SurfacePreviewIssue.noReliableSurface
                : null)
          : null,
      previewErrorMessage: preview == null && auto.options.isEmpty
          ? SurfacePreviewIssue.noReliableSurface.label
          : null,
      rawCandidates: _rawCandidates,
      rawCandidateIndex: rawIdx,
      poolCandidates: _lastPoolCandidates,
      revision: rev,
    );
  }

  /// AUTO → LOCKED: fit + save the world plane constraint for the current
  /// target. v0.52: this is the plane-selection step only — it deliberately
  /// does not require the current crosshair ray to hit the plane. Point
  /// picking on the selected plane is evaluated by LOCKED previews/confirm.
  /// A fit failure leaves state unchanged and sets [lastActionMessage].
  SurfaceLockOutcome lockSurface() {
    if (_mode != SurfaceSnapMode.auto) {
      _lastActionMessage = '当前不在自动模式';
      return SurfaceLockOutcome.failure(null, _lastActionMessage);
    }
    final auto = _pick.state;
    final active = auto.activeOption;
    if (active == null) {
      _lastActionMessage = '无可锁定表面';
      return SurfaceLockOutcome.failure(
        SurfacePreviewIssue.noReliableSurface,
        _lastActionMessage,
      );
    }
    final fit = _fitLockSurface(active.surface, option: active);
    final constraint = fit.constraint;
    if (constraint == null || !_withinLockRms(constraint)) {
      _lastActionMessage = constraint == null
          ? '表面拟合失败：${fit.message ?? '无法拟合平面'}'
          : '${SurfacePreviewIssue.surfaceNotPlanar.label}'
                '（内点 RMS ${constraint.planeRmsMeters.toStringAsFixed(3)} m '
                '> ${_lockMaxPlaneRms.toStringAsFixed(3)} m）';
      return SurfaceLockOutcome.failure(
        SurfacePreviewIssue.surfaceNotPlanar,
        _lastActionMessage,
      );
    }
    final label = _labelForOption(active);
    _mode = SurfaceSnapMode.locked;
    _lockConstraint = constraint;
    _lockedSurfaceId = constraint.identityKey;
    _lockedSurfaceLabel = label;
    _pendingSwitchConstraint = null;
    _pendingSwitchSurface = null;
    _pendingSwitchFitError = null;
    _switchTargetId = null;
    _switchTargetLabel = null;
    _pick.clearManualSelection();
    _lastActionMessage = null;
    _state = _buildState();
    return const SurfaceLockOutcome.success();
  }

  /// LOCKED / SWITCHING → AUTO (manual cleared → auto recommendation). Lock
  /// constraint and any pending switch target are dropped.
  bool unlockSurface() {
    if (_mode == SurfaceSnapMode.auto) return false;
    _mode = SurfaceSnapMode.auto;
    _lockConstraint = null;
    _lockedSurfaceId = null;
    _lockedSurfaceLabel = null;
    _pendingSwitchConstraint = null;
    _pendingSwitchSurface = null;
    _pendingSwitchFitError = null;
    _switchTargetId = null;
    _switchTargetLabel = null;
    _pick.clearManualSelection();
    _lastActionMessage = null;
    _state = _buildState();
    return true;
  }

  /// Explicitly invalidate the lock (e.g. PCD reload / selection change /
  /// externally detected surface loss). Returns to AUTO; records [reason].
  bool invalidateLock({String? reason}) {
    if (_mode == SurfaceSnapMode.auto) return false;
    unlockSurface();
    _lastActionMessage = reason ?? '锁定表面已失效';
    return true;
  }

  /// AUTO: manual target cycling (phase-3); LOCKED/SWITCHING: switch target.
  bool selectNextSurface() => _selectManualOrSwitch(forward: true);
  bool selectPreviousSurface() => _selectManualOrSwitch(forward: false);

  bool _selectManualOrSwitch({required bool forward}) {
    if (_mode == SurfaceSnapMode.auto) {
      final ok = forward
          ? _pick.selectNextSurface()
          : _pick.selectPreviousSurface();
      if (ok) _state = _buildState();
      return ok;
    }
    final auto = _pick.state;
    if (auto.options.isEmpty) {
      _lastActionMessage = '没有其它可切换表面';
      return false;
    }
    final baseIds = _baseMemberIds();
    final baseIdx = baseIds == null
        ? -1
        : _matchOptionIndex(auto.options, baseIds);
    final others = <SurfacePickOption>[
      for (var i = 0; i < auto.options.length; i++)
        if (i != baseIdx) auto.options[i],
    ];
    if (others.isEmpty) {
      _lastActionMessage = '没有其它可切换表面';
      return false;
    }
    SurfacePickOption target;
    if (baseIdx >= 0) {
      final n = auto.options.length;
      var i = baseIdx;
      for (var step = 0; step < n; step++) {
        i = (i + (forward ? 1 : -1) + n) % n;
        if (i != baseIdx) break;
      }
      target = auto.options[i];
    } else {
      target = forward ? others.first : others.last;
    }
    return _beginSwitch(target);
  }

  /// Explicit surface selection. AUTO: manual target. LOCKED/SWITCHING: switch.
  bool selectSurface(String surfaceId) {
    final auto = _pick.state;
    SurfacePickOption? target;
    for (final o in auto.options) {
      if (o.surface.id == surfaceId) target = o;
    }
    if (target == null) {
      _lastActionMessage = '目标表面不在当前可选范围';
      return false;
    }
    if (_mode == SurfaceSnapMode.auto) {
      if (auto.options.length <= 1 &&
          surfaceId == auto.autoRecommendedSurfaceId) {
        return false;
      }
      final ok = _pick.selectSurface(surfaceId);
      if (ok) _state = _buildState();
      return ok;
    }
    final baseIds = _baseMemberIds();
    final baseIdx = baseIds == null
        ? -1
        : _matchOptionIndex(auto.options, baseIds);
    final targetIdx = auto.options.indexWhere((o) => o.surface.id == surfaceId);
    if (targetIdx >= 0 && targetIdx == baseIdx) return false;
    return _beginSwitch(target);
  }

  /// AUTO: clear manual target → auto recommendation. LOCKED/SWITCHING: use
  /// [unlockSurface]/[invalidateLock].
  bool clearManualSelection() {
    if (_mode != SurfaceSnapMode.auto) return false;
    if (!_pick.clearManualSelection()) return false;
    _state = _buildState();
    return true;
  }

  /// LOCKED → SWITCH → LOCKED(new) or SWITCH(failure, preview null). Old lock
  /// constraint/preview are cleared before attempting, so no old-surface
  /// coordinate can ever be presented/confirmed as the new surface result.
  bool _beginSwitch(SurfacePickOption target) {
    _mode = SurfaceSnapMode.switching;
    _lockConstraint = null;
    _lockedSurfaceId = null;
    _lockedSurfaceLabel = null;
    _pick.clearManualSelection();
    _switchTargetId = target.surface.id;
    _switchTargetLabel = _labelForOption(target);
    _pendingSwitchSurface = target.surface;
    _pendingSwitchConstraint = null;
    _pendingSwitchFitError = null;
    _lastActionMessage = null;
    _attemptSwitch();
    _state = _buildState();
    if (_mode == SurfaceSnapMode.locked) return true;
    _lastActionMessage = _state.previewErrorMessage ?? '切换失败';
    return false;
  }

  /// Attempts (or retries) the pending switch target against latest options.
  /// Success commits LOCKED(new) on a successful plane fit (v0.52 no longer
  /// requires the current ray to hit it); failure leaves SWITCH with pending
  /// flags for retry/UI reason.
  void _attemptSwitch() {
    final targetId = _switchTargetId;
    if (targetId == null) return;
    final auto = _pick.state;
    final pendingSurface = _pendingSwitchSurface;
    SurfacePickOption? option;
    if (pendingSurface != null) {
      final idx = _matchOptionIndex(
        auto.options,
        pendingSurface.displayIndices.toSet(),
      );
      if (idx >= 0) option = auto.options[idx];
    }
    final surface = option?.surface ?? pendingSurface;
    if (surface == null) {
      _pendingSwitchConstraint = null;
      return;
    }
    final fit = _fitLockSurface(surface, option: option);
    final constraint = fit.constraint;
    _pendingSwitchConstraint = constraint;
    _pendingSwitchSurface = surface;
    if (constraint == null || !_withinLockRms(constraint)) {
      _pendingSwitchFitError = constraint == null
          ? '表面拟合失败：${fit.message ?? '无法拟合平面'}'
          : '${SurfacePreviewIssue.switchTargetNotPlanar.label}'
                '（内点 RMS ${constraint.planeRmsMeters.toStringAsFixed(3)} m）';
      _lastActionMessage = constraint == null
          ? '表面拟合失败：${fit.message ?? '无法拟合平面'}'
          : '${SurfacePreviewIssue.switchTargetNotPlanar.label}'
                '（内点 RMS ${constraint.planeRmsMeters.toStringAsFixed(3)} m）';
      return;
    }
    _mode = SurfaceSnapMode.locked;
    _lockConstraint = constraint;
    _lockedSurfaceId = constraint.identityKey;
    _lockedSurfaceLabel = _switchTargetLabel;
    _pendingSwitchConstraint = null;
    _pendingSwitchSurface = null;
    _pendingSwitchFitError = null;
    _switchTargetId = null;
    _switchTargetLabel = null;
    _lastActionMessage = null;
  }

  /// v0.52 locked preview for production (graded) constraints: the selected
  /// plane defines the region; the current crosshair candidate pool is filtered
  /// to points within that plane's accepted band and the real point nearest the
  /// ray wins. No plane-projection point and no cross-surface fallback.
  _LockedAttempt _planeMemberAttempt(
    SurfaceLockConstraint constraint,
    CameraRay? ray, {
    required String lockId,
    required String label,
  }) {
    if (ray == null) {
      return const _LockedAttempt.failure(
        SurfacePreviewIssue.noCameraRay,
        '相机射线不可用',
      );
    }
    final origin = ray.originSource;
    final dir = ray.directionSource;
    final planePoint = constraint.plane.pointOnPlane;
    final planeNormal = constraint.plane.normal;
    final halfBand = constraint.qualityThresholdMeters > 0
        ? constraint.qualityThresholdMeters
        : 0.03;
    var candidates = _lastPoolCandidates.isNotEmpty
        ? _lastPoolCandidates
        : constraint.surface.rawCandidates;
    final spacing = _pick.state.groupingStats?.spacingEstimateMeters ?? 0.1;
    final region = constraint.region;
    // v0.54: the 16px crosshair pool is good for choosing a plane, but a
    // displayed continuous plane can be larger than that pool. When the
    // crosshair is between real points, the pool may contain no member at all.
    // Query the locked plane's local support sphere instead, then filter by the
    // connected-region membership below. This keeps snapping to a real point
    // without requiring points to crowd the screen centre.
    if (region != null && _lastController != null) {
      final denom = planeNormal.dot(dir);
      if (denom.abs() > 1e-6) {
        final t = (planePoint - origin).dot(planeNormal) / denom;
        if (t.isFinite && t > 1e-6) {
          final planeHit = origin + dir * t;
          final baseRadius = (spacing * lockLocalSpacingFactor)
              .clamp(lockLocalMinRadiusMeters, lockLocalMaxRadiusMeters)
              .toDouble();
          final radius = math
              .max(baseRadius, region.cellSizeMeters * 2.0)
              .clamp(0.05, 5.0)
              .toDouble();
          final local = _lastController!.localPickCandidatesAroundSource(
            centerSource: planeHit,
            radiusMeters: radius,
          );
          if (local.any(
            (candidate) => region.containsDisplayIndex(candidate.displayIndex),
          )) {
            candidates = local;
          }
        }
      }
    }
    // Keep the actual-point snap local to the crosshair in world space as well
    // as in the candidate pool; this also protects service-only callers that
    // pass an entire cloud as the candidate list.
    final regionGate = region == null ? 0.0 : region.cellSizeMeters * 1.5;
    final maxRayDistance = math.max(math.max(0.15, spacing * 2.5), regionGate);
    ViewerPickCandidate? best;
    var bestDistance = double.infinity;
    var bestScreen = double.infinity;
    var bestDepth = double.infinity;
    var bestResidual = 0.0;
    for (final candidate in candidates) {
      final p = candidate.sourcePosition;
      if (!p.x.isFinite || !p.y.isFinite || !p.z.isFinite) continue;
      final t = (p - origin).dot(dir);
      if (!t.isFinite || t <= 1e-6) continue;
      final residual = (p - planePoint).dot(planeNormal).abs();
      if (region != null) {
        if (!region.containsDisplayIndex(candidate.displayIndex)) continue;
      } else if (!residual.isFinite || residual > halfBand + 1e-12) {
        continue;
      }
      final nearest = origin + dir * t;
      final distance = (p - nearest).length;
      if (!distance.isFinite) continue;
      if (distance > maxRayDistance + 1e-12) continue;
      final screen = candidate.screenDistance.isFinite
          ? candidate.screenDistance
          : double.infinity;
      final depth = candidate.depth.isFinite
          ? candidate.depth
          : double.infinity;
      var better = best == null || distance < bestDistance - 1e-9;
      if (!better && (distance - bestDistance).abs() <= 1e-9) {
        better =
            screen < bestScreen - 1e-9 ||
            ((screen - bestScreen).abs() <= 1e-9 &&
                (depth < bestDepth - 1e-9 ||
                    ((depth - bestDepth).abs() <= 1e-9 &&
                        candidate.displayIndex < best.displayIndex)));
      }
      if (!better) continue;
      best = candidate;
      bestDistance = distance;
      bestScreen = screen;
      bestDepth = depth;
      bestResidual = residual;
    }
    if (best == null) {
      return const _LockedAttempt.failure(
        SurfacePreviewIssue.noPlanePointNearRay,
        '准星附近没有选定平面上的点，请将准星移到高亮的平面区域',
      );
    }
    final bandFactor = (1.0 - bestResidual / halfBand)
        .clamp(0.0, 1.0)
        .toDouble();
    final distanceFactor = (1.0 - bestDistance / (halfBand + 0.15))
        .clamp(0.0, 1.0)
        .toDouble();
    final confidence = (0.55 + 0.30 * bandFactor + 0.15 * distanceFactor)
        .clamp(0.2, 1.0)
        .toDouble();
    final result = GeometricPickResult.rawPoint(
      best,
      label: '$label · 面内点吸附',
      confidence: confidence,
      surfaceId: lockId,
      snapType: GeometricSnapType.planeMemberSnap,
      surfaceCandidates: <SurfaceCandidate>[constraint.surface],
      fittingError: bestResidual,
      supportPointCount: 1,
    );
    return _LockedAttempt.preview(
      SurfaceSnapPreview(
        result: result,
        surface: constraint.surface,
        anchor: best,
        associationDisplayIndices: constraint.associationDisplayIndices,
      ),
    );
  }

  /// Phase-5 locked preview pipeline (legacy ungraded constraints only since
  /// v0.52): local plane geometry snap first; on any failure fall back ONLY to
  /// raw candidates of the current locked surface (if reliable); otherwise
  /// explicit failure. Never switches to another surface.
  _LockedAttempt _lockedAttempt(
    SurfaceLockConstraint constraint,
    CameraRay? ray, {
    required String lockId,
    required String label,
  }) {
    if (constraint.quality != null) {
      return _planeMemberAttempt(constraint, ray, lockId: lockId, label: label);
    }
    if (ray == null) {
      return const _LockedAttempt.failure(
        SurfacePreviewIssue.noCameraRay,
        '相机射线不可用',
      );
    }
    final geo = _geometry.snap(constraint: constraint, ray: ray);
    if (geo.success) {
      final snap = geo.snap!;
      final raws = constraint.surface.rawCandidates;
      final idx = constraint.nearestMemberIndex(snap.position);
      final anchor = raws[idx.clamp(0, raws.length - 1)];
      final residual = (snap.position - anchor.sourcePosition).length;
      if (!residual.isFinite) {
        return const _LockedAttempt.failure(
          SurfacePreviewIssue.localGeometryDegenerate,
          '几何吸附结果无效',
        );
      }
      final result = GeometricPickResult.computed(
        position: snap.position,
        kind: GeometricPickKind.planeProjection,
        snapType: GeometricSnapType.planeSnap,
        surfaceId: lockId,
        surfaceCandidates: <SurfaceCandidate>[constraint.surface],
        anchorRawCandidate: anchor,
        model: snap.plane,
        residualMeters: residual,
        confidence: snap.confidence,
        fittingError: snap.fittingError,
        supportPointCount: snap.supportPointCount,
        label: '$label · 几何吸附',
      );
      return _LockedAttempt.preview(
        SurfaceSnapPreview(
          result: result,
          surface: constraint.surface,
          anchor: anchor,
          associationDisplayIndices: constraint.associationDisplayIndices,
        ),
      );
    }

    // ---- fallback: raw candidates of the CURRENT locked surface only ----
    final rawBest = _nearestRawToRay(constraint, ray);
    final maxDist = geometryConfig.rawFallbackMaxRayDistanceMeters;
    if (rawBest != null && rawBest.distance <= maxDist + 1e-9) {
      final raw = rawBest.candidate;
      final conf = (0.2 + 0.6 * (1.0 - rawBest.distance / maxDist))
          .clamp(0.0, 1.0)
          .toDouble();
      final result = GeometricPickResult.rawPoint(
        raw,
        label: '$label · 原始点回退',
        confidence: conf,
        surfaceId: lockId,
        snapType: GeometricSnapType.lockedRawFallback,
        surfaceCandidates: <SurfaceCandidate>[constraint.surface],
        supportPointCount: 1,
      );
      return _LockedAttempt.preview(
        SurfaceSnapPreview(
          result: result,
          surface: constraint.surface,
          anchor: raw,
          associationDisplayIndices: constraint.associationDisplayIndices,
        ),
        notice: '原始点回退：${geo.failure!.label}',
      );
    }
    final issue = _mapGeometryIssue(geo.failure!);
    final rawNote = rawBest == null
        ? '锁定表面无可用原始点'
        : '最近原始点距射线 ${rawBest.distance.toStringAsFixed(3)} m > '
              '${maxDist.toStringAsFixed(2)} m';
    final detail = geo.detail == null ? '' : '（${geo.detail}）';
    return _LockedAttempt.failure(
      issue,
      '几何吸附失败：${geo.failure!.label}$detail；原始点回退不可靠（$rawNote）',
    );
  }

  /// Fit the target surface from the complete local display patch when a
  /// controller is available. The patch radius follows candidate spacing but is
  /// independent of the 16 px candidate radius; without a controller (pure
  /// service tests) the selected group itself remains the input.
  SurfacePlaneFitOutcome _fitLockSurface(
    SurfaceCandidate surface, {
    SurfacePickOption? option,
  }) {
    final controller = _lastController;
    final seed = option?.anchor.sourcePosition ?? surface.centroid;
    final spacing = _pick.state.groupingStats?.spacingEstimateMeters ?? 0.08;
    List<ViewerPickCandidate>? local;
    if (controller != null) {
      final radius = (spacing * lockLocalSpacingFactor)
          .clamp(lockLocalMinRadiusMeters, lockLocalMaxRadiusMeters)
          .toDouble();
      local = controller.localPickCandidatesAroundSource(
        centerSource: seed,
        radiusMeters: radius,
      );
      // v0.54: the local patch can contain two touching planes (e.g. wall +
      // floor at a corner). The user's selected surface option must decide
      // which one is fitted; otherwise a larger neighbouring plane can win the
      // RANSAC score and lock a different surface than the one shown/manual.
      // Fit a reference plane from the selected candidate group and keep only
      // local points in a spacing-derived slab around it.
      final reference = SurfaceLockConstraint.tryFromSurface(surface);
      if (reference != null && local.isNotEmpty) {
        final band = math.max(0.06, spacing * 1.25);
        final filtered = <ViewerPickCandidate>[
          for (final candidate in local)
            if ((candidate.sourcePosition - reference.centroid)
                    .dot(reference.plane.normal)
                    .abs() <=
                band + 1e-12)
              candidate,
        ];
        if (filtered.length >= 4) local = filtered;
      }
    }
    final initial = SurfaceLockConstraint.tryFromSurfaceRobust(
      surface,
      candidates: local == null || local.isEmpty ? null : local,
      requiredPoint: seed,
      config: planeFitConfig,
      forcedQuality: forcedQuality,
    );
    if (!initial.success) return initial;
    final constraint = initial.constraint!;
    if (constraint.quality == null) return initial;
    final halfBand = constraint.qualityThresholdMeters;
    SurfacePlanarRegion? region;
    if (controller != null) {
      region = controller.fitConnectedPlanarRegion(
        planePointSource: constraint.plane.pointOnPlane,
        planeNormalSource: constraint.plane.normal,
        seedSource: seed,
        halfBandMeters: halfBand,
        spacingMeters: spacing,
      );
    } else {
      final candidates = local == null || local.isEmpty
          ? surface.rawCandidates
          : local;
      region = _regionFromCandidates(
        candidates,
        constraint: constraint,
        seed: seed,
        halfBand: halfBand,
      );
    }
    if (region == null) {
      return const SurfacePlaneFitOutcome.failure(
        '无法建立连续平面区域（种子附近没有足够连通的平面内点）',
      );
    }
    return SurfacePlaneFitOutcome.success(constraint.withPlanarRegion(region));
  }

  /// v0.53 fallback for pure service tests / callers without a viewer: grow the
  /// connected planar region over the local candidate set. Production locks
  /// with a controller use the complete display cloud instead.
  SurfacePlanarRegion? _regionFromCandidates(
    List<ViewerPickCandidate> candidates, {
    required SurfaceLockConstraint constraint,
    required vm.Vector3 seed,
    required double halfBand,
  }) {
    if (candidates.isEmpty) return null;
    // Same 1.25x quantisation margin as the viewer path: a cell exactly equal
    // to the measured spacing can split adjacent samples into cells two
    // indices apart and falsely fragment a connected region.
    final spacing = _pick.state.groupingStats?.spacingEstimateMeters ?? 0.08;
    final cell = math.max(spacing * 1.25, 0.02);
    final result = ConnectedPlaneRegionFitter.fit(
      pointCount: candidates.length,
      positionAt: (i) => candidates[i].sourcePosition,
      planePoint: constraint.plane.pointOnPlane,
      planeNormal: constraint.plane.normal,
      seedPoint: seed,
      halfBandMeters: halfBand,
      cellSizeMeters: cell,
    );
    if (result == null) return null;
    final indices = <int>{};
    for (var i = 0; i < result.memberMask.length; i++) {
      if (result.memberMask[i] != 0) indices.add(candidates[i].displayIndex);
    }
    if (indices.isEmpty) return null;
    final sorted = indices.toList()..sort();
    return SurfacePlanarRegion(
      memberDisplayIndices: Uint32List.fromList(sorted),
      memberCount: sorted.length,
      cellCount: result.cellCount,
      cellSizeMeters: result.cellSizeMeters,
      areaMeters2: result.areaMeters2,
      centroidSource: result.centroid,
      normalSource: result.normal,
      rmsMeters: result.rmsMeters,
      iterations: result.iterations,
      inputPointCount: 0,
    );
  }

  ({ViewerPickCandidate candidate, double distance})? _nearestRawToRay(
    SurfaceLockConstraint constraint,
    CameraRay ray,
  ) {
    final origin = ray.originSource;
    final dir = ray.directionSource;
    ViewerPickCandidate? best;
    var bestD = double.infinity;
    for (final raw in constraint.surface.rawCandidates) {
      final p = raw.sourcePosition;
      final t = (p - origin).dot(dir);
      if (!t.isFinite || t <= 1e-6) continue;
      final nearest = origin + dir * t;
      final d = (p - nearest).length;
      if (!d.isFinite) continue;
      if (d < bestD - 1e-12 ||
          (d <= bestD + 1e-12 &&
              (best == null || raw.displayIndex < best.displayIndex))) {
        best = raw;
        bestD = d;
      }
    }
    return best == null ? null : (candidate: best, distance: bestD);
  }

  SurfacePreviewIssue _mapGeometryIssue(SurfaceGeometryFailure failure) {
    switch (failure) {
      case SurfaceGeometryFailure.noCameraRay:
        return SurfacePreviewIssue.noCameraRay;
      case SurfaceGeometryFailure.rayParallel:
        return SurfacePreviewIssue.rayParallel;
      case SurfaceGeometryFailure.nearParallelRay:
        return SurfacePreviewIssue.rayIncidenceTooShallow;
      case SurfaceGeometryFailure.behindCamera:
        return SurfacePreviewIssue.intersectionBehindCamera;
      case SurfaceGeometryFailure.outsideLockedPatch:
      case SurfaceGeometryFailure.outsideLocalSupport:
      case SurfaceGeometryFailure.nearSupportEdge:
      case SurfaceGeometryFailure.supportTooDistant:
        return SurfacePreviewIssue.outsideLockedPatch;
      case SurfaceGeometryFailure.insufficientLocalSupport:
        return SurfacePreviewIssue.insufficientLocalSupport;
      case SurfaceGeometryFailure.degenerateDistribution:
        return SurfacePreviewIssue.localGeometryDegenerate;
      case SurfaceGeometryFailure.fitResidualTooHigh:
        return SurfacePreviewIssue.localFitResidualTooHigh;
    }
  }

  Set<int>? _baseMemberIds() {
    if (_mode == SurfaceSnapMode.locked) {
      return _lockConstraint?.associationDisplayIndices;
    }
    return _pendingSwitchSurface?.displayIndices.toSet();
  }

  /// Member-overlap association: option surface must retain >=50% of [ids].
  static bool _matchesMembers(SurfaceCandidate s, Set<int> ids) {
    if (ids.isEmpty) return false;
    var overlap = 0;
    for (final i in s.displayIndices) {
      if (ids.contains(i)) overlap++;
    }
    final required = (ids.length * 0.5).ceil();
    return overlap >= (required < 1 ? 1 : required);
  }

  static int _matchOptionIndex(List<SurfacePickOption> options, Set<int> ids) {
    var best = -1;
    var bestOverlap = 0;
    for (var i = 0; i < options.length; i++) {
      var overlap = 0;
      for (final idx in options[i].surface.displayIndices) {
        if (ids.contains(idx)) overlap++;
      }
      if (overlap > bestOverlap) {
        bestOverlap = overlap;
        best = i;
      }
    }
    if (best < 0) return -1;
    return _matchesMembers(options[best].surface, ids) ? best : -1;
  }

  static int _otherOptionCount(
    List<SurfacePickOption> options,
    Set<int>? targetIds,
  ) {
    if (targetIds == null) return options.length;
    return options.where((o) => !_matchesMembers(o.surface, targetIds)).length;
  }

  String _labelForOption(SurfacePickOption o) {
    final options = _pick.state.options;
    final idx = options.indexWhere((x) => x.surface.id == o.surface.id);
    return idx >= 0 ? '表面 ${idx + 1}/${options.length}' : '表面';
  }
}
