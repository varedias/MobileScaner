// Embedded PCD viewer ported from Capture:
//   Capture_github/WithoutRealtime/Mid360_Pcap_Capture/lib/pages/pcd_viewer_page.dart
// (ditredi canvas, Viewer axis conversion (x, z, -y), axes + pivot marker,
//  HSV distance colouring + distance legend, 1-finger rotate, 2-finger pan/zoom,
//  double-tap nearest-point pivot, polygon selection filter, interaction
//  downsampling). The Capture Scaffold/AppBar/FAB chrome is removed: this is a
// full-screen widget plus a ChangeNotifier controller the host page drives.
//
// Attribution: viewer logic, projection maths, selection/pivot behaviour and
// the distance colouring are ported from the user's Capture application; the
// host integration (live snapshot feed, settings, budget reload, clear/reset)
// is PointTrail-specific.
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ditredi/ditredi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'chunk_manager.dart';
import 'chunked_cloud_figure.dart';
import 'connected_plane_region.dart';
import 'dynamic_cloud_figure.dart';
import 'first_person_camera.dart';
import 'focus_manager.dart';
import 'scene_painter.dart';
import 'pcd_file_parser.dart';
import 'point_cloud_render_scheduler.dart';
import 'progressive_reveal.dart';
import 'viewer_color_pipeline.dart';
import 'viewer_color_preference.dart';
import 'viewer_pose.dart';
import 'viewer_projection.dart';
import 'viewer_settings.dart';
import 'viewer_perf_probe.dart';
import 'visibility_manager.dart';

/// Initial camera of Capture's PCD viewer.
const double kViewerInitialRotationX = -8;
const double kViewerInitialRotationY = 180;
const double kViewerInitialRotationZ = 0;

/// Default zoom used by the initial view and by 适配/重置.
///
/// Capture's original fit mapped the full (outlier-dominated) bounding box to
/// the viewport, leaving the dense scan region tiny in the middle (e.g. a
/// 40 m far point zoomed a ~10 m room down to ~12% of the width). 3× brings
/// the main scan detail large into view while the outliers simply fall outside
/// the canvas; the user can still pinch out / 适配-zoom to inspect them.
const double kViewerDefaultUserScale = 3.0;

/// Follow-view range presets (0.24). At the default 3.0× zoom the visible
/// short-side radius equals [meters] (scene half-extent = meters × 3.0 at
/// 3.0×; the actual window is wider). The former cyan follow ring (which
/// projected as a blue line across live first-person video) was removed in
/// v0.27.
/// [meters], and — new in 0.24 — only a local sphere around the current pose
/// is rendered while following (radius = max(meters, 3.5 m); far overlapping
/// surfaces are hidden; the full cloud stays in the display set and returns
/// when follow is switched OFF / 全局).
enum ViewerFollowRange {
  indoor('室内', 1.0),
  standard('标准', 5.0),
  outdoor('室外', 10.0);

  const ViewerFollowRange(this.label, this.meters);

  /// Chinese mode name (`室内` / `标准` / `室外`).
  final String label;

  /// Visible short-side near-field radius in metres at the default zoom, and
  /// the radius of the local follow window (ring removed; no UI range chips).
  final double meters;

  /// Compact chip label, e.g. `室内 1m`.
  String get chipLabel => '$label ${meters.toStringAsFixed(0)}m';

  /// Fixed symmetric scene half-extent while following: 15 / 5 / 30 m, giving
  /// visible short-side radii of 5 / 5 / 10 m at 3.0× for 1 / 5 / 10 m.
  double get sceneHalfExtent => meters * kViewerDefaultUserScale;
}

/// Standard (5 m) follow range — internal default (UI range chips removed v0.27).
const double kViewerFollowRangeMeters = 5.0;

/// Standard (5 m) follow scene half-extent (15 m at 3.0×).
const double kViewerFollowSceneHalfExtent =
    kViewerFollowRangeMeters * kViewerDefaultUserScale;

/// How long after a camera gesture the full (non-downsampled) display set is
/// restored (Capture: 180 ms).
const Duration kViewerInteractionRestoreDelay = Duration(milliseconds: 180);

/// Controller for the embedded Capture PCD viewer.
///
/// Owns the parsed snapshot, the display/colour point lists, the Capture
/// camera ([camera]) and the polygon selection / pivot state. The host
/// ([TrailHomePage]) listens to it for the HUD legend and display-settings
/// overlay; the [PointCloudViewer] widget renders it and forwards gestures.
class PointCloudViewerController extends ChangeNotifier {
  PointCloudViewerController({
    PcdFileParser? parser,
    ViewerSettings? settings,
    ViewerPoseTrackerConfig? poseConfig,
    ViewerColorPreference? colorPreference,
    ViewerFocusManager? focusManager,
    ViewerFirstPersonConfig? firstPersonConfig,
    int progressiveSmoothPointLimit = kViewerProgressiveSmoothPointLimit,
    bool progressiveFrameFeedback = true,
    this.liveStartupStartPointLimit = kViewerLiveStartupStartPointLimit,
    this.liveStartupDurationMs = kViewerLiveStartupDurationMs,
    this.liveStartupTickMs = kViewerLiveStartupTickMs,
  }) : _parser = parser ?? PcdFileParser(),
       _settings = settings ?? ViewerSettings.defaults,
       _poseTracker = ViewerPoseTracker(config: poseConfig),
       _colorPreference = colorPreference ?? const ViewerColorPreference(),
       _focus = focusManager ?? ViewerFocusManager(),
       _firstPersonConfig =
           firstPersonConfig ?? const ViewerFirstPersonConfig(),
       _progressiveFrameFeedback = progressiveFrameFeedback {
    _postRevealRamp = ProgressiveRevealRamp(
      interactionBudget: kViewerInteractionPointLimit,
      smoothCap: progressiveSmoothPointLimit,
    );
    _liveStartupRamp = LiveStartupRevealRamp(
      startBudget: math.max(1, liveStartupStartPointLimit),
      steadyBudget: math.max(
        math.max(1, liveStartupStartPointLimit),
        kViewerStaticRenderPointLimit,
      ),
      durationMs: math.max(0, liveStartupDurationMs),
    );
    _camera = DiTreDiController(
      rotationX: kViewerInitialRotationX,
      rotationY: kViewerInitialRotationY,
      rotationZ: kViewerInitialRotationZ,
      userScale: kViewerDefaultUserScale,
      minUserScale: 0.05,
      maxUserScale: 260,
    );
    _camera.addListener(_onCameraChanged);
    _restoreSavedColorMode();
  }

  final PcdFileParser _parser;
  ViewerSettings _settings;
  final int liveStartupStartPointLimit;
  final int liveStartupDurationMs;
  final int liveStartupTickMs;
  final ViewerPoseTracker _poseTracker;
  final ViewerColorPreference _colorPreference;
  final ViewerFocusManager _focus;
  final CameraDistanceColorMapper _cameraDistanceColors =
      CameraDistanceColorMapper();

  /// 0.25 device-pose camera state (viewer axes). Non-null once a valid
  /// tracked pose with attitude + gravity has been seen (held through
  /// temporarily incomplete samples).
  ViewerCameraPose? _devicePoseCamera;

  /// Host callback when the user's manual camera gesture leaves device-follow
  /// mode (live TaskController updates its `followPose` state / UI toggle).
  void Function(bool enabled)? onFollowEnabledChanged;

  /// Reused render-layer ARGB colour buffer for dynamic colour modes
  /// (camera distance / Focus). One int per active point; original point data
  /// is never touched.
  Int32List? _dynamicColorBuffer;
  final List<double> _anchorSample = <double>[];
  bool _colorModeChosenByUser = false;

  /// Phase 1 spatial render scheduling. Chunks index the full display set and
  /// never own/copy raw point data. The plan/metrics live in the scheduler.
  final ChunkManager _chunkManager = ChunkManager();
  final PointCloudRenderScheduler _renderScheduler =
      PointCloudRenderScheduler();

  /// Selection mask aligned with `_displayPoints` (non-zero = selected) for
  /// the chunked cloud; selection *computation* always scans the full display.
  Uint8List? _selectedMask;

  /// v0.52 measurement plane isolation: marked display indices keep their
  /// normal colour, every other display point is dimmed (never removed).
  Uint8List? _surfaceIsolationMask;
  int _surfaceIsolationCount = 0;
  vm.Vector3? _surfaceIsolationPlanePointViewer;
  vm.Vector3? _surfaceIsolationPlaneNormalViewer;
  double _surfaceIsolationHalfBandMeters = 0;
  SurfacePlanarRegion? _surfacePlanarRegion;
  Mesh3D? _surfaceMesh;
  int _surfaceMeshTriangleCount = 0;
  double _surfaceMeshCellSizeMeters = 0;

  /// Cloud points passing point-level `isVectorVisible` in the most recent
  /// paint (null = no chunked paint yet / fallback path). Not a count of
  /// distinguishable screen dots.
  int? _lastVisiblePointCount;

  // Phase 1 / P1-7 colour-anchor state. Anchors are sampled from the FULL
  // display set, independent of chunk visibility / selection / gesture LOD.
  //   * live append: anchors FROZEN; new points use current valid anchors;
  //   * camera position C change: EMA anchors + ONE explicit global
  //     invalidation + full-display recolour;
  //   * camera rotation only (first-person, same C): anchors + colour buffer
  //     untouched;
  //   * chunk visibility / viewport / selection / gesture changes: untouched;
  //   * Focus / colour mode / data / density changes: forced full recolour with
  //     the current anchors (or a snap for new data/mode).
  vm.Vector3? _anchorCameraViewer;
  vm.Vector3? _anchorForwardViewer;
  bool _anchorResetPending = true;
  bool _forceFullColorRefresh = true;
  bool _dynamicColorsGloballyInvalid = true;
  bool _poseSettleCandidate = false;
  int _anchorGeneration = 0;
  // P2-3 live-motion colour cadence state.
  final Stopwatch _liveColorClock = Stopwatch()..start();

  // P2.7/P2 visual smoothing (time-based, advanced on existing paint ticks +
  // one trailing settle repaint; no periodic animation loop).
  final Stopwatch _visualClock = Stopwatch()..start();

  /// Per display index: 0 = live-appended, not yet revealed; 1 = already
  /// visible (static/load/rebuild); >1 = first-reveal timestamp (ms).
  Float32List _displayRevealMs = Float32List(0);
  Uint8List _submittedMark = Uint8List(0);
  Uint32List _prevSubmittedIndices = Uint32List(0);
  int _prevSubmittedCount = 0;
  final List<int> _fadeOutIndices = <int>[];
  final List<int> _fadeOutStartMs = <int>[];
  final List<double> _fadeOutAlphas = <double>[];
  Uint32List? _prevColorBuffer;
  int _prevColorLength = 0;
  int _colorValidLength = 0;
  int _colorTransitionStartMs = 0;
  Timer? _visualSettleTimer;
  Duration? _lastLiveColorRefreshAt;
  Timer? _liveColorRefreshTimer;
  bool _liveColorRefreshPending = false;
  int _debugLiveColorDeferrals = 0;
  int _debugActiveListRebuildCount = 0;
  int _debugFullColorRefreshCount = 0;
  int _debugIncrementalColorAppendCount = 0;
  int _debugLastFullColorWriteCount = 0;
  int _debugLastIncrementalColorWriteCount = 0;

  /// Diagnostic counter: how many times [_refreshDynamicColors] actually ran.
  /// Used by Phase 0.5 tests / benchmarks to prove each state mutation
  /// refreshes the dynamic colour buffer exactly once (no duplicate passes).
  int _debugDynamicColorRefreshCount = 0;

  /// Public diagnostic (also used by `tool/phase1_bench`, which is not a test
  /// library, hence no `@visibleForTesting`).
  int get debugDynamicColorRefreshCount => _debugDynamicColorRefreshCount;

  /// Anchor / colour-invalidation diagnostics (Phase 1 / P1-7).
  int get debugAnchorGeneration => _anchorGeneration;
  bool get debugColorsGloballyInvalid => _dynamicColorsGloballyInvalid;
  int get debugFullColorRefreshCount => _debugFullColorRefreshCount;
  int get debugIncrementalColorAppendCount => _debugIncrementalColorAppendCount;
  int get debugLastFullColorWriteCount => _debugLastFullColorWriteCount;
  int get debugLastIncrementalColorWriteCount =>
      _debugLastIncrementalColorWriteCount;
  int get debugChunkBuildCount => _chunkManager.debugBuildCount;

  /// P2-3 diagnostics: how many live pose-motion colour refreshes were
  /// coalesced (deferred until the next cadence tick / settle pass).
  int get debugLiveColorDeferrals => _debugLiveColorDeferrals;
  bool get debugLiveColorRefreshPending => _liveColorRefreshPending;

  /// P2.7/P2: number of removed points currently in the transient fade-out
  /// overlay (same single draw; NOT part of submittedPointCount / budget and
  /// NOT counted in visiblePointCount). Bounded by kViewerMaxFadeOutPoints.
  int get transitionPointCount =>
      _livePreview && _usesDynamicColors && _chunkedPlanActive
      ? _fadeOutIndices.length
      : 0;
  bool get debugVisualSettleTimerScheduled => _visualSettleTimer != null;
  int get debugPrevSubmittedCount => _prevSubmittedCount;
  int get debugFadeOutCount => _fadeOutIndices.length;
  bool get debugLiveSmoothingActive =>
      _livePreview && _usesDynamicColors && _chunkedPlanActive;
  int get debugColorTransitionAgeMs => _colorTransitionStartMs <= 0
      ? -1
      : _visualNowMs() - _colorTransitionStartMs;
  int get debugActiveListRebuildCount => _debugActiveListRebuildCount;
  double? get debugDistanceAnchorNear =>
      _cameraDistanceColors.hasAnchors ? _cameraDistanceColors.near : null;
  double? get debugDistanceAnchorFar =>
      _cameraDistanceColors.hasAnchors ? _cameraDistanceColors.far : null;

  /// Orientation associated with the last anchor update (diagnostics only;
  /// anchor values/colour validity never depend on orientation).
  vm.Vector3? get debugAnchorForwardViewer => _anchorForwardViewer == null
      ? null
      : vm.Vector3.copy(_anchorForwardViewer!);

  /// Identity token of the mutable `_displayPoints` list. Live appends must
  /// grow this list in place (addAll), never replace it with a full copy.
  Object get debugDisplayListIdentity => _displayPoints;

  // 0.26 first-person camera config (FOV / near / far / zoom limits) and
  // projection preference for the first-person camera. Free-orbit keeps its
  // own `_perspective` default (orthographic) + `透视投影` switch.
  ViewerFirstPersonConfig _firstPersonConfig;
  bool _firstPersonPerspective = true;

  // v0.30 measurement 「漫游飞行」: an arbitrary 6DoF pose camera for selecting
  // points (Minecraft-style fly + crosshair). It reuses the first-person
  // projection/pick maths without changing device pose / trajectory follow
  // state; beginFreeFly saves the previous camera, endFreeFly restores it.
  ViewerCameraPose? _freeFlyPose;
  // v0.59: orientation is stored as a forward/up frame, not clamped Euler
  // yaw/pitch. Look deltas rotate this frame directly, so vertical pitch can
  // pass straight up/down and continue without ever hitting a ±85° stop.
  vm.Vector3 _flyForward = vm.Vector3(0, 0, 1);
  vm.Vector3 _flyUp = vm.Vector3(0, 1, 0);
  vm.Vector3 _flyEntryForward = vm.Vector3(0, 0, 1);
  vm.Vector3 _flyEntryUp = vm.Vector3(0, 1, 0);
  vm.Vector3 _flyStartPosition = vm.Vector3.zero();
  vm.Aabb3? _flyWorldBounds;
  bool _flySavedFollowEnabled = false;
  vm.Vector3? _flySavedFollowSource;
  vm.Vector3 _flySavedPivot = vm.Vector3.zero();
  double _flySavedRotationX = 0;
  double _flySavedRotationY = 0;
  double _flySavedRotationZ = 0;
  double _flySavedUserScale = 3;
  Offset _flySavedTranslation = Offset.zero;
  bool _flySavedPerspective = true;

  /// Free-orbit distance-colour camera rig: the eye sits this fraction of the
  /// scene spread behind the pivot along the orbit viewing direction. Gives a
  /// real, non-pivot camera position for distance colouring in free view.
  static const double orbitCameraDistanceFactor = 0.75;

  late final DiTreDiController _camera;
  late final DiTreDiConfig _viewerConfig = DiTreDiConfig(
    defaultPointWidth: _settings.pointWidth,
    supportZIndex: false,
    defaultColorPoints: Colors.white,
    perspective: false,
  );
  final StreamController<String> _messages =
      StreamController<String>.broadcast();

  /// Every message passed to [messages] (synchronous test hook; the host's
  /// SnackBar stream is async and awaiting its subscription cancel inside
  /// widget tests' fake-async zone can deadlock).
  final List<String> _debugMessages = <String>[];

  List<String> get debugMessages => List<String>.unmodifiable(_debugMessages);

  /// Repaint trigger for [PointCloudScenePainter]: fired only when the rendered
  /// scene changes (data, colour mode, point widths, axes, pivot, selection
  /// filter, interaction downsampling). Host rebuilds and selection-path
  /// preview moves (which only repaint the orange overlay) do not fire it, so
  /// drawing a polygon never re-rasterises the whole cloud.
  final ChangeNotifier _sceneNotifier = ChangeNotifier();

  Listenable get sceneRepaint => _sceneNotifier;

  int _debugListenerCount = 0;

  /// Live [addListener] count (regression tests: must not grow with rebuilds).
  @visibleForTesting
  int get debugListenerCount => _debugListenerCount;

  @override
  void addListener(VoidCallback listener) {
    _debugListenerCount++;
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    if (_debugListenerCount > 0) _debugListenerCount--;
    super.removeListener(listener);
  }

  // ---------------------------------------------------------------------------
  // Data
  // ---------------------------------------------------------------------------

  PcdParseResult? _result;
  String? _lastError;
  bool _isLoading = false;
  bool _disposed = false;
  int _loadSeq = 0;

  // v0.31 post-result viewer mode (PcdViewerPage only; live mapping leaves
  // this false):
  //  * static (non-interacting) frames submit the FULL display set — no 25k
  //    render-only LOD; only interaction frames keep the 25k gesture budget
  //    ("移动的时候不显示那么多点" is allowed).
  //  * distance colouring is frozen to the reference camera captured on the
  //    first colour pass; camera orbit/zoom/pan never recolour it, so the
  //    point cloud colours stay stable while inspecting the result. Focus /
  //    colour-mode changes still refresh (at the same frozen reference).
  bool _postViewMode = false;
  vm.Vector3? _postColorCameraViewer;

  // v0.47 — progressive post-view reveal (方案一). Gesture end no longer jumps
  // from 25k to the entire display set in one frame: a timer grows the
  // render-only static budget through [ProgressiveRevealRamp], guided by
  // FrameTiming build+raster. Default 「流畅」 caps at a smooth budget and backs
  // off to the last fast level when a step is too slow; 「完整」 keeps ramping to
  // all display points (user opt-in; the last heavy frames may still jank).
  late final ProgressiveRevealRamp _postRevealRamp;
  late final LiveStartupRevealRamp _liveStartupRamp;
  bool _liveStartupEnabled = false;
  bool _liveStartupPending = false;
  Timer? _liveStartupTimer;
  final bool _progressiveFrameFeedback;
  Timer? _progressiveRevealTimer;
  bool _frameTimingsRegistered = false;
  double? _lastFrameWorkMs;
  int _noFrameSampleTicks = 0;
  int _postRevealDisplayCount = -1;
  bool _postRevealFull = false;

  /// True while points are being appended incrementally from the native
  /// preview stream (smooth live rendering) rather than loaded from a PCD file.
  bool _livePreview = false;
  int _previewSourceCount = 0;

  /// Trajectory in viewer axes (x, z, -y); drawn as a warm-gold polyline.
  final List<vm.Vector3> _trajectory = <vm.Vector3>[];

  /// Live pose-follow view state (0.23): when enabled and a tracked pose is
  /// known, the pivot/focus follows the newest pose and the scene uses a fixed
  /// local ~5 m near-field window instead of the whole-map bounds. Off by
  /// default so the post-viewer keeps its global 3× Capture view; the live
  /// TaskController enables it for real-time capture / replay.
  bool _followEnabled = false;
  vm.Vector3? _followSource;

  /// Follow range preset (室内 1m / 标准 5m / 室外 10m). Default standard 5 m
  /// (the 0.23 default); the host UI offers the other two modes.
  ViewerFollowRange _followRange = ViewerFollowRange.standard;

  /// Projection: **false = orthographic (default, 0.24)** — parallel surfaces
  /// no longer converge / overlap as with perspective, so boundaries read
  /// more clearly while modelling. True = optional perspective projection
  /// (switch in 显示设置 / `setPerspective`).
  bool _perspective = false;

  /// ALL source points in PCD/world coordinates available for density sampling:
  /// every parsed point of a loaded PCD, or the cumulative registered points of
  /// the live preview stream. Old points are retained here for the whole task
  /// (density changes re-sample from this list; live appends never evict it).
  List<Point3D> _sourcePoints = <Point3D>[];

  /// P2-5: live preview raw source points are kept in a compact growable
  /// Float32List (x,y,z per finite raw point, PCD/source axes) instead of one
  /// `Point3D`+`Vector3` object per raw point. Every received live point is
  /// still retained (never evicted); density changes re-sample snapshot
  /// `_sourcePoints` followed by these live raw points in registration order.
  /// This removes ~8k Point3D+Vector3 allocations per 10 Hz tick and shrinks
  /// live memory; append only allocates display `Point3D` for NEW voxels.
  Float32List _liveSourceXyz = Float32List(0);
  int _liveSourceCount = 0;

  /// Voxel keys currently represented in [_displayPoints] (one point per
  /// occupied voxel at the selected [ViewerSettings.density]).
  final Set<int> _activeVoxelKeys = <int>{};

  List<Point3D> _displayPoints = <Point3D>[];
  List<Point3D> _heightPoints = <Point3D>[];
  List<Point3D> _flatPoints = <Point3D>[];
  List<Point3D> _activePoints = <Point3D>[];

  double _minDistance = 0;
  double _maxDistance = 0;
  double _zMin = 0;
  double _zMax = 0;

  // ---------------------------------------------------------------------------
  // Camera / interaction / selection state (Capture semantics)
  // ---------------------------------------------------------------------------

  Size _viewerSize = Size.zero;
  vm.Vector3 _pivotCenter = vm.Vector3.zero();
  vm.Aabb3 _sceneBounds = vm.Aabb3.minMax(
    vm.Vector3(-1, -1, -1),
    vm.Vector3(1, 1, 1),
  );
  bool _isInteracting = false;

  /// Phase 0.5: internal camera resets/hand-offs (_applyDefaultCamera,
  /// _handoffPoseToOrbit) update the DiTreDiController inside a batch whose
  /// caller performs exactly one [_refreshActive] / [_refreshDynamicColors]
  /// after the pivot/bounds/active list are consistent. Suppress the camera
  /// listener's transient colour pass during that window (the painter still
  /// repaints from the camera's own notification). User gestures never set
  /// this flag and keep their per-camera-update refresh.
  bool _suppressCameraColorRefresh = false;
  bool _selectionModeEnabled = false;
  bool _pivotPickMode = false;
  bool _isSelectingRegion = false;
  bool _selectionNeedsReapply = false;
  List<Offset> _selectionPathPoints = <Offset>[];
  // v0.35: repeated selection REFINES the existing selection. Every closed
  // loop's screen polygon is kept so density change / live reload can reapply
  // the intersection; `_selectedIndices` is the intersection of all region
  // hits (first loop = initial region, each further loop narrows it).
  List<List<Offset>> _selectionPolygons = <List<Offset>>[];
  bool _selectionRefine = false;
  List<int>? _selectedIndices;

  double _scaleStartUserScale = 1.0;
  Offset _lastFocalPoint = Offset.zero;
  bool _poseGestureExited = false;
  Timer? _interactionRestoreTimer;

  // ---------------------------------------------------------------------------
  // Streams / simple getters
  // ---------------------------------------------------------------------------

  /// Transient viewer messages (pivot picked/reset, selection state, defaults
  /// restored). The host shows them through its SnackBar helper.
  Stream<String> get messages => _messages.stream;

  ViewerSettings get settings => _settings;

  /// True for the post-result PCD viewer (`PcdViewerPage`): full static data +
  /// frozen camera-distance colours; interaction keeps the gesture LOD budget.
  bool get postViewMode => _postViewMode;

  /// Switches the post-result viewer rendering policy. Live mapping keeps false
  /// (its existing 25k stable-lod + dynamic live colours are unchanged).
  void setPostViewMode(bool enabled) {
    if (_disposed || _postViewMode == enabled) return;
    if (enabled) _cancelLiveStartupReveal();
    _postViewMode = enabled;
    _chunkManager.setHierarchicalSampling(
      enabled,
      displayPoints: _displayPoints,
    );
    _postColorCameraViewer = null;
    _postRevealFull = false;
    _stopProgressiveRevealTimer();
    _postRevealDisplayCount = _displayPoints.length;
    _postRevealRamp.reset(
      displayPoints: _displayPoints.length,
      showFull: false,
    );
    _resetDynamicColorState();
    _refreshActive();
    _safeNotify(scene: true);
  }

  /// True when the post-result viewer is in 「完整」 mode: after settling it
  /// keeps ramping until ALL visible display points are submitted. Default is
  /// false (「流畅」 adaptive budget, capped at [kViewerProgressiveSmoothPointLimit]).
  bool get postRevealFull => _postRevealFull;

  /// True while the post-view settle ramp is growing / verifying frames.
  bool get isProgressiveRevealActive => _postRevealRamp.active;

  /// Current render-only static budget in the post viewer (≤ display count).
  int get progressiveRevealBudget => _postViewMode ? _postStaticLimit : 0;

  /// Target of the current post-view progressive reveal (smooth cap or full).
  int get progressiveRevealTarget => _postViewMode
      ? _postRevealRamp.targetFor(_displayPoints.length, _postRevealFull)
      : 0;

  /// Switches the post viewer between 「流畅」 (adaptive, default) and 「完整」
  /// (all display points; may jank on very large clouds). No-op in live mode.
  /// Mid-ramp smooth→full continues from the current budget; full→smooth
  /// returns immediately to the capped target if the current budget exceeds it.
  void setPostRevealFull(bool full) {
    if (_disposed || !_postViewMode || _postRevealFull == full) return;
    _postRevealFull = full;
    if (_isInteracting) {
      _safeNotify();
      return;
    }
    _retargetPostReveal();
    _updateRenderPlan();
    _safeNotify(scene: true);
  }

  /// Capture camera controller (rotation / translation / userScale). Also keeps
  /// `scale` in sync with ditredi's `modelScale * viewScale * userScale`.
  DiTreDiController get camera => _camera;

  DiTreDiConfig get viewerConfig => _viewerConfig;

  /// Symmetric scene bounds around the current pivot (Capture `_sceneBounds`).
  vm.Aabb3 get sceneBounds => _sceneBounds;

  Size get viewerSize => _viewerSize;

  bool get hasData => _displayPoints.isNotEmpty;

  /// Raw point count of the last parsed snapshot (before `maxPoints` sampling),
  /// or the cumulative native preview point count in live-preview mode.
  int get sourcePointCount =>
      _livePreview ? _previewSourceCount : (_result?.sourcePointCount ?? 0);

  /// True when the current cloud is being fed by incremental preview chunks.
  bool get isLivePreview => _livePreview;

  /// True while a fresh live-mapping session is still growing its submitted
  /// point budget from the slow-start baseline toward the steady 25k budget.
  bool get isLiveStartupRevealActive => _livePreview && _liveStartupRamp.active;

  /// Current slow-start submitted-point budget (0 before the ramp begins).
  int get liveStartupRevealBudget => _liveStartupRamp.budget;

  /// Enables/disables the live-mapping startup render ramp. The mapping task
  /// enables it; direct embeddings/tests keep the previous immediate budget.
  void setLiveStartupRevealEnabled(bool enabled) {
    if (_disposed || _liveStartupEnabled == enabled) return;
    _liveStartupEnabled = enabled;
    if (!enabled) {
      _cancelLiveStartupReveal();
      return;
    }
    if (_livePreview && _displayPoints.isNotEmpty) {
      _liveStartupPending = true;
      _maybeStartLiveStartupReveal();
    }
  }

  int get trajectoryPointCount => _trajectory.length;

  /// Trajectory data exists (regardless of the show/hide setting).
  bool get hasTrajectory => _trajectory.length >= 2;

  /// Trajectory is drawn on the canvas (data exists AND the user setting is on).
  bool get trajectoryVisible =>
      _settings.showTrajectory && _trajectory.length >= 2;

  /// Trajectory points in viewer axes (read-only view for tests / embedding).
  List<vm.Vector3> get trajectoryViewer =>
      List<vm.Vector3>.unmodifiable(_trajectory);

  /// Whether the live follow preference is on (even before the first pose).
  bool get followEnabled => _followEnabled;

  /// True when following is actually applied: preference on AND a tracked pose
  /// has been received (device pose or legacy position-only follow).
  bool get _followActive => _followEnabled && _followSource != null;
  bool get followActive => _followActive;

  /// 0.26: true while the camera is a **first-person** camera driven by a
  /// valid device attitude+gravity pose (origin-first-person for post/initial,
  /// or live device-follow when the device position is tracked). When false
  /// the existing orbit/Euler camera is used (free observation, or legacy
  /// position-follow for old data without attitude+gravity).
  bool get poseCameraActive =>
      _freeFlyPose != null || (_followEnabled && _devicePoseCamera != null);
  bool get hasDevicePose => _devicePoseCamera != null;

  /// True while the measurement 「漫游飞行」 6DoF camera owns projection/picking.
  /// Device pose / trajectory follow state is saved and restored around it.
  bool get freeFlyActive => _freeFlyPose != null;

  /// The free-fly camera pose in viewer axes (null unless [freeFlyActive]).
  ViewerCameraPose? get freeFlyPose => _freeFlyPose;
  vm.Vector3 get freeFlyPositionViewer =>
      _freeFlyPose?.position ?? vm.Vector3.zero();
  double get freeFlyYawDegrees {
    final f = _freeFlyPose?.forward ?? _flyForward;
    return math.atan2(f.x, f.z) * 180.0 / math.pi;
  }

  double get freeFlyPitchDegrees {
    final f = _freeFlyPose?.forward ?? _flyForward;
    return math.asin(f.y.clamp(-1.0, 1.0).toDouble()) * 180.0 / math.pi;
  }

  vm.Aabb3? get freeFlyWorldBoundsViewer => _flyWorldBounds;

  /// First-person camera is active (alias of [poseCameraActive], excluding the
  /// measurement free-fly camera used only in the PCD viewer).
  bool get firstPersonActive => _freeFlyPose == null && poseCameraActive;

  /// Origin first-person: camera anchored at the world origin `(0,0,0)`,
  /// orientation from the latest valid device attitude+gravity (post viewer
  /// initial state / no live device position).
  bool get firstPersonAtOrigin =>
      _freeFlyPose == null && poseCameraActive && !_followActive;

  /// Live device-follow first-person: camera position = current tracked
  /// device position (live capture/replay while following).
  bool get firstPersonFollowingDevice =>
      _freeFlyPose == null && poseCameraActive && _followActive;

  /// Latest smoothed device camera pose (viewer axes); null when no valid
  /// attitude+gravity pose has been received yet. [position] is the actual
  /// device position.
  ViewerCameraPose? get deviceCameraPose => _devicePoseCamera;

  /// Effective first-person camera pose: origin-first-person (position
  /// `(0,0,0)`, latest device orientation) or live follow (device position +
  /// orientation). Null unless [firstPersonActive].
  ViewerCameraPose? get firstPersonCameraPose {
    if (_freeFlyPose != null) return _freeFlyPose;
    if (!poseCameraActive) return null;
    final device = _devicePoseCamera!;
    if (_followActive) return device;
    return viewerCameraPoseAtOrigin(device);
  }

  /// Vertical FOV (degrees) used by the first-person camera; default 65°.
  double get firstPersonFovDegrees => _firstPersonConfig.sanitizedFov;
  ViewerFirstPersonConfig get firstPersonConfig => _firstPersonConfig;

  /// Current camera world position used by the distance colouring
  /// (viewer axes), i.e. the **actual camera position**, never the pivot proxy:
  ///  * first-person (origin) → world origin `(0,0,0)`;
  ///  * first-person (live follow) → current device position;
  ///  * free/orbit → real orbit-rig eye behind the pivot along the viewing
  ///    direction.
  vm.Vector3 get cameraWorldPositionViewer {
    if (_freeFlyPose != null) return _freeFlyPose!.position;
    if (poseCameraActive) {
      return _followActive ? _devicePoseCamera!.position : vm.Vector3.zero();
    }
    final spread = _sceneBounds.max.x - _sceneBounds.min.x;
    final spreadY = _sceneBounds.max.y - _sceneBounds.min.y;
    final spreadZ = _sceneBounds.max.z - _sceneBounds.min.z;
    final maxSpread = math.max(spread, math.max(spreadY, spreadZ));
    final orbitDistance = math.max(3.0, maxSpread * orbitCameraDistanceFactor);
    return ViewerPoseTracker.orbitEyePosition(
      pivot: _pivotCenter,
      rotationXDeg: _camera.rotationX,
      rotationYDeg: _camera.rotationY,
      rotationZDeg: _camera.rotationZ,
      orbitDistanceMeters: orbitDistance,
    );
  }

  /// Same camera position in source/PCD world coords.
  vm.Vector3 get cameraWorldPositionSource =>
      viewerToSource(cameraWorldPositionViewer);

  /// Unit camera viewing direction in viewer axes for the current camera mode:
  /// free-fly / first-person pose forward, otherwise the orbit/Euler view
  /// forward. Uses exactly the same cameras as [cameraWorldPositionViewer] and
  /// projection, so a camera-space depth frame in source metres can be built as
  /// `CameraDepthAxis(originSource: cameraWorldPositionSource,
  /// forwardSource: cameraForwardSource)` for depth layering.
  vm.Vector3 get cameraForwardViewer {
    if (_freeFlyPose != null) return vm.Vector3.copy(_freeFlyPose!.forward);
    if (poseCameraActive) {
      final pose = firstPersonCameraPose;
      if (pose != null) return vm.Vector3.copy(pose.forward);
    }
    return ViewerPoseTracker.orbitViewForward(
      rotationXDeg: _camera.rotationX,
      rotationYDeg: _camera.rotationY,
      rotationZDeg: _camera.rotationZ,
    );
  }

  /// Unit camera viewing direction in source/PCD axes (metres; same units as
  /// source coordinates). Pair with [cameraWorldPositionSource] to construct a
  /// `CameraDepthAxis` for the phase-2 grouping service.
  vm.Vector3 get cameraForwardSource => viewerToSource(cameraForwardViewer);

  /// Focus Mode state (independent of polygon selection/filtering).
  ViewerFocusState get focusState => _focus.state;
  bool get focusModeEnabled => _focus.enabled;
  bool get focusHasSelection => _focus.hasSelection;

  /// True while a measurement plane isolation highlight is active.
  bool get surfaceIsolationActive => _surfaceIsolationMask != null;
  int get surfaceIsolationCount => _surfaceIsolationCount;

  @visibleForTesting
  Uint8List? get debugSurfaceIsolationMask {
    final mask = _surfaceIsolationMask;
    return mask == null ? null : Uint8List.fromList(mask);
  }

  bool get hasSurfaceMesh => _surfaceMesh != null;
  int get debugSurfaceMeshTriangleCount => _surfaceMeshTriangleCount;
  double get debugSurfaceMeshCellSizeMeters => _surfaceMeshCellSizeMeters;
  @visibleForTesting
  bool get debugHierarchicalSampling => _chunkManager.hierarchicalSampling;

  /// Distance colouring is now the dynamic render-layer camera-distance ramp;
  /// height/flat are static unless Focus Mode or plane isolation needs the
  /// modulation buffer.
  bool get _usesDynamicColors =>
      _focus.enabled ||
      _surfaceIsolationMask != null ||
      _settings.colorMode == ViewerColorMode.distance;

  /// Reused render-layer colour buffer for dynamic colour modes; null for the
  /// original static colour modes. Entries are indexed by **display index**
  /// (0..displayPointCount-1); spare capacity from geometric growth is hidden
  /// by returning a fresh view/copy of exactly `displayPointCount` entries.
  @visibleForTesting
  Int32List? get debugDynamicColorBuffer {
    final buf = _dynamicColorBuffer;
    if (buf == null) return null;
    final n = math.min(_displayPoints.length, buf.length);
    return Int32List.fromList(Int32List.sublistView(buf, 0, n));
  }

  /// Latest tracked pose from which the follow view is computed (world/PCD
  /// coordinates), or null before the first tracked pose / after [clear].
  vm.Vector3? get followPoseSource =>
      _followSource == null ? null : vm.Vector3.copy(_followSource!);

  /// Current follow range preset (室内 1m / 标准 5m / 室外 10m).
  ViewerFollowRange get followRange => _followRange;

  /// Selected follow range in metres (ring radius; 1 / 5 / 10). The rendered
  /// local sphere uses `max(followRangeMeters, 3.5 m)` (indoor keeps context).
  double get followRangeMeters => _followRange.meters;

  /// Effective projection mode for the currently active camera:
  /// * first-person → perspective by default (FOV 65°, real near/far); the
  ///   `透视投影` switch can still opt into an orthographic first-person view;
  /// * free orbit → original default orthographic, switchable to perspective.
  bool get perspective =>
      poseCameraActive ? _firstPersonPerspective : _perspective;

  /// True when the first-person camera is currently using the perspective
  /// projection (with the FOV/near/far matrix).
  bool get firstPersonPerspectiveActive =>
      poseCameraActive && _firstPersonPerspective;

  /// Points sampled into the display set: one representative per occupied
  /// voxel at the selected [ViewerSettings.density]. Not a fixed point budget —
  /// it grows with the scanned area (old occupied voxels stay represented).
  int get displayPointCount => _displayPoints.length;

  // -------------------------------------------------------------------------
  // Phase 1 render metrics — deliberately distinct, never mix them:
  //  * visibleChunkPointCount: Σ pointCount of chunks passing the AABB/frustum
  //    test (before point-level clipping, selection mask and gesture stride).
  //  * submittedPointCount: points the cloud figure actually iterates/writes
  //    (visible chunks, selection mask, gesture LOD stride; no overlays).
  //  * visiblePointCount: points passing point-level isVectorVisible in the
  //    last chunked paint (not distinguishable dots; null on fallback path).
  //  * displayPointCount / sourcePointCount: full density display set / raw.
  // -------------------------------------------------------------------------
  bool get _chunkedPlanActive => _renderScheduler.plan.usesChunkPath;

  int get totalChunkCount => _chunkManager.chunks.length;
  int get debugRenderPlanGeneration => _renderScheduler.plan.generation;
  int get visibleChunkCount =>
      _chunkedPlanActive ? _renderScheduler.plan.visibleChunkCount : 0;

  /// AABB/frustum-visible chunk points. Falls back to the full display count
  /// when chunk culling is unavailable on this frame (never hides data).
  int get visibleChunkPointCount => _chunkedPlanActive
      ? _renderScheduler.plan.visibleChunkPointCount
      : _displayPoints.length;

  /// Points actually submitted to the cloud figure: visible chunks ∩ selection
  /// mask, then the render-only LOD budget (interaction budget while gesturing,
  /// persistent quality budget on static / live-follow frames). Fallback path =
  /// legacy active list length / selected subset.
  int get submittedPointCount => _chunkedPlanActive
      ? _renderScheduler.plan.submittedPointCount
      : _fallbackSubmittedPointCount();

  int get _activeRenderBudget {
    if (_isInteracting) return kViewerInteractionPointLimit;
    if (_postViewMode) {
      // v0.47: render-only static budget = current progressive-reveal budget
      // (smooth adaptive cap by default; full when the user opts in). Display,
      // picking, selection, measurement and Focus still use the full data.
      return _postStaticLimit;
    }
    return kViewerStaticRenderPointLimit;
  }

  /// Current post-view static render budget. Falls back to the default target
  /// before the first plan sync (e.g. while display points are still loading).
  int get _postStaticLimit {
    final n = _displayPoints.length;
    if (n <= 0) return 1;
    if (_postRevealRamp.hasRun && _postRevealDisplayCount == n) {
      return _postRevealRamp.budget.clamp(1, n);
    }
    final target = _postRevealRamp.targetFor(n, _postRevealFull);
    return math.max(1, target);
  }

  int _fallbackStrideFor(int base) {
    final budget = _activeRenderBudget;
    if (base <= 0 || base <= budget) return 1;
    return (base / budget).ceil();
  }

  /// Legacy fallback count (chunks/viewport unavailable): selected subset or
  /// full display, downsampled by the same render-budget rule. Does not depend
  /// on the cached `_activePoints` list (which live append no longer rebuilds).
  int _fallbackSubmittedPointCount() {
    final base = _selectedIndices?.length ?? _displayPoints.length;
    if (base <= 0) return 0;
    final stride = _fallbackStrideFor(base);
    if (stride == 1) return base;
    return ((base - 1) ~/ stride) + 1;
  }

  /// Render-only LOD stride currently applied to submitted points (1 = none).
  int get submittedStride => _chunkedPlanActive
      ? _renderScheduler.plan.submittedStride
      : _fallbackStrideFor(_selectedIndices?.length ?? _displayPoints.length);

  /// Point budget used for this frame (interaction vs persistent quality).
  int get renderPointBudget => _chunkedPlanActive
      ? _renderScheduler.plan.pointBudget
      : _activeRenderBudget;

  /// True whenever submitted points are strided (interaction or static quality
  /// budget). Data/display/picking/selection/Focus are never reduced by this.
  bool get isRenderLodActive => submittedStride > 1;

  /// True when a non-interacting frame is strided by the persistent quality
  /// budget (UI trailing label `画质降采样`; interaction label takes precedence).
  bool get isStaticRenderLodActive => !_isInteracting && submittedStride > 1;

  /// Cloud points that passed point-level clipping (`isVectorVisible`) in the
  /// most recent chunked paint; `null` when no such paint exists / fallback.
  int? get visiblePointCount => _lastVisiblePointCount;

  /// Full display set in viewer axes (read-only view for tests/diagnostics).
  List<Point3D> get debugDisplayPoints =>
      List<Point3D>.unmodifiable(_displayPoints);

  /// v0.36 G1 measurement data source: complete display points in **source
  /// world coordinates** (metres). Never uses the 25k render LOD / submitted
  /// set. When [selectedOnly] is true and a selection filter is active, only
  /// points inside the final selection mask are returned (range = selection);
  /// otherwise all display points are returned. Read-only copy; callers must
  /// not mutate. Off-main-isolate heavy math is left to the caller.
  List<vm.Vector3> measurementSourcePoints({bool selectedOnly = true}) {
    final mask = selectedOnly ? _selectedMask : null;
    if (mask == null) {
      return <vm.Vector3>[
        for (final p in _displayPoints) viewerToSource(p.position),
      ];
    }
    final out = <vm.Vector3>[];
    final n = math.min(mask.length, _displayPoints.length);
    for (var i = 0; i < n; i++) {
      if (mask[i] != 0) out.add(viewerToSource(_displayPoints[i].position));
    }
    return out;
  }

  /// Complete display-point patch around a source-world point, used by the
  /// surface-lock fitter. This is intentionally independent of the 16 px / 512
  /// candidate cap: density changes the number of points, not the spatial
  /// extent. Respects the active polygon selection when [selectedOnly] is true
  /// and never reads render-LOD/submitted points.
  ///
  /// Distances are tested in viewer axes (a rigid transform of source axes) and
  /// converted back to source coordinates only for members inside the sphere.
  List<ViewerPickCandidate> localPickCandidatesAroundSource({
    required vm.Vector3 centerSource,
    required double radiusMeters,
    bool selectedOnly = true,
  }) {
    if (_displayPoints.isEmpty ||
        !radiusMeters.isFinite ||
        radiusMeters <= 0 ||
        !centerSource.x.isFinite ||
        !centerSource.y.isFinite ||
        !centerSource.z.isFinite) {
      return const <ViewerPickCandidate>[];
    }
    final r = radiusMeters.clamp(0.05, 5.0).toDouble();
    final r2 = r * r;
    final centerViewer = sourceToViewer(centerSource);
    final mask = selectedOnly ? _selectedMask : null;
    final count = mask == null
        ? _displayPoints.length
        : math.min(mask.length, _displayPoints.length);
    final camera = cameraWorldPositionSource;
    final forward = cameraForwardSource;
    final center2D = viewerSize.center(Offset.zero);
    final out = <ViewerPickCandidate>[];
    for (var i = 0; i < count; i++) {
      if (mask != null && mask[i] == 0) continue;
      final pv = _displayPoints[i].position;
      final dx = pv.x - centerViewer.x;
      final dy = pv.y - centerViewer.y;
      final dz = pv.z - centerViewer.z;
      if (dx * dx + dy * dy + dz * dz > r2) continue;
      final source = viewerToSource(pv);
      final screen = projectSourceToScreen(source);
      final depth = (source - camera).dot(forward);
      out.add(
        ViewerPickCandidate(
          displayIndex: i,
          sourcePosition: source,
          screenPosition: screen ?? center2D,
          screenDistance: screen == null
              ? double.infinity
              : (screen - center2D).distance,
          depth: depth.isFinite ? depth : double.infinity,
        ),
      );
    }
    return out;
  }

  /// P0/P2.7 stability diagnostics — chunks & current plan (read-only views).
  List<ViewerChunk> get debugChunks =>
      List<ViewerChunk>.unmodifiable(_chunkManager.chunks);
  ViewerRenderPlan get debugRenderPlan => _renderScheduler.plan;

  /// Enumerates the display indices that the current chunk plan submits, in
  /// the same order the cloud figure paints them. P0 baseline mirrors the
  /// legacy global-ordinal stride selection (`candidateOrdinal % stride`).
  /// (P1 will return the explicit stable submitted list instead.) For the
  /// chunk-less fallback the same strided/sampled active selection is used;
  /// intended for stability benchmarks/tests only (allocates a list).
  Uint32List debugSubmittedDisplayIndices() {
    final plan = _renderScheduler.plan;
    final out = <int>[];
    if (plan.usesChunkPath && _chunkManager.chunks.isNotEmpty) {
      if (plan.stableSampling) {
        // P2.7: authoritative stable submitted set (already mask-filtered).
        final n = plan.submittedIndexCount;
        final list = plan.submittedDisplayIndices;
        final copy = Uint32List(n);
        if (n > 0) copy.setRange(0, n, list);
        return copy;
      }
      final chunks = _chunkManager.chunks;
      final vis = plan.visibleChunkIndices;
      final mask = _selectedMask;
      final stride = plan.submittedStride > 0 ? plan.submittedStride : 1;
      var ordinal = 0;
      for (var ci = 0; ci < plan.visibleChunkCount; ci++) {
        final chunk = chunks[vis[ci]];
        final indices = chunk.displayIndices;
        for (var j = 0; j < indices.length; j++) {
          final index = indices[j];
          if (mask != null && mask[index] == 0) continue;
          final use = (ordinal % stride) == 0;
          ordinal++;
          if (use) out.add(index);
        }
      }
      return Uint32List.fromList(out);
    }
    final selected = _selectedIndices;
    final base =
        selected ?? List<int>.generate(_displayPoints.length, (i) => i);
    final stride = _fallbackStrideFor(base.length);
    for (var i = 0; i < base.length; i += stride) {
      out.add(base[i]);
    }
    return Uint32List.fromList(out);
  }

  /// Base colour list aligned with display indices (distance → display points;
  /// height/flat → static colour points). For tests/diagnostics.
  List<Point3D> get debugBasePoints => List<Point3D>.unmodifiable(_basePoints);

  int get selectedCount => _selectedIndices?.length ?? 0;
  bool get hasSelection => _selectedIndices != null;
  bool get isInteracting => _isInteracting;
  bool get selectionModeEnabled => _selectionModeEnabled;
  bool get pivotPickMode => _pivotPickMode;
  bool get isSelectingRegion => _isSelectingRegion;
  List<Offset> get selectionPathPoints => _selectionPathPoints;
  bool get selectionNeedsReapply => _selectionNeedsReapply;

  bool get isLoading => _isLoading;
  String? get lastError => _lastError;
  bool get hasColorSource => _result?.hasColor ?? false;
  String get dataType => _result?.dataType ?? '';

  double get minDistance => _minDistance;
  double get maxDistance => _maxDistance;
  double get zMin => _zMin;
  double get zMax => _zMax;

  /// Pivot in viewer axes (x, y, z) = source (x, z, -y).
  vm.Vector3 get pivotViewer => vm.Vector3.copy(_pivotCenter);

  /// Pivot converted back to PCD source coordinates (x, y, z). Displayed in the
  /// overlay info and in pivot SnackBar messages.
  vm.Vector3 get pivotSource =>
      vm.Vector3(_pivotCenter.x, -_pivotCenter.z, _pivotCenter.y);

  /// Camera getters (tests / embedding).
  double get rotationX => _camera.rotationX;
  double get rotationY => _camera.rotationY;
  double get rotationZ => _camera.rotationZ;
  double get userScale => _camera.userScale;
  Offset get translation => _camera.translation;

  /// Host HUD legend for the current settings + stats, or `null` without data.
  ViewerLegend? get legend {
    if (_displayPoints.isEmpty) return null;
    return viewerLegendFor(
      mode: _settings.colorMode,
      minDistance: _minDistance,
      maxDistance: _maxDistance,
      zMin: _zMin,
      zMax: _zMax,
    );
  }

  // ---------------------------------------------------------------------------
  // Loading / clearing
  // ---------------------------------------------------------------------------

  /// Parses [path] with Capture's [PcdFileParser] (ALL source points) and
  /// rebuilds the density-sampled display cloud from them. Density is spatial
  /// (voxel grid), not a count cap, so the whole scan stays covered.
  ///
  /// * first load after construction / [clear] resets the camera to Capture's
  ///   defaults, resets the pivot and drops any selection;
  /// * subsequent live updates keep camera / pivot and keep an active polygon
  ///   selection filter (re-projected against the new snapshot);
  /// * the scene bounds are recalculated for the new cloud.
  ///
  /// Returns `false` (silently) when parsing fails or the load was superseded
  /// by [clear] / a newer load; the previous data is kept in that case.
  Future<bool> loadSnapshot(String path) async {
    if (!ViewerPerfProbe.enabled) return loadSnapshotImpl(path);
    final sw = Stopwatch()..start();
    final ok = await loadSnapshotImpl(path);
    ViewerPerfProbe.event(
      'loadSnapshot',
      sw.elapsedMicroseconds,
      fields: <String, Object>{
        'ok': ok ? 1 : 0,
        'source': _sourcePoints.length,
        'display': _displayPoints.length,
        'chunks': _chunkManager.chunks.length,
      },
    );
    return ok;
  }

  Future<bool> loadSnapshotImpl(String path) async {
    final trimmed = path.trim();
    if (_disposed || trimmed.isEmpty) return false;
    final seq = ++_loadSeq;
    final firstLoad = _displayPoints.isEmpty;
    _isLoading = true;
    _safeNotify();
    PcdParseResult result;
    try {
      result = await _parser.parse(trimmed, pointWidth: _settings.pointWidth);
    } catch (e) {
      if (_disposed || seq != _loadSeq) return false;
      _lastError = 'PCD 加载失败: $e';
      _isLoading = false;
      _safeNotify();
      return false;
    }
    if (_disposed || seq != _loadSeq) return false;

    _lastError = null;
    _result = result;
    _livePreview = false;
    _pivotPickMode = false;
    _cancelLiveStartupReveal();
    _previewSourceCount = 0;
    _sourcePoints = List<Point3D>.of(result.points, growable: true);
    _liveSourceXyz = Float32List(0);
    _liveSourceCount = 0;
    _rebuildDensityView();
    _chunkManager.buildFromDisplayPoints(_displayPoints);
    _lastVisiblePointCount = null;
    _clearSurfaceIsolationState();
    _resetDynamicColorState();
    if (firstLoad) {
      _applyDefaultCamera();
      // In live pose-follow mode the first real cloud must still be centred on
      // the current pose (the local window stays anchored there), not origin.
      _pivotCenter = _followActive
          ? _toViewerAxes(_followSource!)
          : vm.Vector3.zero();
      _clearSelectionState();
      _selectionModeEnabled = false;
      _isSelectingRegion = false;
      _selectionPathPoints = <Offset>[];
    }
    // Scene bounds depend on the pivot (kept across live updates) and the new
    // display points; the selection re-projection below needs the new bounds.
    _rebuildSceneBounds();
    if (!firstLoad && _selectionPolygons.isNotEmpty) {
      // Live update while polygon filter(s) are active: keep the union applied
      // to the new snapshot (Capture selection filter survives live refreshes).
      if (!_reapplySelectionWithPredictedScale(_selectionPolygons)) {
        _selectedIndices = null;
        _selectionNeedsReapply = true;
      }
    }
    if (_displayPoints.isEmpty) {
      // An empty snapshot leaves nothing to filter; the next load is a first
      // load again (camera reset).
      _clearSelectionState();
      _selectionModeEnabled = false;
      _isSelectingRegion = false;
      _selectionPathPoints = <Offset>[];
      _pivotCenter = _followActive
          ? _toViewerAxes(_followSource!)
          : vm.Vector3.zero();
      _rebuildSceneBounds();
    }
    _isLoading = false;
    _syncSelectedMask();
    _refreshActive();
    _safeNotify(scene: true);
    return true;
  }

  /// Empties the viewer and resets every per-map flag (camera defaults, pivot,
  /// selection, interaction). Settings are kept. The next [loadSnapshot] is a
  /// first load and resets the camera again.
  void clear() {
    if (_disposed) return;
    _loadSeq++;
    _result = null;
    _lastError = null;
    _isLoading = false;
    _livePreview = false;
    _pivotPickMode = false;
    _cancelLiveStartupReveal();
    _previewSourceCount = 0;
    _sourcePoints = <Point3D>[];
    _liveSourceXyz = Float32List(0);
    _liveSourceCount = 0;
    _activeVoxelKeys.clear();
    _trajectory.clear();
    _followSource = null;
    _poseTracker.reset();
    _devicePoseCamera = null;
    _focus.reset();
    _clearSurfaceIsolationState();
    _resetDynamicColorState();
    _displayRevealMs = Float32List(0);
    _displayPoints = <Point3D>[];
    _heightPoints = <Point3D>[];
    _flatPoints = <Point3D>[];
    _activePoints = <Point3D>[];
    _chunkManager.clear();
    _renderScheduler.clear();
    _selectedMask = null;
    _lastVisiblePointCount = null;
    _minDistance = 0;
    _maxDistance = 0;
    _zMin = 0;
    _zMax = 0;
    _pivotCenter = vm.Vector3.zero();
    _sceneBounds = vm.Aabb3.minMax(vm.Vector3(-1, -1, -1), vm.Vector3(1, 1, 1));
    _interactionRestoreTimer?.cancel();
    _interactionRestoreTimer = null;
    _isInteracting = false;
    _stopProgressiveRevealTimer();
    _postRevealDisplayCount = 0;
    _postRevealRamp.reset(displayPoints: 0, showFull: _postRevealFull);
    _selectionModeEnabled = false;
    _isSelectingRegion = false;
    _selectionPathPoints = <Offset>[];
    _clearSelectionState();
    _applyDefaultCamera();
    _safeNotify(scene: true);
  }

  // ---------------------------------------------------------------------------
  // Live preview streaming (incremental, smooth) + trajectory overlay
  // ---------------------------------------------------------------------------

  /// Starts a fresh incremental preview (new task / new native session or
  /// revision). Resets the cloud, camera (3.0× default), pivot and selection;
  /// the trajectory overlay is kept unless [clear] was called.
  void beginLivePreview() {
    if (_disposed) return;
    _pivotPickMode = false;
    _cancelLiveStartupReveal();
    _liveStartupPending = _liveStartupEnabled;
    _loadSeq++;
    _livePreview = true;
    _result = null;
    _lastError = null;
    _isLoading = false;
    _previewSourceCount = 0;
    _sourcePoints = <Point3D>[];
    _liveSourceXyz = Float32List(0);
    _liveSourceCount = 0;
    _activeVoxelKeys.clear();
    _displayPoints = <Point3D>[];
    _clearSurfaceIsolationState();
    _displayRevealMs = Float32List(0);
    _activePoints = <Point3D>[];
    _chunkManager.buildFromDisplayPoints(_displayPoints);
    _renderScheduler.clear();
    _selectedMask = null;
    _lastVisiblePointCount = null;
    _resetDynamicColorState();
    // New native session/revision: the old device pose (world frame may have
    // been replaced) is no longer valid; the next tracked pose re-establishes
    // the pose camera. Focus references/dynamic colours reset too.
    _poseTracker.reset();
    _devicePoseCamera = null;
    _focus.reset();
    _dynamicColorBuffer = null;
    _cameraDistanceColors.reset();
    _minDistance = 0;
    _maxDistance = 0;
    _zMin = 0;
    _zMax = 0;
    // Keep the local follow window centred on the latest pose across a
    // preview session/revision reset; otherwise start from the origin.
    _pivotCenter = _followActive
        ? _toViewerAxes(_followSource!)
        : vm.Vector3.zero();
    _clearSelectionState();
    _selectionModeEnabled = false;
    _isSelectingRegion = false;
    _selectionPathPoints = <Offset>[];
    _applyDefaultCamera();
    _rebuildColorLists();
    _rebuildSceneBounds();
    _refreshActive();
    _safeNotify(scene: true);
  }

  /// Starts the startup ramp as soon as the live display crosses the small
  /// baseline. Before that every point already fits the budget.
  void _maybeStartLiveStartupReveal() {
    if (!_liveStartupEnabled ||
        !_livePreview ||
        _liveStartupPending == false ||
        _liveStartupRamp.started ||
        _displayPoints.length <= _liveStartupRamp.startBudget) {
      return;
    }
    _liveStartupPending = false;
    _liveStartupRamp.begin();
    if (!_liveStartupRamp.active) return;
    _liveStartupTimer?.cancel();
    _liveStartupTimer = Timer.periodic(
      Duration(milliseconds: math.max(1, liveStartupTickMs)),
      (_) => _onLiveStartupRevealTick(),
    );
  }

  void _onLiveStartupRevealTick() {
    if (_disposed || !_livePreview || !_liveStartupRamp.active) {
      _stopLiveStartupTimer();
      return;
    }
    _liveStartupRamp.step(math.max(1, liveStartupTickMs));
    _updateRenderPlan();
    _safeNotify(scene: true);
    if (!_liveStartupRamp.active) _stopLiveStartupTimer();
  }

  void _stopLiveStartupTimer() {
    _liveStartupTimer?.cancel();
    _liveStartupTimer = null;
  }

  void _cancelLiveStartupReveal() {
    _stopLiveStartupTimer();
    _liveStartupRamp.cancel();
    _liveStartupPending = false;
  }

  /// Appends new native preview points (16 bytes each: float32 x,y,z,intensity
  /// in PCD/world axes) to the cumulative live cloud.
  ///
  /// Every received point is retained in [_sourcePoints] (never evicted). The
  /// visible set keeps **one point per occupied voxel** at the selected
  /// [ViewerSettings.density]; a voxel that was already represented by an older
  /// point is left untouched, and new points only add representatives for new
  /// voxels. There is no point-count cap and no halving of previously built
  /// geometry: the cloud grows with the scanned area, so completeness can be
  /// judged from the full shape. Camera, pivot and trajectory are preserved.
  void appendLivePreviewPoints(Uint8List bytes, {required int totalPoints}) {
    if (!ViewerPerfProbe.enabled) {
      appendLivePreviewPointsImpl(bytes, totalPoints: totalPoints);
      return;
    }
    final before = _displayPoints.length;
    final sw = Stopwatch()..start();
    appendLivePreviewPointsImpl(bytes, totalPoints: totalPoints);
    ViewerPerfProbe.event(
      'append_live',
      sw.elapsedMicroseconds,
      fields: <String, Object>{
        'added': _displayPoints.length - before,
        'display': _displayPoints.length,
        'fullWrites': _debugLastFullColorWriteCount,
        'incWrites': _debugLastIncrementalColorWriteCount,
      },
    );
  }

  void appendLivePreviewPointsImpl(
    Uint8List bytes, {
    required int totalPoints,
  }) {
    if (_disposed) return;
    final n = bytes.length ~/ 16;
    if (n <= 0) return;
    if (!_livePreview) {
      if (_sourcePoints.isEmpty) {
        beginLivePreview();
      } else {
        // A fallback PCD snapshot already populated the cloud: keep ALL its
        // source points and switch to incremental appends (no camera reset).
        _livePreview = true;
        _pivotPickMode = false;
        _cancelLiveStartupReveal();
        _loadSeq++;
        _result = null;
        _isLoading = false;
        _previewSourceCount = _sourcePoints.length;
        _liveSourceXyz = Float32List(0);
        _liveSourceCount = 0;
        _rebuildDensityView();
        _chunkManager.buildFromDisplayPoints(_displayPoints);
        _syncSelectedMask();
        _lastVisiblePointCount = null;
        _clearSurfaceIsolationState();
        _resetDynamicColorState();
      }
    }
    final width = _settings.pointWidth;
    final cell = _settings.density.voxelMeters;
    // P2-3 hot-loop: read the little-endian float32 payload straight from a
    // Float32List view when 4-byte aligned (bridge preview chunks / our own
    // buffers are), avoiding 3 ByteData.getFloat32 calls per raw point; build
    // the viewer-space vector inline instead of via _toViewerAxes. Values and
    // output are identical (same raw float32 bits; same voxel key/order).
    final Float32List? floats = (bytes.offsetInBytes & 3) == 0
        ? Float32List.view(bytes.buffer, bytes.offsetInBytes, n * 4)
        : null;
    final data = floats == null ? ByteData.sublistView(bytes) : null;
    final added = <Point3D>[];
    final probe = ViewerPerfProbe.enabled;
    Stopwatch? sw;
    if (probe) sw = Stopwatch()..start();
    // Ensure room for all raw points of this batch in the compact live source
    // (only finite points are written/counted).
    final liveStart = _liveSourceCount;
    final needFloats = (liveStart + n) * 3;
    if (_liveSourceXyz.length < needFloats) {
      final newLen = math.max(
        needFloats,
        math.max(3072, _liveSourceXyz.length * 2),
      );
      final grown = Float32List(newLen);
      if (liveStart > 0) {
        grown.setRange(0, liveStart * 3, _liveSourceXyz);
      }
      _liveSourceXyz = grown;
    }
    var liveWrite = liveStart;
    for (var i = 0; i < n; i++) {
      final double x;
      final double y;
      final double z;
      if (floats != null) {
        final f = i << 2;
        x = floats[f];
        y = floats[f + 1];
        z = floats[f + 2];
      } else {
        final o = i * 16;
        x = data!.getFloat32(o, Endian.little);
        y = data.getFloat32(o + 4, Endian.little);
        z = data.getFloat32(o + 8, Endian.little);
      }
      if (!x.isFinite || !y.isFinite || !z.isFinite) continue;
      // Retain raw source in compact typed storage (never evicted).
      final w = liveWrite * 3;
      _liveSourceXyz[w] = x;
      _liveSourceXyz[w + 1] = y;
      _liveSourceXyz[w + 2] = z;
      liveWrite++;
      if (_activeVoxelKeys.add(_voxelKey(x, y, z, cell))) {
        added.add(Point3D(vm.Vector3(x, z, -y), color: null, width: width));
      }
    }
    _liveSourceCount = liveWrite;
    if (probe) {
      ViewerPerfProbe.event(
        'append_raw_parse',
        sw!.elapsedMicroseconds,
        fields: <String, Object>{
          'raw': n,
          'added': added.length,
          'source': _sourcePoints.length + _liveSourceCount,
        },
      );
      sw.reset();
    }
    _previewSourceCount = math.max(
      totalPoints,
      _sourcePoints.length + _liveSourceCount,
    );
    if (added.isNotEmpty) {
      final start = _displayPoints.length;
      // P1-7: grow the SAME display list in place (no whole-list copy); chunks
      // update locally (untouched chunks keep identity/indices/bounds).
      _displayPoints.addAll(added);
      _ensureRevealAligned(); // new live display indices start unrevealed (0)
      if (start == 0) {
        // First batch of a live session: show the initial cloud immediately;
        // only points arriving AFTER the first batch fade in on first reveal.
        // v0.54: when the slow-start ramp is enabled the first submitted batch
        // also fades, so the session never starts with a hard opaque pop.
        if (!_liveStartupEnabled) {
          _displayRevealMs.fillRange(0, _displayPoints.length, 1.0);
        }
      }
      _chunkManager.appendDisplayRange(
        _displayPoints,
        startIndex: start,
        count: added.length,
      );
      _maybeStartLiveStartupReveal();
      if (probe) {
        ViewerPerfProbe.event(
          'append_chunks',
          sw!.elapsedMicroseconds,
          fields: <String, Object>{
            'added': added.length,
            'chunks': _chunkManager.chunks.length,
          },
        );
        sw.reset();
      }
      _lastVisiblePointCount = null;

      // Selection mask (if any) is aligned to display indices; new points are
      // not selected. Existing selection indices stay valid (append-only).
      final oldMask = _selectedMask;
      if (oldMask != null) {
        final nextMask = Uint8List(_displayPoints.length);
        nextMask.setRange(0, oldMask.length, oldMask);
        _selectedMask = nextMask;
      }

      // Focus count is maintained incrementally over the full display set.
      final focusActive = _focus.enabled && _focus.hasSelection;
      if (focusActive) {
        var inside = 0;
        for (final p in added) {
          if (_focus.state.contains(p.position)) inside++;
        }
        _focus.addSelectedCount(inside);
      }

      if (_settings.colorMode == ViewerColorMode.distance) {
        // DEFAULT 10 Hz PATH: no full colour-list rebuild, no full bounds scan,
        // no full active-list copy, no anchor update. Old colour entries are
        // left untouched; only the new display indices are coloured with the
        // current valid (frozen) anchors. If colours are not currently valid
        // (e.g. anchors not initialised yet) this performs ONE controlled full
        // refresh instead — never a partial refresh of only the new points.
        _accumulateDisplayStatsWithAdded(start);
        _extendSceneBoundsWithAdded(added);
        _appendDistanceColors(start);
        if (probe) {
          ViewerPerfProbe.event(
            'append_colors',
            sw!.elapsedMicroseconds,
            fields: <String, Object>{
              'added': added.length,
              'fullWrites': _debugLastFullColorWriteCount,
              'incWrites': _debugLastIncrementalColorWriteCount,
            },
          );
          sw.reset();
        }
        _updateRenderPlan();
        if (probe) {
          ViewerPerfProbe.event(
            'append_plan_notify',
            sw!.elapsedMicroseconds,
            fields: <String, Object>{
              'submitted': _renderScheduler.plan.submittedPointCount,
              'chunks': _renderScheduler.plan.visibleChunkCount,
            },
          );
        }
      } else {
        // Static height/flat lists depend on the whole-cloud ranges, so they
        // are rebuilt; the chunk/plan path still only culls/submits chunks.
        _rebuildColorLists();
        _rebuildSceneBounds();
        if (_usesDynamicColors) {
          // Focus modulation over a static colour mode: one full pass.
          _forceFullColorRefresh = true;
          _dynamicColorsGloballyInvalid = true;
          _refreshDynamicColors();
        } else {
          _dynamicColorBuffer = null;
          _cameraDistanceColors.reset();
          _anchorCameraViewer = null;
          _anchorForwardViewer = null;
          _anchorResetPending = true;
          _forceFullColorRefresh = true;
          _dynamicColorsGloballyInvalid = true;
        }
        _updateRenderPlan();
      }
      _safeNotify(scene: true);
    }
  }

  /// Replaces the displayed trajectory from native/SLAM world coordinates
  /// (x, y, z in metres); converted to viewer axes (x, z, -y) internally.
  /// Independent of the point cloud: survives [loadSnapshot] and [resetView];
  /// cleared by [clear] / [beginLivePreview].
  void setTrajectory(List<vm.Vector3> worldPoints) {
    if (_disposed) return;
    _trajectory
      ..clear()
      ..addAll(worldPoints.map(_toViewerAxes));
    _safeNotify(scene: true);
  }

  void clearTrajectory() {
    if (_trajectory.isEmpty) return;
    _trajectory.clear();
    _safeNotify(scene: true);
  }

  // ---------------------------------------------------------------------------
  // Live pose-follow view (0.23) — real-time modelling only
  // ---------------------------------------------------------------------------

  /// Turns the live **pose-follow view** on/off.
  ///
  /// * ON (with a known pose): Capture's default camera + pivot = latest pose
  ///   + a fixed local scene half-extent ([kViewerFollowSceneHalfExtent]) so
  ///   the visible short-side radius is ≈[kViewerFollowRangeMeters] (5 m) at
  ///   the default 3.0× zoom. The view then pans with each new pose.
  /// * ON (no pose yet): nothing to follow — stays on the normal global view
  ///   until [updateLivePose] supplies the first tracked pose.
  /// * OFF: default camera + pivot origin + the normal whole-map bounds (the
  ///   previous 3× global overview).
  ///
  /// Either way the default camera is re-applied so the 5 m / global scale is
  /// predictable; pinch-zoom and rotate remain free afterwards.
  void setFollowEnabled(bool enabled) {
    if (_disposed || enabled == _followEnabled) return;
    _followEnabled = enabled;
    _interactionRestoreTimer?.cancel();
    _interactionRestoreTimer = null;
    _isInteracting = false;
    _applyDefaultCamera();
    _ensureDynamicColorsFullRefresh();
    if (enabled) {
      if (_devicePoseCamera != null) {
        // First-person mode re-entered:
        // * live follow (a device position source exists) → camera at the
        //   current actual device position;
        // * post/origin → camera back at the world origin `(0,0,0)` with the
        //   latest device attitude+gravity orientation.
        final followDevice = _followSource != null;
        _pivotCenter = followDevice
            ? _devicePoseCamera!.position
            : vm.Vector3.zero();
        if (followDevice) _followSource = viewerToSource(_pivotCenter);
        _rebuildSceneBounds();
        _refreshActive();
      } else {
        // Legacy position-only fallback (old data / no attitude+gravity yet).
        _pivotCenter = _followSource != null
            ? _toViewerAxes(_followSource!)
            : vm.Vector3.zero();
        _rebuildSceneBounds();
        _refreshActive();
      }
    } else {
      // Explicit OFF / manual free observation: original global orbit view
      // (pivot origin, default orbit camera, whole-map bounds). The latest
      // device pose is kept so `回到第一人称` can restore it.
      _pivotCenter = vm.Vector3.zero();
      _rebuildSceneBounds();
      _refreshActive();
    }
    _safeNotify(scene: true);
  }

  /// Drops the current device pose / first-person state and returns to the
  /// original free global orbit view (pivot origin, default camera, global
  /// bounds). Used by the post viewer when a reloaded map has no valid
  /// attitude+gravity sidecar so a previous first-person camera cannot leak
  /// into the new map.
  void resetDevicePose() {
    if (_disposed) return;
    _poseTracker.reset();
    _devicePoseCamera = null;
    _followSource = null;
    _followEnabled = false;
    _applyDefaultCamera();
    _pivotCenter = vm.Vector3.zero();
    _rebuildSceneBounds();
    _ensureDynamicColorsFullRefresh();
    _refreshActive();
    _safeNotify(scene: true);
  }

  /// Feeds the latest **full device pose** (position + attitude + world
  /// gravity + scan time, source/PCD world coords) from the host.
  ///
  /// * Live: camera position follows the actual device position (real-time
  ///   device-follow first-person); `_followSource` marks that state.
  /// * Post origin-first-person: no device-position source is set, so updates
  ///   only refresh orientation and the camera stays at `(0,0,0)`.
  /// * While following is OFF the pose is kept for `回到第一人称`.
  void updateDevicePose(ViewerDevicePose sample) {
    if (_disposed) return;
    final wasPose = poseCameraActive;
    final hadDevicePose = _devicePoseCamera != null;
    final hadFollowSource = _followSource != null;
    final cam = _poseTracker.update(sample);
    if (cam == null) return;
    // Origin-first-person (post) must stay pinned at the world origin; only a
    // live position source (`_followSource` set by live updates) follows the
    // device position. An already-known pose without a position source is a
    // post/origin pose even while follow is temporarily OFF (e.g. a host
    // streaming poses to a post viewer in manual mode): do NOT turn it into a
    // device-follow anchor just because follow was off for this sample.
    final keepOriginAnchor = hadDevicePose && !hadFollowSource;
    _devicePoseCamera = cam;
    if (!keepOriginAnchor) {
      _followSource = viewerToSource(cam.position);
    }
    if (!_followEnabled) {
      // Keep the pose/orientation for `回到第一人称`; free view unchanged.
      if (!wasPose && (!hadDevicePose || !hadFollowSource)) _safeNotify();
      return;
    }
    if (!wasPose) {
      _applyDefaultCamera();
      _pivotCenter = keepOriginAnchor ? vm.Vector3.zero() : cam.position;
      _rebuildSceneBounds();
    } else if (!keepOriginAnchor) {
      _pivotCenter = cam.position;
      _rebuildSceneBounds();
    }
    _poseSettleCandidate = true;
    try {
      // P2-3: a pose sample changes only camera/pivot/bounds — data, selection
      // and Focus membership are unchanged. On the chunk path skip the O(N)
      // `_activePoints` full copy and the full-display Focus recount; plan +
      // colour cadence are the only work. Fallback (no chunks) keeps the old
      // full `_refreshActive` path because its DynamicPointCloud3D uses the
      // cached active list.
      if (_chunkedPlanActive) {
        _updateRenderPlan();
        _refreshDynamicColors();
      } else {
        _refreshActive();
      }
    } finally {
      _poseSettleCandidate = false;
    }
    _safeNotify(scene: true);
  }

  /// Post-viewer **initial origin first-person** camera: snap to the last
  /// valid attitude+gravity pose for the view direction, place the camera at
  /// the **world origin** `(0,0,0)` (not at the last device position), and use
  /// the whole map around the origin. Returns false for old recordings without
  /// attitude+gravity (caller keeps the original free orbit view).
  bool activatePostDevicePose(ViewerDevicePose sample) {
    if (_disposed) return false;
    final cam = _poseTracker.snap(sample);
    if (cam == null) return false;
    _devicePoseCamera = cam;
    // No live position source: origin-first-person, not device-follow.
    _followSource = null;
    _followEnabled = true;
    _applyDefaultCamera();
    _pivotCenter = vm.Vector3.zero();
    _rebuildSceneBounds();
    _ensureDynamicColorsFullRefresh();
    _refreshActive();
    _safeNotify(scene: true);
    return true;
  }

  /// Legacy position-only follow (old data without attitude+gravity). Kept for
  /// backward compatibility. When the first-person camera is active this must
  /// not override its pose-driven anchor/heading.
  void updateLivePose(vm.Vector3 sourcePose) {
    if (_disposed) return;
    if (!sourcePose.x.isFinite ||
        !sourcePose.y.isFinite ||
        !sourcePose.z.isFinite) {
      return;
    }
    if (poseCameraActive) {
      // First-person camera drives the anchor/heading; a legacy position-only
      // update must not override it.
      return;
    }
    final previous = _followSource;
    if (previous != null && (previous - sourcePose).length < 1e-6) return;
    final firstPose = previous == null;
    _followSource = vm.Vector3.copy(sourcePose);
    if (!_followEnabled) return;
    if (firstPose) _applyDefaultCamera();
    _pivotCenter = _toViewerAxes(_followSource!);
    _rebuildSceneBounds();
    _refreshActive();
    _safeNotify(scene: true);
  }

  /// Switches the follow range mode (室内 1m / 标准 5m / 室外 10m). Range is
  /// only a **reference ring / local orbit-handoff bounds**; it never culls
  /// points. In live follow the camera returns to its default framing around
  /// the current device position; in free/post-origin mode the choice is
  /// stored for the next follow. The first-person FOV itself is unchanged.
  void setFollowRange(ViewerFollowRange range) {
    if (_disposed || range == _followRange) return;
    _followRange = range;
    if (_followActive) {
      _applyDefaultCamera();
      _pivotCenter = poseCameraActive
          ? _devicePoseCamera!.position
          : _toViewerAxes(_followSource!);
      _rebuildSceneBounds();
      _refreshActive();
      _safeNotify(scene: true);
    }
  }

  // ---------------------------------------------------------------------------
  // 0.25 Focus Mode (independent from polygon selection/filtering)
  // ---------------------------------------------------------------------------

  /// Enables/disables Focus Mode. Turning OFF clears the highlight and restores
  /// the normal colours; no points are ever removed.
  void setFocusMode(bool enabled) {
    if (_disposed) return;
    if (_focus.enabled == enabled) return;
    _focus.setEnabled(enabled);
    _ensureDynamicColorsFullRefresh();
    _refreshDynamicColors();
    _safeNotify(scene: true);
  }

  /// Picks the nearest point at [localPosition] using the existing CPU point
  /// picking (`_findNearestPoint`) and centres a world-space Focus sphere on
  /// it. Returns true when a point was hit; re-selecting is just another tap.
  bool focusAt(Offset localPosition) {
    if (!ViewerPerfProbe.enabled) return focusAtImpl(localPosition);
    final sw = Stopwatch()..start();
    final hit = focusAtImpl(localPosition);
    ViewerPerfProbe.event(
      'focusAt',
      sw.elapsedMicroseconds,
      fields: <String, Object>{
        'hit': hit ? 1 : 0,
        'focusCount': _focus.state.selectedCount,
        'display': _displayPoints.length,
      },
    );
    return hit;
  }

  bool focusAtImpl(Offset localPosition) {
    if (_disposed) return false;
    final picked = _findNearestPoint(localPosition);
    if (picked == null) {
      _emit('未命中点云，请点击更靠近点云的位置');
      return false;
    }
    _focus.setEnabled(true);
    _focus.select(picked, _displayPositions());
    _ensureDynamicColorsFullRefresh();
    _refreshDynamicColors();
    _safeNotify(scene: true);
    return true;
  }

  /// Clears the focus neighbourhood but keeps Focus Mode enabled for re-pick.
  void clearFocus() {
    if (_disposed || !_focus.hasSelection) return;
    _focus.clear();
    _ensureDynamicColorsFullRefresh();
    _refreshDynamicColors();
    _safeNotify(scene: true);
  }

  /// Adjusts the world-space Focus neighbourhood radius (default 1.2 m).
  void setFocusRadius(double radiusMeters) {
    if (_disposed || !radiusMeters.isFinite || radiusMeters <= 0) return;
    _focus.setRadius(radiusMeters);
    _focus.recount(_displayPositions());
    _ensureDynamicColorsFullRefresh();
    _refreshDynamicColors();
    _safeNotify(scene: true);
  }

  /// Highlights every display point within [halfBandMeters] of the given
  /// source-space plane and dims all other points. The plane is intended to be
  /// the measurement lock's fitted plane; repeated calls with the same plane
  /// are cheap (no rescan/recolour). The mask is cleared on data reload,
  /// density change and [clearSurfaceIsolation].
  void setSurfacePlaneIsolation({
    required vm.Vector3 planePointSource,
    required vm.Vector3 planeNormalSource,
    required double halfBandMeters,
  }) {
    if (_disposed ||
        !halfBandMeters.isFinite ||
        halfBandMeters <= 0 ||
        !planePointSource.x.isFinite ||
        !planePointSource.y.isFinite ||
        !planePointSource.z.isFinite) {
      return;
    }
    final p = sourceToViewer(planePointSource);
    final n = sourceToViewer(planeNormalSource);
    if (!n.x.isFinite || !n.y.isFinite || !n.z.isFinite || n.length2 < 1e-18) {
      return;
    }
    n.normalize();
    final cachedP = _surfaceIsolationPlanePointViewer;
    final cachedN = _surfaceIsolationPlaneNormalViewer;
    if (cachedP != null &&
        cachedN != null &&
        _surfacePlanarRegion == null &&
        _surfaceMesh == null &&
        (cachedP - p).length <= 1e-9 &&
        cachedN.dot(n).abs() >= 1 - 1e-12 &&
        (_surfaceIsolationHalfBandMeters - halfBandMeters).abs() <= 1e-9) {
      return;
    }

    final count = _displayPoints.length;
    Uint8List? mask;
    var included = 0;
    if (count > 0) {
      final candidate = Uint8List(count);
      final px = p.x, py = p.y, pz = p.z;
      final nx = n.x, ny = n.y, nz = n.z;
      for (var i = 0; i < count; i++) {
        final pos = _displayPoints[i].position;
        final d = (pos.x - px) * nx + (pos.y - py) * ny + (pos.z - pz) * nz;
        if (d.isFinite && d.abs() <= halfBandMeters + 1e-12) {
          candidate[i] = 1;
          included++;
        }
      }
      if (included > 0) mask = candidate;
    }
    _surfaceIsolationMask = mask;
    _surfaceIsolationCount = included;
    _surfaceIsolationPlanePointViewer = p;
    _surfaceIsolationPlaneNormalViewer = n;
    _surfaceIsolationHalfBandMeters = halfBandMeters;
    _surfacePlanarRegion = null;
    _surfaceMesh = null;
    _surfaceMeshTriangleCount = 0;
    _surfaceMeshCellSizeMeters = 0;
    _ensureDynamicColorsFullRefresh();
    _refreshDynamicColors();
    _safeNotify(scene: true);
  }

  /// v0.53: fits the seed-connected planar region across the current display
  /// cloud. The plane is specified in source coordinates; connectivity uses
  /// the current display density voxel spacing. Returns null when no occupied
  /// cell near the seed / the region is too small.
  SurfacePlanarRegion? fitConnectedPlanarRegion({
    required vm.Vector3 planePointSource,
    required vm.Vector3 planeNormalSource,
    required vm.Vector3 seedSource,
    required double halfBandMeters,
    double spacingMeters = 0,
    int maxIterations = 2,
    int minMemberCount = 4,
    int minCellCount = 1,
  }) {
    if (_displayPoints.isEmpty) return null;
    final planePoint = sourceToViewer(planePointSource);
    final planeNormal = sourceToViewer(planeNormalSource);
    final seed = sourceToViewer(seedSource);
    if (!_finiteVec(planePoint) ||
        !_finiteVec(planeNormal) ||
        !_finiteVec(seed) ||
        planeNormal.length2 < 1e-18 ||
        !halfBandMeters.isFinite ||
        halfBandMeters <= 0) {
      return null;
    }
    // Connectivity cells must be at least the working point spacing. A cell
    // exactly equal to that spacing is fragile: floating-point projection can
    // put two adjacent samples two cell indices apart and fragment the region.
    // A 1.25x margin keeps adjacent samples in same/neighbouring cells while
    // still refusing visibly separated coplanar patches. The voxel size is a
    // lower bound because one display point is kept per occupied voxel.
    final voxel = math.max(_settings.density.voxelMeters, 0.02);
    final spacing = spacingMeters.isFinite && spacingMeters > 0
        ? spacingMeters
        : voxel;
    final connectivityCell = math.max(voxel, spacing) * 1.25;
    final result = ConnectedPlaneRegionFitter.fit(
      pointCount: _displayPoints.length,
      positionAt: (i) => _displayPoints[i].position,
      planePoint: planePoint,
      planeNormal: planeNormal,
      seedPoint: seed,
      halfBandMeters: halfBandMeters,
      cellSizeMeters: connectivityCell,
      eligibilityMask: _selectedMask,
      maxIterations: maxIterations,
      minMemberCount: minMemberCount,
      minCellCount: minCellCount,
    );
    if (result == null) return null;
    final indices = <int>[];
    for (var i = 0; i < result.memberMask.length; i++) {
      if (result.memberMask[i] != 0) indices.add(i);
    }
    if (indices.isEmpty) return null;
    final centroidSource = viewerToSource(result.centroid);
    final normalSource = viewerToSource(result.normal)..normalize();
    return SurfacePlanarRegion(
      memberDisplayIndices: Uint32List.fromList(indices),
      memberCount: result.memberCount,
      cellCount: result.cellCount,
      cellSizeMeters: result.cellSizeMeters,
      areaMeters2: result.areaMeters2,
      centroidSource: centroidSource,
      normalSource: normalSource,
      rmsMeters: result.rmsMeters,
      iterations: result.iterations,
      inputPointCount: _displayPoints.length,
    );
  }

  /// v0.53: show a locked connected planar region as an isolation mask plus a
  /// continuous triangulated surface overlay. Other points are dimmed. The
  /// mesh is generated from occupied plane cells, capped by adaptive cell size
  /// (default ≤ 6k cells, emitted as double-sided quads ≤ 24k triangles), so
  /// the whole region remains covered at coarser LOD when it is large. See
  /// `PointCloudScenePainter` for the flat-draw caveat.
  void setSurfacePlanarRegion(SurfacePlanarRegion? region) {
    if (_disposed) return;
    if (region == null) {
      clearSurfaceIsolation();
      return;
    }
    final n = _displayPoints.length;
    if (region.inputPointCount > 0 && region.inputPointCount != n) {
      clearSurfaceIsolation();
      return;
    }
    if (identical(_surfacePlanarRegion, region) &&
        _surfaceIsolationMask != null) {
      return;
    }
    final mask = Uint8List(n);
    var included = 0;
    for (final idx in region.memberDisplayIndices) {
      if (idx < 0 || idx >= n || mask[idx] != 0) continue;
      mask[idx] = 1;
      included++;
    }
    if (included == 0) {
      clearSurfaceIsolation();
      return;
    }
    final mesh = _buildSurfaceMesh(region);
    _surfacePlanarRegion = region;
    _surfaceMesh = mesh.mesh;
    _surfaceMeshTriangleCount = mesh.triangles;
    _surfaceMeshCellSizeMeters = mesh.cellSizeMeters;
    _surfaceIsolationMask = mask;
    _surfaceIsolationCount = included;
    _surfaceIsolationPlanePointViewer = null;
    _surfaceIsolationPlaneNormalViewer = null;
    _surfaceIsolationHalfBandMeters = 0;
    _ensureDynamicColorsFullRefresh();
    _refreshDynamicColors();
    _safeNotify(scene: true);
  }

  /// Builds a triangulated sheet over the connected region in plane
  /// coordinates. Only occupied cells produce geometry, so holes stay open.
  ({Mesh3D? mesh, int triangles, double cellSizeMeters}) _buildSurfaceMesh(
    SurfacePlanarRegion region,
  ) {
    final n = _displayPoints.length;
    if (n == 0 || region.memberDisplayIndices.isEmpty) {
      return (mesh: null, triangles: 0, cellSizeMeters: 0);
    }
    final p = sourceToViewer(region.centroidSource);
    final normal = sourceToViewer(region.normalSource);
    if (!_finiteVec(p) || !_finiteVec(normal) || normal.length2 < 1e-18) {
      return (mesh: null, triangles: 0, cellSizeMeters: 0);
    }
    normal.normalize();
    final ref = normal.x.abs() < 0.8
        ? vm.Vector3(1, 0, 0)
        : vm.Vector3(0, 1, 0);
    final u = ref.cross(normal)..normalize();
    final v = normal.cross(u)..normalize();
    final connCell = region.cellSizeMeters > 0
        ? region.cellSizeMeters
        : _settings.density.voxelMeters;
    var cell = math.max(connCell, 0.04);
    // One occupied cell emits a quad for each side. ditredi culls back faces
    // from screen winding, so both windings are required for the sheet to stay
    // visible when the user orbits to the other side of the plane.
    const maxCells = 6000;
    if (region.areaMeters2 > 0) {
      final target = math.sqrt(region.areaMeters2 / maxCells);
      if (target.isFinite && target > cell) cell = target;
    }
    const bias = 1000000;
    List<Face3D>? faces;
    var usedCell = cell;
    for (var pass = 0; pass < 20; pass++) {
      final cells = <int>{};
      for (final idx in region.memberDisplayIndices) {
        if (idx < 0 || idx >= n) continue;
        final pos = _displayPoints[idx].position;
        final dx = pos.x - p.x, dy = pos.y - p.y, dz = pos.z - p.z;
        final x = dx * u.x + dy * u.y + dz * u.z;
        final y = dx * v.x + dy * v.y + dz * v.z;
        final cx = (x / cell).floor().clamp(-bias + 1, bias - 1).toInt();
        final cy = (y / cell).floor().clamp(-bias + 1, bias - 1).toInt();
        cells.add(((cx + bias) << 32) | (cy + bias));
      }
      if (cells.length > maxCells && pass < 19) {
        cell *= 2;
        continue;
      }
      if (cells.isEmpty) {
        return (mesh: null, triangles: 0, cellSizeMeters: cell);
      }
      faces = <Face3D>[];
      const meshColor = Color(0xB045F2FF);
      vm.Vector3 corner(double x, double y) => vm.Vector3(
        p.x + u.x * x + v.x * y,
        p.y + u.y * x + v.y * y,
        p.z + u.z * x + v.z * y,
      );
      for (final key in cells) {
        final cx = (key >> 32) - bias;
        final cy = (key & 0xFFFFFFFF) - bias;
        final x0 = cx * cell, y0 = cy * cell;
        final x1 = x0 + cell, y1 = y0 + cell;
        final a = corner(x0, y0);
        final b = corner(x1, y0);
        final c = corner(x1, y1);
        final d = corner(x0, y1);
        faces.add(Face3D.fromVertices(a, b, c, color: meshColor));
        faces.add(Face3D.fromVertices(a, c, d, color: meshColor));
        faces.add(Face3D.fromVertices(a, c, b, color: meshColor));
        faces.add(Face3D.fromVertices(a, d, c, color: meshColor));
      }
      usedCell = cell;
      break;
    }
    final built = faces;
    if (built == null) return (mesh: null, triangles: 0, cellSizeMeters: cell);
    return (
      mesh: Mesh3D(built),
      triangles: built.length,
      cellSizeMeters: usedCell,
    );
  }

  /// Removes the measurement plane isolation highlight (restores normal
  /// colours). No-op when no isolation is active/requested.
  void clearSurfaceIsolation() {
    if (_disposed) return;
    final active =
        _surfaceIsolationMask != null ||
        _surfaceMesh != null ||
        _surfacePlanarRegion != null;
    final hadRequest = _surfaceIsolationPlanePointViewer != null;
    _clearSurfaceIsolationState();
    if (!active) {
      if (hadRequest) _safeNotify(scene: true);
      return;
    }
    _ensureDynamicColorsFullRefresh();
    _refreshDynamicColors();
    _safeNotify(scene: true);
  }

  void _clearSurfaceIsolationState() {
    _surfaceIsolationMask = null;
    _surfaceIsolationCount = 0;
    _surfaceIsolationPlanePointViewer = null;
    _surfaceIsolationPlaneNormalViewer = null;
    _surfaceIsolationHalfBandMeters = 0;
    _surfacePlanarRegion = null;
    _surfaceMesh = null;
    _surfaceMeshTriangleCount = 0;
    _surfaceMeshCellSizeMeters = 0;
  }

  /// Configurable device-centre offset (source/world metres; default zero =
  /// IMU origin approximation). Resets smoothing so the new offset applies
  /// cleanly to the next valid pose.
  void setDevicePositionOffsetSource(vm.Vector3 offsetSource) {
    if (_disposed) return;
    _poseTracker.updateConfig(
      _poseTracker.config.copyWith(devicePositionOffsetSource: offsetSource),
    );
  }

  // ---------------------------------------------------------------------------
  // Settings
  // ---------------------------------------------------------------------------

  /// Toggles **[透视投影]** for the *currently active* camera:
  /// * first-person → perspective (FOV 65° + near/far, default) ↔ orthographic
  ///   first-person with the same focal framing;
  /// * free orbit → original orthographic default ↔ the legacy perspective
  ///   orbit projection.
  /// In both cases picking / selection / distance colouring use the same
  /// projection/camera position as the painter. The two modes remember their
  /// own preference when switching between first-person and manual free view.
  void setPerspective(bool enabled) {
    if (_disposed) return;
    if (poseCameraActive) {
      if (_firstPersonPerspective == enabled) return;
      _firstPersonPerspective = enabled;
    } else {
      if (_perspective == enabled) return;
      _perspective = enabled;
    }
    _updateRenderPlan();
    _safeNotify(scene: true);
  }

  /// Adjusts the first-person vertical FOV (clamped to 35°–85°). The default is
  /// 65° (≈109° horizontal on the 20:9 device, ≈96° on 16:9). The free orbit
  /// camera is unaffected; pinch zoom still scales the first-person focal.
  void setFirstPersonFov(double fovDegrees) {
    if (_disposed || !fovDegrees.isFinite) return;
    final next = fovDegrees.clamp(
      kViewerFirstPersonMinFovDegrees,
      kViewerFirstPersonMaxFovDegrees,
    );
    if ((next - _firstPersonConfig.fovDegrees).abs() < 1e-6) return;
    _firstPersonConfig = _firstPersonConfig.copyWith(fovDegrees: next);
    _updateRenderPlan();
    _safeNotify(scene: true);
  }

  /// Replaces the first-person camera config (FOV / near / far / zoom limits).
  void setFirstPersonConfig(ViewerFirstPersonConfig config) {
    if (_disposed) return;
    _firstPersonConfig = config;
    _updateRenderPlan();
    _safeNotify(scene: true);
  }

  /// Point size 1.0–5.0 (snapped to 0.1). Rebuilds the point widths in place so
  /// camera, pivot and selection are preserved.
  void setPointWidth(double width) {
    final next = snapViewerPointWidth(width);
    if (next == _settings.pointWidth) return;
    _settings = _settings.copyWith(pointWidth: next);
    if (_displayPoints.isNotEmpty) {
      _displayPoints = List<Point3D>.generate(_displayPoints.length, (i) {
        final p = _displayPoints[i];
        return Point3D(p.position, color: p.color, width: next);
      }, growable: false);
      _rebuildColorLists();
    }
    _refreshActive();
    _safeNotify(scene: true);
  }

  void setColorMode(ViewerColorMode mode) {
    if (mode == _settings.colorMode) return;
    _colorModeChosenByUser = true;
    _settings = _settings.copyWith(colorMode: mode);
    _resetDynamicColorState();
    // Only the active static colour list is kept built. `distance` is the 0.26
    // dynamic camera-distance ramp (render-layer buffer, no Point3D churn);
    // height/flat remain static lists (Focus adds the modulation buffer).
    _rebuildColorLists();
    _refreshActive();
    unawaited(_colorPreference.save(mode));
    _safeNotify(scene: true);
  }

  void setBackground(ViewerBackground background) {
    if (background == _settings.background) return;
    _settings = _settings.copyWith(background: background);
    _safeNotify();
  }

  void setShowAxes(bool show) {
    if (show == _settings.showAxes) return;
    _settings = _settings.copyWith(showAxes: show);
    _safeNotify(scene: true);
  }

  /// Changes the point-cloud **density** (voxel spacing). The display set is
  /// re-sampled from the complete retained source cloud — no PCD re-read, no
  /// loss of scanned area (coarser density intentionally merges voxels; finer
  /// density restores detail because all source points are kept). Camera,
  /// pivot, active polygon selection and the trajectory are preserved.
  void setDisplayDensity(ViewerDensity density) {
    if (!ViewerPerfProbe.enabled) {
      setDisplayDensityImpl(density);
      return;
    }
    final sw = Stopwatch()..start();
    setDisplayDensityImpl(density);
    ViewerPerfProbe.event(
      'density_switch',
      sw.elapsedMicroseconds,
      fields: <String, Object>{
        'display': _displayPoints.length,
        'chunks': _chunkManager.chunks.length,
      },
    );
  }

  void setDisplayDensityImpl(ViewerDensity density) {
    if (density == _settings.density) return;
    _settings = _settings.copyWith(density: density);
    _rebuildDensityView();
    _chunkManager.buildFromDisplayPoints(_displayPoints);
    _lastVisiblePointCount = null;
    _clearSurfaceIsolationState();
    _resetDynamicColorState();
    _rebuildSceneBounds();
    if (_selectionPolygons.isNotEmpty) {
      if (!_reapplySelectionWithPredictedScale(_selectionPolygons)) {
        _selectedIndices = null;
        _selectionNeedsReapply = true;
      }
    }
    _syncSelectedMask();
    _refreshActive();
    _safeNotify(scene: true);
  }

  /// Shows / hides the trajectory overlay. The trajectory data is retained, so
  /// toggling it back on restores the same path immediately.
  void setShowTrajectory(bool show) {
    if (show == _settings.showTrajectory) return;
    _settings = _settings.copyWith(showTrajectory: show);
    _safeNotify(scene: true);
  }

  /// Viewer defaults: point width 1.2, **distance colouring** (0.26 dynamic
  /// camera-distance ramp), pure black background, axes on, trajectory visible,
  /// highest (超密 0.08 m) voxel density, selection off. Projection defaults:
  /// first-person → perspective (FOV), free orbit → orthographic (matching each
  /// mode's default). Rebuilds the display from the retained source cloud;
  /// camera/pivot/follow range stay as they are.
  Future<void> restoreDefaults() async {
    // v0.33: post-result viewer defaults without the trajectory overlay; live
    // mapping keeps the original default. Users can still enable 轨迹 in 显示.
    _settings = _postViewMode
        ? ViewerSettings.defaults.copyWith(showTrajectory: false)
        : ViewerSettings.defaults;
    _perspective = false;
    _firstPersonPerspective = true;
    _colorModeChosenByUser = true;
    _clearSelectionState();
    _selectionModeEnabled = false;
    _isSelectingRegion = false;
    _selectionPathPoints = <Offset>[];
    _postRevealFull = false;
    _stopProgressiveRevealTimer();
    _rebuildDensityView();
    _chunkManager.buildFromDisplayPoints(_displayPoints);
    _lastVisiblePointCount = null;
    _clearSurfaceIsolationState();
    _resetDynamicColorState();
    _rebuildSceneBounds();
    _postRevealDisplayCount = _displayPoints.length;
    _postRevealRamp.reset(
      displayPoints: _displayPoints.length,
      showFull: false,
    );
    _refreshActive();
    unawaited(_colorPreference.save(ViewerColorMode.distance));
    _safeNotify(scene: true);
    _emit('已恢复默认显示设置');
  }

  // ---------------------------------------------------------------------------
  // Viewer commands (wired to the right rail / settings overlay)
  // ---------------------------------------------------------------------------

  /// 适配: reset the current camera to its default framing.
  /// * first-person → default zoom (userScale 3.0) at the current anchor:
  ///   world origin for post/origin-first-person, latest device position for
  ///   live device-follow; orientation stays with the latest attitude/gravity;
  /// * free orbit → original default orbit around the current pivot.
  /// Cancels an in-progress polygon drawing; silent.
  void resetView() {
    _interactionRestoreTimer?.cancel();
    _interactionRestoreTimer = null;
    _isInteracting = false;
    _isSelectingRegion = false;
    _selectionPathPoints = <Offset>[];
    _applyDefaultCamera();
    _ensureDynamicColorsFullRefresh();
    if (poseCameraActive) {
      _pivotCenter = firstPersonCameraPose!.position;
      _rebuildSceneBounds();
      _refreshActive();
      _safeNotify(scene: true);
      return;
    }
    // Free orbit / legacy position-follow: existing behaviour.
    _pivotCenter = _followActive
        ? _toViewerAxes(_followSource!)
        : vm.Vector3.zero();
    _rebuildSceneBounds();
    _refreshActive();
    _safeNotify(scene: true);
  }

  /// Move the rotation pivot back to the origin and announce it.
  void resetPivot() {
    _pivotPickMode = false;
    _pivotCenter = vm.Vector3.zero();
    _rebuildSceneBounds();
    _refreshActive();
    _safeNotify(scene: true);
    _emit('旋转中心已重置到 (0, 0, 0)');
  }

  /// Toggle the polygon selection drawing mode (Capture: 开始选区 / 退出选区).
  void toggleSelectionMode() {
    if (!hasData) {
      _emit('暂无点云，无法启用选区');
      return;
    }
    _pivotPickMode = false;
    _selectionModeEnabled = !_selectionModeEnabled;
    _isSelectingRegion = false;
    _selectionRefine = false;
    _selectionPathPoints = <Offset>[];
    _safeNotify();
    _emit(_selectionModeEnabled ? '自由选区已开启：单指绘制闭环后自动筛选' : '已退出选区模式');
  }

  /// v0.35 measurement selection: starts drawing a new closed region.
  /// [refine] = true (when a selection already exists) keeps showing the
  /// current selection and **narrows it**: after the loop completes the new
  /// selection = previous selected ∩ hits(new loop). Cancelling keeps the
  /// previous selection untouched. First selection (refine=false) replaces any
  /// old selection with the loop's hits.
  void startSelectionMode({bool refine = false}) {
    if (!hasData) {
      _emit('暂无点云，无法启用选区');
      return;
    }
    _pivotPickMode = false;
    final hasExisting =
        _selectedIndices != null && _selectedIndices!.isNotEmpty;
    _selectionModeEnabled = true;
    _isSelectingRegion = false;
    _selectionPathPoints = <Offset>[];
    _selectionRefine = refine && hasExisting;
    _safeNotify(scene: true);
    _emit(_selectionRefine ? '继续选区：在已有选区内绘制闭环进一步筛选' : '自由选区已开启：单指绘制闭环后自动筛选');
  }

  /// Leaves selection-drawing mode. Keeps any previously completed selection
  /// (refine drawing cancelled → previous filter restored unchanged).
  void cancelSelectionMode() {
    _selectionModeEnabled = false;
    _isSelectingRegion = false;
    _selectionPathPoints = <Offset>[];
    _selectionRefine = false;
    _refreshActive();
    _safeNotify(scene: true);
    _emit('已退出选区模式');
  }

  /// Clear an active selection filter and leave selection mode (Capture's
  /// 取消选中: restores the full display set).
  void clearSelection() {
    _selectionModeEnabled = false;
    _isSelectingRegion = false;
    _selectionPathPoints = <Offset>[];
    _clearSelectionState();
    _refreshActive();
    _safeNotify(scene: true);
    _emit('已取消选中，恢复全量显示');
  }

  // ---------------------------------------------------------------------------
  // Gesture handling (called by [PointCloudViewer])
  // ---------------------------------------------------------------------------

  /// Called from the viewer's `LayoutBuilder`; assigns without notifying
  /// (must not call setState during build).
  void updateViewerSize(Size size) {
    if (size == _viewerSize) return;
    _viewerSize = size;
    // Re-plan for the new viewport (same matrix/clip as the painter will use).
    // No notification here (called during build); the painter repaints and the
    // next host rebuild reads the updated metrics.
    _updateRenderPlan();
  }

  void onScaleStart(ScaleStartDetails details) {
    if (_selectionModeEnabled && details.pointerCount == 1) {
      _startSelection(details.localFocalPoint);
      return;
    }
    _enterInteractionMode();
    _scaleStartUserScale = _camera.userScale;
    _lastFocalPoint = details.localFocalPoint;
    _poseGestureExited = false;
  }

  void onScaleUpdate(ScaleUpdateDetails details) {
    if (_selectionModeEnabled &&
        _isSelectingRegion &&
        details.pointerCount == 1) {
      _updateSelection(details.localFocalPoint);
      return;
    }

    final currentFocal = details.localFocalPoint;
    final delta = currentFocal - _lastFocalPoint;
    _lastFocalPoint = currentFocal;

    if (poseCameraActive && !_poseGestureExited) {
      if (details.pointerCount > 1) {
        // Two-finger pinch zoom in first-person: zoom only (focal scaling);
        // the camera position/orientation stay driven by the device pose.
        final next = (_scaleStartUserScale * details.scale).clamp(
          kViewerFirstPersonMinUserScale,
          kViewerFirstPersonMaxUserScale,
        );
        _camera.update(userScale: next);
        return;
      }
      // Single-finger drag leaves the first-person camera and enters the
      // existing manual free orbit: same viewing direction, pivot = current
      // camera anchor (origin / device), whole-map bounds, default orbit zoom.
      // Then the drag rotates the free orbit as usual (a small, predictable
      // zoom-out from the FOV framing; no data is hidden/filtered).
      _poseGestureExited = true;
      _exitPoseFollowForGesture();
    }

    if (details.pointerCount > 1) {
      _camera.update(
        userScale: _scaleStartUserScale * details.scale,
        translation: _camera.translation + delta,
      );
      return;
    }

    final minSide = math.max(
      1.0,
      math.min(_viewerSize.width, _viewerSize.height),
    );
    final degreesPerPixel = 180.0 / minSide;
    _camera.update(
      rotationY: _camera.rotationY - delta.dx * degreesPerPixel,
      rotationX: _camera.rotationX - delta.dy * degreesPerPixel,
    );
  }

  void onScaleEnd(ScaleEndDetails details) {
    if (_selectionModeEnabled && _isSelectingRegion) {
      _finishSelection();
      return;
    }
    _poseGestureExited = false;
    _scheduleInteractionRestore();
  }

  /// Double-tap: pick the nearest display point to [localPosition] as pivot
  /// (manual free-orbit only; unavailable while the first-person camera owns
  /// the view).
  void pickPivotAt(Offset localPosition) {
    if (poseCameraActive) {
      if (_pivotPickMode) {
        _pivotPickMode = false;
        _safeNotify();
        _emit('当前第一人称/飞行视角不能设置旋转中心，请先切回自由环绕');
      }
      return;
    }
    final picked = _findNearestPoint(localPosition);
    if (picked == null) {
      _emit(_pivotPickMode ? '旋转中心未命中点，请点击更靠近点云区域的位置' : '未命中点，请双击更靠近点云区域的位置');
      return;
    }
    _pivotPickMode = false;
    _pivotCenter = picked;
    _rebuildSceneBounds();
    _refreshActive();
    _safeNotify(scene: true);
    final src = pivotSource;
    _emit(
      '旋转中心: '
      '(${src.x.toStringAsFixed(2)}, '
      '${src.y.toStringAsFixed(2)}, '
      '${src.z.toStringAsFixed(2)})',
    );
  }

  /// Arms one-tap rotation-centre selection for the manual free-orbit camera.
  /// The next tap on the canvas chooses the nearest display point as pivot;
  /// first-person/free-fly and selection drawing modes are not changed.
  void beginPivotPick() {
    if (_disposed) return;
    if (_displayPoints.isEmpty) {
      _emit('暂无点云，无法设置旋转中心');
      return;
    }
    if (poseCameraActive) {
      _emit('当前第一人称/飞行视角不能设置旋转中心，请先切回自由环绕');
      return;
    }
    if (_selectionModeEnabled || _isSelectingRegion) {
      _emit('请先退出选区再设置旋转中心');
      return;
    }
    _pivotPickMode = true;
    _safeNotify();
    _emit('点击画面选择旋转中心');
  }

  /// Leaves the one-tap pivot selection mode without changing the pivot.
  void cancelPivotPick() {
    if (!_pivotPickMode) return;
    _pivotPickMode = false;
    _safeNotify();
  }

  /// Re-applies a pending polygon selection after the viewer has painted with
  /// fresh bounds (fallback when the predicted projection was unavailable).
  void reapplySelectionIfNeeded() {
    if (_disposed || !_selectionNeedsReapply) return;
    final polygons = _selectionPolygons;
    if (polygons.isEmpty || !hasData) {
      _selectionNeedsReapply = false;
      return;
    }
    final indices = _computeIntersectionSelectionIndices(polygons);
    if (indices == null) return;
    _selectionNeedsReapply = false;
    _selectedIndices = indices;
    _syncSelectedMask();
    _refreshActive();
    _safeNotify(scene: true);
  }

  // ---------------------------------------------------------------------------
  // Projection / picking / selection internals (ported from Capture)
  // ---------------------------------------------------------------------------

  vm.Vector3 _toViewerAxes(vm.Vector3 source) {
    // PCD z is the vertical axis; the viewer uses y as vertical (Capture fix
    // for the default upside-down view).
    return vm.Vector3(source.x, source.z, -source.y);
  }

  List<Point3D> _downsamplePoints(
    List<Point3D> points, {
    required int maxPoints,
  }) {
    if (points.length <= maxPoints) return points;
    final stride = math.max(1, (points.length / maxPoints).ceil());
    final sampled = <Point3D>[];
    for (var i = 0; i < points.length; i += stride) {
      sampled.add(points[i]);
    }
    return sampled;
  }

  /// Integer key of the voxel containing (x, y, z) at [cell] metres. 21 bits
  /// per axis (≈ ±2 km at 0.001 m resolution) — plenty for Mid-360 scans.
  static int _voxelKey(double x, double y, double z, double cell) {
    const limit = 1 << 20;
    final ix = math.max(-limit, math.min(limit - 1, (x / cell).floor()));
    final iy = math.max(-limit, math.min(limit - 1, (y / cell).floor()));
    final iz = math.max(-limit, math.min(limit - 1, (z / cell).floor()));
    return ((ix + limit) << 42) | ((iy + limit) << 21) | (iz + limit);
  }

  /// Rebuilds [_displayPoints] from ALL retained [_sourcePoints] using the
  /// current voxel density: iterate in registration order, keep the first
  /// point of every occupied voxel. Coverage is spatial (point count grows
  /// with area); old occupied voxels stay represented; no point-count cap.
  void _rebuildDensityView() {
    if (!ViewerPerfProbe.enabled) {
      _rebuildDensityViewImpl();
      return;
    }
    final sw = Stopwatch()..start();
    _rebuildDensityViewImpl();
    ViewerPerfProbe.event(
      'rebuild_density_view',
      sw.elapsedMicroseconds,
      fields: <String, Object>{'display': _displayPoints.length},
    );
  }

  void _rebuildDensityViewImpl() {
    _activeVoxelKeys.clear();
    final cell = _settings.density.voxelMeters;
    final width = _settings.pointWidth;
    final display = <Point3D>[];
    for (final source in _sourcePoints) {
      final p = source.position;
      if (_activeVoxelKeys.add(_voxelKey(p.x, p.y, p.z, cell))) {
        display.add(
          Point3D(_toViewerAxes(p), color: source.color, width: width),
        );
      }
    }
    // P2-5: live raw source is stored compactly; re-sample it after snapshot
    // source in the same registration order. Same voxel key / viewer axes /
    // representative (first point of each occupied voxel) / display order as
    // the old `_sourcePoints` loop.
    final liveXyz = _liveSourceXyz;
    for (var i = 0; i < _liveSourceCount; i++) {
      final o = i * 3;
      final x = liveXyz[o];
      final y = liveXyz[o + 1];
      final z = liveXyz[o + 2];
      if (_activeVoxelKeys.add(_voxelKey(x, y, z, cell))) {
        display.add(Point3D(vm.Vector3(x, z, -y), color: null, width: width));
      }
    }
    _displayPoints = display;
    // P2: fully rebuilt display (load / density change / fallback) starts with
    // every point already revealed (no fade-in) and no transition overlay.
    _displayRevealMs = Float32List(display.length)
      ..fillRange(0, display.length, 1.0);
    _resetRenderSmoothingState();
    _rebuildColorLists();
  }

  void _rebuildColorLists() {
    if (!ViewerPerfProbe.enabled) {
      _rebuildColorListsImpl();
      return;
    }
    final sw = Stopwatch()..start();
    _rebuildColorListsImpl();
    ViewerPerfProbe.event(
      'rebuild_color_lists',
      sw.elapsedMicroseconds,
      fields: <String, Object>{'display': _displayPoints.length},
    );
  }

  void _rebuildColorListsImpl() {
    final count = _displayPoints.length;
    if (count == 0) {
      _heightPoints = <Point3D>[];
      _flatPoints = <Point3D>[];
      _minDistance = 0;
      _maxDistance = 0;
      _zMin = 0;
      _zMax = 0;
      return;
    }

    final width = _settings.pointWidth;
    var minDistance = double.infinity;
    var maxDistance = 0.0;
    var zMin = double.infinity;
    var zMax = double.negativeInfinity;
    for (var i = 0; i < count; i++) {
      final p = _displayPoints[i].position;
      final d = p.length;
      if (d < minDistance) minDistance = d;
      if (d > maxDistance) maxDistance = d;
      if (p.y < zMin) zMin = p.y;
      if (p.y > zMax) zMax = p.y;
    }
    final zSpan = (zMax - zMin).abs() < 1e-9 ? 1.0 : (zMax - zMin);

    // v0.24: build only the colour list for the ACTIVE colour mode. With the
    // default 超密 density the display set is ~3× the old 标准 size; building
    // all three colour variants on every 10 Hz preview append tripled the
    // per-chunk object churn for lists that were not even painted. Switching
    // colour mode rebuilds the (single) needed list in setColorMode.
    switch (_settings.colorMode) {
      case ViewerColorMode.distance:
        // 0.26: distance colouring is the dynamic render-layer camera-distance
        // ramp (actual camera position, dynamic P10/P90 anchors). No per-point
        // Point3D colour objects are built; active points come from
        // `_displayPoints` and colours from the reused ARGB buffer.
        _heightPoints = <Point3D>[];
        _flatPoints = <Point3D>[];
      case ViewerColorMode.height:
        _heightPoints = List<Point3D>.generate(count, (i) {
          final source = _displayPoints[i];
          final ratio = ((source.position.y - zMin) / zSpan).clamp(0.0, 1.0);
          return Point3D(
            vm.Vector3.copy(source.position),
            width: width,
            color: viewerHeightColor(ratio),
          );
        }, growable: false);
        _flatPoints = <Point3D>[];
      case ViewerColorMode.flat:
        _flatPoints = List<Point3D>.generate(count, (i) {
          final source = _displayPoints[i];
          return Point3D(
            vm.Vector3.copy(source.position),
            width: width,
            color: const Color(kViewerFlatColorArgb),
          );
        }, growable: false);
        _heightPoints = <Point3D>[];
    }
    _minDistance = minDistance;
    _maxDistance = maxDistance;
    _zMin = zMin;
    _zMax = zMax;
  }

  List<Point3D> get _basePoints {
    switch (_settings.colorMode) {
      case ViewerColorMode.distance:
        // Positions/widths only; colour is supplied by the dynamic buffer.
        return _displayPoints;
      case ViewerColorMode.height:
        return _heightPoints;
      case ViewerColorMode.flat:
        return _flatPoints;
    }
  }

  List<Point3D> _currentRenderPoints() {
    final base = _basePoints;
    final indices = _selectedIndices;
    Iterable<Point3D> iterable = base;
    if (indices != null) {
      iterable = indices.map((index) => base[index]);
    }
    final list = iterable.toList(growable: false);
    final budget = _activeRenderBudget;
    if (list.length > budget) {
      return _downsamplePoints(list, maxPoints: budget);
    }
    return list;
  }

  /// Rebuilds the selection mask aligned with the full display set after
  /// `_selectedIndices` changes. Selection computation itself still scans all
  /// `_displayPoints`; the mask only filters submitted render points.
  void _syncSelectedMask() {
    final indices = _selectedIndices;
    if (indices == null) {
      _selectedMask = null;
      return;
    }
    final mask = Uint8List(_displayPoints.length);
    for (final i in indices) {
      if (i >= 0 && i < mask.length) mask[i] = 1;
    }
    _selectedMask = mask;
  }

  void _recordVisiblePointCount(int count) {
    _lastVisiblePointCount = count;
  }

  /// Phase 1: re-evaluates the render plan from the SAME matrix + clip bounds
  /// the painter uses (orbit shared builder / first-person projection, both
  /// with -pivot translation) and feeds the scheduler. Called after any
  /// change to camera, pivot/bounds, viewport, perspective/FOV, chunks,
  /// selection mask, interaction LOD or data. No-op before chunks/viewport
  /// exist → scheduler marks the plan as fallback (`usesChunkPath=false`).
  void _updateRenderPlan() {
    if (!ViewerPerfProbe.enabled) {
      _updateRenderPlanImpl();
      return;
    }
    final sw = Stopwatch()..start();
    _updateRenderPlanImpl();
    ViewerPerfProbe.event(
      'update_render_plan',
      sw.elapsedMicroseconds,
      fields: <String, Object>{
        'chunks': _renderScheduler.plan.visibleChunkCount,
        'visiblePoints': _renderScheduler.plan.visibleChunkPointCount,
        'submitted': _renderScheduler.plan.submittedPointCount,
      },
    );
  }

  void _updateRenderPlanImpl() {
    _syncPostRevealWithDisplay();
    if (_displayPoints.isEmpty ||
        _chunkManager.chunks.isEmpty ||
        _viewerSize.width <= 0 ||
        _viewerSize.height <= 0) {
      _renderScheduler.update(chunkManager: null, frustum: null);
      return;
    }
    final matrix = _buildProjectionMatrix();
    if (matrix == null) {
      _renderScheduler.update(chunkManager: _chunkManager, frustum: null);
      return;
    }
    final pivot = _pivotCenter;
    final effective = matrix.multiplied(
      vm.Matrix4.translationValues(-pivot.x, -pivot.y, -pivot.z),
    );
    final frustum = ViewerFrustum.fromViewProjection(
      effective,
      ViewerClipSpec(
        halfWidth: _viewerSize.width / 2,
        halfHeight: _viewerSize.height / 2,
        depthClip: poseCameraActive,
        maxDepth: kViewerOrbitMaxDepth,
      ),
    );
    _renderScheduler.update(
      chunkManager: _chunkManager,
      frustum: frustum,
      interacting: _isInteracting,
      interactionPointLimit: kViewerInteractionPointLimit,
      staticPointLimit: _postViewMode
          ? math.max(1, _postStaticLimit)
          : (_livePreview && _liveStartupRamp.active
                ? math.max(1, _liveStartupRamp.budget)
                : kViewerStaticRenderPointLimit),
      selectedMask: _selectedMask,
      // P2.7: live-follow only — hold recently visible chunks for a few plan
      // updates (culling hysteresis). Static Orbit/post first-person keep
      // exact Phase 1 AABB culling (hold 0) so existing metrics/tests hold.
      visibilityHoldFrames: (_livePreview && _followActive)
          ? kViewerLiveChunkVisibilityHoldFrames
          : 0,
      frontierWeight: kViewerLiveFrontierWeight,
      // v0.56: post chunks now carry a hierarchical spatial samplingOrder, so
      // the quota/prefix path is itself spatially uniform for both static and
      // gesture frames. The old arrival-order Bresenham path (v0.32) is kept
      // only for explicit callers/tests of the scheduler API.
      uniformInteraction: false,
    );
  }

  void _refreshActive({bool rebuildActiveList = true}) {
    // v0.47: the chunked path renders from _basePoints + the scheduler plan and
    // never reads _activePoints. Post-view gesture-end/ramp steps therefore
    // skip the legacy full-list copy + downsample (_currentRenderPoints), which
    // previously duplicated the 3.74M reference list on every transition.
    if (rebuildActiveList) {
      _debugActiveListRebuildCount++;
      _activePoints = _currentRenderPoints();
    }
    if (_focus.enabled) _focus.recount(_displayPositions());
    _updateRenderPlan();
    _refreshDynamicColors();
  }

  bool get _postChunkedPathReady =>
      _postViewMode &&
      _displayPoints.isNotEmpty &&
      _chunkManager.chunks.isNotEmpty &&
      _viewerSize.width > 0 &&
      _viewerSize.height > 0;

  Iterable<vm.Vector3> _displayPositions() sync* {
    for (final p in _displayPoints) {
      yield p.position;
    }
  }

  void _enterInteractionMode() {
    _interactionRestoreTimer?.cancel();
    // A pending live colour timer must not fire into an active gesture; the
    // interaction deferral + restore pass owns colour/anchor updates now.
    _cancelLiveColorRefresh();
    if (_isInteracting) return;
    _isInteracting = true;
    // v0.47: a new gesture cancels any in-flight progressive reveal; while
    // moving the normal 25k gesture budget applies. Post-view chunk path skips
    // the legacy full-list copy (see _refreshActive).
    _stopProgressiveRevealTimer();
    _postRevealRamp.cancelRamp();
    _refreshActive(rebuildActiveList: !_postChunkedPathReady);
    _safeNotify(scene: true);
  }

  void _scheduleInteractionRestore() {
    _interactionRestoreTimer?.cancel();
    _interactionRestoreTimer = Timer(kViewerInteractionRestoreDelay, () {
      if (_disposed || !_isInteracting) return;
      _isInteracting = false;
      if (_postViewMode) {
        // v0.47: after release, first render at the 25k gesture budget again,
        // then grow progressively (no more 25k → 3.74M single-frame jump).
        _beginPostRevealAfterGesture();
        _refreshActive(rebuildActiveList: !_postChunkedPathReady);
        _safeNotify(scene: true);
        if (_postRevealRamp.active) {
          _startProgressiveRevealTimer();
        }
        return;
      }
      _refreshActive();
      _safeNotify(scene: true);
    });
  }

  // ---------------------------------------------------------------------------
  // v0.47 — progressive post-view reveal: pure ramp + timer + FrameTiming
  // ---------------------------------------------------------------------------

  /// Resets the reveal ramp when the display set size changes (first load,
  /// reload, density change, clear): jump straight to the current target so
  /// initial display already uses the smooth cap / full opt-in without a ramp.
  void _syncPostRevealWithDisplay() {
    if (!_postViewMode) return;
    final n = _displayPoints.length;
    if (n == _postRevealDisplayCount) return;
    _stopProgressiveRevealTimer();
    _postRevealDisplayCount = n;
    _postRevealRamp.reset(displayPoints: n, showFull: _postRevealFull);
    _lastFrameWorkMs = null;
  }

  void _beginPostRevealAfterGesture() {
    final n = _displayPoints.length;
    _stopProgressiveRevealTimer();
    _postRevealDisplayCount = n;
    _postRevealRamp.beginRamp(
      displayPoints: n,
      showFull: _postRevealFull,
      fromBudget: kViewerInteractionPointLimit,
    );
    _lastFrameWorkMs = null;
  }

  void _retargetPostReveal() {
    final n = _displayPoints.length;
    _stopProgressiveRevealTimer();
    _postRevealDisplayCount = n;
    final target = _postRevealRamp.targetFor(n, _postRevealFull);
    final current = _postRevealRamp.hasRun ? _postRevealRamp.budget : target;
    if (n <= 0 || current >= target) {
      _postRevealRamp.reset(displayPoints: n, showFull: _postRevealFull);
      return;
    }
    _postRevealRamp.beginRamp(
      displayPoints: n,
      showFull: _postRevealFull,
      fromBudget: current,
    );
    _lastFrameWorkMs = null;
    if (_postRevealRamp.active) _startProgressiveRevealTimer();
  }

  void _startProgressiveRevealTimer() {
    if (_disposed || !_postViewMode || !_postRevealRamp.active) return;
    _progressiveRevealTimer?.cancel();
    if (_progressiveFrameFeedback && !_frameTimingsRegistered) {
      SchedulerBinding.instance.addTimingsCallback(_onRevealFrameTimings);
      _frameTimingsRegistered = true;
    }
    _lastFrameWorkMs = null;
    _noFrameSampleTicks = 0;
    if (kDebugMode) {
      debugPrint(
        '[viewer-reveal] start budget=${_postRevealRamp.budget} '
        'target=${_postRevealRamp.target} full=$_postRevealFull',
      );
    }
    _progressiveRevealTimer = Timer.periodic(
      const Duration(milliseconds: kViewerProgressiveRevealIntervalMs),
      (_) => _onProgressiveRevealTick(),
    );
  }

  void _stopProgressiveRevealTimer() {
    _progressiveRevealTimer?.cancel();
    _progressiveRevealTimer = null;
    _lastFrameWorkMs = null;
    _noFrameSampleTicks = 0;
    if (_frameTimingsRegistered) {
      SchedulerBinding.instance.removeTimingsCallback(_onRevealFrameTimings);
      _frameTimingsRegistered = false;
    }
  }

  void _onRevealFrameTimings(List<FrameTiming> timings) {
    if (!_postViewMode || !_postRevealRamp.active) return;
    double? worst;
    for (final t in timings) {
      final workMs =
          (t.buildDuration + t.rasterDuration).inMicroseconds / 1000.0;
      if (workMs > 0 && (worst == null || workMs > worst)) worst = workMs;
    }
    if (worst != null) _lastFrameWorkMs = worst;
  }

  void _onProgressiveRevealTick() {
    if (_disposed || !_postViewMode || !_postRevealRamp.active) {
      _stopProgressiveRevealTimer();
      return;
    }
    final sample = _lastFrameWorkMs;
    _lastFrameWorkMs = null;
    if (sample == null && _progressiveFrameFeedback) {
      // Timings are delivered asynchronously. Before growing (not yet at the
      // target), wait briefly for the current budget's frame sample instead of
      // blindly growing multiple levels on a slow device. At the target we let
      // the policy settle normally; widget tests run with feedback disabled.
      final atTarget = _postRevealRamp.budget >= _postRevealRamp.target;
      if (!atTarget) {
        _noFrameSampleTicks++;
        if (_noFrameSampleTicks <= kViewerProgressiveMaxNoSampleHold) {
          return;
        }
      }
    }
    _noFrameSampleTicks = 0;
    final step = _postRevealRamp.tick(frameWorkMs: sample);
    if (kDebugMode) {
      debugPrint(
        '[viewer-reveal] budget=${step.budget} target=${_postRevealRamp.target} '
        'frameMs=${sample?.toStringAsFixed(1) ?? 'n/a'} '
        'active=${_postRevealRamp.active} backedOff=${step.backedOff}',
      );
    }
    if (step.changed) {
      _updateRenderPlan();
      _safeNotify(scene: true);
    }
    if (!_postRevealRamp.active) {
      _stopProgressiveRevealTimer();
    }
  }

  // ---------------------------------------------------------------------------
  // 0.26 dynamic colours / real camera rig / first-person handoff
  // ---------------------------------------------------------------------------

  /// Rebuilds the reused ARGB buffer for dynamic colour modes (the redesigned
  /// distance colouring and/or Focus modulation). Runs on real-camera / pose /
  /// focus / data changes only; never mutates point positions, source data or
  /// point colours. One int per active point; no temporary per-point objects.
  ///
  /// `C` is the actual camera world position (`cameraWorldPositionViewer`):
  /// origin for origin-first-person, the current device position in live
  /// follow, or the free-orbit eye — never the pivot as a proxy.
  /// Marks the whole dynamic colour layer as invalid and forces the next
  /// refresh to recolour the FULL display set (not just new/visible points).
  void _ensureDynamicColorsFullRefresh() {
    _forceFullColorRefresh = true;
    _dynamicColorsGloballyInvalid = true;
  }

  /// Resets anchor/colour state for new data, density, colour mode or clear.
  /// The next distance refresh snaps anchors from the full display sample.
  void _cancelLiveColorRefresh() {
    _liveColorRefreshTimer?.cancel();
    _liveColorRefreshTimer = null;
    _liveColorRefreshPending = false;
    _lastLiveColorRefreshAt = null;
  }

  void _resetDynamicColorState() {
    _cancelLiveColorRefresh();
    _postColorCameraViewer = null;
    _resetRenderSmoothingState();
    _colorValidLength = 0;
    _dynamicColorBuffer = null;
    _cameraDistanceColors.reset();
    _anchorCameraViewer = null;
    _anchorForwardViewer = null;
    _anchorResetPending = true;
    _forceFullColorRefresh = true;
    _dynamicColorsGloballyInvalid = true;
    _anchorGeneration++;
  }

  int _visualNowMs() => _visualClock.elapsedMilliseconds + 2;

  /// Clears transient visual state (fade-out overlay, previous submitted set,
  /// colour transition, trailing settle timer). Reveal timestamps are reset
  /// where the display list is rebuilt (all points already revealed).
  void _resetRenderSmoothingState() {
    _prevSubmittedCount = 0;
    _fadeOutIndices.clear();
    _fadeOutStartMs.clear();
    _fadeOutAlphas.clear();
    _prevColorLength = 0;
    _colorTransitionStartMs = 0;
    _visualSettleTimer?.cancel();
    _visualSettleTimer = null;
  }

  void _ensureRevealAligned() {
    final n = _displayPoints.length;
    if (_displayRevealMs.length < n) {
      final next = Float32List(n);
      next.setRange(0, _displayRevealMs.length, _displayRevealMs);
      _displayRevealMs = next;
    }
  }

  /// Integer-weight (0..256) ARGB interpolation — cheaper than per-channel
  /// double/round math on the 25k per-paint submitted modulation path.
  int _lerpArgbWeighted(int a, int b, int w) {
    final iw = 256 - w;
    final aa = (a >>> 24) & 0xFF;
    final ar = (a >>> 16) & 0xFF;
    final ag = (a >>> 8) & 0xFF;
    final ab = a & 0xFF;
    final ba = (b >>> 24) & 0xFF;
    final br = (b >>> 16) & 0xFF;
    final bg = (b >>> 8) & 0xFF;
    final bb = b & 0xFF;
    return (((aa * iw + ba * w) >> 8) << 24) |
        (((ar * iw + br * w) >> 8) << 16) |
        (((ag * iw + bg * w) >> 8) << 8) |
        ((ab * iw + bb * w) >> 8);
  }

  /// P2: per-submitted-point colour transform (applied in the cloud figure
  /// while writing vertex colours; base dynamic colour buffer itself is NOT
  /// modified). Color transition: prev full-pass buffer → current over
  /// kViewerLiveColorTransitionMs. Fade-in: alpha ramp from first-reveal time
  /// over kViewerNewPointFadeInMs.
  int _modulateSubmittedColor(int index, int base, int nowMs) {
    var color = base;
    if (_prevColorLength > 0 &&
        index < _prevColorLength &&
        _prevColorBuffer != null) {
      final elapsed = nowMs - _colorTransitionStartMs;
      // t = 0 must show the PREVIOUS colour (continuity with the last painted
      // frame), then blend toward the new full-pass buffer over the window.
      if (elapsed >= 0 && elapsed < kViewerLiveColorTransitionMs) {
        final w = ((elapsed * 256) ~/ kViewerLiveColorTransitionMs).clamp(
          0,
          256,
        );
        color = _lerpArgbWeighted(_prevColorBuffer![index], base, w);
      }
    }
    final reveal = _displayRevealMs;
    if (index < reveal.length) {
      final r = reveal[index];
      if (r > 1.0) {
        final age = nowMs - r.toInt();
        if (age >= 0 && age < kViewerNewPointFadeInMs) {
          final a = (age / kViewerNewPointFadeInMs).clamp(0.0, 1.0);
          if (a < 1.0) {
            final a0 = (color >>> 24) & 0xFF;
            final aa = (a0 * a).round() & 0xFF;
            color = (color & 0x00FFFFFF) | (aa << 24);
          }
        }
      }
    }
    return color;
  }

  /// Debounced trailing settle repaint: (re)armed for [nowMs] +
  /// kViewerVisualSettleDelayMs on every paint that still has fades/colour
  /// transition. While live ticks keep painting (~10 Hz) this timer keeps being
  /// pushed back → NO extra paint rate is added; fades advance on the normal
  /// tick paints. After the stream pauses, one settle repaint finishes the
  /// transition and then cancels itself.
  void _scheduleVisualSettle(int nowMs) {
    _visualSettleTimer?.cancel();
    _visualSettleTimer = Timer(
      const Duration(milliseconds: kViewerVisualSettleDelayMs),
      () {
        _visualSettleTimer = null;
        if (_disposed) return;
        // One settle repaint; buildFigures resyncs and either cancels or
        // re-arms only if something is still animating.
        _sceneNotifier.notifyListeners();
      },
    );
  }

  /// Reconciles the previous submitted set with the current plan: marks newly
  /// revealed points (fade-in start), starts fade-out overlays for removed
  /// indices (bounded; same single draw), computes overlay alphas, and arms the
  /// trailing settle repaint. Called from buildFigures (paint time) so the
  /// animation clock follows actual displayed frames.
  void _syncVisualTransitions(ViewerRenderPlan plan, int nowMs) {
    if (!plan.stableSampling) {
      _prevSubmittedCount = 0;
      _fadeOutIndices.clear();
      _fadeOutStartMs.clear();
      _fadeOutAlphas.clear();
      return;
    }
    _ensureRevealAligned();
    final reveal = _displayRevealMs;
    final list = plan.submittedDisplayIndices;
    final n = plan.submittedIndexCount;
    // Reusable display-index membership marks (no 25k Set allocation/hash per
    // paint on the live path).
    if (_submittedMark.length < _displayPoints.length) {
      _submittedMark = Uint8List(
        _displayPoints.length < 64
            ? 64
            : _displayPoints.length + (_displayPoints.length >> 3),
      );
    }
    final mark = _submittedMark;
    var maxEnd = _colorTransitionStartMs > 0
        ? _colorTransitionStartMs + kViewerLiveColorTransitionMs
        : 0;
    for (var s = 0; s < n; s++) {
      final idx = list[s];
      mark[idx] = 1;
      if (idx < reveal.length) {
        var r = reveal[idx];
        if (r == 0.0) {
          r = nowMs.toDouble();
          reveal[idx] = r;
        }
        if (r > 1.0) {
          final end = r.toInt() + kViewerNewPointFadeInMs;
          if (end > nowMs && end > maxEnd) maxEnd = end;
        }
      }
    }
    // Keep only still-fading removed points that are not submitted again.
    var w = 0;
    for (var k = 0; k < _fadeOutIndices.length; k++) {
      final idx = _fadeOutIndices[k];
      final start = _fadeOutStartMs[k];
      if (idx >= _displayPoints.length ||
          mark[idx] != 0 ||
          nowMs - start >= kViewerPointFadeOutMs) {
        continue;
      }
      _fadeOutIndices[w] = idx;
      _fadeOutStartMs[w] = start;
      w++;
      final end = start + kViewerPointFadeOutMs;
      if (end > nowMs && end > maxEnd) maxEnd = end;
    }
    _fadeOutIndices.length = w;
    _fadeOutStartMs.length = w;
    // Removed since the last paint → start fade-out (bounded).
    if (_prevSubmittedCount > 0) {
      for (var p = 0; p < _prevSubmittedCount; p++) {
        if (_fadeOutIndices.length >= kViewerMaxFadeOutPoints) break;
        final idx = _prevSubmittedIndices[p];
        if (idx >= _displayPoints.length || mark[idx] != 0) continue;
        _fadeOutIndices.add(idx);
        _fadeOutStartMs.add(nowMs);
        final end = nowMs + kViewerPointFadeOutMs;
        if (end > maxEnd) maxEnd = end;
      }
    }
    // Unmark current indices (mark array is only valid within this sync).
    for (var s = 0; s < n; s++) {
      mark[list[s]] = 0;
    }
    _fadeOutAlphas.clear();
    for (var k = 0; k < _fadeOutIndices.length; k++) {
      final start = _fadeOutStartMs[k];
      final alpha = 1.0 - (nowMs - start) / kViewerPointFadeOutMs;
      _fadeOutAlphas.add(alpha.clamp(0.0, 1.0));
    }
    // Remember current submitted list (copied; reused buffer).
    if (_prevSubmittedIndices.length < n) {
      _prevSubmittedIndices = Uint32List(n < 64 ? 64 : n + (n >> 3));
    }
    if (n > 0) _prevSubmittedIndices.setRange(0, n, list);
    _prevSubmittedCount = n;
    // Animations active? (fade-ins ending after now, any fade-out overlay, or
    // a colour transition still in its window). Debounce the settle repaint.
    final colorAnimating =
        _prevColorLength > 0 &&
        _colorTransitionStartMs > 0 &&
        nowMs - _colorTransitionStartMs < kViewerLiveColorTransitionMs;
    if (maxEnd > nowMs || _fadeOutIndices.isNotEmpty || colorAnimating) {
      _scheduleVisualSettle(nowMs);
    } else {
      _visualSettleTimer?.cancel();
      _visualSettleTimer = null;
    }
  }

  /// Grows the colour buffer geometrically and returns it. Valid entries are
  /// 0..displayPointCount-1; spare capacity is intentionally hidden from
  /// `debugDynamicColorBuffer` (which returns a length-display view).
  Int32List _ensureDynamicColorCapacity(int n) {
    var buf = _dynamicColorBuffer;
    if (buf == null || buf.length < n) {
      final newLen = buf == null
          ? n
          : math.max(n, math.max(512, buf.length * 2));
      final next = Int32List(newLen);
      if (buf != null) next.setRange(0, math.min(buf.length, newLen), buf);
      _dynamicColorBuffer = next;
      buf = next;
    }
    return buf;
  }

  /// Samples distances from the FULL display set (never from visible chunks,
  /// render lists or the selection subset) and updates the EMA anchors.
  void _sampleAndUpdateAnchors(int n, vm.Vector3 camera, {required bool snap}) {
    _anchorSample.clear();
    final stride = math.max(1, (n / 4096).ceil());
    for (var i = 0; i < n; i += stride) {
      final p = _displayPoints[i].position;
      final dx = p.x - camera.x;
      final dy = p.y - camera.y;
      final dz = p.z - camera.z;
      _anchorSample.add(math.sqrt(dx * dx + dy * dy + dz * dz));
    }
    _cameraDistanceColors.updateAnchorsFromSample(_anchorSample, snap: snap);
  }

  /// ONE controlled full-display colour pass using the current anchors.
  /// Used for initial snap, camera-C anchor changes, Focus/mode changes and as
  /// the safe fallback of live append when colours are globally invalid.
  void _fullDynamicColorPass(
    int n,
    vm.Vector3 camera, {
    required bool useCameraDistance,
  }) {
    final buf = _ensureDynamicColorCapacity(n);
    // P2: snapshot the previous valid colour buffer before overwriting so
    // painting can interpolate prev → current over kViewerLiveColorTransitionMs.
    // Only distance-colour full passes animate; static height/flat snap.
    final prevValid = math.min(_colorValidLength, n);
    if (_livePreview && useCameraDistance && prevValid > 0) {
      if (_prevColorBuffer == null || _prevColorBuffer!.length < prevValid) {
        _prevColorBuffer = Uint32List(prevValid);
      }
      _prevColorBuffer!.setRange(0, prevValid, buf);
      _prevColorLength = prevValid;
      _colorTransitionStartMs = _visualNowMs();
    } else {
      _prevColorLength = 0;
      _colorTransitionStartMs = 0;
    }
    final focus = _focus.state;
    final focusActive = focus.enabled && focus.hasSelection;
    final fc = focus.centerViewer;
    final fr2 = focus.radiusMeters * focus.radiusMeters * 1.000001;
    final isolationMask = _surfaceIsolationMask;
    final basePoints = _basePoints;
    final nearAnchor = _cameraDistanceColors.near;
    final span = _cameraDistanceColors.far - nearAnchor;
    final flatSpan = span.abs() < 1e-6;
    for (var i = 0; i < n; i++) {
      final p = _displayPoints[i].position;
      int color;
      if (useCameraDistance) {
        final dx = p.x - camera.x;
        final dy = p.y - camera.y;
        final dz = p.z - camera.z;
        final d = math.sqrt(dx * dx + dy * dy + dz * dz);
        final t = flatSpan ? 0.0 : (d - nearAnchor) / span;
        color = CameraDistanceColors.at(t);
      } else {
        color = basePoints[i].color?.toARGB32() ?? 0xFFFFFFFF;
      }
      if (focusActive && fc != null) {
        final dx = p.x - fc.x;
        final dy = p.y - fc.y;
        final dz = p.z - fc.z;
        final inside = dx * dx + dy * dy + dz * dz <= fr2;
        color = FocusColorModulator.apply(color, focused: inside);
      }
      if (isolationMask != null &&
          (i >= isolationMask.length || isolationMask[i] == 0)) {
        color = FocusColorModulator.apply(color, focused: false);
      }
      buf[i] = color;
    }
    _colorValidLength = n;
    _forceFullColorRefresh = false;
    _dynamicColorsGloballyInvalid = false;
    _debugFullColorRefreshCount++;
    _debugLastFullColorWriteCount = n;
    _debugLastIncrementalColorWriteCount = 0;
    // P2-3: any full pass (snap, C-change, settle, Focus/mode) ends a pending
    // live colour deferral and restarts the cadence clock.
    _liveColorRefreshPending = false;
    _liveColorRefreshTimer?.cancel();
    _liveColorRefreshTimer = null;
    _lastLiveColorRefreshAt = _liveColorClock.elapsed;
  }

  /// Schedules exactly one coalesced live-motion colour pass. The timer is
  /// cancelled by `_resetDynamicColorState` / any full pass / dispose; if a
  /// gesture is active when it fires, the interaction deferral policy keeps
  /// colours frozen until the gesture restore refresh.
  void _scheduleLiveColorRefresh(Duration delay) {
    if (_liveColorRefreshTimer != null) return;
    final d = delay.isNegative ? Duration.zero : delay;
    _liveColorRefreshTimer = Timer(d, () {
      _liveColorRefreshTimer = null;
      if (_disposed) return;
      _liveColorRefreshPending = false;
      _refreshDynamicColors();
      _safeNotify(scene: true);
    });
  }

  /// Incremental live-append colouring (default distance mode): only the new
  /// display indices [startIndex..n) are written, using the CURRENT FROZEN
  /// anchors. Existing entries [0..startIndex) are never touched.
  void _appendDistanceColors(int startIndex) {
    final n = _displayPoints.length;
    if (n <= startIndex) return;
    final camera = cameraWorldPositionViewer;
    // P2-1/P2-3: while a camera gesture or live-motion colour deferral is
    // active, new points are coloured incrementally with the CURRENT frozen
    // anchors (old entries stay). The colour layer remains explicitly invalid
    // and one controlled full pass runs at gesture restore / cadence timer.
    final colourDeferred = _liveColorRefreshPending || _isInteracting;
    // If appending expanded the orbit scene bounds enough to move the orbit
    // eye C (free view), the frozen anchors no longer describe the current
    // camera. Treat it like any other C change: EMA anchors, explicit global
    // invalidation, ONE full-display pass (never a partial refresh).
    final anchorC = _anchorCameraViewer;
    if (!colourDeferred &&
        !_anchorResetPending &&
        anchorC != null &&
        (camera - anchorC).length >= 1e-9) {
      _sampleAndUpdateAnchors(n, camera, snap: false);
      _anchorCameraViewer = vm.Vector3.copy(camera);
      final poseForward = poseCameraActive
          ? firstPersonCameraPose?.forward
          : null;
      _anchorForwardViewer = poseForward == null
          ? null
          : vm.Vector3.copy(poseForward);
      _anchorGeneration++;
      _dynamicColorsGloballyInvalid = true;
      _fullDynamicColorPass(n, camera, useCameraDistance: true);
      return;
    }
    // Anchors/colour layer not valid yet → do ONE controlled full refresh
    // (which also initialises/snap anchors and recolours the old points).
    // Exception: an active interaction/live deferral already has a scheduled
    // controlled full pass; write only the new indices now (old ones stay
    // frozen + invalid flag stays set until that pass).
    if (_anchorResetPending ||
        (!colourDeferred && _dynamicColorsGloballyInvalid) ||
        !_cameraDistanceColors.hasAnchors ||
        _anchorCameraViewer == null) {
      _forceFullColorRefresh = true;
      _refreshDynamicColors();
      return;
    }
    final buf = _ensureDynamicColorCapacity(n);
    final focus = _focus.state;
    final focusActive = focus.enabled && focus.hasSelection;
    final fc = focus.centerViewer;
    final fr2 = focus.radiusMeters * focus.radiusMeters * 1.000001;
    final isolationMask = _surfaceIsolationMask;
    // Inline CameraDistanceColorMapper.colorFor (exact same span/t/at ops;
    // removes a call per appended point on the 10 Hz live path).
    final nearAnchor = _cameraDistanceColors.near;
    final span = _cameraDistanceColors.far - nearAnchor;
    final flatSpan = span.abs() < 1e-6;
    for (var i = startIndex; i < n; i++) {
      final p = _displayPoints[i].position;
      final dx = p.x - camera.x;
      final dy = p.y - camera.y;
      final dz = p.z - camera.z;
      final d = math.sqrt(dx * dx + dy * dy + dz * dz);
      final t = flatSpan ? 0.0 : (d - nearAnchor) / span;
      var color = CameraDistanceColors.at(t);
      if (focusActive && fc != null) {
        final fx = p.x - fc.x;
        final fy = p.y - fc.y;
        final fz = p.z - fc.z;
        final inside = fx * fx + fy * fy + fz * fz <= fr2;
        color = FocusColorModulator.apply(color, focused: inside);
      }
      if (isolationMask != null &&
          (i >= isolationMask.length || isolationMask[i] == 0)) {
        color = FocusColorModulator.apply(color, focused: false);
      }
      buf[i] = color;
    }
    _colorValidLength = n;
    _debugIncrementalColorAppendCount++;
    _debugLastIncrementalColorWriteCount = n - startIndex;
    _debugLastFullColorWriteCount = 0;
  }

  /// Updates the legacy distance/Z stats from only the appended display range
  /// (no full rebuild). Old points' stats are preserved.
  void _accumulateDisplayStatsWithAdded(int startIndex) {
    if (startIndex == 0) {
      _minDistance = double.infinity;
      _maxDistance = 0.0;
      _zMin = double.infinity;
      _zMax = double.negativeInfinity;
    }
    for (var i = startIndex; i < _displayPoints.length; i++) {
      final p = _displayPoints[i].position;
      final d = p.length;
      if (d < _minDistance) _minDistance = d;
      if (d > _maxDistance) _maxDistance = d;
      if (p.y < _zMin) _zMin = p.y;
      if (p.y > _zMax) _zMax = p.y;
    }
    if (!_minDistance.isFinite) _minDistance = 0;
    if (!_maxDistance.isFinite) _maxDistance = 0;
    if (!_zMin.isFinite) _zMin = 0;
    if (!_zMax.isFinite) _zMax = 0;
  }

  /// Expands the symmetric scene bounds by the appended points only. Follow
  /// mode keeps its fixed local bounds (±followRange×3), so nothing is scanned.
  void _extendSceneBoundsWithAdded(List<Point3D> added) {
    if (_followActive) return;
    // Free-orbit live preview: the FIRST appended batch frames the cloud; after
    // that the scene bounds are frozen so the orbit eye C (and therefore the
    // distance anchors and every old colour) does not drift on each 10 Hz tick.
    // Data/chunks still grow with every append; 适配 can re-frame on demand.
    if (_livePreview && _displayPoints.length > added.length) return;
    var maxX = math.max(_sceneBounds.max.x, -_sceneBounds.min.x);
    var maxY = math.max(_sceneBounds.max.y, -_sceneBounds.min.y);
    var maxZ = math.max(_sceneBounds.max.z, -_sceneBounds.min.z);
    final c = _pivotCenter;
    for (final point in added) {
      final p = point.position;
      final x = (p.x - c.x).abs();
      final y = (p.y - c.y).abs();
      final z = (p.z - c.z).abs();
      if (x > maxX) maxX = x;
      if (y > maxY) maxY = y;
      if (z > maxZ) maxZ = z;
    }
    _sceneBounds = vm.Aabb3.minMax(
      vm.Vector3(-maxX, -maxY, -maxZ),
      vm.Vector3(maxX, maxY, maxZ),
    );
  }

  /// Dynamic colour refresh entry point (Phase 1 / P1-7 policy).
  ///
  /// The anchors are computed from the FULL display set; visibility/LOD never
  /// feed them. Policy:
  /// * first use / data / mode reset → snap anchors + full recolour;
  /// * camera position C changed → EMA anchors + explicit global invalidation +
  ///   ONE full recolour of all display points;
  /// * pose update at the SAME C and SAME forward → settle the EMA toward the
  ///   same distribution + full recolour (existing v0.26 pose convergence);
  /// * rotation-only (first-person, same C) → anchors & colours untouched;
  /// * Focus change / forced invalidation → full recolour with current anchors;
  /// * otherwise (selection, gesture, chunk visibility, viewport, width…):
  ///   leave anchors and colour entries exactly as they are.
  void _refreshDynamicColors() {
    if (!ViewerPerfProbe.enabled) {
      _refreshDynamicColorsImpl();
      return;
    }
    final sw = Stopwatch()..start();
    _refreshDynamicColorsImpl();
    ViewerPerfProbe.event(
      'colors_refresh',
      sw.elapsedMicroseconds,
      fields: <String, Object>{
        'display': _displayPoints.length,
        'fullWrites': _debugLastFullColorWriteCount,
        'incWrites': _debugLastIncrementalColorWriteCount,
      },
    );
  }

  void _refreshDynamicColorsImpl() {
    if (_disposed) return;
    _debugDynamicColorRefreshCount++;
    final n = _displayPoints.length;
    if (!_usesDynamicColors || n == 0) {
      _dynamicColorBuffer = null;
      _cameraDistanceColors.reset();
      _anchorCameraViewer = null;
      _anchorForwardViewer = null;
      _anchorResetPending = true;
      _forceFullColorRefresh = true;
      _dynamicColorsGloballyInvalid = true;
      return;
    }
    var camera = cameraWorldPositionViewer;
    final useCameraDistance = _settings.colorMode == ViewerColorMode.distance;
    if (_postViewMode && useCameraDistance) {
      // Post-result viewer: camera-distance colours are anchored to the first
      // reference camera and never follow orbit/zoom/pan. Later refresh calls
      // (including camera moves and interaction restore) therefore compute the
      // same palette → colours stay stable; Focus still modulates on top.
      _postColorCameraViewer ??= vm.Vector3.copy(camera);
      camera = _postColorCameraViewer!;
    }
    final poseForward = poseCameraActive
        ? firstPersonCameraPose?.forward
        : null;

    // P2-1 — interaction-phase deferral. An active camera gesture can emit many
    // camera updates per second (Orbit rotates the real eye C every move, so the
    // old policy recomputed the FULL display colour layer for every update:
    // phone baseline real 279k = 110 passes × ~11 ms for one 4-swipe drag;
    // synthetic 1M = 29 × ~30–60 ms). While `_isInteracting` is true and C has
    // moved, keep anchors and the previous valid colour buffer frozen, mark the
    // colour layer GLOBALLY invalid and ask for a full pass, and do ALL of that
    // ONCE on `_scheduleInteractionRestore` after the gesture settles (same
    // C-change → EMA anchors + full-display pass policy as non-interactive).
    // Data / display / plan / submitted metrics are unaffected; Focus/mode
    // refreshes at the same C still run normally.
    if (_isInteracting &&
        _usesDynamicColors &&
        _anchorCameraViewer != null &&
        _cameraDistanceColors.hasAnchors &&
        (camera - _anchorCameraViewer!).length >= 1e-9) {
      _forceFullColorRefresh = true;
      _dynamicColorsGloballyInvalid = true;
      return;
    }

    if (!useCameraDistance) {
      // Static height/flat (+ optional Focus modulation): controlled full pass;
      // distance anchors are parked until distance mode is entered again.
      _cameraDistanceColors.reset();
      _anchorCameraViewer = null;
      _anchorForwardViewer = null;
      _anchorResetPending = true;
      _fullDynamicColorPass(n, camera, useCameraDistance: false);
      return;
    }

    final needsInit =
        _anchorResetPending ||
        !_cameraDistanceColors.hasAnchors ||
        _anchorCameraViewer == null;
    if (needsInit) {
      _cameraDistanceColors.reset();
      _sampleAndUpdateAnchors(n, camera, snap: true);
      _anchorCameraViewer = vm.Vector3.copy(camera);
      _anchorForwardViewer = poseForward == null
          ? null
          : vm.Vector3.copy(poseForward);
      _anchorResetPending = false;
      _anchorGeneration++;
      _dynamicColorsGloballyInvalid = true;
      _fullDynamicColorPass(n, camera, useCameraDistance: true);
      return;
    }

    final cameraSame = (camera - _anchorCameraViewer!).length < 1e-9;
    if (!cameraSame) {
      // P2-3 — live-motion colour cadence. During real-time device-follow the
      // pose tick moves C every time; recomputing anchors + the full display
      // colour layer (plus active-list copy) on every tick stalls the dynamic
      // display. While C moves, allow the first pass immediately, then coalesce
      // further C changes to at most one full pass per interval. The previous
      // valid colour buffer is kept, the layer is explicitly globally invalid,
      // and a trailing timer (or same-C settle) performs ONE controlled pass.
      // Non-live camera moves / Focus / mode / data resets are never throttled.
      if (_poseSettleCandidate &&
          _livePreview &&
          poseCameraActive &&
          _followActive &&
          _anchorCameraViewer != null &&
          _cameraDistanceColors.hasAnchors) {
        final last = _lastLiveColorRefreshAt;
        if (last != null) {
          final elapsed = _liveColorClock.elapsed;
          final interval = const Duration(
            milliseconds: kViewerLiveColorRefreshIntervalMs,
          );
          if (elapsed - last < interval) {
            _liveColorRefreshPending = true;
            _forceFullColorRefresh = true;
            _dynamicColorsGloballyInvalid = true;
            _debugLiveColorDeferrals++;
            _scheduleLiveColorRefresh(interval - (elapsed - last));
            return;
          }
        }
      }
      // Camera moved to a new world position: anchors follow the new distance
      // distribution (EMA), the whole colour layer is explicitly invalidated
      // and ONE controlled full refresh recolours every display point.
      _sampleAndUpdateAnchors(n, camera, snap: false);
      _anchorCameraViewer = vm.Vector3.copy(camera);
      _anchorForwardViewer = poseForward == null
          ? null
          : vm.Vector3.copy(poseForward);
      _anchorGeneration++;
      _dynamicColorsGloballyInvalid = true;
      _fullDynamicColorPass(n, camera, useCameraDistance: true);
      return;
    }

    // Same camera position: anchors never depend on orientation, visibility,
    // selection or gesture LOD. A pose-update sample may keep settling the EMA
    // toward the SAME distance distribution at this C (existing v0.26 pose
    // convergence); if the anchor values are already converged (e.g. after a
    // snap) a rotation-only update leaves them BIT-identical and skips the
    // colour pass entirely. `_anchorGeneration` only advances when the anchor
    // values actually change.
    if (_poseSettleCandidate) {
      final oldNear = _cameraDistanceColors.near;
      final oldFar = _cameraDistanceColors.far;
      _sampleAndUpdateAnchors(n, camera, snap: false);
      final changed =
          _cameraDistanceColors.near != oldNear ||
          _cameraDistanceColors.far != oldFar;
      if (changed) {
        if (poseForward != null) {
          _anchorForwardViewer = vm.Vector3.copy(poseForward);
        }
        _anchorGeneration++;
        _dynamicColorsGloballyInvalid = true;
        // P2-3: for live device-follow, a stationary-but-still-streaming pose
        // keeps settling EMA anchors toward the SAME target; doing a full
        // colour pass on every such tick would re-stall the dynamic display.
        // Keep updating the anchor values (cheap full-display sample), mark
        // colours globally invalid, and coalesce the full pass to one cadence
        // tick (or a settle pass when the interval has already elapsed). Once
        // anchors converge, no further pass is scheduled. Non-live pose
        // convergence (e.g. post-origin first person / tests) keeps the
        // immediate EMA+full behaviour.
        if (_livePreview && poseCameraActive && _followActive) {
          _dynamicColorsGloballyInvalid = true;
          _liveColorRefreshPending = true;
          _forceFullColorRefresh = true;
          _debugLiveColorDeferrals++;
          final interval = const Duration(
            milliseconds: kViewerLiveColorRefreshIntervalMs,
          );
          final last = _lastLiveColorRefreshAt;
          final elapsed = _liveColorClock.elapsed;
          if (last != null && elapsed - last < interval) {
            _scheduleLiveColorRefresh(interval - (elapsed - last));
            return;
          }
          _liveColorRefreshPending = false;
          _fullDynamicColorPass(n, camera, useCameraDistance: true);
          return;
        }
        _fullDynamicColorPass(n, camera, useCameraDistance: true);
        return;
      }
      // Converged anchors: a pose orientation update does not touch them.
    }

    if (_forceFullColorRefresh) {
      _fullDynamicColorPass(n, camera, useCameraDistance: true);
      return;
    }
    // Rotation-only / chunk visibility / selection / gesture: anchors and the
    // colour buffer stay exactly as they are.
  }

  Future<void> _restoreSavedColorMode() async {
    final saved = await _colorPreference.load();
    if (_disposed || saved == null || _colorModeChosenByUser) return;
    // Only apply a saved choice over the untouched default; an explicit
    // constructor setting (tests / custom host) wins.
    if (_settings.colorMode != ViewerColorMode.distance) return;
    if (saved == _settings.colorMode) return;
    _settings = _settings.copyWith(colorMode: saved);
    _resetDynamicColorState();
    _rebuildColorLists();
    _refreshActive();
    _safeNotify(scene: true);
  }

  void _onCameraChanged() {
    // Orbit/pose camera moved (gesture, pinch, 适配, handoff): for dynamic
    // colour modes the distance from the camera position changed → rebuild the
    // colour buffer before the painter repaints. Static modes do nothing.
    // Plan is updated even during internal camera resets (the painter will
    // repaint from the camera); the transient colour pass is still suppressed
    // in batch resets (Phase 0.5) and the caller refreshes once afterwards.
    _updateRenderPlan();
    if (_suppressCameraColorRefresh) return;
    if (_usesDynamicColors) _refreshDynamicColors();
  }

  // ---------------------------------------------------------------------------
  // v0.30 measurement 「漫游飞行」 6DoF camera
  // ---------------------------------------------------------------------------

  vm.Vector3 get _flyWorldUpViewer {
    final u = _devicePoseCamera?.up;
    if (u != null &&
        u.x.isFinite &&
        u.y.isFinite &&
        u.z.isFinite &&
        u.length2 > 1e-12) {
      return vm.Vector3.copy(u)..normalize();
    }
    return vm.Vector3(0, 1, 0);
  }

  /// Rotates [v] around a unit [axis] using Rodrigues' formula (right-handed).
  static vm.Vector3 _rotateAroundAxis(
    vm.Vector3 v,
    vm.Vector3 axis,
    double radians,
  ) {
    final c = math.cos(radians);
    final s = math.sin(radians);
    final dot = axis.dot(v);
    return v * c + axis.cross(v) * s + axis * (dot * (1.0 - c));
  }

  ViewerCameraPose _freeFlyPoseFromOrientation(vm.Vector3 position) {
    final forward = vm.Vector3.copy(_flyForward)..normalize();
    var right = forward.cross(_flyUp);
    if (right.length2 < 1e-12) {
      right = vm.Vector3(-1, 0, 0);
    } else {
      right.normalize();
    }
    var up = right.cross(forward);
    if (up.length2 < 1e-12) {
      up = vm.Vector3.copy(_flyUp);
    } else {
      up.normalize();
    }
    return ViewerCameraPose(
      position: vm.Vector3.copy(position),
      forward: forward,
      up: up,
      right: right,
      timestamp: 0,
    );
  }

  void _applyFreeFlyPose() {
    final pose = _freeFlyPoseFromOrientation(_flyStartPosition);
    _freeFlyPose = pose;
    _pivotCenter = pose.position;
    _rebuildSceneBounds();
    _updateRenderPlan();
    _refreshDynamicColors();
    _safeNotify(scene: true);
  }

  /// Enters the measurement free-fly camera from the current view (orbit eye or
  /// the current first-person pose). Saves the previous camera so
  /// [endFreeFly] restores it exactly. Returns false when there is no data /
  /// layout yet.
  bool beginFreeFly() {
    if (_disposed || _displayPoints.isEmpty) return false;
    if (_freeFlyPose != null) return true;
    if (_viewerSize.width <= 0 || _viewerSize.height <= 0) return false;

    // Current forward/up/position for the starting pose.
    vm.Vector3 startPos;
    vm.Vector3 startForward;
    if (poseCameraActive) {
      final fp = firstPersonCameraPose;
      if (fp == null) return false;
      startPos = vm.Vector3.copy(fp.position);
      startForward = vm.Vector3.copy(fp.forward);
    } else {
      startPos = vm.Vector3.copy(cameraWorldPositionViewer);
      startForward = _pivotCenter - startPos;
      if (startForward.length2 < 1e-9) {
        startForward = vm.Vector3(0, 0, 1);
      } else {
        startForward.normalize();
      }
    }
    if (!startForward.x.isFinite ||
        !startForward.y.isFinite ||
        !startForward.z.isFinite) {
      startForward = vm.Vector3(0, 0, 1);
    }
    startForward.normalize();
    _flyStartPosition = startPos;
    final worldUp = _flyWorldUpViewer;
    var startUp = worldUp - startForward * startForward.dot(worldUp);
    if (startUp.length2 < 1e-12) {
      final fallbackUp = vm.Vector3(0, 0, -1);
      startUp = fallbackUp - startForward * startForward.dot(fallbackUp);
    }
    startUp.normalize();
    _flyForward = vm.Vector3.copy(startForward);
    _flyUp = vm.Vector3.copy(startUp);
    _freeFlyEntryPosition = vm.Vector3.copy(startPos);
    _flyEntryForward = vm.Vector3.copy(_flyForward);
    _flyEntryUp = vm.Vector3.copy(_flyUp);

    // Save previous camera/follow state.
    _flySavedFollowEnabled = _followEnabled;
    _flySavedFollowSource = _followSource;
    _flySavedPivot = vm.Vector3.copy(_pivotCenter);
    _flySavedRotationX = _camera.rotationX;
    _flySavedRotationY = _camera.rotationY;
    _flySavedRotationZ = _camera.rotationZ;
    _flySavedUserScale = _camera.userScale;
    _flySavedTranslation = _camera.translation;
    _flySavedPerspective = _firstPersonPerspective;

    // World bounds for soft movement limits (absolute viewer coords).
    var minX = double.infinity, minY = double.infinity, minZ = double.infinity;
    var maxX = -double.infinity,
        maxY = -double.infinity,
        maxZ = -double.infinity;
    for (final p in _displayPoints) {
      final v = p.position;
      if (v.x < minX) minX = v.x;
      if (v.y < minY) minY = v.y;
      if (v.z < minZ) minZ = v.z;
      if (v.x > maxX) maxX = v.x;
      if (v.y > maxY) maxY = v.y;
      if (v.z > maxZ) maxZ = v.z;
    }
    if (!minX.isFinite || !maxX.isFinite) {
      minX = startPos.x - 2;
      maxX = startPos.x + 2;
      minY = startPos.y - 2;
      maxY = startPos.y + 2;
      minZ = startPos.z - 2;
      maxZ = startPos.z + 2;
    }
    _flyWorldBounds = vm.Aabb3.minMax(
      vm.Vector3(
        math.min(minX, startPos.x) - 1.5,
        math.min(minY, startPos.y) - 1.5,
        math.min(minZ, startPos.z) - 1.5,
      ),
      vm.Vector3(
        math.max(maxX, startPos.x) + 1.5,
        math.max(maxY, startPos.y) + 1.5,
        math.max(maxZ, startPos.z) + 1.5,
      ),
    );

    // Fly owns the pose camera; keep follow state saved/off for bounds/colour.
    _followSource = null;
    _firstPersonPerspective = true;
    _ensureDynamicColorsFullRefresh();
    _applyFreeFlyPose();
    return true;
  }

  /// Adds a look delta in degrees (positive yaw turns left in viewer axes;
  /// callers pass `-drag.dx` for natural FPS "drag right → look right").
  void freeFlyLookBy(double deltaYawDeg, double deltaPitchDeg) {
    if (_freeFlyPose == null || _disposed) return;
    if (!deltaYawDeg.isFinite || !deltaPitchDeg.isFinite) return;
    // v0.59: no pitch clamp. Yaw rotates around world up; pitch rotates around
    // the current local right axis. Both forward and up rotate together, so a
    // drag can pass straight up/down and continue through a full 360° without
    // the former ±85° stop or the spherical-pole right-vector flip.
    final worldUp = _flyWorldUpViewer;
    final yawAxis = worldUp.length2 > 1e-12
        ? (vm.Vector3.copy(worldUp)..normalize())
        : vm.Vector3(0, 1, 0);
    if (deltaYawDeg != 0) {
      final yawRad = deltaYawDeg * math.pi / 180.0;
      _flyForward = _rotateAroundAxis(_flyForward, yawAxis, yawRad);
      _flyUp = _rotateAroundAxis(_flyUp, yawAxis, yawRad);
    }
    var right = _flyForward.cross(_flyUp);
    if (right.length2 > 1e-12) {
      right.normalize();
      if (deltaPitchDeg != 0) {
        final pitchRad = deltaPitchDeg * math.pi / 180.0;
        _flyForward = _rotateAroundAxis(_flyForward, right, pitchRad);
        _flyUp = _rotateAroundAxis(_flyUp, right, pitchRad);
      }
      // Keep an orthonormal frame after repeated large looks.
      right = _flyForward.cross(_flyUp);
      if (right.length2 > 1e-12) {
        right.normalize();
        final correctedUp = right.cross(_flyForward);
        if (correctedUp.length2 > 1e-12) {
          _flyForward.normalize();
          _flyUp = correctedUp..normalize();
        }
      }
    }
    _applyFreeFlyPose();
  }

  /// Moves the free-fly camera by metres in camera/world axes:
  /// [forward] along the view direction (includes pitch), [strafe] along the
  /// horizontal camera right, [up] along world up. Position is softly clamped
  /// to the point-cloud bounds + 1.5 m margin so the user cannot get lost.
  void freeFlyMoveBy({double forward = 0, double strafe = 0, double up = 0}) {
    if (_freeFlyPose == null || _disposed) return;
    if (!forward.isFinite || !strafe.isFinite || !up.isFinite) return;
    final pose = _freeFlyPose!;
    final worldUp = _flyWorldUpViewer;
    final pos =
        pose.position +
        pose.forward * forward +
        pose.right * strafe +
        worldUp * up;
    final b = _flyWorldBounds;
    if (b != null) {
      pos.x = pos.x.clamp(b.min.x, b.max.x).toDouble();
      pos.y = pos.y.clamp(b.min.y, b.max.y).toDouble();
      pos.z = pos.z.clamp(b.min.z, b.max.z).toDouble();
    }
    _flyStartPosition = pos;
    _applyFreeFlyPose();
  }

  /// Returns to the fly starting pose (the view when the mode was entered).
  void freeFlyResetView() {
    if (_freeFlyPose == null || _disposed) return;
    _flyStartPosition = vm.Vector3.copy(_freeFlyEntryPosition);
    _flyForward = vm.Vector3.copy(_flyEntryForward);
    _flyUp = vm.Vector3.copy(_flyEntryUp);
    _applyFreeFlyPose();
  }

  // Entry pose snapshot for 复位视角 (separate from the live position).
  vm.Vector3 _freeFlyEntryPosition = vm.Vector3.zero();

  /// Restores the camera that existed before [beginFreeFly] (orbit or device
  /// first-person) and refreshes bounds / colours / render plan.
  void endFreeFly() {
    if (_freeFlyPose == null || _disposed) return;
    _freeFlyPose = null;
    _firstPersonPerspective = _flySavedPerspective;
    _followEnabled = _flySavedFollowEnabled;
    _followSource = _flySavedFollowSource;
    _pivotCenter = vm.Vector3.copy(_flySavedPivot);
    _withCameraColorRefreshSuppressed(() {
      _camera.update(
        rotationX: _flySavedRotationX,
        rotationY: _flySavedRotationY,
        rotationZ: _flySavedRotationZ,
        userScale: _flySavedUserScale,
        translation: _flySavedTranslation,
      );
    });
    _rebuildSceneBounds();
    _ensureDynamicColorsFullRefresh();
    _refreshActive();
    _safeNotify(scene: true);
  }

  /// First-person projection matrix (0.26). Vertices arrive relative to the
  /// effective camera anchor (`-pivot`; anchor = world origin for origin-
  /// first-person, or the current device position for live follow).
  ///
  /// Uses [FirstPersonCameraProjection]: true perspective with vertical FOV
  /// (default 65°), focal derived from the viewport height, userScale zoom and
  /// near/far NDC depth. [perspective] false gives the orthographic first-person
  /// option with the same focal framing. Returns null unless first-person is
  /// active and the viewport is known — callers then use the original orbit /
  /// Euler matrix unchanged.
  ///
  /// This is standard frustum projection: points behind the camera / outside
  /// near..far or the viewport are clipped by the projection (never removed
  /// from the data, display set, active render list or colour buffer).
  vm.Matrix4? buildFirstPersonCameraMatrix() {
    if (!poseCameraActive) return null;
    final pose = firstPersonCameraPose;
    if (pose == null) return null;
    if (_viewerSize.width <= 0 || _viewerSize.height <= 0) return null;
    return FirstPersonCameraProjection.buildMatrix(
      pose: pose,
      viewport: _viewerSize,
      perspective: _firstPersonPerspective,
      config: _firstPersonConfig,
      userScale: _camera.userScale,
      baseUserScale: kViewerDefaultUserScale,
    );
  }

  /// Backwards-compatible alias for [buildFirstPersonCameraMatrix] (0.25 name).
  vm.Matrix4? buildPoseCameraMatrix() => buildFirstPersonCameraMatrix();

  /// Leaves the first-person camera for the existing manual free orbit: same
  /// viewing direction (Euler handoff), pivot = current camera anchor (origin
  /// for post-origin, current device position for live), whole-map bounds and
  /// the default orbit zoom. Subsequent drags rotate this orbit around the
  /// anchor. There is no ortho/perspective scale match (first-person uses FOV
  /// perspective), so the free view is framed as a whole-map overview.
  void _handoffPoseToOrbit(ViewerCameraPose anchorPose) {
    final euler = orbitEulerFromCameraPose(anchorPose);
    _withCameraColorRefreshSuppressed(() {
      _camera.update(
        rotationX: euler.rotationX,
        rotationY: euler.rotationY,
        rotationZ: euler.rotationZ,
        translation: Offset.zero,
        userScale: kViewerDefaultUserScale,
      );
    });
    _pivotCenter = anchorPose.position;
    // followEnabled is already false here → _followActive false → global bounds
    // around the camera anchor; _followSource is kept for live return.
    _rebuildSceneBounds();
    _ensureDynamicColorsFullRefresh();
    _refreshActive();
  }

  void _exitPoseFollowForGesture() {
    if (!poseCameraActive) return;
    final fp = firstPersonCameraPose;
    if (fp == null) return;
    _followEnabled = false;
    _handoffPoseToOrbit(fp);
    onFollowEnabledChanged?.call(false);
    _safeNotify(scene: true);
  }

  /// Runs an internal camera mutation without letting [_onCameraChanged] do a
  /// transient dynamic-colour pass; the caller must refresh once afterwards
  /// (Phase 0.5). The camera still notifies the painter as usual.
  void _withCameraColorRefreshSuppressed(void Function() update) {
    final previous = _suppressCameraColorRefresh;
    _suppressCameraColorRefresh = true;
    try {
      update();
    } finally {
      _suppressCameraColorRefresh = previous;
    }
  }

  void _applyDefaultCamera() {
    _withCameraColorRefreshSuppressed(() {
      _camera.update(
        rotationX: kViewerInitialRotationX,
        rotationY: kViewerInitialRotationY,
        rotationZ: kViewerInitialRotationZ,
        translation: Offset.zero,
        userScale: kViewerDefaultUserScale,
      );
    });
  }

  void _clearSelectionState() {
    _selectedIndices = null;
    _selectedMask = null;
    _selectionPolygons = <List<Offset>>[];
    _selectionRefine = false;
    _selectionNeedsReapply = false;
  }

  void _rebuildSceneBounds() {
    // Pose-follow mode: a fixed local window around the current pose,
    // independent of how large the accumulated map has grown. At 3.0× zoom the
    // short-side visible radius = range (1 / 5 / 10 m); the local rendered
    // sphere and the reference ring use the same radius.
    if (_followActive) {
      final extent = _followRange.sceneHalfExtent;
      _sceneBounds = vm.Aabb3.minMax(
        vm.Vector3(-extent, -extent, -extent),
        vm.Vector3(extent, extent, extent),
      );
      return;
    }
    if (_displayPoints.isEmpty) {
      _sceneBounds = vm.Aabb3.minMax(
        vm.Vector3(-1, -1, -1),
        vm.Vector3(1, 1, 1),
      );
      return;
    }

    var maxX = 0.0;
    var maxY = 0.0;
    var maxZ = 0.0;
    for (final point in _displayPoints) {
      final dx = (point.position.x - _pivotCenter.x).abs();
      final dy = (point.position.y - _pivotCenter.y).abs();
      final dz = (point.position.z - _pivotCenter.z).abs();
      if (dx > maxX) maxX = dx;
      if (dy > maxY) maxY = dy;
      if (dz > maxZ) maxZ = dz;
    }
    maxX = math.max(maxX, 0.5);
    maxY = math.max(maxY, 0.5);
    maxZ = math.max(maxZ, 0.5);
    _sceneBounds = vm.Aabb3.minMax(
      vm.Vector3(-maxX, -maxY, -maxZ),
      vm.Vector3(maxX, maxY, maxZ),
    );
  }

  double _axisLength() {
    // While following, keep the axes proportional to the local range: 0.8 ×
    // range metres → always ~432 px on the 2400×1080 canvas (ring radius =
    // range → 540 px), so the 1 m indoor view does not get a giant axis that
    // shoots far outside the local sphere.
    if (_followActive) return followRangeMeters * 0.8;
    final spanX = _sceneBounds.max.x - _sceneBounds.min.x;
    final spanY = _sceneBounds.max.y - _sceneBounds.min.y;
    final spanZ = _sceneBounds.max.z - _sceneBounds.min.z;
    final span = math.max(spanX, math.max(spanY, spanZ));
    // Capture's clamp(span * 0.08, 0.5, 4.0) is only a few pixels for a typical
    // 40+ m cloud, so the axes were effectively invisible on device. Use a
    // larger, still bounded length and draw the axes / pivot on top of the
    // cloud (flat draw path paints figures in list order).
    return math.max(1.5, math.min(14.0, span * 0.16));
  }

  /// Builds the ditredi figures: the active points first, then (when
  /// `showAxes`) Capture's RGB axes + amber pivot marker on top, all translated
  /// by `-pivot`. All active points are always included (0.25: no local cull;
  /// only the existing voxel display density and the temporary gesture LOD
  /// shape `_activePoints`).
  List<Model3D> buildFigures() {
    if (_displayPoints.isEmpty) return <Model3D>[];

    final center = _pivotCenter;
    final plan = _renderScheduler.plan;
    final chunked = plan.usesChunkPath && _chunkManager.chunks.isNotEmpty;
    final Model3D cloud;
    if (chunked) {
      // Phase 1: only the plan's visible chunks are iterated; `points` stays
      // the full aligned base list (not copied) and colours come from the full
      // display-indexed buffer (or each base point's static colour).
      if (_usesDynamicColors) {
        // P2 visual smoothing (fade-in reveal / fade-out overlay / colour
        // interpolation) is LIVE-ONLY: static PCD browsing and post-viewer
        // keep immediate switching (no timers, Phase 1/2 exact vertices).
        final liveSmoothing = _livePreview;
        var outgoing = null as List<int>?;
        var outAlphas = null as List<double>?;
        int Function(int, int)? modulator;
        if (liveSmoothing) {
          final now = _visualNowMs();
          _syncVisualTransitions(plan, now);
          if (_fadeOutIndices.isNotEmpty) {
            outgoing = List<int>.of(_fadeOutIndices);
            outAlphas = List<double>.of(_fadeOutAlphas);
          }
          modulator = (index, base) =>
              _modulateSubmittedColor(index, base, now);
        }
        cloud = ChunkedPointCloud3D(
          points: _basePoints,
          chunks: _chunkManager.chunks,
          plan: plan,
          colorProvider: () => _dynamicColorBuffer,
          selectedMask: _selectedMask,
          onVisiblePointCount: _recordVisiblePointCount,
          colorModulator: modulator,
          outgoingIndices: outgoing,
          outgoingAlphas: outAlphas,
        );
      } else {
        cloud = ChunkedGroupCloud3D(
          points: _basePoints,
          chunks: _chunkManager.chunks,
          plan: plan,
          selectedMask: _selectedMask,
          onVisiblePointCount: _recordVisiblePointCount,
        );
      }
    } else {
      _lastVisiblePointCount = null;
      cloud = _usesDynamicColors
          ? (DynamicPointCloud3D(
                  points: _activePoints,
                  colorProvider: () => _dynamicColorBuffer,
                )
                as Model3D)
          : (Group3D(_activePoints) as Model3D);
    }
    final figures = <Model3D>[cloud];
    final surfaceMesh = _surfaceMesh;
    if (surfaceMesh != null) figures.add(surfaceMesh);
    if (_settings.showTrajectory && _trajectory.length >= 2) {
      // Trajectory overlay (the original PointTrail algorithm showed a path).
      // Warm gold polyline + a brighter marker at the newest pose; drawn under
      // the axes/pivot so it does not hide orientation cues. 0.25: the full
      // trajectory is always drawn — the 0.24 local truncation was removed.
      const pathColor = Color(0xFFFFB300);
      for (var i = 1; i < _trajectory.length; i++) {
        figures.add(
          Line3D(
            vm.Vector3.copy(_trajectory[i - 1]),
            vm.Vector3.copy(_trajectory[i]),
            color: pathColor,
            width: 2.6,
          ),
        );
      }
      figures.add(
        Point3D(
          vm.Vector3.copy(_trajectory.last),
          color: const Color(0xFFFFE082),
          width: 5.0,
        ),
      );
    }
    if (_settings.showAxes) {
      final axisLength = _axisLength();
      figures.addAll(<Model3D>[
        Line3D(
          vm.Vector3(center.x, center.y, center.z),
          vm.Vector3(center.x + axisLength, center.y, center.z),
          color: Colors.red,
          width: 1.8,
        ),
        Line3D(
          vm.Vector3(center.x, center.y, center.z),
          vm.Vector3(center.x, center.y + axisLength, center.z),
          color: Colors.green,
          width: 1.8,
        ),
        Line3D(
          vm.Vector3(center.x, center.y, center.z),
          vm.Vector3(center.x, center.y, center.z + axisLength),
          color: Colors.blue,
          width: 1.8,
        ),
        Point3D(
          vm.Vector3(center.x, center.y, center.z),
          color: Colors.amber,
          width: 4.0,
        ),
      ]);
    }

    final pivotTranslation = vm.Matrix4.translationValues(
      -_pivotCenter.x,
      -_pivotCenter.y,
      -_pivotCenter.z,
    );
    return figures
        .map((figure) => TransformModifier3D(figure, pivotTranslation))
        .toList(growable: false);
  }

  // --- polygon drawing -------------------------------------------------------

  Offset _clampToViewport(Offset point) {
    final width = _viewerSize.width;
    final height = _viewerSize.height;
    if (width <= 0 || height <= 0) return point;
    return Offset(point.dx.clamp(0.0, width), point.dy.clamp(0.0, height));
  }

  void _startSelection(Offset localPoint) {
    final start = _clampToViewport(localPoint);
    _isSelectingRegion = true;
    _selectionPathPoints = <Offset>[start];
    _safeNotify();
  }

  void _updateSelection(Offset localPoint) {
    if (!_isSelectingRegion || _selectionPathPoints.isEmpty) return;
    final next = _clampToViewport(localPoint);
    final last = _selectionPathPoints.last;
    if ((next - last).distance < 2.0) return;
    _selectionPathPoints = <Offset>[..._selectionPathPoints, next];
    _safeNotify();
  }

  void _finishSelection() {
    if (!ViewerPerfProbe.enabled) {
      _finishSelectionImpl();
      return;
    }
    final sw = Stopwatch()..start();
    _finishSelectionImpl();
    ViewerPerfProbe.event(
      'selection_finish',
      sw.elapsedMicroseconds,
      fields: <String, Object>{
        'selected': _selectedIndices?.length ?? -1,
        'display': _displayPoints.length,
      },
    );
  }

  void _finishSelectionImpl() {
    // Abort drawing without touching any previously completed selection.
    void abort({required String message}) {
      _selectionModeEnabled = false;
      _isSelectingRegion = false;
      _selectionPathPoints = <Offset>[];
      _selectionRefine = false;
      _refreshActive();
      _safeNotify(scene: true);
      _emit(message);
    }

    if (!_isSelectingRegion || _selectionPathPoints.length < 3) {
      abort(message: '绘制点过少，请重新绘制闭环选区');
      return;
    }

    final polygon = _closedPolygon(_selectionPathPoints);
    final bounds = _polygonBounds(polygon);
    _isSelectingRegion = false;
    _selectionPathPoints = <Offset>[];

    if (bounds.width < 4 || bounds.height < 4) {
      abort(message: '选区范围过小，请重新绘制闭环');
      return;
    }

    final refine = _selectionRefine;
    final baseIndices = refine
        ? (_selectedIndices ?? const <int>[])
        : const <int>[];
    final hits = _computeSelectionIndices(polygon);
    if (hits == null) {
      abort(message: '选区失败，请重试');
      return;
    }

    // v0.35: repeated selection narrows the existing selection:
    //   first loop  → selected = hits(loop)
    //   refine loop → selected = previous selected ∩ hits(loop)
    // While drawing, the previous selection stayed visible; on success only
    // the intersection is shown. An empty intersection keeps the previous
    // selection (and reports 未选中新点) instead of wiping the filter.
    Set<int>? next;
    if (refine) {
      final hitSet = hits.toSet();
      next = baseIndices.where(hitSet.contains).toSet();
      if (next.isEmpty) {
        _selectionModeEnabled = false;
        _selectionRefine = false;
        _refreshActive();
        _safeNotify(scene: true);
        _emit('选区内没有新点');
        return;
      }
    }
    final merged = (next ?? hits.toSet()).toList()..sort();
    if (refine) {
      _selectionPolygons = <List<Offset>>[
        ..._selectionPolygons,
        List<Offset>.unmodifiable(polygon),
      ];
    } else {
      _selectionPolygons = <List<Offset>>[List<Offset>.unmodifiable(polygon)];
    }
    _selectedIndices = merged;
    _selectionRefine = false;
    _syncSelectedMask();
    _selectionModeEnabled = false;
    _selectionNeedsReapply = false;
    _refreshActive();
    _safeNotify(scene: true);
    _emit('选区完成：显示 ${merged.length} / ${_displayPoints.length} 个点');
  }

  List<Offset> _closedPolygon(List<Offset> points) {
    if (points.isEmpty) return <Offset>[];
    final first = points.first;
    final last = points.last;
    if ((first - last).distance < 1.0) return points;
    return <Offset>[...points, first];
  }

  Rect _polygonBounds(List<Offset> polygon) {
    var left = double.infinity;
    var right = double.negativeInfinity;
    var top = double.infinity;
    var bottom = double.negativeInfinity;
    for (final p in polygon) {
      if (p.dx < left) left = p.dx;
      if (p.dx > right) right = p.dx;
      if (p.dy < top) top = p.dy;
      if (p.dy > bottom) bottom = p.dy;
    }
    return Rect.fromLTRB(left, top, right, bottom);
  }

  List<int>? _computeSelectionIndices(List<Offset> polygon) {
    if (!ViewerPerfProbe.enabled) return _computeSelectionIndicesImpl(polygon);
    final sw = Stopwatch()..start();
    final result = _computeSelectionIndicesImpl(polygon);
    ViewerPerfProbe.event(
      'selection_indices',
      sw.elapsedMicroseconds,
      fields: <String, Object>{
        'selected': result?.length ?? -1,
        'display': _displayPoints.length,
      },
    );
    return result;
  }

  /// Same even-odd ray-cast as [_isPointInsidePolygon], but takes raw doubles
  /// so selection does not allocate an Offset per tested point.
  bool _isXYInsidePolygon(double x, double y, List<Offset> polygon) {
    var inside = false;
    for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
      final pi = polygon[i];
      final pj = polygon[j];
      final intersect =
          ((pi.dy > y) != (pj.dy > y)) &&
          (x <
              (pj.dx - pi.dx) *
                      (y - pi.dy) /
                      ((pj.dy - pi.dy).abs() < 1e-9 ? 1e-9 : (pj.dy - pi.dy)) +
                  pi.dx);
      if (intersect) inside = !inside;
    }
    return inside;
  }

  List<int>? _computeSelectionIndicesImpl(List<Offset> polygon) {
    final matrix = _buildProjectionMatrix();
    if (matrix == null || _displayPoints.isEmpty || polygon.length < 3) {
      return null;
    }
    final bounds = _polygonBounds(polygon);
    final selected = <int>[];
    final points = _displayPoints;
    final poseActive = poseCameraActive;
    final fp = poseActive ? firstPersonCameraPose : null;
    final forward = fp?.forward;
    final near = _firstPersonConfig.sanitizedNear;
    final far = _firstPersonConfig.sanitizedFar;
    final halfW = _viewerSize.width / 2;
    final halfH = _viewerSize.height / 2;
    final left = bounds.left;
    final right = bounds.right;
    final top = bounds.top;
    final bottom = bounds.bottom;
    for (var i = 0; i < points.length; i++) {
      if (!_projectToScreenFast(
        points[i].position,
        matrix,
        halfW: halfW,
        halfH: halfH,
        poseActive: poseActive,
        forward: forward,
        near: near,
        far: far,
      )) {
        continue;
      }
      final x = _projScreenX;
      final y = _projScreenY;
      if (x < left || x > right || y < top || y > bottom) continue;
      if (!_isXYInsidePolygon(x, y, polygon)) continue;
      selected.add(i);
    }
    return selected;
  }

  /// Predicts the `modelScale` ditredi will compute for the current bounds and
  /// applies the stored polygon straight away so a live update keeps the
  /// selection without a one-frame flash of the full cloud. Returns `false`
  /// when no projection is possible yet (the viewer's post-frame hook retries).
  /// Intersection of all completed region polygons, or null when projection
  /// is not possible yet (viewer post-frame hook retries via
  /// [reapplySelectionIfNeeded]). First loop → its hits; each further loop
  /// narrows to points inside ALL loops.
  List<int>? _computeIntersectionSelectionIndices(List<List<Offset>> polygons) {
    Set<int>? result;
    for (final polygon in polygons) {
      if (polygon.length < 3) continue;
      final hits = _computeSelectionIndices(polygon);
      if (hits == null) return null;
      if (result == null) {
        result = hits.toSet();
      } else {
        final hitSet = hits.toSet();
        result = result.where(hitSet.contains).toSet();
      }
    }
    return (result ?? <int>{}).toList()..sort();
  }

  bool _reapplySelectionWithPredictedScale(List<List<Offset>> polygons) {
    if (_viewerSize.width <= 0 || _viewerSize.height <= 0) return false;
    final spreadX = _sceneBounds.max.x - _sceneBounds.min.x;
    final spreadY = _sceneBounds.max.y - _sceneBounds.min.y;
    final spreadZ = _sceneBounds.max.z - _sceneBounds.min.z;
    final maxSpread = math.max(spreadX, math.max(spreadY, spreadZ));
    if (maxSpread <= 0) return false;
    _camera.modelScale = 1 / maxSpread;
    final indices = _computeIntersectionSelectionIndices(polygons);
    if (indices == null) return false;
    _selectedIndices = indices;
    _syncSelectedMask();
    _selectionNeedsReapply = false;
    return true;
  }

  vm.Matrix4? _buildProjectionMatrix() {
    if (_viewerSize.width <= 0 || _viewerSize.height <= 0) return null;
    final firstPersonMatrix = buildFirstPersonCameraMatrix();
    if (firstPersonMatrix != null) return firstPersonMatrix;

    // Phase 1: shared with PointCloudScenePainter / ViewerFrustum so picking,
    // selection, drawing and culling use exactly the same orbit matrix and the
    // same painter-derived modelScale/viewScale.
    prepareViewerCameraScale(
      _camera,
      _sceneBounds,
      viewportWidth: _viewerSize.width,
      viewportHeight: _viewerSize.height,
    );
    return composeOrbitViewMatrix(
      _camera,
      _sceneBounds,
      perspective: _perspective,
    );
  }

  /// P2-4 scratch projection state (reused; no per-point Vector3/Offset/
  /// _ProjectedPoint allocations in picking & polygon selection).
  final vm.Vector3 _projScratch = vm.Vector3.zero();
  double _projScreenX = 0;
  double _projScreenY = 0;
  double _projDepth = 0;

  /// Allocation-free equivalent of [_projectToScreenWithMatrix]'s math:
  /// world − pivot → matrix.perspectiveTransform; first-person near/far check
  /// uses the same camera-depth formula as before (forward · (world − pivot)).
  /// Result goes to [_projScreenX]/[_projScreenY]/[_projDepth]. Bit-for-bit the
  /// same operations/order as the legacy helper (tests compare against an
  /// independent reference implementation).
  bool _projectToScreenFast(
    vm.Vector3 worldPoint,
    vm.Matrix4 matrix, {
    required double halfW,
    required double halfH,
    required bool poseActive,
    required vm.Vector3? forward,
    required double near,
    required double far,
  }) {
    final projected = _projScratch..setFrom(worldPoint);
    projected.sub(_pivotCenter);
    matrix.perspectiveTransform(projected);
    if (poseActive && forward != null) {
      final dx = worldPoint.x - _pivotCenter.x;
      final dy = worldPoint.y - _pivotCenter.y;
      final dz = worldPoint.z - _pivotCenter.z;
      final depth = forward.x * dx + forward.y * dy + forward.z * dz;
      if (!depth.isFinite || depth < near - 1e-6 || depth > far + 1e-6) {
        return false;
      }
    }
    _projScreenX = projected.x + halfW;
    _projScreenY = projected.y + halfH;
    _projDepth = projected.z;
    return true;
  }

  _ProjectedPoint? _projectToScreenWithMatrix(
    vm.Vector3 worldPoint,
    vm.Matrix4 matrix,
  ) {
    if (_viewerSize.width <= 0 || _viewerSize.height <= 0) return null;
    final poseActive = poseCameraActive;
    final fp = poseActive ? firstPersonCameraPose : null;
    if (!_projectToScreenFast(
      worldPoint,
      matrix,
      halfW: _viewerSize.width / 2,
      halfH: _viewerSize.height / 2,
      poseActive: poseActive,
      forward: fp?.forward,
      near: _firstPersonConfig.sanitizedNear,
      far: _firstPersonConfig.sanitizedFar,
    )) {
      return null;
    }
    return _ProjectedPoint(
      offset: Offset(_projScreenX, _projScreenY),
      depth: _projDepth,
    );
  }

  /// Projects a viewer-space point (x, z, -y of the PCD source) to the current
  /// viewer canvas. Returns `null` before the first paint / without data.
  Offset? projectToScreen(vm.Vector3 viewerPoint) {
    final matrix = _buildProjectionMatrix();
    if (matrix == null) return null;
    return _projectToScreenWithMatrix(viewerPoint, matrix)?.offset;
  }

  /// Projects a point in **PCD source coordinates** (metres) to the current
  /// viewer canvas. Used by measurement overlays (which store/render source
  /// coordinates, not viewer axes). Returns null without data / before layout.
  Offset? projectSourceToScreen(vm.Vector3 sourcePoint) =>
      projectToScreen(sourceToViewer(sourcePoint));

  /// Source-space centre of the nearest displayed point to [localPosition]
  /// (same 30px pick radius / sampling as double-tap pivot). Used by the
  /// movable section plane, without changing the camera pivot or selection.
  vm.Vector3? pickDisplayPointSourceAt(Offset localPosition) {
    final picked = _findNearestPoint(localPosition);
    return picked == null ? null : viewerToSource(picked);
  }

  /// Camera ray through an arbitrary canvas [screenPoint] in **source/PCD world
  /// coordinates**. Unlike the raw camera-rig getters, this inverts the actual
  /// projection matrix, so free-orbit pan/translation moves the ray through the
  /// visible crosshair instead of leaving it aimed at the old pivot/axis origin.
  ///
  /// First-person/free-fly keep their real camera position as the ray origin;
  /// orbit uses a point behind the projected depth origin along the same ray so
  /// every visible point in front of it still has positive ray parameter t.
  /// Returns null before layout/data (or if the projection is singular).
  ({vm.Vector3 originSource, vm.Vector3 directionSource})?
  cameraRayThroughScreen(Offset screenPoint) {
    if (_viewerSize.width <= 0 || _viewerSize.height <= 0) return null;
    final matrix = _buildProjectionMatrix();
    if (matrix == null) return null;
    final inverse = vm.Matrix4.copy(matrix);
    final det = inverse.invert();
    if (!det.isFinite || det.abs() < 1e-15) return null;
    final centeredX = screenPoint.dx - _viewerSize.width / 2;
    final centeredY = screenPoint.dy - _viewerSize.height / 2;
    final p0 = _unprojectViewerPoint(inverse, centeredX, centeredY, 0.0);
    final p1 = _unprojectViewerPoint(inverse, centeredX, centeredY, 1.0);
    if (p0 == null || p1 == null) return null;
    final directionViewer = p1 - p0;
    if (!_finiteVec(directionViewer) || directionViewer.length2 < 1e-18) {
      return null;
    }
    directionViewer.normalize();
    final vm.Vector3 originViewer;
    if (poseCameraActive) {
      originViewer = cameraWorldPositionViewer;
    } else {
      final orbitDistance = (cameraWorldPositionViewer - _pivotCenter).length;
      originViewer = p0 - directionViewer * math.max(orbitDistance, 3.0);
    }
    final originSource = viewerToSource(originViewer);
    final directionSource = viewerToSource(directionViewer)..normalize();
    if (!_finiteVec(originSource) ||
        !_finiteVec(directionSource) ||
        directionSource.length2 < 1e-18) {
      return null;
    }
    return (originSource: originSource, directionSource: directionSource);
  }

  vm.Vector3? _unprojectViewerPoint(
    vm.Matrix4 inverse,
    double x,
    double y,
    double z,
  ) {
    final homogeneous = inverse.transformed(vm.Vector4(x, y, z, 1.0));
    if (!homogeneous.w.isFinite || homogeneous.w.abs() < 1e-12) return null;
    final q = vm.Vector3(
      homogeneous.x / homogeneous.w,
      homogeneous.y / homogeneous.w,
      homogeneous.z / homogeneous.w,
    );
    if (!_finiteVec(q)) return null;
    return q..add(_pivotCenter);
  }

  /// World "up" (opposite gravity) in **PCD source coordinates**. Prefers the
  /// trajectory device pose's gravity-derived up; falls back to the SLAM source
  /// world convention +Z when no pose/gravity is available. Used by measurement
  /// to split a segment into horizontal / vertical components.
  vm.Vector3 get upSource {
    final upViewer = _devicePoseCamera?.up;
    if (upViewer != null &&
        upViewer.x.isFinite &&
        upViewer.y.isFinite &&
        upViewer.z.isFinite &&
        upViewer.length2 > 1e-12) {
      final source = viewerToSource(upViewer)..normalize();
      if (source.x.isFinite && source.y.isFinite && source.z.isFinite) {
        return source;
      }
    }
    return vm.Vector3(0, 0, 1);
  }

  /// Full-display crosshair candidates for measurement selection (v0.30).
  ///
  /// * Searches **all display points** (independent of render LOD / submitted
  ///   budget / Focus / polygon-selection filtering); never uses the 120k
  ///   `_findNearestPoint` sampling stride.
  /// * Candidates lie within [radius] screen pixels of [center] (the canvas
  ///   centre for the measurement crosshair). Points behind the camera / outside
  ///   the first-person near..far range are skipped by the shared projection.
  /// * Ordering: points inside a tight inner radius (min(6 px, 0.4×radius)) come
  ///   first, nearest depth first (prefer the visible surface under the
  ///   crosshair); remaining candidates are ordered by screen distance, then
  ///   depth. The caller can cycle through this list ("换一个").
  /// * [maxCandidates] caps the returned list (1–24). Empty list = no point
  ///   under/near the crosshair; the UI shows a no-candidate hint and never
  ///   silently picks a far point.
  /// * Read-only; does not mutate controller state or selection.
  List<ViewerPickCandidate> pickCandidatesAt(
    Offset center, {
    double radius = 16.0,
    int maxCandidates = 12,
  }) {
    if (_displayPoints.isEmpty ||
        _viewerSize.width <= 0 ||
        _viewerSize.height <= 0) {
      return const <ViewerPickCandidate>[];
    }
    final r = radius.isFinite ? radius.clamp(1.0, 200.0).toDouble() : 16.0;
    final cap = maxCandidates.clamp(1, 24);
    final out = _collectPickScratch(center, r: r, stride: 1);
    out.sort((a, b) {
      if (a.inner != b.inner) return a.inner ? -1 : 1;
      if (a.inner) {
        final d = a.depth.compareTo(b.depth);
        if (d != 0) return d;
        return a.screenDistance.compareTo(b.screenDistance);
      }
      final sd = a.screenDistance.compareTo(b.screenDistance);
      if (sd != 0) return sd;
      return a.depth.compareTo(b.depth);
    });
    final count = math.min(cap, out.length);
    return <ViewerPickCandidate>[
      for (var i = 0; i < count; i++)
        ViewerPickCandidate(
          displayIndex: out[i].displayIndex,
          sourcePosition: viewerToSource(out[i].viewerPosition),
          screenPosition: Offset(out[i].screenX, out[i].screenY),
          screenDistance: out[i].screenDistance,
          depth: out[i].depth,
        ),
    ];
  }

  /// v0.40 phase-2 raw candidate pool for depth layering / local clustering
  /// (NOT wired into the v0.38 UI confirm path yet; existing
  /// [pickCandidatesAt] is unchanged).
  ///
  /// Shares the exact per-point projection/mask/pose-clip/source-conversion
  /// path with [pickCandidatesAt] via [_collectPickScratch], but:
  /// * returns up to [maxCandidates] (default 512, hard cap 4096), so the raw
  ///   pool is never pre-truncated to the legacy 12 before grouping;
  /// * no inner-radius depth-first ordering: deterministic order is screen
  ///   distance ascending, then legacy depth, then display index (the grouping
  ///   service re-orders by its own camera-space depth);
  /// * enforces a scan budget [maxScanPoints] (default 500000): when the full
  ///   display set is larger, it scans a deterministic stride of display
  ///   indices (`ceil(n / budget)`); the original display set is never mutated.
  ///
  /// Candidates keep the existing [ViewerPickCandidate] fields; `depth` remains
  /// the legacy NDC/orbit depth and is NOT used as metric depth. Phase-2
  /// camera-space depth (metres) comes from `CameraDepthAxis` built from
  /// [cameraWorldPositionSource] + [cameraForwardSource].
  List<ViewerPickCandidate> collectPickCandidatesAt(
    Offset center, {
    double radius = 16.0,
    int maxCandidates = 512,
    int maxScanPoints = 500000,
  }) {
    if (_displayPoints.isEmpty ||
        _viewerSize.width <= 0 ||
        _viewerSize.height <= 0) {
      return const <ViewerPickCandidate>[];
    }
    final r = radius.isFinite ? radius.clamp(1.0, 200.0).toDouble() : 16.0;
    final cap = maxCandidates.clamp(1, 4096);
    final budget = maxScanPoints.clamp(1, 10000000);
    final n = _displayPoints.length;
    final stride = n > budget ? (n / budget).ceil() : 1;
    final out = _collectPickScratch(center, r: r, stride: stride);
    out.sort((a, b) {
      var c = a.screenDistance.compareTo(b.screenDistance);
      if (c != 0) return c;
      c = a.depth.compareTo(b.depth);
      if (c != 0) return c;
      return a.displayIndex.compareTo(b.displayIndex);
    });
    final count = math.min(cap, out.length);
    return <ViewerPickCandidate>[
      for (var i = 0; i < count; i++)
        ViewerPickCandidate(
          displayIndex: out[i].displayIndex,
          sourcePosition: viewerToSource(out[i].viewerPosition),
          screenPosition: Offset(out[i].screenX, out[i].screenY),
          screenDistance: out[i].screenDistance,
          depth: out[i].depth,
        ),
    ];
  }

  /// Shared candidate collection used by both [pickCandidatesAt] (legacy
  /// ordering/cap unchanged) and [collectPickCandidatesAt] (phase-2 pool).
  /// Preserves: full-display scan (not render LOD), selection `_selectedMask`
  /// filter, pose/first-person near..far clipping, and source conversion at
  /// the call sites. [stride] > 1 samples display indices for scan budgets;
  /// the legacy path always uses stride 1.
  List<_PickCandidateScratch> _collectPickScratch(
    Offset center, {
    required double r,
    required int stride,
  }) {
    final matrix = _buildProjectionMatrix();
    if (matrix == null) return <_PickCandidateScratch>[];
    final r2 = r * r;
    final inner = math.min(6.0, r * 0.4);
    final points = _displayPoints;
    // v0.33: an active free-selection filter restricts crosshair candidates and
    // tap-to-pick to points inside the selected region (data/display stay full).
    final mask = _selectedMask;
    final poseActive = poseCameraActive;
    final fp = poseActive ? firstPersonCameraPose : null;
    final forward = fp?.forward;
    final near = _firstPersonConfig.sanitizedNear;
    final far = _firstPersonConfig.sanitizedFar;
    final halfW = _viewerSize.width / 2;
    final halfH = _viewerSize.height / 2;
    final out = <_PickCandidateScratch>[];
    for (var i = 0; i < points.length; i += stride) {
      if (mask != null && mask[i] == 0) continue;
      final p = points[i].position;
      if (!_projectToScreenFast(
        p,
        matrix,
        halfW: halfW,
        halfH: halfH,
        poseActive: poseActive,
        forward: forward,
        near: near,
        far: far,
      )) {
        continue;
      }
      final dx = _projScreenX - center.dx;
      final dy = _projScreenY - center.dy;
      final d2 = dx * dx + dy * dy;
      if (!d2.isFinite || d2 > r2) continue;
      out.add(
        _PickCandidateScratch(
          displayIndex: i,
          screenX: _projScreenX,
          screenY: _projScreenY,
          screenDistance: math.sqrt(d2),
          depth: _projDepth,
          inner: d2 <= inner * inner,
          viewerPosition: p,
        ),
      );
    }
    return out;
  }

  vm.Vector3? _findNearestPoint(Offset tapPosition) {
    if (!ViewerPerfProbe.enabled) return _findNearestPointImpl(tapPosition);
    final sw = Stopwatch()..start();
    final hit = _findNearestPointImpl(tapPosition);
    ViewerPerfProbe.event(
      'pick_nearest',
      sw.elapsedMicroseconds,
      fields: <String, Object>{
        'hit': hit != null ? 1 : 0,
        'display': _displayPoints.length,
      },
    );
    return hit;
  }

  vm.Vector3? _findNearestPointImpl(Offset tapPosition) {
    if (_displayPoints.isEmpty ||
        _viewerSize.width <= 0 ||
        _viewerSize.height <= 0) {
      return null;
    }
    final matrix = _buildProjectionMatrix();
    if (matrix == null) return null;

    final points = _displayPoints;
    final stride = math.max(1, (points.length / kViewerPickPointBudget).ceil());
    final radiusSquared = kViewerPickRadius * kViewerPickRadius;
    final tapX = tapPosition.dx;
    final tapY = tapPosition.dy;
    final poseActive = poseCameraActive;
    final fp = poseActive ? firstPersonCameraPose : null;
    final forward = fp?.forward;
    final near = _firstPersonConfig.sanitizedNear;
    final far = _firstPersonConfig.sanitizedFar;
    final halfW = _viewerSize.width / 2;
    final halfH = _viewerSize.height / 2;

    vm.Vector3? bestPoint;
    var bestDistanceSquared = double.infinity;
    var bestDepth = double.infinity;

    for (var i = 0; i < points.length; i += stride) {
      if (!_projectToScreenFast(
        points[i].position,
        matrix,
        halfW: halfW,
        halfH: halfH,
        poseActive: poseActive,
        forward: forward,
        near: near,
        far: far,
      )) {
        continue;
      }
      final dx = _projScreenX - tapX;
      final dy = _projScreenY - tapY;
      final distanceSquared = dx * dx + dy * dy;
      if (distanceSquared > radiusSquared) continue;
      if (distanceSquared < bestDistanceSquared ||
          (distanceSquared == bestDistanceSquared && _projDepth < bestDepth)) {
        bestDistanceSquared = distanceSquared;
        bestDepth = _projDepth;
        bestPoint = points[i].position;
      }
    }
    return bestPoint == null ? null : vm.Vector3.copy(bestPoint);
  }

  /// Phase 2 diagnostics/bench hooks (same implementation as focusAt pick /
  /// polygon selection computation; do not mutate controller state).
  vm.Vector3? debugPickPointAt(Offset tapPosition) =>
      _findNearestPoint(tapPosition);
  List<int>? debugSelectionIndicesForPolygon(List<Offset> polygon) =>
      _computeSelectionIndices(polygon);

  // ---------------------------------------------------------------------------
  // Messaging / lifecycle helpers
  // ---------------------------------------------------------------------------

  void _emit(String message) {
    _debugMessages.add(message);
    if (!_messages.isClosed) _messages.add(message);
  }

  void _safeNotify({bool scene = false}) {
    if (_disposed) return;
    if (scene) _sceneNotifier.notifyListeners();
    notifyListeners();
  }

  @override
  void dispose() {
    _cancelLiveStartupReveal();
    _stopProgressiveRevealTimer();
    _liveColorRefreshTimer?.cancel();
    _liveColorRefreshTimer = null;
    _visualSettleTimer?.cancel();
    _visualSettleTimer = null;
    _disposed = true;
    _loadSeq++;
    _interactionRestoreTimer?.cancel();
    _camera.removeListener(_onCameraChanged);
    _camera.dispose();
    _messages.close();
    _sceneNotifier.dispose();
    super.dispose();
  }
}

/// One full-display point candidate for the measurement crosshair magnet.
/// [sourcePosition] is in PCD source world coordinates (metres); [depth] is the
/// same projected depth key used by the existing nearest-point picker
/// (smaller = nearer camera).
bool _finiteVec(vm.Vector3 v) => v.x.isFinite && v.y.isFinite && v.z.isFinite;

class ViewerPickCandidate {
  const ViewerPickCandidate({
    required this.displayIndex,
    required this.sourcePosition,
    required this.screenPosition,
    required this.screenDistance,
    required this.depth,
  });

  final int displayIndex;
  final vm.Vector3 sourcePosition;
  final Offset screenPosition;
  final double screenDistance;
  final double depth;
}

class _PickCandidateScratch {
  const _PickCandidateScratch({
    required this.displayIndex,
    required this.screenX,
    required this.screenY,
    required this.screenDistance,
    required this.depth,
    required this.inner,
    required this.viewerPosition,
  });

  final int displayIndex;
  final double screenX;
  final double screenY;
  final double screenDistance;
  final double depth;
  final bool inner;
  final vm.Vector3 viewerPosition;
}

class _ProjectedPoint {
  const _ProjectedPoint({required this.offset, required this.depth});

  final Offset offset;
  final double depth;
}

/// Full-screen PCD viewer widget (embed the host overlays on top of it).
///
/// Opaque background from [PointCloudViewerController.settings]; renders the
/// Capture scene (axes + amber pivot + coloured points) through a **single
/// stable** [PointCloudScenePainter] owned by this State, plus the orange polygon
/// selection preview. [onTap] fires for a single tap on the map (the host uses
/// it to dismiss an open overlay); gestures are forwarded to the controller.
///
/// Why not stock `DiTreDi`? Its `build()` creates a new `CanvasModelPainter`
/// per rebuild, and that painter registers a permanent listener on the camera
/// (`_controller.addListener(...)`) that is never removed — with host status
/// polls, snapshots and selection toggles constantly rebuilding the page this
/// leaked a multi-megabyte painter per rebuild until the app OOM'd. Here the
/// painter is created once per State (`debugScenePainterCreations == 1`), gets
/// repainted through its `repaint` Listenable (scene changes + camera), and
/// only rebuilds its typed buffers when the vertex count changes.
class PointCloudViewer extends StatefulWidget {
  const PointCloudViewer({
    super.key,
    required this.controller,
    this.onTap,
    this.onTapPosition,
  });

  final PointCloudViewerController controller;

  /// Single-tap callback (host: close an open overlay). Null = taps ignored.
  final VoidCallback? onTap;

  /// Optional tap with local canvas position (measurement quick tap-to-pick).
  /// When set, double-tap pivot is disabled so the tap resolves immediately.
  final ValueChanged<Offset>? onTapPosition;

  @override
  State<PointCloudViewer> createState() => _PointCloudViewerState();
}

class _PointCloudViewerState extends State<PointCloudViewer> {
  late final PointCloudScenePainter _scenePainter;
  PointCloudViewerController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    final controller = widget.controller;
    // ONE painter for the lifetime of this State. Repaints come from
    // `sceneRepaint` (data / colour / widths / axes / pivot / selection /
    // interaction) and the camera's own gesture notifications. Host rebuilds
    // (status polls, metrics, overlay toggles) never recreate it, and there is
    // no manual addListener here — RenderCustomPaint attaches/detaches the
    // merged repaint listener itself.
    _scenePainter = PointCloudScenePainter(
      camera: controller.camera,
      config: controller.viewerConfig,
      figuresBuilder: controller.buildFigures,
      boundsBuilder: () => controller.sceneBounds,
      perspectiveBuilder: () => controller.perspective,
      matrixOverrideBuilder: () => controller.buildFirstPersonCameraMatrix(),
      depthClipBuilder: () => controller.poseCameraActive,
      repaint: Listenable.merge(<Listenable>[
        controller.sceneRepaint,
        controller.camera,
      ]),
    );
  }

  @override
  void didUpdateWidget(covariant PointCloudViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The host keeps the same viewer controller for the page's whole lifetime;
    // a new one must come with a new widget key (new State + new painter).
    assert(
      identical(widget.controller, oldWidget.controller),
      'PointCloudViewer.controller must stay stable for the State lifetime',
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        return Container(
          key: const ValueKey<String>('capture-viewer'),
          color: c.settings.background.color,
          child: LayoutBuilder(
            builder: (context, constraints) {
              // Assign only (no notification): safe during build. Needed by
              // Capture's double-tap pivot pick and polygon selection maths.
              c.updateViewerSize(constraints.biggest);
              if (c.selectionNeedsReapply) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  c.reapplySelectionIfNeeded();
                });
              }
              final selecting =
                  c.isSelectingRegion && c.selectionPathPoints.length > 1;
              return Semantics(
                container: true,
                label:
                    '点云视图：单指拖动旋转，双指平移缩放，双击设置旋转中心'
                    '${c.pivotPickMode ? '，当前请点击点云选择旋转中心' : ''}'
                    '${c.selectionModeEnabled ? '，当前处于自由选区模式' : ''}'
                    '${c.focusModeEnabled ? '，当前处于聚焦模式：轻点选择关注区域' : ''}',
                child: GestureDetector(
                  key: const ValueKey<String>('capture-viewer-canvas'),
                  behavior: HitTestBehavior.opaque,
                  // 0.25 Focus Mode: while enabled a single tap picks the focus
                  // neighbourhood at the tapped position (double-tap pivot is
                  // disabled then, so the tap resolves immediately). Otherwise
                  // keep the original host onTap behaviour.
                  onTapUp: (details) {
                    if (c.pivotPickMode) {
                      c.pickPivotAt(details.localPosition);
                    } else if (c.focusModeEnabled) {
                      c.focusAt(details.localPosition);
                    } else {
                      widget.onTapPosition?.call(details.localPosition);
                      widget.onTap?.call();
                    }
                  },
                  onDoubleTapDown:
                      // Disabled while selection drawing is active, while the
                      // host wants taps to dismiss an overlay (onTap != null),
                      // during Focus Mode, or while the device-pose camera owns
                      // the view. Without a double-tap recogniser single taps
                      // resolve immediately instead of waiting for the timeout.
                      (widget.onTap != null ||
                          widget.onTapPosition != null ||
                          c.selectionModeEnabled ||
                          c.isSelectingRegion ||
                          c.pivotPickMode ||
                          c.focusModeEnabled ||
                          c.poseCameraActive)
                      ? null
                      : (details) => c.pickPivotAt(details.localPosition),
                  onScaleStart: c.onScaleStart,
                  onScaleUpdate: c.onScaleUpdate,
                  onScaleEnd: c.onScaleEnd,
                  child: Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      // Same painter instance every build: RepaintBoundary +
                      // RenderCustomPaint keep the raster layer; repaints run
                      // only via the painter's repaint Listenable.
                      RepaintBoundary(
                        child: CustomPaint(
                          key: const ValueKey<String>('capture-scene'),
                          painter: _scenePainter,
                          child: const SizedBox.expand(),
                        ),
                      ),
                      if (selecting)
                        IgnorePointer(
                          child: CustomPaint(
                            key: const ValueKey<String>(
                              'capture-viewer-selection-path',
                            ),
                            painter: ViewerSelectionOverlayPainter(
                              points: c.selectionPathPoints,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}

/// Orange polygon preview shown while the user draws a free-form selection
/// (ported from Capture's `_SelectionOverlayPainter`).
class ViewerSelectionOverlayPainter extends CustomPainter {
  const ViewerSelectionOverlayPainter({required this.points});

  final List<Offset> points;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 1; i < points.length; i++) {
      path.lineTo(points[i].dx, points[i].dy);
    }
    final fill = Paint()
      ..style = PaintingStyle.fill
      ..color = Colors.orange.withValues(alpha: 0.16);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..color = Colors.orangeAccent
      ..strokeWidth = 1.5;

    if (points.length >= 3) {
      final closed = Path.from(path)..close();
      canvas.drawPath(closed, fill);
      canvas.drawPath(closed, stroke);
      return;
    }
    canvas.drawPath(path, stroke);
  }

  @override
  bool shouldRepaint(ViewerSelectionOverlayPainter oldDelegate) {
    if (oldDelegate.points.length != points.length) return true;
    for (var i = 0; i < points.length; i++) {
      if (oldDelegate.points[i] != points[i]) return true;
    }
    return false;
  }
}
