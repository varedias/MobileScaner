import 'package:ditredi/ditredi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../support/fake_pcd_parser.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'local display patch is independent of the 512 candidate cap and render LOD',
    () async {
      final points = <Point3D>[];
      for (var iy = 0; iy < 31; iy++) {
        for (var ix = 0; ix < 31; ix++) {
          points.add(
            Point3D(
              vm.Vector3(
                (ix - 15) * 0.1,
                (iy - 15) * 0.1,
                (ix + iy).isEven ? 3.0 : 3.005,
              ),
              width: 1.2,
              color: null,
            ),
          );
        }
      }
      final controller = PointCloudViewerController(
        parser: FakePcdParser(points: points),
      );
      addTearDown(controller.dispose);
      expect(await controller.loadSnapshot('/fake/local-patch.pcd'), isTrue);
      expect(controller.displayPointCount, 961);

      final all = controller.localPickCandidatesAroundSource(
        centerSource: vm.Vector3(0, 0, 3.0),
        radiusMeters: 2.5,
      );
      expect(all.length, 961);
      expect(all.length, greaterThan(512));

      final near = controller.localPickCandidatesAroundSource(
        centerSource: vm.Vector3(0, 0, 3.0),
        radiusMeters: 0.35,
      );
      expect(near, isNotEmpty);
      expect(near.length, lessThan(all.length));
      for (final candidate in near) {
        expect(
          (candidate.sourcePosition - vm.Vector3(0, 0, 3.0)).length,
          lessThanOrEqualTo(0.35 + 1e-6),
        );
      }
      // Unique display indices; candidates are still the complete display set.
      expect(near.map((c) => c.displayIndex).toSet().length, near.length);
    },
  );
}
