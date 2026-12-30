import 'dart:math' as math;

import 'viewer_settings.dart';

/// One tick result of [ProgressiveRevealRamp].
class RevealRampStep {
  const RevealRampStep({
    required this.budget,
    required this.changed,
    required this.backedOff,
    required this.settled,
  });

  /// Render-only point budget to use for the next plan update.
  final int budget;

  /// True when [budget] differs from the previous tick (needs plan + repaint).
  final bool changed;

  /// True when the ramp gave up on a too-slow level and returned to the last
  /// fast budget (the settled budget is then safe for this device).
  final bool backedOff;

  /// True when the ramp is no longer active after this tick.
  final bool settled;
}

/// Pure state machine for the v0.47 post-PCD-viewer progressive reveal.
///
/// Lifecycle:
///  * [reset] — initial load / data or density change / restore defaults:
///    jump straight to the target (smooth cap or full) with no ramp.
///  * [beginRamp] — called after a camera gesture settles: start at the
///    interaction budget (25k) and grow toward the target tick by tick.
///  * [tick] — called by the controller's timer with the latest measured
///    frame work time (`buildDuration + rasterDuration`). Fast/unknown frames
///    grow the budget geometrically; slow frames hold; hard-slow frames (or two
///    consecutive soft-slow frames) in [showFull] == false back off to the
///    last fast budget and settle. [showFull] == true never backs off — it
///    keeps creeping toward all display points even if frames get slow.
///  * [cancelRamp] — a new gesture started; stop ramping, keep the budget.
///
/// The render LOD is only a submission budget: all display/picking/selection/
/// measurement/Focus state continues to use the complete display set.
class ProgressiveRevealRamp {
  ProgressiveRevealRamp({
    this.interactionBudget = kViewerInteractionPointLimit,
    this.smoothCap = kViewerProgressiveSmoothPointLimit,
    this.growthFactor = 1.7,
    this.slowGrowthFactor = 1.25,
    this.softFrameMs = kViewerProgressiveSoftFrameMs,
    this.hardFrameMs = kViewerProgressiveHardFrameMs,
    this.maxSlowTicks = 2,
  }) : assert(interactionBudget > 0),
       assert(growthFactor > 1.0),
       assert(slowGrowthFactor >= 1.0),
       assert(softFrameMs > 0 && hardFrameMs >= softFrameMs),
       assert(maxSlowTicks >= 1);

  final int interactionBudget;

  /// Hard upper bound of the default 「流畅」 mode. Never below the gesture
  /// budget so the ramp always starts from a meaningful baseline.
  final int smoothCap;
  final double growthFactor;
  final double slowGrowthFactor;
  final double softFrameMs;
  final double hardFrameMs;
  final int maxSlowTicks;

  int _budget = 0;
  int _target = 0;
  bool _active = false;
  bool _hasRun = false;
  bool _showFull = false;
  int _safeBudget = 0;
  int _slowTicks = 0;

  int get budget => _budget;
  int get target => _target;
  bool get active => _active;
  bool get hasRun => _hasRun;
  bool get showFull => _showFull;
  int get safeBudget => _safeBudget;

  /// Target budget for [displayPoints] and mode. If all display points already
  /// fit inside the gesture budget there is no visible LOD and the target is
  /// simply the full display set.
  int targetFor(int displayPoints, bool showFull) {
    if (displayPoints <= 0) return 0;
    if (displayPoints <= interactionBudget) return displayPoints;
    if (showFull) return displayPoints;
    return math.min(displayPoints, math.max(interactionBudget, smoothCap));
  }

  /// Immediate settle at the target (initial load / display change / defaults).
  void reset({required int displayPoints, required bool showFull}) {
    _showFull = showFull;
    _target = targetFor(displayPoints, showFull);
    _budget = _target;
    _active = false;
    _hasRun = true;
    _safeBudget = _budget;
    _slowTicks = 0;
  }

  /// Begin growing from the gesture budget (or [fromBudget], e.g. when the
  /// user switches 流畅 → 完整 mid-session). If already at/above target the
  /// ramp is inactive.
  void beginRamp({
    required int displayPoints,
    required bool showFull,
    int? fromBudget,
  }) {
    _showFull = showFull;
    _target = targetFor(displayPoints, showFull);
    _hasRun = true;
    _slowTicks = 0;
    if (_target <= 0) {
      _budget = 0;
      _safeBudget = 0;
      _active = false;
      return;
    }
    var start = fromBudget ?? interactionBudget;
    if (start < 0) start = 0;
    if (start > _target) start = _target;
    _budget = start;
    _safeBudget = start;
    _active = _budget < _target;
  }

  /// Stops an in-flight ramp without changing the current budget (gesture
  /// started / data reloaded / leaving the post viewer).
  void cancelRamp() {
    _active = false;
    _slowTicks = 0;
  }

  /// One ramp step using the latest frame's work time in milliseconds.
  /// `null` / non-positive means no timing sample (widget tests / first frame):
  /// treated as a fast frame so the ramp still proceeds deterministically.
  RevealRampStep tick({double? frameWorkMs}) {
    RevealRampStep step({
      required int budget,
      bool changed = false,
      bool backedOff = false,
      bool settled = false,
    }) => RevealRampStep(
      budget: budget,
      changed: changed,
      backedOff: backedOff,
      settled: settled,
    );

    if (!_active) {
      return step(budget: _budget, settled: true);
    }
    final measured = frameWorkMs != null && frameWorkMs > 0;
    final slow = measured && frameWorkMs > softFrameMs;
    final hard = measured && frameWorkMs > hardFrameMs;

    // ---- at target: verify the target frame once for the smooth mode -----
    if (_budget >= _target) {
      if (_showFull) {
        _active = false;
        _slowTicks = 0;
        return step(budget: _budget, settled: true);
      }
      if (hard || (slow && ++_slowTicks >= maxSlowTicks)) {
        if (_safeBudget < _budget) {
          _budget = _safeBudget;
          _active = false;
          _slowTicks = 0;
          return step(
            budget: _budget,
            changed: true,
            backedOff: true,
            settled: true,
          );
        }
        _active = false;
        _slowTicks = 0;
        return step(budget: _budget, settled: true);
      }
      if (slow) {
        return step(budget: _budget);
      }
      _active = false;
      _slowTicks = 0;
      return step(budget: _budget, settled: true);
    }

    // ---- full mode: always makes progress; slow frames only slow growth ---
    if (_showFull) {
      final next = _grow(_budget, slow ? slowGrowthFactor : growthFactor);
      _budget = next > _target ? _target : next;
      final reached = _budget >= _target;
      if (reached) {
        _active = false;
        _slowTicks = 0;
      }
      return step(budget: _budget, changed: true, settled: reached);
    }

    // ---- smooth mode: frame-time closed loop -----------------------------
    if (hard) {
      if (_safeBudget < _budget) {
        _budget = _safeBudget;
        _active = false;
        _slowTicks = 0;
        return step(
          budget: _budget,
          changed: true,
          backedOff: true,
          settled: true,
        );
      }
      _slowTicks++;
      if (_slowTicks >= maxSlowTicks) {
        _active = false;
        _slowTicks = 0;
        return step(budget: _budget, settled: true);
      }
      return step(budget: _budget);
    }
    if (slow) {
      _slowTicks++;
      if (_slowTicks >= maxSlowTicks) {
        if (_safeBudget < _budget) {
          _budget = _safeBudget;
          _active = false;
          _slowTicks = 0;
          return step(
            budget: _budget,
            changed: true,
            backedOff: true,
            settled: true,
          );
        }
        _active = false;
        _slowTicks = 0;
        return step(budget: _budget, settled: true);
      }
      return step(budget: _budget);
    }

    // Fast (or unmeasured) frame: the current budget is safe; grow.
    _safeBudget = _budget;
    _slowTicks = 0;
    final next = _grow(_budget, growthFactor);
    _budget = next > _target ? _target : next;
    // Stay active for one more tick when the target was just reached so the
    // target frame's timing can be checked (smooth mode) before settling.
    return step(budget: _budget, changed: true);
  }

  int _grow(int current, double factor) {
    var next = (current * factor).round();
    if (next <= current) next = current + 1;
    if (next < interactionBudget) next = interactionBudget;
    return next;
  }
}

/// Time-based slow-start budget for a fresh live-mapping session.
///
/// The renderer starts with [startBudget] submitted points and eases to
/// [steadyBudget] over [durationMs] as a startup-only cap. Data/display/picking
/// sets are untouched: points above the current budget appear progressively as
/// the budget grows, then fade in through the existing live visual smoothing.
class LiveStartupRevealRamp {
  LiveStartupRevealRamp({
    required this.startBudget,
    required this.steadyBudget,
    required this.durationMs,
  }) : assert(startBudget > 0),
       assert(steadyBudget >= startBudget),
       assert(durationMs >= 0);

  final int startBudget;
  final int steadyBudget;
  final int durationMs;

  int _elapsedMs = 0;
  int _budget = 0;
  bool _active = false;
  bool _started = false;

  int get budget => _budget;
  int get elapsedMs => _elapsedMs;
  bool get active => _active;
  bool get started => _started;

  /// Restarts the ramp from [startBudget].
  void begin() {
    _elapsedMs = 0;
    _budget = startBudget;
    _started = true;
    _active = durationMs > 0 && startBudget < steadyBudget;
  }

  /// Discards any in-flight ramp and marks the ramp unstarted.
  void cancel() {
    _elapsedMs = 0;
    _budget = 0;
    _active = false;
    _started = false;
  }

  /// Advances by [elapsedDeltaMs] and returns the new budget. The curve is a
  /// smoothstep (slow at both ends), reaching [steadyBudget] at [durationMs].
  int step(int elapsedDeltaMs) {
    if (!_active) return _budget;
    _elapsedMs += math.max(0, elapsedDeltaMs);
    final t = (_elapsedMs / durationMs).clamp(0.0, 1.0).toDouble();
    final eased = t * t * (3.0 - 2.0 * t);
    final span = steadyBudget - startBudget;
    _budget = (startBudget + span * eased).round().clamp(
      startBudget,
      steadyBudget,
    );
    if (t >= 1.0) {
      _budget = steadyBudget;
      _active = false;
    }
    return _budget;
  }
}
