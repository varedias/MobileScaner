import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../capture_viewer/capture_pcd_viewer.dart';
import '../capture_viewer/viewer_settings.dart';
import '../models/status.dart';
import '../models/status_label.dart';
import '../state/trail_controller.dart';
import '../theme.dart';
import '../util/legend.dart' show sessionStripText;
import '../util/metrics.dart';
import 'viewer_settings_page.dart';
import 'widgets/bottom_dock.dart';
import 'widgets/brand_mark.dart';
import 'widgets/engine_chooser.dart';
import 'widgets/hud.dart';
import 'widgets/idle_import_card.dart';
import 'widgets/overlay_panel.dart';
import 'widgets/pt_buttons.dart';

/// The two overlays of the core page.
enum _HomeOverlay { display, engine }

/// Focused, embeddable PointTrail core page — 0.14 fusion of the SLAM algorithm
/// output with **Capture's PCD viewer**.
///
/// Visual layers:
/// * full-screen [CapturePcdViewer] (pure-Flutter ditredi viewer ported from
///   Capture; pure black / deep-blue backgrounds only — no native CloudView,
///   no AndroidView);
/// * slim top HUD (brand/status, engine chip, 3 metrics), banners;
/// * idle: simple centered PCAP/ZZ import card;
/// * active: replay summary strip + viewer-driven legend above the dock;
/// * bottom dock: speed slider + 导入/更换录包, 停止, 导出 PCD;
/// * two-button rail: 适配 (viewer.resetView) and 显示 (viewer settings);
/// * two non-modal overlays: viewer display settings and the engine chooser.
///
/// Live snapshot feed: a periodic timer ([snapshotInterval]) observes the
/// controller status and, while a replay is active with points and the bridge
/// is not busy, asks the native side for a PCD snapshot of the current
/// registered cloud ([TrailController.captureViewerSnapshot]) and loads it into
/// the viewer. It takes one final snapshot when a session ends, loads a
/// one-off snapshot when points exist but the viewer is empty (e.g. after
/// stop), and clears the viewer whenever there are no points (idle / import
/// reset / engine switch) or on `onNewMap`. Failures are silent and retried on
/// the next tick; results that arrive after a reset/new map are discarded.
class TrailHomePage extends StatefulWidget {
  const TrailHomePage({
    super.key,
    required this.controller,
    this.viewerController,
    this.snapshotInterval = kViewerSnapshotInterval,
  });

  final TrailController controller;

  /// Optional viewer controller (tests / embedding). When omitted the page
  /// creates and owns a [CapturePcdViewerController] with the real
  /// [PcdFileParser].
  final CapturePcdViewerController? viewerController;

  /// Live snapshot cadence. `Duration.zero` disables the periodic feed.
  final Duration snapshotInterval;

  @override
  State<TrailHomePage> createState() => _TrailHomePageState();
}

class _TrailHomePageState extends State<TrailHomePage>
    with WidgetsBindingObserver {
  _HomeOverlay? _overlay;

  /// Measures the bottom (summary/legend + dock) region so SnackBars can float
  /// just above it instead of covering the dock controls.
  final GlobalKey _bottomRegionKey = GlobalKey();

  late final CapturePcdViewerController _viewer;
  late final bool _ownsViewer;

  Timer? _snapshotTimer;
  bool _snapshotInFlight = false;

  /// Incremented whenever the displayed cloud is reset (onNewMap, engine
  /// switch, idle clear). In-flight snapshot/parse results from an older epoch
  /// are discarded.
  int _cloudEpoch = 0;
  bool _wasActive = false;
  bool _finalSnapshotPending = false;

  String? _engineAtChooserOpen;

  StreamSubscription<void>? _newMapSub;
  StreamSubscription<String>? _messageSub;
  StreamSubscription<String>? _viewerMessageSub;

  TrailController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _ownsViewer = widget.viewerController == null;
    _viewer = widget.viewerController ?? CapturePcdViewerController();
    WidgetsBinding.instance.addObserver(this);
    _newMapSub = _c.newMaps.listen((_) {
      if (mounted) _resetForNewMap();
    });
    _messageSub = _c.messages.listen(_showMessage);
    _viewerMessageSub = _viewer.messages.listen(_showMessage);
    if (widget.snapshotInterval > Duration.zero) {
      _snapshotTimer = Timer.periodic(
        widget.snapshotInterval,
        (_) => unawaited(_onSnapshotTick()),
      );
    }
  }

  @override
  void dispose() {
    _snapshotTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _newMapSub?.cancel();
    _messageSub?.cancel();
    _viewerMessageSub?.cancel();
    if (_ownsViewer) _viewer.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _c;
    if (!controller.bootstrapped) return;
    if (state == AppLifecycleState.resumed) {
      controller.startPolling();
    } else if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      controller.stopPolling();
    }
  }

  // ---------------------------------------------------------------------------
  // Live snapshot feeder (algorithm output → Capture PCD viewer)
  // ---------------------------------------------------------------------------

  /// `cacheDir/pointtrail_viewer_snapshot.pcd`; falls back to the system temp
  /// directory when the native cache dir is unknown. The file is overwritten
  /// on every snapshot.
  String get _snapshotPath {
    final dir = _c.cacheDir.trim();
    final base = dir.isEmpty ? Directory.systemTemp.path : dir;
    return '$base/$kViewerSnapshotFileName';
  }

  Future<void> _onSnapshotTick() async {
    if (!mounted || _snapshotInFlight) return;
    final c = _c;
    final v = _viewer;
    final status = c.status;
    if (!c.bootstrapped || status == null) return;

    final active = status.active;
    final hasPoints = status.hasPoints;

    if (!hasPoints) {
      // Idle / import reset / engine switch: nothing to show. Bump the epoch
      // so any in-flight snapshot result is discarded.
      _wasActive = false;
      _finalSnapshotPending = false;
      if (v.hasData || v.isLoading) {
        _cloudEpoch++;
        v.clear();
      }
      return;
    }

    if (active && !_wasActive) {
      // A new replay session starts: drop the previous session's cloud (so the
      // first snapshot of the new cloud resets camera / pivot / selection).
      _finalSnapshotPending = false;
      if (v.hasData || v.isLoading) {
        _cloudEpoch++;
        v.clear();
      }
    }

    final bool due;
    if (active) {
      // Regular live refresh each tick, skipped while a native action is busy.
      due = !c.isBusy;
    } else if (_wasActive) {
      // active → inactive transition: take the final snapshot once (retried on
      // the next tick if it fails).
      _finalSnapshotPending = true;
      due = true;
    } else {
      // Points exist but the viewer is empty (e.g. stopped before the first
      // tick, or a previous snapshot failed): load one snapshot.
      due = !v.hasData || _finalSnapshotPending;
    }

    if (due) {
      final ok = await _takeSnapshot();
      if (ok && !active) _finalSnapshotPending = false;
    }
    if (mounted) _wasActive = active;
  }

  Future<bool> _takeSnapshot() async {
    final c = _c;
    final v = _viewer;
    _snapshotInFlight = true;
    final epoch = _cloudEpoch;
    try {
      final ok = await c.captureViewerSnapshot(_snapshotPath);
      if (!ok) return false;
      if (!mounted || epoch != _cloudEpoch) return false;
      return await v.loadSnapshot(_snapshotPath);
    } finally {
      _snapshotInFlight = false;
    }
  }

  // ---------------------------------------------------------------------------
  // Overlay state
  // ---------------------------------------------------------------------------

  void _openOverlay(_HomeOverlay overlay) {
    if (!mounted) return;
    setState(() {
      _engineAtChooserOpen = null;
      _overlay = overlay;
    });
  }

  void _closeOverlay() {
    if (!mounted || _overlay == null) return;
    setState(() {
      _overlay = null;
      _engineAtChooserOpen = null;
    });
  }

  void _toggleEngineChooser() {
    if (!mounted) return;
    setState(() {
      if (_overlay == _HomeOverlay.engine) {
        _overlay = null;
        _engineAtChooserOpen = null;
      } else {
        _engineAtChooserOpen = _c.engineId;
        _overlay = _HomeOverlay.engine;
      }
    });
  }

  /// Called by the engine chooser after a successful switch (or re-tapping the
  /// current engine). A real engine change while idle drops the old viewer
  /// cloud; the next tick loads a fresh snapshot for the new engine.
  void _onEngineChosen() {
    final before = _engineAtChooserOpen;
    final changed = before != null && _c.engineId != before;
    _closeOverlay();
    if (changed && mounted) {
      _cloudEpoch++;
      _wasActive = false;
      _finalSnapshotPending = false;
      _viewer.clear();
    }
  }

  void _resetForNewMap() {
    if (!mounted) return;
    _cloudEpoch++;
    _wasActive = false;
    _finalSnapshotPending = false;
    setState(() => _overlay = null);
    _viewer.clear();
  }

  // ---------------------------------------------------------------------------
  // SnackBars
  // ---------------------------------------------------------------------------

  /// Distance between the floating SnackBar and the bottom of the safe area.
  ///
  /// With no overlay open the SnackBar is lifted just above the measured
  /// summary/legend + dock region so it never covers the speed slider or the
  /// action buttons. With an overlay open it floats near the bottom edge over
  /// the overlay surface.
  double _snackBarBottomInset() {
    if (_overlay != null) return 20;
    final renderObject = _bottomRegionKey.currentContext?.findRenderObject();
    if (renderObject is RenderBox &&
        renderObject.hasSize &&
        renderObject.size.height > 0) {
      return 12 + renderObject.size.height + 8;
    }
    return 96;
  }

  void _showMessage(String message) {
    if (!mounted) return;
    final text = message.trim();
    if (text.isEmpty) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(text, maxLines: 3, overflow: TextOverflow.ellipsis),
        duration: const Duration(seconds: 3),
        margin: EdgeInsets.fromLTRB(14, 0, 14, _snackBarBottomInset()),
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
        if (!didPop && _overlay != null) _closeOverlay();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: AnimatedBuilder(
          animation: Listenable.merge(<Listenable>[_c, _viewer]),
          builder: (context, _) {
            final c = _c;
            if (!c.bootstrapped) {
              if (c.bootstrapping || c.bootstrapError == null) {
                return const _SplashView();
              }
              return _BootstrapErrorView(controller: c);
            }
            return _buildHome(context);
          },
        ),
      ),
    );
  }

  Widget _buildHome(BuildContext context) {
    return Stack(
      children: <Widget>[
        Positioned.fill(
          child: CapturePcdViewer(
            controller: _viewer,
            // Tapping the uncovered map while an overlay is open closes it
            // (native onMapTap no longer fires without the AndroidView).
            onTap: _overlay != null ? _closeOverlay : null,
          ),
        ),
        Positioned.fill(
          child: SafeArea(
            minimum: EdgeInsets.zero,
            child: LayoutBuilder(
              builder: (context, constraints) => Stack(
                clipBehavior: Clip.none,
                children: <Widget>[
                  _buildOverlayLayer(context, constraints.biggest),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildOverlayLayer(BuildContext context, Size size) {
    final c = _c;
    final isSide = size.width > size.height * 1.15 && size.width >= 560;
    if (_overlay != null) return _buildOpenOverlay(size, isSide);

    final status = c.status;
    final descriptor = status == null
        ? StatusDescriptor(label: c.engineName, warn: false)
        : describeStatus(status);
    final idle = status == null || status.isIdleEmpty;
    final importLabel = status?.importProgress;
    final statusError = status?.error.trim() ?? '';
    final errorBanner = statusError.isNotEmpty
        ? statusError
        : (c.connectionError?.trim().isNotEmpty ?? false)
        ? c.connectionError!.trim()
        : null;
    final stripText = status == null ? null : sessionStripText(status);
    final legend = _viewer.hasData ? _viewer.legend : null;
    final hasBottomInfo = stripText != null || legend != null;
    // Right lane kept free for the floating rail next to the idle card.
    final railLane = isSide ? 82.0 : 54.0;

    return Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        Positioned.fill(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              HudHeader(
                engineName: c.engineName,
                descriptor: descriptor,
                onEngineTap: _toggleEngineChooser,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                child: MetricsCard(
                  readings: metricsForStatus(
                    status ?? const TrailStatus(),
                    engineMatchLabel: c.selectedEngine?.matchLabel,
                  ),
                ),
              ),
              if (importLabel != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                  child: ImportBanner(label: importLabel),
                ),
              if (errorBanner != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                  child: ErrorBanner(message: errorBanner),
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
                            6,
                            railLane,
                            6,
                          ),
                          child: Center(
                            child: SingleChildScrollView(
                              key: const ValueKey<String>('idle-scroll'),
                              physics: const ClampingScrollPhysics(),
                              child: IdleImportCard(
                                compact: isSide || size.height < 540,
                                enabled: !c.isBusy,
                                onPick: () => c.pickPcap(),
                              ),
                            ),
                          ),
                        ),
                      ),
                    Positioned(
                      right: 8,
                      bottom: 8,
                      child: SideRail(
                        horizontal: isSide,
                        onFit: _viewer.resetView,
                        onDisplay: () => _openOverlay(_HomeOverlay.display),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                key: _bottomRegionKey,
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (hasBottomInfo)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Align(
                          alignment: Alignment.bottomLeft,
                          heightFactor: 1.0,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 440),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: <Widget>[
                                if (stripText != null)
                                  SessionStrip(
                                    text: stripText,
                                    active: status?.active ?? false,
                                  ),
                                if (stripText != null && legend != null)
                                  const SizedBox(height: 6),
                                if (legend != null)
                                  LegendCard(
                                    text: legend.text,
                                    colors: legend.colors,
                                    lowLabel: legend.lowLabel,
                                    highLabel: legend.highLabel,
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    BottomDock(controller: c),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildOpenOverlay(Size size, bool isSide) {
    final c = _c;
    switch (_overlay!) {
      case _HomeOverlay.display:
        final panel = OverlayPanel(
          key: const ValueKey<String>('overlay-display'),
          title: '显示设置',
          onBack: _closeOverlay,
          onClose: _closeOverlay,
          side: isSide,
          child: ViewerSettingsPanel(controller: _viewer),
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
      case _HomeOverlay.engine:
        final panel = OverlayPanel(
          key: const ValueKey<String>('overlay-engine'),
          title: 'SLAM 引擎',
          onBack: _closeOverlay,
          onClose: _closeOverlay,
          child: EngineChooser(controller: c, onChosen: _onEngineChosen),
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
    }
  }
}

/// Shown while bootstrap is running (or before the first status snapshot).
class _SplashView extends StatelessWidget {
  const _SplashView();

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      key: const ValueKey<String>('splash-view'),
      color: const Color(0xFF060B12),
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xF20E1B26),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: PtColors.border),
              ),
              padding: const EdgeInsets.fromLTRB(30, 24, 30, 22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const BrandMark(size: 52),
                  const SizedBox(height: 12),
                  Text(
                    'PointTrail',
                    style: PtText.brand.copyWith(fontSize: 26),
                  ),
                  const SizedBox(height: 16),
                  const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2.2),
                  ),
                  const SizedBox(height: 10),
                  const Text('正在启动…', style: PtText.muted),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shown when bootstrap fails (e.g. non-Android platform without a bridge).
class _BootstrapErrorView extends StatelessWidget {
  const _BootstrapErrorView({required this.controller});

  final TrailController controller;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      key: const ValueKey<String>('bootstrap-error-view'),
      color: const Color(0xFF060B12),
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xF20E1B26),
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: PtColors.borderStrong),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.45),
                      blurRadius: 34,
                      offset: const Offset(0, 14),
                    ),
                  ],
                ),
                padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    const Center(child: BrandMark(size: 50)),
                    const SizedBox(height: 14),
                    const Text(
                      '无法连接点迹服务',
                      textAlign: TextAlign.center,
                      style: PtText.panelTitle,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      controller.bootstrapError ?? '启动失败，请稍后重试',
                      textAlign: TextAlign.center,
                      style: PtText.muted.copyWith(height: 1.5),
                    ),
                    const SizedBox(height: 18),
                    PtPrimaryButton(
                      key: const ValueKey<String>('bootstrap-retry'),
                      label: '重试',
                      icon: Icons.refresh_rounded,
                      onPressed: controller.bootstrapping
                          ? null
                          : () => controller.bootstrap(),
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      '点迹原生服务仅在 Android 设备上可用。其他平台没有原生点云与实时快照，'
                      '因此不显示伪造的点云。',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.5,
                        color: PtColors.faint,
                      ),
                    ),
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
