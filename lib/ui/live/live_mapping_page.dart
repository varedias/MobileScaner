import 'dart:async';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../acquisition/capture_acquisition.dart';
import '../../task/mapping_task_controller.dart';
import '../../task/task_phase.dart';
import '../../theme.dart';
import '../../viewer/point_cloud_viewer.dart';
import '../viewer_settings_page.dart';
import '../widgets/legend_card.dart';
import '../widgets/overlay_panel.dart';
import 'engine_sheet.dart';
import 'live_controls.dart';
import 'live_hud.dart';
import 'live_start_card.dart';
import 'result_panel.dart';
import 'task_status_panel.dart';

/// What is currently open on top of the shared point-cloud viewer. At most one
/// at a time; all are non-modal in-page `Stack` children (no routes / barriers
/// / BottomSheets), so the uncovered map stays interactive and a tap on it
/// closes the overlay.
enum _LiveOverlay { display, engine, status, result }

/// Live capture / mapping page — the Capture-style, landscape-only fusion of
/// radar acquisition and the shared PCD viewer.
///
/// Layout (landscape): a white left control card (idle start card / active HUD
/// with metrics & amber stop button / terminal result dock) beside a white
/// rounded viewer card with the black live point-cloud canvas (legend, 适配 /
/// 显示). Overlays are right-docked white panels. No explanatory prose.
///
/// * **idle** — 实时建图 / 保存录包 switch, engine chip, green 开始建图 / 开始录包,
///   outlined 导入测试 (picks `.zz / .pcap`, imports & starts a replay);
/// * **active** — status pill, engine chip, metrics (`—` before data), elapsed +
///   task name, optional short 等待数据 chip, amber 停止并保存 PCD / 录包. For
///   replay: `回放测试 · <file>` + `sent / total 包` from `task.replayStatus`,
///   status `回放建图中`, no waiting hint;
/// * **completed / failed** — auto-opened, dismissible result overlay (clean
///   rows + 再次建图/重试/查看地图/查看文件); after dismissing it the terminal
///   view keeps the final cloud inspectable with 适配 / 显示;
/// * four overlays: 显示设置 (`ViewerSettingsPanel`), SLAM 引擎, 任务状态
///   (opened from 「状态」) and the result panel. Map tap / back arrow / X /
///   system back closes them first.
///
/// `pickReplayFile` is injectable for tests; the default uses
/// `FilePicker.platform.pickFiles(type: FileType.any, allowMultiple: false)`.
class LiveMappingPage extends StatefulWidget {
  const LiveMappingPage({
    super.key,
    required this.task,
    this.onOpenLibrary,
    this.onOpenFiles,
    this.pickReplayFile,
  });

  final MappingTaskController task;

  /// 查看地图 — navigates to the saved-map library (live / replay results).
  final VoidCallback? onOpenLibrary;

  /// 查看文件 — navigates to the file manager (saved `.zz` archives).
  final VoidCallback? onOpenFiles;

  /// 导入测试 file picker override (tests / embedding). Returns picked file
  /// paths, or `null` / empty when the user cancels.
  final Future<List<String>?> Function()? pickReplayFile;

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
      // Finished (completed or failed): open the dismissible result overlay.
      // Drop any lingering transient SnackBar (e.g. the start toast) so the
      // result panel owns the screen.
      ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
      setState(() => _overlay = _LiveOverlay.result);
      return;
    }
    if (phase == TaskPhase.starting ||
        phase == TaskPhase.capturing ||
        phase == TaskPhase.stopping) {
      // New task started (again / retry / replay): show the live HUD.
      if (_overlay != null) setState(() => _overlay = null);
      return;
    }
    if (phase == TaskPhase.idle) {
      // clearResult(): back to the idle start card.
      if (_overlay != null) setState(() => _overlay = null);
    }
  }

  // ---------------------------------------------------------------------------
  // Overlay state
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

  void _openEngineChooser() {
    if (_task.isActive || _task.mode != CaptureOutputMode.liveMapping) return;
    _openOverlay(_LiveOverlay.engine);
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
  /// the final cloud).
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

  /// 查看地图/查看文件 for the terminal dock: hidden for a failed task without
  /// a saved output (nothing to open).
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
  // SnackBars — float over the viewer canvas only (never over the left panel's
  // buttons, the legend, the rail or an open overlay's contents).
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
      // Overlay is right-docked: float in the uncovered map area on the left.
      final right = math.min(438.0, math.max(180.0, w - 240.0));
      return EdgeInsets.fromLTRB(14, 0, right, 12);
    }
    // Float just inside the top of the viewer card (right of the left panel).
    final left = _panelWidthFor(w) + 22.0;
    final bottom = math.max(12.0, h - 62.0);
    return EdgeInsets.fromLTRB(left, 0, 14, bottom);
  }

  void _showMessage(String message) {
    if (!mounted) return;
    final text = message.trim();
    if (text.isEmpty) return;
    // The result panel already shows completion / failure / partial notes;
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
      case _LiveOverlay.engine:
        return math.min(420.0, pageWidth - 20.0);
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
        backgroundColor: PtColors.bg,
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
      // Overlay open: the map fills the page behind the right-docked panel and
      // stays tappable; the left panel / rail / legend are hidden.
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
              child: Stack(children: <Widget>[_buildOverlay(context, size)]),
            ),
          ),
        ],
      );
    }
    final panelWidth = _panelWidthFor(size.width);
    return SafeArea(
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
        onEngineTap: _openEngineChooser,
        onImportTest: _importTest,
        onStatusTap: _toggleStatus,
        importing: _importing,
      );
    }
    if (task.isActive) {
      return LiveHud(
        task: task,
        onStatusTap: _toggleStatus,
        onEngineTap: _openEngineChooser,
        onStop: _stop,
      );
    }
    return LiveTerminalDock(
      task: task,
      onAgain: _againOrRetry,
      onOpen: _terminalOpenCallback,
      onChangeMode: _changeMode,
      onImportTest: _importTest,
      onStatusTap: _toggleStatus,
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
                onDisplay: () => _openOverlay(_LiveOverlay.display),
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
  // Overlays — right-docked white panels; non-modal; one at a time.
  // ---------------------------------------------------------------------------

  Widget _buildOverlay(BuildContext context, Size size) {
    final task = _task;
    final overlay = _overlay!;
    final width = _overlayWidthFor(size.width, overlay);
    final maxHeight = math.max(120.0, size.height - 20.0);

    Widget sidePanel(Widget panel) =>
        Positioned(right: 10, top: 10, bottom: 10, width: width, child: panel);

    Widget card(Widget panel) => Positioned(
      right: 10,
      top: 10,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width, maxHeight: maxHeight),
        child: panel,
      ),
    );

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
        );
      case _LiveOverlay.engine:
        return card(
          OverlayPanel(
            key: const ValueKey<String>('live-overlay-engine'),
            title: 'SLAM 引擎',
            onBack: _closeOverlay,
            onClose: _closeOverlay,
            child: EngineChooserPanel(task: task, onChosen: _closeOverlay),
          ),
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
        );
      case _LiveOverlay.result:
        // Compact centered card (dialog-like white card over the map): title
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

/// Compact white floating rail on the black canvas: 适配 (reset camera) and
/// 显示 (display settings overlay).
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
