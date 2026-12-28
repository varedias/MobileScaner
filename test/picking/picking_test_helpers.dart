import 'dart:ui';

import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

/// Builds an existing raw point candidate for picking-architecture tests.
/// Only fields relevant to the new models are meaningful; screen fields are
/// deterministic placeholders.
ViewerPickCandidate rawCandidate({
  required int displayIndex,
  required vm.Vector3 source,
  Offset? screen,
  double screenDistance = 0,
  double depth = 1,
}) {
  return ViewerPickCandidate(
    displayIndex: displayIndex,
    sourcePosition: source,
    screenPosition: screen ?? Offset(400 + displayIndex.toDouble(), 180),
    screenDistance: screenDistance,
    depth: depth,
  );
}
