import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../../core/formatters.dart';
import '../../files/recorded_file.dart' show fileNameOf;
import '../../measure/g1_geometry.dart';
import '../../measure/measure_geometry.dart';
import '../../measure/measurement_models.dart';
import '../../measure/pick_features.dart';
import '../../picking/picking.dart';
import '../../viewer/first_person_camera.dart';
import '../../viewer/pcd_file_parser.dart';
import '../../viewer/point_cloud_viewer.dart';
import '../../viewer/trajectory.dart';
import '../../viewer/viewer_pose.dart';
import '../files/capture_style.dart';
import '../map_tools_panel.dart';
import '../viewer_analysis_bar.dart';
import '../viewer_settings_page.dart';
import '../widgets/overlay_panel.dart';
import 'pcd_measure_widgets.dart';
import 'pcd_pick_aux_views.dart';

/// 回看页可打开的浮窗：`显示`（显示设置）与 `工具`（地图工具）。
/// 同一时间只开一个；两者都非模态、右侧停靠。
enum _ViewerPanel { display, mapTools }

/// 建图成果（`.pcd`）的查看页（Capture 浅色外壳 + 黑色点云画布）。
///
/// 两种显示模式（默认**窗口模式**）：
///  * **窗口模式**：白色顶栏（返回 + 文件名）、白色 `数据概览` 卡片
///    （`原始: N · 显示: M`，点按展开：渲染 / 大小 / 格式 / 旋转中心 /
///    着色 / 轨迹），下方黑色画布；
///  * **全屏模式**：隐藏顶栏与数据概览，黑色 [PointCloudViewer] 铺满整个
///    屏幕，右下工具保持可见；`全屏` ↔ `退出全屏` 切换，系统返回键先退出
///    全屏（不弹页面），再返回才离开页面；退出全屏恢复顶栏 / 概览；
///    查看器控制器、设置、选区、旋转中心与相机全部保持（不重新加载）。
///
/// 其它约定：
///  * 黑色画布（实时 / 回看共用 [PointCloudViewer]）：**不叠加任何图例 /
///    LegendCard**，画布中心保持干净；默认按**距离着色**（v0.26：动态相机
///    距离色带 — 亮黄 → 青桥 → 蓝 → 浅蓝 → 浅蓝；不是旧的 HSV 蓝→红彩虹）
///    显示，显示设置中只保留 3 种：`距离着色`（默认）/ `高度着色` / `单色`
///    （0.25 的独立「相机距离」已并入距离着色，不再有该选项 / 芯片）；
///  * 右下角常驻浮动工具簇（窗口 / 全屏两种模式同一位置）：
///    `工具`（蓝，打开「地图工具」浮窗）、`显示`
///    （蓝，打开「显示设置」浮窗）、`全屏` / `退出全屏`（白）—— 分享保持
///    移除（文件分享保留在「文件」页）；无需先开菜单即可直接操作；
///  * v0.22 拆分为两个互斥的非模态 [OverlayPanel] 浮窗（右侧停靠，全屏下
///    同样可用，关闭后回到画布与工具；点未被遮挡的画布、面板返回 / 关闭、
///    系统返回都会先关闭当前浮窗）：
///    - **显示设置**（`显示`）：只含显示控制 —— 点大小 / 着色（3 种）/
///      背景 / 坐标轴 / 轨迹开关 / 透视投影 / 点云密度 / 恢复默认
///      （`ViewerSettingsPanel` 默认仍含完整地图操作，实时建图页行为不变）；
///    - **地图工具**（`工具`，[MapToolsPanel]）：自由选区（开始/退出选区、
///      清除选区、已筛选统计；开始选区后自动收起面板让出画布）/ 旋转中心
///      （当前值 + 旋转中心归零）/ 重新加载（重读 PCD + 轨迹侧车，保留相机、
///      旋转中心、全屏与面板）/ 数据概览（原始 / 显示 / 渲染 / 旋转中心）；
///  * 重新加载见 [_reloadMap]：已有数据时不闪回 loading / error，新数据 /
///    新轨迹到达后概览与统计自动刷新；
///  * **轨迹叠加（v0.20）**：PCD 解析完成后读取同目录侧车
///    `<base>_trajectory.csv`（[trajectorySidecarPathForPcd] +
///    [TrajectoryCsv.readPosesFile]）；有效点 ≥ 2 时 `setTrajectory`，由共享
///    [PointCloudViewer] 自动绘制暖金色轨迹折线 + 最新位姿标记（本页不画
///    图例 / 不做距离标签）；无侧车或点不足则无轨迹（旧 PCD 不受影响）。
///    轨迹不阻塞首帧，随全屏切换 / 适配 / 设置 / 选区保留，重试 / 重新加载
///    时按侧车重新读取；
///  * **初始原点第一人称（v0.26）**：新 15 列侧车（姿态 q + 重力 g）里有
///    完整设备位姿（[TrajectoryCsv.lastDevicePose]）时，加载后
///    `activatePostDevicePose` 把相机放在**世界原点 `(0,0,0)`**、用末位姿的
///    姿态 / 重力确定水平前向与竖直方向，以第一人称 FOV 65° 透视观察整张
///    地图（默认 3.0× 基线缩放 + 全局场景边界，**不是**末位姿 / ±15 局部
///    窗口；不显示跟随参考环）。设备位置仍记录在 `deviceCameraPose`（朝向
///    来源），但 `pivot` / `cameraWorldPosition` 都在原点（`firstPersonAtOrigin`）。
///    单指拖动会交还自由 Orbit 相机（原点 pivot / 全局边界 / 正交默认 /
///    3.0×），分析条出现 `回到第一人称`；点它 → `setFollowEnabled(true)` →
///    原点第一人称（透视默认开）；
///    第一人称，在自由 Orbit 走旧行为。旧 12 列侧车 / 无侧车 / 无效位姿 →
///    不激活，保持原自由 Orbit 全局 3.0× 正交视角（旧地图仍有轨迹线，但
///    无第一人称 / 无「回到第一人称」）。重新加载时按新侧车重新判定，旧
///    第一人称不会泄漏到无位姿地图（`resetDevicePose`）；详见
///    [_loadTrajectory]；
///  * **分析工具条（v0.26）**：[ViewerAnalysisBar] 常驻左下角（右下四工具
///    上方）：只剩 **`聚焦`**（点亮关注区域 **亮青 `#45F2FF`** 高亮，其它点
///    保留底层色相仅降低亮度；默认半径 **1.2m**；不筛选点云 / 不改计数 /
///    不重载；聚焦时 `清除` + `退出` + 状态说明；轻点画布由
///    [PointCloudViewer] 转发 `controller.focusAt`）与 **`回到第一人称`**
///    （仅当有完整设备位姿且已离开第一人称时显示）。**0.26 已彻底移除
///    Coverage / 热力图例 / 覆盖百分比**：没有热力按钮、图例、`%`、覆盖
///    输入或分析器；[_loadTrajectory] 只负责轨迹 + 第一人称激活 / 重置；
///  * 加载 / 失败 / 空点云状态用浅色占位（无长说明），失败可重试；
///  * 页面自建控制器（测试可注入 [controller]），不触碰实时任务的查看器。
/// v0.44 (phase 6): explicit pick-mode priority for every measurement entry:
/// P2 feature (explicit geometric feature) > surface preview (AUTO/LOCKED/
/// SWITCH geometry or raw fallback) > surface unavailable (confirm disabled) >
/// sparse raw fallback (AUTO with no reliable surface) > none.
enum _MeasurePickMode {
  feature,
  surfacePreview,
  surfaceUnavailable,
  rawFallback,
  none,
}

class PcdViewerPage extends StatefulWidget {
  const PcdViewerPage({
    super.key,
    required this.filePath,
    this.fileName,
    this.controller,
  });

  /// 要打开的本地 PCD 文件绝对路径。
  final String filePath;

  /// 展示用文件名；省略时取 [filePath] 的最后一段。
  final String? fileName;

  /// 可选注入的查看器控制器（测试 / 嵌入）；为 `null` 时页面自建。
  final PointCloudViewerController? controller;

  @override
  State<PcdViewerPage> createState() => _PcdViewerPageState();
}

class _PcdViewerPageState extends State<PcdViewerPage> {
  late final PointCloudViewerController _viewer;
  late final bool _ownsViewer;
  late final String _title;

  StreamSubscription<String>? _messageSub;

  /// 当前打开的浮窗（null = 未打开）；`显示` / `工具` 互斥。
  _ViewerPanel? _panel;
  bool get _overlayOpen => _panel != null;
  bool _isFullscreen = false;
  bool _overviewExpanded = false;
  bool _loadCompleted = false;
  int? _fileBytes;

  /// 每次 [_load] 递增；异步读取 PCD / 轨迹侧车返回后丢弃过期结果。
  int _loadSeq = 0;

  // --- v0.30 measurement mode: crosshair selection + two-point length ---------
  bool _measuring = false;
  bool _measureFly = false;
  bool _flyFine = false;
  // v0.32 compact measurement HUD: the big panel is hidden by default and
  // opens as a small floating window from the top-right result pill.
  bool _measureWindowOpen = false;
  // v0.35 fly speed presets: default 1× ≈ 2.0 m/s (0.09 m per 45 ms tick),
  // slower 0.5× ≈ 1.0 m/s, faster 2× ≈ 4.0 m/s and 4× ≈ 8.0 m/s. The v0.32
  // default 2× (4.0 m/s) felt too sensitive on device → halved and made the
  // step finer/smoother (45 ms ticks, smaller single-tap step).
  int _flySpeedIndex = 1;
  static const List<double> _flySpeedMultipliers = <double>[0.5, 1, 2, 4];
  // v0.34 fly 视野可调：进入漫游时保存原第一人称 FOV（默认 65°），退出/切回
  // 环绕时恢复；飞行中可在 35°–85° 内 −/+ 调节。
  double? _fovBeforeFly;
  int _measureSnapRadius = 16;
  int _nextMeasureId = 1;
  MeasureTool _activeTool = MeasureTool.length;
  final List<vm.Vector3> _measureDraft = <vm.Vector3>[];
  final List<MeasureRecord> _measureRecords = <MeasureRecord>[];
  // v0.36 G1 volume (OBB / heightfield) state.
  VolumeMethod _volumeMethod = VolumeMethod.obb;
  HeightBaseMode _heightBaseMode = HeightBaseMode.horizontal;
  double? _heightBaseOverride; // null = auto 5th percentile
  double _heightGridMeters = 0.08;
  double _heightTopPercentile = 0.90;
  // v0.36 G1 section state (all display points, source axes X/Y/Z).
  String _sectionAxis = 'X';
  double _sectionPosition = 0;
  double _sectionThickness = 0.05;
  double _sectionAxisMin = 0;
  double _sectionAxisMax = 1;
  SectionMeasurement? _sectionPreview;
  // v0.38: main 3D stays unchanged; two small local top/side views assist.
  List<vm.Vector3> _auxRangePoints = const <vm.Vector3>[];
  String? _auxRangeKey;
  // P2 feature candidates (人工确认, never auto-applied); lazily built.
  List<PickFeature> _pickFeatures = const <PickFeature>[];
  String? _pickFeaturesKey;
  PickFeature? _featurePick;
  int _featureCursor = -1;
  List<ViewerPickCandidate> _measureCandidates = const <ViewerPickCandidate>[];
  int _measureCandidateIndex = 0;
  // v0.41 Auto Surface Snap: unified recommendation/manual-switch state. The
  // UI only reads this service's state/order — it never sorts surfaces itself.
  final SurfaceSnapService _surfacePickService = SurfaceSnapService();
  String? _measureHint;
  Timer? _measurePickTimer;
  Timer? _measureFlyHoldTimer;
  PcdFlyDirection? _measureFlyHoldDir;

  @override
  void initState() {
    super.initState();
    _viewer =
        widget.controller ??
        PointCloudViewerController(parser: PcdFileParser());
    _ownsViewer = widget.controller == null;
    // v0.31: post-result viewer policy — complete static display + frozen
    // camera-distance colours; interaction keeps the gesture LOD budget.
    // Live mapping uses its own controller and never enables post mode.
    _viewer.setPostViewMode(true);
    // v0.33: post-result PCD viewer defaults to NO trajectory overlay (the
    // sidecar is still loaded and can be enabled any time via 显示 → 轨迹).
    // Live mapping's own controller is untouched.
    _viewer.setShowTrajectory(false);
    final explicit = widget.fileName?.trim() ?? '';
    _title = explicit.isNotEmpty ? explicit : fileNameOf(widget.filePath);
    _messageSub = _viewer.messages.listen(_onViewerMessage);
    _viewer.addListener(_onViewerChanged);
    unawaited(_readFileSize());
    unawaited(_load());
  }

  @override
  void dispose() {
    _messageSub?.cancel();
    _messageSub = null;
    _measurePickTimer?.cancel();
    _measurePickTimer = null;
    _stopMeasureFlyHold();
    _viewer.removeListener(_onViewerChanged);
    if (_fovBeforeFly != null) {
      _viewer.setFirstPersonFov(_fovBeforeFly!);
      _fovBeforeFly = null;
    }
    if (_viewer.freeFlyActive) _viewer.endFreeFly();
    if (_ownsViewer) _viewer.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // v0.30 测量：准星磁吸选点 + 两点长度（环绕准星 / 漫游飞行）
  // ---------------------------------------------------------------------------

  /// Debounced crosshair candidate refresh: camera / data notifications reset
  /// the timer, so full-display projection only runs after movement settles
  /// (and on demand when confirming a point). Never blocks camera gestures.
  void _onViewerChanged() {
    if (!_measuring) return;
    _measurePickTimer?.cancel();
    _measurePickTimer = Timer(const Duration(milliseconds: 90), () {
      _measurePickTimer = null;
      if (!mounted || !_measuring) return;
      _refreshMeasureCandidates();
    });
  }

  void _scheduleMeasureCandidates({bool immediate = false}) {
    _measurePickTimer?.cancel();
    _measurePickTimer = Timer(
      immediate ? Duration.zero : const Duration(milliseconds: 90),
      () {
        _measurePickTimer = null;
        if (!mounted || !_measuring) return;
        _refreshMeasureCandidates();
      },
    );
  }

  void _refreshMeasureCandidates() {
    if (!mounted || !_measuring) return;
    // A confirmed P2 feature pick is kept (projected by source) until the user
    // returns to the crosshair, confirms it, or changes tool/selection.
    if (_featurePick != null) return;
    if (!_measurePickerActive) return;
    final size = _viewer.viewerSize;
    if (size.width <= 0 || size.height <= 0) return;
    // v0.44: ONE unified service call / ONE full-display scan per refresh. The
    // service groups the pool, picks the surface/geometry preview AND returns
    // the legacy-ordered raw fallback candidates from the same pool; the page
    // no longer calls pickCandidatesAt (no second scan, no bypass path).
    // force=false allows the tiny-motion preview cache; confirm forces fresh.
    final st = _surfacePickService.updateFromController(
      _viewer,
      center: size.center(Offset.zero),
      poolRadius: _measureSnapRadius.toDouble(),
      maxPoolCandidates: 512,
      maxScanPoints: 500000,
    );
    if (!mounted || !_measuring) return;
    setState(() {
      _measureCandidates = st.rawCandidates;
      _measureCandidateIndex = st.rawCandidateIndex;
    });
  }

  void _enterMeasureMode() {
    if (!_viewer.hasData || _measuring) return;
    _measurePickTimer?.cancel();
    if (_viewer.focusModeEnabled) _viewer.setFocusMode(false);
    if (_viewer.hasSelection ||
        _viewer.selectionModeEnabled ||
        _viewer.isSelectingRegion) {
      _viewer.clearSelection();
    }
    setState(() {
      _panel = null;
      _measuring = true;
      _measureWindowOpen = false;
      _measureFly = false;
      _flyFine = false;
      _flySpeedIndex = 1;
      _measureHint = null;
      _activeTool = MeasureTool.length;
      _volumeMethod = VolumeMethod.obb;
      _heightBaseMode = HeightBaseMode.horizontal;
      _heightBaseOverride = null;
      _heightGridMeters = 0.08;
      _heightTopPercentile = 0.90;
      _sectionPreview = null;
      _sectionAxis = 'X';
      _sectionThickness = 0.05;
      _resetFeatureState();
      _resetSurfacePick();
      _auxRangePoints = const <vm.Vector3>[];
      _auxRangeKey = null;
      _measureDraft.clear();
      _measureCandidates = const <ViewerPickCandidate>[];
      _measureCandidateIndex = 0;
    });
    _scheduleMeasureCandidates(immediate: true);
  }

  void _exitMeasureMode() {
    if (!_measuring) return;
    _measurePickTimer?.cancel();
    _measurePickTimer = null;
    _stopMeasureFlyHold();
    if (_viewer.hasSelection ||
        _viewer.selectionModeEnabled ||
        _viewer.isSelectingRegion) {
      _viewer.clearSelection();
    }
    if (_fovBeforeFly != null) {
      _viewer.setFirstPersonFov(_fovBeforeFly!);
      _fovBeforeFly = null;
    }
    if (_viewer.freeFlyActive) _viewer.endFreeFly();
    setState(() {
      _measuring = false;
      _measureWindowOpen = false;
      _measureFly = false;
      _flyFine = false;
      _flySpeedIndex = 1;
      _measureHint = null;
      _activeTool = MeasureTool.length;
      _sectionPreview = null;
      _resetFeatureState();
      _resetSurfacePick();
      _auxRangePoints = const <vm.Vector3>[];
      _auxRangeKey = null;
      _measureDraft.clear();
      _measureCandidates = const <ViewerPickCandidate>[];
      _measureCandidateIndex = 0;
    });
  }

  void _showMeasureHint(String text) {
    if (!mounted) return;
    setState(() => _measureHint = text);
  }

  bool get _measureSelecting =>
      _measuring && (_viewer.selectionModeEnabled || _viewer.isSelectingRegion);

  /// True when the active tool consumes 选点 taps (length/angle/area, or the
  /// heightfield three-point base picking until 3 base points are selected).
  bool get _measurePickerActive =>
      _activeTool == MeasureTool.length ||
      _activeTool == MeasureTool.angle ||
      _activeTool == MeasureTool.area ||
      (_activeTool == MeasureTool.volume &&
          _volumeMethod == VolumeMethod.heightfield &&
          _heightBaseMode == HeightBaseMode.threePoint &&
          _measureDraft.length < 3);

  String get _measureStepLabel {
    switch (_activeTool) {
      case MeasureTool.length:
        return _measureDraft.isEmpty ? '第 1 点' : '第 2 点';
      case MeasureTool.angle:
        return '角度 ${_measureDraft.length + 1}/3';
      case MeasureTool.area:
        return '面积 ${_measureDraft.length + 1}';
      case MeasureTool.volume:
        if (_volumeMethod == VolumeMethod.obb) return 'OBB';
        if (_heightBaseMode == HeightBaseMode.threePoint) {
          final n = _measureDraft.length >= 3 ? 3 : _measureDraft.length + 1;
          return '基准 $n/3';
        }
        return '高度场';
      case MeasureTool.section:
        return '截面 $_sectionAxis';
    }
  }

  SurfaceSnapState get _surfaceState => _surfacePickService.state;

  /// True when surface snapping governs the pick (AUTO with reliable surface,
  /// or explicit LOCKED/SWITCH; excludes P2 feature override and raw fallback).
  bool get _surfaceModeActive =>
      _measurePickerActive &&
      _featurePick == null &&
      (_surfaceState.mode != SurfaceSnapMode.auto ||
          _surfaceState.hasReliableSurface);

  /// True only when there is a reliable preview result to show/confirm.
  bool get _surfacePreview =>
      _surfaceModeActive && _surfaceState.preview != null;

  /// Preview to show in overlay/aux after explicit feature priority: in P2
  /// feature mode the locked/auto surface preview must NOT leak into the UI or
  /// overwrite the feature point (lock state itself is preserved in service).
  SurfaceSnapPreview? get _uiPreview =>
      _featurePick != null ? null : _surfaceState.preview;

  /// Explicit pick priority for all measurement entries (phase 6). P2 feature
  /// is a geometric feature selection and always wins while active; the
  /// surface-managed states (AUTO/LOCKED/SWITCH) expose only the service
  /// preview; raw fallback is only used when AUTO found no reliable surface;
  /// `none` keeps the legacy "tap 选点 → 无候选点 hint" behaviour.
  _MeasurePickMode get _pickMode {
    if (_featurePick != null) return _MeasurePickMode.feature;
    if (_surfaceModeActive) {
      return _surfaceState.preview != null
          ? _MeasurePickMode.surfacePreview
          : _MeasurePickMode.surfaceUnavailable;
    }
    if (_surfaceState.rawCandidates.isNotEmpty) {
      return _MeasurePickMode.rawFallback;
    }
    return _MeasurePickMode.none;
  }

  /// Whether the 选点 FAB is enabled. Surface-managed states require a
  /// reliable preview (disabled + reason otherwise); P2 feature confirm and
  /// the sparse raw fallback / empty legacy hint stay usable.
  bool get _confirmMeasurementEnabled {
    if (!_measurePickerActive) return false;
    return _pickMode != _MeasurePickMode.surfaceUnavailable;
  }

  String get _surfaceHudLabel {
    final st = _surfaceState;
    switch (st.mode) {
      case SurfaceSnapMode.locked:
        return '已锁定 · ${st.lockedSurfaceLabel ?? '目标表面'}';
      case SurfaceSnapMode.switching:
        return '切换失败 · ${st.switchTargetLabel ?? '目标表面'}';
      case SurfaceSnapMode.auto:
        if (!st.hasReliableSurface || st.activeIndex < 0) return '';
        final base = '表面 ${st.activeIndex + 1}/${st.validSurfaceCount}';
        return st.isManualOverride ? '$base · 手动' : base;
    }
  }

  /// Persistent note for no-reliable-preview / raw fallback reasons.
  String? get _surfaceNote {
    if (!_measurePickerActive || _featurePick != null) return null;
    final st = _surfaceState;
    if (st.mode != SurfaceSnapMode.auto) {
      if (st.preview != null) return st.snapNotice;
      return st.previewErrorMessage ?? '无可靠预览';
    }
    if (st.hasReliableSurface) return null;
    if (st.rawCandidates.isEmpty) return null;
    return '无可靠表面';
  }

  String get _measureCandidateLabel {
    if (_featurePick != null) return '特征 · ${_featurePick!.label}';
    if (_surfaceModeActive) return _surfaceHudLabel;
    final raw = _surfaceState.rawCandidates;
    if (raw.isEmpty) return '未对准';
    final i = _surfaceState.rawCandidateIndex.clamp(0, raw.length - 1);
    return '候选 ${i + 1}/${raw.length}';
  }

  void _cycleMeasureCandidate() {
    if (_featurePick != null) {
      _cycleFeaturePick();
      return;
    }
    if (_surfaceModeActive) {
      _selectNextSurface();
      return;
    }
    // Raw fallback ("换一个"): selection is owned by the unified service; the
    // chosen displayIndex is preserved across refresh when still present.
    if (!_surfacePickService.selectNextRawCandidate()) return;
    setState(() {
      _measureCandidates = _surfaceState.rawCandidates;
      _measureCandidateIndex = _surfaceState.rawCandidateIndex;
      _measureHint = null;
    });
  }

  // v0.41/0.42 surface state actions: all surface order/auto/manual/lock/switch
  // decisions are owned by SurfaceSnapService; these handlers only call it and
  // rebuild (or show the service's failure message).
  void _selectNextSurface() {
    if (!_measuring || !_measurePickerActive || _featurePick != null) return;
    final ok = _surfacePickService.selectNextSurface();
    setState(
      () => _measureHint = ok ? null : _surfacePickService.lastActionMessage,
    );
  }

  void _selectPreviousSurface() {
    if (!_measuring || !_measurePickerActive || _featurePick != null) return;
    final ok = _surfacePickService.selectPreviousSurface();
    setState(
      () => _measureHint = ok ? null : _surfacePickService.lastActionMessage,
    );
  }

  void _clearManualSurfaceSelection() {
    if (!_measuring || !_measurePickerActive || _featurePick != null) return;
    if (!_surfacePickService.clearManualSelection()) return;
    setState(() => _measureHint = null);
  }

  /// Lock pillar: AUTO → LOCKED (fresh ray update first, then fit+constraint);
  /// LOCKED/SWITCH → unlock → AUTO. Failure shows the service's reason and
  /// leaves the state unchanged.
  void _toggleSurfaceLock() {
    if (!_measuring || !_measurePickerActive || _featurePick != null) return;
    if (_surfaceState.mode == SurfaceSnapMode.auto) {
      if (!_surfaceState.hasReliableSurface) return;
      final size = _viewer.viewerSize;
      if (size.width > 0 && size.height > 0) {
        _surfacePickService.updateFromController(
          _viewer,
          center: size.center(Offset.zero),
          poolRadius: _measureSnapRadius.toDouble(),
          maxPoolCandidates: 512,
          maxScanPoints: 500000,
          force: true,
        );
      }
      final out = _surfacePickService.lockSurface();
      if (!out.success) {
        _showMeasureHint(out.message ?? '无法锁定');
        return;
      }
      setState(() => _measureHint = null);
      return;
    }
    _surfacePickService.unlockSurface();
    setState(() => _measureHint = null);
    _scheduleMeasureCandidates(immediate: true);
  }

  void _resetSurfacePick() => _surfacePickService.reset();

  int _previewAnchorIndex(SurfaceSnapPreview preview) {
    final idx = preview.surface.rawCandidates.indexWhere(
      (c) => identical(c, preview.anchor),
    );
    return idx < 0 ? 0 : idx;
  }

  /// Member-overlap association for previewing "other" switch targets in aux.
  bool _isPreviewSurface(SurfaceCandidate s, SurfaceSnapPreview preview) {
    final ids = preview.surface.displayIndices;
    if (ids.isEmpty || s.displayIndices.isEmpty) return false;
    var overlap = 0;
    for (final i in s.displayIndices) {
      if (ids.contains(i)) overlap++;
    }
    return overlap >= (ids.length * 0.5).ceil();
  }

  void _cycleMeasureSnap() {
    setState(() {
      _measureSnapRadius = switch (_measureSnapRadius) {
        8 => 16,
        16 => 26,
        _ => 8,
      };
      _measureHint = null;
    });
    _scheduleMeasureCandidates(immediate: true);
  }

  /// Next display name for a tool, counted per tool type (`长度 1`, `角度 1`,
  /// `面积 1`, `体积 1`, `截面 1`, ...).
  String _nextMeasureName(MeasureTool tool) {
    final n = _measureRecords.where((r) => r.tool == tool).length + 1;
    return '${tool.recordPrefix} $n';
  }

  /// Adds one picked source point for the active point-picking tool.
  /// length: 2nd point completes; angle: 3rd completes; area: waits for 完成;
  /// heightfield three-point base: collects 3 base points, then 计算.
  bool _addMeasurePoint(
    vm.Vector3 source, {
    List<ViewerPickCandidate>? candidates,
    int candidateIndex = 0,
  }) {
    final tool = _activeTool;
    bool duplicate = false;
    if (tool == MeasureTool.length) {
      duplicate =
          _measureDraft.isNotEmpty &&
          (_measureDraft.first - source).length < 1e-6;
    } else {
      duplicate = _measureDraft.any((p) => (p - source).length < 1e-6);
    }
    if (duplicate) {
      _showMeasureHint(tool == MeasureTool.length ? '两点重合' : '点重合');
      return false;
    }
    var completed = false;
    var completedAngle = false;
    setState(() {
      _measureHint = null;
      if (candidates != null) {
        _measureCandidates = candidates;
        _measureCandidateIndex = candidates.isEmpty
            ? 0
            : candidateIndex.clamp(0, candidates.length - 1);
      }
      _measureDraft.add(vm.Vector3.copy(source));
      if (tool == MeasureTool.length && _measureDraft.length == 2) {
        final result = measurePointPair(
          _measureDraft[0],
          _measureDraft[1],
          up: _viewer.upSource,
        );
        _measureRecords.add(
          MeasureRecord(
            id: _nextMeasureId++,
            tool: MeasureTool.length,
            name: _nextMeasureName(MeasureTool.length),
            value: result.label,
            detail: result.detailLabel,
            data: result,
          ),
        );
        _measureDraft.clear();
        completed = true;
      } else if (tool == MeasureTool.angle && _measureDraft.length == 3) {
        final result = measureAngle(
          _measureDraft[0],
          _measureDraft[1],
          _measureDraft[2],
        );
        if (!result.isDegenerate) {
          _measureRecords.add(
            MeasureRecord(
              id: _nextMeasureId++,
              tool: MeasureTool.angle,
              name: _nextMeasureName(MeasureTool.angle),
              value: result.label,
              detail: result.detailLabel,
              data: result,
            ),
          );
          completedAngle = true;
        }
        _measureDraft.clear();
        completed = true;
      } else if (tool == MeasureTool.area && _measureDraft.length >= 3) {
        // Still collecting; 完成 is enabled by the FAB.
      } else if (tool == MeasureTool.volume &&
          _measureDraft.length == 3 &&
          _volumeMethod == VolumeMethod.heightfield &&
          _heightBaseMode == HeightBaseMode.threePoint) {
        // Base points complete; now 计算 is available (no auto compute).
        completed = true;
      }
    });
    if (completed) _scheduleMeasureCandidates(immediate: true);
    if (completedAngle && mounted) {
      // degenerate angle: short hint only, draft cleared
      final last = _measureRecords.isNotEmpty ? _measureRecords.last : null;
      if (last == null) _showMeasureHint('角度无效');
    }
    return completed;
  }

  /// Completes an area polygon from the current draft (≥3 points).
  void _finishAreaMeasurement() {
    if (!_measuring ||
        _activeTool != MeasureTool.area ||
        _measureDraft.length < 3) {
      return;
    }
    final result = measurePolygonArea(
      List<vm.Vector3>.of(_measureDraft),
      up: _viewer.upSource,
    );
    if (result.isDegenerate) {
      _showMeasureHint('面积无效');
      return;
    }
    if (result.selfIntersecting) {
      _showMeasureHint('选区自交');
      return;
    }
    setState(() {
      _measureRecords.add(
        MeasureRecord(
          id: _nextMeasureId++,
          tool: MeasureTool.area,
          name: _nextMeasureName(MeasureTool.area),
          value: result.label,
          detail: result.detailLabel,
          data: result,
        ),
      );
      _measureDraft.clear();
      _measureHint = result.isPlanar ? null : '非平面，面积为近似';
    });
    _scheduleMeasureCandidates(immediate: true);
  }

  void _setMeasureTool(MeasureTool tool) {
    if (!_measuring || tool == _activeTool) return;
    _measurePickTimer?.cancel();
    _stopMeasureFlyHold();
    setState(() {
      _activeTool = tool;
      _measureDraft.clear();
      _measureHint = null;
      _measureCandidates = const <ViewerPickCandidate>[];
      _measureCandidateIndex = 0;
      _sectionPreview = null;
      _resetFeatureState();
      _resetSurfacePick();
      _auxRangePoints = const <vm.Vector3>[];
      _auxRangeKey = null;
    });
    if (tool == MeasureTool.section) {
      _prepareSectionPreview();
    } else {
      _scheduleMeasureCandidates(immediate: true);
    }
  }

  // ---------------------------------------------------------------------------
  // v0.36 G1 volume: OBB / heightfield (range = current selection or all display)
  // ---------------------------------------------------------------------------

  List<vm.Vector3> _volumeRangePoints() =>
      _viewer.measurementSourcePoints(selectedOnly: _viewer.hasSelection);

  void _setVolumeMethod(VolumeMethod method) {
    if (!_measuring || method == _volumeMethod) return;
    _measurePickTimer?.cancel();
    setState(() {
      _volumeMethod = method;
      _measureDraft.clear();
      _measureHint = null;
      _measureCandidates = const <ViewerPickCandidate>[];
      _measureCandidateIndex = 0;
      _resetSurfacePick();
    });
    _scheduleMeasureCandidates(immediate: true);
  }

  void _setHeightBaseMode(HeightBaseMode mode) {
    if (!_measuring || mode == _heightBaseMode) return;
    setState(() {
      _heightBaseMode = mode;
      _measureDraft.clear();
      _measureHint = null;
      _resetSurfacePick();
      if (mode == HeightBaseMode.horizontal) _heightBaseOverride = null;
    });
    _scheduleMeasureCandidates(immediate: true);
  }

  void _adjustHeightBase(double delta) {
    if (!_measuring || _volumeMethod != VolumeMethod.heightfield) return;
    var base = _heightBaseOverride;
    if (base == null) {
      final pts = _volumeRangePoints();
      base = autoHorizontalBase(pts, up: _viewer.upSource) ?? 0.0;
    }
    setState(() {
      _heightBaseOverride = base! + delta;
      _measureHint = null;
    });
  }

  void _autoHeightBase() {
    if (!_measuring) return;
    setState(() {
      _heightBaseOverride = null;
      _measureHint = null;
    });
  }

  void _setHeightGrid(double meters) {
    if (!_measuring) return;
    setState(() {
      _heightGridMeters = meters;
      _measureHint = null;
    });
  }

  void _setHeightTopPercentile(double p) {
    if (!_measuring) return;
    setState(() {
      _heightTopPercentile = p;
      _measureHint = null;
    });
  }

  /// Calculates the active volume method over the current range and appends an
  /// in-memory 体积 record. OBB / heightfield are labelled separately.
  void _computeVolume() {
    if (!_measuring || _activeTool != MeasureTool.volume) return;
    final pts = _volumeRangePoints();
    if (pts.isEmpty) {
      _showMeasureHint('无点');
      return;
    }
    final up = _viewer.upSource;
    if (_volumeMethod == VolumeMethod.obb) {
      final result = measureObbVolume(pts, up: up);
      if (result == null) {
        _showMeasureHint('点数不足');
        return;
      }
      setState(() {
        _measureRecords.add(
          MeasureRecord(
            id: _nextMeasureId++,
            tool: MeasureTool.volume,
            name: _nextMeasureName(MeasureTool.volume),
            value: result.label,
            detail: 'OBB · ${result.detailLabel}',
            data: result,
          ),
        );
        _measureHint = null;
      });
      return;
    }
    HeightfieldResult? result;
    if (_heightBaseMode == HeightBaseMode.threePoint) {
      if (_measureDraft.length != 3) {
        _showMeasureHint('先选 3 个基准点');
        return;
      }
      result = measureHeightfieldVolume(
        pts,
        up: up,
        gridMeters: _heightGridMeters,
        topPercentile: _heightTopPercentile,
        threePointBase: List<vm.Vector3>.of(_measureDraft),
      );
    } else {
      result = measureHeightfieldVolume(
        pts,
        up: up,
        gridMeters: _heightGridMeters,
        topPercentile: _heightTopPercentile,
        horizontalBase: _heightBaseOverride,
      );
    }
    if (result == null) {
      _showMeasureHint('采样不足');
      return;
    }
    final warning = result.lowCoverage
        ? '采样不足（覆盖 ${(result.coverage * 100).round()}%）'
        : null;
    setState(() {
      _measureRecords.add(
        MeasureRecord(
          id: _nextMeasureId++,
          tool: MeasureTool.volume,
          name: _nextMeasureName(MeasureTool.volume),
          value: result!.label,
          detail: result.detailLabel,
          data: result,
        ),
      );
      _measureHint = warning;
    });
  }

  // ---------------------------------------------------------------------------
  // v0.36 G1 section: X/Y/Z slab over all display points + live preview
  // ---------------------------------------------------------------------------

  static const double _sectionStepMeters = 0.05;

  void _prepareSectionPreview() {
    if (!_measuring || _activeTool != MeasureTool.section) return;
    final pts = _viewer.measurementSourcePoints(selectedOnly: false);
    if (pts.isEmpty) {
      setState(() => _sectionPreview = null);
      return;
    }
    final axis = _sectionAxis;
    var minV = double.infinity, maxV = -double.infinity;
    for (final p in pts) {
      final v = axis == 'X' ? p.x : (axis == 'Y' ? p.y : p.z);
      if (v < minV) minV = v;
      if (v > maxV) maxV = v;
    }
    _sectionAxisMin = minV;
    _sectionAxisMax = maxV;
    // Default slice at the middle of the cloud's extent on the chosen axis.
    _sectionPosition = (minV + maxV) / 2;
    final preview = measureSection(
      pts,
      axis: axis,
      position: _sectionPosition,
      thickness: _sectionThickness,
    );
    setState(() => _sectionPreview = preview);
  }

  void _recomputeSectionPreview() {
    if (!_measuring || _activeTool != MeasureTool.section) return;
    final pts = _viewer.measurementSourcePoints(selectedOnly: false);
    if (pts.isEmpty) {
      setState(() => _sectionPreview = null);
      return;
    }
    final preview = measureSection(
      pts,
      axis: _sectionAxis,
      position: _sectionPosition,
      thickness: _sectionThickness,
    );
    setState(() => _sectionPreview = preview);
  }

  void _setSectionAxis(String axis) {
    if (!_measuring || _activeTool != MeasureTool.section) return;
    if (axis == _sectionAxis) return;
    final pts = _viewer.measurementSourcePoints(selectedOnly: false);
    var minV = double.infinity, maxV = -double.infinity;
    for (final p in pts) {
      final v = axis == 'X' ? p.x : (axis == 'Y' ? p.y : p.z);
      if (v < minV) minV = v;
      if (v > maxV) maxV = v;
    }
    _sectionAxisMin = minV;
    _sectionAxisMax = maxV;
    setState(() {
      _sectionAxis = axis;
      _sectionPosition = minV.isFinite && maxV.isFinite
          ? (minV + maxV) / 2
          : 0.0;
      _sectionPreview = null;
      _measureHint = null;
    });
    _recomputeSectionPreview();
  }

  void _nudgeSectionPosition(double delta) {
    if (!_measuring || _activeTool != MeasureTool.section) return;
    if (_sectionAxisMin.isFinite && _sectionAxisMax.isFinite) {
      _sectionPosition = (_sectionPosition + delta)
          .clamp(_sectionAxisMin, _sectionAxisMax)
          .toDouble();
    } else {
      _sectionPosition += delta;
    }
    setState(() => _measureHint = null);
    _recomputeSectionPreview();
  }

  void _setSectionThickness(double meters) {
    if (!_measuring || _activeTool != MeasureTool.section) return;
    setState(() {
      _sectionThickness = meters;
      _measureHint = null;
    });
    _recomputeSectionPreview();
  }

  /// Saves the current section preview (recomputed fresh) as an in-memory
  /// 截面 record. If the slab has no points, shows a short hint.
  void _computeSection() {
    if (!_measuring || _activeTool != MeasureTool.section) return;
    final pts = _viewer.measurementSourcePoints(selectedOnly: false);
    if (pts.isEmpty) {
      _showMeasureHint('无点');
      return;
    }
    final result = measureSection(
      pts,
      axis: _sectionAxis,
      position: _sectionPosition,
      thickness: _sectionThickness,
    );
    if (result == null) {
      setState(() {
        _sectionPreview = null;
        _measureHint = '截面无点';
      });
      return;
    }
    setState(() {
      _sectionPreview = result;
      _measureRecords.add(
        MeasureRecord(
          id: _nextMeasureId++,
          tool: MeasureTool.section,
          name: _nextMeasureName(MeasureTool.section),
          value: result.label,
          detail: result.detailLabel,
          data: result,
        ),
      );
      _measureHint = null;
    });
  }

  void _calculateActiveTool() {
    if (_activeTool == MeasureTool.volume) {
      _computeVolume();
    } else if (_activeTool == MeasureTool.section) {
      _computeSection();
    }
  }

  /// 「选点」: always re-runs the exact full-display candidate query at the
  /// crosshair centre (never trusts a stale preview). No candidate → hint and
  /// no point is added.
  void _confirmMeasurePoint() {
    if (!_measuring || !_measurePickerActive) return;
    final feature = _featurePick;
    if (feature != null) {
      _addMeasurePoint(feature.source);
      if (mounted) {
        setState(() => _resetFeatureState());
      }
      _scheduleMeasureCandidates(immediate: true);
      return;
    }
    // v0.44 phase 6: EVERY ordinary confirm — AUTO reliable, LOCKED, SWITCH,
    // and the sparse raw fallback — resolves through the SAME unified service
    // with force=true (bypasses the tiny-motion preview cache). The page never
    // calls pickCandidatesAt and never trusts the debounced preview.
    final s = _viewer.viewerSize;
    if (s.width <= 0 || s.height <= 0) {
      _showMeasureHint('画布未就绪');
      return;
    }
    final priorRevision = _surfaceState.revision;
    final fresh = _surfacePickService.updateFromController(
      _viewer,
      center: s.center(Offset.zero),
      poolRadius: _measureSnapRadius.toDouble(),
      maxPoolCandidates: 512,
      maxScanPoints: 500000,
      force: true,
    );
    // Version guard: a forced refresh must produce a strictly newer state than
    // the preview that was on screen. If not, refuse to commit a stale pick.
    if (fresh.revision <= priorRevision) {
      if (mounted) setState(() {});
      _showMeasureHint('选点结果已过期，请重试');
      return;
    }
    _measureCandidates = fresh.rawCandidates;
    _measureCandidateIndex = fresh.rawCandidateIndex;
    final preview = fresh.preview;
    if (preview != null) {
      // AUTO: current auto/manual surface anchor; LOCKED/SWITCH: local plane
      // geometry or validated raw fallback of the locked surface.
      _addMeasurePoint(preview.result.position);
      _scheduleMeasureCandidates(immediate: true);
      return;
    }
    if (fresh.isRawFallbackMode) {
      // AUTO with no reliable surface: sparse raw fallback, same service state.
      final raw = fresh.selectedRawCandidate!;
      _addMeasurePoint(raw.sourcePosition);
      _scheduleMeasureCandidates(immediate: true);
      return;
    }
    // No reliable preview and no raw fallback: surface-managed failure reason or
    // legacy empty-candidate hint (`无候选点`); never pick a rear raw point.
    if (mounted) setState(() {});
    final managed =
        fresh.mode != SurfaceSnapMode.auto || fresh.hasReliableSurface;
    _showMeasureHint(
      managed
          ? (fresh.previewErrorMessage ??
                _surfacePickService.lastActionMessage ??
                '无可靠预览')
          : '无候选点',
    );
  }

  /// Quick tap in orbit mode. v0.44 phase 6: ALWAYS behaves exactly like the
  /// crosshair 选点 button (`_confirmMeasurePoint`) — same service, same forced
  /// fresh resolution, same surface/lock/feature/raw constraints. No raw
  /// pickCandidatesAt shortcut at the tap position exists anymore. In fly mode
  /// the look layer swallows taps; use 选点.
  void _onMeasureTapAt(Offset localPosition) {
    if (!_measuring || _measureFly || !_measurePickerActive) return;
    _confirmMeasurePoint();
  }

  void _undoMeasure() {
    if (!_measuring) return;
    setState(() {
      _resetFeatureState();
      _measureHint = null;
      if (_measureDraft.isNotEmpty) {
        _measureDraft.removeLast();
      } else if (_measureRecords.isNotEmpty) {
        _measureRecords.removeLast();
      }
    });
    _scheduleMeasureCandidates(immediate: true);
  }

  void _clearMeasure() {
    if (!_measuring) return;
    setState(() {
      _resetFeatureState();
      _measureDraft.clear();
      _measureRecords.clear();
      _measureHint = null;
    });
    _scheduleMeasureCandidates(immediate: true);
  }

  void _deleteMeasureRecord(int id) {
    if (!_measuring) return;
    setState(() {
      _resetFeatureState();
      _measureRecords.removeWhere((r) => r.id == id);
      _measureHint = null;
    });
  }

  void _onMeasureCameraMode(bool fly) {
    if (!_measuring || fly == _measureFly) return;
    _stopMeasureFlyHold();
    if (fly) {
      final ok = _viewer.beginFreeFly();
      if (!ok) {
        _showMeasureHint('无法进入漫游');
        return;
      }
      _fovBeforeFly ??= _viewer.firstPersonFovDegrees;
      _viewer.setFirstPersonFov(kViewerFirstPersonFovDegrees);
      setState(() {
        _measureFly = true;
        _flyFine = false;
        _flySpeedIndex = 1;
        _measureWindowOpen = false;
        _measureHint = null;
        _measureCandidates = const <ViewerPickCandidate>[];
        _measureCandidateIndex = 0;
      });
    } else {
      if (_fovBeforeFly != null) {
        _viewer.setFirstPersonFov(_fovBeforeFly!);
        _fovBeforeFly = null;
      }
      if (_viewer.freeFlyActive) _viewer.endFreeFly();
      setState(() {
        _measureFly = false;
        _flyFine = false;
        _measureWindowOpen = false;
        _measureHint = null;
        _measureCandidates = const <ViewerPickCandidate>[];
        _measureCandidateIndex = 0;
      });
    }
    _scheduleMeasureCandidates(immediate: true);
  }

  void _onFlyLookDelta(Offset delta) {
    if (!_measuring || !_measureFly) return;
    // Natural FPS drag: drag right → look right; drag up → look up.
    // v0.35: slightly gentler than 0.16°/px for more controllable aiming.
    _viewer.freeFlyLookBy(-delta.dx * 0.12, -delta.dy * 0.12);
  }

  void _stepFly(PcdFlyDirection dir) {
    if (!_measureFly) return;
    final speed =
        _flySpeedMultipliers[_flySpeedIndex.clamp(
          0,
          _flySpeedMultipliers.length - 1,
        )];
    // v0.35: 0.09 m per 45 ms ≈ 2.0 m/s at default 1× (was 4.0 m/s);
    // 0.5× ≈ 1.0 m/s, 2× ≈ 4.0 m/s, 4× ≈ 8.0 m/s; 精调 = 0.15×.
    final step = (_flyFine ? 0.09 * 0.15 : 0.09) * speed;
    switch (dir) {
      case PcdFlyDirection.forward:
        _viewer.freeFlyMoveBy(forward: step);
      case PcdFlyDirection.back:
        _viewer.freeFlyMoveBy(forward: -step);
      case PcdFlyDirection.left:
        _viewer.freeFlyMoveBy(strafe: -step);
      case PcdFlyDirection.right:
        _viewer.freeFlyMoveBy(strafe: step);
      case PcdFlyDirection.up:
        _viewer.freeFlyMoveBy(up: step);
      case PcdFlyDirection.down:
        _viewer.freeFlyMoveBy(up: -step);
    }
  }

  void _startMeasureFlyHold(PcdFlyDirection dir) {
    if (!_measureFly) return;
    _stopMeasureFlyHold();
    _measureFlyHoldDir = dir;
    _stepFly(dir);
    _measureFlyHoldTimer = Timer.periodic(const Duration(milliseconds: 45), (
      _,
    ) {
      if (!mounted || !_measureFly) return;
      final d = _measureFlyHoldDir;
      if (d != null) _stepFly(d);
    });
  }

  void _stopMeasureFlyHold() {
    _measureFlyHoldTimer?.cancel();
    _measureFlyHoldTimer = null;
    _measureFlyHoldDir = null;
  }

  void _toggleFlyFine() {
    if (!_measureFly) return;
    setState(() => _flyFine = !_flyFine);
  }

  String _formatFlySpeed(double value) => value == value.roundToDouble()
      ? '${value.toStringAsFixed(0)}×'
      : '${value.toStringAsFixed(1)}×';

  void _cycleFlySpeed() {
    if (!_measureFly) return;
    setState(() {
      _flySpeedIndex = (_flySpeedIndex + 1) % _flySpeedMultipliers.length;
    });
  }

  // ---------------------------------------------------------------------------
  // v0.38 auxiliary local top/side views + P2 feature picks (main 3D unchanged)
  // ---------------------------------------------------------------------------

  void _resetFeatureState() {
    _featurePick = null;
    _pickFeatures = const <PickFeature>[];
    _pickFeaturesKey = null;
    _featureCursor = -1;
  }

  String get _pickRangeKey =>
      '${_viewer.hasSelection}|${_viewer.selectedCount}|${_viewer.displayPointCount}';

  /// Complete source range for auxiliary views / features, cached per selection
  /// state. This is a list snapshot; aux widget scans it when the candidate
  /// changes (local ±0.8m window).
  List<vm.Vector3> _getAuxRange() {
    final key = _pickRangeKey;
    if (_auxRangeKey == key && _auxRangePoints.isNotEmpty) {
      return _auxRangePoints;
    }
    _auxRangeKey = key;
    _auxRangePoints = _viewer.measurementSourcePoints(
      selectedOnly: _viewer.hasSelection,
    );
    _pickFeatures = const <PickFeature>[];
    _pickFeaturesKey = null;
    return _auxRangePoints;
  }

  List<PickFeature> _ensurePickFeatures() {
    final key = _pickRangeKey;
    if (_pickFeaturesKey == key && _pickFeatures.isNotEmpty) {
      return _pickFeatures;
    }
    _pickFeatures = buildPickFeatures(_getAuxRange(), up: _viewer.upSource);
    _pickFeaturesKey = key;
    return _pickFeatures;
  }

  void _applyFeaturePick(int index) {
    final features = _pickFeatures;
    if (features.isEmpty || index < 0 || index >= features.length) return;
    final f = features[index];
    setState(() {
      _featureCursor = index;
      _featurePick = f;
      _measureCandidates = <ViewerPickCandidate>[
        ViewerPickCandidate(
          displayIndex: -1,
          sourcePosition: f.source,
          screenPosition: Offset.zero,
          screenDistance: 0,
          depth: 0,
        ),
      ];
      _measureCandidateIndex = 0;
      _measureHint = null;
    });
  }

  /// `特征` pill: first press enters feature picking at the first feature
  /// (最高); while active the pill reads `回准星` and pressing it returns to the
  /// crosshair candidates. `换一个` cycles features while active.
  void _toggleFeaturePick() {
    if (!_measuring || !_measurePickerActive) return;
    if (_featurePick != null) {
      setState(() {
        _resetFeatureState();
        _measureCandidates = const <ViewerPickCandidate>[];
        _measureCandidateIndex = 0;
        _measureHint = null;
      });
      _scheduleMeasureCandidates(immediate: true);
      return;
    }
    final features = _ensurePickFeatures();
    if (features.isEmpty) {
      _showMeasureHint('无特征点');
      return;
    }
    _applyFeaturePick(0);
  }

  void _cycleFeaturePick() {
    final features = _ensurePickFeatures();
    if (features.isEmpty) return;
    final next = (_featureCursor + 1) % features.length;
    _applyFeaturePick(next);
  }

  /// v0.35 measurement selection refine: `选区` draws a first region. When a
  /// selection exists, `继续选` keeps showing the current selection and draws a
  /// further loop that NARROWS it (previous selected ∩ new loop); the previous
  /// region stays visible while drawing (no full-cloud reset). `清除` clears all.
  void _measureRegionAction() {
    if (!_measuring) return;
    if (_featurePick != null) _resetFeatureState();
    _resetSurfacePick();
    if (_viewer.selectionModeEnabled || _viewer.isSelectingRegion) {
      _cancelMeasureRegionSelection();
      return;
    }
    _measurePickTimer?.cancel();
    _stopMeasureFlyHold();
    _viewer.startSelectionMode(refine: _viewer.hasSelection);
    if (!mounted) return;
    setState(() {
      _measureWindowOpen = false;
      _measureHint = null;
      _measureCandidates = const <ViewerPickCandidate>[];
      _measureCandidateIndex = 0;
    });
  }

  /// Clears every selected region and restores full display.
  void _clearMeasureRegion() {
    if (!_measuring) return;
    if (_featurePick != null) _resetFeatureState();
    _resetSurfacePick();
    if (_viewer.hasSelection ||
        _viewer.selectionModeEnabled ||
        _viewer.isSelectingRegion) {
      _viewer.clearSelection();
    }
    if (!mounted) return;
    setState(() => _measureHint = null);
    _scheduleMeasureCandidates(immediate: true);
  }

  /// Cancels the current drawing only; any previously completed selection is
  /// kept (additive drawing is aborted, filter restored).
  void _cancelMeasureRegionSelection() {
    if (!_measuring) return;
    if (_featurePick != null) _resetFeatureState();
    _resetSurfacePick();
    if (_viewer.selectionModeEnabled || _viewer.isSelectingRegion) {
      _viewer.cancelSelectionMode();
    }
    if (!mounted) return;
    setState(() => _measureHint = null);
    _scheduleMeasureCandidates(immediate: true);
  }

  /// v0.34 fly 视野：5° 步进，控制器限幅 35°–85°；仅漫游模式有效。
  void _changeMeasureFov(double delta) {
    if (!_measuring || !_measureFly) return;
    final next = (_viewer.firstPersonFovDegrees + delta).clamp(
      kViewerFirstPersonMinFovDegrees,
      kViewerFirstPersonMaxFovDegrees,
    );
    _viewer.setFirstPersonFov(next.toDouble());
    if (mounted) setState(() {});
  }

  void _resetFlyView() {
    if (!_measureFly) return;
    _stopMeasureFlyHold();
    _viewer.freeFlyResetView();
    _scheduleMeasureCandidates(immediate: true);
  }

  void _toggleMeasureWindow() {
    if (!_measuring) return;
    setState(() => _measureWindowOpen = !_measureWindowOpen);
  }

  void _closeMeasureWindow() {
    if (!_measuring || !_measureWindowOpen) return;
    setState(() => _measureWindowOpen = false);
  }

  // ---------------------------------------------------------------------------
  // 加载 / 提示
  // ---------------------------------------------------------------------------

  /// 加载（或重新加载）[PcdViewerPage.filePath]，随后读取轨迹侧车 +
  /// 初始原点第一人称相机（v0.26；不再有覆盖 / 热力输入）。
  ///
  /// 顺序：先 `loadSnapshot`（PCD 解析完成即通知首帧，画布 / 概览不必等
  /// CSV）→ 再读同目录的 `<base>_trajectory.csv`（小文件快读，见
  /// [_loadTrajectory]）。过期请求（seq 变化 / 已销毁）直接丢弃。失败信息
  /// 由控制器 `lastError` 暴露。
  /// v0.44: data reload invalidates every pick artifact of the old data set:
  /// lock constraint, surface preview, raw fallback list/selection, feature
  /// mode, aux/feature caches and the in-progress point draft. Records already
  /// committed stay (they are explicit results); a new pick starts from fresh
  /// data only. Called before loadSnapshot (initial load is a no-op for drafts).
  void _invalidateMeasurePicksForReload() {
    _measurePickTimer?.cancel();
    _measurePickTimer = null;
    _resetSurfacePick();
    _resetFeatureState();
    _auxRangeKey = null;
    _auxRangePoints = const <vm.Vector3>[];
    _pickFeaturesKey = null;
    _pickFeatures = const <PickFeature>[];
    _measureCandidates = const <ViewerPickCandidate>[];
    _measureCandidateIndex = 0;
    if (_measuring) {
      _measureDraft.clear();
      _measureHint = null;
      if (mounted) setState(() {});
    }
  }

  Future<void> _load() async {
    // PCD reload: every pick artifact belongs to the old data set.
    _invalidateMeasurePicksForReload();
    final seq = ++_loadSeq;
    if (_loadCompleted && mounted) {
      setState(() => _loadCompleted = false);
    }
    await _viewer.loadSnapshot(widget.filePath);
    if (!mounted || seq != _loadSeq) return;
    await _loadTrajectory(seq);
    if (!mounted || seq != _loadSeq) return;
    setState(() => _loadCompleted = true);
  }

  /// 轨迹侧车 → 轨迹折线 / 初始第一人称相机（v0.26）。
  ///
  /// * `readPosesFile` 读完整位姿（位置 + 可选姿态 + 可选重力）；tracked
  ///   位置 ≥ 2 → `setTrajectory`（≥2 才画暖金线；无侧车 / 点不足 / 加载失败
  ///   → `clearTrajectory`，旧行为不变）；
  /// * 设备姿态：最新一个姿态 + 重力都有效的 tracked 行
  ///   （`TrajectoryCsv.lastDevicePose`）→ `activatePostDevicePose` —— 0.26
  ///   把相机放在**世界坐标原点** `(0,0,0)`，用该姿态/重力确定水平前向与
  ///   竖直方向，以第一人称 FOV 透视观察整张地图；不再把相机停在末位姿、
  ///   也不再使用旧斜俯视 Orbit 作为初始视角；
  /// * 旧 12 列侧车 / 无侧车 / 无有效重力+姿态 → 无法得到真实重力水平面，
  ///   不伪造位姿：保持原来的自由 Orbit 视角（`resetDevicePose` 防上一张
  ///   带位姿地图的状态泄漏）；首次加载旧地图时控制器本来就没有位姿。
  /// * 0.26 起不再有 Coverage/热力输入或计算。
  Future<void> _loadTrajectory(int seq) async {
    final poses = await TrajectoryCsv.readPosesFile(
      trajectorySidecarPathForPcd(widget.filePath),
    );
    if (!mounted || seq != _loadSeq) return;
    final positions = <vm.Vector3>[for (final p in poses) p.position];
    final loaded = _viewer.hasData && positions.length >= 2;
    if (loaded) {
      _viewer.setTrajectory(positions);
    } else {
      _viewer.clearTrajectory();
    }
    // 初始原点第一人称：最新完整位姿（姿态 + 重力）有效才激活；
    // 旧侧车 / 无效位姿 → 不伪造重力/朝向，保持自由视角。
    final last = loaded ? TrajectoryCsv.lastDevicePose(poses) : null;
    var activated = false;
    if (last != null && last.orientation != null && last.gravityWorld != null) {
      activated = _viewer.activatePostDevicePose(
        ViewerDevicePose(
          position: last.position,
          orientation: last.orientation,
          gravityWorld: last.gravityWorld,
          timestamp: last.time,
        ),
      );
    }
    // 重载到无位姿的旧地图：清掉上一张地图的设备位姿 / 第一人称状态，
    // 回到原来的自由 Orbit 视角（旧「回到第一人称」不泄漏）。
    if (!activated &&
        (_viewer.hasDevicePose ||
            _viewer.poseCameraActive ||
            _viewer.followEnabled)) {
      _viewer.resetDevicePose();
    }
  }

  Future<void> _readFileSize() async {
    try {
      final length = await File(widget.filePath).length();
      if (!mounted) return;
      setState(() => _fileBytes = length);
    } catch (_) {
      // 文件缺失 / 无权限：大小保持未知，由加载错误状态说明。
    }
  }

  /// 「地图工具 → 重新加载」：重新从磁盘读取 PCD + 轨迹侧车（复用 [_load]）。
  ///
  /// 已有数据时控制器走**非首次加载**路径：保留相机 / 旋转中心 / 选区 /
  /// 全屏 / 面板，加载期间继续显示旧点云（不闪回 loading / error 页）；
  /// 新数据到达后概览、轨迹侧车与统计自动更新。失败且仍有旧数据时只给
  /// 短提示 `重新加载失败`，不清空当前画面；成功给短提示 `已重新加载`。
  Future<void> _reloadMap() async {
    if (_viewer.isLoading) return;
    await _load();
    if (!mounted) return;
    unawaited(_readFileSize());
    if (_viewer.lastError != null && _viewer.hasData) {
      showCaptureSnack(context, '重新加载失败');
    } else if (_viewer.hasData) {
      showCaptureSnack(context, '已重新加载');
    }
  }

  void _onViewerMessage(String message) {
    final text = message.trim();
    if (text.isEmpty || !mounted) return;
    // v0.33 measurement free-selection: no long SnackBar explanations; keep a
    // short result hint in the compact status pill instead (已选 N 点 / 选区太小).
    if (_measuring) {
      if (text.contains('选区完成') || text.contains('闭环选区内没有点')) {
        setState(() => _measureHint = '已选 ${_viewer.selectedCount} 点');
        return;
      }
      // v0.35 refine selection: empty intersection keeps the previous selection.
      if (text.contains('选区内没有新点')) {
        setState(() => _measureHint = '未选中新点');
        return;
      }
      if (text.contains('绘制点过少') || text.contains('范围过小')) {
        setState(() => _measureHint = '选区太小');
        return;
      }
      if (text.contains('选区') || text.contains('选中')) return;
      // v0.33: pivot feedback SnackBars can cover the bottom-left 选区/JUMP
      // controls; measurement does not need them (keep the canvas clean).
      if (text.contains('旋转中心')) return;
    }
    showCaptureSnack(context, text);
  }

  /// 把控制器 / 解析器的原始错误压缩成一句短提示（不展示长路径 / 堆栈）。
  String _displayError(String? error) {
    var text = (error ?? '').trim();
    for (final prefix in const <String>[
      'PCD 加载失败: Exception: ',
      'PCD 加载失败: ',
      'Exception: ',
    ]) {
      if (text.startsWith(prefix)) {
        text = text.substring(prefix.length).trim();
        break;
      }
    }
    if (text.contains('PCD 文件不存在')) return '文件不存在或已被移动';
    if (text.contains('PCD 文件为空')) return '文件为空';
    if (text.length > 60) return '无法读取该 PCD 文件';
    return text.isEmpty ? '无法读取该 PCD 文件' : text;
  }

  // ---------------------------------------------------------------------------
  // 导航 / 操作
  // ---------------------------------------------------------------------------

  /// 打开指定浮窗（`显示` / `工具`）；同一时间只开一个，已开同一个则保持。
  void _openPanel(_ViewerPanel panel) {
    if (!_viewer.hasData || _panel == panel) return;
    setState(() => _panel = panel);
  }

  void _closeOverlay() {
    if (_panel == null) return;
    setState(() => _panel = null);
  }

  /// `显示` 工具：开 / 关「显示设置」浮窗（只含显示相关控制）。
  void _toggleOverlay() {
    if (_panel == _ViewerPanel.display) {
      _closeOverlay();
    } else {
      _openPanel(_ViewerPanel.display);
    }
  }

  /// `工具` 工具：开 / 关「地图工具」浮窗（自由选区 / 旋转中心 / 重新加载 /
  /// 数据概览）。
  void _toggleMapTools() {
    if (_panel == _ViewerPanel.mapTools) {
      _closeOverlay();
    } else {
      _openPanel(_ViewerPanel.mapTools);
    }
  }

  /// 全屏切换：隐藏顶栏与数据概览，画布铺满；再次点击「退出全屏」恢复。
  /// 只切换布局，不重建控制器、不重新加载点云（视图 / 设置 / 选区保持）。
  void _toggleFullscreen() {
    if (!_viewer.hasData) return;
    setState(() {
      _isFullscreen = !_isFullscreen;
      // 进入 / 退出全屏时若设置面板开着，留在原面板（全屏下也支持）；这里不动。
    });
  }

  /// 退出全屏（系统返回键 / 状态视图返回时使用），恢复顶栏与数据概览。
  void _exitFullscreen() {
    if (!_isFullscreen) return;
    setState(() => _isFullscreen = false);
  }

  /// 返回语义：先关设置面板 → 再退出全屏 → 最后才离开页面。
  /// 窗口模式下顶栏返回箭头使用它；全屏下顶栏隐藏，由系统返回键触发。
  void _handleBack() {
    if (_measuring) {
      if (_measureSelecting) {
        _cancelMeasureRegionSelection();
      } else if (_measureWindowOpen) {
        _closeMeasureWindow();
      } else {
        _exitMeasureMode();
      }
      return;
    }
    if (_overlayOpen) {
      _closeOverlay();
      return;
    }
    if (_isFullscreen) {
      _exitFullscreen();
      return;
    }
    Navigator.of(context).maybePop();
  }

  void _toggleOverview() =>
      setState(() => _overviewExpanded = !_overviewExpanded);

  /// 旋转中心（PCD 源坐标）短文本：`(x, y, z)`。
  String _pivotLabel(PointCloudViewerController c) {
    final pivot = c.pivotSource;
    return '(${pivot.x.toStringAsFixed(2)}, '
        '${pivot.y.toStringAsFixed(2)}, '
        '${pivot.z.toStringAsFixed(2)})';
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final isSide = screen.width > screen.height * 1.15 && screen.width >= 560;
    return PopScope(
      // 面板打开 / 全屏时拦截系统返回：先关面板 → 再退出全屏 → 最后才出页面。
      canPop: !_overlayOpen && !_isFullscreen && !_measuring,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_measuring) {
          if (_measureSelecting) {
            _cancelMeasureRegionSelection();
          } else if (_measureWindowOpen) {
            _closeMeasureWindow();
          } else {
            _exitMeasureMode();
          }
        } else if (_overlayOpen) {
          _closeOverlay();
        } else if (_isFullscreen) {
          _exitFullscreen();
        }
      },
      child: Scaffold(
        key: const ValueKey<String>('pcd-viewer-page'),
        backgroundColor: _isFullscreen ? Colors.black : CaptureColors.surface,
        body: SafeArea(
          // 全屏：不保留任何安全区留白，黑色画布铺满整屏。
          top: !_isFullscreen,
          bottom: false,
          left: !_isFullscreen,
          right: !_isFullscreen,
          child: ListenableBuilder(
            listenable: _viewer,
            builder: (context, _) {
              final c = _viewer;
              final insets = MediaQuery.paddingOf(context);
              final hasData = c.hasData;
              final loading = !hasData && (c.isLoading || !_loadCompleted);
              final failed = !hasData && !loading && c.lastError != null;
              final empty = !hasData && !loading && !failed;
              // 画布上不渲染 LegendCard；右下工具簇与左下分析条在数据就绪且
              // 任一浮窗关闭时显示（窗口 / 全屏同一位置，不因全屏而隐藏）；
              // 浮窗打开时一起让位，避免与右侧面板重叠。
              final showTools = hasData && _panel == null && !_measuring;
              final showAnalysis = hasData && _panel == null && !_measuring;

              return Stack(
                children: <Widget>[
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      // 顶栏 / 概览用 Offstage 隐藏（而不是从 Column 的子节点里移除），
                      // 保持子节点顺序稳定：点云画布的 State 与绘制器在进出全屏时
                      // 被复用，相机 / 旋转中心 / 选区 / 设置全部原样保留，不重新加载。
                      Offstage(
                        offstage: _isFullscreen,
                        child: _ViewerHeader(
                          title: _title,
                          onBack: _handleBack,
                        ),
                      ),
                      Offstage(
                        offstage: _isFullscreen || !hasData,
                        child: hasData
                            ? _OverviewCard(
                                controller: c,
                                fileBytes: _fileBytes,
                                expanded: _overviewExpanded,
                                onToggle: _toggleOverview,
                                pivotLabel: _pivotLabel(c),
                              )
                            : const SizedBox.shrink(),
                      ),
                      Expanded(
                        child: Stack(
                          fit: StackFit.expand,
                          children: <Widget>[
                            const ColoredBox(color: Colors.black),
                            PointCloudViewer(
                              controller: c,
                              // 点击未被设置面板遮挡的画布 → 关闭面板。
                              onTap: _overlayOpen ? _closeOverlay : null,
                              // v0.30: measurement quick tap-to-pick (orbit mode;
                              // fly has its own look layer + crosshair confirm).
                              onTapPosition:
                                  _measuring &&
                                      !_measureFly &&
                                      !_measureSelecting
                                  ? _onMeasureTapAt
                                  : null,
                            ),
                            if (loading || failed || empty)
                              Positioned.fill(
                                child: loading
                                    ? const _ViewerLoadingView()
                                    : failed
                                    ? _ViewerStateView(
                                        key: const ValueKey<String>(
                                          'pcd-viewer-error',
                                        ),
                                        icon: Icons.broken_image_outlined,
                                        title: '加载失败',
                                        message: _displayError(c.lastError),
                                        onRetry: () => unawaited(_load()),
                                        onBack: _handleBack,
                                        retryKey: const ValueKey<String>(
                                          'pcd-viewer-retry',
                                        ),
                                        backKey: const ValueKey<String>(
                                          'pcd-viewer-error-back',
                                        ),
                                      )
                                    : _ViewerStateView(
                                        key: const ValueKey<String>(
                                          'pcd-viewer-empty',
                                        ),
                                        icon: Icons.inbox_outlined,
                                        title: '点云为空',
                                        onRetry: () => unawaited(_load()),
                                        onBack: _handleBack,
                                        retryKey: const ValueKey<String>(
                                          'pcd-viewer-empty-retry',
                                        ),
                                        backKey: const ValueKey<String>(
                                          'pcd-viewer-empty-back',
                                        ),
                                      ),
                              ),
                            if (showAnalysis) _buildAnalysisBar(c, insets),
                            if (showTools) _buildMeasureEntry(c, insets),
                            if (showTools) _buildTools(c, insets),
                            // v0.30 measurement layers. Fly look layer is below
                            // the crosshair overlay & controls; control buttons
                            // sit above it and receive their own touches.
                            if (_measuring && _measureFly && !_measureSelecting)
                              Positioned.fill(
                                child: GestureDetector(
                                  key: const ValueKey<String>(
                                    'measure-look-area',
                                  ),
                                  behavior: HitTestBehavior.opaque,
                                  onPanUpdate: (d) => _onFlyLookDelta(d.delta),
                                ),
                              ),
                            if (_measuring && !_measureSelecting)
                              PcdMeasureOverlay(
                                controller: c,
                                tool: _activeTool,
                                draft: _measureDraft,
                                records: _measureRecords,
                                candidates: _uiPreview != null
                                    ? _uiPreview!.surface.rawCandidates
                                    : (_surfaceModeActive
                                          ? const <ViewerPickCandidate>[]
                                          : _measureCandidates),
                                candidateIndex: _uiPreview != null
                                    ? _previewAnchorIndex(_uiPreview!)
                                    : _measureCandidateIndex,
                                flyMode: _measureFly,
                                showPicker: _measurePickerActive,
                                sectionPreview: _sectionPreview,
                                surfacePreviewSources: _uiPreview != null
                                    ? _uiPreview!.surface.sourcePoints
                                    : const <vm.Vector3>[],
                                surfaceSnapSource: _uiPreview?.result.position,
                                surfaceLabel: _surfacePreview
                                    ? _surfaceHudLabel
                                    : null,
                              ),
                            if (_measuring && _measureFly && !_measureSelecting)
                              PcdMeasureFlyControls(
                                fine: _flyFine,
                                onHoldStart: _startMeasureFlyHold,
                                onHoldEnd: _stopMeasureFlyHold,
                                onToggleFine: _toggleFlyFine,
                                onSpeedTap: _cycleFlySpeed,
                                speedLabel: _formatFlySpeed(
                                  _flySpeedMultipliers[_flySpeedIndex],
                                ),
                              ),
                            // v0.32 compact measurement HUD (no big side panel):
                            // radar at top-left (overlay), small status pill, result/
                            // window pill, separate 选点 FAB, optional 换一个, and a
                            // reset pill in fly mode. The measurement window is a
                            // small floating card hidden by default.
                            if (_measuring && _measureSelecting)
                              Positioned(
                                top: 8,
                                left: 100,
                                right: 100,
                                child: Center(
                                  child: _MeasureSelectionBar(
                                    onCancel: _cancelMeasureRegionSelection,
                                  ),
                                ),
                              ),
                            if (_measuring && !_measureSelecting) ...<Widget>[
                              Positioned(
                                top: 8,
                                left: 100,
                                right: 100,
                                child: Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      PcdMeasureStatusPill(
                                        stepText: _measureStepLabel,
                                        candidateText: _measurePickerActive
                                            ? _measureCandidateLabel
                                            : '',
                                        hasCandidate:
                                            _measurePickerActive &&
                                            (_surfacePreview ||
                                                _featurePick != null ||
                                                (!_surfaceModeActive &&
                                                    _measureCandidates
                                                        .isNotEmpty)),
                                        hint: _measureHint,
                                        note: _surfaceNote,
                                      ),
                                      if (_surfaceModeActive) ...<Widget>[
                                        const SizedBox(height: 5),
                                        CapturePillButton(
                                          key: const ValueKey<String>(
                                            'measure-lock',
                                          ),
                                          label:
                                              _surfaceState.mode ==
                                                  SurfaceSnapMode.auto
                                              ? '锁定'
                                              : '解锁',
                                          icon:
                                              _surfaceState.mode ==
                                                  SurfaceSnapMode.auto
                                              ? Icons.lock_rounded
                                              : Icons.lock_open_rounded,
                                          tone: CaptureButtonTone.surface,
                                          height: 32,
                                          fontSize: 11.5,
                                          radius: 11,
                                          onPressed: _toggleSurfaceLock,
                                        ),
                                      ],
                                      if (_measureFly) ...<Widget>[
                                        const SizedBox(height: 5),
                                        PcdMeasureFovControl(
                                          fovDegrees:
                                              _viewer.firstPersonFovDegrees,
                                          onDecrease: () =>
                                              _changeMeasureFov(-5),
                                          onIncrease: () =>
                                              _changeMeasureFov(5),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                              if (!_measureWindowOpen)
                                Positioned(
                                  right: 10,
                                  top: 8,
                                  child: PcdMeasureWindowToggle(
                                    resultName: _measureRecords.isEmpty
                                        ? null
                                        : _measureRecords.last.name,
                                    resultValue: _measureRecords.isEmpty
                                        ? null
                                        : _measureRecords.last.value,
                                    onTap: _toggleMeasureWindow,
                                  ),
                                ),
                              if (_measurePickerActive)
                                Positioned(
                                  right: 12,
                                  bottom: 10,
                                  child: PcdMeasureConfirmFab(
                                    onPressed: _confirmMeasurePoint,
                                    enabled: _confirmMeasurementEnabled,
                                  ),
                                )
                              else if (_activeTool == MeasureTool.volume ||
                                  _activeTool == MeasureTool.section)
                                Positioned(
                                  right: 12,
                                  bottom: 10,
                                  child: PcdMeasureConfirmFab(
                                    buttonKey: const ValueKey<String>(
                                      'measure-calc-fab',
                                    ),
                                    label: '计算',
                                    icon: Icons.functions_rounded,
                                    semanticLabel: '计算',
                                    onPressed: _calculateActiveTool,
                                  ),
                                ),
                              // v0.38/0.41: 俯/侧 两个小辅助视图留在底部中央。表面
                              // 预览模式：中心=当前表面 snap 点；青色环=当前表面成员；
                              // 橙环=其它有效表面的 snap 点；特征菱形/回退原始候选不变。
                              if (_measurePickerActive &&
                                  (_surfacePreview ||
                                      (!_surfaceModeActive &&
                                          _measureCandidates.isNotEmpty)))
                                Positioned(
                                  left: 0,
                                  right: 0,
                                  bottom: 10,
                                  child: Center(
                                    child: Builder(
                                      builder: (_) {
                                        final preview = _uiPreview;
                                        if (preview != null) {
                                          final st = _surfaceState;
                                          return PcdPickAuxViews(
                                            points: _getAuxRange(),
                                            up: _viewer.upSource,
                                            center: preview.result.position,
                                            otherCandidates: <vm.Vector3>[
                                              for (final o in st.options)
                                                if (!_isPreviewSurface(
                                                  o.surface,
                                                  preview,
                                                ))
                                                  o.snapPosition,
                                            ],
                                            features: _pickFeatures,
                                            activeFeature: _featurePick,
                                            highlightedSurfaceSources:
                                                preview.surface.sourcePoints,
                                            halfExtent: 0.8,
                                          );
                                        }
                                        final activeIdx = _measureCandidateIndex
                                            .clamp(
                                              0,
                                              _measureCandidates.length - 1,
                                            );
                                        return PcdPickAuxViews(
                                          points: _getAuxRange(),
                                          up: _viewer.upSource,
                                          center: _measureCandidates[activeIdx]
                                              .sourcePosition,
                                          otherCandidates: <vm.Vector3>[
                                            for (
                                              var i = 0;
                                              i < _measureCandidates.length;
                                              i++
                                            )
                                              if (i != activeIdx)
                                                _measureCandidates[i]
                                                    .sourcePosition,
                                          ],
                                          features: _pickFeatures,
                                          activeFeature: _featurePick,
                                          halfExtent: 0.8,
                                        );
                                      },
                                    ),
                                  ),
                                ),
                              // v0.38 完成按钮移到左列（主屏底部中央让给俯/侧小视图）；
                              // 飞行：复位10 / 特征52 / 完成94；环绕：特征10 / 完成52。
                              if (_measurePickerActive &&
                                  _activeTool == MeasureTool.area &&
                                  _measureDraft.length >= 3)
                                Positioned(
                                  left: 12,
                                  bottom: _measureFly ? 94 : 52,
                                  child: CapturePillButton(
                                    key: const ValueKey<String>(
                                      'measure-finish',
                                    ),
                                    label: '完成',
                                    icon: Icons.check_rounded,
                                    tone: CaptureButtonTone.surface,
                                    height: 36,
                                    fontSize: 12,
                                    radius: 12,
                                    onPressed: _finishAreaMeasurement,
                                  ),
                                ),
                              // Legacy raw-candidate / P2 feature cycling stays
                              // only outside reliable-surface mode.
                              if (_measurePickerActive &&
                                  (_featurePick != null ||
                                      (!_surfaceModeActive &&
                                          _measureCandidates.length > 1)))
                                Positioned(
                                  right: 90,
                                  bottom: 22,
                                  child: PcdMeasureCycleButton(
                                    onTap: _cycleMeasureCandidate,
                                  ),
                                ),
                              // v0.41 surface switcher: prev/next are SurfaceCandidate
                              // steps supplied by SurfacePickService (UI never sorts).
                              // Shown only with >1 valid surfaces; manual choice also
                              // exposes a compact 自动 (back to auto) pill.
                              if (_surfaceModeActive && _surfaceState.canSwitch)
                                Positioned(
                                  right: 90,
                                  bottom: 22,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      PcdSurfaceSwitchButton(
                                        buttonKey: const ValueKey<String>(
                                          'measure-surface-prev',
                                        ),
                                        icon: Icons.chevron_left_rounded,
                                        semanticLabel: '上一个表面',
                                        onTap: _selectPreviousSurface,
                                      ),
                                      const SizedBox(width: 6),
                                      PcdSurfaceSwitchButton(
                                        buttonKey: const ValueKey<String>(
                                          'measure-surface-next',
                                        ),
                                        icon: Icons.chevron_right_rounded,
                                        semanticLabel: '下一个表面',
                                        onTap: _selectNextSurface,
                                      ),
                                      if (_surfaceState
                                          .isManualOverride) ...<Widget>[
                                        const SizedBox(width: 6),
                                        CapturePillButton(
                                          key: const ValueKey<String>(
                                            'measure-surface-auto',
                                          ),
                                          label: '自动',
                                          icon: Icons.auto_mode_rounded,
                                          tone: CaptureButtonTone.surface,
                                          height: 32,
                                          fontSize: 11,
                                          radius: 11,
                                          onPressed:
                                              _clearManualSurfaceSelection,
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              // P2 特征候选：首次点按进入（最高），再点回准星；
                              // 激活时「换一个」切换下一特征（最高/最低/OBB角点/轮廓）。
                              if (_measurePickerActive && !_measureWindowOpen)
                                Positioned(
                                  left: 12,
                                  bottom: _measureFly ? 52 : 10,
                                  child: CapturePillButton(
                                    key: const ValueKey<String>(
                                      'measure-feature',
                                    ),
                                    label: _featurePick == null ? '特征' : '回准星',
                                    icon: _featurePick == null
                                        ? Icons.auto_awesome_rounded
                                        : Icons.gps_fixed_rounded,
                                    tone: CaptureButtonTone.surface,
                                    height: 36,
                                    fontSize: 12,
                                    radius: 12,
                                    onPressed: _toggleFeaturePick,
                                  ),
                                ),
                              // v0.34: 选区按钮在屏幕右侧中部（竖排：选区/继续选 +
                              // 清除）；窗口打开时让位。v0.33 的「近看 1m」已按
                              // 用户反馈移除；飞行复位移到左下（雷达下方、D-pad 左侧）。
                              if (!_measureWindowOpen)
                                Positioned(
                                  right: 10,
                                  top: 0,
                                  bottom: 0,
                                  child: Center(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: <Widget>[
                                        CapturePillButton(
                                          key: const ValueKey<String>(
                                            'measure-region',
                                          ),
                                          label: c.hasSelection ? '继续选' : '选区',
                                          icon: Icons.gesture_rounded,
                                          tone: CaptureButtonTone.surface,
                                          height: 38,
                                          fontSize: 12,
                                          radius: 13,
                                          onPressed: _measureRegionAction,
                                        ),
                                        if (c.hasSelection) ...<Widget>[
                                          const SizedBox(height: 5),
                                          CapturePillButton(
                                            key: const ValueKey<String>(
                                              'measure-region-clear',
                                            ),
                                            label: '清除',
                                            icon: Icons.close_rounded,
                                            tone: CaptureButtonTone.surface,
                                            height: 32,
                                            fontSize: 11.5,
                                            radius: 11,
                                            onPressed: _clearMeasureRegion,
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ),
                              if (_measureFly && !_measureSelecting)
                                Positioned(
                                  left: 12,
                                  bottom: 10,
                                  child: CapturePillButton(
                                    key: const ValueKey<String>(
                                      'measure-fly-reset',
                                    ),
                                    label: '复位',
                                    icon: Icons.my_location_rounded,
                                    tone: CaptureButtonTone.surface,
                                    height: 34,
                                    fontSize: 11.5,
                                    radius: 11,
                                    onPressed: _resetFlyView,
                                  ),
                                ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (_overlayOpen)
                    _buildOverlayPanel(
                      size: screen,
                      isSide: isSide,
                      insets: insets,
                    ),
                  if (_measuring && _measureWindowOpen && !_measureSelecting)
                    _buildMeasureWindow(size: screen, insets: insets),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// 左下角共享分析工具条（v0.26，[ViewerAnalysisBar]）：仅 `聚焦`（聚焦时
  /// `清除` + `退出` + 状态说明）与 `回到第一人称`（仅当有完整设备位姿且已
  /// 因手动拖动离开第一人称）。放在右下四工具行的**上方**（bottom = 60），
  /// 与工具不重叠；宽限制 430，窄屏 / 1.3× 由组件内部 [Wrap] 自行换行；
  /// 浮窗打开时与工具一起让位。不传 `onReturnToFirstPerson` → 组件内部调用
  /// `controller.setFollowEnabled(true)`：回看回到**原点第一人称**。
  /// 聚焦只影响高亮颜色，从不修改点云 / 不重载 / 不重新解析；
  /// 聚焦模式下轻点画布由 [PointCloudViewer] 转发 `controller.focusAt`。
  Widget _buildAnalysisBar(PointCloudViewerController c, EdgeInsets insets) {
    return Positioned(
      left: 12 + insets.left,
      right: 12 + insets.right,
      bottom: 60 + insets.bottom,
      child: Align(
        alignment: Alignment.bottomLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 430),
          // 窗口模式画布较矮（800×360 + 1.3× 时仅 ~237 高），用紧凑分析条
          // （更小内边距 / 字号）；只有 Focus 按钮 + 状态，空间充足。
          child: ViewerAnalysisBar(controller: c, compact: !_isFullscreen),
        ),
      ),
    );
  }

  /// v0.30 测量入口：独立的左下浮动胶囊（不加入右下四工具簇，避免破坏
  /// 既有布局/工具数量；也不与 bottom=60 的分析条重叠）。仅数据就绪且
  /// 没有浮窗/测量模式时显示。
  Widget _buildMeasureEntry(PointCloudViewerController c, EdgeInsets insets) {
    return Positioned(
      left: 12 + insets.left,
      bottom: 12 + insets.bottom,
      child: Semantics(
        button: true,
        label: '打开测量（准星选点 + 两点长度）',
        child: Material(
          color: CaptureColors.surface,
          borderRadius: BorderRadius.circular(14),
          elevation: 0,
          child: InkWell(
            key: const ValueKey<String>('pcd-viewer-measure'),
            onTap: _enterMeasureMode,
            borderRadius: BorderRadius.circular(14),
            child: Container(
              height: 40,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: CaptureColors.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: CaptureColors.borderStrong),
                boxShadow: const <BoxShadow>[
                  BoxShadow(
                    color: Color(0x1A000000),
                    blurRadius: 10,
                    offset: Offset(0, 3),
                  ),
                ],
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    Icons.straighten_rounded,
                    size: 18,
                    color: CaptureColors.primary,
                  ),
                  SizedBox(width: 6),
                  Text(
                    '测量',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      height: 1.2,
                      color: CaptureColors.primary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 右下角常驻浮动工具簇（窗口 / 全屏同一位置）：
  /// `工具` · `显示` · `全屏` / `退出全屏`（3 个；适配已按用户要求移除，分享保持移除）。
  /// 直接可见、无需先开菜单；用 [Wrap] 在极窄 / 大字体下自动换行并保持
  /// 右对齐，避免横向溢出。`工具` 打开「地图工具」浮窗，`显示` 打开只含
  /// 显示控制的「显示设置」浮窗。
  Widget _buildTools(PointCloudViewerController c, EdgeInsets insets) {
    final maxWidth = math.min(520.0, MediaQuery.sizeOf(context).width - 24);
    return Positioned(
      right: 12 + insets.right,
      bottom: 12 + insets.bottom,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Wrap(
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            CapturePillButton(
              key: const ValueKey<String>('pcd-viewer-map-tools'),
              label: '工具',
              icon: Icons.handyman_rounded,
              height: 40,
              radius: 14,
              onPressed: _toggleMapTools,
            ),
            CapturePillButton(
              key: const ValueKey<String>('pcd-viewer-display'),
              label: '显示',
              icon: Icons.tune_rounded,
              height: 40,
              radius: 14,
              onPressed: _toggleOverlay,
            ),
            CapturePillButton(
              key: const ValueKey<String>('pcd-viewer-fullscreen'),
              label: _isFullscreen ? '退出全屏' : '全屏',
              icon: _isFullscreen
                  ? Icons.fullscreen_exit_rounded
                  : Icons.fullscreen_rounded,
              tone: CaptureButtonTone.surface,
              height: 40,
              radius: 14,
              onPressed: _toggleFullscreen,
            ),
          ],
        ),
      ),
    );
  }

  /// v0.32 测量悬浮窗：小型浮动卡片（默认隐藏，右上结果胶囊点开）；非模态，
  /// 不挡准星/雷达/选点 FAB。只保留核心：长度、吸附、相机、撤销/清空/退出、记录。
  Widget _buildMeasureWindow({required Size size, required EdgeInsets insets}) {
    final width = math.min(270.0, math.max(200.0, size.width - 32));
    final maxHeight = math.min(232.0, math.max(120.0, size.height - 150));
    return Positioned(
      right: 8 + insets.right,
      top: 52 + insets.top,
      width: width,
      child: Material(
        key: const ValueKey<String>('pcd-measure-window'),
        color: const Color(0xFFFCFDFE),
        elevation: 6,
        shadowColor: const Color(0x55000000),
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 4, 4),
                child: Row(
                  children: <Widget>[
                    const Icon(
                      Icons.straighten_rounded,
                      size: 16,
                      color: CaptureColors.primary,
                    ),
                    const SizedBox(width: 5),
                    const Text(
                      '测量',
                      key: ValueKey<String>('measure-window-title'),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: CaptureColors.text,
                      ),
                    ),
                    const Spacer(),
                    Semantics(
                      button: true,
                      label: '收起测量窗口',
                      child: InkWell(
                        key: const ValueKey<String>('measure-window-close'),
                        onTap: _closeMeasureWindow,
                        borderRadius: BorderRadius.circular(16),
                        child: const SizedBox(
                          width: 34,
                          height: 34,
                          child: Icon(
                            Icons.close_rounded,
                            size: 19,
                            color: CaptureColors.muted,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: PcdMeasurePanel(
                  activeTool: _activeTool,
                  flyMode: _measureFly,
                  draft: _measureDraft,
                  records: _measureRecords,
                  snapRadius: _measureSnapRadius,
                  hasSelection: _viewer.hasSelection,
                  selectedPointCount: _viewer.selectedCount,
                  allPointCount: _viewer.displayPointCount,
                  volumeMethod: _volumeMethod,
                  heightBaseMode: _heightBaseMode,
                  heightBaseOverride: _heightBaseOverride,
                  heightGridMeters: _heightGridMeters,
                  heightTopPercentile: _heightTopPercentile,
                  sectionAxis: _sectionAxis,
                  sectionPosition: _sectionPosition,
                  sectionThickness: _sectionThickness,
                  sectionPreviewPointCount: _sectionPreview?.pointCount ?? 0,
                  onTool: _setMeasureTool,
                  onCameraMode: _onMeasureCameraMode,
                  onUndo: _undoMeasure,
                  onClear: _clearMeasure,
                  onSnapCycle: _cycleMeasureSnap,
                  onDeleteRecord: _deleteMeasureRecord,
                  onExit: _exitMeasureMode,
                  onVolumeMethod: _setVolumeMethod,
                  onHeightBaseMode: _setHeightBaseMode,
                  onHeightBaseDec: () => _adjustHeightBase(-0.05),
                  onHeightBaseInc: () => _adjustHeightBase(0.05),
                  onHeightBaseAuto: _autoHeightBase,
                  onHeightGrid: _setHeightGrid,
                  onHeightTopPercentile: _setHeightTopPercentile,
                  onSectionAxis: _setSectionAxis,
                  onSectionPosDec: () =>
                      _nudgeSectionPosition(-_sectionStepMeters),
                  onSectionPosInc: () =>
                      _nudgeSectionPosition(_sectionStepMeters),
                  onSectionThickness: _setSectionThickness,
                  onCalculate: _calculateActiveTool,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 非模态右侧浮窗：横屏右侧停靠（几乎全高），极窄时贴底；窗口 / 全屏
  /// 均可用，位置避开全屏时的系统栏安全区。按 [_panel] 渲染：
  ///  * `显示` → 标题 `显示设置` + `ViewerSettingsPanel(includeMapTools: false)`
  ///    （仅点云显示 / 点云密度 / 恢复默认）；
  ///  * `工具` → 标题 `地图工具` + [MapToolsPanel]（自由选区 / 旋转中心 /
  ///    重新加载 / 数据概览）。
  Widget _buildOverlayPanel({
    required Size size,
    required bool isSide,
    required EdgeInsets insets,
  }) {
    final isMapTools = _panel == _ViewerPanel.mapTools;
    final panel = OverlayPanel(
      key: const ValueKey<String>('pcd-viewer-overlay-panel'),
      title: isMapTools ? '地图工具' : '显示设置',
      onBack: _closeOverlay,
      onClose: _closeOverlay,
      side: isSide,
      child: isMapTools
          ? MapToolsPanel(
              key: const ValueKey<String>('pcd-viewer-map-tools-panel'),
              controller: _viewer,
              onReload: _reloadMap,
              reloading: _viewer.isLoading,
              // 开始 / 退出选区后关闭面板，让画布无遮挡；再次点「工具」可
              // 清除选区或退出选区。
              onRequestClose: _closeOverlay,
            )
          : ViewerSettingsPanel(
              key: const ValueKey<String>('pcd-viewer-display-panel'),
              controller: _viewer,
              includeMapTools: false,
            ),
    );
    if (isSide) {
      final width = (size.width * 0.47).clamp(300.0, 380.0).toDouble();
      return Positioned(
        top: 6 + insets.top,
        bottom: 8 + insets.bottom,
        right: 8 + insets.right,
        width: width,
        child: panel,
      );
    }
    final maxHeight = math.min(
      size.height * 0.72,
      math.max(240.0, size.height - 24),
    );
    return Positioned(
      left: 10 + insets.left,
      right: 10 + insets.right,
      bottom: 10 + insets.bottom,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: panel,
      ),
    );
  }
}

/// 窗口模式的白色顶栏：仅返回箭头 + 文件名。
///
/// 适配 / 显示 / 全屏全部收进右下角常驻工具簇（不再放顶栏图标）。
/// 全屏模式下整个顶栏隐藏（黑色画布铺满整屏）。
class _ViewerHeader extends StatelessWidget {
  const _ViewerHeader({required this.title, required this.onBack});

  final String title;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: CaptureColors.surface,
      padding: const EdgeInsets.fromLTRB(4, 4, 8, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          CaptureIconButton(
            key: const ValueKey<String>('pcd-viewer-back'),
            icon: Icons.arrow_back_rounded,
            tooltip: '返回',
            semanticLabel: '返回地图',
            onPressed: onBack,
            color: CaptureColors.text,
            size: 44,
            iconSize: 24,
          ),
          const SizedBox(width: 2),
          Expanded(
            child: Text(
              title,
              key: const ValueKey<String>('pcd-viewer-title'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 21,
                fontWeight: FontWeight.w600,
                height: 1.2,
                letterSpacing: -0.1,
                color: CaptureColors.text,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 白色 `数据概览` 卡片：`原始: N · 显示: M`；点按展开更多事实（渲染 / 大小 /
/// 格式 / 旋转中心 / 着色 / 轨迹）。全部为实时数值，无说明文案；`轨迹` 仅在
/// 侧车轨迹已加载（≥ 2 个有效点）时出现，值为 `N 点`。
class _OverviewCard extends StatelessWidget {
  const _OverviewCard({
    required this.controller,
    required this.fileBytes,
    required this.expanded,
    required this.onToggle,
    required this.pivotLabel,
  });

  final PointCloudViewerController controller;
  final int? fileBytes;
  final bool expanded;
  final VoidCallback onToggle;
  final String pivotLabel;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final bytes = fileBytes;
    final dataType = c.dataType.trim();
    final summary =
        '原始: ${formatThousands(c.sourcePointCount)} · 显示: ${formatThousands(c.displayPointCount)}';
    return Container(
      key: const ValueKey<String>('pcd-viewer-overview'),
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      decoration: captureCardDecoration(),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: const ValueKey<String>('pcd-viewer-overview-toggle'),
          borderRadius: BorderRadius.circular(CaptureRadii.card),
          onTap: onToggle,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 7, 10, 7),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          const Text(
                            '数据概览',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              height: 1.25,
                              color: CaptureColors.text,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            summary,
                            key: const ValueKey<String>('pcd-viewer-info'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                              height: 1.3,
                              color: CaptureColors.muted,
                              fontFeatures: <FontFeature>[
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(
                      expanded
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      size: 22,
                      color: CaptureColors.muted,
                    ),
                  ],
                ),
                if (expanded) ...<Widget>[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 14,
                    runSpacing: 4,
                    children: <Widget>[
                      _OverviewFact(
                        valueKey: const ValueKey<String>(
                          'pcd-viewer-fact-render',
                        ),
                        label: '提交',
                        value: formatThousands(c.submittedPointCount),
                      ),
                      _OverviewFact(
                        valueKey: const ValueKey<String>(
                          'pcd-viewer-fact-size',
                        ),
                        label: '大小',
                        value: bytes == null ? '—' : formatBytes(bytes),
                      ),
                      _OverviewFact(
                        valueKey: const ValueKey<String>(
                          'pcd-viewer-fact-format',
                        ),
                        label: '格式',
                        value: dataType.isEmpty ? '—' : dataType.toUpperCase(),
                      ),
                      _OverviewFact(
                        valueKey: const ValueKey<String>(
                          'pcd-viewer-fact-pivot',
                        ),
                        label: '旋转中心',
                        value: pivotLabel,
                      ),
                      // 着色方式跟随当前 ViewerSettings：距离着色（默认，彩虹）/
                      // 高度着色 / 单色；这里不展示近 / 远距离或 RGB 标签。
                      _OverviewFact(
                        valueKey: const ValueKey<String>(
                          'pcd-viewer-fact-color',
                        ),
                        label: '着色',
                        value: c.settings.colorMode.label,
                      ),
                      // v0.33: 轨迹默认隐藏；概览「轨迹」事实也仅在显示开关打开
                      // 且侧车已加载（≥ 2 点）时出现（打开 显示 → 轨迹 后可见）。
                      if (c.hasTrajectory && c.settings.showTrajectory)
                        _OverviewFact(
                          valueKey: const ValueKey<String>(
                            'pcd-viewer-fact-trajectory',
                          ),
                          label: '轨迹',
                          value: '${formatThousands(c.trajectoryPointCount)} 点',
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 概览展开后的一项事实：`标签: 值`（值是独立的 [Text]，key 便于自动化读取）。
class _OverviewFact extends StatelessWidget {
  const _OverviewFact({
    required this.label,
    required this.value,
    required this.valueKey,
  });

  final String label;
  final String value;
  final Key valueKey;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          '$label: ',
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            height: 1.35,
            color: CaptureColors.muted,
          ),
        ),
        Text(
          value,
          key: valueKey,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            height: 1.35,
            color: CaptureColors.textSoft,
            fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

/// 加载中占位（浅色、无说明文案；不拦截顶栏返回）。
class _ViewerLoadingView extends StatelessWidget {
  const _ViewerLoadingView();

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: CaptureColors.bg,
      child: Center(
        child: SizedBox(
          width: 28,
          height: 28,
          child: CircularProgressIndicator(
            strokeWidth: 2.6,
            color: CaptureColors.primary,
          ),
        ),
      ),
    );
  }
}

/// 加载失败 / 空点云时的浅色占位：图标 + 短标题 + 可选短错误 + 重试 / 返回。
class _ViewerStateView extends StatelessWidget {
  const _ViewerStateView({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    required this.onRetry,
    required this.onBack,
    required this.retryKey,
    required this.backKey,
  });

  final IconData icon;
  final String title;
  final String? message;
  final VoidCallback onRetry;
  final VoidCallback onBack;
  final Key retryKey;
  final Key backKey;

  @override
  Widget build(BuildContext context) {
    final detail = message?.trim() ?? '';
    return ColoredBox(
      color: CaptureColors.bg,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 40, color: CaptureColors.faint),
              const SizedBox(height: 8),
              Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  height: 1.3,
                  color: CaptureColors.text,
                ),
              ),
              if (detail.isNotEmpty) ...<Widget>[
                const SizedBox(height: 4),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Text(
                    detail,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w400,
                      height: 1.45,
                      color: CaptureColors.muted,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: <Widget>[
                  CapturePillButton(
                    key: retryKey,
                    label: '重试',
                    icon: Icons.refresh_rounded,
                    height: 40,
                    onPressed: onRetry,
                  ),
                  CapturePillButton(
                    key: backKey,
                    label: '返回',
                    icon: Icons.arrow_back_rounded,
                    tone: CaptureButtonTone.surface,
                    height: 40,
                    onPressed: onBack,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// v0.33 compact free-selection prompt: one short label + 取消, no tutorial copy.
class _MeasureSelectionBar extends StatelessWidget {
  const _MeasureSelectionBar({required this.onCancel});

  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
      decoration: BoxDecoration(
        color: const Color(0xD90B1220),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Icon(Icons.gesture_rounded, size: 16, color: kMeasureAccent),
          const SizedBox(width: 6),
          const Text(
            '绘制选区',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
          const SizedBox(width: 6),
          Semantics(
            button: true,
            label: '取消选区',
            child: InkWell(
              key: const ValueKey<String>('measure-selection-cancel'),
              onTap: onCancel,
              borderRadius: BorderRadius.circular(14),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                child: Text(
                  '取消',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: kMeasureAccent,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
