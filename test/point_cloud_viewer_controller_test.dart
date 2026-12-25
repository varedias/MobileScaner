import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ditredi/ditredi.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/coverage_analyzer.dart';
import 'package:pointtrail_flutter/viewer/dynamic_cloud_figure.dart';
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
      expect(c.renderedPointCount, 0);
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
        expect(c.renderedPointCount, 12);
        expect(c.hasSelection, isFalse);
        expect(c.lastError, isNull);
        expect(c.viewerSize, Size.zero, reason: 'no widget attached yet');

        // 12 source points: x=1..12, y=0, z=-1..4.5 → viewer (x, z, -y).
        expect(c.minDistance, closeTo(1.4142135, 1e-4));
        expect(c.maxDistance, closeTo(12.8166, 1e-3));
        expect(c.zMin, -1.0);
        expect(c.zMax, 4.5);

        final legend = c.legend!;
        expect(legend.text, '距离着色 · 1.41 ~ 12.82 m');
        expect(legend.lowLabel, '近 1.41 m');
        expect(legend.highLabel, '远 12.82 m');
        expect(legend.colors, kDistanceLegendColors);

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
        Group3D? group;
        for (final figure in figures) {
          final inner = (figure as TransformModifier3D).figure;
          if (inner is Line3D) lines.add(inner);
          if (inner is Point3D) pivotMarker = inner;
          if (inner is Group3D) group = inner;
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
        expect(group!.figures, hasLength(12));

        // Distance colouring: near = HSV blue, far = HSV red, first/last widths.
        final rendered = c.renderedPoints;
        expect(rendered.first.color, viewerDistanceColor(0));
        expect(rendered.last.color, viewerDistanceColor(1));
        expect(rendered.every((p) => p.width == 1.2), isTrue);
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
        expect(c.renderedPointCount, 0);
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
        expect(c.renderedPoints.every((p) => p.width == 3.0), isTrue);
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
        expect(c.renderedPoints.every((p) => p.width == 5.0), isTrue);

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

        // distance (default)
        expect(c.renderedPoints.first.color, viewerDistanceColor(0));
        expect(c.legend!.text, startsWith('距离着色 · '));
        expect(c.legend!.colors, kDistanceLegendColors);

        // height: viewer y = source z ∈ [-1, 4.5] → first point (z=-1 → viewer y=-1) is min.
        c.setColorMode(ViewerColorMode.height);
        expect(c.renderedPoints.first.color, viewerHeightColor(0));
        expect(c.renderedPoints.last.color, viewerHeightColor(1));
        expect(c.legend!.text, 'Z 高度 · -1.00 ~ 4.50 m');
        expect(c.legend!.colors, kHeightLegendColors);
        expect(c.legend!.lowLabel, isNull);

        // flat: solid white.
        c.setColorMode(ViewerColorMode.flat);
        expect(
          c.renderedPoints.every((p) => p.color == const Color(0xFFFFFFFF)),
          isTrue,
        );
        expect(c.legend!.text, '单色 · #FFFFFF');
        expect(c.legend!.colors, <int>[0xFFFFFFFF, 0xFFFFFFFF]);

        // back to distance
        c.setColorMode(ViewerColorMode.distance);
        expect(c.renderedPoints.first.color, viewerDistanceColor(0));
        expect(c.renderedPoints.last.color, viewerDistanceColor(1));
        expect(c.settings.colorMode, ViewerColorMode.distance);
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
      expect((figures.single as TransformModifier3D).figure, isA<Group3D>());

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
        expect(c.renderedPointCount, 3267);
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
        expect(c.renderedPointCount, 369);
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
        expect(c.renderedPointCount, 156);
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
        expect(c.renderedPointCount, 3267);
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
        expect(c.renderedPoints.every((p) => p.width == 1.2), isTrue);
        // Distance colouring is restored: the first point's colour is the HSV
        // ramp value for its distance ratio in [minDistance, maxDistance].
        final first = c.renderedPoints.first;
        final ratio =
            ((first.position.length - c.minDistance) /
                    (c.maxDistance - c.minDistance))
                .clamp(0.0, 1.0);
        expect(first.color, viewerDistanceColor(ratio));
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
        expect(c.renderedPointCount, 12);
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
        expect(c.renderedPointCount, 2);
        // Source (x,y,z) → viewer (x,z,-y).
        final second = c.renderedPoints[1];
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
        expect(c.renderedPointCount, c.displayPointCount);
        expect(c.isLivePreview, isTrue);
        expect(c.userScale, 6.0, reason: 'camera kept across the big append');
        final positions = c.renderedPoints.map((p) => p.position).toList();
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
          c.renderedPoints.first.position.x,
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
        expect(c.renderedPoints.first.position.x, 0.0);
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
        expect(c.renderedPointCount, 10003);
        expect(c.rotationX, 18);
        // Old points are still there at the highest density.
        expect(
          c.renderedPoints.any(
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
        expect(c.renderedPointCount, 2307);
        expect(c.userScale, 4.2, reason: 'density change keeps camera');
        expect(c.rotationX, 18);

        // Coarser still 稀疏 → 903 voxels; the old area stays represented.
        c.setDisplayDensity(ViewerDensity.sparse);
        await _flush();
        expect(c.displayPointCount, 903);
        expect(c.sourcePointCount, 10003);
        expect(c.renderedPoints.any((p) => p.position.x == 0.0), isTrue);
        expect(c.renderedPointCount, 903);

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
      'follow: 5 m cyan reference ring only while following + axes on; trajectory kept; preview session reset keeps pose/local window',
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
          inner.whereType<Line3D>().length,
          40 + 2 + 3,
          reason: '40 ring segments + 2 trajectory lines + 3 axes',
        );
        expect(
          inner.whereType<Line3D>().where((l) => l.color == ringColor).length,
          40,
        );
        expect(
          inner.length,
          48,
          reason: 'Group3D + ring40 + traj2 + marker + axes3 + pivot',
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
          ).whereType<Line3D>().where((l) => l.color == ringColor).length,
          40,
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
          expect(c.renderedPointCount, 12);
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
            c.renderedPointCount,
            12,
            reason: 'follow range must not cull/hide any display point',
          );
          expect(c.displayPointCount, 12);
          expect(c.sourcePointCount, 12);
          var figures = c.buildFigures();
          expect(ringOf(figures), hasLength(40));
          final ring5 = ringOf(figures).first;
          expect(
            math.sqrt(
              math.pow(ring5.a.x - 4, 2) +
                  math.pow(ring5.a.y - 1, 2) +
                  math.pow(ring5.a.z, 2),
            ),
            closeTo(5.0, 1e-9),
            reason: 'ring centred on the current pose with radius = range',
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
            c.renderedPoints.any(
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
            c.renderedPointCount,
            12,
            reason: 'indoor 1 m is zoom/ring only — no render cull',
          );
          expect(c.displayPointCount, 12);
          figures = c.buildFigures();
          final ring1 = ringOf(figures).first;
          expect(
            math.sqrt(
              math.pow(ring1.a.x - 4, 2) +
                  math.pow(ring1.a.y - 1, 2) +
                  math.pow(ring1.a.z, 2),
            ),
            closeTo(1.0, 1e-9),
          );
          expect(
            (redAxis(figures).b - redAxis(figures).a).length,
            closeTo(0.8, 1e-9),
          );

          // 室外 10 m: bounds ±30 (10 m radius at 3×), ring 10 m, axis 8 m,
          // all 12 points (the whole small fake cloud is inside 10 m).
          c.setFollowRange(ViewerFollowRange.outdoor);
          expect(c.followRangeMeters, 10.0);
          expect(c.sceneBounds.max.x, closeTo(30.0, 1e-9));
          expect(c.renderedPointCount, 12);
          expect(c.displayPointCount, 12);
          figures = c.buildFigures();
          final ring10 = ringOf(figures).first;
          expect(
            math.sqrt(
              math.pow(ring10.a.x - 4, 2) +
                  math.pow(ring10.a.y - 1, 2) +
                  math.pow(ring10.a.z, 2),
            ),
            closeTo(10.0, 1e-9),
          );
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
          expect(c.renderedPointCount, 12);
          c.setShowAxes(true);

          // 全局 (follow OFF): every active point is rendered again, pivot
          // origin, whole-map bounds, no ring; display/source counts unchanged.
          c.setFollowEnabled(false);
          expect(c.followActive, isFalse);
          expect(c.pivotSource, vm.Vector3.zero());
          expect(c.renderedPointCount, 12);
          expect(c.displayPointCount, 12);
          expect(c.sceneBounds.max.x, closeTo(12.0, 1e-9));
          expect(ringOf(c.buildFigures()), isEmpty);

          // Range choice is stored while follow is off, and applies on ON.
          c.setFollowRange(ViewerFollowRange.indoor);
          expect(c.followActive, isFalse);
          expect(
            c.renderedPointCount,
            12,
            reason: 'global mode always renders the whole cloud',
          );
          c.setFollowEnabled(true);
          expect(c.followActive, isTrue);
          expect(c.pivotSource, vm.Vector3(4, 0, 1));
          expect(c.sceneBounds.max.x, closeTo(3.0, 1e-9));
          expect(
            c.renderedPointCount,
            12,
            reason: 'all active points render again in indoor follow too',
          );
          expect(c.followRange, ViewerFollowRange.indoor);

          // A range change while active keeps the pose as pivot and re-centres.
          c.setFollowRange(ViewerFollowRange.outdoor);
          expect(c.pivotSource, vm.Vector3(4, 0, 1));
          expect(c.renderedPointCount, 12);
          expect(c.sceneBounds.max.x, closeTo(30.0, 1e-9));
        },
      );
    },
  );
  group(
    'PointCloudViewerController — 0.25 device pose camera / camera distance / Focus / Coverage',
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

      test(
        'device pose camera: pivot = device pose (not cloud centre), horizontal forward from quaternion, all points render, pose updates follow, legacy position update cannot override',
        () async {
          final c = PointCloudViewerController(parser: FakePcdParser());
          addTearDown(c.dispose);
          await c.loadSnapshot('/fake/a.pcd');
          c.updateViewerSize(const Size(1200, 540));
          c.setFollowEnabled(true);
          // yaw +90° about world z: device faces world +Y → viewer (0,0,-1).
          final qYaw90 = vm.Quaternion.axisAngle(
            vm.Vector3(0, 0, 1),
            math.pi / 2,
          );
          c.updateDevicePose(poseAt(vm.Vector3(4, 0, 1), q: qYaw90, t: 0));
          expect(c.poseCameraActive, isTrue);
          expect(c.hasDevicePose, isTrue);
          expect(c.followActive, isTrue);
          // Camera position = device pose (viewer: source (4,0,1) → (4,1,0)).
          expect(c.followPoseSource, isNotNull);
          expect(c.followPoseSource!.x, closeTo(4, 1e-6));
          expect(c.followPoseSource!.y, closeTo(0, 1e-6));
          expect(c.followPoseSource!.z, closeTo(1, 1e-6));
          final pose = c.deviceCameraPose!;
          expect(pose.position.x, closeTo(4, 1e-6));
          expect(pose.position.y, closeTo(1, 1e-6));
          expect(pose.position.z, closeTo(0, 1e-6));
          expect(pose.forward.x, closeTo(0, 1e-6));
          expect(pose.forward.y, closeTo(0, 1e-6));
          expect(pose.forward.z, closeTo(-1, 1e-6));
          expect(pose.up.y, closeTo(1, 1e-6));
          expect(pose.forward.dot(pose.up), closeTo(0, 1e-9));
          expect(c.sceneBounds.max.x, closeTo(15.0, 1e-9));
          expect(c.userScale, kViewerDefaultUserScale);
          expect(c.translation, Offset.zero);
          // 0.25: no cull — all 12 display points participate in the pose camera.
          expect(c.renderedPointCount, 12);
          expect(c.displayPointCount, 12);
          expect(c.sourcePointCount, 12);

          // Pose-camera projection: right=+X(viewer), up=+Y, forward=−Z; with
          // painter's scale (modelScale 1/30, viewScale 270, userScale 3 → 27
          // logical px/m) viewer point (7,2,0) is 3 m right / 1 m up of the camera.
          c.camera.viewScale = 270;
          c.camera.modelScale = 1 / 30;
          final p6 = c.projectToScreen(vm.Vector3(7, 2, 0))!;
          expect(p6.dx, closeTo(600 + 27 * 3, 1e-6));
          expect(p6.dy, closeTo(270 - 27 * 1, 1e-6));
          final p8 = c.projectToScreen(vm.Vector3(9, 3, 0))!;
          expect(p8.dx, closeTo(600 + 27 * 5, 1e-6));
          expect(p8.dy, closeTo(270 - 27 * 2, 1e-6));

          // Feed more samples moving the device to source (5,1,2) → camera follows.
          for (var i = 1; i <= 12; i++) {
            c.updateDevicePose(
              poseAt(vm.Vector3(5, 1, 2), q: qYaw90, t: i * 0.1),
            );
          }
          expect(c.poseCameraActive, isTrue);
          expect(c.followPoseSource!.x, closeTo(5, 0.03));
          expect(c.followPoseSource!.y, closeTo(1, 0.03));
          expect(c.followPoseSource!.z, closeTo(2, 0.03));
          expect(c.deviceCameraPose!.forward.z, closeTo(-1, 1e-6));
          // Moving/turning changes the camera, never the data.
          expect(c.renderedPointCount, 12);
          expect(c.sourcePointCount, 12);

          // Legacy position-only update must not override the pose-driven camera.
          c.updateLivePose(vm.Vector3(99, 99, 99));
          expect(c.poseCameraActive, isTrue);
          expect(c.followPoseSource!.x, closeTo(5, 0.03));

          // A second pose camera test: attitude from quaternion with gravity
          // tilted in world → up = −gravity (no z-up assumption) & forward ⟂ up.
          final c2 = PointCloudViewerController(parser: FakePcdParser());
          addTearDown(c2.dispose);
          await c2.loadSnapshot('/fake/a.pcd');
          c2.setFollowEnabled(true);
          c2.updateDevicePose(
            ViewerDevicePose(
              position: vm.Vector3(0, 0, 0),
              orientation: vm.Quaternion.identity(),
              gravityWorld: vm.Vector3(3, 0, -9.0),
              timestamp: 0,
            ),
          );
          final tilted = c2.deviceCameraPose!;
          // source gravity (3,0,-9) → viewer (3,-9,0); up = -normalise → (−3,9,0)/√90.
          expect(tilted.up.x, closeTo(-3 / math.sqrt(90), 1e-6));
          expect(tilted.up.y, closeTo(9 / math.sqrt(90), 1e-6));
          expect(tilted.up.z, closeTo(0, 1e-6));
          expect(tilted.forward.dot(tilted.up), closeTo(0, 1e-9));
          expect(tilted.forward.length, closeTo(1, 1e-9));
        },
      );

      test(
        'manual drag in device-follow exits to orbit with same view/pivot (handoff), returns via setFollowEnabled(true); resetDevicePose returns global free view',
        () async {
          final c = PointCloudViewerController(parser: FakePcdParser());
          addTearDown(c.dispose);
          final reported = <bool>[];
          c.onFollowEnabledChanged = reported.add;
          await c.loadSnapshot('/fake/a.pcd');
          c.updateViewerSize(const Size(1200, 540));
          c.setFollowEnabled(true);
          final qYaw = vm.Quaternion.axisAngle(vm.Vector3(0, 0, 1), -0.6);
          c.updateDevicePose(poseAt(vm.Vector3(4, 0, 1), q: qYaw, t: 0));
          final beforeForward = vm.Vector3.copy(c.deviceCameraPose!.forward);
          final beforePivotSource = c.followPoseSource!;
          expect(c.poseCameraActive, isTrue);

          // Single-finger drag → exits pose follow & hands off to orbit camera.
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
          expect(
            c.hasDevicePose,
            isTrue,
            reason: 'pose is remembered for 回到设备视角',
          );
          expect(reported, <bool>[false]);
          expect(c.followPoseSource!.x, closeTo(beforePivotSource.x, 1e-6));
          expect(c.followPoseSource!.y, closeTo(beforePivotSource.y, 1e-6));
          expect(c.followPoseSource!.z, closeTo(beforePivotSource.z, 1e-6));
          // Orbit handoff reproduces the same view direction & keeps local scale.
          final orbitForward = ViewerPoseTracker.orbitViewForward(
            rotationXDeg: c.rotationX,
            rotationYDeg: c.rotationY,
            rotationZDeg: c.rotationZ,
          );
          expect((orbitForward - beforeForward).length, lessThan(2e-3));
          expect(c.sceneBounds.max.x, closeTo(15.0, 1e-9));
          expect(c.renderedPointCount, 12);
          c.onScaleEnd(ScaleEndDetails());
          await _flush();

          // Explicit ON returns to the device camera (default camera, pose pivot).
          c.setFollowEnabled(true);
          expect(c.poseCameraActive, isTrue);
          expect(c.deviceCameraPose!.forward.z, closeTo(beforeForward.z, 1e-6));
          expect(c.userScale, kViewerDefaultUserScale);
          expect(c.translation, Offset.zero);

          // resetDevicePose drops pose/follow → original global orbit view.
          c.resetDevicePose();
          expect(c.hasDevicePose, isFalse);
          expect(c.followEnabled, isFalse);
          expect(c.poseCameraActive, isFalse);
          expect(c.followPoseSource, isNull);
          expect(c.pivotSource, vm.Vector3.zero());
          expect(
            c.sceneBounds.max.x,
            closeTo(12.0, 1e-9),
          ); // default cloud global
          expect(c.rotationX, kViewerInitialRotationX);
          expect(c.renderedPointCount, 12);
        },
      );

      test(
        'post initial pose: activatePostDevicePose snaps to pose camera; invalid/old sample returns false and leaves free view',
        () async {
          final c = PointCloudViewerController(parser: FakePcdParser());
          addTearDown(c.dispose);
          await c.loadSnapshot('/fake/a.pcd');
          expect(c.followEnabled, isFalse);
          expect(c.poseCameraActive, isFalse);
          final qYaw = vm.Quaternion.axisAngle(
            vm.Vector3(0, 0, 1),
            math.pi / 2,
          );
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
          );
          expect(c.poseCameraActive, isFalse);
          expect(c.followEnabled, isFalse);
          expect(c.pivotSource, vm.Vector3.zero());
          expect(
            c.activatePostDevicePose(
              poseAt(vm.Vector3(4, 0, 1), q: qYaw, t: 2),
            ),
            isTrue,
          );
          expect(c.poseCameraActive, isTrue);
          expect(c.followEnabled, isTrue);
          expect(c.followPoseSource!.x, closeTo(4, 1e-6));
          expect(c.followPoseSource!.z, closeTo(1, 1e-6));
          expect(c.deviceCameraPose!.forward.z, closeTo(-1, 1e-6));
          expect(c.sceneBounds.max.x, closeTo(15.0, 1e-9));
          expect(c.userScale, kViewerDefaultUserScale);
          expect(c.renderedPointCount, 12);
        },
      );

      test(
        'camera distance colour mode: dynamic P10/P90 ramp from the real camera position, all points stay opaque & rendered, colours update when the camera moves, static modes untouched',
        () async {
          final c = PointCloudViewerController(parser: FakePcdParser());
          addTearDown(c.dispose);
          await c.loadSnapshot('/fake/a.pcd');
          c.updateViewerSize(const Size(1200, 540));
          c.setFollowEnabled(true);
          c.updateDevicePose(
            poseAt(vm.Vector3(4, 0, 1), t: 0),
          ); // camera viewer (4,1,0)
          expect(
            c.settings.colorMode,
            ViewerColorMode.distance,
            reason: 'new mode must not change the default',
          );
          c.setColorMode(ViewerColorMode.cameraDistance);
          expect(c.settings.colorMode, ViewerColorMode.cameraDistance);
          expect(c.legend!.text, contains('相机距离'));
          expect(c.legend!.colors, kCameraDistanceLegendColors);
          var buffer = c.debugDynamicColorBuffer!;
          expect(buffer, hasLength(12));
          expect(c.renderedPointCount, 12);
          expect(c.displayPointCount, 12);
          expect(c.sourcePointCount, 12);
          // All colours opaque; near point (index 3: 0.5 m) bright yellow; far
          // point (index 11: 8.72 m) dark blue.
          for (final argb in buffer) {
            expect(
              (argb >> 24) & 0xFF,
              0xFF,
              reason: 'distance colouring must never make points transparent',
            );
          }
          int u32(int v) => v & 0xFFFFFFFF;
          expect(u32(buffer[3]), CameraDistanceColors.nearArgb);
          expect(u32(buffer[11]), CameraDistanceColors.farArgb);
          // Continuous ramp ordering: near has more red & less blue than far.
          final rNear = (buffer[3] >>> 16) & 0xFF;
          final rFar = (buffer[11] >>> 16) & 0xFF;
          final bNear = buffer[3] & 0xFF;
          final bFar = buffer[11] & 0xFF;
          expect(rNear, greaterThan(rFar));
          expect(bFar, greaterThan(bNear));
          final firstBuffer = Int32List.fromList(buffer);

          // Move the camera to the far side of the cloud (source (11,0,1)).
          for (var i = 1; i <= 16; i++) {
            c.updateDevicePose(poseAt(vm.Vector3(11, 0, 1), t: i * 0.1));
          }
          buffer = c.debugDynamicColorBuffer!;
          expect(buffer, hasLength(12));
          expect(
            buffer,
            isNot(equals(firstBuffer)),
            reason: 'colours must be recalculated when the camera moves',
          );
          for (final argb in buffer) {
            expect((argb >> 24) & 0xFF, 0xFF);
          }
          // Now index 11 (7 m from new camera? actually close) is near-ish while
          // index 3 is far; the roles must invert vs. the first camera.
          final r3After = (buffer[3] >>> 16) & 0xFF;
          final r11After = (buffer[11] >>> 16) & 0xFF;
          expect(r11After, greaterThan(r3After));

          // Static modes keep their original colours/meaning (no dynamic buffer).
          c.setColorMode(ViewerColorMode.flat);
          expect(c.debugDynamicColorBuffer, isNull);
          expect(
            c.renderedPoints.every((p) => p.color == const Color(0xFFFFFFFF)),
            isTrue,
          );
          c.setColorMode(ViewerColorMode.height);
          expect(c.debugDynamicColorBuffer, isNull);
          expect(c.legend!.text, startsWith('Z 高度'));
          c.setColorMode(ViewerColorMode.distance);
          expect(c.debugDynamicColorBuffer, isNull);
          expect(c.legend!.text, startsWith('距离着色'));
        },
      );

      test(
        'focus mode: tap picking via existing _findNearestPoint, world-sphere highlight + dim, all points remain rendered, re-pick/clear/exit restore; independent from polygon selection',
        () async {
          final c = PointCloudViewerController(parser: FakePcdParser());
          addTearDown(c.dispose);
          await c.loadSnapshot('/fake/a.pcd');
          c.updateViewerSize(const Size(1200, 540));
          c.setFollowEnabled(true);
          final qYaw = vm.Quaternion.axisAngle(
            vm.Vector3(0, 0, 1),
            math.pi / 2,
          );
          c.updateDevicePose(poseAt(vm.Vector3(4, 0, 1), q: qYaw, t: 0));
          c.camera.viewScale = 270;
          c.camera.modelScale = 1 / 30;
          expect(c.focusModeEnabled, isFalse);
          expect(c.focusHasSelection, isFalse);

          // Enable focus mode; no highlight until a tap.
          c.setFocusMode(true);
          expect(c.focusModeEnabled, isTrue);
          expect(c.focusState.hasSelection, isFalse);
          expect(
            c.debugDynamicColorBuffer,
            isNotNull,
            reason: 'focus modulation uses the render-layer buffer',
          );
          expect(c.renderedPointCount, 12);

          // Tap exactly on point index 6 (viewer (7,2,0)) → screen (681,243).
          expect(c.focusAt(const Offset(681, 243)), isTrue);
          expect(c.focusHasSelection, isTrue);
          expect(c.focusState.centerViewer!.x, closeTo(7, 1e-6));
          expect(c.focusState.centerViewer!.y, closeTo(2, 1e-6));
          expect(c.focusState.centerViewer!.z, closeTo(0, 1e-6));
          expect(c.focusState.radiusMeters, 0.6);
          expect(c.focusState.selectedCount, greaterThanOrEqualTo(1));
          expect(
            c.hasSelection,
            isFalse,
            reason: 'Focus must not use the polygon-selection filter',
          );
          expect(c.selectedCount, 0);
          expect(
            c.renderedPointCount,
            12,
            reason: 'Focus never removes points from the render list',
          );
          expect(c.displayPointCount, 12);
          expect(c.sourcePointCount, 12);
          final buf = c.debugDynamicColorBuffer!;
          expect(buf, hasLength(12));
          for (final argb in buf) {
            expect(
              (argb >> 24) & 0xFF,
              0xFF,
              reason: 'non-focused points stay opaque (dimmed, not hidden)',
            );
          }
          // Point 6 is inside → highlighted (not dimmed). Point 0 is far outside.
          final base6 = c.renderedPoints[6].color!.toARGB32();
          final base0 = c.renderedPoints[0].color!.toARGB32();
          int u32(int v) => v & 0xFFFFFFFF;
          final focusedExpected = FocusColorModulator.apply(
            base6,
            focused: true,
          );
          final dimExpected = FocusColorModulator.apply(base0, focused: false);
          expect(u32(buf[6]), focusedExpected);
          expect(u32(buf[0]), dimExpected);
          expect(u32(buf[6]), isNot(u32(buf[0])));
          // Build figures uses the dynamic cloud figure while focus is active.
          expect(
            _innerFigures(c.buildFigures()).first,
            isA<DynamicPointCloud3D>(),
          );

          // Re-pick point index 3 (viewer (4,0.5,0) → screen (600,283.5)).
          expect(c.focusAt(const Offset(600, 283)), isTrue);
          expect(c.focusState.centerViewer!.x, closeTo(4, 1e-6));
          expect(c.focusState.centerViewer!.y, closeTo(0.5, 1e-6));
          // Radius adjustable: larger radius selects >= points.
          final smallCount = c.focusState.selectedCount;
          c.setFocusRadius(2.5);
          expect(c.focusState.radiusMeters, 2.5);
          expect(c.focusState.selectedCount, greaterThanOrEqualTo(smallCount));
          expect(c.renderedPointCount, 12);

          // Miss → no change; message emitted.
          final centerBefore = c.focusState.centerViewer!;
          expect(c.focusAt(const Offset(50, 50)), isFalse);
          expect(c.focusState.centerViewer, centerBefore);

          // Clear keeps Focus Mode enabled, removes highlight (all base colours).
          c.clearFocus();
          expect(c.focusModeEnabled, isTrue);
          expect(c.focusHasSelection, isFalse);
          expect(c.focusState.selectedCount, 0);
          expect(c.renderedPointCount, 12);
          final cleared = c.debugDynamicColorBuffer!;
          expect(cleared, hasLength(12));
          for (var i = 0; i < 12; i++) {
            expect(
              cleared[i] & 0xFFFFFFFF,
              c.renderedPoints[i].color!.toARGB32(),
              reason: 'cleared focus restores base colours exactly',
            );
          }

          // Exit Focus Mode restores the original static colour path.
          c.setFocusMode(false);
          expect(c.focusModeEnabled, isFalse);
          expect(c.focusHasSelection, isFalse);
          expect(c.debugDynamicColorBuffer, isNull);
          expect(_innerFigures(c.buildFigures()).first, isA<Group3D>());
          expect(c.renderedPointCount, 12);
        },
      );

      test(
        'camera distance + focus compose: focus highlights/dims the dynamic colours, all opaque; turning focus off keeps camera-distance colours',
        () async {
          final c = PointCloudViewerController(parser: FakePcdParser());
          addTearDown(c.dispose);
          await c.loadSnapshot('/fake/a.pcd');
          c.updateViewerSize(const Size(1200, 540));
          c.setFollowEnabled(true);
          final qYaw = vm.Quaternion.axisAngle(
            vm.Vector3(0, 0, 1),
            math.pi / 2,
          );
          c.updateDevicePose(poseAt(vm.Vector3(4, 0, 1), q: qYaw, t: 0));
          c.camera.viewScale = 270;
          c.camera.modelScale = 1 / 30;
          c.setColorMode(ViewerColorMode.cameraDistance);
          final base = c.debugDynamicColorBuffer!;
          c.setFocusMode(true);
          expect(c.focusAt(const Offset(681, 243)), isTrue);
          final focused = c.debugDynamicColorBuffer!;
          for (final argb in focused) {
            expect((argb >> 24) & 0xFF, 0xFF);
          }
          expect(focused[6], isNot(base[6]));
          expect(focused[0], isNot(base[0]));
          expect(c.renderedPointCount, 12);
          c.setFocusMode(false);
          final after = c.debugDynamicColorBuffer!;
          expect(after, hasLength(12));
          expect(after[6], base[6]);
          expect(after[0], base[0]);
          expect(c.settings.colorMode, ViewerColorMode.cameraDistance);
        },
      );

      test(
        'coverage integration: uses full raw source (not display density), updates on inputs, unavailable without gravity, overlay layer never changes points/colours; old inputs null → grey',
        () async {
          // Two raw points in the same 0.08 m voxel → display 1, source 2.
          final parser = FakePcdParser(
            points: <Point3D>[
              Point3D(vm.Vector3(1, 0, 0), width: 1.2, color: null),
              Point3D(vm.Vector3(1.01, 0, 0), width: 1.2, color: null),
            ],
          );
          final c = PointCloudViewerController(parser: parser);
          addTearDown(c.dispose);
          await c.loadSnapshot('/fake/coverage.pcd');
          expect(c.sourcePointCount, 2);
          expect(
            c.displayPointCount,
            1,
            reason: 'ultra voxel merges the 1 cm pair',
          );
          final poses = <CoveragePose>[
            CoveragePose(position: vm.Vector3(1, 1.6, 0), time: 0),
            CoveragePose(position: vm.Vector3(1, 1.2, 0.1), time: 1),
          ];
          // gravity down = viewer (0,-9.81,0) → up = +Y.
          final gravity = vm.Vector3(0, -9.81, 0);
          c.updateCoverageInputs(poses: poses, gravityViewer: gravity);
          expect(c.coverageEnabled, isFalse);
          expect(c.coverageResult, isNull);
          c.setCoverageEnabled(true);
          expect(c.coverageEnabled, isTrue);
          var result = c.coverageResult!;
          expect(result.available, isTrue);
          expect(
            result.totalPointCount,
            2,
            reason: 'coverage uses full raw source, not the display subset',
          );
          expect(result.cells, isNotEmpty);
          expect(
            result.sufficientCount +
                result.weakCount +
                result.noEvidenceCount +
                result.unknownCount,
            result.cells.length,
          );
          expect(result.cellMeters, 1.0);
          expect(result.evaluationRangeMeters, greaterThanOrEqualTo(3.0));
          expect(result.baselineHeight.isFinite, isTrue);
          // Coverage never changes data/colours (static distance mode here).
          expect(c.renderedPointCount, 1);
          expect(c.displayPointCount, 1);
          expect(c.sourcePointCount, 2);
          expect(c.debugDynamicColorBuffer, isNull);
          // Recompute manually is idempotent for same inputs.
          final firstCounts = result.totalPointCount;
          c.refreshCoverageNow();
          result = c.coverageResult!;
          expect(result.totalPointCount, firstCounts);

          // Disable hides/clears result; re-enable recomputes.
          c.setCoverageEnabled(false);
          expect(c.coverageEnabled, isFalse);
          expect(c.coverageResult, isNull);
          c.setCoverageEnabled(true);
          expect(c.coverageResult, isNotNull);
          expect(c.coverageResult!.available, isTrue);

          // Old data without gravity → unavailable/grey reason; never fabricated.
          c.updateCoverageInputs(poses: poses, gravityViewer: null);
          c.refreshCoverageNow();
          result = c.coverageResult!;
          expect(result.available, isFalse);
          expect(result.reason, isNotEmpty);
          expect(result.cells, isEmpty);
          expect(result.sufficientCount, 0);
          expect(result.weakCount, 0);
          expect(result.noEvidenceCount, 0);
          expect(result.unknownCount, 0);

          // Gravity restored → available again; coverage still does not touch
          // point data (source/display/rendered counts unchanged).
          c.updateCoverageInputs(poses: poses, gravityViewer: gravity);
          c.refreshCoverageNow();
          expect(c.coverageResult!.available, isTrue);
          expect(c.sourcePointCount, 2);
          expect(c.displayPointCount, 1);
          expect(c.renderedPointCount, 1);
          c.setCoverageEnabled(false);
        },
      );
    },
  );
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
