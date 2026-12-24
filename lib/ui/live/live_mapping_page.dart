import 'dart:async';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../acquisition/capture_acquisition.dart';
import '../../core/formatters.dart';
import '../../task/mapping_task_controller.dart';
import '../../task/task_phase.dart';
import '../../theme.dart';
import '../../viewer/point_cloud_viewer.dart';
import '../viewer_settings_page.dart';
import '../widgets/legend_card.dart';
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
///    保存录包 switch, green 开始建图/开始录包, outlined 导入测试) beside a white
///    viewer card with the black canvas. No engine selector; no prose.
///  * **Fullscreen** (`fullscreen == true && phase != idle`, driven by AppShell
///    for the whole mapping/result lifetime): the black [PointCloudViewer] fills
///    the page edge to edge. Minimal floating chrome: top-left status chip
///    (statusLabel · elapsed · base name · replay progress), top-right 「控制」
///    button, bottom-left compact legend when there is data. **No persistent
///    metrics / stop / engine chip / rail** — everything lives in the floating
///    「控制」 panel (right-docked white overlay): metrics, replay progress,
///    elapsed + task name, amber stop, 状态 · 显示 · 适配 · 退出全屏; terminal
///    state adds 再次建图/再次录包/重试, 查看地图/查看文件, 导入测试, 切换模式.
///    The auto-opened result overlay stays a compact centered white card; X /
///    back / map tap dismisses it to the full-canvas terminal view.
///  * **Windowed active/terminal** (`fullscreen == false`, e.g. after 退出全屏):
///    the regular left control card (HUD / terminal dock) beside the viewer
///    card, with a 全屏 button (`live-enter-fullscreen`) to re-enter fullscreen.
///    The 适配 / 显示 rail sits on the viewer card.
///
/// `onExitFullscreen` / `onEnterFullscreen` are wired by AppShell (which hides
/// the top tab bar while fullscreen); `pickReplayFile` is injectable for tests
/// (default: `FilePicker.platform.pickFiles(type: FileType.any, allowMultiple:
/// false)`). `导入测试` imports `.zz/.pcap` into the library and starts a replay.
class LiveMappingPage extends StatefulWidget {
  const LiveMappingPage({
    super.key,
    required this.task,
    this.onOpenLibrary,
    this.onOpenFiles,
    this.pickReplayFile,
    this.fullscreen = false,
    this.onEnterFullscreen,
    this.onExitFullscreen,
  });

  final MappingTaskController task;

  /// 查看地图 — navigates to the saved-map library (live / replay results).
  final VoidCallback? onOpenLibrary;

  /// 查看文件 — navigates to the file manager (saved `.zz` archives).
  final VoidCallback? onOpenFiles;

  /// 导入测试 file picker override (tests / embedding). Returns picked file
  /// paths, or `null` / empty when the user cancels.
  final Future<List<String>?> Function()? pickReplayFile;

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
  late TaskPhase _lastPhase;
  StreamSubscription<String>? _taskMessageSub;
  StreamSubscription<String>? _viewerMessageSub;
  bool _importing = false;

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
      // New task started (again / retry / replay): show the live canvas.
      if (_overlay != null) setState(() => _overlay = null);
      return;
    }
    if (phase == TaskPhase.stopping) {
      // Keep an open control / status overlay so the disabled
      // 正在收尾并保存… stop state stays visible until the result opens.
      return;
    }
    if (phase == TaskPhase.idle) {
      // clearResult(): back to the idle start card + host tabs.
      if (_overlay != null) setState(() => _overlay = null);
    }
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
    if (_task.isActive || _importing) return;
    _task.setMode(mode);
  }

  void _start() {
    if (!_task.canStart || _importing) return;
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
    if (_task.isActive || _importing) return;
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
  // 导入测试 (replay) — pick .zz / .pcap, import into the library & replay
  // ---------------------------------------------------------------------------

  Future<List<String>?> _pickReplayPaths() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.any,
      allowMultiple: false,
    );
    if (picked == null) return null;
    return picked.files
        .map((file) => file.path ?? '')
        .where((path) => path.isNotEmpty)
        .toList(growable: false);
  }

  Future<void> _importTest() async {
    final task = _task;
    if (_importing || task.isActive || !task.bootstrapped) return;
    setState(() => _importing = true);
    try {
      List<String>? paths;
      try {
        paths = await (widget.pickReplayFile?.call() ?? _pickReplayPaths());
      } catch (_) {
        paths = null;
      }
      if (!mounted || paths == null || paths.isEmpty) return;
      try {
        final result = await task.importAndStartReplay(paths);
        if (!mounted) return;
        if (result.importedCount == 0) {
          _showMessage('未导入可回放的 .zz / .pcap 文件');
        }
      } catch (_) {
        if (mounted) _showMessage('未导入可回放的 .zz / .pcap 文件');
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  // ---------------------------------------------------------------------------
  // SnackBars — float over the canvas only (never over the windowed left
  // panel's buttons, the legend, an overlay's actions or the result card).
  // ---------------------------------------------------------------------------

  EdgeInsets _snackBarMargin() {
    final box = context.findRenderObject();
    double w = 800;
    double h = 400;
    if (box is RenderBox && box.hasSize) {
      w = box.size.width;
      h = box.size.height;
    }
    if (_overlay != null) {
      // Overlay is right-docked: float in the uncovered canvas area on the left.
      final right = math.min(438.0, math.max(180.0, w - 240.0));
      return EdgeInsets.fromLTRB(14, 0, right, 12);
    }
    if (_fullscreenActive) {
      // Fullscreen: bottom-centre over the canvas (the legend is not an action).
      return const EdgeInsets.fromLTRB(14, 0, 14, 12);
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

  /// Centered-dialog width for the compact result card: Capture-like white
  /// card, wide enough that the 3-metric strip and the action row fit on one
  /// line without scrolling at 2400×1080 (~914×411 logical) and 1280×720.
  double _resultWidthFor(double pageWidth) => math
      .min(pageWidth - 24.0, (pageWidth * 0.72).clamp(480.0, 760.0))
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
        backgroundColor: _fullscreenActive ? Colors.black : PtColors.bg,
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

  Widget _buildStack(BuildContext context, Size size) {
    if (_overlay != null) {
      // Overlay open: the canvas fills the page behind the floating panel and
      // stays tappable; the persistent chrome (chip / 控制 / legend / left
      // panel / rail) is hidden.
      return Stack(
        children: <Widget>[
          Positioned.fill(
            child: PointCloudViewer(
              controller: _task.viewer,
              onTap: _closeOverlay,
            ),
          ),
          Positioned.fill(
            child: SafeArea(
              minimum: EdgeInsets.zero,
              child: Stack(children: <Widget>[_buildOverlay(context, size)]),
            ),
          ),
        ],
      );
    }
    if (_fullscreenActive) {
      return _buildFullscreenChrome();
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

  /// Fullscreen canvas with only the minimal floating chrome: top-left status
  /// chip, top-right 控制 button, bottom-left legend (when there is data).
  Widget _buildFullscreenChrome() {
    final viewer = _task.viewer;
    final legend = viewer.legend;
    return Stack(
      children: <Widget>[
        Positioned.fill(
          child: PointCloudViewer(controller: viewer, onTap: null),
        ),
        Positioned.fill(
          child: SafeArea(
            minimum: EdgeInsets.zero,
            child: Stack(
              children: <Widget>[
                Positioned(
                  top: 8,
                  left: 10,
                  right: 10,
                  child: Row(
                    children: <Widget>[
                      Flexible(child: _FullscreenStatusChip(task: _task)),
                      const SizedBox(width: 8),
                      _FullscreenControlButton(onTap: _openControl),
                    ],
                  ),
                ),
                if (legend != null)
                  Positioned(
                    left: 10,
                    bottom: 10,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 360),
                      child: LegendCard(
                        text: legend.text,
                        colors: legend.colors,
                        lowLabel: legend.lowLabel,
                        highLabel: legend.highLabel,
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
        onImportTest: _importTest,
        onStatusTap: _toggleStatus,
        importing: _importing,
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
      onImportTest: _importTest,
      onStatusTap: _toggleStatus,
      onEnterFullscreen: widget.onEnterFullscreen,
      importing: _importing,
    );
  }

  Widget _buildViewerCard() {
    final task = _task;
    final viewer = task.viewer;
    final legend = viewer.legend;
    // Rail for any view that has something to inspect (live cloud, cleared
    // result) or while a task is running (settings/adapt remain reachable).
    // Hidden for archive results / failures without any cloud.
    final showRail = viewer.hasData || task.isActive;
    return Container(
      key: const ValueKey<String>('live-viewer-card'),
      decoration: BoxDecoration(
        color: Colors.black,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: PtColors.border),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.10),
            blurRadius: 16,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          PointCloudViewer(controller: viewer, onTap: null),
          if (showRail)
            Positioned(
              right: 8,
              bottom: 8,
              child: _ViewerRail(
                onFit: viewer.resetView,
                onDisplay: _openDisplay,
              ),
            ),
          if (legend != null)
            Positioned(
              left: 8,
              bottom: 8,
              right: showRail ? 134 : 8,
              child: Align(
                alignment: Alignment.bottomLeft,
                heightFactor: 1.0,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 380),
                  child: LegendCard(
                    text: legend.text,
                    colors: legend.colors,
                    lowLabel: legend.lowLabel,
                    highLabel: legend.highLabel,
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
            onExitFullscreen: _exitFullscreen,
          );
        } else {
          content = LiveTerminalControlPanel(
            task: task,
            onAgain: _againOrRetry,
            onOpen: _terminalOpenCallback,
            onChangeMode: _changeMode,
            onImportTest: _importTest,
            onStatus: _openStatus,
            onDisplay: _openDisplay,
            onFit: _fitViewer,
            onExitFullscreen: _exitFullscreen,
            importing: _importing,
          );
        }
        // Floating control card: right-docked, content-sized white card (max
        // height = page - 20, scrolls inside at 800×360 / 1.3×), so at
        // 2400×1080 & 1280×720 it hugs its actions without a full-height sheet.
        return Positioned(
          right: 10,
          top: 10,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: width, maxHeight: maxHeight),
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
        // Compact centered card (dialog-like white card over the canvas): title
        // header with back/X, file + elapsed inline, one-line path, horizontal
        // metric strip and a single action row that stays above the fold on
        // 2400×1080 / 1280×720 and fits (or scrolls) on 800×360.
        final resultWidth = _resultWidthFor(size.width);
        return Positioned.fill(
          child: Center(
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
          ),
        );
    }
  }
}

/// Top-left compact floating status chip in fullscreen: status pill + elapsed +
/// base name (+ replay progress). Keys: live-fs-chip / live-fs-elapsed /
/// live-fs-base-name / live-fs-replay (+ the shared live-status-pill).
class _FullscreenStatusChip extends StatelessWidget {
  const _FullscreenStatusChip({required this.task});

  final MappingTaskController task;

  @override
  Widget build(BuildContext context) {
    final base = task.baseName?.trim();
    final hasBase = base != null && base.isNotEmpty;
    final replay = task.isReplay;
    final rs = task.replayStatus;
    return Container(
      key: const ValueKey<String>('live-fs-chip'),
      padding: const EdgeInsets.fromLTRB(6, 5, 10, 5),
      decoration: BoxDecoration(
        color: const Color(0xF7FFFFFF),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: PtColors.border),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.30),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Flexible(
            child: LiveStatusPill(
              label: task.statusLabel,
              tone: liveToneFor(task),
            ),
          ),
          const SizedBox(width: 7),
          const Icon(Icons.schedule_rounded, size: 13, color: PtColors.muted),
          const SizedBox(width: 4),
          Text(
            formatClock(task.elapsed),
            key: const ValueKey<String>('live-fs-elapsed'),
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              height: 1.25,
              color: PtColors.textSoft,
              fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
          if (hasBase) ...<Widget>[
            const SizedBox(width: 6),
            const Text(
              '·',
              style: TextStyle(fontSize: 11.5, color: PtColors.faint),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                base,
                key: const ValueKey<String>('live-fs-base-name'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  height: 1.25,
                  color: PtColors.muted,
                  fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
          if (replay) ...<Widget>[
            const SizedBox(width: 6),
            Text(
              '· 回放 ${rs.sent}/${rs.total} 包',
              key: const ValueKey<String>('live-fs-replay'),
              maxLines: 1,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                height: 1.25,
                color: PtColors.accent,
                fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Floating white 「控制」 pill at the top-right of the fullscreen canvas.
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
