import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ditredi/ditredi.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/dynamic_cloud_figure.dart';
import 'package:pointtrail_flutter/viewer/first_person_camera.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:pointtrail_flutter/viewer/viewer_color_pipeline.dart';
import 'package:pointtrail_flutter/viewer/viewer_pose.dart';
import 'package:pointtrail_flutter/viewer/viewer_settings.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'support/fake_pcd_parser.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PointCloudViewerController — load / clear / camera', () {
    test('starts empty with Capture camera defaults and no legend/figures', () {
      final c = PointCloudViewerController(parser: FakePcdParser());
      addTearDown(c.dispose);

      expect(c.hasData, isFalse);
      expect(c.sourcePointCount, 0);
      expect(c.displayPointCount, 0);
      expect(c.submittedPointCount, 0);
      expect(c.legend, isNull);
      expect(c.buildFigures(), isEmpty);
      expect(c.hasSelection, isFalse);
      expect(c.selectionModeEnabled, isFalse);
      expect(c.isInteracting, isFalse);
      expect(c.pivotViewer, vm.Vector3.zero());
      expect(c.rotationX, kViewerInitialRotationX); // -8
      expect(c.rotationY, kViewerInitialRotationY); // 180
      expect(c.rotationZ, 0);
      expect(c.translation, Offset.zero);
      expect(c.userScale, kViewerDefaultUserScale);
      expect(c.settings, ViewerSettings.defaults);
      expect(c.lastError, isNull);
    });

    test(
      'first load parses all points, applies the default standard voxel density, stats and default legend',
      () async {
        final parser = FakePcdParser(sourceCount: 1000000);
        final c = PointCloudViewerController(parser: parser);
        addTearDown(c.dispose);

        final ok = await c.loadSnapshot('/fake/snapshot.pcd');
        expect(ok, isTrue);
        expect(parser.calls, hasLength(1));
        expect(parser.calls.single.path, '/fake/snapshot.pcd');
        expect(parser.calls.single.pointWidth, 1.2);

        expect(c.hasData, isTrue);
        expect(c.sourcePointCount, 1000000);
        expect(c.displayPointCount, 12);
        expect(c.submittedPointCount, 12);
        expect(c.hasSelection, isFalse);
        expect(c.lastError, isNull);
        expect(c.viewerSize, Size.zero, reason: 'no widget attached yet');

        // 12 source points: x=1..12, y=0, z=-1..4.5 → viewer (x, z, -y).
        expect(c.minDistance, closeTo(1.4142135, 1e-4));
        expect(c.maxDistance, closeTo(12.8166, 1e-3));
        expect(c.zMin, -1.0);
        expect(c.zMax, 4.5);

        // 0.26: the default 距离着色 legend describes the redesigned
        // yellow→blue→light-blue camera-distance ramp (no fixed metre bands).
        expect(c.settings.colorMode, ViewerColorMode.distance);
        final legend = c.legend!;
        expect(legend.text, '距离着色 · 近亮黄 → 蓝 → 远浅蓝');
        expect(legend.lowLabel, '近');
        expect(legend.highLabel, '远');
        expect(legend.colors, kDistanceLegendColors);
        expect(legend.colors, CameraDistanceColors.legendArgb);
        expect(legend.colors, isNot(contains(0xFF2196F3)));

        // First load resets the Capture camera + pivot.
        expect(c.rotationX, kViewerInitialRotationX);
        expect(c.rotationY, kViewerInitialRotationY);
        expect(c.rotationZ, 0);
        expect(c.translation, Offset.zero);
        expect(c.userScale, kViewerDefaultUserScale);
        expect(c.pivotViewer, vm.Vector3.zero());

        // Figures: 3 axes (red X / green Y / blue Z) + amber pivot + point group.
        final figures = c.buildFigures();
        expect(figures, hasLength(5));
        expect(figures.whereType<TransformModifier3D>().length, 5);
        final lines = <Line3D>[];
        Point3D? pivotMarker;
        DynamicPointCloud3D? cloud;
        for (final figure in figures) {
          final inner = (figure as TransformModifier3D).figure;
          if (inner is Line3D) lines.add(inner);
          if (inner is Point3D) pivotMarker = inner;
          if (inner is DynamicPointCloud3D) cloud = inner;
        }
        expect(lines, hasLength(3));
        // The axes use Flutter's Material colors (Capture: Colors.red/green/blue).
        expect(lines.map((l) => l.color), <Color>[
          Colors.red,
          Colors.green,
          Colors.blue,
        ]);
        expect(pivotMarker!.color, Colors.amber);
        expect(pivotMarker.width, 4.0);
        // 0.26: the default distance colouring is a dynamic render-layer buffer,
        // so the cloud is the DynamicPointCloud3D figure (all 12 points).
        expect(cloud, isNotNull);
        expect(cloud!.points, hasLength(12));

        // Distance colouring is dynamic: points keep their plain positions/
        // widths (no static colour list is built for distance) and the reused
        // ARGB buffer carries the camera-distance colours from the REAL camera
        // position (the free-orbit eye), never from the pivot.
        final rendered = c.debugBasePoints;
        expect(rendered.every((p) => p.width == 1.2), isTrue);
        final buffer = c.debugDynamicColorBuffer!;
        expect(buffer, hasLength(12));
        for (final argb in buffer) {
          expect((argb >> 24) & 0xFF, 0xFF);
        }
        final camera = c.cameraWorldPositionViewer;
        expect(camera, isNot(vm.Vector3.zero()));
        final byDistance = List<int>.generate(12, (i) => i)
          ..sort(
            (a, b) => (rendered[a].position - camera).length.compareTo(
              (rendered[b].position - camera).length,
            ),
          );
        expect(_u32(buffer[byDistance.first]), CameraDistanceColors.nearArgb);
        expect(_u32(buffer[byDistance.last]), CameraDistanceColors.farArgb);
        // Viewer axis conversion: source (x, y, z) → (x, z, -y).
        expect(rendered.first.position.x, 1.0);
        expect(rendered.first.position.y, -1.0);
        expect(rendered.first.position.z, 0.0);
        expect(rendered.last.position.x, 12.0);
        expect(rendered.last.position.y, 4.5);
      },
    );

    test(
      'live updates keep camera; first load after clear resets it again',
      () async {
        final parser = FakePcdParser();
        final c = PointCloudViewerController(parser: parser);
        addTearDown(c.dispose);

        await c.loadSnapshot('/fake/a.pcd');
        c.camera.update(
          rotationX: 32,
          rotationY: 61,
          rotationZ: 5,
          translation: const Offset(14, -9),
          userScale: 2.0,
        );
        parser.points = List<Point3D>.generate(
          20,
          (i) => Point3D(vm.Vector3(1.0 + i * 0.5, 0.0, -1.0 + i * 0.2)),
        );
        expect(await c.loadSnapshot('/fake/b.pcd'), isTrue);

        expect(c.displayPointCount, 20, reason: 'new snapshot swapped in');
        expect(c.rotationX, 32);
        expect(c.rotationY, 61);
        expect(c.rotationZ, 5);
        expect(c.translation, const Offset(14, -9));
        expect(c.userScale, 2.0);
        expect(c.pivotViewer, vm.Vector3.zero());

        c.clear();
        expect(c.hasData, isFalse);
        expect(c.displayPointCount, 0);
        expect(c.submittedPointCount, 0);
        expect(c.sourcePointCount, 0);
        expect(c.legend, isNull);
        expect(c.buildFigures(), isEmpty);
        expect(c.rotationX, kViewerInitialRotationX);
        expect(c.rotationY, kViewerInitialRotationY);
        expect(c.translation, Offset.zero);
        expect(c.userScale, kViewerDefaultUserScale);

        // After clear the next load is a first load → camera defaults again.
        c.camera.update(
          rotationX: 40,
          rotationY: 10,
          translation: const Offset(3, 4),
        );
        parser.points = FakePcdParser.defaultCloud();
        expect(await c.loadSnapshot('/fake/c.pcd'), isTrue);
        expect(c.displayPointCount, 12);
        expect(c.rotationX, kViewerInitialRotationX);
        expect(c.rotationY, kViewerInitialRotationY);
        expect(c.translation, Offset.zero);
        expect(c.userScale, kViewerDefaultUserScale);
      },
    );

    test(
      'clear invalidates an in-flight load; its result is discarded',
      () async {
        final gate = Completer<void>();
        final parser = FakePcdParser()..beforeReturn = () => gate.future;
        final c = PointCloudViewerController(parser: parser);
        addTearDown(c.dispose);

        final pending = c.loadSnapshot('/fake/slow.pcd');
        c.clear();
        expect(c.hasData, isFalse);
        expect(c.isLoading, isFalse);
        gate.complete();
        expect(await pending, isFalse);
        expect(c.hasData, isFalse);
        expect(c.displayPointCount, 0);
        expect(
          c.lastError,
          isNull,
          reason: 'superseded load must not surface an error',
        );
      },
    );

    test(
      'parse failure keeps the previous cloud, returns false and sets lastError; next success clears it',
      () async {
        final parser = FakePcdParser();
        final c = PointCloudViewerController(parser: parser);
        addTearDown(c.dispose);

        expect(await c.loadSnapshot('/fake/good.pcd'), isTrue);
        expect(c.hasData, isTrue);

        parser.failNext = true;
        expect(await c.loadSnapshot('/fake/bad.pcd'), isFalse);
        expect(c.hasData, isTrue);
        expect(c.displayPointCount, 12);
        expect(c.lastError, contains('PCD 加载失败'));
        expect(c.legend, isNotNull);

        expect(await c.loadSnapshot('/fake/good2.pcd'), isTrue);
        expect(c.lastError, isNull);
        expect(c.displayPointCount, 12);
      },
    );

    test(
      'empty path is rejected without calling the parser; empty snapshots clear the cloud',
      () async {
        final parser = FakePcdParser(points: <Point3D>[]);
        final c = PointCloudViewerController(parser: parser);
        addTearDown(c.dispose);

        expect(await c.loadSnapshot('   '), isFalse);
        expect(parser.calls, isEmpty);

        expect(await c.loadSnapshot('/fake/empty.pcd'), isTrue);
        expect(c.hasData, isFalse);
        expect(c.sourcePointCount, 0);
        expect(c.buildFigures(), isEmpty);
        expect(c.legend, isNull);
      },
    );
  });

  group('PointCloudViewerController — settings', () {
    test(
      'point width rebuilds rendered widths (snapped 0.1) without reloading or moving the camera',
      () async {
        final parser = FakePcdParser();
        final c = PointCloudViewerController(parser: parser);
        addTearDown(c.dispose);

        await c.loadSnapshot('/fake/a.pcd');
        c.camera.update(
          rotationX: 22,
          rotationY: 100,
          translation: const Offset(5, 6),
          userScale: 1.7,
        );

        c.setPointWidth(3.04);
        expect(c.settings.pointWidth, 3.0);
        expect(c.debugBasePoints.every((p) => p.width == 3.0), isTrue);
        expect(c.displayPointCount, 12);
        expect(
          parser.calls,
          hasLength(1),
          reason: 'width change is in-place, no re-parse',
        );
        expect(c.rotationX, 22);
        expect(c.rotationY, 100);
        expect(c.translation, const Offset(5, 6));
        expect(c.userScale, 1.7);

        c.setPointWidth(9.0);
        expect(c.settings.pointWidth, 5.0);
        expect(c.debugBasePoints.every((p) => p.width == 5.0), isTrue);

        c.setPointWidth(0.1);
        expect(c.settings.pointWidth, 1.0);
        c.setPointWidth(5.0);
        c.setPointWidth(5.0); // no-op
        expect(c.settings.pointWidth, 5.0);
      },
    );

    test(
      'colour modes re-colour rendered points and switch the legend',
      () async {
        final c = PointCloudViewerController(parser: FakePcdParser());
        addTearDown(c.dispose);
        await c.loadSnapshot('/fake/a.pcd');

        // distance (default): dynamic camera-distance ramp, no static colours.
        expect(c.settings.colorMode, ViewerColorMode.distance);
        expect(c.debugDynamicColorBuffer, isNotNull);
        expect(c.debugDynamicColorBuffer, hasLength(12));
        expect(c.legend!.text, '距离着色 · 近亮黄 → 蓝 → 远浅蓝');
        expect(c.legend!.lowLabel, '近');
        expect(c.legend!.highLabel, '远');
        expect(c.legend!.colors, kDistanceLegendColors);
        expect(
          _innerFigures(c.buildFigures()).first,
          isA<DynamicPointCloud3D>(),
          reason: 'distance is rendered through the dynamic colour buffer',
        );

        // height: static list; viewer y = source z ∈ [-1, 4.5] → first point
        // (z=-1 → viewer y=-1) is min. No dynamic buffer is allocated.
        c.setColorMode(ViewerColorMode.height);
        expect(c.debugDynamicColorBuffer, isNull);
        expect(c.debugBasePoints.first.color, viewerHeightColor(0));
        expect(c.debugBasePoints.last.color, viewerHeightColor(1));
        expect(
          _innerFigures(c.buildFigures()).first,
          isA<Group3D>(),
          reason: 'height without Focus keeps the original static Group3D path',
        );
        expect(c.legend!.text, 'Z 高度 · -1.00 ~ 4.50 m');
        expect(c.legend!.colors, kHeightLegendColors);
        expect(c.legend!.lowLabel, isNull);

        // flat: solid white.
        c.setColorMode(ViewerColorMode.flat);
        expect(c.debugDynamicColorBuffer, isNull);
        expect(
          c.debugBasePoints.every((p) => p.color == const Color(0xFFFFFFFF)),
          isTrue,
        );
        expect(c.legend!.text, '单色 · #FFFFFF');
        expect(c.legend!.colors, <int>[0xFFFFFFFF, 0xFFFFFFFF]);

        // back to distance: dynamic buffer returns, legend is the new ramp.
        c.setColorMode(ViewerColorMode.distance);
        expect(c.debugDynamicColorBuffer, isNotNull);
        expect(c.debugDynamicColorBuffer, hasLength(12));
        expect(c.settings.colorMode, ViewerColorMode.distance);
        expect(c.legend!.text, '距离着色 · 近亮黄 → 蓝 → 远浅蓝');
        expect(
          _innerFigures(c.buildFigures()).first,
          isA<DynamicPointCloud3D>(),
        );
      },
    );

    test('background, axes switch and figures', () async {
      final c = PointCloudViewerController(parser: FakePcdParser());
      addTearDown(c.dispose);
      await c.loadSnapshot('/fake/a.pcd');

      expect(c.settings.background, ViewerBackground.black);
      c.setBackground(ViewerBackground.deepBlue);
      expect(c.settings.background, ViewerBackground.deepBlue);
      expect(c.buildFigures(), hasLength(5));

      c.setShowAxes(false);
      expect(c.settings.showAxes, isFalse);
      final figures = c.buildFigures();
      expect(figures, hasLength(1));
      expect(
        (figures.single as TransformModifier3D).figure,
        isA<DynamicPointCloud3D>(),
        reason: 'default distance colouring uses the dynamic cloud figure',
      );

      c.setShowAxes(true);
      expect(c.buildFigures(), hasLength(5));
    });

    test(
      'density: voxel sampling from ALL source points, no count cap, no PCD re-read, camera kept',
      () async {
        final parser = FakePcdParser(
          points: FakePcdParser.largeCloud(count: 30000),
        );
        final c = PointCloudViewerController(parser: parser);
        addTearDown(c.dispose);

        await c.loadSnapshot('/fake/big.pcd');
        expect(c.sourcePointCount, 30000);
        // v0.24: default density is the highest preset 超密 0.08 m.
        // largeCloud spans x 0.1–10.1 m, z -1–1 m, y=0 → 3,267 occupied
        // 0.08 m voxels (no stride sampling; every source point retained).
        expect(c.settings.density, ViewerDensity.ultra);
        expect(c.displayPointCount, 3267);
        expect(c.submittedPointCount, 3267);
        expect(parser.calls, hasLength(1));

        c.camera.update(
          rotationX: 15,
          rotationY: 210,
          translation: const Offset(4, 4),
          userScale: 1.4,
        );

        // Coarser 标准 0.25 m: fewer representatives of the same 30,000 source
        // points; the PCD is NOT re-parsed and the camera/pivot stay put.
        c.setDisplayDensity(ViewerDensity.standard);
        await _flush();
        expect(c.settings.density, ViewerDensity.standard);
        expect(c.displayPointCount, 369);
        expect(c.submittedPointCount, 369);
        expect(c.sourcePointCount, 30000);
        expect(
          parser.calls,
          hasLength(1),
          reason: 'density change re-samples retained points; no file reload',
        );
        expect(c.rotationX, 15);
        expect(c.rotationY, 210);
        expect(c.translation, const Offset(4, 4));
        expect(c.userScale, 1.4);

        // Coarser still: fewer representatives, still whole-area coverage.
        c.setDisplayDensity(ViewerDensity.sparse);
        await _flush();
        expect(c.displayPointCount, 156);
        expect(c.submittedPointCount, 156);
        expect(c.sourcePointCount, 30000);
        expect(parser.calls, hasLength(1));

        c.setDisplayDensity(ViewerDensity.dense);
        await _flush();
        expect(c.displayPointCount, 952);
        expect(c.rotationX, 15);

        // Back to the (new) default highest density: all 3,267 voxels again.
        c.setDisplayDensity(ViewerDensity.ultra);
        await _flush();
        expect(c.displayPointCount, 3267);
        expect(c.submittedPointCount, 3267);
      },
    );

    test(
      'density chosen before any data is stored and applied on load; no reload afterwards',
      () async {
        final parser = FakePcdParser(
          points: FakePcdParser.largeCloud(count: 30000),
        );
        final c = PointCloudViewerController(parser: parser);
        addTearDown(c.dispose);

        // v0.24: the default is already the highest preset 超密 0.08 m.
        expect(c.settings.density, ViewerDensity.ultra);
        expect(kViewerDefaultDensity, ViewerDensity.ultra);
        c.setDisplayDensity(ViewerDensity.standard);
        expect(c.settings.density, ViewerDensity.standard);
        expect(parser.calls, isEmpty);

        await c.loadSnapshot('/fake/big.pcd');
        expect(parser.calls, hasLength(1));
        expect(c.sourcePointCount, 30000);
        expect(c.displayPointCount, 369);

        c.setDisplayDensity(ViewerDensity.sparse);
        await _flush();
        expect(c.displayPointCount, 156);
        expect(parser.calls, hasLength(1));
        expect(c.sourcePointCount, 30000);

        c.setDisplayDensity(ViewerDensity.ultra);
        await _flush();
        expect(c.displayPointCount, 3267);
        expect(c.sourcePointCount, 30000);
      },
    );

    test(
      'restoreDefaults: Capture defaults (highest density, orthographic, trajectory on), selection off, widths restored, camera kept, no reload + message',
      () async {
        final parser = FakePcdParser(
          points: FakePcdParser.largeCloud(count: 30000),
        );
        final c = PointCloudViewerController(parser: parser);
        addTearDown(c.dispose);
        final messages = <String>[];
        final sub = c.messages.listen(messages.add);
        addTearDown(sub.cancel);

        await c.loadSnapshot('/fake/big.pcd');
        c.setPointWidth(3.5);
        c.setColorMode(ViewerColorMode.height);
        c.setBackground(ViewerBackground.deepBlue);
        c.setShowAxes(false);
        c.setShowTrajectory(false);
        c.setDisplayDensity(ViewerDensity.standard);
        c.setPerspective(true);
        c.camera.update(
          rotationX: 40,
          rotationY: 120,
          translation: const Offset(9, 9),
          userScale: 3.0,
        );
        c.toggleSelectionMode();
        await _flush();

        await c.restoreDefaults();
        await _flush();

        expect(c.settings, ViewerSettings.defaults);
        expect(c.settings.pointWidth, 1.2);
        expect(c.settings.colorMode, ViewerColorMode.distance);
        expect(c.settings.background, ViewerBackground.black);
        expect(c.settings.showAxes, isTrue);
        expect(c.settings.showTrajectory, isTrue);
        expect(c.settings.density, ViewerDensity.ultra);
        expect(
          c.perspective,
          isFalse,
          reason: 'restore defaults also returns to orthographic projection',
        );
        expect(c.selectionModeEnabled, isFalse);
        expect(c.hasSelection, isFalse);
        expect(c.debugBasePoints.every((p) => p.width == 1.2), isTrue);
        // Distance colouring is restored: the dynamic camera-distance buffer
        // covers every rendered point (the old static radial HSV list is gone).
        expect(c.settings.colorMode, ViewerColorMode.distance);
        expect(c.debugDynamicColorBuffer, isNotNull);
        expect(c.debugDynamicColorBuffer, hasLength(c.submittedPointCount));
        expect(
          _innerFigures(c.buildFigures()).first,
          isA<DynamicPointCloud3D>(),
        );
        expect(c.buildFigures(), hasLength(5));
        expect(
          parser.calls,
          hasLength(1),
          reason:
              'restoring default density re-samples retained points; no PCD reload',
        );
        expect(c.displayPointCount, 3267);
        expect(c.sourcePointCount, 30000);
        expect(c.rotationX, 40);
        expect(c.rotationY, 120);
        expect(c.translation, const Offset(9, 9));
        expect(c.userScale, 3.0);
        expect(messages, contains('已恢复默认显示设置'));
        expect(messages, contains('自由选区已开启：单指绘制闭环后自动筛选'));
      },
    );

    test('restoreDefaults without data does not parse or fail', () async {
      final parser = FakePcdParser();
      final c = PointCloudViewerController(parser: parser);
      addTearDown(c.dispose);
      final messages = <String>[];
      final sub = c.messages.listen(messages.add);
      addTearDown(sub.cancel);

      await c.restoreDefaults();
      await _flush();
      expect(parser.calls, isEmpty);
      expect(c.settings, ViewerSettings.defaults);
      expect(messages, <String>['已恢复默认显示设置']);
    });
  });

  group('PointCloudViewerController — view commands & messaging', () {
    test(
      'resetView resets the Capture camera and pivot origin silently; resetPivot announces it',
      () async {
        final c = PointCloudViewerController(parser: FakePcdParser());
        addTearDown(c.dispose);
        final messages = <String>[];
        final sub = c.messages.listen(messages.add);
        addTearDown(sub.cancel);

        await c.loadSnapshot('/fake/a.pcd');
        c.camera.update(
          rotationX: 40,
          rotationY: 20,
          rotationZ: 12,
          translation: const Offset(30, -20),
          userScale: 3.0,
        );
        c.resetView();
        await _flush();

        expect(c.rotationX, kViewerInitialRotationX);
        expect(c.rotationY, kViewerInitialRotationY);
        expect(c.rotationZ, 0);
        expect(c.translation, Offset.zero);
        expect(c.userScale, kViewerDefaultUserScale);
        expect(c.pivotViewer, vm.Vector3.zero());
        expect(messages, isEmpty, reason: '适配 is silent on success');
        expect(c.displayPointCount, 12, reason: 'camera reset keeps the cloud');

        c.resetPivot();
        await _flush();
        expect(messages, <String>['旋转中心已重置到 (0, 0, 0)']);
      },
    );

    test(
      'selection mode toggle and clearSelection state + messages; needs data',
      () async {
        final c = PointCloudViewerController(parser: FakePcdParser());
        addTearDown(c.dispose);
        final messages = <String>[];
        final sub = c.messages.listen(messages.add);
        addTearDown(sub.cancel);

        c.toggleSelectionMode();
        await _flush();
        expect(c.selectionModeEnabled, isFalse);
        expect(messages, <String>['暂无点云，无法启用选区']);

        await c.loadSnapshot('/fake/a.pcd');
        c.toggleSelectionMode();
        await _flush();
        expect(c.selectionModeEnabled, isTrue);
        expect(messages.last, '自由选区已开启：单指绘制闭环后自动筛选');

        c.toggleSelectionMode();
        await _flush();
        expect(c.selectionModeEnabled, isFalse);
        expect(messages.last, '已退出选区模式');

        c.clearSelection();
        await _flush();
        expect(c.hasSelection, isFalse);
        expect(c.selectedCount, 0);
        expect(c.isSelectingRegion, isFalse);
        expect(c.selectionPathPoints, isEmpty);
        expect(messages.last, '已取消选中，恢复全量显示');
        expect(c.submittedPointCount, 12);
      },
    );
  });

  group('PointCloudViewerController — live preview streaming & trajectory', () {
    test(
      'begin/append live preview grows smoothly (voxel density), keeps camera; no count cap, old points never evicted',
      () async {
        final c = PointCloudViewerController(parser: FakePcdParser());
        addTearDown(c.dispose);

        c.beginLivePreview();
        expect(c.isLivePreview, isTrue);
        expect(c.hasData, isFalse);
        expect(c.userScale, kViewerDefaultUserScale);

        c.appendLivePreviewPoints(
          _previewBytes(<List<double>>[
            <double>[0, 0, 0],
            <double>[1, 2, 3],
          ]),
          totalPoints: 2,
        );
        await _flush();
        expect(c.isLivePreview, isTrue);
        expect(c.hasData, isTrue);
        expect(c.displayPointCount, 2);
        expect(c.sourcePointCount, 2);
        expect(c.submittedPointCount, 2);
        // Source (x,y,z) → viewer (x,z,-y).
        final second = c.debugBasePoints[1];
        expect(second.position.x, 1.0);
        expect(second.position.y, 3.0);
        expect(second.position.z, -2.0);
        expect(
          c.settings.colorMode,
          ViewerColorMode.distance,
          reason: 'v0.19 restored distance colouring is the default',
        );
        expect(c.legend, isNotNull);
        expect(
          c.buildFigures(),
          hasLength(5),
          reason: 'no trajectory yet: points + 3 axes + pivot',
        );

        // Camera edits survive subsequent chunks (no per-frame reset).
        c.camera.update(
          userScale: 6.0,
          rotationX: 25,
          rotationY: 190,
          translation: const Offset(12, -8),
        );
        c.appendLivePreviewPoints(
          _previewBytes(<List<double>>[
            <double>[3, 6, 9],
          ]),
          totalPoints: 3,
        );
        await _flush();
        expect(c.displayPointCount, 3);
        expect(c.sourcePointCount, 3);
        expect(c.userScale, 6.0);
        expect(c.rotationX, 25);
        expect(c.rotationY, 190);
        expect(c.translation, const Offset(12, -8));

        // v0.21: NO point-count cap and NO halving of old geometry. Append
        // 26,000 points in a wide new region (50 cm grid → all distinct even at
        // the v0.24 default 超密 0.08 m voxels): every new voxel is represented
        // and the old three points remain visible — the display grows beyond
        // the old 12,000 cap instead of thinning the earlier model.
        final burst = <List<double>>[
          for (var i = 0; i < 26000; i++)
            <double>[(i % 500) * 0.5, 10.0, (i ~/ 500) * 0.5],
        ];
        c.appendLivePreviewPoints(_previewBytes(burst), totalPoints: 26003);
        await _flush();
        expect(c.displayPointCount, 26003);
        expect(
          c.displayPointCount,
          greaterThan(12000),
          reason: 'no fixed point-count cap for large scans',
        );
        expect(c.sourcePointCount, 26003);
        // Phase 2 / P2-2: data/display grow to 26,003, but the persistent
        // render-only quality budget caps submitted points to 25,000
        // (stride ceil(26003/25000)=2 → 13,002) without touching the sets.
        expect(c.submittedPointCount, 13002);
        expect(c.submittedStride, 2);
        expect(c.isStaticRenderLodActive, isTrue);
        expect(c.submittedPointCount, lessThanOrEqualTo(25000));
        expect(c.displayPointCount, 26003);
        expect(c.isLivePreview, isTrue);
        expect(c.userScale, 6.0, reason: 'camera kept across the big append');
        final positions = c.debugBasePoints.map((p) => p.position).toList();
        expect(
          positions.any((v) => v.x == 0.0 && v.y == 0.0 && v.z == 0.0),
          isTrue,
          reason: 'old origin point is never optimised away',
        );
        expect(
          positions.any((v) => v.x == 1.0 && v.y == 3.0 && v.z == -2.0),
          isTrue,
          reason: 'old (1,2,3) point kept',
        );
        expect(
          positions.any((v) => v.x == 3.0 && v.y == 9.0 && v.z == -6.0),
          isTrue,
          reason: 'old (3,6,9) point kept',
        );

        // A new point in a new 0.08 m voxel is represented for display while
        // the raw point is retained; the old representatives stay (no evict).
        c.appendLivePreviewPoints(
          _previewBytes(<List<double>>[
            <double>[0.10, 0.10, 0.10],
          ]),
          totalPoints: 26004,
        );
        await _flush();
        expect(c.displayPointCount, 26004);
        expect(c.sourcePointCount, 26004);
        expect(
          c.debugBasePoints.first.position.x,
          0.0,
          reason: 'old origin representative stays',
        );
        // Coarsening to 标准 merges the new point into an already-occupied
        // 0.25 m voxel: the older representative is kept and the new raw point
        // is still retained for later finer density changes.
        c.setDisplayDensity(ViewerDensity.standard);
        await _flush();
        expect(c.displayPointCount, 26003);
        expect(c.sourcePointCount, 26004);
        expect(c.debugBasePoints.first.position.x, 0.0);
        c.setDisplayDensity(ViewerDensity.ultra);
        await _flush();
        expect(c.displayPointCount, 26004);

        // Loading the final saved PCD keeps the camera and uses the same
        // density rule on all parser points (12-point fake cloud).
        await c.loadSnapshot('/fake/final.pcd');
        expect(c.isLivePreview, isFalse);
        expect(c.displayPointCount, 12);
        expect(c.sourcePointCount, 12);
        expect(c.userScale, 6.0);
        expect(c.rotationX, 25);

        // A cached display set remains usable when switching to height colour.
        c.setColorMode(ViewerColorMode.height);
        expect(c.settings.colorMode, ViewerColorMode.height);
      },
    );

    test(
      'live preview: density changes re-sample the retained cumulative cloud both ways (old area stays complete)',
      () async {
        final c = PointCloudViewerController(parser: FakePcdParser());
        addTearDown(c.dispose);
        c.beginLivePreview();
        c.appendLivePreviewPoints(
          _previewBytes(<List<double>>[
            <double>[0, 0, 0],
            <double>[1, 2, 3],
            <double>[3, 6, 9],
          ]),
          totalPoints: 3,
        );
        // 100×100 grid at 12 cm spacing, y=10 m (separate from the old points).
        final grid = <List<double>>[
          for (var i = 0; i < 10000; i++)
            <double>[(i % 100) * 0.12, 10.0, (i ~/ 100) * 0.12],
        ];
        c.appendLivePreviewPoints(_previewBytes(grid), totalPoints: 10003);
        await _flush();
        // v0.24 default 超密 0.08 m: all 10,000 grid points are distinct at
        // 0.08 m + the 3 old points → 10,003 displayed; raw source retained.
        expect(c.settings.density, ViewerDensity.ultra);
        expect(c.displayPointCount, 10003);
        expect(c.sourcePointCount, 10003);
        expect(c.isLivePreview, isTrue);

        c.camera.update(userScale: 4.2, rotationX: 18);
        expect(c.submittedPointCount, 10003);
        expect(c.rotationX, 18);
        // Old points are still there at the highest density.
        expect(
          c.debugBasePoints.any(
            (p) =>
                p.position.x == 1.0 &&
                p.position.y == 3.0 &&
                p.position.z == -2.0,
          ),
          isTrue,
        );

        // Coarser 标准 0.25 m: old + new area merged → 2,307 occupied voxels;
        // coverage retained, camera kept, no fallback to point-count/halving.
        c.setDisplayDensity(ViewerDensity.standard);
        await _flush();
        expect(c.displayPointCount, 2307);
        expect(c.sourcePointCount, 10003);
        expect(c.submittedPointCount, 2307);
        expect(c.userScale, 4.2, reason: 'density change keeps camera');
        expect(c.rotationX, 18);

        // Coarser still 稀疏 → 903 voxels; the old area stays represented.
        c.setDisplayDensity(ViewerDensity.sparse);
        await _flush();
        expect(c.displayPointCount, 903);
        expect(c.sourcePointCount, 10003);
        expect(c.debugBasePoints.any((p) => p.position.x == 0.0), isTrue);
        expect(c.submittedPointCount, 903);

        // The raw points are still retained: back to the highest density
        // restores all 10,003 representations.
        c.setDisplayDensity(ViewerDensity.ultra);
        await _flush();
        expect(c.displayPointCount, 10003);
        expect(c.sourcePointCount, 10003);
        expect(c.userScale, 4.2);
        expect(c.rotationX, 18);
      },
    );

    test(
      'trajectory overlay: world→viewer mapping, preserved across snapshot/reload, cleared',
      () async {
        final c = PointCloudViewerController(parser: FakePcdParser());
        addTearDown(c.dispose);
        await c.loadSnapshot('/fake/a.pcd');
        expect(c.hasTrajectory, isFalse);
        final baseFigures = _innerFigures(c.buildFigures());
        expect(baseFigures.whereType<Line3D>().length, 3);

        c.setTrajectory(<vm.Vector3>[
          vm.Vector3(0, 0, 0),
          vm.Vector3(1, 2, 3),
          vm.Vector3(2, 4, 6),
        ]);
        expect(c.trajectoryPointCount, 3);
        expect(c.hasTrajectory, isTrue);
        expect(c.trajectoryViewer[1], vm.Vector3(1, 3, -2));
        expect(c.trajectoryViewer[2], vm.Vector3(2, 6, -4));

        final figures = _innerFigures(c.buildFigures());
        expect(
          figures.whereType<Line3D>().length,
          3 + 2,
          reason: '3 axes + 2 trajectory segments',
        );
        expect(
          figures.whereType<Point3D>().length,
          2,
          reason: 'amber pivot + newest-pose marker (cloud is one Group3D)',
        );
        expect(
          figures,
          hasLength(8),
          reason: 'Group3D + 3 axes + 2 path segments + pivot + marker',
        );
        // Trajectory lines are warm gold.
        final pathLines = figures.whereType<Line3D>().where(
          (l) => l.color == const Color(0xFFFFB300),
        );
        expect(pathLines.length, 2);
        expect(c.trajectoryVisible, isTrue);

        // Trajectory is optional: hide keeps the data, drops only the overlay.
        c.setShowTrajectory(false);
        await _flush();
        expect(c.settings.showTrajectory, isFalse);
        expect(c.trajectoryVisible, isFalse);
        expect(c.hasTrajectory, isTrue);
        expect(c.trajectoryPointCount, 3);
        final hiddenFigures = _innerFigures(c.buildFigures());
        expect(
          hiddenFigures.whereType<Line3D>().length,
          3,
          reason: 'only axes remain when trajectory is hidden',
        );
        expect(hiddenFigures, hasLength(5));
        // Toggle back on: same data immediately drawn again.
        c.setShowTrajectory(true);
        await _flush();
        expect(c.trajectoryVisible, isTrue);
        expect(_innerFigures(c.buildFigures()).whereType<Line3D>().length, 5);

        // 适配 / resetView keeps the path; loading the final PCD keeps it too.
        c.resetView();
        expect(c.hasTrajectory, isTrue);
        expect(c.trajectoryPointCount, 3);
        c.camera.update(userScale: 2.0);
        await c.loadSnapshot('/fake/b.pcd');
        expect(c.hasTrajectory, isTrue);
        expect(c.trajectoryPointCount, 3);
        expect(
          _innerFigures(c.buildFigures()).whereType<Line3D>().length,
          3 + 2,
        );

        c.clearTrajectory();
        expect(c.hasTrajectory, isFalse);
        expect(c.trajectoryPointCount, 0);
        expect(_innerFigures(c.buildFigures()).whereType<Line3D>().length, 3);

        c.setTrajectory(<vm.Vector3>[vm.Vector3(1, 1, 1), vm.Vector3(2, 2, 2)]);
        await c.loadSnapshot('/fake/c.pcd');
        expect(c.hasTrajectory, isTrue);
        c.clear();
        expect(c.hasTrajectory, isFalse);
        expect(c.trajectoryPointCount, 0);
        expect(c.isLivePreview, isFalse);
      },
    );
  });

  group('PointCloudViewerController — live pose-follow view (v0.23)', () {
    test(
      'follow: pivot tracks latest pose, local ~5 m near-field radius, camera kept on pose updates; off = global; 适配 respects mode; clear resets pose',
      () async {
        final c = PointCloudViewerController(parser: FakePcdParser());
        addTearDown(c.dispose);
        expect(
          c.followEnabled,
          isFalse,
          reason: 'post viewer keeps the global Capture view by default',
        );
        expect(c.followActive, isFalse);
        expect(c.followRangeMeters, 5.0);
        expect(kViewerFollowSceneHalfExtent, 15.0);

        // Preference ON before a pose: no pose yet → normal global view.
        c.setFollowEnabled(true);
        expect(c.followEnabled, isTrue);
        expect(c.followActive, isFalse);
        expect(c.pivotSource, vm.Vector3.zero());

        await c.loadSnapshot('/fake/a.pcd');
        expect(c.displayPointCount, 12);
        // defaultCloud x=1..12, z=-1..4.5 → global half extent 12 around origin.
        expect(c.sceneBounds.max.x, 12.0);
        expect(c.userScale, 3.0);

        // First tracked pose: default camera + pivot = pose + fixed local bounds.
        c.updateLivePose(vm.Vector3(3, 4, 2));
        expect(c.followActive, isTrue);
        expect(c.pivotSource, vm.Vector3(3, 4, 2));
        expect(
          c.sceneBounds.max.x,
          closeTo(kViewerFollowSceneHalfExtent, 1e-9),
        );
        // short-side visible radius at default 3.0× = 15 / 3.0 = 5 m.
        expect(
          c.sceneBounds.max.x / c.userScale,
          closeTo(kViewerFollowRangeMeters, 1e-9),
        );
        expect(c.userScale, kViewerDefaultUserScale);
        expect(c.rotationX, kViewerInitialRotationX);
        expect(c.rotationY, kViewerInitialRotationY);

        // Manual rotate / pinch-zoom are preserved while the pivot follows.
        c.camera.update(
          userScale: 7.5,
          rotationX: 20,
          rotationY: 200,
          translation: const Offset(15, -6),
        );
        c.updateLivePose(vm.Vector3(4, 5, 3));
        expect(c.pivotSource, vm.Vector3(4, 5, 3));
        expect(c.userScale, 7.5);
        expect(c.rotationX, 20);
        expect(c.rotationY, 200);
        expect(c.translation, const Offset(15, -6));
        expect(
          c.sceneBounds.max.x,
          closeTo(15.0, 1e-9),
          reason: 'local window does not grow with the accumulated map',
        );

        // Close the local 5 m window, but keep the camera as the map grows.
        c.appendLivePreviewPoints(
          _previewBytes(<List<double>>[
            <double>[60, 0, 0],
            <double>[0, 60, 0],
          ]),
          totalPoints: 14,
        );
        expect(c.followActive, isTrue);
        expect(
          c.sceneBounds.max.x,
          closeTo(15.0, 1e-9),
          reason: 'far points do not change the local follow scale',
        );
        expect(c.userScale, 7.5);

        // OFF → default camera, pivot origin, whole-map global bounds again.
        c.setFollowEnabled(false);
        expect(c.followActive, isFalse);
        expect(c.pivotSource, vm.Vector3.zero());
        expect(c.userScale, kViewerDefaultUserScale);
        expect(c.rotationX, kViewerInitialRotationX);
        expect(
          c.sceneBounds.max.x,
          greaterThan(50.0),
          reason: 'global bounds include the 60 m points',
        );

        // New poses are stored while follow is off but do not move the view.
        c.updateLivePose(vm.Vector3(6, 7, 8));
        expect(c.followActive, isFalse);
        expect(c.pivotSource, vm.Vector3.zero());
        expect(c.followPoseSource, vm.Vector3(6, 7, 8));

        // ON catches up at once with the newest pose at local scale.
        c.setFollowEnabled(true);
        expect(c.followActive, isTrue);
        expect(c.pivotSource, vm.Vector3(6, 7, 8));
        expect(c.sceneBounds.max.x, closeTo(15.0, 1e-9));
        expect(c.userScale, 3.0);

        // 适配 in follow mode re-centres on the pose at the local 5 m scale.
        c.camera.update(userScale: 2.0, rotationX: 45);
        c.resetView();
        expect(c.userScale, kViewerDefaultUserScale);
        expect(c.rotationX, kViewerInitialRotationX);
        expect(c.pivotSource, vm.Vector3(6, 7, 8));
        expect(c.sceneBounds.max.x, closeTo(15.0, 1e-9));

        // clear() drops the stored pose → follow is inactive until a new pose.
        c.clear();
        expect(c.followActive, isFalse);
        expect(c.followPoseSource, isNull);
        expect(c.pivotSource, vm.Vector3.zero());
      },
    );

    test(
      'follow: blue follow ring REMOVED (v0.27) while axes/trajectory kept; preview session reset keeps pose/local window',
      () async {
        final c = PointCloudViewerController(parser: FakePcdParser());
        addTearDown(c.dispose);
        await c.loadSnapshot('/fake/a.pcd');
        c.setTrajectory(<vm.Vector3>[
          vm.Vector3(0, 0, 0),
          vm.Vector3(1, 2, 3),
          vm.Vector3(2, 4, 6),
        ]);
        c.setFollowEnabled(true);
        c.updateLivePose(vm.Vector3(2, 4, 6));

        final ringColor = const Color(0x6600E5FF);
        var inner = _innerFigures(c.buildFigures());
        expect(
          inner.whereType<Line3D>().where((l) => l.color == ringColor),
          isEmpty,
          reason:
              'v0.27: the blue follow ring (horizontal blue line in live first-person) is removed',
        );
        expect(
          inner.whereType<Line3D>().length,
          2 + 3,
          reason: '2 trajectory lines + 3 axes (no ring)',
        );
        expect(
          inner.length,
          8,
          reason: 'Group3D + traj2 + marker + axes3 + pivot (no ring40)',
        );
        expect(c.trajectoryVisible, isTrue);
        expect(c.trajectoryPointCount, 3);
        expect(c.followActive, isTrue);

        // 坐标轴 off hides axes/pivot and the reference ring; the path stays.
        c.setShowAxes(false);
        inner = _innerFigures(c.buildFigures());
        expect(inner.whereType<Line3D>().length, 2);
        expect(
          inner.length,
          4,
          reason: 'Group3D + 2 trajectory lines + marker',
        );
        c.setShowAxes(true);

        // Follow off removes only the ring / local pivot; path & cloud remain.
        c.setFollowEnabled(false);
        inner = _innerFigures(c.buildFigures());
        expect(
          inner.whereType<Line3D>().where((l) => l.color == ringColor),
          isEmpty,
        );
        expect(inner.whereType<Line3D>().length, 3 + 2);
        expect(c.hasTrajectory, isTrue);
        c.updateLivePose(vm.Vector3(5, 5, 5));
        expect(
          _innerFigures(
            c.buildFigures(),
          ).whereType<Line3D>().where((l) => l.color == ringColor),
          isEmpty,
        );
        c.setFollowEnabled(true);
        expect(
          _innerFigures(
            c.buildFigures(),
          ).whereType<Line3D>().where((l) => l.color == ringColor),
          isEmpty,
        );

        // A preview session/revision reset must keep the current pose as pivot
        // and the local window; the trajectory overlay is retained.
        c.beginLivePreview();
        expect(c.followActive, isTrue);
        expect(c.pivotSource, vm.Vector3(5, 5, 5));
        expect(c.sceneBounds.max.x, closeTo(15.0, 1e-9));
        expect(c.hasTrajectory, isTrue);
        c.appendLivePreviewPoints(
          _previewBytes(<List<double>>[
            <double>[0, 0, 0],
            <double>[1, 2, 3],
          ]),
          totalPoints: 2,
        );
        await _flush();
        expect(c.isLivePreview, isTrue);
        expect(c.displayPointCount, 2);
        expect(c.followActive, isTrue);
        expect(c.pivotSource, vm.Vector3(5, 5, 5));
        expect(c.sceneBounds.max.x, closeTo(15.0, 1e-9));
        // Old ring/pose logic never drops the trajectory or the raw points.
        expect(c.trajectoryPointCount, 3);
        expect(c.sourcePointCount, 2);
      },
    );
  });

  group(
    'PointCloudViewerController — orthographic default & follow range modes (v0.24)',
    () {
      test(
        'projection: orthographic by default (depth does not change screen position), 透视 toggle changes depth projection, picking uses the same projection, restoreDefaults returns to orthographic',
        () async {
          final c = PointCloudViewerController(parser: FakePcdParser());
          addTearDown(c.dispose);
          c.updateViewerSize(const Size(2400, 1080));
          await c.loadSnapshot('/fake/a.pcd');
          expect(
            c.perspective,
            isFalse,
            reason: 'v0.24 default = orthographic (no perspective distortion)',
          );
          Offset proj(double x, double y, double z) =>
              c.projectToScreen(vm.Vector3(x, y, z))!;
          // A camera tilt means viewer z is not exactly the depth axis, but an
          // orthographic projection is still affine: the screen midpoint of two
          // points equals the average of their screen positions (no perspective
          // divide / foreshortening). Perspective breaks this linearity.
          void expectOrthographic(String why) {
            final a = proj(8, 0, 4);
            final b = proj(8, 0, 14);
            final m = proj(8, 0, 9);
            expect(m.dx, closeTo((a.dx + b.dx) / 2, 1e-9), reason: why);
            expect(m.dy, closeTo((a.dy + b.dy) / 2, 1e-9), reason: why);
          }

          expectOrthographic(
            'default orthographic: affine screen mapping, no perspective divide',
          );
          final near = proj(8, 0, 4);
          final far = proj(8, 0, 14);
          expect(near, isNotNull);
          expect(far, isNotNull);

          c.setPerspective(true);
          expect(c.perspective, isTrue);
          final pNear = proj(8, 0, 4);
          final pFar = proj(8, 0, 14);
          final pMid = proj(8, 0, 9);
          expect(
            pNear,
            isNot(pFar),
            reason: 'perspective projection makes far points converge',
          );
          expect((pFar - pNear).distance, greaterThan(0.5));
          expect(
            (pMid.dx - (pNear.dx + pFar.dx) / 2).abs(),
            greaterThan(1e-3),
            reason: 'perspective screen mapping is not affine',
          );

          // Back to orthographic: affine again (no perspective foreshortening).
          c.setPerspective(false);
          expect(c.perspective, isFalse);
          expectOrthographic('back to orthographic');

          // Picking / polygon projection read the same projection: a double tap
          // on the projected point picks it even after toggling.
          c.setPerspective(true);
          c.updateViewerSize(const Size(2400, 1080));
          // Project an actual cloud point (viewer (9, 3, 0)) and pick it back.
          final projected = c.projectToScreen(vm.Vector3(9, 3, 0))!;
          c.pickPivotAt(projected);
          expect(
            c.pivotSource,
            isNot(vm.Vector3.zero()),
            reason: 'projection is used consistently for picking',
          );
          c.resetPivot();

          // restoreDefaults resets projection to orthographic (and density ultra).
          c.setPerspective(true);
          await c.restoreDefaults();
          await _flush();
          expect(c.perspective, isFalse);
          expect(c.settings.density, ViewerDensity.ultra);
          expectOrthographic('restoreDefaults returns to orthographic');
        },
      );

      test(
        'follow ranges 室内 1m / 标准 5m / 室外 10m: bounds, ring radius, axis length, NO render cull (all active points/full trajectory) and global fallback; display/source counts stay full; choice persists while follow is off',
        () async {
          final c = PointCloudViewerController(parser: FakePcdParser());
          addTearDown(c.dispose);
          await c.loadSnapshot(
            '/fake/a.pcd',
          ); // 12 points at source x 1..12, z -1..4.5, y 0
          expect(c.displayPointCount, 12);
          expect(c.submittedPointCount, 12);
          expect(c.followRange, ViewerFollowRange.standard);
          expect(c.followRangeMeters, 5.0);

          c.setFollowEnabled(true);
          c.updateLivePose(vm.Vector3(4, 0, 1)); // viewer pivot = (4, 1, 0)
          expect(c.followActive, isTrue);
          expect(c.pivotSource, vm.Vector3(4, 0, 1));
          expect(c.sceneBounds.max.x, closeTo(15.0, 1e-9));
          expect(c.userScale, 3.0);

          const ringColor = Color(0x6600E5FF);
          List<Line3D> ringOf(List<Model3D> figures) => _innerFigures(
            figures,
          ).whereType<Line3D>().where((l) => l.color == ringColor).toList();
          Line3D redAxis(List<Model3D> figures) => _innerFigures(
            figures,
          ).whereType<Line3D>().firstWhere((l) => l.color == Colors.red);

          // Standard 5 m: range is zoom + ring only. 0.25 removed the 0.24
          // local-sphere render cull — all 12 display points always render.
          expect(c.followRangeMeters, 5.0);
          expect(
            c.submittedPointCount,
            12,
            reason: 'follow range must not cull/hide any display point',
          );
          expect(c.displayPointCount, 12);
          expect(c.sourcePointCount, 12);
          var figures = c.buildFigures();
          expect(
            ringOf(figures),
            isEmpty,
            reason: 'v0.27: follow ring removed (blue line in first-person)',
          );
          final axis5 = redAxis(figures);
          expect(
            (axis5.b - axis5.a).length,
            closeTo(4.0, 1e-9),
            reason: 'follow axis length = 0.8 × range',
          );
          expect((axis5.a - vm.Vector3(4, 1, 0)).length, closeTo(0.0, 1e-9));
          // Far points (distance > range) are still rendered — point data is
          // never removed because of distance/range.
          expect(
            c.debugBasePoints.any(
              (p) => (p.position - vm.Vector3(4, 1, 0)).length > 5.0,
            ),
            isTrue,
            reason: 'points beyond the 5 m ring must still participate',
          );

          // 室内 1 m: bounds ±3 (1 m radius at 3×), ring radius 1, axis 0.8 m.
          // Range only changes zoom/ring; all 12 points remain rendered.
          c.setFollowRange(ViewerFollowRange.indoor);
          expect(c.followRange, ViewerFollowRange.indoor);
          expect(c.followRangeMeters, 1.0);
          expect(c.sceneBounds.max.x, closeTo(3.0, 1e-9));
          expect(c.pivotSource, vm.Vector3(4, 0, 1));
          expect(c.userScale, 3.0);
          expect(
            c.submittedPointCount,
            12,
            reason: 'indoor 1 m is zoom/ring only — no render cull',
          );
          expect(c.displayPointCount, 12);
          figures = c.buildFigures();
          expect(ringOf(figures), isEmpty);
          expect(
            (redAxis(figures).b - redAxis(figures).a).length,
            closeTo(0.8, 1e-9),
          );

          // 室外 10 m: bounds ±30 (10 m radius at 3×), ring 10 m, axis 8 m,
          // all 12 points (the whole small fake cloud is inside 10 m).
          c.setFollowRange(ViewerFollowRange.outdoor);
          expect(c.followRangeMeters, 10.0);
          expect(c.sceneBounds.max.x, closeTo(30.0, 1e-9));
          expect(c.submittedPointCount, 12);
          expect(c.displayPointCount, 12);
          figures = c.buildFigures();
          expect(ringOf(figures), isEmpty);
          expect(
            (redAxis(figures).b - redAxis(figures).a).length,
            closeTo(8.0, 1e-9),
          );
          expect(
            c.pivotSource,
            vm.Vector3(4, 0, 1),
            reason: 'range change re-applies default camera, pose stays pivot',
          );

          // 坐标轴 off hides ring + axes; all 12 points still render.
          c.setFollowRange(ViewerFollowRange.standard);
          c.setShowAxes(false);
          figures = c.buildFigures();
          expect(ringOf(figures), isEmpty);
          expect(c.submittedPointCount, 12);
          c.setShowAxes(true);

          // 全局 (follow OFF): every active point is rendered again, pivot
          // origin, whole-map bounds, no ring; display/source counts unchanged.
          c.setFollowEnabled(false);
          expect(c.followActive, isFalse);
          expect(c.pivotSource, vm.Vector3.zero());
          expect(c.submittedPointCount, 12);
          expect(c.displayPointCount, 12);
          expect(c.sceneBounds.max.x, closeTo(12.0, 1e-9));
          expect(ringOf(c.buildFigures()), isEmpty);

          // Range choice is stored while follow is off, and applies on ON.
          c.setFollowRange(ViewerFollowRange.indoor);
          expect(c.followActive, isFalse);
          expect(
            c.submittedPointCount,
            12,
            reason: 'global mode always renders the whole cloud',
          );
          c.setFollowEnabled(true);
          expect(c.followActive, isTrue);
          expect(c.pivotSource, vm.Vector3(4, 0, 1));
          expect(c.sceneBounds.max.x, closeTo(3.0, 1e-9));
          expect(
            c.submittedPointCount,
            12,
            reason: 'all active points render again in indoor follow too',
          );
          expect(c.followRange, ViewerFollowRange.indoor);

          // A range change while active keeps the pose as pivot and re-centres.
          c.setFollowRange(ViewerFollowRange.outdoor);
          expect(c.pivotSource, vm.Vector3(4, 0, 1));
          expect(c.submittedPointCount, 12);
          expect(c.sceneBounds.max.x, closeTo(30.0, 1e-9));
        },
      );
    },
  );
  group(
    'PointCloudViewerController — 0.26 first-person camera / dynamic distance colour / Focus',
    () {
      ViewerDevicePose poseAt(
        vm.Vector3 source, {
        vm.Quaternion? q,
        double t = 0,
      }) => ViewerDevicePose(
        position: source,
        orientation: q ?? vm.Quaternion.identity(),
        gravityWorld: vm.Vector3(0, 0, -9.81),
        timestamp: t,
      );

      // Identity attitude + gravity down: device forward (body +X) → viewer +X,
      // up +Y, right = forward × up = +Z. So for an anchor-relative viewer vector
      // q: x_cam = q.z, y_cam = q.y, depth = q.x, and with focal
      // f = 270 / tan(32.5°) ≈ 423.82 px at userScale 3:
      //   screen = (600 + f·x_cam/depth, 270 − f·y_cam/depth).
      //
      // Viewer-space cloud for the projection/near-far tests (converted to PCD
      // source coords for the fake parser):
      List<Point3D> fpCloud() => <vm.Vector3>[
        vm.Vector3(7, 2, 4), // A: depth 7, x_cam 4, y_cam 2 → (842.18, 148.91)
        vm.Vector3(7, 2, -4), // B: mirror of A in screen x
        vm.Vector3(10, 2, 4), // C: farther & nearer the optical axis
        vm.Vector3(
          14,
          4,
          8,
        ), // G: farther along A's exact ray → same pixel as A
        vm.Vector3(-2, 2, 4), // D: behind the camera (clipped)
        vm.Vector3(301, 0, 0), // E: beyond the 300 m far plane (clipped)
        vm.Vector3(
          0.05,
          0,
          0,
        ), // F: nearer than the 0.08 m near plane (clipped)
        vm.Vector3(299, 0, 0), // H: just inside the far plane (visible)
      ].map((v) => Point3D(viewerToSource(v))).toList(growable: false);

      // Viewer-space Focus cloud: f0..f5 are within 1.2 m of f0=(2,0,0), f6 is
      // 1.25 m away (outside the new default radius), f7/f8 are far points.
      List<Point3D> focusCloud() => <vm.Vector3>[
        vm.Vector3(2, 0, 0), // f0: focus centre (depth 2 → screen 600,270)
        vm.Vector3(2.3, 0, 0.6), // f1: 0.67 m from f0
        vm.Vector3(2.0, 0.8, 0), // f2: 0.80 m
        vm.Vector3(1.2, 0, 0.5), // f3: 0.94 m
        vm.Vector3(2.9, 0, 0), // f4: 0.90 m (same pixel as f0, farther)
        vm.Vector3(2.0, 0, -1.19), // f5: 1.19 m (inside)
        vm.Vector3(2.0, 0, 1.25), // f6: 1.25 m (outside 1.2 m)
        vm.Vector3(8, 1, 4), // f7: far
        vm.Vector3(10, -2, -3), // f8: far
      ].map((v) => Point3D(viewerToSource(v))).toList(growable: false);

      test(
        'origin-first-person: camera at world origin with the device attitude, perspective FOV 65° + near/far clipping, all points stay rendered; FOV clamp, zoom, ortho option and 适配 stay first-person',
        () async {
          final c = PointCloudViewerController(
            parser: FakePcdParser(points: fpCloud()),
          );
          addTearDown(c.dispose);
          await c.loadSnapshot('/fake/fp.pcd');
          c.updateViewerSize(const Size(1200, 540));
          expect(c.displayPointCount, 8);
          expect(c.sourcePointCount, 8);
          expect(c.poseCameraActive, isFalse);
          // Free orbit before activation: distance colours use the orbit eye.
          expect(c.cameraWorldPositionViewer, isNot(vm.Vector3.zero()));

          // Identity attitude, gravity down, device last seen at world (0,0,0).
          expect(
            c.activatePostDevicePose(poseAt(vm.Vector3.zero(), t: 0)),
            isTrue,
          );
          expect(c.poseCameraActive, isTrue);
          expect(c.firstPersonActive, isTrue);
          expect(c.firstPersonAtOrigin, isTrue);
          expect(c.firstPersonFollowingDevice, isFalse);
          expect(c.followEnabled, isTrue);
          expect(c.followActive, isFalse);
          expect(c.followPoseSource, isNull);
          expect(c.hasDevicePose, isTrue);
          final fp = c.firstPersonCameraPose!;
          expect(fp.position, vm.Vector3.zero());
          expect(fp.forward.x, closeTo(1, 1e-9));
          expect(fp.up.y, closeTo(1, 1e-9));
          expect(fp.right.z, closeTo(1, 1e-9));
          // The effective camera is the ORIGIN, the pivot is the origin, and the
          // colour camera is the origin too (never a pivot proxy / device pos).
          expect(c.deviceCameraPose!.position, vm.Vector3.zero());
          expect(c.cameraWorldPositionViewer, vm.Vector3.zero());
          expect(c.cameraWorldPositionSource, vm.Vector3.zero());
          expect(c.pivotViewer, vm.Vector3.zero());
          expect(c.pivotSource, vm.Vector3.zero());
          // Whole-map global bounds around the origin — NOT the ±15 live window.
          expect(c.sceneBounds.max.x, closeTo(301.0, 1e-9));
          expect(c.sceneBounds.max.y, closeTo(4.0, 1e-9));
          expect(c.sceneBounds.max.z, closeTo(8.0, 1e-9));
          expect(c.userScale, kViewerDefaultUserScale);
          expect(c.translation, Offset.zero);
          expect(c.perspective, isTrue);
          expect(c.firstPersonPerspectiveActive, isTrue);
          // No live-follow reference ring (followActive is false).
          const ringColor = Color(0x6600E5FF);
          expect(
            _innerFigures(
              c.buildFigures(),
            ).whereType<Line3D>().where((l) => l.color == ringColor),
            isEmpty,
          );
          // All points stay in the data / display / base list even though
          // several are clipped by the frustum (or live in culled chunks).
          // Chunk culling may submit fewer than the 8 display points; the
          // cloud figure still holds all 8 base points.
          expect(c.submittedPointCount, lessThanOrEqualTo(8));
          expect(c.submittedPointCount, greaterThan(0));
          expect(c.visibleChunkPointCount, lessThanOrEqualTo(8));
          expect(c.displayPointCount, 8);
          expect(c.sourcePointCount, 8);
          final cloud = _innerFigures(c.buildFigures()).first;
          expect(cloud, isA<DynamicPointCloud3D>());
          expect((cloud as DynamicPointCloud3D).points, hasLength(8));

          final f = 270 / math.tan(32.5 * math.pi / 180.0);
          expect(c.buildFirstPersonCameraMatrix(), isNotNull);
          expect(c.buildPoseCameraMatrix(), isNotNull);
          // A: q=(7,2,4) → x_cam 4, y_cam 2, depth 7.
          final pA = c.projectToScreen(vm.Vector3(7, 2, 4))!;
          expect(pA.dx, closeTo(600 + f * 4 / 7, 1e-6));
          expect(pA.dy, closeTo(270 - f * 2 / 7, 1e-6));
          // B mirrors A in screen x.
          final pB = c.projectToScreen(vm.Vector3(7, 2, -4))!;
          expect(pB.dx, closeTo(600 - f * 4 / 7, 1e-6));
          expect(pB.dy, closeTo(pA.dy, 1e-6));
          // C is farther and closer to the optical axis: smaller offsets.
          final pC = c.projectToScreen(vm.Vector3(10, 2, 4))!;
          expect(pC.dx, closeTo(600 + f * 4 / 10, 1e-6));
          expect(pC.dy, closeTo(270 - f * 2 / 10, 1e-6));
          expect((pC.dx - 600).abs(), lessThan((pA.dx - 600).abs()));
          // G is twice as far as A on the same ray → the same perspective pixel.
          final pG = c.projectToScreen(vm.Vector3(14, 4, 8))!;
          expect(pG.dx, closeTo(pA.dx, 1e-6));
          expect(pG.dy, closeTo(pA.dy, 1e-6));
          // H (299 m, on the optical axis) is just inside the far plane.
          final pH = c.projectToScreen(vm.Vector3(299, 0, 0))!;
          expect(pH.dx, closeTo(600, 1e-6));
          expect(pH.dy, closeTo(270, 1e-6));
          // Frustum clipping: behind, nearer than near, beyond far, at camera.
          expect(
            c.projectToScreen(vm.Vector3(-2, 2, 4)),
            isNull,
            reason: 'behind the camera is clipped',
          );
          expect(
            c.projectToScreen(vm.Vector3(0.05, 0, 0)),
            isNull,
            reason: 'nearer than the 0.08 m near plane is clipped',
          );
          expect(
            c.projectToScreen(vm.Vector3(301, 0, 0)),
            isNull,
            reason: 'beyond the 300 m far plane is clipped',
          );
          expect(c.projectToScreen(vm.Vector3(0, 0, 0)), isNull);
          // Clipping never removes points from the data or the colour buffer.
          final buffer = c.debugDynamicColorBuffer!;
          expect(buffer, hasLength(8));
          for (final argb in buffer) {
            expect((argb >> 24) & 0xFF, 0xFF);
          }
          // Second-person pivot picking is unavailable while first-person owns
          // the view: a double-tap never moves the pivot.
          c.pickPivotAt(pA);
          expect(c.pivotViewer, vm.Vector3.zero());
          expect(c.debugMessages.where((m) => m.startsWith('旋转中心:')), isEmpty);

          // 适配 in first-person: default zoom, default orbit camera values,
          // pivot = camera anchor (origin), stays first-person.
          c.camera.update(userScale: 2.0, rotationX: 33, rotationY: 210);
          c.resetView();
          expect(c.userScale, kViewerDefaultUserScale);
          expect(c.rotationX, kViewerInitialRotationX);
          expect(c.rotationY, kViewerInitialRotationY);
          expect(c.poseCameraActive, isTrue);
          expect(c.firstPersonAtOrigin, isTrue);
          expect(c.pivotViewer, vm.Vector3.zero());
          expect(c.cameraWorldPositionViewer, vm.Vector3.zero());

          // FOV: 65° default; setFirstPersonFov changes the focal; clamps 35–85.
          expect(c.firstPersonFovDegrees, 65.0);
          c.setFirstPersonFov(80);
          expect(c.firstPersonFovDegrees, 80.0);
          final f80 = 270 / math.tan(40 * math.pi / 180.0);
          final pA80 = c.projectToScreen(vm.Vector3(7, 2, 4))!;
          expect(pA80.dx, closeTo(600 + f80 * 4 / 7, 1e-6));
          expect(pA80.dy, closeTo(270 - f80 * 2 / 7, 1e-6));
          expect((pA80.dx - 600).abs(), lessThan((pA.dx - 600).abs()));
          c.setFirstPersonFov(10);
          expect(c.firstPersonFovDegrees, 35.0);
          c.setFirstPersonFov(200);
          expect(c.firstPersonFovDegrees, 85.0);
          c.setFirstPersonFov(double.nan);
          expect(
            c.firstPersonFovDegrees,
            85.0,
            reason: 'non-finite FOV ignored',
          );
          c.setFirstPersonConfig(const ViewerFirstPersonConfig());
          expect(c.firstPersonFovDegrees, 65.0);

          // Custom near/far planes drive the picking clip as well.
          c.setFirstPersonConfig(
            const ViewerFirstPersonConfig(nearMeters: 0.5, farMeters: 50),
          );
          expect(c.projectToScreen(vm.Vector3(0.05, 0, 0)), isNull);
          expect(c.projectToScreen(vm.Vector3(10, 2, 4)), isNotNull);
          expect(c.projectToScreen(vm.Vector3(299, 0, 0)), isNull);
          c.setFirstPersonConfig(const ViewerFirstPersonConfig());

          // Pinch zoom scales the focal: 2× userScale doubles the screen offset.
          c.camera.update(userScale: 6.0);
          final zoomed = c.projectToScreen(vm.Vector3(7, 2, 4))!;
          expect(zoomed.dx, closeTo(600 + f * 4 / 7 * 2, 1e-6));
          expect(zoomed.dy, closeTo(270 - f * 2 / 7 * 2, 1e-6));
          c.resetView();

          // 透视投影 off in first-person: orthographic first-person with the
          // SAME focal framing and no perspective divide; near/far still clip.
          c.setPerspective(false);
          expect(c.perspective, isFalse);
          expect(c.firstPersonPerspectiveActive, isFalse);
          expect(c.poseCameraActive, isTrue);
          expect(c.firstPersonAtOrigin, isTrue);
          // Orthographic first-person uses f / 5 m reference depth as
          // pixels-per-metre, so a point at 5 m looks the same size in both
          // projections (no 5× zoom jump when toggling 透视→正交).
          expect(kViewerFirstPersonOrthoReferenceDepthMeters, 5.0);
          final of = f / kViewerFirstPersonOrthoReferenceDepthMeters;
          final pOrthoA = c.projectToScreen(vm.Vector3(7, 2, 4))!;
          expect(pOrthoA.dx, closeTo(600 + of * 4, 1e-6));
          expect(pOrthoA.dy, closeTo(270 - of * 2, 1e-6));
          // At the 5 m reference depth the screen offset matches perspective.
          final pPerspAt5 = c.projectToScreen(vm.Vector3(5, 2, 4))!;
          expect(pOrthoA.dx, closeTo(pPerspAt5.dx, 1e-6));
          expect(pOrthoA.dy, closeTo(pPerspAt5.dy, 1e-6));
          final pOrthoC = c.projectToScreen(vm.Vector3(10, 2, 4))!;
          expect(
            pOrthoC.dx,
            closeTo(pOrthoA.dx, 1e-9),
            reason: 'orthographic: depth no longer changes screen position',
          );
          expect(pOrthoC.dy, closeTo(pOrthoA.dy, 1e-9));
          expect(c.projectToScreen(vm.Vector3(-2, 2, 4)), isNull);
          expect(c.projectToScreen(vm.Vector3(0.05, 0, 0)), isNull);
          expect(c.projectToScreen(vm.Vector3(301, 0, 0)), isNull);
          c.setPerspective(true);
          expect(c.perspective, isTrue);

          // First-person and free orbit remember their own projection toggle.
          c.setPerspective(false); // first-person preference: ortho
          c.setFollowEnabled(false); // free orbit: its own default is ortho
          expect(c.poseCameraActive, isFalse);
          expect(c.perspective, isFalse);
          c.setPerspective(true); // orbit preference: perspective
          expect(c.perspective, isTrue);
          c.setFollowEnabled(true); // live source is null → origin-first-person
          expect(c.firstPersonAtOrigin, isTrue);
          expect(
            c.perspective,
            isFalse,
            reason: 'first-person remembers its own toggle',
          );
          expect(c.firstPersonPerspectiveActive, isFalse);
          expect(c.cameraWorldPositionViewer, vm.Vector3.zero());
        },
      );

      test(
        'live first-person follows the device position: C = device pos, rotation-only updates keep C and the distance buffer, movement updates both; 适配 stays live; legacy pose is ignored; free toggle keeps the pose',
        () async {
          final c = PointCloudViewerController(parser: FakePcdParser());
          addTearDown(c.dispose);
          await c.loadSnapshot('/fake/a.pcd');
          c.updateViewerSize(const Size(1200, 540));
          c.setFollowEnabled(true);
          // Identity attitude + gravity down: forward +X, up +Y, right +Z.
          // Device source (4,0,1) → viewer camera position (4,1,0).
          c.updateDevicePose(poseAt(vm.Vector3(4, 0, 1), t: 0));
          expect(c.poseCameraActive, isTrue);
          expect(c.firstPersonActive, isTrue);
          expect(c.firstPersonFollowingDevice, isTrue);
          expect(c.firstPersonAtOrigin, isFalse);
          expect(c.followActive, isTrue);
          expect(c.followEnabled, isTrue);
          final fp = c.firstPersonCameraPose!;
          expect(fp.position.x, closeTo(4, 1e-6));
          expect(fp.position.y, closeTo(1, 1e-6));
          expect(fp.position.z, closeTo(0, 1e-6));
          expect(c.deviceCameraPose!.position.x, closeTo(4, 1e-6));
          expect(c.deviceCameraPose!.position.y, closeTo(1, 1e-6));
          // Distance-colour camera = actual device position in viewer AND source.
          expect(c.cameraWorldPositionViewer.x, closeTo(4, 1e-6));
          expect(c.cameraWorldPositionViewer.y, closeTo(1, 1e-6));
          expect(c.cameraWorldPositionViewer.z, closeTo(0, 1e-6));
          expect(c.cameraWorldPositionSource.x, closeTo(4, 1e-6));
          expect(c.cameraWorldPositionSource.y, closeTo(0, 1e-6));
          expect(c.cameraWorldPositionSource.z, closeTo(1, 1e-6));
          // Pivot = device position (live follow active), local ±15 window.
          expect(c.pivotViewer.x, closeTo(4, 1e-6));
          expect(c.pivotViewer.y, closeTo(1, 1e-6));
          expect(c.pivotSource.x, closeTo(4, 1e-6));
          expect(c.followPoseSource!.x, closeTo(4, 1e-6));
          expect(c.sceneBounds.max.x, closeTo(15.0, 1e-9));
          expect(c.userScale, kViewerDefaultUserScale);
          expect(c.translation, Offset.zero);
          expect(c.perspective, isTrue);
          expect(c.firstPersonPerspectiveActive, isTrue);

          // Snap the dynamic P10/P90 anchors to the camera at (4,1,0): the
          // default cloud distances are 0.50 m (index 3) … 8.73 m (index 11).
          _resetDistanceAnchors(c);
          var buffer = c.debugDynamicColorBuffer!;
          expect(buffer, hasLength(12));
          for (final argb in buffer) {
            expect((argb >> 24) & 0xFF, 0xFF);
          }
          // Near end (index 3, 0.5 m): vivid yellow; far end (index 11, 8.73 m):
          // opaque light blue — never grey/dark/transparent.
          expect(_u32(buffer[3]), CameraDistanceColors.nearArgb);
          expect(_u32(buffer[11]), CameraDistanceColors.farArgb);
          final near = _u32(buffer[3]);
          expect((near >> 16) & 0xFF, greaterThan(240));
          expect((near >> 8) & 0xFF, greaterThan(210));
          expect(near & 0xFF, lessThan(20));
          final far = _u32(buffer[11]);
          expect(far & 0xFF, 0xFF);
          expect((far >> 16) & 0xFF, greaterThan(140));
          expect((far >> 8) & 0xFF, greaterThan((far >> 16) & 0xFF));
          // Index 7 (4.27 m, t≈0.495): saturated blue in the middle of the ramp.
          final mid = _u32(buffer[7]);
          expect((mid >> 16) & 0xFF, lessThan(70));
          expect((mid >> 8) & 0xFF, inInclusiveRange(90, 130));
          expect(mid & 0xFF, 0xFF);
          final firstBuffer = Int32List.fromList(buffer);
          final firstForward = vm.Vector3.copy(fp.forward);

          // Rotation-only update: the camera turns (yaw +90°) at the SAME
          // position → C, pivot and the distance buffer stay identical.
          final qYaw90 = vm.Quaternion.axisAngle(
            vm.Vector3(0, 0, 1),
            math.pi / 2,
          );
          c.updateDevicePose(poseAt(vm.Vector3(4, 0, 1), q: qYaw90, t: 0.2));
          final turned = c.firstPersonCameraPose!;
          expect(
            (turned.forward - firstForward).length,
            greaterThan(0.05),
            reason: 'the device attitude changed the camera heading',
          );
          expect(turned.position.x, closeTo(4, 1e-6));
          expect(turned.position.y, closeTo(1, 1e-6));
          expect(turned.position.z, closeTo(0, 1e-6));
          expect(c.cameraWorldPositionViewer.x, closeTo(4, 1e-6));
          expect(c.cameraWorldPositionViewer.y, closeTo(1, 1e-6));
          expect(turned.position, c.deviceCameraPose!.position);
          expect(c.pivotViewer.x, closeTo(4, 1e-6));
          expect(c.firstPersonFollowingDevice, isTrue);
          expect(
            c.debugDynamicColorBuffer,
            equals(firstBuffer),
            reason: 'camera rotation must not change distances or colours',
          );

          // Move the device to source (10,0,1) → viewer (10,1,0); >3 m jump so
          // the smoothed position snaps. C and the colours move with the device.
          for (var i = 1; i <= 8; i++) {
            c.updateDevicePose(poseAt(vm.Vector3(10, 0, 1), t: 0.2 + i * 0.1));
          }
          final moved = c.firstPersonCameraPose!;
          expect(moved.position.x, closeTo(10, 1e-6));
          expect(moved.position.y, closeTo(1, 1e-6));
          expect(moved.position.z, closeTo(0, 1e-6));
          expect(c.deviceCameraPose!.position.x, closeTo(10, 1e-6));
          expect(c.cameraWorldPositionViewer.x, closeTo(10, 1e-6));
          expect(c.cameraWorldPositionSource.x, closeTo(10, 1e-6));
          expect(c.cameraWorldPositionSource.z, closeTo(1, 1e-6));
          expect(c.pivotViewer.x, closeTo(10, 1e-6));
          expect(c.pivotSource.x, closeTo(10, 1e-6));
          expect(c.followPoseSource!.x, closeTo(10, 1e-6));
          expect(c.sceneBounds.max.x, closeTo(15.0, 1e-9));
          buffer = c.debugDynamicColorBuffer!;
          expect(buffer, hasLength(12));
          expect(
            buffer,
            isNot(equals(firstBuffer)),
            reason: 'moving the camera changes the camera→point distances',
          );
          // Roles invert: index 8 (2.24 m) is now the near end, index 0 (9.22 m)
          // the far end. The ramp stays yellow→blue→light blue.
          expect(_u32(buffer[8]), CameraDistanceColors.nearArgb);
          expect(_u32(buffer[0]), CameraDistanceColors.farArgb);
          expect(
            (_u32(buffer[0]) >> 16) & 0xFF,
            greaterThan((_u32(firstBuffer[0]) >> 16) & 0xFF),
            reason: 'the formerly blue point becomes lighter (farther)',
          );
          expect(
            _u32(buffer[8]) & 0xFF,
            lessThan(_u32(firstBuffer[8]) & 0xFF),
            reason: 'the formerly blue point becomes yellow (nearer)',
          );

          // Snap the anchors precisely to the (10,1,0) distribution for the
          // remaining equality checks (the EMA above was still converging).
          _resetDistanceAnchors(c);
          buffer = c.debugDynamicColorBuffer!;
          expect(_u32(buffer[8]), CameraDistanceColors.nearArgb);
          expect(_u32(buffer[0]), CameraDistanceColors.farArgb);

          // Legacy position-only updates must not override first-person.
          c.updateLivePose(vm.Vector3(99, 99, 99));
          expect(c.poseCameraActive, isTrue);
          expect(c.firstPersonFollowingDevice, isTrue);
          expect(c.followPoseSource!.x, closeTo(10, 1e-6));
          expect(c.pivotViewer.x, closeTo(10, 1e-6));
          expect(c.cameraWorldPositionViewer.x, closeTo(10, 1e-6));
          expect(c.debugDynamicColorBuffer, equals(buffer));

          // 适配 in live first-person: default zoom/orbit values, stays
          // first-person at the current device anchor, colours unchanged.
          c.camera.update(userScale: 2.0, rotationX: 40, rotationY: 70);
          c.resetView();
          expect(c.userScale, kViewerDefaultUserScale);
          expect(c.rotationX, kViewerInitialRotationX);
          expect(c.rotationY, kViewerInitialRotationY);
          expect(c.firstPersonFollowingDevice, isTrue);
          expect(c.cameraWorldPositionViewer.x, closeTo(10, 1e-6));
          expect(c.pivotViewer.x, closeTo(10, 1e-6));
          expect(c.sceneBounds.max.x, closeTo(15.0, 1e-9));
          expect(c.debugDynamicColorBuffer, equals(buffer));

          // Follow OFF → free global orbit (default camera, pivot origin, global
          // bounds, orbit perspective); the device pose is kept. Distance
          // colours now use the real orbit eye, never the pivot.
          c.setFollowEnabled(false);
          expect(c.firstPersonActive, isFalse);
          expect(c.firstPersonAtOrigin, isFalse);
          expect(c.firstPersonFollowingDevice, isFalse);
          expect(c.hasDevicePose, isTrue);
          expect(c.followActive, isFalse);
          expect(c.pivotViewer, vm.Vector3.zero());
          expect(c.sceneBounds.max.x, closeTo(12.0, 1e-9));
          expect(c.perspective, isFalse);
          expect(c.userScale, kViewerDefaultUserScale);
          expect(c.translation, Offset.zero);
          expect(c.deviceCameraPose!.position.x, closeTo(10, 1e-6));
          expect(
            (c.cameraWorldPositionViewer - c.deviceCameraPose!.position).length,
            greaterThan(0.5),
            reason:
                'free orbit colours come from the orbit eye, not the device',
          );
          expect(c.debugDynamicColorBuffer, isNotNull);
          expect(c.debugDynamicColorBuffer, hasLength(12));
          expect(c.submittedPointCount, 12);

          // Follow ON again → live device-follow first-person at the latest pose.
          c.setFollowEnabled(true);
          expect(c.poseCameraActive, isTrue);
          expect(c.firstPersonFollowingDevice, isTrue);
          expect(c.firstPersonAtOrigin, isFalse);
          expect(c.followActive, isTrue);
          expect(c.pivotViewer.x, closeTo(10, 1e-6));
          expect(c.cameraWorldPositionViewer.x, closeTo(10, 1e-6));
          expect(c.sceneBounds.max.x, closeTo(15.0, 1e-9));
          expect(c.userScale, kViewerDefaultUserScale);
          expect(c.translation, Offset.zero);
          expect(c.perspective, isTrue);

          // resetDevicePose drops pose + follow → original global free orbit.
          c.resetDevicePose();
          expect(c.hasDevicePose, isFalse);
          expect(c.followEnabled, isFalse);
          expect(c.poseCameraActive, isFalse);
          expect(c.firstPersonActive, isFalse);
          expect(c.followActive, isFalse);
          expect(c.followPoseSource, isNull);
          expect(c.pivotViewer, vm.Vector3.zero());
          expect(c.sceneBounds.max.x, closeTo(12.0, 1e-9));
          expect(c.perspective, isFalse);
          expect(c.userScale, kViewerDefaultUserScale);
          expect(c.rotationX, kViewerInitialRotationX);
        },
      );

      test(
        'post origin-first-person: C=(0,0,0) and pivot origin even though deviceCameraPose keeps the last device position; orientation-only pose updates keep C and the colours; moving device pose stays pinned; OFF/ON returns to origin; resetDevicePose drops the pose',
        () async {
          final c = PointCloudViewerController(parser: FakePcdParser());
          addTearDown(c.dispose);
          await c.loadSnapshot('/fake/a.pcd');
          c.updateViewerSize(const Size(1200, 540));
          final qYaw90 = vm.Quaternion.axisAngle(
            vm.Vector3(0, 0, 1),
            math.pi / 2,
          );

          // Old recordings / invalid samples (no attitude, or no gravity) cannot
          // form a first-person pose: activatePostDevicePose returns false and
          // leaves the original free-orbit view untouched.
          expect(
            c.activatePostDevicePose(
              ViewerDevicePose(
                position: vm.Vector3(4, 0, 1),
                orientation: null,
                gravityWorld: vm.Vector3(0, 0, -9.81),
                timestamp: 1,
              ),
            ),
            isFalse,
            reason: 'old sidecar without attitude → no pose camera',
          );
          expect(
            c.activatePostDevicePose(
              ViewerDevicePose(
                position: vm.Vector3(4, 0, 1),
                orientation: vm.Quaternion.identity(),
                gravityWorld: null,
                timestamp: 1,
              ),
            ),
            isFalse,
            reason: 'old sidecar without world gravity → no pose camera',
          );
          expect(c.poseCameraActive, isFalse);
          expect(c.firstPersonActive, isFalse);
          expect(c.hasDevicePose, isFalse);
          expect(c.followEnabled, isFalse);
          expect(c.followActive, isFalse);
          expect(c.followPoseSource, isNull);
          expect(c.pivotViewer, vm.Vector3.zero());
          expect(c.sceneBounds.max.x, closeTo(12.0, 1e-9));
          expect(c.perspective, isFalse);
          expect(c.rotationY, kViewerInitialRotationY);
          expect(c.cameraWorldPositionViewer, isNot(vm.Vector3.zero()));

          // Last recorded device pose: world (4,0,1) → viewer (4,1,0), facing −Z.
          expect(
            c.activatePostDevicePose(
              poseAt(vm.Vector3(4, 0, 1), q: qYaw90, t: 1),
            ),
            isTrue,
          );
          expect(c.poseCameraActive, isTrue);
          expect(c.firstPersonActive, isTrue);
          expect(c.firstPersonAtOrigin, isTrue);
          expect(c.firstPersonFollowingDevice, isFalse);
          expect(c.followEnabled, isTrue);
          expect(c.followActive, isFalse);
          expect(c.followPoseSource, isNull);
          expect(c.hasDevicePose, isTrue);
          // The actual last device position is retained on deviceCameraPose...
          expect(c.deviceCameraPose!.position.x, closeTo(4, 1e-6));
          expect(c.deviceCameraPose!.position.y, closeTo(1, 1e-6));
          expect(c.deviceCameraPose!.position.z, closeTo(0, 1e-6));
          expect(c.deviceCameraPose!.forward.z, closeTo(-1, 1e-6));
          // ...but the effective camera is the world origin with that attitude.
          final fp = c.firstPersonCameraPose!;
          expect(fp.position, vm.Vector3.zero());
          expect(fp.forward.z, closeTo(-1, 1e-6));
          expect(c.cameraWorldPositionViewer, vm.Vector3.zero());
          expect(c.cameraWorldPositionSource, vm.Vector3.zero());
          expect(c.pivotViewer, vm.Vector3.zero());
          expect(c.pivotSource, vm.Vector3.zero());
          // Whole-map global bounds around the origin, NOT the ±15 live window.
          expect(c.sceneBounds.max.x, closeTo(12.0, 1e-9));
          expect(c.sceneBounds.max.x, lessThan(15.0));
          expect(c.userScale, kViewerDefaultUserScale);
          expect(c.translation, Offset.zero);
          expect(c.perspective, isTrue);
          // Ring hidden: the post camera is NOT following a live position.
          const ringColor = Color(0x6600E5FF);
          expect(
            _innerFigures(
              c.buildFigures(),
            ).whereType<Line3D>().where((l) => l.color == ringColor),
            isEmpty,
          );
          // The pose faces −Z while the default cloud lies on the z≈0 plane
          // behind/at the camera: AABB culling may submit 0 points, but all 12
          // display points remain in the data/base list & colour buffer.
          expect(c.displayPointCount, 12);
          expect(c.submittedPointCount, lessThanOrEqualTo(12));
          expect(c.visibleChunkPointCount, lessThanOrEqualTo(12));

          // Snap the anchors to C = origin. Distances: 1.41 m (index 0) …
          // 12.82 m (index 11) → near yellow, far light blue.
          _resetDistanceAnchors(c);
          final originBuffer = Int32List.fromList(c.debugDynamicColorBuffer!);
          expect(originBuffer, hasLength(12));
          for (final argb in originBuffer) {
            expect((argb >> 24) & 0xFF, 0xFF);
          }
          expect(_u32(originBuffer[0]), CameraDistanceColors.nearArgb);
          expect(_u32(originBuffer[11]), CameraDistanceColors.farArgb);
          // If the colour camera were the retained device position (4,1,0),
          // index 0 would be 3.61 m away (t≈0.39, blue) instead of near-yellow.
          final fromDevice = CameraDistanceColors.at(
            (3.606 - 1.0) / (7.616 - 1.0),
          );
          expect(
            _u32(originBuffer[0]),
            isNot(fromDevice),
            reason: 'C is the world origin, not the retained device position',
          );

          // Orientation-only update (same device position, new attitude):
          // the heading turns but C / pivot / colours stay at the origin.
          final beforeForward = vm.Vector3.copy(fp.forward);
          c.updateDevicePose(poseAt(vm.Vector3(4, 0, 1), t: 2));
          final turned = c.firstPersonCameraPose!;
          expect(
            (turned.forward - beforeForward).length,
            greaterThan(0.05),
            reason: 'the attitude change turns the origin-first-person camera',
          );
          expect(turned.position, vm.Vector3.zero());
          expect(c.cameraWorldPositionViewer, vm.Vector3.zero());
          expect(c.pivotViewer, vm.Vector3.zero());
          expect(c.firstPersonAtOrigin, isTrue);
          expect(c.firstPersonFollowingDevice, isFalse);
          expect(c.followPoseSource, isNull);
          expect(
            c.debugDynamicColorBuffer,
            equals(originBuffer),
            reason: 'rotation-only updates must not change C or distances',
          );

          // Moving the device pose (4 → 8 m) keeps the post camera pinned at
          // the origin: origin-first-person has no live position source.
          c.updateDevicePose(poseAt(vm.Vector3(8, 0, 1), t: 3));
          expect(c.deviceCameraPose!.position.x, closeTo(8, 1e-6));
          expect(c.deviceCameraPose!.position.y, closeTo(1, 1e-6));
          expect(c.cameraWorldPositionViewer, vm.Vector3.zero());
          expect(c.cameraWorldPositionSource, vm.Vector3.zero());
          expect(c.pivotViewer, vm.Vector3.zero());
          expect(c.firstPersonAtOrigin, isTrue);
          expect(c.firstPersonFollowingDevice, isFalse);
          expect(c.followPoseSource, isNull);
          expect(
            c.debugDynamicColorBuffer,
            equals(originBuffer),
            reason:
                'post origin-first-person stays at the origin as the device moves',
          );

          // Legacy position-only follow is ignored while first-person is active.
          c.updateLivePose(vm.Vector3(99, 99, 99));
          expect(c.poseCameraActive, isTrue);
          expect(c.firstPersonAtOrigin, isTrue);
          expect(c.followPoseSource, isNull);
          expect(c.pivotViewer, vm.Vector3.zero());
          expect(c.cameraWorldPositionViewer, vm.Vector3.zero());
          expect(c.debugDynamicColorBuffer, equals(originBuffer));

          // 适配 stays origin-first-person: default zoom, origin pivot, colours.
          c.camera.update(userScale: 2.0, rotationX: 35, rotationY: 80);
          c.resetView();
          expect(c.userScale, kViewerDefaultUserScale);
          expect(c.rotationX, kViewerInitialRotationX);
          expect(c.rotationY, kViewerInitialRotationY);
          expect(c.firstPersonAtOrigin, isTrue);
          expect(c.cameraWorldPositionViewer, vm.Vector3.zero());
          expect(c.pivotViewer, vm.Vector3.zero());
          expect(c.sceneBounds.max.x, closeTo(12.0, 1e-9));
          expect(c.debugDynamicColorBuffer, equals(originBuffer));

          // Follow OFF → free global orbit; the pose (actual device position 8)
          // is kept for returning.
          c.setFollowEnabled(false);
          expect(c.poseCameraActive, isFalse);
          expect(c.firstPersonAtOrigin, isFalse);
          expect(c.hasDevicePose, isTrue);
          expect(c.followEnabled, isFalse);
          expect(c.pivotViewer, vm.Vector3.zero());
          expect(c.sceneBounds.max.x, closeTo(12.0, 1e-9));
          expect(c.perspective, isFalse);
          expect(c.userScale, kViewerDefaultUserScale);
          expect(c.rotationY, kViewerInitialRotationY);
          expect(c.deviceCameraPose!.position.x, closeTo(8, 1e-6));
          expect(c.cameraWorldPositionViewer, isNot(vm.Vector3.zero()));
          expect(c.cameraWorldPositionViewer, isNot(c.pivotViewer));
          expect(c.debugDynamicColorBuffer, isNotNull);
          expect(c.debugDynamicColorBuffer, hasLength(12));

          // Follow ON again → back to ORIGIN-first-person (not the device at x=8).
          c.setFollowEnabled(true);
          expect(c.poseCameraActive, isTrue);
          expect(c.firstPersonAtOrigin, isTrue);
          expect(c.firstPersonFollowingDevice, isFalse);
          expect(c.cameraWorldPositionViewer, vm.Vector3.zero());
          expect(c.cameraWorldPositionSource, vm.Vector3.zero());
          expect(c.pivotViewer, vm.Vector3.zero());
          expect(c.sceneBounds.max.x, closeTo(12.0, 1e-9));
          expect(c.userScale, kViewerDefaultUserScale);
          expect(c.translation, Offset.zero);
          expect(c.perspective, isTrue);
          expect(c.deviceCameraPose!.position.x, closeTo(8, 1e-6));

          // resetDevicePose drops pose + follow → original global free orbit.
          c.resetDevicePose();
          expect(c.hasDevicePose, isFalse);
          expect(c.followEnabled, isFalse);
          expect(c.poseCameraActive, isFalse);
          expect(c.firstPersonActive, isFalse);
          expect(c.firstPersonAtOrigin, isFalse);
          expect(c.firstPersonFollowingDevice, isFalse);
          expect(c.followPoseSource, isNull);
          expect(c.pivotViewer, vm.Vector3.zero());
          expect(c.sceneBounds.max.x, closeTo(12.0, 1e-9));
          expect(c.perspective, isFalse);
          expect(c.userScale, kViewerDefaultUserScale);
        },
      );

      test(
        'manual drag from live first-person hands off to free orbit at the camera anchor (device position), keeps the pose for returning; origin-first-person hands off at the origin; legacy position-follow is untouched',
        () async {
          // ---- live device-follow part ------------------------------------
          final c = PointCloudViewerController(parser: FakePcdParser());
          addTearDown(c.dispose);
          final reported = <bool>[];
          c.onFollowEnabledChanged = reported.add;
          await c.loadSnapshot('/fake/a.pcd');
          c.updateViewerSize(const Size(1200, 540));
          c.setFollowEnabled(true);
          c.updateDevicePose(poseAt(vm.Vector3(4, 0, 1), t: 0));
          final beforeForward = vm.Vector3.copy(
            c.firstPersonCameraPose!.forward,
          );
          expect(c.firstPersonFollowingDevice, isTrue);
          expect(c.pivotViewer.x, closeTo(4, 1e-6));

          // Single-finger drag → exits first-person & hands off to orbit camera.
          c.onScaleStart(
            ScaleStartDetails(
              focalPoint: const Offset(300, 270),
              localFocalPoint: const Offset(300, 270),
              pointerCount: 1,
            ),
          );
          // Zero-delta update exits follow & hands off without also rotating;
          // (a real drag additionally rotates the new orbit view by its delta).
          c.onScaleUpdate(
            ScaleUpdateDetails(
              focalPoint: const Offset(300, 270),
              localFocalPoint: const Offset(300, 270),
              scale: 1.0,
              pointerCount: 1,
            ),
          );
          expect(c.followEnabled, isFalse);
          expect(c.poseCameraActive, isFalse);
          expect(c.firstPersonActive, isFalse);
          expect(
            c.hasDevicePose,
            isTrue,
            reason: 'pose is remembered for 回到第一人称',
          );
          expect(reported, <bool>[false]);
          // Orbit pivot = the camera anchor (live: current device position).
          expect(c.pivotViewer.x, closeTo(4, 1e-6));
          expect(c.pivotViewer.y, closeTo(1, 1e-6));
          expect(c.pivotViewer.z, closeTo(0, 1e-6));
          expect(c.followPoseSource!.x, closeTo(4, 1e-6));
          // Same viewing direction via the Euler handoff.
          final orbitForward = ViewerPoseTracker.orbitViewForward(
            rotationXDeg: c.rotationX,
            rotationYDeg: c.rotationY,
            rotationZDeg: c.rotationZ,
          );
          expect((orbitForward - beforeForward).length, lessThan(2e-3));
          // Default orbit zoom/translation; orbit projection default (ortho);
          // whole-map bounds around the anchor (NOT the ±15 follow window).
          expect(c.userScale, kViewerDefaultUserScale);
          expect(c.translation, Offset.zero);
          expect(c.perspective, isFalse);
          expect(c.sceneBounds.max.x, closeTo(8.0, 1e-9));
          expect(c.submittedPointCount, 12);
          // Distance colours now come from the free-orbit eye, never the pivot.
          expect(c.cameraWorldPositionViewer, isNot(c.pivotViewer));
          expect(c.debugDynamicColorBuffer, isNotNull);
          expect(c.debugDynamicColorBuffer, hasLength(12));
          c.onScaleEnd(ScaleEndDetails());
          await _flush();

          // Explicit ON returns to live device-follow first-person.
          c.setFollowEnabled(true);
          expect(c.poseCameraActive, isTrue);
          expect(c.firstPersonFollowingDevice, isTrue);
          expect(c.firstPersonAtOrigin, isFalse);
          expect(c.cameraWorldPositionViewer.x, closeTo(4, 1e-6));
          expect(c.pivotViewer.x, closeTo(4, 1e-6));
          expect(c.userScale, kViewerDefaultUserScale);
          expect(c.translation, Offset.zero);
          expect(c.sceneBounds.max.x, closeTo(15.0, 1e-9));

          // ---- post origin-first-person part ------------------------------
          final p = PointCloudViewerController(parser: FakePcdParser());
          addTearDown(p.dispose);
          final reportedPost = <bool>[];
          p.onFollowEnabledChanged = reportedPost.add;
          await p.loadSnapshot('/fake/a.pcd');
          p.updateViewerSize(const Size(1200, 540));
          // Last device pose at world (4,0,1), identity attitude (forward +X).
          expect(
            p.activatePostDevicePose(poseAt(vm.Vector3(4, 0, 1), t: 1)),
            isTrue,
          );
          final postForward = vm.Vector3.copy(p.firstPersonCameraPose!.forward);
          expect(p.firstPersonAtOrigin, isTrue);
          p.onScaleStart(
            ScaleStartDetails(
              focalPoint: const Offset(300, 270),
              localFocalPoint: const Offset(300, 270),
              pointerCount: 1,
            ),
          );
          p.onScaleUpdate(
            ScaleUpdateDetails(
              focalPoint: const Offset(300, 270),
              localFocalPoint: const Offset(300, 270),
              scale: 1.0,
              pointerCount: 1,
            ),
          );
          expect(p.followEnabled, isFalse);
          expect(p.poseCameraActive, isFalse);
          expect(reportedPost, <bool>[false]);
          // Anchor was the ORIGIN, so the orbit pivot is the origin — not the
          // device position (4,1,0) that deviceCameraPose still holds.
          expect(p.pivotViewer, vm.Vector3.zero());
          expect(p.followPoseSource, isNull);
          expect(p.hasDevicePose, isTrue);
          expect(p.deviceCameraPose!.position.x, closeTo(4, 1e-6));
          final postOrbitForward = ViewerPoseTracker.orbitViewForward(
            rotationXDeg: p.rotationX,
            rotationYDeg: p.rotationY,
            rotationZDeg: p.rotationZ,
          );
          expect((postOrbitForward - postForward).length, lessThan(2e-3));
          expect(p.userScale, kViewerDefaultUserScale);
          expect(p.translation, Offset.zero);
          expect(p.perspective, isFalse);
          expect(p.sceneBounds.max.x, closeTo(12.0, 1e-9));
          expect(p.submittedPointCount, 12);
          p.onScaleEnd(ScaleEndDetails());
          await _flush();

          // Returning restores origin-first-person, not the device position.
          p.setFollowEnabled(true);
          expect(p.poseCameraActive, isTrue);
          expect(p.firstPersonAtOrigin, isTrue);
          expect(p.firstPersonFollowingDevice, isFalse);
          expect(p.cameraWorldPositionViewer, vm.Vector3.zero());
          expect(p.pivotViewer, vm.Vector3.zero());
          expect(p.userScale, kViewerDefaultUserScale);
          expect(p.translation, Offset.zero);
          expect(p.sceneBounds.max.x, closeTo(12.0, 1e-9));
        },
      );

      test(
        'Focus in first-person perspective: tap-picked 1.2 m cyan highlight, non-focused distance colours dimmed with hue retained, all points rendered and anchors unchanged; re-pick/radius/clear/exit; Focus over static height colours uses the buffer',
        () async {
          final c = PointCloudViewerController(
            parser: FakePcdParser(points: focusCloud()),
          );
          addTearDown(c.dispose);
          await c.loadSnapshot('/fake/focus.pcd');
          c.updateViewerSize(const Size(1200, 540));
          expect(c.displayPointCount, 9);
          expect(c.sourcePointCount, 9);
          // Origin-first-person looking along +X from the world origin.
          expect(
            c.activatePostDevicePose(poseAt(vm.Vector3.zero(), t: 0)),
            isTrue,
          );
          expect(c.firstPersonAtOrigin, isTrue);
          _resetDistanceAnchors(c);
          final base = Int32List.fromList(c.debugDynamicColorBuffer!);
          expect(base, hasLength(9));
          // Anchors: P10 = 2.0 m (f0), P90 = 9.0 m (f7): f8 is far light blue.
          expect(_u32(base[8]), CameraDistanceColors.farArgb);
          expect(_u32(base[0]), CameraDistanceColors.nearArgb);

          expect(c.focusModeEnabled, isFalse);
          expect(c.focusHasSelection, isFalse);
          expect(c.focusState.radiusMeters, 1.2);
          c.setFocusMode(true);
          expect(c.focusModeEnabled, isTrue);
          expect(c.focusHasSelection, isFalse);
          expect(c.submittedPointCount, 9);
          expect(c.focusState.selectedCount, 0);

          // Tap the projected f0 at (600,270). f4 shares that pixel at a
          // greater depth → the nearer f0 wins the tie.
          final f = 270 / math.tan(32.5 * math.pi / 180.0);
          const tap = Offset(600, 270);
          expect(c.projectToScreen(vm.Vector3(2, 0, 0)), tap);
          expect(c.focusAt(tap), isTrue);
          expect(c.focusHasSelection, isTrue);
          expect(c.focusState.centerViewer!.x, closeTo(2, 1e-6));
          expect(c.focusState.centerViewer!.y, closeTo(0, 1e-6));
          expect(c.focusState.centerViewer!.z, closeTo(0, 1e-6));
          expect(c.focusState.radiusMeters, kViewerFocusDefaultRadiusMeters);
          expect(kViewerFocusDefaultRadiusMeters, 1.2);
          // f0..f5 are inside the 1.2 m sphere; f6 (1.25 m) and f7/f8 are not.
          expect(c.focusState.selectedCount, 6);
          // Focus is independent from the polygon-selection filter.
          expect(c.hasSelection, isFalse);
          expect(c.selectedCount, 0);
          expect(c.submittedPointCount, 9);
          expect(c.displayPointCount, 9);
          expect(c.sourcePointCount, 9);

          final buf = c.debugDynamicColorBuffer!;
          expect(buf, hasLength(9));
          for (final argb in buf) {
            expect((argb >> 24) & 0xFF, 0xFF);
          }
          for (var i = 0; i < 6; i++) {
            expect(
              _u32(buf[i]),
              FocusColorModulator.highlightArgb,
              reason: 'focused point $i is exactly the vivid cyan highlight',
            );
          }
          expect(_u32(buf[0]), 0xFF45F2FF);
          for (var i = 6; i < 9; i++) {
            expect(
              _u32(buf[i]),
              FocusColorModulator.apply(_u32(base[i]), focused: false),
              reason: 'non-focused point $i keeps its distance colour, dimmed',
            );
            expect(_u32(buf[i]), isNot(_u32(base[i])));
            expect((_u32(buf[i]) >> 24) & 0xFF, 0xFF);
          }
          // f8's base is the far light blue; the non-focused version keeps the
          // blue hue (not grey) while getting darker.
          final dimFar = _u32(buf[8]);
          expect((dimFar & 0xFF), greaterThan((dimFar >> 16) & 0xFF));
          expect((dimFar >> 16) & 0xFF, greaterThan(40));
          expect((dimFar >> 16) & 0xFF, lessThan((_u32(base[8]) >> 16) & 0xFF));
          expect(
            _innerFigures(c.buildFigures()).first,
            isA<DynamicPointCloud3D>(),
          );

          // Larger radius: 2.5 m pulls in f6 (1.25 m) but not f7/f8.
          c.setFocusRadius(2.5);
          expect(c.focusState.radiusMeters, 2.5);
          expect(c.focusState.selectedCount, 7);
          expect(c.submittedPointCount, 9);
          expect(c.focusState.centerViewer!.x, closeTo(2, 1e-6));
          final wide = c.debugDynamicColorBuffer!;
          expect(_u32(wide[6]), FocusColorModulator.highlightArgb);
          expect(
            _u32(wide[7]),
            FocusColorModulator.apply(_u32(base[7]), focused: false),
          );
          // Back to the default 1.2 m radius → f6 leaves the highlight again.
          c.setFocusRadius(1.2);
          expect(c.focusState.radiusMeters, 1.2);
          expect(c.focusState.selectedCount, 6);
          expect(
            _u32(c.debugDynamicColorBuffer![6]),
            FocusColorModulator.apply(_u32(base[6]), focused: false),
          );

          // Re-pick the far point f7 via its perspective-projected position.
          final p7 = c.projectToScreen(vm.Vector3(8, 1, 4))!;
          expect(p7.dx, closeTo(600 + f * 4 / 8, 1e-6));
          expect(p7.dy, closeTo(270 - f * 1 / 8, 1e-6));
          expect(c.focusAt(p7), isTrue);
          expect(c.focusState.centerViewer!.x, closeTo(8, 1e-6));
          expect(c.focusState.centerViewer!.y, closeTo(1, 1e-6));
          expect(c.focusState.centerViewer!.z, closeTo(4, 1e-6));
          expect(c.focusState.selectedCount, 1);
          final repick = c.debugDynamicColorBuffer!;
          expect(_u32(repick[7]), FocusColorModulator.highlightArgb);
          for (var i = 0; i < 7; i++) {
            expect(
              _u32(repick[i]),
              FocusColorModulator.apply(_u32(base[i]), focused: false),
              reason: 're-pick highlights only f7; $i keeps its dimmed hue',
            );
          }

          // Miss: no change, hint emitted, nothing filtered.
          final centerBefore = c.focusState.centerViewer!;
          expect(c.focusAt(const Offset(50, 50)), isFalse);
          expect(c.focusState.centerViewer!.x, closeTo(centerBefore.x, 1e-9));
          expect(c.focusState.centerViewer!.z, closeTo(centerBefore.z, 1e-9));
          expect(c.debugMessages.last, '未命中点云，请点击更靠近点云的位置');
          expect(c.submittedPointCount, 9);

          // Clear keeps Focus Mode enabled and restores the distance colours
          // exactly — the anchors were never changed by focusing.
          c.clearFocus();
          expect(c.focusModeEnabled, isTrue);
          expect(c.focusHasSelection, isFalse);
          expect(c.focusState.selectedCount, 0);
          expect(c.submittedPointCount, 9);
          final cleared = c.debugDynamicColorBuffer!;
          expect(cleared, hasLength(9));
          for (var i = 0; i < 9; i++) {
            expect(
              _u32(cleared[i]),
              _u32(base[i]),
              reason: 'cleared focus restores distance colour $i exactly',
            );
          }

          // Exit Focus Mode: distance colouring stays dynamic; static flat
          // returns to the original Group3D path with no dynamic buffer.
          c.setFocusMode(false);
          expect(c.focusModeEnabled, isFalse);
          expect(c.focusHasSelection, isFalse);
          expect(c.debugDynamicColorBuffer, isNotNull);
          expect(c.submittedPointCount, 9);
          c.setColorMode(ViewerColorMode.flat);
          expect(c.debugDynamicColorBuffer, isNull);
          expect(_innerFigures(c.buildFigures()).first, isA<Group3D>());
          expect(
            c.debugBasePoints.every((p) => p.color == const Color(0xFFFFFFFF)),
            isTrue,
          );

          // Focus over a static HEIGHT mode still modulates through the buffer:
          // static base colours stay untouched, focused points are cyan, the
          // rest are their dimmed height colour (hue retained), all opaque.
          c.setColorMode(ViewerColorMode.height);
          final heightBase = c.debugBasePoints
              .map((p) => p.color!.toARGB32())
              .toList();
          c.setFocusMode(true);
          expect(c.focusAt(tap), isTrue);
          expect(c.focusState.centerViewer!.x, closeTo(2, 1e-6));
          expect(c.focusState.selectedCount, 6);
          final heightBuf = c.debugDynamicColorBuffer!;
          expect(heightBuf, hasLength(9));
          for (final argb in heightBuf) {
            expect((argb >> 24) & 0xFF, 0xFF);
          }
          for (var i = 0; i < 6; i++) {
            expect(_u32(heightBuf[i]), FocusColorModulator.highlightArgb);
          }
          for (var i = 6; i < 9; i++) {
            expect(
              _u32(heightBuf[i]),
              FocusColorModulator.apply(heightBase[i], focused: false),
            );
          }
          expect(c.debugBasePoints[8].color!.toARGB32(), heightBase[8]);
          c.setFocusMode(false);
          c.setColorMode(ViewerColorMode.distance);
          expect(c.debugDynamicColorBuffer, isNotNull);
        },
      );

      test(
        'dynamic anchors follow the camera-distance distribution: the same fixed points flip between near-yellow and far-light-blue as the live camera moves from one end of the cloud to the other',
        () async {
          final c = PointCloudViewerController(parser: FakePcdParser());
          addTearDown(c.dispose);
          await c.loadSnapshot('/fake/a.pcd');
          c.updateViewerSize(const Size(1200, 540));
          c.setFollowEnabled(true);
          // Live camera at the near end: source (1,0,1) → viewer (1,1,0).
          c.updateDevicePose(poseAt(vm.Vector3(1, 0, 1), t: 0));
          expect(c.firstPersonFollowingDevice, isTrue);
          expect(c.cameraWorldPositionViewer.x, closeTo(1, 1e-6));
          _resetDistanceAnchors(c);
          final nearCamera = Int32List.fromList(c.debugDynamicColorBuffer!);
          // Index 0 (viewer (1,-1,0), 2.0 m = P10) is the near end → yellow.
          expect(_u32(nearCamera[0]), CameraDistanceColors.nearArgb);
          // Index 11 (11.54 m > P90 10.44 m) is the far end → light blue.
          expect(_u32(nearCamera[11]), CameraDistanceColors.farArgb);

          // Move the camera to the other end: source (12,0,1) → viewer (12,1,0).
          // 11 m jump → the smoothed position snaps; 30 updates let the EMA
          // anchors converge to the new P10/P90 distribution.
          for (var i = 1; i <= 30; i++) {
            c.updateDevicePose(poseAt(vm.Vector3(12, 0, 1), t: i * 0.1));
          }
          expect(c.cameraWorldPositionViewer.x, closeTo(12, 1e-6));
          expect(c.pivotViewer.x, closeTo(12, 1e-6));
          expect(c.sceneBounds.max.x, closeTo(15.0, 1e-9));
          final farCamera = c.debugDynamicColorBuffer!;
          expect(farCamera, hasLength(12));
          // Index 0 is now 11.18 m away → far light blue.
          expect(_u32(farCamera[0]), CameraDistanceColors.farArgb);
          expect(_u32(nearCamera[0]), isNot(_u32(farCamera[0])));
          // Index 11 is now 3.5 m from the camera, just above the new near
          // anchor (3.20 m) → yellow-green on the near side, not light blue.
          final i11 = _u32(farCamera[11]);
          expect(i11, isNot(CameraDistanceColors.farArgb));
          expect((i11 >> 16) & 0xFF, greaterThan(200));
          expect((i11 >> 8) & 0xFF, greaterThan(200));
          expect(i11 & 0xFF, inInclusiveRange(20, 110));
          // ...while index 10 (3.16 m, the nearest sample) is pure near yellow.
          expect(_u32(farCamera[10]), CameraDistanceColors.nearArgb);
          // The fixed point index 0 moved from yellow to light blue; index 11
          // moved from light blue to the yellow side. No grey anywhere.
          for (final argb in farCamera) {
            final c32 = _u32(argb);
            expect((c32 >> 24) & 0xFF, 0xFF);
            final r = (c32 >> 16) & 0xFF;
            final g = (c32 >> 8) & 0xFF;
            final b = c32 & 0xFF;
            expect(
              math.max(r, math.max(g, b)) - math.min(r, math.min(g, b)),
              greaterThanOrEqualTo(60),
              reason: 'camera-distance colours stay chromatic (never grey)',
            );
          }
        },
      );

      test(
        'origin-first-person keeps its origin anchor when a pose arrives while follow is OFF (post host streaming poses) — only a live position source may turn return into device-follow',
        () async {
          final c = PointCloudViewerController(parser: FakePcdParser());
          addTearDown(c.dispose);
          await c.loadSnapshot('/fake/a.pcd');
          c.updateViewerSize(const Size(1200, 540));
          expect(
            c.activatePostDevicePose(poseAt(vm.Vector3(4, 0, 1), t: 0)),
            isTrue,
          );
          expect(c.firstPersonAtOrigin, isTrue);
          expect(c.followPoseSource, isNull);
          // Manual free orbit, then more poses arrive (post host polling).
          c.setFollowEnabled(false);
          for (var i = 0; i < 10; i++) {
            c.updateDevicePose(poseAt(vm.Vector3(6, 0, 1), t: 1 + i * 0.1));
          }
          expect(c.poseCameraActive, isFalse);
          expect(c.deviceCameraPose!.position.x, closeTo(6, 1e-2));
          expect(
            c.followPoseSource,
            isNull,
            reason: 'post origin state has no live position source',
          );
          // Returning to first-person must be origin-first-person, not device-follow.
          c.setFollowEnabled(true);
          expect(c.poseCameraActive, isTrue);
          expect(c.firstPersonAtOrigin, isTrue);
          expect(c.firstPersonFollowingDevice, isFalse);
          expect(c.cameraWorldPositionViewer, vm.Vector3.zero());
          expect(c.pivotViewer, vm.Vector3.zero());
          // Orientation/pose still reflects the newest device position while
          // the camera anchor stays at the world origin.
          expect(c.deviceCameraPose!.position.x, closeTo(6, 1e-2));
          expect(c.firstPersonCameraPose!.position, vm.Vector3.zero());
        },
      );
    },
  );

  test(
    'plane isolation highlights in-band display points, dims others, and clears back to normal colours',
    () async {
      final points = <Point3D>[
        for (var i = 0; i < 4; i++)
          for (var j = 0; j < 4; j++)
            Point3D(vm.Vector3(1.0 + i * 0.1, j * 0.1, 0.0), width: 1.2),
        // PCD z=0.2 → viewer y=0.2, outside the ±0.05 m plane band.
        Point3D(vm.Vector3(1.0, 0.0, 0.2), width: 1.2),
        Point3D(vm.Vector3(1.1, 0.0, 0.2), width: 1.2),
      ];
      final c = PointCloudViewerController(
        parser: FakePcdParser(points: points),
      );
      addTearDown(c.dispose);
      await c.loadSnapshot('/fake/plane_isolation.pcd');
      c.updateViewerSize(const Size(800, 360));
      expect(c.displayPointCount, 18);
      c.setColorMode(ViewerColorMode.flat);
      expect(c.surfaceIsolationActive, isFalse);
      expect(c.debugDynamicColorBuffer, isNull);

      c.setSurfacePlaneIsolation(
        planePointSource: vm.Vector3(1.0, 0.0, 0.0),
        planeNormalSource: vm.Vector3(0.0, 0.0, 1.0),
        halfBandMeters: 0.05,
      );
      expect(c.surfaceIsolationActive, isTrue);
      expect(c.surfaceIsolationCount, 16);
      final buf = c.debugDynamicColorBuffer!;
      expect(buf, hasLength(18));
      final base = kViewerFlatColorArgb;
      final dim = FocusColorModulator.apply(base, focused: false);
      for (var i = 0; i < 16; i++) {
        expect(_u32(buf[i]), base);
      }
      expect(_u32(buf[16]), dim);
      expect(_u32(buf[17]), dim);
      // Re-submitting the same plane is a no-op (no new full colour pass).
      final fullPasses = c.debugFullColorRefreshCount;
      c.setSurfacePlaneIsolation(
        planePointSource: vm.Vector3(1.0, 0.0, 0.0),
        planeNormalSource: vm.Vector3(0.0, 0.0, 1.0),
        halfBandMeters: 0.05,
      );
      expect(c.debugFullColorRefreshCount, fullPasses);

      c.clearSurfaceIsolation();
      expect(c.surfaceIsolationActive, isFalse);
      expect(c.surfaceIsolationCount, 0);
      expect(c.debugDynamicColorBuffer, isNull);
    },
  );

  test(
    'connected planar region highlights only its seed component and builds a double-sided surface mesh',
    () async {
      final points = <Point3D>[
        for (var iy = 0; iy < 5; iy++)
          for (var ix = 0; ix < 5; ix++)
            Point3D(
              vm.Vector3(0.8 + ix * 0.1, -0.2 + iy * 0.1, 0.0),
              width: 1.2,
            ),
        for (var iy = 0; iy < 5; iy++)
          for (var ix = 0; ix < 5; ix++)
            Point3D(
              vm.Vector3(2.0 + ix * 0.1, -0.2 + iy * 0.1, 0.0),
              width: 1.2,
            ),
        // Out-of-band point near the near patch.
        Point3D(vm.Vector3(1.05, 0.05, 0.08), width: 1.2),
      ];
      final c = PointCloudViewerController(
        parser: FakePcdParser(points: points),
      );
      addTearDown(c.dispose);
      await c.loadSnapshot('/fake/connected_plane_region.pcd');
      c.updateViewerSize(const Size(800, 360));
      c.setColorMode(ViewerColorMode.flat);
      expect(c.displayPointCount, 51);

      final region = c.fitConnectedPlanarRegion(
        planePointSource: vm.Vector3(1.0, 0.0, 0.0),
        planeNormalSource: vm.Vector3(0.0, 0.0, 1.0),
        seedSource: vm.Vector3(1.0, 0.0, 0.0),
        halfBandMeters: 0.03,
        spacingMeters: 0.1,
      );
      expect(region, isNotNull);
      expect(region!.memberCount, 25);
      expect(region.inputPointCount, 51);
      expect(region.cellCount, 16);
      expect(region.cellSizeMeters, closeTo(0.125, 1e-12));
      for (final index in region.memberDisplayIndices) {
        final source = viewerToSource(c.debugDisplayPoints[index].position);
        expect(source.x, inInclusiveRange(0.8 - 1e-9, 1.2 + 1e-9));
        expect(source.y, inInclusiveRange(-0.2 - 1e-9, 0.2 + 1e-9));
        expect(source.z.abs(), lessThan(1e-9));
      }

      c.setSurfacePlanarRegion(region);
      expect(c.surfaceIsolationActive, isTrue);
      expect(c.surfaceIsolationCount, 25);
      final mask = c.debugSurfaceIsolationMask!;
      for (var i = 0; i < 25; i++) {
        expect(mask[i], 1);
      }
      for (var i = 25; i < 51; i++) {
        expect(mask[i], 0);
      }
      final buffer = c.debugDynamicColorBuffer!;
      final base = kViewerFlatColorArgb;
      final dim = FocusColorModulator.apply(base, focused: false);
      for (var i = 0; i < 25; i++) {
        expect(_u32(buffer[i]), base);
      }
      for (var i = 25; i < 51; i++) {
        expect(_u32(buffer[i]), dim);
      }

      expect(c.hasSurfaceMesh, isTrue);
      expect(c.debugSurfaceMeshTriangleCount, 64);
      expect(c.debugSurfaceMeshCellSizeMeters, closeTo(0.125, 1e-12));
      final meshes = _innerFigures(
        c.buildFigures(),
      ).whereType<Mesh3D>().toList();
      expect(meshes, hasLength(1));
      expect(meshes.single.faces, hasLength(64));
      // Each occupied cell has two triangles per side: both windings are
      // present so back-face culling does not hide the sheet from behind.
      for (var i = 0; i < 64; i += 4) {
        final a = meshes.single.faces[i].triangle;
        final reverse = meshes.single.faces[i + 2].triangle;
        expect(reverse.point0, a.point0);
        expect(reverse.point1, a.point2);
        expect(reverse.point2, a.point1);
      }

      final fullPasses = c.debugFullColorRefreshCount;
      c.setSurfacePlanarRegion(region);
      expect(c.debugFullColorRefreshCount, fullPasses);

      // A density change invalidates both the mesh and the previous display
      // membership; re-submitting the stale region must not highlight points
      // from the new display set.
      c.setDisplayDensity(ViewerDensity.dense);
      expect(c.surfaceIsolationActive, isFalse);
      expect(c.hasSurfaceMesh, isFalse);
      c.setSurfacePlanarRegion(region);
      expect(c.surfaceIsolationActive, isFalse);
      expect(c.hasSurfaceMesh, isFalse);
    },
  );

  test(
    'live startup ramp submits a small baseline, grows smoothly, settles and keeps all data',
    () async {
      final c = PointCloudViewerController(
        liveStartupStartPointLimit: 200,
        liveStartupDurationMs: 200,
        liveStartupTickMs: 20,
      );
      addTearDown(c.dispose);
      c.updateViewerSize(const Size(800, 360));
      c.setLiveStartupRevealEnabled(true);
      c.beginLivePreview();
      final points = <List<double>>[
        for (var iz = 0; iz < 100; iz++)
          for (var ix = 0; ix < 100; ix++) <double>[ix * 0.1, 0, iz * 0.1],
      ];
      c.appendLivePreviewPoints(_previewBytes(points), totalPoints: 10000);
      expect(c.displayPointCount, 10000);
      expect(c.sourcePointCount, 10000);
      expect(c.isLiveStartupRevealActive, isTrue);
      expect(c.liveStartupRevealBudget, 200);
      expect(c.submittedPointCount, 200);
      expect(c.submittedPointCount, lessThan(c.displayPointCount));
      expect(c.isLivePreview, isTrue);

      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(c.isLiveStartupRevealActive, isTrue);
      expect(c.liveStartupRevealBudget, greaterThan(200));
      expect(c.liveStartupRevealBudget, lessThan(25000));
      expect(c.submittedPointCount, greaterThan(200));
      expect(c.displayPointCount, 10000);

      await Future<void>.delayed(const Duration(milliseconds: 260));
      expect(c.isLiveStartupRevealActive, isFalse);
      expect(c.liveStartupRevealBudget, 25000);
      expect(c.submittedPointCount, greaterThan(200));
      expect(c.submittedPointCount, lessThanOrEqualTo(10000));
      expect(
        c.isStaticRenderLodActive,
        isFalse,
        reason: 'settled startup budget is the normal 25k render budget',
      );
      expect(c.displayPointCount, 10000);
      expect(c.sourcePointCount, 10000);

      // A later append does not restart the startup ramp.
      c.appendLivePreviewPoints(
        _previewBytes(<List<double>>[
          <double>[20, 0, 20],
        ]),
        totalPoints: 10001,
      );
      expect(c.isLiveStartupRevealActive, isFalse);
      expect(c.displayPointCount, 10001);
    },
  );

  test(
    'screen-centre camera ray follows orbit pan instead of the old pivot/axis origin',
    () async {
      final points = <Point3D>[
        for (var iz = 0; iz < 9; iz++)
          for (var ix = 0; ix < 9; ix++)
            Point3D(vm.Vector3((ix - 4) * 0.2, 0, (iz - 4) * 0.2), width: 1.2),
      ];
      final c = PointCloudViewerController(
        parser: FakePcdParser(points: points),
      );
      addTearDown(c.dispose);
      await c.loadSnapshot('/fake/orbit-pan-ray.pcd');
      c.updateViewerSize(const Size(800, 360));
      final center = c.viewerSize.center(Offset.zero);
      final target = vm.Vector3(0.4, 0, 0.4);
      final targetScreen = c.projectSourceToScreen(target);
      expect(targetScreen, isNotNull);

      // Pan the scene so the chosen off-pivot point is under the crosshair.
      c.camera.update(
        translation:
            c.translation +
            Offset(center.dx - targetScreen!.dx, center.dy - targetScreen.dy),
      );
      expect(c.projectSourceToScreen(target)!.dx, closeTo(center.dx, 1e-6));
      expect(c.projectSourceToScreen(target)!.dy, closeTo(center.dy, 1e-6));

      final ray = c.cameraRayThroughScreen(center);
      expect(ray, isNotNull);
      final o = ray!.originSource;
      final d = ray.directionSource;
      final t = -o.y / d.y;
      final hit = o + d * t;
      expect(hit.x, closeTo(target.x, 1e-5));
      expect(hit.z, closeTo(target.z, 1e-5));

      // The old rig ray (pivot-pointing) is demonstrably not the crosshair ray
      // after panning; this is the exact regression that made picks land near
      // the coordinate-axis/pivot intersection.
      final oldO = c.cameraWorldPositionSource;
      final oldD = c.cameraForwardSource;
      final oldHit = oldO + oldD * (-oldO.y / oldD.y);
      expect((oldHit - target).length, greaterThan(0.1));

      // Same inversion under perspective projection (the projection matrix's
      // homogeneous w is divided by _unprojectViewerPoint).
      c.setPerspective(true);
      c.camera.update(translation: Offset.zero);
      // Under perspective, projected translation is not exactly affine; a few
      // feedback steps put the target precisely under the crosshair.
      for (var i = 0; i < 6; i++) {
        final s = c.projectSourceToScreen(target);
        expect(s, isNotNull);
        final error = center - s!;
        if (error.distance < 1e-6) break;
        c.camera.update(translation: c.translation + error);
      }
      expect(c.projectSourceToScreen(target)!.dx, closeTo(center.dx, 1e-6));
      expect(c.projectSourceToScreen(target)!.dy, closeTo(center.dy, 1e-6));
      final rayP = c.cameraRayThroughScreen(center);
      expect(rayP, isNotNull);
      final oP = rayP!.originSource;
      final dP = rayP.directionSource;
      final hitP = oP + dP * (-oP.y / dP.y);
      expect(hitP.x, closeTo(target.x, 1e-5));
      expect(hitP.z, closeTo(target.z, 1e-5));
    },
  );

  test(
    'post-viewer uses hierarchical spatial sampling; live mapping keeps hash sampling',
    () async {
      final c = PointCloudViewerController(parser: FakePcdParser());
      addTearDown(c.dispose);
      c.setPostViewMode(true);
      expect(c.debugHierarchicalSampling, isTrue);
      await c.loadSnapshot('/fake/uniform-post.pcd');
      expect(c.debugHierarchicalSampling, isTrue);
      expect(c.displayPointCount, greaterThan(0));
      c.setPostViewMode(false);
      expect(c.debugHierarchicalSampling, isFalse);

      final live = PointCloudViewerController(parser: FakePcdParser());
      addTearDown(live.dispose);
      live.beginLivePreview();
      live.appendLivePreviewPoints(
        _previewBytes(<List<double>>[
          <double>[0, 0, 0],
        ]),
        totalPoints: 1,
      );
      expect(live.debugHierarchicalSampling, isFalse);
    },
  );
}

int _u32(int v) => v & 0xFFFFFFFF;

/// Resets the dynamic camera-distance anchors (the EMA state) by leaving and
/// re-entering distance colouring: the next buffer snaps its P10/P90 anchors
/// to the current camera→point distance distribution (deterministic tests).
void _resetDistanceAnchors(PointCloudViewerController c) {
  c.setColorMode(ViewerColorMode.flat);
  c.setColorMode(ViewerColorMode.distance);
}

Iterable<Model3D> _innerFigures(List<Model3D> figures) =>
    figures.map((f) => f is TransformModifier3D ? f.figure : f);

Uint8List _previewBytes(List<List<double>> points) {
  final data = ByteData(points.length * 16);
  for (var i = 0; i < points.length; i++) {
    data.setFloat32(i * 16, points[i][0], Endian.little);
    data.setFloat32(i * 16 + 4, points[i][1], Endian.little);
    data.setFloat32(i * 16 + 8, points[i][2], Endian.little);
    data.setFloat32(i * 16 + 12, 0, Endian.little);
  }
  return data.buffer.asUint8List();
}

Future<void> _flush() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}
