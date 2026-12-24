import 'package:flutter/material.dart';

import '../../models/status_label.dart';
import '../../theme.dart';
import '../../util/metrics.dart';
import 'brand_mark.dart';

/// Slim top HUD of the 0.14 core page: brand mark + **PointTrail** wordmark,
/// engine selector chip (top-right on phones, inline on wide screens) and a
/// compact non-interactive status badge.
///
/// The embedded Capture PCD viewer always paints its own dark background (pure
/// black by default / deep blue), so the old light-map plate handling is gone.
class HudHeader extends StatelessWidget {
  const HudHeader({
    super.key,
    required this.engineName,
    required this.descriptor,
    required this.onEngineTap,
  });

  final String engineName;
  final StatusDescriptor descriptor;

  /// Opens the engine chooser overlay.
  final VoidCallback onEngineTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 560;
          const brand = Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              BrandMark(size: 32),
              SizedBox(width: 8),
              Flexible(
                child: Text(
                  'PointTrail',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 21.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                    height: 1.1,
                    color: PtColors.text,
                  ),
                ),
              ),
            ],
          );
          final badge = ConstrainedBox(
            constraints: BoxConstraints(maxWidth: wide ? 200 : 150),
            child: StatusBadge(descriptor: descriptor),
          );
          final engine = ConstrainedBox(
            constraints: BoxConstraints(maxWidth: wide ? 200 : 180),
            child: EngineChip(name: engineName, onTap: onEngineTap),
          );

          if (wide) {
            return Row(
              children: <Widget>[
                const Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    heightFactor: 1.0,
                    child: brand,
                  ),
                ),
                const SizedBox(width: 8),
                engine,
                const SizedBox(width: 8),
                badge,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      heightFactor: 1.0,
                      child: brand,
                    ),
                  ),
                  const SizedBox(width: 6),
                  badge,
                ],
              ),
              const SizedBox(height: 5),
              // The engine selector sits at the top-right on phones too, which
              // is what the idle card hint ("可在右上角切换 SLAM 引擎") refers to.
              Row(
                children: <Widget>[
                  const Text(
                    'SLAM 引擎',
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      height: 1.2,
                      letterSpacing: 0.2,
                      color: PtColors.muted,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      heightFactor: 1.0,
                      child: engine,
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Compact pill showing the current SLAM engine; tapping opens the chooser.
class EngineChip extends StatelessWidget {
  const EngineChip({super.key, required this.name, required this.onTap});

  final String name;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: '切换 SLAM 引擎',
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        label: '切换 SLAM 引擎，当前 $name',
        child: ExcludeSemantics(
          child: Material(
            color: const Color(0xE6152D3B),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: PtColors.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: const ValueKey<String>('engine-chip'),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 6, 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    const Icon(
                      Icons.memory_rounded,
                      size: 14,
                      color: PtColors.accent,
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          height: 1.2,
                          color: PtColors.accent,
                          letterSpacing: 0.1,
                        ),
                      ),
                    ),
                    const SizedBox(width: 1),
                    const Icon(
                      Icons.expand_more_rounded,
                      size: 15,
                      color: PtColors.muted,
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

/// Compact, non-interactive status badge (normal mint / warning amber).
///
/// The simplified UI has no quality/diagnostics pages, so the badge only
/// reports the current state (see `describeStatus`).
class StatusBadge extends StatelessWidget {
  const StatusBadge({super.key, required this.descriptor});

  final StatusDescriptor descriptor;

  @override
  Widget build(BuildContext context) {
    final warn = descriptor.warn;
    final fg = warn ? PtColors.warningBright : PtColors.accent;
    final bg = warn ? const Color(0xFF3A2A1E) : const Color(0xF0152D3C);
    final border = warn ? const Color(0xFF5A4029) : PtColors.border;
    return Semantics(
      container: true,
      label: '运行状态：${descriptor.label}${warn ? '，警告' : ''}',
      child: ExcludeSemantics(
        child: Container(
          key: const ValueKey<String>('status-badge'),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: border),
          ),
          padding: const EdgeInsets.fromLTRB(8, 5, 9, 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                warn ? Icons.monitor_heart_outlined : Icons.sensors_rounded,
                size: 12,
                color: fg,
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  descriptor.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    height: 1.2,
                    letterSpacing: 0.1,
                    color: fg,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Three-column metrics card under the header (unchanged from 0.13; still fed
/// by the native SLAM status, independent of the viewer).
class MetricsCard extends StatelessWidget {
  const MetricsCard({super.key, required this.readings});

  final List<MetricReading> readings;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey<String>('metrics-card'),
      decoration: BoxDecoration(
        color: const Color(0xE6122331),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF21394A)),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.22),
            blurRadius: 16,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(12, 8, 10, 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          for (var i = 0; i < readings.length; i++)
            Expanded(
              flex: i == 0 ? 13 : 10,
              child: Padding(
                padding: EdgeInsets.only(left: i == 0 ? 0 : 8),
                child: _MetricCell(reading: readings[i]),
              ),
            ),
        ],
      ),
    );
  }
}

class _MetricCell extends StatelessWidget {
  const _MetricCell({required this.reading});

  final MetricReading reading;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          reading.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: PtText.metricLabel.copyWith(fontSize: 11),
        ),
        const SizedBox(height: 3),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            reading.value,
            maxLines: 1,
            style: PtText.metricValue.copyWith(fontSize: 21),
          ),
        ),
      ],
    );
  }
}

/// Plain amber error banner shown when `status.error` is non-empty (or
/// polling fails). No diagnostics navigation in the simplified UI.
class ErrorBanner extends StatelessWidget {
  const ErrorBanner({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey<String>('error-banner'),
      decoration: BoxDecoration(
        color: const Color(0xF23A2A1E),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: PtColors.warningBorder),
      ),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(
              Icons.error_outline_rounded,
              size: 16,
              color: PtColors.warning,
            ),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              message,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                height: 1.35,
                color: PtColors.warningBright,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Import progress banner: label + indeterminate linear indicator (the bridge
/// reports a text label, not a numeric fraction).
class ImportBanner extends StatelessWidget {
  const ImportBanner({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey<String>('import-banner'),
      decoration: BoxDecoration(
        color: const Color(0xF0122331),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: PtColors.border),
      ),
      padding: const EdgeInsets.fromLTRB(11, 9, 11, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Icon(
                Icons.hourglass_top_rounded,
                size: 15,
                color: PtColors.accent,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    height: 1.35,
                    color: PtColors.text,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              const Text(
                '导入中',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: PtColors.accent,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: const LinearProgressIndicator(
              minHeight: 3,
              semanticsLabel: '导入进度',
            ),
          ),
        ],
      ),
    );
  }
}

/// Slim floating rail with two actions:
/// * 适配 — reset the Capture viewer camera + pivot origin (`resetView`);
/// * 显示 — open the viewer display-settings overlay.
///
/// Portrait uses a vertical pill; short landscape screens use a horizontal
/// pill so it always fits above the bottom dock.
class SideRail extends StatelessWidget {
  const SideRail({
    super.key,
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
      buttonKey: const ValueKey<String>('rail-fit'),
      icon: Icons.center_focus_strong_rounded,
      label: '适配',
      semanticLabel: '适配视角：重置相机并将旋转中心归零',
      onTap: onFit,
    );
    final display = _RailButton(
      buttonKey: const ValueKey<String>('rail-display'),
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

/// Legend card above the dock, driven by the Capture viewer: the viewer's
/// distance / height / flat legend text + gradient stops (and optional end
/// labels such as Capture's `近 0.00 m` / `远 37.91 m`). Purely dark glass —
/// the embedded viewer background is always dark.
class LegendCard extends StatelessWidget {
  const LegendCard({
    super.key,
    required this.text,
    required this.colors,
    this.lowLabel,
    this.highLabel,
  });

  final String text;

  /// ARGB gradient stops (at least two).
  final List<int> colors;
  final String? lowLabel;
  final String? highLabel;

  @override
  Widget build(BuildContext context) {
    final stops = colors.isEmpty ? const <int>[0xFFFFFFFF, 0xFFFFFFFF] : colors;
    final low = lowLabel?.trim() ?? '';
    final high = highLabel?.trim() ?? '';
    return Container(
      key: const ValueKey<String>('legend-card'),
      decoration: BoxDecoration(
        color: const Color(0xEB0D1B27),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: PtColors.border),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.22),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            text,
            key: const ValueKey<String>('legend-text'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              height: 1.35,
              color: PtColors.text,
            ),
          ),
          const SizedBox(height: 7),
          Row(
            children: <Widget>[
              if (low.isNotEmpty) ...<Widget>[
                Text(
                  low,
                  key: const ValueKey<String>('legend-near-label'),
                  style: const TextStyle(
                    fontSize: 10,
                    height: 1.2,
                    color: PtColors.muted,
                    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Container(
                  key: const ValueKey<String>('legend-gradient'),
                  height: 6,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                    gradient: LinearGradient(
                      colors: <Color>[for (final c in stops) Color(c)],
                    ),
                  ),
                ),
              ),
              if (high.isNotEmpty) ...<Widget>[
                const SizedBox(width: 6),
                Text(
                  high,
                  key: const ValueKey<String>('legend-far-label'),
                  style: const TextStyle(
                    fontSize: 10,
                    height: 1.2,
                    color: PtColors.muted,
                    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// Small translucent strip above the dock with the replay summary (or a live
/// "processed frames" line). Still fed by the native status.
class SessionStrip extends StatelessWidget {
  const SessionStrip({super.key, required this.text, this.active = false});

  final String text;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey<String>('session-strip'),
      decoration: BoxDecoration(
        color: const Color(0xE60D1B27),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: PtColors.border),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            active ? Icons.play_circle_fill_rounded : Icons.history_rounded,
            size: 14,
            color: PtColors.accent,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                height: 1.25,
                color: PtColors.textSoft,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
