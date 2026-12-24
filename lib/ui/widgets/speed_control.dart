import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/prefs.dart';
import '../../state/trail_controller.dart';
import '../../theme.dart';
import '../../util/formatters.dart';

/// Compact PCAP replay-speed control that lives in the bottom dock:
/// slider 0.10–10.00 (step 0.05) + current value label (e.g. `0.50×`).
///
/// Dragging only updates the local label (optimistic preview); releasing the
/// slider (`onChangeEnd`) commits through `TrailController.setReplayRate`,
/// which persists the preference and refreshes status. Failures revert the
/// label to the controller's last applied rate and surface the native message
/// via the controller's SnackBar stream. The value follows
/// `controller.replayRate`, which is kept in sync with `status.prefs` /
/// `status.replay.rate` by the controller's poll and by every applied change.
class SpeedControl extends StatefulWidget {
  const SpeedControl({super.key, required this.controller});

  final TrailController controller;

  @override
  State<SpeedControl> createState() => _SpeedControlState();
}

class _SpeedControlState extends State<SpeedControl> {
  late double _rate;
  bool _dragging = false;
  bool _applying = false;
  int _requestSeq = 0;

  TrailController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _rate = _snap(_c.replayRate);
    _c.addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    _c.removeListener(_onControllerChanged);
    super.dispose();
  }

  static double _snap(double value) {
    if (!value.isFinite) return Prefs.defaultReplayRate;
    final snapped =
        (value.clamp(Prefs.minReplayRate, Prefs.maxReplayRate) * 20).round() /
        20;
    return snapped.clamp(Prefs.minReplayRate, Prefs.maxReplayRate).toDouble();
  }

  void _onControllerChanged() {
    if (!mounted || _dragging || _applying) return;
    final next = _snap(_c.replayRate);
    if ((next - _rate).abs() > 0.0001) {
      setState(() => _rate = next);
    }
  }

  void _preview(double value) {
    final snapped = _snap(value);
    if (snapped == _rate) return;
    setState(() => _rate = snapped);
  }

  Future<void> _apply(double value) async {
    final target = _snap(value);
    final seq = ++_requestSeq;
    setState(() {
      _rate = target;
      _applying = true;
    });
    await _c.setReplayRate(target);
    if (!mounted || seq != _requestSeq) return;
    setState(() {
      _applying = false;
      _dragging = false;
      // On failure the controller keeps the previous preference, so this
      // reverts the optimistic label to the last applied rate.
      _rate = _snap(_c.replayRate);
    });
  }

  @override
  Widget build(BuildContext context) {
    final sliderTheme = Theme.of(context).sliderTheme.copyWith(
      trackHeight: 3.5,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 15),
      padding: const EdgeInsets.symmetric(horizontal: 2),
    );
    return Row(
      children: <Widget>[
        const Icon(Icons.speed_rounded, size: 14, color: PtColors.muted),
        const SizedBox(width: 4),
        const Text(
          '回放速度',
          maxLines: 1,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
            height: 1.2,
            color: PtColors.muted,
          ),
        ),
        Expanded(
          child: Semantics(
            label: '回放速度',
            child: SliderTheme(
              data: sliderTheme,
              child: Slider(
                key: const ValueKey<String>('dock-speed-slider'),
                value: _rate
                    .clamp(Prefs.minReplayRate, Prefs.maxReplayRate)
                    .toDouble(),
                min: Prefs.minReplayRate,
                max: Prefs.maxReplayRate,
                divisions: 198,
                onChanged: (value) {
                  _dragging = true;
                  _preview(value);
                },
                onChangeEnd: (value) {
                  _dragging = false;
                  unawaited(_apply(value));
                },
                semanticFormatterCallback: (value) => formatRate(value),
              ),
            ),
          ),
        ),
        const SizedBox(width: 2),
        SizedBox(
          width: 46,
          child: Text(
            formatRate(_rate),
            key: const ValueKey<String>('dock-speed-value'),
            maxLines: 1,
            textAlign: TextAlign.right,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              height: 1.2,
              color: PtColors.accent,
              fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}
