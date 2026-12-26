import 'dart:io';

import 'package:flutter/material.dart';

import '../core/formatters.dart';
import '../license/license_service.dart';
import '../license/license_state.dart';
import '../task/mapping_task_controller.dart';
import '../task/task_phase.dart';
import '../theme.dart';
import '../ui/files/file_manager_page.dart';
import '../ui/library/pcd_library_page.dart';
import '../ui/library/pcd_viewer_page.dart';
import '../ui/license/settings_page.dart';
import '../ui/live/live_mapping_page.dart';

/// Four-tab shell of the fused app, styled after Capture:
///
/// a white rounded top tab bar (`建图 / 文件 / 地图 / 设置`; active tab on a
/// light-blue fill with bold blue text) above an [IndexedStack] of the pages.
/// The live page stays alive in the stack and the task controller is owned by
/// the app root — switching tabs never interrupts a running task.
///
/// **Fullscreen mapping (v0.17)**: while the 建图 tab is showing and a task is
/// running or has a result (phase != idle), the top tab bar is hidden and the
/// live page gets the whole screen (`_immersive`, default true). Starting a
/// task — including a replay-test started from the file manager — auto-enters
/// fullscreen; `退出全屏` (floating control panel) sets `_immersive = false` so
/// the tabs + the regular left-panel layout come back. Idle always shows the
/// tabs and the start card.
///
/// `onReplayFile` lets the file manager start an imported `.zz / .pcap` replay
/// test: it refuses while a task is active, otherwise switches to 建图,
/// re-enters fullscreen and starts the replay.
///
/// **快速出 PCD (v0.29)**: `onFastPcdFile` lets a `.zz / .pcap` record run the
/// same SLAM pipeline at the safe fast replay speed (2×; 8× was removed after
/// it produced outlier points on device) with **no modeling UI**
/// — a dedicated lightweight progress screen replaces the whole shell; no
/// live preview, snapshot, viewer or HUD is built. When the replay finishes
/// the saved `.pcd` is opened directly in [PcdViewerPage]; after returning
/// the app lands back on the 文件 tab.
class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.task,
    required this.license,
    required this.licenseService,
    required this.onLicenseDeactivated,
  });

  final MappingTaskController task;
  final LicenseState license;
  final LicenseService licenseService;
  final Future<void> Function() onLicenseDeactivated;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _index = 0;

  /// True = fullscreen while mapping / showing a result in the 建图 tab.
  bool _immersive = true;
  late TaskPhase _lastPhase;

  // --- 快速出 PCD (v0.29) ----------------------------------------------------
  /// Terminal state of the fast run was already handled (open / error).
  bool _fastHandled = false;

  /// The user pressed 取消 on the fast progress screen: stop + return to files
  /// instead of opening the (partial) PCD.
  bool _fastCancelRequested = false;

  /// True while the result viewer route is being pushed (covers the shell).
  bool _fastOpening = false;

  /// Failure message shown on the dedicated fast progress screen.
  String? _fastError;

  @override
  void initState() {
    super.initState();
    _lastPhase = widget.task.phase;
    widget.task.addListener(_onTaskChanged);
  }

  @override
  void didUpdateWidget(covariant AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.task, widget.task)) {
      oldWidget.task.removeListener(_onTaskChanged);
      _lastPhase = widget.task.phase;
      widget.task.addListener(_onTaskChanged);
    }
  }

  @override
  void dispose() {
    widget.task.removeListener(_onTaskChanged);
    super.dispose();
  }

  /// Auto fullscreen whenever a task leaves idle (start button, 导入测试,
  /// replay from the file manager, 再次建图 …). If the user had pressed
  /// `退出全屏` during the previous task, the next task still starts large.
  void _onTaskChanged() {
    final phase = widget.task.phase;
    if (phase == _lastPhase) return;
    final wasIdle = _lastPhase == TaskPhase.idle;
    final isIdle = phase == TaskPhase.idle;
    _lastPhase = phase;
    if (!mounted) return;
    if (_handleFastTaskChange(phase)) return;
    if (wasIdle && !isIdle) {
      // Auto fullscreen on every task start — even if the user had pressed
      // 退出全屏 during the previous task. Rebuild so the tab bar hides.
      setState(() => _immersive = true);
    } else if (!wasIdle && isIdle) {
      // clearResult() / idle: rebuild so the tab bar comes back.
      setState(() {});
    }
  }

  /// Handles all state transitions of a 「快速出 PCD」 task. Returns true when
  /// the change belongs to that mode (so the normal auto-fullscreen logic is
  /// skipped). No modeling page is ever shown for it.
  bool _handleFastTaskChange(TaskPhase phase) {
    final task = widget.task;
    if (!task.isFastPcdMode) return false;
    if (phase == TaskPhase.starting || phase == TaskPhase.capturing) {
      setState(() {
        _immersive = false;
        _fastHandled = false;
        _fastCancelRequested = false;
        _fastOpening = false;
        _fastError = null;
      });
      return true;
    }
    if (phase == TaskPhase.stopping) {
      // Keep _fastCancelRequested: the user may have pressed 取消.
      setState(() {});
      return true;
    }
    if (phase.isTerminal) {
      if (_fastHandled) return true;
      _fastHandled = true;
      if (_fastCancelRequested) {
        // 取消: stop already saved whatever was registered; do not open it,
        // return to 文件 and clear the result state.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          task.clearResult();
          setState(() {
            _index = 1;
            _immersive = false;
            _fastHandled = false;
            _fastCancelRequested = false;
            _fastOpening = false;
            _fastError = null;
          });
        });
        return true;
      }
      final pcd = task.pcdPath;
      final error = task.error;
      final ok =
          error == null &&
          pcd != null &&
          pcd.trim().isNotEmpty &&
          File(pcd).existsSync();
      if (ok) {
        _fastOpening = true;
        setState(() => _fastError = null);
        // Let the progress frame paint "处理完成，正在打开…" first, then push.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _openFastPcd(pcd);
        });
      } else {
        setState(() {
          _fastOpening = false;
          _fastError = error?.trim().isNotEmpty == true
              ? error!
              : '未生成 PCD（可能没有有效点云）';
        });
      }
      return true;
    }
    // idle: normal shell resumes.
    if (_fastHandled || _fastCancelRequested || _fastError != null) {
      setState(() {
        _fastHandled = false;
        _fastCancelRequested = false;
        _fastOpening = false;
        _fastError = null;
      });
    }
    return true;
  }

  /// 文件页「快速出 PCD」入口: no tab switch, no live page; the build method
  /// swaps the whole shell for the lightweight progress screen while it runs.
  Future<void> _onFastPcdFile(String path) async {
    final task = widget.task;
    if (task.isActive) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.hideCurrentSnackBar();
      messenger?.showSnackBar(
        const SnackBar(
          content: Text('任务进行中，请先停止'),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }
    _fastHandled = false;
    _fastCancelRequested = false;
    _fastOpening = false;
    _fastError = null;
    final ok = await task.startFastPcd(path);
    if (!ok && mounted) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.hideCurrentSnackBar();
      messenger?.showSnackBar(
        const SnackBar(
          content: Text('快速出 PCD 启动失败'),
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  /// 取消: stop the replay/SLAM (keeps whatever was registered), return to the
  /// file list without opening a partial result.
  Future<void> _cancelFastPcd() async {
    final task = widget.task;
    if (!task.isActive) return;
    setState(() => _fastCancelRequested = true);
    await task.stopTask();
  }

  /// 失败页「重试」: replay the same recording in fast mode again.
  Future<void> _retryFastPcd() async {
    final task = widget.task;
    if (task.isActive) return;
    setState(() {
      _fastError = null;
      _fastHandled = false;
      _fastCancelRequested = false;
      _fastOpening = false;
    });
    await task.retryReplay();
  }

  /// 失败页「返回文件」: clear the failed result and go back to the file tab.
  void _backFromFastError() {
    final task = widget.task;
    task.clearResult();
    setState(() {
      _index = 1;
      _immersive = false;
      _fastError = null;
      _fastHandled = false;
      _fastCancelRequested = false;
      _fastOpening = false;
    });
  }

  /// Opens the freshly generated PCD directly in the shared PCD viewer. After
  /// the viewer is popped, clears the task and lands on the 文件 tab.
  Future<void> _openFastPcd(String path) async {
    if (!mounted) return;
    final task = widget.task;
    final base = task.baseName?.trim();
    final fileName = base != null && base.isNotEmpty
        ? (base.toLowerCase().endsWith('.pcd') ? base : '$base.pcd')
        : path.split(RegExp(r'[\\/]')).last;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => PcdViewerPage(filePath: path, fileName: fileName),
        ),
      );
    } finally {
      if (mounted) {
        task.clearResult();
        setState(() {
          _index = 1;
          _immersive = false;
          _fastHandled = false;
          _fastCancelRequested = false;
          _fastOpening = false;
          _fastError = null;
        });
      }
    }
  }

  void _select(int index) {
    if (_index == index) return;
    setState(() => _index = index);
  }

  void _exitFullscreen() {
    if (!_immersive) return;
    setState(() => _immersive = false);
  }

  void _enterFullscreen() {
    if (_immersive) return;
    setState(() => _immersive = true);
  }

  /// 文件页的「回放测试」入口：任务进行中拒绝；否则切到建图页、进入全屏并开始回放。
  Future<void> _onReplayFile(String path) async {
    final task = widget.task;
    if (task.isActive) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.hideCurrentSnackBar();
      messenger?.showSnackBar(
        const SnackBar(
          content: Text('任务进行中，请先停止'),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }
    if (mounted) {
      setState(() {
        _immersive = true;
        _index = 0;
      });
    }
    await task.startReplay(path);
  }

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).height < 460;
    final phase = widget.task.phase;
    if (widget.task.isFastPcdMode && phase != TaskPhase.idle) {
      if (phase.isTerminal &&
          !_fastHandled &&
          !_fastOpening &&
          _fastError == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && widget.task.isFastPcdMode) {
            _handleFastTaskChange(widget.task.phase);
          }
        });
      }
      // 快速出 PCD: dedicated minimal progress screen — the tabs, live page,
      // live viewer, HUD and all modeling chrome are NOT built / NOT shown.
      return _FastPcdScreen(
        task: widget.task,
        error: _fastError,
        opening: _fastOpening,
        onCancel: _cancelFastPcd,
        onRetry: _retryFastPcd,
        onBack: _backFromFastError,
      );
    }
    final fullscreenLive = _index == 0 && _immersive && phase != TaskPhase.idle;
    final liveFullscreenArg = _immersive && phase != TaskPhase.idle;

    final pages = IndexedStack(
      index: _index,
      children: <Widget>[
        LiveMappingPage(
          task: widget.task,
          fullscreen: liveFullscreenArg,
          onEnterFullscreen: _enterFullscreen,
          onExitFullscreen: _exitFullscreen,
          onOpenLibrary: () => _select(2),
          onOpenFiles: () => _select(1),
        ),
        FileManagerPage(
          task: widget.task,
          onReplayFile: _onReplayFile,
          onFastPcdFile: _onFastPcdFile,
        ),
        PcdLibraryPage(task: widget.task),
        SettingsPage(
          licenseService: widget.licenseService,
          license: widget.license,
          onDeactivated: widget.onLicenseDeactivated,
          version: widget.task.version,
          build: widget.task.build,
          storageDirectory: widget.task.outputDirectory,
        ),
      ],
    );

    return Scaffold(
      backgroundColor: fullscreenLive ? Colors.black : PtColors.bg,
      body: SafeArea(
        // Fullscreen live canvas is edge-to-edge; only its floating chrome is
        // insets-aware. Every other state keeps the regular safe-area padding.
        top: !fullscreenLive,
        bottom: !fullscreenLive,
        left: !fullscreenLive,
        right: !fullscreenLive,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // Keep the Column child count / position stable so the live page
            // state survives fullscreen <-> windowed toggles.
            if (fullscreenLive)
              const SizedBox.shrink()
            else
              _TopTabBar(index: _index, onSelect: _select, compact: compact),
            Expanded(child: pages),
          ],
        ),
      ),
    );
  }
}

/// Lightweight full-screen progress for 「快速出 PCD」 (v0.29).
///
/// Deliberately contains **no** point-cloud canvas, HUD, metrics, replay-speed
/// chips or any modeling chrome: just file name, progress, elapsed time, a
/// short note and 取消 / 重试 / 返回文件. The replay runs at 2× in the
/// background; on success AppShell opens [PcdViewerPage] directly.
class _FastPcdScreen extends StatelessWidget {
  const _FastPcdScreen({
    required this.task,
    required this.error,
    required this.opening,
    required this.onCancel,
    required this.onRetry,
    required this.onBack,
  });

  final MappingTaskController task;
  final String? error;
  final bool opening;
  final Future<void> Function() onCancel;
  final Future<void> Function() onRetry;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final phase = task.phase;
    final rs = task.replayStatus;
    // Derive a failure message from the task too, so the error UI is still
    // correct if the shell was rebuilt after the task had already failed.
    final err =
        error ??
        ((phase == TaskPhase.failed || task.error != null)
            ? (task.error?.trim().isNotEmpty == true
                  ? task.error
                  : '未生成 PCD（可能没有有效点云）')
            : null);
    final failed = err != null;
    final stopping = phase == TaskPhase.stopping;
    final done =
        !failed &&
        (phase == TaskPhase.completed || (opening && !task.isActive));
    final total = rs.total;
    final progress = total > 0 ? (rs.sent / total).clamp(0.0, 1.0) : null;
    final speed = rs.speed > 0
        ? rs.speed
        : MappingTaskController.fastReplaySpeed;
    final fileName = task.replayFileName ?? '录包';
    final title = failed
        ? '快速出 PCD 失败'
        : done
        ? 'PCD 已生成'
        : stopping
        ? '正在停止…'
        : '正在快速生成 PCD';
    return PopScope(
      canPop: false,
      child: Scaffold(
        key: const ValueKey<String>('fast-pcd-screen'),
        backgroundColor: PtColors.bg,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Container(
                  key: const ValueKey<String>('fast-pcd-card'),
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
                  decoration: BoxDecoration(
                    color: PtColors.surface,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: PtColors.border),
                    boxShadow: const <BoxShadow>[
                      BoxShadow(
                        color: Color(0x12000000),
                        blurRadius: 20,
                        offset: Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Container(
                            width: 42,
                            height: 42,
                            decoration: BoxDecoration(
                              color: failed
                                  ? PtColors.dangerSurface
                                  : PtColors.accentSurface,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(
                              failed
                                  ? Icons.error_outline_rounded
                                  : Icons.bolt_rounded,
                              size: 24,
                              color: failed ? PtColors.danger : PtColors.accent,
                            ),
                          ),
                          const SizedBox(width: 11),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Text(
                                  title,
                                  key: const ValueKey<String>('fast-pcd-title'),
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700,
                                    height: 1.25,
                                    color: PtColors.text,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  fileName,
                                  key: const ValueKey<String>('fast-pcd-file'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w500,
                                    height: 1.3,
                                    color: PtColors.muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      if (failed) ...<Widget>[
                        Text(
                          err,
                          key: const ValueKey<String>('fast-pcd-error'),
                          style: const TextStyle(
                            fontSize: 13,
                            height: 1.45,
                            color: PtColors.danger,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: OutlinedButton(
                                key: const ValueKey<String>('fast-pcd-back'),
                                onPressed: onBack,
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size.fromHeight(44),
                                  foregroundColor: PtColors.textSoft,
                                  side: const BorderSide(
                                    color: PtColors.borderStrong,
                                  ),
                                ),
                                child: const Text('返回文件'),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: FilledButton(
                                key: const ValueKey<String>('fast-pcd-retry'),
                                onPressed: onRetry,
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size.fromHeight(44),
                                  backgroundColor: PtColors.accent,
                                  foregroundColor: Colors.white,
                                ),
                                child: const Text('重试'),
                              ),
                            ),
                          ],
                        ),
                      ] else ...<Widget>[
                        if (done)
                          const _FastDoneRow()
                        else ...<Widget>[
                          ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              key: const ValueKey<String>('fast-pcd-progress'),
                              value: stopping ? null : progress,
                              minHeight: 7,
                              backgroundColor: PtColors.accentSurface,
                              valueColor: const AlwaysStoppedAnimation<Color>(
                                PtColors.accent,
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            key: const ValueKey<String>('fast-pcd-stats'),
                            children: <Widget>[
                              Expanded(
                                child: Text(
                                  total > 0
                                      ? '已处理 ${formatThousands(rs.sent)} / ${formatThousands(total)} 包'
                                      : '正在启动算法…',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w500,
                                    color: PtColors.textSoft,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '${speed.toStringAsFixed(0)}× 快速 · ${formatClock(task.elapsed)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                  color: PtColors.accent,
                                ),
                              ),
                            ],
                          ),
                        ],
                        if (!done) ...<Widget>[
                          const SizedBox(height: 12),
                          const Text(
                            '后台直接运行 SLAM 算法，不显示实时点云与建模界面。\n完成后自动打开生成的 PCD 结果。',
                            style: TextStyle(
                              fontSize: 12.5,
                              height: 1.45,
                              color: PtColors.muted,
                            ),
                          ),
                          const SizedBox(height: 14),
                          OutlinedButton(
                            key: const ValueKey<String>('fast-pcd-cancel'),
                            onPressed: stopping ? null : onCancel,
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(42),
                              foregroundColor: PtColors.textSoft,
                              side: const BorderSide(
                                color: PtColors.borderStrong,
                              ),
                            ),
                            child: Text(stopping ? '正在停止…' : '取消'),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FastDoneRow extends StatelessWidget {
  const _FastDoneRow();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2.2,
              color: PtColors.accent,
            ),
          ),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              '处理完成，正在打开 PCD 结果…',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: PtColors.textSoft,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NavItem {
  const _NavItem(this.label, this.keyName);

  final String label;
  final String keyName;
}

/// Capture-style top tab bar: one white rounded container, four equal tabs,
/// the active tab filled with light blue (#DCEBFB) and bold blue text.
class _TopTabBar extends StatelessWidget {
  const _TopTabBar({
    required this.index,
    required this.onSelect,
    required this.compact,
  });

  final int index;
  final ValueChanged<int> onSelect;
  final bool compact;

  static const _items = <_NavItem>[
    _NavItem('建图', 'nav-live'),
    _NavItem('文件', 'nav-files'),
    _NavItem('地图', 'nav-maps'),
    _NavItem('设置', 'nav-settings'),
  ];

  @override
  Widget build(BuildContext context) {
    final barHeight = compact ? 36.0 : 42.0;
    return Padding(
      padding: EdgeInsets.fromLTRB(10, compact ? 6 : 8, 10, compact ? 4 : 6),
      child: Container(
        key: const ValueKey<String>('app-top-tabs'),
        height: barHeight + 8,
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: PtColors.surface,
          borderRadius: BorderRadius.circular(PtRadii.card),
          border: Border.all(color: PtColors.border),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.04),
              blurRadius: 10,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          children: <Widget>[
            for (var i = 0; i < _items.length; i++) ...<Widget>[
              if (i > 0) const SizedBox(width: 4),
              Expanded(
                child: _TabButton(
                  item: _items[i],
                  selected: i == index,
                  compact: compact,
                  onTap: () => onSelect(i),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _TabButton extends StatelessWidget {
  const _TabButton({
    required this.item,
    required this.selected,
    required this.compact,
    required this.onTap,
  });

  final _NavItem item;
  final bool selected;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? PtColors.accent : PtColors.textSoft;
    return Semantics(
      button: true,
      selected: selected,
      label: '${item.label}标签页',
      child: ExcludeSemantics(
        child: Material(
          color: selected ? PtColors.accentSurface : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(
              color: selected ? const Color(0xFFBBD9F5) : Colors.transparent,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey<String>(item.keyName),
            onTap: onTap,
            child: Center(
              child: Text(
                item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: compact ? 13.5 : 15,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  height: 1.2,
                  letterSpacing: 0.2,
                  color: fg,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
