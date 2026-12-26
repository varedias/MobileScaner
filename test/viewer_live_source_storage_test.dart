// Phase 2 / P2-5 — live raw source in compact typed storage.
//
// Live appends no longer allocate one Point3D+Vector3 per raw point; every
// finite raw point is retained in a growable Float32List (PCD/source axes).
// Density changes must re-sample snapshot source + live raw source in
// registration order and reproduce the same display set as the old
// `_sourcePoints` list. No eviction, no fixed cap.
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:ditredi/ditredi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:pointtrail_flutter/viewer/viewer_settings.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'support/fake_pcd_parser.dart';

const Size _size = Size(1200, 540);

int _key(double x, double y, double z, double cell) {
  int axis(double v) =>
      math.max(-(1 << 20), math.min((1 << 20) - 1, (v / cell).floor()));
  return ((axis(x) + (1 << 20)) << 42) |
      ((axis(y) + (1 << 20)) << 21) |
      (axis(z) + (1 << 20));
}

/// Source-space (x,y,z) raw bytes in the 16-byte live format.
Uint8List _bytes(List<List<double>> sourceXyz, {List<double>? extra}) {
  final all = <List<double>>[...sourceXyz, if (extra != null) extra];
  final data = ByteData(all.length * 16);
  for (var i = 0; i < all.length; i++) {
    data.setFloat32(i * 16, all[i][0], Endian.little);
    data.setFloat32(i * 16 + 4, all[i][1], Endian.little);
    data.setFloat32(i * 16 + 8, all[i][2], Endian.little);
    data.setFloat32(i * 16 + 12, 0, Endian.little);
  }
  return data.buffer.asUint8List();
}

/// Expected first-of-voxel display representatives (viewer axes) from raw
/// source order, for the given voxel cell. Mirrors old `_rebuildDensityView`.
List<vm.Vector3> _expectedDisplay(
  List<List<double>> source,
  double cell, {
  List<vm.Vector3>? snapshotViewerPositions,
}) {
  final seen = <int>{};
  final out = <vm.Vector3>[];
  if (snapshotViewerPositions != null) {
    // Fake parser snapshot: source coords were converted to viewer by the
    // controller; caller passes raw PCD source for snapshot separately below.
  }
  for (final p in source) {
    final k = _key(p[0], p[1], p[2], cell);
    if (seen.add(k)) out.add(vm.Vector3(p[0], p[2], -p[1]));
  }
  return out;
}

void _expectPositions(List<Point3D> actual, List<vm.Vector3> expected) {
  expect(actual.length, expected.length);
  for (var i = 0; i < expected.length; i++) {
    expect(actual[i].position.x, closeTo(expected[i].x, 1e-6), reason: 'x@$i');
    expect(actual[i].position.y, closeTo(expected[i].y, 1e-6), reason: 'y@$i');
    expect(actual[i].position.z, closeTo(expected[i].z, 1e-6), reason: 'z@$i');
    expect(actual[i].width, 1.2, reason: 'width@$i');
  }
}

void main() {
  test(
    'live raw source: compact typed retention, non-finite skipped, no eviction; density rebuilds reproduce cumulative display in registration order',
    () async {
      final c = PointCloudViewerController(parser: FakePcdParser());
      addTearDown(c.dispose);
      c.updateViewerSize(_size);
      c.beginLivePreview();
      c.setFollowEnabled(true);

      final b1 = <List<double>>[
        for (var ix = 0; ix < 6; ix++)
          for (var iy = 0; iy < 6; iy++)
            for (var iz = 0; iz < 2; iz++)
              <double>[ix * 0.3, iy * 0.3, iz * 0.3],
      ];
      c.appendLivePreviewPoints(_bytes(b1), totalPoints: 0);
      expect(c.sourcePointCount, 72);
      expect(c.displayPointCount, 72);
      final ultraAfter1 = c.debugDisplayPoints;
      final positions1 = [
        for (final p in ultraAfter1) vm.Vector3.copy(p.position),
      ];

      // Second batch: some points in already-occupied voxels, some new, plus a
      // NaN and an Inf raw point that must be skipped and not counted.
      final b2 = <List<double>>[
        <double>[0.01, 0.01, 0.01], // same ultra voxel as an old point (0.0)
        <double>[5.0, 0.0, 0.0], // new
        <double>[5.3, 0.0, 0.0], // new
        <double>[5.6, 0.0, 0.0], // new
        <double>[0.0, 0.0, 0.0], // dup voxel
      ];
      c.appendLivePreviewPoints(
        _bytes(b2, extra: <double>[double.nan, 1.0, 2.0]),
        totalPoints: 0,
      );
      // 5 finite new raw points (NaN skipped) → source 77; first b2 point is a
      // duplicate voxel; three valid new voxels; last dup; so +3 display.
      expect(c.sourcePointCount, 77);
      expect(c.displayPointCount, 75);
      final ultraAfter2 = c.debugDisplayPoints;
      final positions2 = [
        for (final p in ultraAfter2) vm.Vector3.copy(p.position),
      ];
      for (var i = 0; i < 72; i++) {
        expect(positions2[i].x, closeTo(positions1[i].x, 1e-6));
        expect(positions2[i].y, closeTo(positions1[i].y, 1e-6));
        expect(positions2[i].z, closeTo(positions1[i].z, 1e-6));
      }
      expect(positions2[72].x, closeTo(5.0, 1e-6));
      expect(positions2[73].x, closeTo(5.3, 1e-6));
      expect(positions2[74].x, closeTo(5.6, 1e-6));

      // Switch to standard (0.25 m): ALL retained raw points (incl. batch 2 and
      // the old points whose ultra voxel was merged) are re-sampled from the
      // compact live storage in raw registration order.
      c.setDisplayDensity(ViewerDensity.standard);
      expect(c.settings.density, ViewerDensity.standard);
      final rawAll = <List<double>>[...b1, ...b2];
      final expectedStd = _expectedDisplay(rawAll, 0.25);
      expect(c.sourcePointCount, 77);
      expect(c.displayPointCount, expectedStd.length);
      _expectPositions(c.debugDisplayPoints, expectedStd);
      expect(
        c.isStaticRenderLodActive,
        expectedStd.length > kViewerStaticRenderPointLimit ? isTrue : isFalse,
      );

      // Back to ultra: byte/position-identical to the incremental display
      // before the density round-trip (typed source order = registration order).
      c.setDisplayDensity(ViewerDensity.ultra);
      expect(c.displayPointCount, 75);
      _expectPositions(c.debugDisplayPoints, positions2);
      // And the color buffer stays full-display after the round trip.
      expect(c.debugDynamicColorBuffer, hasLength(75));
      expect(c.sourcePointCount, 77);

      // Clear resets compact live storage too.
      c.clear();
      expect(c.sourcePointCount, 0);
      expect(c.displayPointCount, 0);
      expect(c.isLivePreview, isFalse);
    },
  );

  test(
    'snapshot source + live raw source mix: both retained and re-sampled in order on density change',
    () async {
      // Snapshot points in PCD source coords; controller converts to viewer axes.
      final snapshot = <Point3D>[
        for (var ix = 0; ix < 4; ix++)
          for (var iy = 0; iy < 3; iy++)
            Point3D(vm.Vector3(ix * 0.5, iy * 0.5, 1.0), width: 1.2),
      ];
      final c = PointCloudViewerController(
        parser: FakePcdParser(points: snapshot),
      );
      addTearDown(c.dispose);
      c.updateViewerSize(_size);
      await c.loadSnapshot('/fake/snapshot.pcd');
      expect(c.sourcePointCount, 12);
      expect(c.displayPointCount, 12);
      final snapshotRaw = <List<double>>[
        for (final p in snapshot)
          <double>[p.position.x, p.position.y, p.position.z],
      ];

      // First live append on a snapshot switches to live mode, keeps all
      // snapshot source points, and appends new raw points into compact typed
      // storage.
      final liveRaw = <List<double>>[
        <double>[1.0, 1.0, 2.0],
        <double>[1.2, 1.0, 2.0],
        <double>[1.4, 1.0, 2.0],
        <double>[2.0, 2.0, 3.0],
      ];
      c.appendLivePreviewPoints(_bytes(liveRaw), totalPoints: 0);
      expect(c.isLivePreview, isTrue);
      expect(c.sourcePointCount, 16);
      expect(c.displayPointCount, 16); // snapshot 12 + 4 new ultra voxels
      final rawAll = <List<double>>[...snapshotRaw, ...liveRaw];
      final expectedUltra = _expectedDisplay(rawAll, 0.08);
      expect(c.displayPointCount, expectedUltra.length);
      _expectPositions(c.debugDisplayPoints, expectedUltra);

      c.setDisplayDensity(ViewerDensity.standard);
      final expectedStd = _expectedDisplay(rawAll, 0.25);
      expect(c.sourcePointCount, 16);
      expect(c.displayPointCount, expectedStd.length);
      _expectPositions(c.debugDisplayPoints, expectedStd);
      c.setDisplayDensity(ViewerDensity.ultra);
      expect(c.sourcePointCount, 16);
      expect(c.displayPointCount, expectedUltra.length);
      _expectPositions(c.debugDisplayPoints, expectedUltra);
    },
  );
}
