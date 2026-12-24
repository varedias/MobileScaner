import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/trajectory.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

void main() {
  group('TrajectoryCsv', () {
    const header =
        'scan_s,tracked,x_m,y_m,z_m,qx,qy,qz,qw,imu_gaps,matches,processing_ms';

    test(
      'parses tracked rows only and skips header / untracked / invalid / partial lines',
      () {
        final points = TrajectoryCsv.parse(
          '$header\n'
          '1.0,1,0,0,0,0,0,0,1,0,10,5.0\n'
          '1.1,0,9,9,9,0,0,0,1,0,0,2.0\n'
          '1.2,1,1.5,-2,3.25,0,0,0,1,0,11,4.0\n'
          '1.3,1,NaN,0,0,0,0,0,1,0,0,1.0\n'
          '1.4,1,1.0\n'
          '1.5,1,2,3,4,0,0,0,1,0,12,3.0\n'
          '1.6,1,5,6,7,0,0,0,1,0,13\n'
          '\n',
        );
        expect(points, hasLength(4));
        expect(points[0], vm.Vector3(0, 0, 0));
        expect(points[1], vm.Vector3(1.5, -2, 3.25));
        expect(points[2], vm.Vector3(2, 3, 4));
        expect(points[3], vm.Vector3(5, 6, 7));
      },
    );

    test('header-only / empty / garbage text yields no points', () {
      expect(TrajectoryCsv.parse(''), isEmpty);
      expect(TrajectoryCsv.parse(header), isEmpty);
      expect(TrajectoryCsv.parse('not,a,csv\n1,2'), isEmpty);
    });

    test(
      'readFile returns empty list for missing files and parses existing files',
      () async {
        final tmp = await Directory.systemTemp.createTemp('traj_csv_test_');
        addTearDown(() async {
          try {
            await tmp.delete(recursive: true);
          } catch (_) {}
        });
        expect(
          await TrajectoryCsv.readFile('${tmp.path}/missing.csv'),
          isEmpty,
        );
        final file = File('${tmp.path}/traj.csv');
        await file.writeAsString(
          '$header\n1.0,1,1,2,3,0,0,0,1,0,1,1\n1.1,1,4,5,6,0,0,0,1,0,1,1\n',
        );
        final points = await TrajectoryCsv.readFile(file.path);
        expect(points, <vm.Vector3>[vm.Vector3(1, 2, 3), vm.Vector3(4, 5, 6)]);
      },
    );
  });

  group('trajectorySidecarPathForPcd', () {
    test('replaces .pcd with _trajectory.csv next to the map', () {
      expect(
        trajectorySidecarPathForPcd(
          '/storage/emulated/0/Android/data/app/files/ZZ/L_20261224_140831_H.pcd',
        ),
        '/storage/emulated/0/Android/data/app/files/ZZ/L_20261224_140831_H_trajectory.csv',
      );
      expect(
        trajectorySidecarPathForPcd(r'C:\maps\L_1_H.pcd'),
        'C:/maps/L_1_H_trajectory.csv',
      );
      expect(
        trajectorySidecarPathForPcd('/x/L_1_H.PCD'),
        '/x/L_1_H_trajectory.csv',
      );
      expect(
        trajectorySidecarPathForPcd('/x/odd_name'),
        '/x/odd_name_trajectory.csv',
      );
    });
  });
}
