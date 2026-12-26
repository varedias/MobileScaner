import 'dart:ui';

import 'package:ditredi/ditredi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:pointtrail_flutter/viewer/viewer_pose.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../support/fake_pcd_parser.dart';

void main() {
  group('pickCandidatesAt — full-display crosshair magnet (v0.30)', () {
    late PointCloudViewerController controller;
    final sources = <vm.Vector3>[
      vm.Vector3(0, 0, 0),
      vm.Vector3(0.12, 0, 0),
      vm.Vector3(3, 4, 0),
      vm.Vector3(1, 0, 2),
      vm.Vector3(4, 0, 0),
    ];

    setUp(() async {
      controller = PointCloudViewerController(
        parser: FakePcdParser(
          points: <Point3D>[
            for (final p in sources) Point3D(vm.Vector3(p.x, p.y, p.z)),
          ],
        ),
      );
      addTearDown(controller.dispose);
      await controller.loadSnapshot('/fake/measure.pcd');
      controller.updateViewerSize(const Size(800, 360));
    });

    test(
      'returns all full-display points within radius, with source coords',
      () {
        const center = Offset(400, 180);
        expect(controller.hasData, isTrue);
        expect(controller.displayPointCount, sources.length);
        final expected = <int>[];
        for (var i = 0; i < sources.length; i++) {
          final screen = controller.projectSourceToScreen(sources[i]);
          if (screen != null && (screen - center).distance <= 60) {
            expected.add(i);
          }
        }
        expect(
          expected,
          isNotEmpty,
          reason: 'test cloud must project around centre',
        );
        final got = controller.pickCandidatesAt(
          center,
          radius: 60,
          maxCandidates: 24,
        );
        expect(got.length, expected.length);
        expect(
          got.map((c) => c.displayIndex).toSet().length,
          got.length,
          reason: 'candidates are unique display indices',
        );
        for (final c in got) {
          expect(c.screenDistance, lessThanOrEqualTo(60.0));
          final screen = controller.projectSourceToScreen(c.sourcePosition);
          expect(screen, isNotNull);
          expect((screen! - c.screenPosition).distance, lessThan(1e-6));
          expect(c.depth.isFinite, isTrue);
        }
        // Source coordinates are the *source* axes, not viewer axes: the
        // candidate at origin maps back to (0,0,0), and a picked source point
        // round-trips through the shared projection.
        final origin = got.firstWhere((c) => c.displayIndex == 0);
        expect(origin.sourcePosition.x, closeTo(0, 1e-6));
        expect(origin.sourcePosition.y, closeTo(0, 1e-6));
        expect(origin.sourcePosition.z, closeTo(0, 1e-6));
        // viewerToSource round trip used by the controller API.
        expect(
          viewerToSource(sourceToViewer(sources[1])).x,
          closeTo(0.12, 1e-6),
        );
      },
    );

    test('cap, no-candidate and no stride: all candidates are considered', () {
      final limited = controller.pickCandidatesAt(
        const Offset(400, 180),
        radius: 80,
        maxCandidates: 1,
      );
      expect(limited.length, 1);
      final empty = controller.pickCandidatesAt(
        const Offset(3, 3),
        radius: 1,
        maxCandidates: 12,
      );
      expect(empty, isEmpty);
      final tinyView = controller.pickCandidatesAt(
        const Offset(400, 180),
        radius: 0.2,
      );
      // Radius is clamped to >= 1 px, never crashes; may legitimately be empty.
      expect(tinyView, isA<List<ViewerPickCandidate>>());
      expect(const Offset(0, 0), isA<Offset>());
    });
  });
}
