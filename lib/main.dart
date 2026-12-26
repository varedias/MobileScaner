import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app/app.dart';
import 'license/license_service.dart';
import 'viewer/viewer_perf_probe.dart';

/// Entry point of the fused MobileScaner app.
///
/// The UI follows Capture: landscape only, light Material 3 theme, white cards
/// on a soft grey-blue page with Capture blue/green/amber actions. Startup is
/// server-free: the only pre-run check is the offline registration code ported
/// from Capture. Engines and directories are read asynchronously by
/// `MappingTaskController.bootstrap()` inside the app.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Opt-in only: profile APK built with --dart-define=PT_PERF_PROBE=true logs
  // FrameTiming/stage timings for phone baselines. No-op otherwise.
  ViewerPerfProbe.install();
  // Landscape only (Capture is a landscape tool).
  await SystemChrome.setPreferredOrientations(<DeviceOrientation>[
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
      statusBarBrightness: Brightness.light,
      systemNavigationBarColor: Color(0xFFFFFFFF),
      systemNavigationBarIconBrightness: Brightness.dark,
      systemNavigationBarDividerColor: Color(0x00000000),
    ),
  );
  final licenseService = LicenseService();
  final license = await licenseService.getLicenseState();
  runApp(
    MobileScanerApp(licenseService: licenseService, initialLicense: license),
  );
}
