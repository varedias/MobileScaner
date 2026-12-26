// Phase 2 / P2-0 — opt-in performance probe (NOT active in normal builds).
//
// Build a profile APK with `--dart-define=PT_PERF_PROBE=true`; the app then
// logs `PTPERF_FRAME` (Flutter FrameTiming build/raster/total ms) and
// `PTPERF_EVENT` (controller/painter stage timings) to logcat under the
// `flutter` tag. Without the dart-define every method here is a cheap no-op
// branch (and the wrappers call the implementation directly).
//
// This file adds NO behaviour, NO rendering change and NO data/metric change.
// It exists so phone measurements can distinguish UI build vs raster vs
// controller/colour/rebuild costs instead of guessing from desktop JIT tests.
// ignore_for_file: avoid_print
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

const bool kViewerPerfProbe = bool.fromEnvironment(
  'PT_PERF_PROBE',
  defaultValue: false,
);

class ViewerPerfProbe {
  ViewerPerfProbe._();
  static bool _installed = false;

  static bool get enabled => kViewerPerfProbe;

  /// Registers the app-wide FrameTiming callback once. Call from `main()`
  /// after `WidgetsFlutterBinding.ensureInitialized()`.
  static void install() {
    if (!enabled || _installed) return;
    _installed = true;
    WidgetsBinding.instance.addTimingsCallback((List<FrameTiming> timings) {
      for (final t in timings) {
        final build = t.buildDuration.inMicroseconds / 1000.0;
        final raster = t.rasterDuration.inMicroseconds / 1000.0;
        final total = t.totalSpan.inMicroseconds / 1000.0;
        print(
          'PTPERF_FRAME build=${build.toStringAsFixed(2)} '
          'raster=${raster.toStringAsFixed(2)} '
          'total=${total.toStringAsFixed(2)}',
        );
      }
    });
  }

  /// Logs one stage duration in microseconds. Fields are short key=value
  /// pairs (integers only, no per-frame strings on the disabled path).
  static void event(
    String name,
    int microseconds, {
    Map<String, Object>? fields,
  }) {
    if (!enabled) return;
    final b = StringBuffer('PTPERF_EVENT name=$name us=$microseconds');
    if (fields != null) {
      fields.forEach((k, v) => b.write(' $k=$v'));
    }
    print(b.toString());
  }
}
