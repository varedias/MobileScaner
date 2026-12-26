import 'package:vector_math/vector_math_64.dart' as vm;

import 'viewer_color_pipeline.dart';

/// Independent Focus Mode state manager (0.25).
///
/// Completely separate from the polygon-selection filter (`_selectedIndices`):
/// Focus never filters, hides or removes points; it only records a world-space
/// centre + radius used by the render-layer colour resolver to highlight the
/// focused neighbourhood and dim everything else.
class ViewerFocusManager {
  ViewerFocusManager({double radiusMeters = kViewerFocusDefaultRadiusMeters})
    : _state = ViewerFocusState(radiusMeters: radiusMeters);

  ViewerFocusState _state;

  ViewerFocusState get state => _state;
  bool get enabled => _state.enabled;
  bool get hasSelection => _state.hasSelection;
  double get radiusMeters => _state.radiusMeters;

  /// World-space fixed centre in viewer axes.
  vm.Vector3? get centerViewer => _state.centerViewer;

  void setEnabled(bool enabled) {
    if (_state.enabled == enabled) return;
    if (!enabled) {
      // Turning Focus off restores normal colours (clear the highlight).
      _state = _state.copyWith(
        enabled: false,
        clearCenter: true,
        selectedCount: 0,
      );
    } else {
      _state = _state.copyWith(enabled: true);
    }
  }

  void setRadius(double radiusMeters) {
    if (!radiusMeters.isFinite || radiusMeters <= 0) return;
    final r = radiusMeters.clamp(0.1, 10.0);
    if ((r - _state.radiusMeters).abs() < 1e-9) return;
    _state = _state.copyWith(radiusMeters: r);
  }

  /// Selects a new focus centre; [activePositions] is only used to compute the
  /// feedback count (points inside radius) — it is never filtered/mutated.
  /// Returns the number of points inside the neighbourhood.
  int select(vm.Vector3 centerViewer, Iterable<vm.Vector3> activePositions) {
    _state = _state.copyWith(
      enabled: true,
      centerViewer: vm.Vector3.copy(centerViewer),
      selectedCount: 0,
    );
    return recount(activePositions);
  }

  /// Recomputes the in-neighbourhood count after data/selection/LOD changed.
  int recount(Iterable<vm.Vector3> activePositions) {
    if (!_state.hasSelection) {
      if (_state.selectedCount != 0) {
        _state = _state.copyWith(selectedCount: 0);
      }
      return 0;
    }
    var count = 0;
    for (final p in activePositions) {
      if (_state.contains(p)) count++;
    }
    if (count != _state.selectedCount) {
      _state = _state.copyWith(selectedCount: count);
    }
    return count;
  }

  /// Incremental count update for live preview appends (default frozen anchor
  /// path must not recount the full display on every 10 Hz tick). Only the
  /// newly added points inside the current world-space sphere contribute.
  void addSelectedCount(int delta) {
    if (!_state.hasSelection || delta == 0) return;
    final next = _state.selectedCount + delta;
    _state = _state.copyWith(selectedCount: next < 0 ? 0 : next);
  }

  /// Clears the highlight but keeps Focus Mode enabled (ready to re-pick).
  void clear() {
    if (!_state.hasSelection && _state.selectedCount == 0) return;
    _state = _state.copyWith(clearCenter: true, selectedCount: 0);
  }

  void reset() {
    _state = ViewerFocusState(radiusMeters: _state.radiusMeters);
  }
}
