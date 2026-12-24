import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app/app.dart';
import 'license/license_service.dart';

/// Entry point of the fused MobileScaner app.
///
/// Startup is server-free: the only pre-run check is the offline registration
/// code ported from Capture. Engines and directories are read asynchronously by
/// `MappingTaskController.bootstrap()` inside the app.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
      systemNavigationBarColor: Color(0xFF0A151F),
      systemNavigationBarIconBrightness: Brightness.light,
      systemNavigationBarDividerColor: Colors.transparent,
    ),
  );
  final licenseService = LicenseService();
  final license = await licenseService.getLicenseState();
  runApp(
    MobileScanerApp(licenseService: licenseService, initialLicense: license),
  );
}
