import 'dart:async';

import 'package:flutter/material.dart';

import '../acquisition/udp_capture_service.dart';
import '../engine/mapping_bridge.dart';
import '../license/license_service.dart';
import '../license/license_state.dart';
import '../task/mapping_task_controller.dart';
import '../theme.dart';
import '../ui/license/license_activation_page.dart';
import '../ui/widgets/brand_mark.dart';
import 'app_shell.dart';

/// Root of MobileScaner.
///
/// * gates entry on the offline registration code ported from Capture
///   (`LicenseService` + `LicenseActivationPage`; no login / no server);
/// * owns the application-level [MappingTaskController] so a mapping task keeps
///   running across page/tab changes;
/// * wires the production engine bridge (`pointtrail/mapping`) and Capture's
///   UDP acquisition (`UdpCaptureService`). Tests inject fakes.
class MobileScanerApp extends StatefulWidget {
  const MobileScanerApp({
    super.key,
    this.taskController,
    this.licenseService,
    this.initialLicense,
  });

  /// Optional pre-built task controller (tests / embedding). When omitted the
  /// app creates one with the production bridge + UDP acquisition.
  final MappingTaskController? taskController;

  /// Optional license service override (tests).
  final LicenseService? licenseService;

  /// When provided, the license gate is evaluated immediately (no splash).
  final LicenseState? initialLicense;

  @override
  State<MobileScanerApp> createState() => _MobileScanerAppState();
}

class _MobileScanerAppState extends State<MobileScanerApp> {
  late final MappingTaskController _task;
  late final bool _ownsTask;
  late final LicenseService _licenseService;
  late LicenseState _license;
  late bool _licenseKnown;

  @override
  void initState() {
    super.initState();
    _licenseService = widget.licenseService ?? LicenseService();
    _license = widget.initialLicense ?? const LicenseState();
    _licenseKnown = widget.initialLicense != null;
    final injected = widget.taskController;
    if (injected != null) {
      _task = injected;
      _ownsTask = false;
    } else {
      _task = MappingTaskController(
        bridge: MethodChannelMappingBridge(),
        acquisition: UdpCaptureService(),
      );
      _ownsTask = true;
    }
    if (!_task.bootstrapped && !_task.bootstrapping) {
      unawaited(_task.bootstrap());
    }
    if (!_licenseKnown) unawaited(_refreshLicense());
  }

  Future<void> _refreshLicense() async {
    final next = await _licenseService.getLicenseState();
    if (!mounted) return;
    setState(() {
      _license = next;
      _licenseKnown = true;
    });
  }

  Future<void> _onLicenseDeactivated() async {
    await _refreshLicense();
  }

  @override
  void dispose() {
    if (_ownsTask) _task.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = buildPointTrailTheme();
    Widget home;
    if (!_licenseKnown) {
      home = const _BootSplash();
    } else if (!_license.isValid) {
      home = LicenseActivationPage(onActivated: _refreshLicense);
    } else {
      home = AppShell(
        task: _task,
        license: _license,
        licenseService: _licenseService,
        onLicenseDeactivated: _onLicenseDeactivated,
      );
    }
    return MaterialApp(
      title: 'MobileScaner',
      debugShowCheckedModeBanner: false,
      theme: theme,
      darkTheme: theme,
      themeMode: ThemeMode.dark,
      home: home,
    );
  }
}

class _BootSplash extends StatelessWidget {
  const _BootSplash();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: PtColors.bg,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            BrandMark(size: 46),
            SizedBox(height: 14),
            Text(
              'MobileScaner · PointTrail',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: PtColors.text,
                letterSpacing: 0.3,
              ),
            ),
            SizedBox(height: 6),
            Text(
              '正在准备采集与建图环境…',
              style: TextStyle(fontSize: 12, color: PtColors.muted),
            ),
            SizedBox(height: 16),
            SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.2),
            ),
          ],
        ),
      ),
    );
  }
}
