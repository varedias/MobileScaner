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
import 'package:flutter/material.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'scene_painter.dart';
import 'pcd_file_parser.dart';
import 'viewer_settings.dart';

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
/// 3.0×; the actual window is wider), the cyan reference ring has radius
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
  /// the radius of the local rendered sphere + reference ring.
  final double meters;

  /// Compact chip label, e.g. `室内 1m`.
  String get chipLabel => '$label ${meters.toStringAsFixed(0)}m';

  /// Fixed symmetric scene half-extent while following: 15 / 5 / 30 m, giving
  /// visible short-side radii of 5 / 5 / 10 m at 3.0× for 1 / 5 / 10 m.
  double get sceneHalfExtent => meters * kViewerDefaultUserScale;
}

/// Standard (5 m) follow range — kept for the 0.23 default/ring references.
const double kViewerFollowRangeMeters = 5.0;

/// Standard (5 m) follow scene half-extent (15 m at 3.0×).
const double kViewerFollowSceneHalfExtent =
    kViewerFollowRangeMeters * kViewerDefaultUserScale;

/// Number of segments of the follow reference ring drawn around the current
/// pose while following (cyan, semi-transparent; shown when axes are enabled).
const int kViewerFollowRingSegments = 40;

/// Smallest local render neighbourhood while following. The visible window at
/// 3.0× is ~2 × range tall (and wider horizontally), so culling literally at the
/// 室内 1 m ring radius left the indoor view almost empty (only the handful of
/// points within 1 m of the pose). Keep at least a 3.5 m local context sphere:
/// indoor still zooms to the 1 m ring/window but shows the nearby surfaces
/// around it; standard 5 m / outdoor 10 m are unaffected (their sphere is the
/// range itself).
const double kViewerFollowMinRenderRadiusMeters = 3.5;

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
  PointCloudViewerController({PcdFileParser? parser, ViewerSettings? settings})
    : _parser = parser ?? PcdFileParser(),
      _settings = settings ?? ViewerSettings.defaults {
    _camera = DiTreDiController(
      rotationX: kViewerInitialRotationX,
      rotationY: kViewerInitialRotationY,
      rotationZ: kViewerInitialRotationZ,
      userScale: kViewerDefaultUserScale,
      minUserScale: 0.05,
      maxUserScale: 260,
    );
  }

  final PcdFileParser _parser;
  ViewerSettings _settings;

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

  /// Cache for the local rendered subset while following (see
  /// [_renderPointsForPaint]); keyed by active list identity, pivot & range.
  List<Point3D>? _followPaintPoints;
  List<Point3D>? _followPaintSource;
  double _followPaintPivotX = double.nan;
  double _followPaintPivotY = double.nan;
  double _followPaintPivotZ = double.nan;
  double _followPaintRange = double.nan;

  /// ALL source points in PCD/world coordinates available for density sampling:
  /// every parsed point of a loaded PCD, or the cumulative registered points of
  /// the live preview stream. Old points are retained here for the whole task
  /// (density changes re-sample from this list; live appends never evict it).
  List<Point3D> _sourcePoints = <Point3D>[];

  /// Voxel keys currently represented in [_displayPoints] (one point per
  /// occupied voxel at the selected [ViewerSettings.density]).
  final Set<int> _activeVoxelKeys = <int>{};

  List<Point3D> _displayPoints = <Point3D>[];
  List<Point3D> _distancePoints = <Point3D>[];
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
  bool _selectionModeEnabled = false;
  bool _isSelectingRegion = false;
  bool _selectionNeedsReapply = false;
  List<Offset> _selectionPathPoints = <Offset>[];
  List<Offset>? _selectionPolygon;
  List<int>? _selectedIndices;

  double _scaleStartUserScale = 1.0;
  Offset _lastFocalPoint = Offset.zero;
  Timer? _interactionRestoreTimer;

  // ---------------------------------------------------------------------------
  // Streams / simple getters
  // ---------------------------------------------------------------------------

  /// Transient viewer messages (pivot picked/reset, selection state, defaults
  /// restored). The host shows them through its SnackBar helper.
  Stream<String> get messages => _messages.stream;

  ViewerSettings get settings => _settings;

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
  /// has been received. At default 3× zoom the visible short-side radius is
  /// [kViewerFollowRangeMeters] (≈5 m); pivot = current pose.
  bool get _followActive => _followEnabled && _followSource != null;
  bool get followActive => _followActive;

  /// Latest tracked pose from which the follow view is computed (world/PCD
  /// coordinates), or null before the first tracked pose / after [clear].
  vm.Vector3? get followPoseSource =>
      _followSource == null ? null : vm.Vector3.copy(_followSource!);

  /// Current follow range preset (室内 1m / 标准 5m / 室外 10m).
  ViewerFollowRange get followRange => _followRange;

  /// Selected follow range in metres (ring radius; 1 / 5 / 10). The rendered
  /// local sphere uses `max(followRangeMeters, 3.5 m)` (indoor keeps context).
  double get followRangeMeters => _followRange.meters;

  /// Projection mode: false = orthographic (default), true = perspective.
  bool get perspective => _perspective;

  /// Points sampled into the display set: one representative per occupied
  /// voxel at the selected [ViewerSettings.density]. Not a fixed point budget —
  /// it grows with the scanned area (old occupied voxels stay represented).
  int get displayPointCount => _displayPoints.length;

  /// Points actually painted in the current render pass: the display set, the
  /// selection subset when a polygon filter is active, downsampled while
  /// interacting, and — while following — culled to the local sphere of
  /// radius [followRangeMeters] around the current pose (the ring boundary).
  int get renderedPointCount => _renderPointsForPaint().length;

  /// Unmodifiable current render list (useful for tests / embedding). While
  /// following this is the local rendered subset; use [renderedPoints] only
  /// for painting diagnostics — [displayPointCount] / source counts stay full.
  List<Point3D> get renderedPoints =>
      List<Point3D>.unmodifiable(_renderPointsForPaint());

  int get selectedCount => _selectedIndices?.length ?? 0;
  bool get hasSelection => _selectedIndices != null;
  bool get isInteracting => _isInteracting;
  bool get selectionModeEnabled => _selectionModeEnabled;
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
    _previewSourceCount = 0;
    _sourcePoints = List<Point3D>.of(result.points, growable: true);
    _rebuildDensityView();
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
    if (!firstLoad && _selectionPolygon != null) {
      // Live update while a polygon filter is active: keep it applied to the
      // new snapshot (Capture selection filter survives live refreshes here).
      if (!_reapplySelectionWithPredictedScale(_selectionPolygon!)) {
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
    _previewSourceCount = 0;
    _sourcePoints = <Point3D>[];
    _activeVoxelKeys.clear();
    _trajectory.clear();
    _followSource = null;
    _displayPoints = <Point3D>[];
    _distancePoints = <Point3D>[];
    _heightPoints = <Point3D>[];
    _flatPoints = <Point3D>[];
    _activePoints = <Point3D>[];
    _minDistance = 0;
    _maxDistance = 0;
    _zMin = 0;
    _zMax = 0;
    _pivotCenter = vm.Vector3.zero();
    _sceneBounds = vm.Aabb3.minMax(vm.Vector3(-1, -1, -1), vm.Vector3(1, 1, 1));
    _interactionRestoreTimer?.cancel();
    _interactionRestoreTimer = null;
    _isInteracting = false;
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
    _loadSeq++;
    _livePreview = true;
    _result = null;
    _lastError = null;
    _isLoading = false;
    _previewSourceCount = 0;
    _sourcePoints = <Point3D>[];
    _activeVoxelKeys.clear();
    _displayPoints = <Point3D>[];
    _activePoints = <Point3D>[];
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
        _loadSeq++;
        _result = null;
        _isLoading = false;
        _previewSourceCount = _sourcePoints.length;
        _rebuildDensityView();
      }
    }
    final width = _settings.pointWidth;
    final cell = _settings.density.voxelMeters;
    final data = ByteData.sublistView(bytes);
    final added = <Point3D>[];
    for (var i = 0; i < n; i++) {
      final o = i * 16;
      final x = data.getFloat32(o, Endian.little);
      final y = data.getFloat32(o + 4, Endian.little);
      final z = data.getFloat32(o + 8, Endian.little);
      if (!x.isFinite || !y.isFinite || !z.isFinite) continue;
      final source = vm.Vector3(x, y, z);
      _sourcePoints.add(Point3D(source, width: width, color: null));
      if (_activeVoxelKeys.add(_voxelKey(x, y, z, cell))) {
        added.add(Point3D(_toViewerAxes(source), color: null, width: width));
      }
    }
    _previewSourceCount = math.max(totalPoints, _sourcePoints.length);
    if (added.isNotEmpty) {
      _displayPoints = <Point3D>[..._displayPoints, ...added];
      _rebuildColorLists();
      _rebuildSceneBounds();
      _refreshActive();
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
    _pivotCenter = (enabled && _followSource != null)
        ? _toViewerAxes(_followSource!)
        : vm.Vector3.zero();
    _rebuildSceneBounds();
    _refreshActive();
    _safeNotify(scene: true);
  }

  /// Feeds the latest tracked pose (SLAM world/PCD coordinates: x, y, z metres)
  /// from the host. The pose is stored even while follow is off, so turning
  /// follow on later immediately centres on the newest pose. While following,
  /// each changed pose moves the pivot/scene centre to the new pose; the local
  /// 5 m window and the user's rotation / pinch-zoom are preserved.
  void updateLivePose(vm.Vector3 sourcePose) {
    if (_disposed) return;
    if (!sourcePose.x.isFinite ||
        !sourcePose.y.isFinite ||
        !sourcePose.z.isFinite) {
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

  /// Switches the follow range mode (室内 1m / 标准 5m / 室外 10m). When a
  /// pose is being followed, the camera returns to Capture's default view and
  /// the pivot stays on the current pose: visible short-side radius and the
  /// local rendered sphere/ring become exactly the chosen range (1 / 5 / 10 m
  /// at 3.0×). When follow is OFF the choice is stored for the next ON.
  void setFollowRange(ViewerFollowRange range) {
    if (_disposed || range == _followRange) return;
    _followRange = range;
    if (_followActive) {
      _applyDefaultCamera();
      _pivotCenter = _toViewerAxes(_followSource!);
      _rebuildSceneBounds();
      _refreshActive();
      _safeNotify(scene: true);
    }
  }

  // ---------------------------------------------------------------------------
  // Settings
  // ---------------------------------------------------------------------------

  /// Toggles **[透视投影]**: false (default) = orthographic projection, where
  /// parallel edges stay parallel and near/far surfaces do not converge —
  /// clearer boundaries while modelling. true = Capture's old perspective
  /// projection. Selection/pivot picking use the same projection.
  void setPerspective(bool enabled) {
    if (_disposed || enabled == _perspective) return;
    _perspective = enabled;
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
    _settings = _settings.copyWith(colorMode: mode);
    // v0.24: only the active colour list is kept built; rebuild for the new mode.
    _rebuildColorLists();
    _refreshActive();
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
    if (density == _settings.density) return;
    _settings = _settings.copyWith(density: density);
    _rebuildDensityView();
    _rebuildSceneBounds();
    if (_selectionPolygon != null) {
      if (!_reapplySelectionWithPredictedScale(_selectionPolygon!)) {
        _selectedIndices = null;
        _selectionNeedsReapply = true;
      }
    }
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

  /// Capture defaults: point width 1.2, distance colouring, pure black
  /// background, axes on, trajectory visible, highest (超密 0.08 m) voxel
  /// density, **orthographic** projection, selection off. Rebuilds the display
  /// from the retained source cloud; camera/pivot/follow range stay as they are.
  Future<void> restoreDefaults() async {
    _settings = ViewerSettings.defaults;
    _perspective = false;
    _clearSelectionState();
    _selectionModeEnabled = false;
    _isSelectingRegion = false;
    _selectionPathPoints = <Offset>[];
    _rebuildDensityView();
    _rebuildSceneBounds();
    _refreshActive();
    _safeNotify(scene: true);
    _emit('已恢复默认显示设置');
  }

  // ---------------------------------------------------------------------------
  // Viewer commands (wired to the right rail / settings overlay)
  // ---------------------------------------------------------------------------

  /// 适配: reset the camera to Capture's initial view and move the pivot back
  /// to the origin (cancels an in-progress polygon drawing). Silent.
  void resetView() {
    _interactionRestoreTimer?.cancel();
    _interactionRestoreTimer = null;
    _isInteracting = false;
    _isSelectingRegion = false;
    _selectionPathPoints = <Offset>[];
    _applyDefaultCamera();
    // 适配 respects the current view mode: in pose-follow mode re-centre on the
    // latest pose at the local ≈5 m scale; otherwise return to the global view.
    _pivotCenter = _followActive
        ? _toViewerAxes(_followSource!)
        : vm.Vector3.zero();
    _rebuildSceneBounds();
    _refreshActive();
    _safeNotify(scene: true);
  }

  /// Move the rotation pivot back to the origin and announce it.
  void resetPivot() {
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
    _selectionModeEnabled = !_selectionModeEnabled;
    _isSelectingRegion = false;
    _selectionPathPoints = <Offset>[];
    _safeNotify();
    _emit(_selectionModeEnabled ? '自由选区已开启：单指绘制闭环后自动筛选' : '已退出选区模式');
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
  }

  void onScaleStart(ScaleStartDetails details) {
    if (_selectionModeEnabled && details.pointerCount == 1) {
      _startSelection(details.localFocalPoint);
      return;
    }
    _enterInteractionMode();
    _scaleStartUserScale = _camera.userScale;
    _lastFocalPoint = details.localFocalPoint;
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
    _scheduleInteractionRestore();
  }

  /// Double-tap: pick the nearest display point to [localPosition] as pivot.
  void pickPivotAt(Offset localPosition) {
    final picked = _findNearestPoint(localPosition);
    if (picked == null) {
      _emit('未命中点，请双击更靠近点云区域的位置');
      return;
    }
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

  /// Re-applies a pending polygon selection after the viewer has painted with
  /// fresh bounds (fallback when the predicted projection was unavailable).
  void reapplySelectionIfNeeded() {
    if (_disposed || !_selectionNeedsReapply) return;
    final polygon = _selectionPolygon;
    if (polygon == null || polygon.length < 3 || !hasData) {
      _selectionNeedsReapply = false;
      return;
    }
    final indices = _computeSelectionIndices(polygon);
    if (indices == null) return;
    _selectionNeedsReapply = false;
    _selectedIndices = indices;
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
    _displayPoints = display;
    _rebuildColorLists();
  }

  void _rebuildColorLists() {
    final count = _displayPoints.length;
    if (count == 0) {
      _distancePoints = <Point3D>[];
      _heightPoints = <Point3D>[];
      _flatPoints = <Point3D>[];
      _minDistance = 0;
      _maxDistance = 0;
      _zMin = 0;
      _zMax = 0;
      return;
    }

    final width = _settings.pointWidth;
    final distances = List<double>.filled(count, 0);
    var minDistance = double.infinity;
    var maxDistance = 0.0;
    var zMin = double.infinity;
    var zMax = double.negativeInfinity;
    for (var i = 0; i < count; i++) {
      final p = _displayPoints[i].position;
      final d = p.length;
      distances[i] = d;
      if (d < minDistance) minDistance = d;
      if (d > maxDistance) maxDistance = d;
      if (p.y < zMin) zMin = p.y;
      if (p.y > zMax) zMax = p.y;
    }
    final dSpan = (maxDistance - minDistance).abs() < 1e-9
        ? 1.0
        : (maxDistance - minDistance);
    final zSpan = (zMax - zMin).abs() < 1e-9 ? 1.0 : (zMax - zMin);

    // v0.24: build only the colour list for the ACTIVE colour mode. With the
    // default 超密 density the display set is ~3× the old 标准 size; building
    // all three colour variants on every 10 Hz preview append tripled the
    // per-chunk object churn for lists that were not even painted. Switching
    // colour mode rebuilds the (single) needed list in setColorMode.
    switch (_settings.colorMode) {
      case ViewerColorMode.distance:
        _distancePoints = List<Point3D>.generate(count, (i) {
          final source = _displayPoints[i];
          final ratio = ((distances[i] - minDistance) / dSpan).clamp(0.0, 1.0);
          return Point3D(
            vm.Vector3.copy(source.position),
            width: width,
            color: viewerDistanceColor(ratio),
          );
        }, growable: false);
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
        _distancePoints = <Point3D>[];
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
        _distancePoints = <Point3D>[];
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
        return _distancePoints;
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
    if (_isInteracting && list.length > kViewerInteractionPointLimit) {
      return _downsamplePoints(list, maxPoints: kViewerInteractionPointLimit);
    }
    return list;
  }

  void _refreshActive() {
    _activePoints = _currentRenderPoints();
  }

  void _enterInteractionMode() {
    _interactionRestoreTimer?.cancel();
    if (_isInteracting) return;
    _isInteracting = true;
    _refreshActive();
    _safeNotify(scene: true);
  }

  void _scheduleInteractionRestore() {
    _interactionRestoreTimer?.cancel();
    _interactionRestoreTimer = Timer(kViewerInteractionRestoreDelay, () {
      if (_disposed || !_isInteracting) return;
      _isInteracting = false;
      _refreshActive();
      _safeNotify(scene: true);
    });
  }

  void _applyDefaultCamera() {
    _camera.update(
      rotationX: kViewerInitialRotationX,
      rotationY: kViewerInitialRotationY,
      rotationZ: kViewerInitialRotationZ,
      translation: Offset.zero,
      userScale: kViewerDefaultUserScale,
    );
  }

  void _clearSelectionState() {
    _selectedIndices = null;
    _selectionPolygon = null;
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
  /// by `-pivot`.
  /// Active points to actually paint. While following, only points inside the
  /// local sphere around the current pose are rendered — radius
  /// `max(followRangeMeters, kViewerFollowMinRenderRadiusMeters)` — so far /
  /// overlapping surfaces no longer show through the near ones (clearer
  /// boundaries) and close-up rendering stays light. Standard 5 m / outdoor
  /// 10 m use their range as the sphere; indoor 1 m keeps a 3.5 m context
  /// sphere because the 1 m window shows ~2 m half-height (culling at exactly
  /// 1 m left the view almost empty). The full display/source sets are
  /// untouched; follow OFF (全局) renders every active point. Cached until the
  /// active list, pivot or selected range changes.
  List<Point3D> _renderPointsForPaint() {
    if (!_followActive || _activePoints.isEmpty) return _activePoints;
    final range = followRangeMeters;
    final pivot = _pivotCenter;
    if (!identical(_followPaintSource, _activePoints) ||
        _followPaintPivotX != pivot.x ||
        _followPaintPivotY != pivot.y ||
        _followPaintPivotZ != pivot.z ||
        _followPaintRange != range) {
      final cullRadius = math.max(range, kViewerFollowMinRenderRadiusMeters);
      final r2 = cullRadius * cullRadius * 1.0001;
      final culled = <Point3D>[];
      for (final point in _activePoints) {
        final pos = point.position;
        final dx = pos.x - pivot.x;
        final dy = pos.y - pivot.y;
        final dz = pos.z - pivot.z;
        if (dx * dx + dy * dy + dz * dz <= r2) culled.add(point);
      }
      _followPaintSource = _activePoints;
      _followPaintPoints = culled;
      _followPaintPivotX = pivot.x;
      _followPaintPivotY = pivot.y;
      _followPaintPivotZ = pivot.z;
      _followPaintRange = range;
    }
    return _followPaintPoints!;
  }

  List<Model3D> buildFigures() {
    if (_displayPoints.isEmpty) return <Model3D>[];

    final renderPoints = _renderPointsForPaint();
    final center = _pivotCenter;
    final figures = <Model3D>[Group3D(renderPoints)];
    if (_followActive && _settings.showAxes) {
      // Reference ring around the current pose (viewer horizontal plane: x / z;
      // y = pose height). Its radius is the current follow range (室内 1 m /
      // 标准 5 m / 室外 10 m) — the boundary of the local rendered sphere.
      // Drawn under the trajectory/axes and tied to the 坐标轴 switch.
      const ringColor = Color(0x6600E5FF);
      final radius = followRangeMeters;
      const segments = kViewerFollowRingSegments;
      for (var i = 0; i < segments; i++) {
        final a0 = i * 2 * math.pi / segments;
        final a1 = (i + 1) * 2 * math.pi / segments;
        figures.add(
          Line3D(
            vm.Vector3(
              center.x + math.cos(a0) * radius,
              center.y,
              center.z + math.sin(a0) * radius,
            ),
            vm.Vector3(
              center.x + math.cos(a1) * radius,
              center.y,
              center.z + math.sin(a1) * radius,
            ),
            color: ringColor,
            width: 1.4,
          ),
        );
      }
    }
    if (_settings.showTrajectory && _trajectory.length >= 2) {
      // Trajectory overlay (the original PointTrail algorithm showed a path).
      // Warm gold polyline + a brighter marker at the newest pose; drawn under
      // the axes/pivot so it does not hide orientation cues.
      // While following, only local path segments (within ~1.15 × range of the
      // current pose) are drawn: the far history would otherwise cross the
      // tight indoor window as long distracting lines. Global shows the full
      // trajectory; the newest-pose marker is always drawn.
      const pathColor = Color(0xFFFFB300);
      final localPathCutoff = _followActive ? followRangeMeters * 1.15 : null;
      for (var i = 1; i < _trajectory.length; i++) {
        if (localPathCutoff != null) {
          final da = (_trajectory[i - 1] - center).length;
          final db = (_trajectory[i] - center).length;
          if (da > localPathCutoff && db > localPathCutoff) continue;
        }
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
    if (!_isSelectingRegion || _selectionPathPoints.length < 3) {
      _selectionModeEnabled = false;
      _isSelectingRegion = false;
      _selectionPathPoints = <Offset>[];
      _safeNotify();
      _emit('绘制点过少，请重新绘制闭环选区');
      return;
    }

    final polygon = _closedPolygon(_selectionPathPoints);
    final bounds = _polygonBounds(polygon);
    _isSelectingRegion = false;
    _selectionPathPoints = <Offset>[];

    if (bounds.width < 4 || bounds.height < 4) {
      _selectionModeEnabled = false;
      _safeNotify();
      _emit('选区范围过小，请重新绘制闭环');
      return;
    }

    final indices = _computeSelectionIndices(polygon);
    if (indices == null) {
      _safeNotify();
      return;
    }

    _selectionPolygon = List<Offset>.unmodifiable(polygon);
    _selectedIndices = indices;
    _selectionModeEnabled = false;
    _selectionNeedsReapply = false;
    _refreshActive();
    _safeNotify(scene: true);
    _emit(
      indices.isEmpty
          ? '闭环选区内没有点，已进入筛选结果视图'
          : '选区完成：显示 ${indices.length} / ${_displayPoints.length} 个点',
    );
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

  bool _isPointInsidePolygon(Offset point, List<Offset> polygon) {
    var inside = false;
    for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
      final pi = polygon[i];
      final pj = polygon[j];
      final intersect =
          ((pi.dy > point.dy) != (pj.dy > point.dy)) &&
          (point.dx <
              (pj.dx - pi.dx) *
                      (point.dy - pi.dy) /
                      ((pj.dy - pi.dy).abs() < 1e-9 ? 1e-9 : (pj.dy - pi.dy)) +
                  pi.dx);
      if (intersect) inside = !inside;
    }
    return inside;
  }

  List<int>? _computeSelectionIndices(List<Offset> polygon) {
    final matrix = _buildProjectionMatrix();
    if (matrix == null || _displayPoints.isEmpty || polygon.length < 3) {
      return null;
    }
    final bounds = _polygonBounds(polygon);
    final selected = <int>[];
    for (var i = 0; i < _displayPoints.length; i++) {
      final projected = _projectToScreenWithMatrix(
        _displayPoints[i].position,
        matrix,
      );
      if (projected == null) continue;
      if (!bounds.contains(projected.offset)) continue;
      if (!_isPointInsidePolygon(projected.offset, polygon)) continue;
      selected.add(i);
    }
    return selected;
  }

  /// Predicts the `modelScale` ditredi will compute for the current bounds and
  /// applies the stored polygon straight away so a live update keeps the
  /// selection without a one-frame flash of the full cloud. Returns `false`
  /// when no projection is possible yet (the viewer's post-frame hook retries).
  bool _reapplySelectionWithPredictedScale(List<Offset> polygon) {
    if (_viewerSize.width <= 0 || _viewerSize.height <= 0) return false;
    final spreadX = _sceneBounds.max.x - _sceneBounds.min.x;
    final spreadY = _sceneBounds.max.y - _sceneBounds.min.y;
    final spreadZ = _sceneBounds.max.z - _sceneBounds.min.z;
    final maxSpread = math.max(spreadX, math.max(spreadY, spreadZ));
    if (maxSpread <= 0) return false;
    _camera.modelScale = 1 / maxSpread;
    final indices = _computeSelectionIndices(polygon);
    if (indices == null) return false;
    _selectedIndices = indices;
    _selectionNeedsReapply = false;
    return true;
  }

  vm.Matrix4? _buildProjectionMatrix() {
    if (_viewerSize.width <= 0 || _viewerSize.height <= 0) return null;

    final matrix = vm.Matrix4.identity();
    if (_perspective) {
      matrix.setEntry(3, 2, -0.001);
    }

    final scale = _camera.scale;
    final center = _sceneBounds.center;
    final rx = _camera.rotationX * (math.pi / 180.0);
    final ry = _camera.rotationY * (math.pi / 180.0);
    final rz = _camera.rotationZ * (math.pi / 180.0);

    matrix
      ..translateByDouble(
        _camera.translation.dx,
        _camera.translation.dy,
        0.0,
        1.0,
      )
      ..translateByDouble(
        -center.x * scale,
        center.y * scale,
        center.z * scale,
        1.0,
      )
      ..scaleByDouble(scale, -scale, -scale, 1.0)
      ..translateByDouble(center.x, center.y, center.z, 1.0)
      ..rotateX(rx)
      ..rotateY(ry)
      ..rotateZ(rz)
      ..translateByDouble(-center.x, -center.y, -center.z, 1.0);

    return matrix;
  }

  _ProjectedPoint? _projectToScreenWithMatrix(
    vm.Vector3 worldPoint,
    vm.Matrix4 matrix,
  ) {
    if (_viewerSize.width <= 0 || _viewerSize.height <= 0) return null;
    final projected = vm.Vector3.copy(worldPoint)..sub(_pivotCenter);
    matrix.perspectiveTransform(projected);
    return _ProjectedPoint(
      offset: Offset(
        projected.x + _viewerSize.width / 2,
        projected.y + _viewerSize.height / 2,
      ),
      depth: projected.z,
    );
  }

  /// Projects a viewer-space point (x, z, -y of the PCD source) to the current
  /// viewer canvas. Returns `null` before the first paint / without data.
  Offset? projectToScreen(vm.Vector3 viewerPoint) {
    final matrix = _buildProjectionMatrix();
    if (matrix == null) return null;
    return _projectToScreenWithMatrix(viewerPoint, matrix)?.offset;
  }

  vm.Vector3? _findNearestPoint(Offset tapPosition) {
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

    vm.Vector3? bestPoint;
    var bestDistanceSquared = double.infinity;
    var bestDepth = double.infinity;

    for (var i = 0; i < points.length; i += stride) {
      final projected = _projectToScreenWithMatrix(points[i].position, matrix);
      if (projected == null) continue;
      final dx = projected.offset.dx - tapPosition.dx;
      final dy = projected.offset.dy - tapPosition.dy;
      final distanceSquared = dx * dx + dy * dy;
      if (distanceSquared > radiusSquared) continue;
      if (distanceSquared < bestDistanceSquared ||
          (distanceSquared == bestDistanceSquared &&
              projected.depth < bestDepth)) {
        bestDistanceSquared = distanceSquared;
        bestDepth = projected.depth;
        bestPoint = points[i].position;
      }
    }
    return bestPoint == null ? null : vm.Vector3.copy(bestPoint);
  }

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
    _disposed = true;
    _loadSeq++;
    _interactionRestoreTimer?.cancel();
    _camera.dispose();
    _messages.close();
    _sceneNotifier.dispose();
    super.dispose();
  }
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
  const PointCloudViewer({super.key, required this.controller, this.onTap});

  final PointCloudViewerController controller;

  /// Single-tap callback (host: close an open overlay). Null = taps ignored.
  final VoidCallback? onTap;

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
                    '${c.selectionModeEnabled ? '，当前处于自由选区模式' : ''}',
                child: GestureDetector(
                  key: const ValueKey<String>('capture-viewer-canvas'),
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onTap,
                  onDoubleTapDown:
                      // Disabled while selection drawing is active, or while the
                      // host wants taps to dismiss an overlay (onTap != null).
                      // Without a double-tap recogniser host taps resolve
                      // immediately instead of waiting for Flutter's timeout.
                      (widget.onTap != null ||
                          c.selectionModeEnabled ||
                          c.isSelectingRegion)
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
