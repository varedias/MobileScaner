import 'dart:async';
import 'dart:math' as math;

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
import 'live_widgets.dart';
import 'result_panel.dart';
import 'task_status_panel.dart';

/// What is currently open on top of the shared point-cloud viewer. At most one
/// at a time; all are non-modal (the page itself is a `Stack`, there is no
/// route / barrier / BottomSheet, so the uncovered map stays interactive and a
/// tap on it closes the overlay).
enum _LiveOverlay { display, engine, status, result }

/// Live capture / mapping page — the user-facing fusion of Capture's radar
/// acquisition and the shared PCD viewer.
///
/// The page is a pure projection of [MappingTaskController] (which owns the
/// timers, naming and the shared viewer):
///
///  * **idle** — black viewer canvas + a clean start card: 实时建图 (radar →
///    SLAM → live cloud, saves `L_<start>_H.pcd`) or 保存录包 (writes
///    `L_<start>_H.zz`, SLAM off), engine chooser, 开始建图 / 开始录包;
///  * **active** (preparing / capturing / stopping) — HUD over the viewer
///    (brand, status pill `task.statusLabel`, engine chip, 注册点数 /
///    `<matchLabel>` / 单帧耗时, elapsed + task name, waiting-for-radar hint),
///    legend, right rail 适配 / 显示 and the bottom dock with capture stats
///    and the big 停止并保存 PCD / 停止并保存录包 button;
///  * **completed / failed** — an auto-shown, dismissible result overlay
///    (建图完成 / 录包已保存 / 任务失败 + file + stats + 再次建图/再次录包/重试 +
///    查看地图/查看文件); after dismissing it the final cloud stays inspectable
///    with a compact terminal dock and the rail;
///  * four non-modal overlays: 显示设置 (`ViewerSettingsPanel`), SLAM 引擎,
///    任务状态 (hidden by default, opened from the 「状态」 button) and the
///    result panel. Tapping the uncovered map, the overlay's back/close button
///    or the system back closes them first;
///  * SnackBars from `task.messages` (and viewer messages such as selection
///    results) float above the bottom region; `hideCurrentSnackBar` avoids
///    stacking duplicates.
///
/// Elapsed-time ticks, capture stats and snapshot arrival all rebuild the page
/// through one `AnimatedBuilder` listening to `task` + `task.viewer`.
class LiveMappingPage extends StatefulWidget {
  const LiveMappingPage({
    super.key,
    required this.task,
    this.onOpenLibrary,
    this.onOpenFiles,
  });

  final MappingTaskController task;

  /// 查看地图 — navigates to the saved-map library (live-mapping results).
  final VoidCallback? onOpenLibrary;

  /// 查看文件 — navigates to the file manager (saved `.zz` archives).
  final VoidCallback? onOpenFiles;

  @override
  State<LiveMappingPage> createState() => _LiveMappingPageState();
}

class _LiveMappingPageState extends State<LiveMappingPage> {
  _LiveOverlay? _overlay;

  /// Whether the user dismissed the auto-opened result overlay for the current
  /// terminal task. Reset on the next task / when returning to idle.
  bool _resultDismissed = false;

  late TaskPhase _lastPhase;

  /// Measures the bottom region (legend + dock) so floating SnackBars sit just
  /// above it instead of covering the stop button / result actions.
  final GlobalKey _bottomRegionKey = GlobalKey();

  /// Measures the open overlay so SnackBars can float above bottom-sheet
  /// overlays instead of covering their action buttons (e.g. the result panel).
  final GlobalKey _overlayKey = GlobalKey();

  StreamSubscription<String>? _taskMessageSub;
  StreamSubscription<String>? _viewerMessageSub;

  MappingTaskController get _task => widget.task;

  @override
  void initState() {
    super.initState();
    _bindTask();
    _lastPhase = _task.phase;
    // Re-entering the page while the task is already terminal re-opens the
    // result overlay (it can be dismissed again with X / back / map tap).
    if (_lastPhase.isTerminal && !_resultDismissed) {
      _overlay = _LiveOverlay.result;
    }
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
    _resultDismissed = false;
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
      // A task just finished (completed or failed): open the dismissible result
      // overlay automatically. It does not block the viewer; closing it reveals
      // the final cloud with the terminal dock.
      _resultDismissed = false;
      setState(() => _overlay = _LiveOverlay.result);
      return;
    }
    if (phase == TaskPhase.starting ||
        phase == TaskPhase.capturing ||
        phase == TaskPhase.stopping) {
      // New task started (again / retry): leave any result or status overlay
      // so the live HUD + stop controls are visible.
      _resultDismissed = false;
      if (_overlay != null) setState(() => _overlay = null);
      return;
    }
    if (phase == TaskPhase.idle) {
      // clearResult(): back to the idle start card.
      _resultDismissed = false;
      if (_overlay != null) setState(() => _overlay = null);
    }
  }

  // ---------------------------------------------------------------------------
  // Overlay state
  // ---------------------------------------------------------------------------

  void _openOverlay(_LiveOverlay overlay) {
    if (!mounted) return;
    // Transient SnackBars float above the bottom region / previous overlay;
    // dismiss any visible one so it can never sit over the new overlay's
    // header (back / close) or action buttons.
    ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    setState(() => _overlay = overlay);
  }

  void _closeOverlay() {
    if (!mounted || _overlay == null) return;
    setState(() {
      if (_overlay == _LiveOverlay.result) _resultDismissed = true;
      _overlay = null;
    });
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

  /// 再次建图 / 再次录包 / 重试: clear the terminal result and start the same
  /// mode again. Starting from completed/failed is allowed by the controller.
  void _restart() {
    final task = _task;
    if (!task.bootstrapped || task.bootstrapping) return;
    task.clearResult();
    unawaited(task.startTask());
  }

  /// 切换模式 in the terminal dock: clear the result and return to the idle
  /// start card (viewer keeps the final cloud until the next start).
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

  /// 查看地图/查看文件 for the terminal dock: a failed task without a saved
  /// output has nothing to open, so the button is hidden there.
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
  // SnackBars
  // ---------------------------------------------------------------------------

  /// Bottom margin for a floating SnackBar; `null` means "nowhere to put it
  /// without covering the overlay's actions" (the message is then skipped —
  /// the result panel already shows completion/failure text).
  /// Bottom edge of this page in global coordinates. The floating SnackBar is
  /// presented by the root Scaffold at its body bottom, which is exactly the
  /// page bottom (the page fills AppShell's body above the bottom nav bar), so
  /// insets are measured from here rather than from the screen height.
  double _pageBottom() {
    final box = context.findRenderObject();
    if (box is RenderBox && box.hasSize) {
      return box.localToGlobal(Offset(0, box.size.height)).dy;
    }
    return MediaQuery.sizeOf(context).height;
  }

  double? _snackBarBottomInset() {
    if (_overlay != null) {
      // Prefer floating just above a bottom-sheet overlay so its buttons stay
      // tappable (e.g. 查看地图 / 再次建图 under the auto-opened result panel).
      final overlayObject = _overlayKey.currentContext?.findRenderObject();
      if (overlayObject is RenderBox && overlayObject.hasSize) {
        final top = overlayObject.localToGlobal(Offset.zero).dy;
        if (top > 130) {
          final inset = _pageBottom() - top + 8;
          if (inset > 20) return inset;
        }
      }
      // Full-height / compact overlays leave no room above: keep the message
      // at the bottom edge over the overlay, except for the result panel where
      // it would cover the primary actions — skip it there.
      if (_overlay == _LiveOverlay.result) return null;
      return 20;
    }
    final renderObject = _bottomRegionKey.currentContext?.findRenderObject();
    if (renderObject is RenderBox &&
        renderObject.hasSize &&
        renderObject.size.height > 0) {
      return 12 + renderObject.size.height + 8;
    }
    return 96;
  }

  void _showMessage(String message, {bool allowDefer = true}) {
    if (!mounted) return;
    final text = message.trim();
    if (text.isEmpty) return;
    final inset = _snackBarBottomInset();
    if (inset == null) {
      // The result overlay may have just been scheduled (result messages are
      // emitted in the same turn as the phase change), so its geometry is not
      // known yet. Retry once after the frame: if there is still no room above
      // it (compact landscape card), skip the message — the panel already
      // shows the result and a SnackBar would cover its actions.
      if (allowDefer) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _showMessage(message, allowDefer: false);
        });
      }
      return;
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(text, maxLines: 3, overflow: TextOverflow.ellipsis),
        duration: const Duration(seconds: 3),
        margin: EdgeInsets.fromLTRB(14, 0, 14, inset),
      ),
    );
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
        backgroundColor: Colors.black,
        body: AnimatedBuilder(
          animation: Listenable.merge(<Listenable>[_task, _task.viewer]),
          builder: (context, _) => _buildStack(context),
        ),
      ),
    );
  }

  Widget _buildStack(BuildContext context) {
    return Stack(
      children: <Widget>[
        Positioned.fill(
          child: PointCloudViewer(
            controller: _task.viewer,
            // Tapping the uncovered map closes the open overlay (viewer onTap
            // is only wired while an overlay is open, so plain map taps keep
            // rotating / selecting as usual).
            onTap: _overlay != null ? _closeOverlay : null,
          ),
        ),
        Positioned.fill(
          child: SafeArea(
            minimum: EdgeInsets.zero,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final size = constraints.biggest;
                final isSide =
                    size.width > size.height * 1.15 && size.width >= 560;
                return Stack(
                  clipBehavior: Clip.none,
                  children: <Widget>[
                    if (_overlay != null)
                      _buildOverlay(context, size, isSide)
                    else
                      _buildMain(context, size, isSide),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildMain(BuildContext context, Size size, bool isSide) {
    final task = _task;
    final viewer = task.viewer;
    final phase = task.phase;
    final idle = phase == TaskPhase.idle;
    final active = task.isActive;
    final terminal = phase.isTerminal;
    final compact = isSide || size.height < 540;
    final legend = viewer.legend;
    // The rail is always available while a task is active / terminal; in idle
    // it only appears when a final cloud from a cleared result is still shown.
    final showRail = !idle || viewer.hasData;
    final railLane = isSide ? 82.0 : 54.0;
    final showBottom = legend != null || active || terminal;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (idle)
          _IdleTopBar(onStatusTap: _toggleStatus)
        else
          LiveHud(
            task: task,
            compact: isSide,
            onStatusTap: _toggleStatus,
            onEngineTap: _openEngineChooser,
          ),
        Expanded(
          child: Stack(
            clipBehavior: Clip.none,
            children: <Widget>[
              if (idle)
                Positioned.fill(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      isSide ? 24 : 12,
                      4,
                      showRail ? railLane : (isSide ? 24 : 12),
                      6,
                    ),
                    child: Center(
                      child: SingleChildScrollView(
                        key: const ValueKey<String>('live-idle-scroll'),
                        physics: const ClampingScrollPhysics(),
                        child: _buildIdleContent(compact: compact),
                      ),
                    ),
                  ),
                ),
              if (showRail)
                Positioned(
                  right: 8,
                  bottom: 8,
                  child: _LiveRail(
                    horizontal: isSide,
                    onFit: viewer.resetView,
                    onDisplay: () => _openOverlay(_LiveOverlay.display),
                  ),
                ),
            ],
          ),
        ),
        if (showBottom)
          Padding(
            key: _bottomRegionKey,
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (legend != null)
                  Padding(
                    padding: EdgeInsets.only(
                      bottom: active || terminal ? 8 : 0,
                    ),
                    child: Align(
                      alignment: Alignment.bottomLeft,
                      heightFactor: 1.0,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 440),
                        child: LegendCard(
                          text: legend.text,
                          colors: legend.colors,
                          lowLabel: legend.lowLabel,
                          highLabel: legend.highLabel,
                        ),
                      ),
                    ),
                  ),
                if (active)
                  LiveControls(task: task, compact: isSide, onStop: _stop),
                if (terminal)
                  LiveTerminalDock(
                    task: task,
                    compact: isSide,
                    onAgain: _restart,
                    onOpen: _terminalOpenCallback,
                    onChangeMode: _changeMode,
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildIdleContent({required bool compact}) {
    final task = _task;
    if (!task.bootstrapped) {
      return LiveBootstrapCard(
        task: task,
        onRetry: () => unawaited(task.bootstrap()),
      );
    }
    return LiveStartCard(
      task: task,
      compact: compact,
      onModeSelected: _selectMode,
      onStart: _start,
      onEngineTap: _openEngineChooser,
    );
  }

  // ---------------------------------------------------------------------------
  // Overlays (in-page Stack; non-modal; one at a time)
  // ---------------------------------------------------------------------------

  Widget _buildOverlay(BuildContext context, Size size, bool isSide) {
    final task = _task;
    switch (_overlay!) {
      case _LiveOverlay.display:
        final panel = OverlayPanel(
          key: _overlayKey,
          title: '显示设置',
          onBack: _closeOverlay,
          onClose: _closeOverlay,
          side: isSide,
          child: ViewerSettingsPanel(controller: task.viewer),
        );
        if (isSide) {
          final width = (size.width * 0.47).clamp(300.0, 380.0).toDouble();
          return Positioned(
            top: 8,
            bottom: 8,
            right: 10,
            width: width,
            child: panel,
          );
        }
        final maxHeight = math.min(
          size.height * 0.66,
          math.max(240.0, size.height - 24),
        );
        return Positioned(
          left: 10,
          right: 10,
          bottom: 12,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: panel,
          ),
        );

      case _LiveOverlay.engine:
        final panel = OverlayPanel(
          key: _overlayKey,
          title: 'SLAM 引擎',
          onBack: _closeOverlay,
          onClose: _closeOverlay,
          child: EngineChooserPanel(task: task, onChosen: _closeOverlay),
        );
        if (isSide) {
          return Positioned(
            right: 10,
            bottom: 10,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 520,
                maxHeight: size.height - 20,
              ),
              child: panel,
            ),
          );
        }
        final maxHeight = math.min(size.height * 0.7, 460.0);
        return Positioned(
          left: 10,
          right: 10,
          bottom: 12,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: panel,
          ),
        );

      case _LiveOverlay.status:
        final panel = OverlayPanel(
          key: _overlayKey,
          title: '任务状态',
          onBack: _closeOverlay,
          onClose: _closeOverlay,
          side: isSide,
          child: TaskStatusPanel(task: task),
        );
        if (isSide) {
          final width = (size.width * 0.47).clamp(300.0, 400.0).toDouble();
          return Positioned(
            top: 8,
            bottom: 8,
            right: 10,
            width: width,
            child: panel,
          );
        }
        final maxHeight = math.min(size.height * 0.72, 620.0);
        return Positioned(
          left: 10,
          right: 10,
          bottom: 12,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: panel,
          ),
        );

      case _LiveOverlay.result:
        final panel = OverlayPanel(
          key: _overlayKey,
          title: taskResultTitle(task),
          onBack: _closeOverlay,
          onClose: _closeOverlay,
          child: LiveResultPanel(
            task: task,
            onPrimary: _restart,
            onOpenLibrary: widget.onOpenLibrary == null ? null : _openLibrary,
            onOpenFiles: widget.onOpenFiles == null ? null : _openFiles,
          ),
        );
        if (isSide) {
          return Positioned(
            right: 10,
            bottom: 10,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 400,
                maxHeight: size.height - 20,
              ),
              child: panel,
            ),
          );
        }
        final maxHeight = math.min(size.height * 0.74, 560.0);
        return Positioned(
          left: 10,
          right: 10,
          bottom: 12,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: panel,
          ),
        );
    }
  }
}

/// Slim brand row shown in the idle state: brand + "PointTrail" on the left,
/// the 「状态」 button on the right. (While a task is active / terminal the
/// `LiveHud` owns the brand row and status button.)
class _IdleTopBar extends StatelessWidget {
  const _IdleTopBar({required this.onStatusTap});

  final VoidCallback onStatusTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
      child: Row(
        children: <Widget>[
          const Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              heightFactor: 1.0,
              child: LiveBrand(size: 30, fontSize: 20),
            ),
          ),
          const SizedBox(width: 6),
          LivePillButton(
            key: const ValueKey<String>('live-status-button'),
            label: '状态',
            icon: Icons.article_outlined,
            semanticLabel: '打开任务状态面板',
            onTap: onStatusTap,
          ),
        ],
      ),
    );
  }
}

/// Two-button floating rail: 适配 (viewer.resetView) and 显示 (viewer display
/// settings overlay). Vertical pill in portrait, horizontal pill in landscape
/// (short screens), positioned above the bottom region.
class _LiveRail extends StatelessWidget {
  const _LiveRail({
    required this.onFit,
    required this.onDisplay,
    this.horizontal = false,
  });

  final VoidCallback onFit;
  final VoidCallback onDisplay;
  final bool horizontal;

  @override
  Widget build(BuildContext context) {
    final fit = _RailButton(
      buttonKey: const ValueKey<String>('live-rail-fit'),
      icon: Icons.center_focus_strong_rounded,
      label: '适配',
      semanticLabel: '适配视角：重置相机并将旋转中心归零',
      onTap: onFit,
    );
    final display = _RailButton(
      buttonKey: const ValueKey<String>('live-rail-display'),
      icon: Icons.tune_rounded,
      label: '显示',
      semanticLabel: '打开显示设置',
      onTap: onDisplay,
    );
    return Material(
      color: const Color(0xE6112230),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: PtColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: horizontal
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                fit,
                const _RailDivider(vertical: true),
                display,
              ],
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                fit,
                const _RailDivider(vertical: false),
                display,
              ],
            ),
    );
  }
}

class _RailDivider extends StatelessWidget {
  const _RailDivider({required this.vertical});

  final bool vertical;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: vertical ? 1 : 24,
      height: vertical ? 24 : 1,
      color: PtColors.border.withValues(alpha: 0.9),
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
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 34, minHeight: 42),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Icon(icon, size: 20, color: PtColors.text),
                  const SizedBox(height: 2),
                  Text(
                    label,
                    maxLines: 1,
                    softWrap: false,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                      height: 1.2,
                      color: PtColors.textSoft,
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
