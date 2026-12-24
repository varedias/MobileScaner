import 'dart:async';

import 'package:flutter/material.dart';

import 'capture_viewer/capture_pcd_viewer.dart';
import 'capture_viewer/viewer_settings.dart';
import 'services/point_trail_bridge.dart';
import 'state/trail_controller.dart';
import 'theme.dart';
import 'ui/trail_home_page.dart';

/// Root widget for the PointTrail Flutter client.
///
/// Production (`main.dart`) uses the default `MethodChannelPointTrailBridge`
/// and the embedded Capture PCD viewer with its real [PcdFileParser].
/// Tests inject a `FakePointTrailBridge` / pre-built [TrailController] and
/// optionally a [CapturePcdViewerController] backed by a fake parser, so no
/// native view or real snapshot file is needed.
class PointTrailApp extends StatefulWidget {
  const PointTrailApp({
    super.key,
    this.bridge,
    this.controller,
    this.viewerController,
    this.pollInterval = const Duration(milliseconds: 350),
    this.snapshotInterval = kViewerSnapshotInterval,
  });

  /// Optional bridge override. When omitted a [MethodChannelPointTrailBridge]
  /// is created and owned by this widget.
  final PointTrailBridge? bridge;

  /// Optional pre-built controller (tests). When provided, [bridge] and
  /// [pollInterval] are ignored and the caller keeps ownership.
  final TrailController? controller;

  /// Optional viewer controller (tests / embedding). When omitted the home
  /// page creates and owns one with the real Capture PCD parser.
  final CapturePcdViewerController? viewerController;

  /// Status poll interval; defaults to 350 ms per the bridge contract.
  final Duration pollInterval;

  /// Live viewer-snapshot cadence; defaults to [kViewerSnapshotInterval]
  /// (1500 ms). `Duration.zero` disables the periodic feeder.
  final Duration snapshotInterval;

  @override
  State<PointTrailApp> createState() => _PointTrailAppState();
}

class _PointTrailAppState extends State<PointTrailApp> {
  late final TrailController _controller;
  MethodChannelPointTrailBridge? _ownedBridge;
  bool _ownsController = false;

  @override
  void initState() {
    super.initState();
    final injected = widget.controller;
    if (injected != null) {
      _controller = injected;
    } else {
      _ownsController = true;
      final bridge =
          widget.bridge ?? (_ownedBridge = MethodChannelPointTrailBridge());
      _controller = TrailController(bridge, pollInterval: widget.pollInterval);
    }
    if (!_controller.bootstrapped && !_controller.bootstrapping) {
      unawaited(_controller.bootstrap());
    }
  }

  @override
  void dispose() {
    if (_ownsController) {
      _controller.dispose();
      _ownedBridge?.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = buildPointTrailTheme();
    return MaterialApp(
      title: '点迹 · PointTrail',
      debugShowCheckedModeBanner: false,
      theme: theme,
      darkTheme: theme,
      themeMode: ThemeMode.dark,
      home: TrailHomePage(
        controller: _controller,
        viewerController: widget.viewerController,
        snapshotInterval: widget.snapshotInterval,
      ),
    );
  }
}
