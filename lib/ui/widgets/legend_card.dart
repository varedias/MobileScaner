import 'package:flutter/material.dart';

import '../../theme.dart';

/// Shared colour-ramp legend card shown by both the live-mapping page and the
/// post-viewing PCD page. Fed by `viewerLegendFor(...)` so the live preview and
/// the map library explain colours identically.
///
/// Light compact card designed to stay readable over the black point-cloud
/// canvas: white surface, dark text, subtle border/shadow.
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
        color: const Color(0xF2FFFFFF),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: PtColors.border),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.28),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(9, 6, 9, 7),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            text,
            key: const ValueKey<String>('legend-text'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              height: 1.3,
              color: PtColors.text,
            ),
          ),
          const SizedBox(height: 5),
          Row(
            children: <Widget>[
              if (low.isNotEmpty) ...<Widget>[
                Text(
                  low,
                  key: const ValueKey<String>('legend-near-label'),
                  style: const TextStyle(
                    fontSize: 10,
                    height: 1.2,
                    fontWeight: FontWeight.w500,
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
                    fontWeight: FontWeight.w500,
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
