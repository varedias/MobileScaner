import 'dart:async';
import 'dart:typed_data';

import 'package:ditredi/ditredi.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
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
        // largeCloud spans x 0.1–10.1 m, z -1–1 m, y=0 → 369 occupied 0.25 m
        // voxels (not 15,000 stride-sampled points as under the old budget).
        expect(c.displayPointCount, 369);
        expect(c.renderedPointCount, 369);
        expect(parser.calls, hasLength(1));

        c.camera.update(
          rotationX: 15,
          rotationY: 210,
          translation: const Offset(4, 4),
          userScale: 1.4,
        );

        // Denser: more of the same 30,000 source points are shown; the PCD is
        // NOT re-parsed and the camera/pivot stay put.
        c.setDisplayDensity(ViewerDensity.ultra);
        await _flush();
        expect(c.settings.density, ViewerDensity.ultra);
        expect(c.displayPointCount, 3267);
        expect(c.renderedPointCount, 3267);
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

        // Coarser: fewer representatives, still whole-area coverage.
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

        expect(c.settings.density, ViewerDensity.standard);
        c.setDisplayDensity(ViewerDensity.ultra);
        expect(c.settings.density, ViewerDensity.ultra);
        expect(parser.calls, isEmpty);

        await c.loadSnapshot('/fake/big.pcd');
        expect(parser.calls, hasLength(1));
        expect(c.sourcePointCount, 30000);
        expect(c.displayPointCount, 3267);

        c.setDisplayDensity(ViewerDensity.sparse);
        await _flush();
        expect(c.displayPointCount, 156);
        expect(parser.calls, hasLength(1));
        expect(c.sourcePointCount, 30000);
      },
    );

    test(
      'restoreDefaults: Capture defaults (standard density, trajectory on), selection off, widths restored, camera kept, no reload + message',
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
        c.setDisplayDensity(ViewerDensity.ultra);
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
        expect(c.settings.density, ViewerDensity.standard);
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
        expect(c.displayPointCount, 369);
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
        // 26,000 points in a wide new region (50 cm grid → all distinct at the
        // default 0.25 m voxels): every new voxel is represented and the old
        // three points remain visible — the display grows beyond the old
        // 12,000 cap instead of thinning the earlier model.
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

        // A new point inside an already-occupied voxel is ignored for display;
        // the older representative is kept (no replace/evict) while the raw
        // point is still retained for future density changes.
        c.appendLivePreviewPoints(
          _previewBytes(<List<double>>[
            <double>[0.10, 0.10, 0.10],
          ]),
          totalPoints: 26004,
        );
        await _flush();
        expect(c.displayPointCount, 26003);
        expect(c.sourcePointCount, 26004);
        expect(
          c.renderedPoints.first.position.x,
          0.0,
          reason: 'old origin representative stays',
        );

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
        // standard 0.25 m → 2,307 occupied voxels incl. the 3 old points.
        expect(c.displayPointCount, 2307);
        expect(c.sourcePointCount, 10003);
        expect(c.isLivePreview, isTrue);

        c.camera.update(userScale: 4.2, rotationX: 18);

        // Finer: all 10,000 grid points are distinct at 0.08 m + 3 old → 10,003.
        c.setDisplayDensity(ViewerDensity.ultra);
        await _flush();
        expect(c.settings.density, ViewerDensity.ultra);
        expect(c.displayPointCount, 10003);
        expect(c.sourcePointCount, 10003);
        expect(c.renderedPointCount, 10003);
        expect(c.userScale, 4.2, reason: 'density change keeps camera');
        expect(c.rotationX, 18);
        expect(c.isLivePreview, isTrue);
        // Old points are still there after the finer re-sample.
        expect(
          c.renderedPoints.any(
            (p) =>
                p.position.x == 1.0 &&
                p.position.y == 3.0 &&
                p.position.z == -2.0,
          ),
          isTrue,
        );

        // Coarser: old + new area merged → 903 voxels; coverage retained, no
        // fallback to the old point-count/halving scheme.
        c.setDisplayDensity(ViewerDensity.sparse);
        await _flush();
        expect(c.displayPointCount, 903);
        expect(c.sourcePointCount, 10003);
        expect(c.renderedPoints.any((p) => p.position.x == 0.0), isTrue);
        expect(c.renderedPointCount, 903);

        // The raw points are still retained for another finer change.
        c.setDisplayDensity(ViewerDensity.standard);
        await _flush();
        expect(c.displayPointCount, 2307);
        expect(c.sourcePointCount, 10003);
        expect(c.userScale, 4.2);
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
