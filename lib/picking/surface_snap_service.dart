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
import 'dart:ui' show Offset;

import 'package:vector_math/vector_math_64.dart' as vm;

import '../viewer/point_cloud_viewer.dart'
    show PointCloudViewerController, ViewerPickCandidate;
import 'camera_depth_axis.dart';
import 'geometric_pick_result.dart';
import 'surface_candidate.dart';
import 'surface_geometry_snap.dart';
import 'surface_grouping_result.dart';
import 'surface_lock.dart';
import 'surface_pick_service.dart';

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
  });

  final GeometricPickResult result;
  final SurfaceCandidate surface;
  final ViewerPickCandidate anchor;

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
      switchableTargetCount = 0;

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
    this.lockPatchRadiusFactor = 1.15,
    this.lockPatchMarginMeters = 0.02,
  }) : _pick = SurfacePickService(config: pickConfig),
       _pickConfig = pickConfig,
       _geometry = SurfaceGeometrySnapper(config: geometryConfig);

  final SurfacePickService _pick;
  final SurfacePickConfig _pickConfig;
  final SurfaceGeometrySnapConfig geometryConfig;
  final SurfaceGeometrySnapper _geometry;
  final double lockPatchRadiusFactor;
  final double lockPatchMarginMeters;

  SurfaceSnapState _state = const SurfaceSnapState.empty();
  SurfaceSnapMode _mode = SurfaceSnapMode.auto;
  SurfaceLockConstraint? _lockConstraint;
  SurfaceLockConstraint? _pendingSwitchConstraint;
  SurfaceCandidate? _pendingSwitchSurface;
  String? _lockedSurfaceId;
  String? _lockedSurfaceLabel;
  String? _switchTargetId;
  String? _switchTargetLabel;
  CameraRay? _lastRay;
  String? _lastActionMessage;

  SurfaceSnapState get state => _state;
  String? get lastActionMessage => _lastActionMessage;

  double get _lockMaxPlaneRms =>
      _pickConfig.fitResidualToleranceMeters *
      (1.0 - _pickConfig.minFitQuality);

  void reset() {
    _pick.reset();
    _mode = SurfaceSnapMode.auto;
    _lockConstraint = null;
    _pendingSwitchConstraint = null;
    _pendingSwitchSurface = null;
    _lockedSurfaceId = null;
    _lockedSurfaceLabel = null;
    _switchTargetId = null;
    _switchTargetLabel = null;
    _lastRay = null;
    _lastActionMessage = null;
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
  }) {
    final c = center ?? controller.viewerSize.center(Offset.zero);
    final pool = controller.collectPickCandidatesAt(
      c,
      radius: poolRadius,
      maxCandidates: maxPoolCandidates,
      maxScanPoints: maxScanPoints,
    );
    final eye = controller.cameraWorldPositionSource;
    final forward = controller.cameraForwardSource;
    final axis = CameraDepthAxis(originSource: eye, forwardSource: forward);
    final ray = CameraRay(originSource: eye, directionSource: forward);
    return _update(pool, axis, ray);
  }

  SurfaceSnapState updateFromCandidates(
    List<ViewerPickCandidate> candidates, {
    required CameraDepthAxis camera,
    CameraRay? ray,
  }) => _update(candidates, camera, ray);

  /// Fixture/dynamic-group entry: use an already computed grouping result.
  SurfaceSnapState updateFromGrouping(
    SurfaceGroupingResult grouping, {
    CameraRay? ray,
  }) {
    if (ray != null) _lastRay = ray;
    _pick.updateFromGrouping(grouping);
    _state = _buildState();
    return _state;
  }

  SurfaceSnapState _update(
    List<ViewerPickCandidate> candidates,
    CameraDepthAxis camera,
    CameraRay? ray,
  ) {
    if (ray != null) _lastRay = ray;
    _pick.updateFromCandidates(candidates, camera: camera);
    _state = _buildState();
    return _state;
  }

  /// Recompute the whole state from the phase-3 options/auto data + the current
  /// mode/lock/pending switch + latest camera ray.
  SurfaceSnapState _buildState() {
    final auto = _pick.state;
    if (_mode == SurfaceSnapMode.locked) {
      final constraint = _lockConstraint;
      if (constraint == null) {
        _mode = SurfaceSnapMode.auto;
      } else {
        final idx = _matchOptionIndex(
          auto.options,
          constraint.memberDisplayIndices,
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
            constraint.memberDisplayIndices,
          ),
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
        issue = SurfacePreviewIssue.switchTargetMissing;
        errorMessage = issue.label;
      } else if (constraint.planeRmsMeters > _lockMaxPlaneRms + 1e-12) {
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
    );
  }

  /// AUTO → LOCKED: fit + save world constraint for the current target surface
  /// and verify the current crosshair ray hits its patch. Failure leaves state
  /// unchanged and sets [lastActionMessage].
  SurfaceLockOutcome lockSurface() {
    if (_mode != SurfaceSnapMode.auto) {
      _lastActionMessage = '当前不在自动模式';
      return SurfaceLockOutcome.failure(null, _lastActionMessage);
    }
    final auto = _pick.state;
    final active = auto.activeOption;
    if (active == null || _lastRay == null) {
      _lastActionMessage = '无可锁定表面';
      return SurfaceLockOutcome.failure(
        _lastRay == null
            ? SurfacePreviewIssue.noCameraRay
            : SurfacePreviewIssue.noReliableSurface,
        _lastActionMessage,
      );
    }
    final constraint = SurfaceLockConstraint.tryFromSurface(active.surface);
    if (constraint == null ||
        constraint.planeRmsMeters > _lockMaxPlaneRms + 1e-12) {
      _lastActionMessage = SurfacePreviewIssue.surfaceNotPlanar.label;
      return SurfaceLockOutcome.failure(
        SurfacePreviewIssue.surfaceNotPlanar,
        _lastActionMessage,
      );
    }
    final label = _labelForOption(active);
    final att = _lockedAttempt(
      constraint,
      _lastRay,
      lockId: constraint.identityKey,
      label: label,
    );
    if (att.preview == null) {
      _lastActionMessage = att.message ?? att.issue?.label ?? '无可靠预览';
      return SurfaceLockOutcome.failure(att.issue, _lastActionMessage);
    }
    _mode = SurfaceSnapMode.locked;
    _lockConstraint = constraint;
    _lockedSurfaceId = constraint.identityKey;
    _lockedSurfaceLabel = label;
    _pendingSwitchConstraint = null;
    _pendingSwitchSurface = null;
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
    _lastActionMessage = null;
    _attemptSwitch();
    _state = _buildState();
    if (_mode == SurfaceSnapMode.locked) return true;
    _lastActionMessage = _state.previewErrorMessage ?? '切换失败';
    return false;
  }

  /// Attempts (or retries) the pending switch target against latest options +
  /// camera ray. Success mutates private state to LOCKED(new); failure leaves
  /// SWITCH with pending flags for retry/UI reason.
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
    final constraint = SurfaceLockConstraint.tryFromSurface(surface);
    _pendingSwitchConstraint = constraint;
    _pendingSwitchSurface = surface;
    if (constraint == null ||
        constraint.planeRmsMeters > _lockMaxPlaneRms + 1e-12) {
      return;
    }
    final att = _lockedAttempt(
      constraint,
      _lastRay,
      lockId: constraint.identityKey,
      label: _switchTargetLabel ?? '切换目标',
    );
    if (att.preview == null) return;
    _mode = SurfaceSnapMode.locked;
    _lockConstraint = constraint;
    _lockedSurfaceId = constraint.identityKey;
    _lockedSurfaceLabel = _switchTargetLabel;
    _pendingSwitchConstraint = null;
    _pendingSwitchSurface = null;
    _switchTargetId = null;
    _switchTargetLabel = null;
    _lastActionMessage = null;
  }

  /// Phase-5 locked preview pipeline: local plane geometry snap first; on any
  /// failure fall back ONLY to raw candidates of the current locked surface (if
  /// reliable); otherwise explicit failure. Never switches to another surface.
  _LockedAttempt _lockedAttempt(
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
      return _lockConstraint?.memberDisplayIndices;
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
