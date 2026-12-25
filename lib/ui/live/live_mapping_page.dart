import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../acquisition/capture_acquisition.dart';
import '../../core/formatters.dart';
import '../../task/mapping_task_controller.dart';
import '../../task/task_phase.dart';
import '../../theme.dart';
import '../../viewer/point_cloud_viewer.dart';
import '../viewer_analysis_bar.dart';
import '../viewer_settings_page.dart';
import '../widgets/overlay_panel.dart';
import 'live_control_panel.dart';
import 'live_controls.dart';
import 'live_hud.dart';
import 'live_start_card.dart';
import 'live_widgets.dart';
import 'result_panel.dart';
import 'task_status_panel.dart';

/// What is currently open over the canvas. At most one at a time; all are
/// non-modal in-page `Stack` children (no routes / barriers / BottomSheets), so
/// the uncovered canvas stays interactive and a tap on it closes the overlay.
enum _LiveOverlay { display, status, result, control }

/// Live capture / mapping page — Capture-style, landscape-only fusion of radar
/// acquisition and the shared PCD viewer.
///
/// Two layouts:
///
///  * **Idle** (phase == idle): white left start card (status + 状态, 实时建图 /
///    保存录包 switch, green 开始建图/开始录包) beside a white viewer card with
///    the black canvas (or the light `等待数据输入` placeholder while empty). No
///    engine selector, no 导入测试, no replay-speed chips; no prose.
///  * **Fullscreen** (`fullscreen == true && phase != idle`, driven by AppShell
///    for the whole mapping/result lifetime): the black [PointCloudViewer] fills
///    the page edge to edge and the centre/left is pure canvas. Chrome sits at
///    the two top corners: the 「控制」 pill (`live-control-button`, top-left)
///    and, at the top-right, the modeling-info rail — **collapsed by default**
///    to a compact `数据` pill (`live-info-toggle` / `live-info-collapsed`) so
///    the canvas stays clean; tapping it expands the narrow vertical rail
///    (`live-right-info`, flush right: 收起 toggle, status pill, 用时, 任务,
///    replay progress, each metric on its own row). The state resets to
///    collapsed on every new task / idle, persists across overlays, and the
///    toggle also works while the `控制` panel is open.
///    No legend, no bottom rail. The `控制` panel opens left-docked beside the
///    rail: metrics, replay progress, elapsed + task name, replay-speed chips
///    **only while an active replay is capturing**, amber stop, 状态 · 显示 ·
///    适配 · 退出全屏; terminal state adds 再次建图/再次录包/重试, 查看地图/查看文件,
///    切换模式 (no 导入测试, no speed chips). The auto-opened result is a
///    right-docked compact white card; X / back / map tap dismisses it.
///  * **Windowed active/terminal** (`fullscreen == false`, e.g. after 退出全屏):
///    the regular left control card (HUD / terminal dock) beside the viewer
///    card, with a 全屏 button (`live-enter-fullscreen`) to re-enter fullscreen.
///    The 适配 / 显示 rail sits on the viewer card. During an active replay the
///    HUD offers the same 回放速度 chips as the fullscreen 控制 panel.
///
/// `onExitFullscreen` / `onEnterFullscreen` are wired by AppShell (which hides
/// the top tab bar while fullscreen). Replay tests are started from the 文件 tab
/// → 录包卡片 → 回放测试 (AppShell `_onReplayFile` → `task.startReplay`); the
/// mapping page itself has no import/picker path.
class LiveMappingPage extends StatefulWidget {
  const LiveMappingPage({
    super.key,
    required this.task,
    this.onOpenLibrary,
    this.onOpenFiles,
    this.fullscreen = false,
    this.onEnterFullscreen,
    this.onExitFullscreen,
  });

  final MappingTaskController task;

  /// 查看地图 — navigates to the saved-map library (live / replay results).
  final VoidCallback? onOpenLibrary;

  /// 查看文件 — navigates to the file manager (saved `.zz` archives).
  final VoidCallback? onOpenFiles;

  /// Host-controlled fullscreen mode (AppShell hides its tab bar and passes
  /// `true` while a task is running / showing a result). Only takes effect
  /// when the task is not idle.
  final bool fullscreen;

  /// 全屏 — re-enter fullscreen from the windowed active/terminal layout.
  final VoidCallback? onEnterFullscreen;

  /// 退出全屏 — leave fullscreen from the floating control panel.
  final VoidCallback? onExitFullscreen;

  @override
  State<LiveMappingPage> createState() => _LiveMappingPageState();
}

class _LiveMappingPageState extends State<LiveMappingPage> {
  _LiveOverlay? _overlay;

  /// Fullscreen right modeling-info rail expanded? Collapsed by default so the
  /// canvas stays clean; reset when a new task starts / returns to idle;
  /// persists across overlays (状态/显示/result hide it, then it comes back as
  /// it was).
  bool _infoExpanded = false;

  late TaskPhase _lastPhase;
  StreamSubscription<String>? _taskMessageSub;
  StreamSubscription<String>? _viewerMessageSub;

  MappingTaskController get _task => widget.task;
  bool get _fullscreenActive =>
      widget.fullscreen && _task.phase != TaskPhase.idle;

  @override
  void initState() {
    super.initState();
    _bindTask();
    _lastPhase = _task.phase;
    if (_lastPhase.isTerminal) _overlay = _LiveOverlay.result;
  }

  void _bindTask() {
    _task.addListener(_onTaskChanged);
    _taskMessageSub = _task.messages.listen(_showMessage);
    _viewerMessageSub = _task.viewer.messages.listen(_showMessage);
  }

  void _unbindTask() {
    _task.removeListener(_onTaskChanged);
    _taskMessageSub?.cancel();
    _viewerMessageSub?.cancel();
    _taskMessageSub = null;
    _viewerMessageSub = null;
  }

  @override
  void didUpdateWidget(covariant LiveMappingPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.task, widget.task)) return;
    oldWidget.task.removeListener(_onTaskChanged);
    _taskMessageSub?.cancel();
    _viewerMessageSub?.cancel();
    _lastPhase = _task.phase;
    _overlay = _lastPhase.isTerminal ? _LiveOverlay.result : null;
    _bindTask();
  }

  @override
  void dispose() {
    _unbindTask();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Task phase transitions
  // ---------------------------------------------------------------------------

  void _onTaskChanged() {
    if (!mounted) return;
    final phase = _task.phase;
    if (phase == _lastPhase) return;
    final previous = _lastPhase;
    _lastPhase = phase;

    if (phase.isTerminal && !previous.isTerminal) {
      // Finished (completed or failed): open the dismissible result overlay
      // (replacing a control/status/display overlay if one was open) and drop
      // any transient SnackBar.
      ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
      setState(() => _overlay = _LiveOverlay.result);
      return;
    }
    if (phase == TaskPhase.starting || phase == TaskPhase.capturing) {
      // New task started (again / retry / replay): show the live canvas and
      // start with the right data rail collapsed again (clean canvas).
      if (phase == TaskPhase.starting) _infoExpanded = false;
      if (_overlay != null) setState(() => _overlay = null);
      return;
    }
    if (phase == TaskPhase.stopping) {
      // Keep an open control / status overlay so the disabled
      // 正在收尾并保存… stop state stays visible until the result opens.
      return;
    }
    if (phase == TaskPhase.idle) {
      // clearResult(): back to the idle start card + host tabs; data rail
      // collapsed again for the next task.
      _infoExpanded = false;
      if (_overlay != null) setState(() => _overlay = null);
    }
  }

  /// 数据 / 收起 — expand or collapse the fullscreen right modeling-info rail.
  /// Works while the left-docked 控制 panel is open too.
  void _toggleInfo() => setState(() => _infoExpanded = !_infoExpanded);

  /// Top-right corner of the fullscreen canvas: the compact `数据` pill while the
  /// rail is collapsed (default), or the expanded vertical rail card (which
  /// carries its own `收起` toggle at the top).
  Widget _buildRightInfoCorner(double pageWidth) {
    if (_infoExpanded) {
      return SizedBox(
        width: _infoWidthFor(pageWidth),
        child: _RightInfoRail(task: _task, onToggle: _toggleInfo),
      );
    }
    return _InfoCollapsedPill(onTap: _toggleInfo);
  }

  // ---------------------------------------------------------------------------
  // Overlay / fullscreen state
  // ---------------------------------------------------------------------------

  void _openOverlay(_LiveOverlay overlay) {
    if (!mounted) return;
    // Never let a transient SnackBar linger over a panel's header/actions.
    ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    setState(() => _overlay = overlay);
  }

  void _closeOverlay() {
    if (!mounted || _overlay == null) return;
    setState(() => _overlay = null);
  }

  void _toggleStatus() {
    if (!mounted) return;
    if (_overlay == _LiveOverlay.status) {
      _closeOverlay();
    } else {
      _openOverlay(_LiveOverlay.status);
    }
  }

  void _openControl() => _openOverlay(_LiveOverlay.control);

  void _openDisplay() => _openOverlay(_LiveOverlay.display);

  void _openStatus() => _openOverlay(_LiveOverlay.status);

  void _fitViewer() => _task.viewer.resetView();

  /// 退出全屏 from the floating control panel: close the panel, then let
  /// AppShell show the tab bar + windowed left-panel layout again.
  void _exitFullscreen() {
    _closeOverlay();
    widget.onExitFullscreen?.call();
  }

  // ---------------------------------------------------------------------------
  // Commands
  // ---------------------------------------------------------------------------

  void _selectMode(CaptureOutputMode mode) {
    if (_task.isActive) return;
    _task.setMode(mode);
  }

  void _start() {
    if (!_task.canStart) return;
    unawaited(_task.startTask());
  }

  void _stop() {
    if (!_task.canStop) return;
    unawaited(_task.stopTask());
  }

  /// 再次建图 / 再次录包 / 重试: restart the task. Replay tasks replay the
  /// last recording again (`retryReplay`); live/archive clear the result and
  /// start the same mode immediately.
  void _againOrRetry() {
    final task = _task;
    if (task.isReplay && task.lastReplayPath != null) {
      unawaited(task.retryReplay());
      return;
    }
    if (!task.bootstrapped || task.bootstrapping || task.isActive) return;
    task.clearResult();
    unawaited(task.startTask());
  }

  /// 切换模式: clear the result and return to the idle start card (viewer keeps
  /// the final cloud; AppShell auto-shows the tabs again because phase == idle).
  void _changeMode() {
    if (_task.isActive) return;
    _task.clearResult();
  }

  void _openLibrary() {
    _closeOverlay();
    widget.onOpenLibrary?.call();
  }

  void _openFiles() {
    _closeOverlay();
    widget.onOpenFiles?.call();
  }

  VoidCallback? get _openResultCallback {
    final live = _task.mode == CaptureOutputMode.liveMapping;
    if (live) {
      return widget.onOpenLibrary == null ? null : _openLibrary;
    }
    return widget.onOpenFiles == null ? null : _openFiles;
  }

  /// 查看地图/查看文件 for terminal views: hidden for a failed task without a
  /// saved output (nothing to open).
  VoidCallback? get _terminalOpenCallback {
    final cb = _openResultCallback;
    if (cb == null) return null;
    if (_task.phase == TaskPhase.failed &&
        (_task.outputPath?.trim().isNotEmpty != true)) {
      return null;
    }
    return cb;
  }

  // ---------------------------------------------------------------------------
  // SnackBars — float over the canvas only (never over the windowed left
  // panel's buttons, the fullscreen right column, an overlay's actions or the
  // result card).
  // ---------------------------------------------------------------------------

  EdgeInsets _snackBarMargin() {
    final box = context.findRenderObject();
    double w = 800;
    double h = 400;
    if (box is RenderBox && box.hasSize) {
      w = box.size.width;
      h = box.size.height;
    }
    if (_overlay == _LiveOverlay.control && _fullscreenActive) {
      // Left-docked 控制 panel + right info rail both stay visible: float the
      // toast in the uncovered centre-band canvas between them.
      final panelW = _overlayWidthFor(w, _LiveOverlay.control);
      final railW = _infoWidthFor(w);
      return EdgeInsets.fromLTRB(10 + panelW + 12, 0, 10 + railW + 12, 12);
    }
    if (_overlay == null && _fullscreenActive) {
      // v0.25: the shared analysis toolbar lives bottom-left over the canvas
      // (聚焦 / 回到第一人称 + focus status). Float fullscreen
      // toasts near the top centre instead — below the 控制 / 退出全屏 row and
      // left of the right info corner — so they never cover the toolbar.
      final bottom = math.max(60.0, h - 84.0);
      return EdgeInsets.fromLTRB(206, 0, 220, bottom);
    }
    if (_overlay != null || _fullscreenActive) {
      // Right-docked / fullscreen overlays (analysis toolbar hidden): float
      // transient toasts over the bottom-left canvas, never over a panel's actions.
      final right = math.min(438.0, math.max(180.0, w - 240.0));
      return EdgeInsets.fromLTRB(14, 0, right, 12);
    }
    // Windowed: float just inside the top of the viewer card, right of the
    // left control panel.
    final left = _panelWidthFor(w) + 22.0;
    final bottom = math.max(12.0, h - 62.0);
    return EdgeInsets.fromLTRB(left, 0, 14, bottom);
  }

  void _showMessage(String message) {
    if (!mounted) return;
    final text = message.trim();
    if (text.isEmpty) return;
    // The result card already shows completion / failure / partial notes;
    // never stack a SnackBar over it.
    if (_overlay == _LiveOverlay.result) return;
    // Fullscreen mapping keeps the canvas pure: the routine "started" toast is
    // redundant with the right-edge status pill, so it is not shown there.
    if (_fullscreenActive &&
        _overlay == null &&
        (text == '开始实时建图' || text == '开始保存录包')) {
      return;
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(text, maxLines: 2, overflow: TextOverflow.ellipsis),
        duration: const Duration(seconds: 3),
        margin: _snackBarMargin(),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Layout helpers
  // ---------------------------------------------------------------------------

  double _panelWidthFor(double pageWidth) =>
      (pageWidth * 0.34).clamp(280.0, 360.0).toDouble();

  /// Width of the narrow vertical modeling-info rail flush to the far right:
  /// 168 @800×360, 190 @914×411 & 1280×720. All items are stacked one per row
  /// (vertical list); the centre/left of the canvas stays clear.
  double _infoWidthFor(double pageWidth) =>
      (pageWidth * 0.21).clamp(168.0, 190.0).toDouble();

  /// Width of the right-docked result card: 352 @800×360, 402 @914×411,
  /// 420 @1280×720 — keeps the cloud centre visible while reading the result
  /// and keeps the action row on one line (2400×1080 / 1280×720: no scrolling).
  double _resultWidthFor(double pageWidth) => math
      .min(pageWidth - 20.0, (pageWidth * 0.44).clamp(340.0, 420.0))
      .toDouble();

  double _overlayWidthFor(double pageWidth, _LiveOverlay overlay) {
    switch (overlay) {
      case _LiveOverlay.display:
      case _LiveOverlay.status:
        return (pageWidth * 0.40).clamp(310.0, 420.0).toDouble();
      case _LiveOverlay.control:
        return (pageWidth * 0.40).clamp(320.0, 380.0).toDouble();
      case _LiveOverlay.result:
        return _resultWidthFor(pageWidth);
    }
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _overlay == null,
      onPopInvokedWithResult: (didPop, _) {
        // System back closes an open overlay first; a second back leaves the
        // page (normal app navigation).
        if (!didPop && _overlay != null) _closeOverlay();
      },
      child: Scaffold(
        backgroundColor: _fullscreenActive && _task.viewer.hasData
            ? Colors.black
            : PtColors.bg,
        body: AnimatedBuilder(
          animation: Listenable.merge(<Listenable>[_task, _task.viewer]),
          builder: (context, _) => LayoutBuilder(
            builder: (context, constraints) =>
                _buildStack(context, constraints.biggest),
          ),
        ),
      ),
    );
  }

  /// Canvas backdrop: the black [PointCloudViewer] once a cloud exists, or the
  /// light `等待数据输入` placeholder while there is no data yet (idle empty,
  /// starting / capturing / replay / archive before the first snapshot).
  /// [onTap] closes an open overlay when the uncovered canvas is tapped.
  Widget _canvasBackdrop({VoidCallback? onTap}) {
    if (_task.viewer.hasData) {
      return PointCloudViewer(controller: _task.viewer, onTap: onTap);
    }
    return LiveEmptyCanvas(onTap: onTap);
  }

  Widget _buildStack(BuildContext context, Size size) {
    if (_overlay != null) {
      // Overlay open: the canvas (or the light waiting placeholder) fills the
      // page behind the floating panel and stays tappable. The right info rail
      // stays visible only while the left-docked 控制 panel is open (状态 / 显示 /
      // result overlays sit on the right and cover it, so it is hidden there).
      final keepRail = _overlay == _LiveOverlay.control && _fullscreenActive;
      return Stack(
        children: <Widget>[
          Positioned.fill(child: _canvasBackdrop(onTap: _closeOverlay)),
          Positioned.fill(
            child: SafeArea(
              minimum: EdgeInsets.zero,
              child: Stack(
                children: <Widget>[
                  if (keepRail)
                    Positioned(
                      top: 8,
                      right: 10,
                      child: _buildRightInfoCorner(size.width),
                    ),
                  // Standalone 退出全屏 — always visible in fullscreen, including
                  // while the 控制 panel, 状态 / 显示 overlays or the result card
                  // are open. (Right-docked overlays never cover this corner.)
                  if (_fullscreenActive)
                    Positioned(
                      top: 8,
                      left: 10,
                      child: _ExitFullscreenButton(onTap: _exitFullscreen),
                    ),
                  _buildOverlay(context, size),
                ],
              ),
            ),
          ),
        ],
      );
    }
    if (_fullscreenActive) {
      return _buildFullscreenChrome(size);
    }
    final panelWidth = _panelWidthFor(size.width);
    return SafeArea(
      minimum: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SizedBox(width: panelWidth, child: _buildLeftPanel()),
            const SizedBox(width: 10),
            Expanded(child: _buildViewerCard()),
          ],
        ),
      ),
    );
  }

  /// Fullscreen canvas with chrome only at the two top corners:
  ///  * top-left: the 控制 pill (`live-control-button`) — its floating panel
  ///    opens left-docked underneath;
  ///  * top-right: the narrow vertical modeling-info rail (`live-right-info`):
  ///    status pill, 用时, 任务名, replay progress, then each metric on its own
  ///    row (注册点数 / 有效匹配 / 单帧耗时; archive: 点云包 / IMU 包 / 采集大小).
  ///
  /// The whole centre/left canvas is pure cloud (or the light
  /// `等待数据输入` placeholder while there is no data); no legend, no rail on
  /// the canvas, no bottom chrome.
  Widget _buildFullscreenChrome(Size size) {
    return Stack(
      children: <Widget>[
        Positioned.fill(child: _canvasBackdrop()),
        Positioned.fill(
          child: SafeArea(
            minimum: EdgeInsets.zero,
            child: Stack(
              children: <Widget>[
                Positioned(
                  top: 8,
                  left: 10,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      _FullscreenControlButton(onTap: _openControl),
                      const SizedBox(width: 6),
                      // Standalone 退出全屏 pill (v0.24) — never inside 控制.
                      _ExitFullscreenButton(onTap: _exitFullscreen),
                    ],
                  ),
                ),
                Positioned(
                  top: 8,
                  right: 10,
                  child: _buildRightInfoCorner(size.width),
                ),
                // Shared analysis toolbar — bottom-left over the canvas for
                // live-mapping tasks only. Hidden while any fullscreen overlay
                // (控制 / 状态 / 显示 / result) is open (this branch only runs
                // when no overlay is open); shown again after closing.
                if (_task.mode == CaptureOutputMode.liveMapping)
                  Positioned(
                    left: 10,
                    right: 10,
                    bottom: 8,
                    child: Align(
                      alignment: Alignment.bottomLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 430),
                        child: ViewerAnalysisBar(
                          controller: _task.viewer,
                          onReturnToFirstPerson: () =>
                              _task.setFollowPose(true),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLeftPanel() {
    final task = _task;
    final phase = task.phase;
    if (phase == TaskPhase.idle) {
      if (!task.bootstrapped) {
        return LiveBootstrapCard(
          task: task,
          onRetry: () => unawaited(task.bootstrap()),
        );
      }
      return LiveStartCard(
        task: task,
        onModeSelected: _selectMode,
        onStart: _start,
        onStatusTap: _toggleStatus,
      );
    }
    if (task.isActive) {
      return LiveHud(
        task: task,
        onStatusTap: _toggleStatus,
        onStop: _stop,
        onEnterFullscreen: widget.onEnterFullscreen,
      );
    }
    return LiveTerminalDock(
      task: task,
      onAgain: _againOrRetry,
      onOpen: _terminalOpenCallback,
      onChangeMode: _changeMode,
      onStatusTap: _toggleStatus,
      onEnterFullscreen: widget.onEnterFullscreen,
    );
  }

  Widget _buildViewerCard() {
    final task = _task;
    final viewer = task.viewer;
    // Rail for any view that has something to inspect (live cloud, cleared
    // result) or while a task is running (settings/adapt remain reachable).
    // Hidden for archive results / failures without any cloud.
    final showRail = viewer.hasData || task.isActive;
    // Shared analysis bar (聚焦 / 回到第一人称): live-mapping tasks only
    // (real capture + replay); hidden for 保存录包 archive and idle.
    final showAnalysis =
        task.mode == CaptureOutputMode.liveMapping &&
        task.phase != TaskPhase.idle;
    return Container(
      key: const ValueKey<String>('live-viewer-card'),
      decoration: BoxDecoration(
        // Black canvas once there is a cloud; light placeholder surface while
        // idle/empty (no black screen before data arrives).
        color: viewer.hasData ? Colors.black : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: PtColors.border),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 16,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          _canvasBackdrop(),
          if (showRail)
            Positioned(
              right: 8,
              bottom: 8,
              child: _ViewerRail(
                onFit: viewer.resetView,
                onDisplay: _openDisplay,
              ),
            ),
          // Analysis toolbar — bottom-left inside the viewer card. Reserve the
          // bottom-right strip for the 适配 / 显示 rail (172 logical px incl.
          // 1.3× text) so the two never collide; the bar wraps internally.
          if (showAnalysis)
            Positioned(
              left: 8,
              right: 172,
              bottom: 8,
              child: Align(
                alignment: Alignment.bottomLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: ViewerAnalysisBar(
                    controller: viewer,
                    onReturnToFirstPerson: () => _task.setFollowPose(true),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Overlays — right-docked white panels + the centered result card; non-modal;
  // one at a time.
  // ---------------------------------------------------------------------------

  Widget _buildOverlay(BuildContext context, Size size) {
    final task = _task;
    final overlay = _overlay!;
    final width = _overlayWidthFor(size.width, overlay);
    final maxHeight = math.max(120.0, size.height - 20.0);

    Widget sidePanel(Widget panel, double w) =>
        Positioned(right: 10, top: 10, bottom: 10, width: w, child: panel);

    switch (overlay) {
      case _LiveOverlay.display:
        return sidePanel(
          OverlayPanel(
            key: const ValueKey<String>('live-overlay-display'),
            title: '显示设置',
            onBack: _closeOverlay,
            onClose: _closeOverlay,
            side: true,
            child: ViewerSettingsPanel(controller: task.viewer),
          ),
          width,
        );
      case _LiveOverlay.status:
        return sidePanel(
          OverlayPanel(
            key: const ValueKey<String>('live-overlay-status'),
            title: '任务状态',
            onBack: _closeOverlay,
            onClose: _closeOverlay,
            side: true,
            child: TaskStatusPanel(task: task),
          ),
          width,
        );
      case _LiveOverlay.control:
        final Widget content;
        if (task.isActive) {
          content = LiveActiveControlPanel(
            task: task,
            onStop: _stop,
            onStatus: _openStatus,
            onDisplay: _openDisplay,
            onFit: _fitViewer,
          );
        } else {
          content = LiveTerminalControlPanel(
            task: task,
            onAgain: _againOrRetry,
            onOpen: _terminalOpenCallback,
            onChangeMode: _changeMode,
            onStatus: _openStatus,
            onDisplay: _openDisplay,
            onFit: _fitViewer,
          );
        }
        // Floating control card: **left-docked**, content-sized white card.
        // Leaves the top-left strip free for the standalone 退出全屏 button
        // (stays visible & tappable while the panel is open): top = 46, below
        // the 控制 / 退出全屏 pills (top 8 + 32 high + 6 gap). Scrolls inside at
        // 800×360 / 1.3×. The right info corner stays visible beside it; the
        // canvas centre between the two stays clear.
        final controlTop = 46.0;
        return Positioned(
          left: 10,
          top: controlTop,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: width,
              maxHeight: math.max(120.0, size.height - controlTop - 10.0),
            ),
            child: OverlayPanel(
              key: const ValueKey<String>('live-overlay-control'),
              title: '控制',
              onBack: _closeOverlay,
              onClose: _closeOverlay,
              child: content,
            ),
          ),
        );
      case _LiveOverlay.result:
        // Right-docked compact result card: title header with back/X, file +
        // elapsed inline, one-line path, horizontal metric strip and a single
        // action row. Keeps the cloud centre fully visible while reading the
        // result; content-sized (maxHeight = page-20, scrolls inside) so the
        // primary actions stay above the fold at 2400×1080 / 1280×720.
        final resultWidth = _resultWidthFor(size.width);
        return Positioned(
          right: 10,
          top: 10,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: resultWidth,
              maxHeight: maxHeight,
            ),
            child: OverlayPanel(
              key: const ValueKey<String>('live-overlay-result'),
              title: taskResultTitle(task),
              onBack: _closeOverlay,
              onClose: _closeOverlay,
              child: LiveResultPanel(
                task: task,
                onPrimary: _againOrRetry,
                onClose: _closeOverlay,
                onOpenLibrary: widget.onOpenLibrary == null
                    ? null
                    : _openLibrary,
                onOpenFiles: widget.onOpenFiles == null ? null : _openFiles,
              ),
            ),
          ),
        );
    }
  }
}

/// Narrow vertical modeling-info rail flush to the far right edge in fullscreen
/// (168 logical @800×360, 190 @914×411 & 1280×720). Every modeling item is its
/// own row, stacked vertically:
///   status pill → 用时 → 任务 → replay progress (replay only) → divider →
///   注册点数 / 有效匹配 / 单帧耗时 (archive: 点云包 / IMU 包 / 采集大小).
///
/// Collapsed by default: the fullscreen top-right corner shows only a compact
/// `数据` pill (`live-info-toggle` inside `live-info-collapsed`). Tapping it
/// expands this rail (which carries a `收起` toggle at the top, also
/// `live-info-toggle`, wrapped by `live-info-collapse`).
///
/// No legend / colour hint. Keys: live-right-info, live-info-toggle,
/// live-info-collapse, live-status-pill, live-fs-elapsed, live-fs-base-name,
/// live-fs-replay, live-metrics-card, live-metric-a/b/c.
class _RightInfoRail extends StatelessWidget {
  const _RightInfoRail({required this.task, required this.onToggle});

  final MappingTaskController task;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final base = task.baseName?.trim();
    final hasBase = base != null && base.isNotEmpty;
    final replay = task.isReplay;
    final rs = task.replayStatus;
    final total = rs.total;
    final sent = rs.sent;
    final progress = total > 0
        ? (sent / total).clamp(0.0, 1.0).toDouble()
        : 0.0;
    final live = task.mode == CaptureOutputMode.liveMapping;
    final t = task.telemetry;
    final s = task.stats;
    final String labelA;
    final String labelB;
    final String labelC;
    final String valueA;
    final String valueB;
    final String valueC;
    if (live) {
      final hasTelemetry =
          t.running ||
          t.totalPoints > 0 ||
          t.matches > 0 ||
          t.milliseconds > 0 ||
          t.processed > 0 ||
          t.pointAccepted > 0 ||
          t.pointSilenceMs > 0 ||
          t.imuSilenceMs > 0;
      labelA = '注册点数';
      labelB = task.matchLabel;
      labelC = '单帧耗时';
      valueA = hasTelemetry ? formatThousands(t.totalPoints) : '—';
      valueB = hasTelemetry ? formatThousands(t.matches) : '—';
      valueC = hasTelemetry ? formatMilliseconds(t.milliseconds) : '—';
    } else {
      final hasStats = s.totalPackets > 0 || s.totalBytes > 0;
      labelA = '点云包';
      labelB = 'IMU 包';
      labelC = '采集大小';
      valueA = hasStats ? formatThousands(s.pointPackets) : '—';
      valueB = hasStats ? formatThousands(s.imuPackets) : '—';
      valueC = hasStats ? formatBytes(s.totalBytes) : '—';
    }
    return Container(
      key: const ValueKey<String>('live-right-info'),
      decoration: BoxDecoration(
        color: PtColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: PtColors.border),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.22),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(9, 8, 9, 9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          // 收起 — same toggle key as the collapsed pill; collapses the rail back
          // to the compact `数据` pill. (Wrapped by `live-info-collapse`.)
          Align(
            alignment: Alignment.centerRight,
            child: KeyedSubtree(
              key: const ValueKey<String>('live-info-collapse'),
              child: _InfoToggleButton(
                key: const ValueKey<String>('live-info-toggle'),
                expanded: true,
                onTap: onToggle,
              ),
            ),
          ),
          const SizedBox(height: 5),
          Row(
            children: <Widget>[
              Flexible(
                child: LiveStatusPill(
                  label: task.statusLabel,
                  tone: liveToneFor(task),
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          _RailLine(
            label: '用时',
            value: Text(
              formatClock(task.elapsed),
              key: const ValueKey<String>('live-fs-elapsed'),
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                height: 1.25,
                color: PtColors.text,
                fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(height: 4),
          _RailLine(
            label: '任务',
            value: hasBase
                ? Text(
                    base,
                    key: const ValueKey<String>('live-fs-base-name'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      height: 1.25,
                      color: PtColors.textSoft,
                      fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                    ),
                  )
                : const Text(
                    '—',
                    style: TextStyle(fontSize: 11, color: PtColors.muted),
                  ),
          ),
          if (replay) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              '回放 ${rs.sent}/${rs.total} 包',
              key: const ValueKey<String>('live-fs-replay'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                height: 1.25,
                color: PtColors.accent,
                fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 3),
            Row(
              children: <Widget>[
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 3,
                      backgroundColor: const Color(0xFFE2E8F0),
                    ),
                  ),
                ),
                if (task.phase == TaskPhase.capturing) ...<Widget>[
                  const SizedBox(width: 6),
                  // Current replay speed while playback is active (updates
                  // immediately after a chip tap). Hidden on stopping / terminal:
                  // speed is only adjustable while an active replay is running.
                  Text(
                    replaySpeedLabel(task.replaySpeed),
                    key: const ValueKey<String>('live-replay-speed'),
                    maxLines: 1,
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      height: 1.2,
                      color: PtColors.accent,
                      fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ],
            ),
          ],
          const SizedBox(height: 7),
          Container(height: 1, color: PtColors.border),
          const SizedBox(height: 5),
          Container(
            key: const ValueKey<String>('live-metrics-card'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                _RailMetricRow(
                  label: labelA,
                  value: valueA,
                  valueKey: const ValueKey<String>('live-metric-a'),
                ),
                const SizedBox(height: 4),
                _RailMetricRow(
                  label: labelB,
                  value: valueB,
                  valueKey: const ValueKey<String>('live-metric-b'),
                ),
                const SizedBox(height: 4),
                _RailMetricRow(
                  label: labelC,
                  value: valueC,
                  valueKey: const ValueKey<String>('live-metric-c'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One label/value row of the right rail (label left, value right-aligned).
class _RailLine extends StatelessWidget {
  const _RailLine({required this.label, required this.value});

  final String label;
  final Widget value;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Text(
          label,
          maxLines: 1,
          style: const TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w500,
            height: 1.25,
            color: PtColors.muted,
          ),
        ),
        const SizedBox(width: 5),
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            heightFactor: 1.0,
            child: value,
          ),
        ),
      ],
    );
  }
}

/// One vertically stacked metric row: label on the left, value on the right.
class _RailMetricRow extends StatelessWidget {
  const _RailMetricRow({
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
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Text(
          label,
          maxLines: 1,
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w500,
            height: 1.25,
            color: PtColors.muted,
          ),
        ),
        const SizedBox(width: 5),
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(
              value,
              key: valueKey,
              maxLines: 1,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                height: 1.2,
                color: PtColors.text,
                fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Collapsed-state compact white pill at the top-right: bar-chart icon + `数据`
/// + chevron-down. Small footprint, clearly tappable (36 high); no metrics text.
/// Keys: `live-info-collapsed` (container), `live-info-toggle` (tap target).
class _InfoCollapsedPill extends StatelessWidget {
  const _InfoCollapsedPill({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey<String>('live-info-collapsed'),
      child: _InfoToggleButton(
        key: const ValueKey<String>('live-info-toggle'),
        expanded: false,
        onTap: onTap,
      ),
    );
  }
}

/// The shared `数据` / `收起` toggle pill for the collapsible right info rail.
/// Collapsed: bar-chart icon + `数据` + chevron-down. Expanded (inside the rail
/// card): chevron-up + `收起`. `live-info-toggle` is tappable in both states.
class _InfoToggleButton extends StatelessWidget {
  const _InfoToggleButton({
    super.key,
    required this.expanded,
    required this.onTap,
  });

  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final label = expanded ? '收起' : '数据';
    return Semantics(
      button: true,
      label: expanded ? '收起建模数据' : '展开建模数据',
      child: ExcludeSemantics(
        child: Material(
          color: const Color(0xF7FFFFFF),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: const BorderSide(color: PtColors.border),
          ),
          elevation: 2,
          shadowColor: Colors.black.withValues(alpha: 0.35),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: expanded ? 30 : 36),
              child: Padding(
                padding: expanded
                    ? const EdgeInsets.fromLTRB(7, 5, 7, 5)
                    : const EdgeInsets.fromLTRB(9, 8, 7, 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      expanded
                          ? Icons.expand_less_rounded
                          : Icons.bar_chart_rounded,
                      size: expanded ? 17 : 18,
                      color: PtColors.accent,
                    ),
                    SizedBox(width: expanded ? 1 : 4),
                    Text(
                      label,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: expanded ? 11.5 : 12.5,
                        fontWeight: FontWeight.w700,
                        height: 1.2,
                        color: PtColors.accent,
                      ),
                    ),
                    if (!expanded) ...<Widget>[
                      const SizedBox(width: 1),
                      const Icon(
                        Icons.expand_more_rounded,
                        size: 17,
                        color: PtColors.accent,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Floating white 「控制」 pill at the top-left of the fullscreen canvas.
class _FullscreenControlButton extends StatelessWidget {
  const _FullscreenControlButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '打开控制面板',
      child: ExcludeSemantics(
        child: Material(
          color: const Color(0xF7FFFFFF),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: PtColors.border),
          ),
          elevation: 3,
          shadowColor: Colors.black.withValues(alpha: 0.45),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const ValueKey<String>('live-control-button'),
            onTap: onTap,
            child: const Padding(
              padding: EdgeInsets.fromLTRB(10, 8, 11, 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(Icons.tune_rounded, size: 16, color: PtColors.accent),
                  SizedBox(width: 5),
                  Text(
                    '控制',
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      height: 1.2,
                      color: PtColors.accent,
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
}

/// Standalone white 「退出全屏」 pill at the top-left of the fullscreen canvas
/// (v0.24): separated from the 控制 panel, always visible & tappable whenever
/// fullscreen chrome or a fullscreen overlay / result is shown. Key
/// `live-exit-fullscreen` (the only instance — removed from the 控制 panel).
class _ExitFullscreenButton extends StatelessWidget {
  const _ExitFullscreenButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '退出全屏，显示标签栏和侧边控制面板',
      child: ExcludeSemantics(
        child: Material(
          color: const Color(0xF7FFFFFF),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: PtColors.border),
          ),
          elevation: 3,
          shadowColor: Colors.black.withValues(alpha: 0.45),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const ValueKey<String>('live-exit-fullscreen'),
            onTap: onTap,
            child: const Padding(
              padding: EdgeInsets.fromLTRB(9, 7, 10, 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    Icons.fullscreen_exit_rounded,
                    size: 16,
                    color: PtColors.accent,
                  ),
                  SizedBox(width: 5),
                  Text(
                    '退出全屏',
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      height: 1.2,
                      color: PtColors.accent,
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
}

/// Compact white floating rail on the black canvas (windowed layout): 适配
/// (reset camera) and 显示 (display settings overlay).
class _ViewerRail extends StatelessWidget {
  const _ViewerRail({required this.onFit, required this.onDisplay});

  final VoidCallback onFit;
  final VoidCallback onDisplay;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xF7FFFFFF),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: PtColors.border),
      ),
      elevation: 1,
      shadowColor: Colors.black.withValues(alpha: 0.3),
      clipBehavior: Clip.antiAlias,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _RailButton(
            buttonKey: const ValueKey<String>('live-rail-fit'),
            icon: Icons.center_focus_strong_rounded,
            label: '适配',
            semanticLabel: '适配视角：重置相机并将旋转中心归零',
            onTap: onFit,
          ),
          Container(width: 1, height: 18, color: PtColors.border),
          _RailButton(
            buttonKey: const ValueKey<String>('live-rail-display'),
            icon: Icons.tune_rounded,
            label: '显示',
            semanticLabel: '打开显示设置',
            onTap: onDisplay,
          ),
        ],
      ),
    );
  }
}

class _RailButton extends StatelessWidget {
  const _RailButton({
    required this.buttonKey,
    required this.icon,
    required this.label,
    required this.semanticLabel,
    required this.onTap,
  });

  final Key buttonKey;
  final IconData icon;
  final String label;
  final String semanticLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // No Tooltip here: the visible label + Semantics label carry the
    // description and a Tooltip's long-press recognizer would compete with
    // viewer/rail gestures in the arena.
    return Semantics(
      button: true,
      label: semanticLabel,
      child: ExcludeSemantics(
        child: InkWell(
          key: buttonKey,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(icon, size: 15, color: PtColors.textSoft),
                const SizedBox(width: 3),
                Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    height: 1.2,
                    color: PtColors.textSoft,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
