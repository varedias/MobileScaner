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

  group(
    'TrajectoryCsv.parsePoses — 0.25 orientation + gravity (backward compatible)',
    () {
      const headerOld =
          'scan_s,tracked,x_m,y_m,z_m,qx,qy,qz,qw,imu_gaps,matches,processing_ms';
      const headerNew = '$headerOld,gx_mps2,gy_mps2,gz_mps2';

      test(
        'old 12-column CSV: positions + orientation parse, gravity absent → hasDevicePose false (legacy fallback)',
        () {
          final poses = TrajectoryCsv.parsePoses(
            '$headerOld\n'
            '1.0,1,1,2,3,0,0,0,1,0,10,5\n'
            '1.1,0,9,9,9,0,0,0,1,0,0,2\n'
            '1.2,1,4,5,6,0,0,0.6,0.8,0,11,4\n',
          );
          expect(poses, hasLength(2));
          expect(poses[0].time, 1.0);
          expect(poses[0].position, vm.Vector3(1, 2, 3));
          // Old CSV already had qx..qw; attitude is parsed/normalised…
          expect(poses[0].orientation, isNotNull);
          expect(poses[0].orientation!.w, closeTo(1.0, 1e-9));
          expect(poses[0].hasOrientation, isTrue);
          // …but there is no gravity column → not a usable device pose.
          expect(poses[0].gravityWorld, isNull);
          expect(poses[0].hasGravity, isFalse);
          expect(poses[0].hasDevicePose, isFalse);
          expect(poses[1].position, vm.Vector3(4, 5, 6));
          expect(poses[1].orientation!.z, closeTo(0.6, 1e-6));
          expect(poses[1].orientation!.w, closeTo(0.8, 1e-6));
          expect(
            TrajectoryCsv.parse('$headerOld\n1.0,1,1,2,3,0,0,0,1,0,10,5\n'),
            <vm.Vector3>[vm.Vector3(1, 2, 3)],
          );
          expect(TrajectoryCsv.lastDevicePose(poses), isNull);
        },
      );

      test(
        'new 15-column CSV: quaternion normalised, gravity parsed, lastDevicePose found',
        () {
          final poses = TrajectoryCsv.parsePoses(
            '$headerNew\n'
            '1.0,1,1,2,3,0,0,0,2,0,10,5,3,0,-9.81\n' // qw=2 → normalised
            '1.1,0,9,9,9,0,0,0,1,0,0,2,0,0,-9.81\n' // untracked skipped
            '1.2,1,4,5,6,0,0,0.7071068,0.7071068,0,11,4,0.0001,0.0002,-9.809\n'
            '1.3,1,7,8,9,0,0,0,1,0,12,3,0,0,0\n', // zero gravity → treated absent
          );
          expect(poses, hasLength(3));
          expect(poses[0].orientation, isNotNull);
          expect(poses[0].orientation!.length, closeTo(1.0, 1e-9));
          expect(poses[0].orientation!.w, closeTo(1.0, 1e-6));
          expect(poses[0].gravityWorld, vm.Vector3(3, 0, -9.81));
          expect(poses[0].hasDevicePose, isTrue);
          expect(poses[1].position, vm.Vector3(4, 5, 6));
          expect(poses[1].orientation!.z, closeTo(0.7071068, 1e-6));
          expect(poses[1].gravityWorld!.z, closeTo(-9.809, 1e-9));
          expect(
            poses[2].gravityWorld,
            isNull,
            reason: 'zero/short gravity is not a valid device pose',
          );
          expect(poses[2].hasDevicePose, isFalse);
          final last = TrajectoryCsv.lastDevicePose(poses)!;
          expect(last.position, vm.Vector3(4, 5, 6));
          expect(last.time, 1.2);
        },
      );

      test(
        'malformed/partial rows never fail; invalid quats/gravity become null',
        () {
          final poses = TrajectoryCsv.parsePoses(
            '$headerNew\n'
            'notnum,1,1,2,3,0,0,0,1,0,1,1,0,0,-9.81\n'
            '2.0,1,1,2,3,0,0,0,0,0,1,1,0,0,-9.81\n' // zero quat
            '2.1,1,1,2,3,NaN,0,0,1,0,1,1,0,0,-9.81\n' // invalid q
            '2.2,1,1,2,3,0,0,0,1,0,1,1,NaN,0,-9.81\n' // invalid gravity
            '2.3,1,1,2,3\n' // short row (old format)
            '2.4,1,4,5,6,0,0,0,1,0,1,1,0,0,-9.81\n',
          );
          expect(poses, hasLength(6));
          expect(poses[0].time, 0.0);
          expect(poses[0].hasDevicePose, isTrue);
          expect(poses[1].orientation, isNull);
          expect(poses[1].hasDevicePose, isFalse);
          expect(poses[2].orientation, isNull);
          expect(poses[2].hasDevicePose, isFalse);
          expect(poses[3].orientation, isNot(isNull));
          expect(poses[3].gravityWorld, isNull);
          expect(poses[3].hasDevicePose, isFalse);
          expect(poses[4].orientation, isNull);
          expect(poses[4].gravityWorld, isNull);
          expect(poses[4].position, vm.Vector3(1, 2, 3));
          expect(poses[5].position, vm.Vector3(4, 5, 6));
          expect(poses[5].hasDevicePose, isTrue);
        },
      );

      test('readPosesFile reads full poses; missing file → empty', () async {
        final tmp = await Directory.systemTemp.createTemp('traj_poses_test_');
        addTearDown(() async {
          try {
            await tmp.delete(recursive: true);
          } catch (_) {}
        });
        expect(
          await TrajectoryCsv.readPosesFile('${tmp.path}/missing.csv'),
          isEmpty,
        );
        final file = File('${tmp.path}/traj.csv');
        await file.writeAsString(
          '$headerNew\n1.0,1,1,2,3,0,0,0,1,0,1,1,0,0,-9.81\n',
        );
        final poses = await TrajectoryCsv.readPosesFile(file.path);
        expect(poses, hasLength(1));
        expect(poses.single.hasDevicePose, isTrue);
        expect(poses.single.gravityWorld, vm.Vector3(0, 0, -9.81));
      });
    },
  );
}
