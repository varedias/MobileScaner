import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/theme.dart';
import 'package:pointtrail_flutter/ui/viewer_settings_page.dart';
import 'package:pointtrail_flutter/ui/widgets/panel_widgets.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:pointtrail_flutter/viewer/viewer_color_pipeline.dart';
import 'package:pointtrail_flutter/viewer/viewer_pose.dart';
import 'package:pointtrail_flutter/viewer/viewer_settings.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

void main() {
  group('ViewerSettings defaults & copyWith', () {
    test(
      'Capture defaults: 1.2 px, distance colouring, pure black, axes + trajectory on, highest (ultra) voxel density',
      () {
        const s = ViewerSettings.defaults;
        expect(s.pointWidth, 1.2);
        expect(s.colorMode, ViewerColorMode.distance);
        expect(s.background, ViewerBackground.black);
        expect(s.showAxes, isTrue);
        expect(s.showTrajectory, isTrue);
        // v0.24：默认密度改为最高档「超密 0.08m」（边界 / 表面更清晰）；
        // 四档仍为 稀疏 / 标准 / 密集 / 超密，没有新增档位。
        expect(s.density, ViewerDensity.ultra);
        expect(kViewerDefaultDensity, ViewerDensity.ultra);
        expect(kViewerDefaultPointWidth, 1.2);
        // Density is spatial (voxel spacing, metres) — never a point-count cap.
        expect(ViewerDensity.sparse.voxelMeters, 0.40);
        expect(ViewerDensity.standard.voxelMeters, 0.25);
        expect(ViewerDensity.dense.voxelMeters, 0.15);
        expect(ViewerDensity.ultra.voxelMeters, 0.08);
        expect(ViewerDensity.values, <ViewerDensity>[
          ViewerDensity.sparse,
          ViewerDensity.standard,
          ViewerDensity.dense,
          ViewerDensity.ultra,
        ]);
        expect(kViewerSnapshotInterval, const Duration(milliseconds: 2000));
        expect(kViewerSnapshotFileName, 'pointtrail_viewer_snapshot.pcd');
        expect(ViewerBackground.black.colorValue, 0xFF000000);
        expect(ViewerBackground.deepBlue.colorValue, 0xFF060B12);
      },
    );

    test(
      'copyWith snaps point width to 0.1 steps; copies density & trajectory',
      () {
        const s = ViewerSettings.defaults;
        expect(s.copyWith(pointWidth: 2.34).pointWidth, 2.3);
        expect(s.copyWith(pointWidth: 4.96).pointWidth, 5.0);
        expect(s.copyWith(pointWidth: 0.2).pointWidth, 1.0);
        expect(s.copyWith(pointWidth: double.nan).pointWidth, 1.2);
        expect(
          s.copyWith(density: ViewerDensity.sparse).density,
          ViewerDensity.sparse,
        );
        expect(s.copyWith(showTrajectory: false).showTrajectory, isFalse);

        final custom = s.copyWith(
          pointWidth: 3.0,
          colorMode: ViewerColorMode.height,
          background: ViewerBackground.deepBlue,
          showAxes: false,
          showTrajectory: false,
          density: ViewerDensity.ultra,
        );
        expect(custom.pointWidth, 3.0);
        expect(custom.colorMode, ViewerColorMode.height);
        expect(custom.background, ViewerBackground.deepBlue);
        expect(custom.showAxes, isFalse);
        expect(custom.showTrajectory, isFalse);
        expect(custom.density, ViewerDensity.ultra);
        expect(custom, isNot(s));
        expect(custom, custom.copyWith());
        expect(custom.hashCode, custom.copyWith().hashCode);
        expect(const ViewerSettings().toString(), contains('width: 1.2'));
        expect(custom.toString(), contains('density: ultra'));
        expect(custom.toString(), contains('trajectory: false'));
      },
    );

    test('snap point-width helper', () {
      expect(snapViewerPointWidth(1.0), 1.0);
      expect(snapViewerPointWidth(1.25), 1.3);
      expect(snapViewerPointWidth(5.0), 5.0);
      expect(snapViewerPointWidth(9.0), 5.0);
    });

    test('enum labels', () {
      expect(ViewerColorMode.distance.label, '距离着色');
      expect(ViewerColorMode.height.label, '高度着色');
      expect(ViewerColorMode.flat.label, '单色');
      // v0.26：着色模式合并回 3 种（距离 / 高度 / 单色）；0.25 的独立
      // 「相机距离」已并入默认的「距离着色」（动态相机距离色带），不再有该芯片。
      expect(ViewerColorMode.values, <ViewerColorMode>[
        ViewerColorMode.distance,
        ViewerColorMode.height,
        ViewerColorMode.flat,
      ]);
      expect(
        ViewerColorMode.values.any((m) => m.name == 'cameraDistance'),
        isFalse,
      );
      expect(ViewerBackground.black.label, '纯黑');
      expect(ViewerBackground.deepBlue.label, '深蓝');
      expect(ViewerDensity.sparse.chipLabel, '稀疏 0.40m');
      expect(ViewerDensity.standard.chipLabel, '标准 0.25m');
      expect(ViewerDensity.dense.chipLabel, '密集 0.15m');
      expect(ViewerDensity.ultra.chipLabel, '超密 0.08m');
    });
  });

  group('colour mapping (v0.26 dynamic camera-distance ramp)', () {
    test(
      'distance colour: 5-stop vivid yellow→cyan→blue→lighter blue→light blue ramp (no HSV blue→red rainbow)',
      () {
        // 0.26 起「距离着色」= 渲染层动态相机距离色带；旧的径向
        // viewerDistanceColor（HSV 蓝→红）不再用于距离着色。5 个色标依次为
        // 亮黄 / 青桥 / 饱和蓝 / 浅一档蓝 / 浅蓝，全部不透明。
        expect(kDistanceLegendColors, <int>[
          0xFFFFE600,
          0xFF4AEBFF,
          0xFF1E6BFF,
          0xFF66B0FF,
          0xFFAFD6FF,
        ]);
        expect(CameraDistanceColors.legendArgb, kDistanceLegendColors);
        expect(CameraDistanceColors.at(0.0), 0xFFFFE600);
        expect(CameraDistanceColors.at(1.0), 0xFFAFD6FF);
        expect(CameraDistanceColors.at(0.22), 0xFF4AEBFF);
        expect(CameraDistanceColors.at(0.50), 0xFF1E6BFF);
        expect(CameraDistanceColors.at(0.78), 0xFF66B0FF);
        // 端外 / 非有限值安全夹紧到 [0,1]；始终不透明。
        expect(CameraDistanceColors.at(-3), CameraDistanceColors.at(0));
        expect(CameraDistanceColors.at(9), CameraDistanceColors.at(1));
        expect(CameraDistanceColors.at(double.nan), CameraDistanceColors.at(0));
        for (final t in const <double>[0.0, 0.1, 0.35, 0.5, 0.66, 0.9, 1.0]) {
          final argb = CameraDistanceColors.at(t);
          expect((argb >> 24) & 0xFF, 0xFF, reason: 't=$t 应不透明');
        }
        // 近亮黄 ≠ 远浅蓝（不是旧的红→蓝径向映射）。
        expect(
          CameraDistanceColors.at(0.0),
          isNot(CameraDistanceColors.at(1.0)),
        );
      },
    );

    test('height colour interpolates teal → orange', () {
      expect(viewerHeightColor(0.0), const Color(0xFF1FC7D9));
      expect(viewerHeightColor(1.0), const Color(0xFFFFA63B));
      expect(viewerHeightColor(-1.0), const Color(0xFF1FC7D9));
      expect(viewerHeightColor(2.0), const Color(0xFFFFA63B));
      final mid = viewerHeightColor(0.5);
      expect(mid, isNot(viewerHeightColor(0.0)));
      expect(mid, isNot(viewerHeightColor(1.0)));
    });
  });

  group('viewer legend', () {
    test(
      'distance: v0.26 text 近亮黄 → 蓝 → 远浅蓝 + 5 vivid ramp stops + 近/远 labels (no metres)',
      () {
        final legend = viewerLegendFor(
          mode: ViewerColorMode.distance,
          minDistance: 0.0,
          maxDistance: 37.912,
          zMin: -4.46,
          zMax: 37.91,
        );
        expect(legend.text, '距离着色 · 近亮黄 → 蓝 → 远浅蓝');
        expect(legend.colors, kDistanceLegendColors);
        expect(legend.colors, hasLength(5));
        expect(legend.colors.first, 0xFFFFE600);
        expect(legend.colors.last, 0xFFAFD6FF);
        expect(legend.lowLabel, '近');
        expect(legend.highLabel, '远');
        // 动态锚点：与 min/max 输入无关（不再显示固定米数阈值）。
        expect(
          legend,
          viewerLegendFor(
            mode: ViewerColorMode.distance,
            minDistance: 5,
            maxDistance: 99,
            zMin: -5,
            zMax: 99,
          ),
        );
      },
    );

    test('height: Z height text + teal→orange gradient, no end labels', () {
      final legend = viewerLegendFor(
        mode: ViewerColorMode.height,
        minDistance: 1.0,
        maxDistance: 9.0,
        zMin: -4.46,
        zMax: 37.91,
      );
      expect(legend.text, 'Z 高度 · -4.46 ~ 37.91 m');
      expect(legend.colors, <int>[0xFF1FC7D9, 0xFFFFA63B]);
      expect(legend.lowLabel, isNull);
      expect(legend.highLabel, isNull);
    });

    test('flat: solid white legend', () {
      final legend = viewerLegendFor(
        mode: ViewerColorMode.flat,
        minDistance: 0,
        maxDistance: 1,
        zMin: 0,
        zMax: 1,
      );
      expect(legend.text, '单色 · #FFFFFF');
      expect(legend.colors, <int>[0xFFFFFFFF, 0xFFFFFFFF]);
      expect(
        legend,
        viewerLegendFor(
          mode: ViewerColorMode.flat,
          minDistance: 5,
          maxDistance: 99,
          zMin: -5,
          zMax: 99,
        ),
      );
      expect(
        legend,
        isNot(
          viewerLegendFor(
            mode: ViewerColorMode.distance,
            minDistance: 0,
            maxDistance: 1,
            zMin: 0,
            zMax: 1,
          ),
        ),
      );
    });
  });

  group(
    'v0.24–0.26 density / projection / first-person / focus defaults (controller)',
    () {
      test(
        'free orbit defaults: ultra density + orthographic; setPerspective only flips projection; restoreDefaults resets both',
        () async {
          final c = PointCloudViewerController();
          addTearDown(c.dispose);
          // 默认（自由 Orbit / 旧地图）：最高密度「超密 0.08m」+ 正交投影。
          expect(c.settings.density, ViewerDensity.ultra);
          expect(kViewerDefaultDensity, ViewerDensity.ultra);
          expect(c.perspective, isFalse);
          expect(c.poseCameraActive, isFalse);
          // v0.26：Focus 默认半径 1.2m（旧 0.6m）。
          expect(kViewerFocusDefaultRadiusMeters, 1.2);
          expect(c.focusState.radiusMeters, 1.2);

          c.setPerspective(true);
          expect(c.perspective, isTrue);
          expect(c.settings.density, ViewerDensity.ultra, reason: '投影切换不影响密度');
          expect(c.settings.colorMode, ViewerColorMode.distance);
          // 幂等：重复设置同一值无副作用。
          c.setPerspective(true);
          expect(c.perspective, isTrue);
          c.setPerspective(false);
          expect(c.perspective, isFalse);

          // 改非默认显示设置 + 透视 → 恢复默认：回超密、回正交。
          c.setPerspective(true);
          c.setDisplayDensity(ViewerDensity.sparse);
          c.setColorMode(ViewerColorMode.height);
          c.setShowAxes(false);
          await c.restoreDefaults();
          expect(c.perspective, isFalse, reason: '自由 Orbit 恢复默认重置为正交投影');
          expect(c.settings.density, ViewerDensity.ultra);
          expect(c.settings.colorMode, ViewerColorMode.distance);
          expect(c.settings.showAxes, isTrue);
          expect(c.focusState.radiusMeters, 1.2);
        },
      );

      test(
        'first-person: activatePostDevicePose → origin-first-person + perspective (FOV 65°); setPerspective switches first-person projection; restoreDefaults → first-person perspective; free orbit keeps its own ortho default',
        () async {
          final c = PointCloudViewerController();
          addTearDown(c.dispose);
          final pose = ViewerDevicePose(
            position: vm.Vector3(2.0, 1.0, 0.5),
            orientation: vm.Quaternion.identity(),
            gravityWorld: vm.Vector3(0, 0, -9.81),
            timestamp: 1.0,
          );
          expect(c.activatePostDevicePose(pose), isTrue);
          // 原点第一人称：相机在 (0,0,0)，朝向来自末位姿；非设备跟随。
          expect(c.firstPersonActive, isTrue);
          expect(c.poseCameraActive, isTrue);
          expect(c.hasDevicePose, isTrue);
          expect(c.followEnabled, isTrue);
          expect(c.firstPersonAtOrigin, isTrue);
          expect(c.firstPersonFollowingDevice, isFalse);
          expect(c.followActive, isFalse);
          expect(c.pivotViewer.length, closeTo(0, 1e-9));
          expect(c.pivotSource.length, closeTo(0, 1e-9));
          expect(c.cameraWorldPositionViewer.length, closeTo(0, 1e-9));
          expect(c.cameraWorldPositionSource.length, closeTo(0, 1e-9));
          expect(c.firstPersonCameraPose, isNotNull);
          expect(c.firstPersonCameraPose!.position.length, closeTo(0, 1e-9));
          // 设备位姿仍记录真实末位姿位置（供方向 / 参考）。
          expect(c.deviceCameraPose, isNotNull);
          expect(c.deviceCameraPose!.position.x, closeTo(2.0, 1e-6));
          expect(c.deviceCameraPose!.position.y, closeTo(0.5, 1e-6));
          expect(c.deviceCameraPose!.position.z, closeTo(-1.0, 1e-6));
          // 第一人称默认透视（FOV 65°）+ 默认基线缩放 3.0×；与自由 Orbit 的
          // 正交默认互相独立。
          expect(c.perspective, isTrue);
          expect(c.firstPersonPerspectiveActive, isTrue);
          expect(c.firstPersonFovDegrees, 65.0);
          expect(c.userScale, kViewerDefaultUserScale);
          // 第一人称下切换透视开关：只影响第一人称偏好。
          c.setPerspective(false);
          expect(c.perspective, isFalse);
          expect(c.firstPersonPerspectiveActive, isFalse);
          expect(c.poseCameraActive, isTrue, reason: '切换投影不退出第一人称');
          c.setPerspective(true);
          expect(c.perspective, isTrue);

          // 第一人称下恢复默认 → 透视（默认开）+ 超密 + 距离着色；仍在第一人称。
          c.setPerspective(false);
          c.setDisplayDensity(ViewerDensity.sparse);
          c.setColorMode(ViewerColorMode.height);
          await c.restoreDefaults();
          expect(c.firstPersonActive, isTrue);
          expect(c.perspective, isTrue, reason: '第一人称恢复默认 → 透视默认开');
          expect(c.settings.density, ViewerDensity.ultra);
          expect(c.settings.colorMode, ViewerColorMode.distance);

          // 手动离开第一人称 → 自由 Orbit：正交默认（其自身偏好仍为默认 false）；
          // 恢复默认回正交；重新进入第一人称 → 第一人称偏好（true）仍保留。
          c.setFollowEnabled(false);
          expect(c.firstPersonActive, isFalse);
          expect(c.hasDevicePose, isTrue);
          expect(c.perspective, isFalse, reason: '自由 Orbit 默认正交');
          await c.restoreDefaults();
          expect(c.perspective, isFalse);
          c.setFollowEnabled(true);
          expect(c.firstPersonActive, isTrue);
          expect(c.firstPersonAtOrigin, isTrue);
          expect(c.perspective, isTrue, reason: '回到第一人称恢复其透视偏好');
        },
      );
    },
  );

  group('ViewerSettingsPanel · 透视投影开关（回看「显示」与实时完整面板）', () {
    testWidgets(
      '两种布局都含「透视投影」行且默认关（正交）；整行 / 装饰 Switch 单击只切换一次；切密度 / 着色 / 背景后保持；恢复默认回正交 + 超密',
      (tester) async {
        for (final includeMapTools in const <bool>[false, true]) {
          final c = PointCloudViewerController();
          addTearDown(c.dispose);
          await _pumpPanel(
            tester,
            c,
            includeMapTools: includeMapTools,
            label: includeMapTools ? 'full' : 'display',
          );
          expect(tester.takeException(), isNull, reason: '$includeMapTools 首帧');

          // 既有显示开关保留。
          expect(find.text('透视投影'), findsOneWidget);
          expect(
            find.byKey(const ValueKey<String>('viewer-toggle-axes')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey<String>('viewer-toggle-trajectory')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey<String>('viewer-toggle-perspective')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey<String>('viewer-point-width-slider')),
            findsOneWidget,
          );
          // 默认正交（关）：模式文字「正交」、说明「关：正交（边界更清晰）」、
          // Switch 关；控制器 perspective = false。
          final rowFinder = find.byKey(
            const ValueKey<String>('viewer-toggle-perspective'),
          );
          final switchFinder = find.descendant(
            of: rowFinder,
            matching: find.byType(Switch),
          );
          expect(tester.widget<Switch>(switchFinder).value, isFalse);
          expect(c.perspective, isFalse);
          expect(find.text('正交'), findsOneWidget);
          expect(find.text('透视'), findsNothing);
          expect(find.text('关：正交（边界更清晰）'), findsOneWidget);
          // 装饰性 Switch 包在 IgnorePointer 里（点击穿透到整行，只切一次）。
          expect(
            find.descendant(
              of: rowFinder,
              matching: find.byType(IgnorePointer),
            ),
            findsWidgets,
          );
          // v0.26 着色：只 3 个芯片（距离 / 高度 / 单色），由枚举自动生成；
          // 0.25 的「相机距离 / 相机距离芯片」已移除并并入默认距离着色。
          for (final mode in const <String>['distance', 'height', 'flat']) {
            expect(
              find.byKey(ValueKey<String>('viewer-color-$mode')),
              findsOneWidget,
              reason: 'viewer-color-$mode',
            );
          }
          expect(
            find.byKey(const ValueKey<String>('viewer-color-cameraDistance')),
            findsNothing,
          );
          expect(find.text('相机距离'), findsNothing);
          expect(find.textContaining('%'), findsNothing, reason: '无百分比');
          expect(find.textContaining('热力'), findsNothing);
          expect(
            find.byKey(const ValueKey<String>('viewer-coverage-toggle')),
            findsNothing,
          );
          expect(
            tester
                .widget<PtChoiceChip>(
                  find.byKey(const ValueKey<String>('viewer-color-distance')),
                )
                .selected,
            isTrue,
            reason: '默认仍为距离着色（0.26 动态相机距离色带）',
          );
          // 默认密度：超密 0.08m 选中，其它三档未选中；四档仍只有 4 个。
          expect(
            tester
                .widget<PtChoiceChip>(
                  find.byKey(const ValueKey<String>('viewer-density-ultra')),
                )
                .selected,
            isTrue,
          );
          for (final other in const <String>['sparse', 'standard', 'dense']) {
            expect(
              tester
                  .widget<PtChoiceChip>(
                    find.byKey(ValueKey<String>('viewer-density-$other')),
                  )
                  .selected,
              isFalse,
              reason: other,
            );
          }
          expect(find.text('超密 0.08m'), findsOneWidget);
          // 恢复默认在两种布局都有；地图操作的归属保持 v0.22 的拆分。
          expect(
            find.byKey(const ValueKey<String>('viewer-reset-defaults')),
            findsOneWidget,
          );
          if (includeMapTools) {
            // 完整面板（实时页）：选区 / 旋转中心 / 数据概览仍在。
            expect(
              find.byKey(const ValueKey<String>('viewer-selection-toggle')),
              findsOneWidget,
            );
            expect(
              find.byKey(const ValueKey<String>('viewer-reset-pivot')),
              findsOneWidget,
            );
            expect(
              find.byKey(const ValueKey<String>('viewer-info-source')),
              findsOneWidget,
            );
          } else {
            // 回看「显示」：地图操作不在。
            for (final moved in const <String>[
              'viewer-selection-toggle',
              'viewer-reset-pivot',
              'viewer-info-source',
              'viewer-info-display',
              'viewer-info-render',
              'viewer-info-pivot',
            ]) {
              expect(
                find.byKey(ValueKey<String>(moved)),
                findsNothing,
                reason: '显示面板不应包含 $moved',
              );
            }
            expect(find.text('自由选区'), findsNothing);
            expect(find.text('数据概览'), findsNothing);
          }

          // 1) 点整行标题 → 透视开（切换一次）；模式文字 / 说明 / Switch 同步。
          await tester.tap(find.text('透视投影'));
          await tester.pump();
          expect(c.perspective, isTrue);
          expect(tester.widget<Switch>(switchFinder).value, isTrue);
          expect(find.text('透视'), findsOneWidget);
          expect(find.text('正交'), findsNothing);
          expect(find.text('开：透视（近大远小）'), findsOneWidget);
          expect(find.text('关：正交（边界更清晰）'), findsNothing);
          // 投影开关只改投影：其余设置 / 密度仍为默认超密。
          expect(c.settings.density, ViewerDensity.ultra);
          expect(c.settings.pointWidth, 1.2);
          expect(c.settings.colorMode, ViewerColorMode.distance);
          expect(c.settings.showAxes, isTrue);
          expect(c.settings.showTrajectory, isTrue);

          // 2) 点装饰性 Switch 本身 → 只切一次 → 回到正交（不会双切换）。
          await tester.tap(switchFinder);
          await tester.pump();
          expect(c.perspective, isFalse);
          expect(tester.widget<Switch>(switchFinder).value, isFalse);
          expect(find.text('正交'), findsOneWidget);
          expect(find.text('关：正交（边界更清晰）'), findsOneWidget);

          // 3) 再点整行 → 透视开；随后切密度 / 着色 / 背景，投影状态保持。
          await tester.tap(find.text('透视投影'));
          await tester.pump();
          expect(c.perspective, isTrue);
          await _tapPanelChip(tester, 'viewer-density-sparse');
          expect(c.settings.density, ViewerDensity.sparse);
          expect(c.perspective, isTrue, reason: '切密度不应丢失透视投影状态');
          expect(tester.widget<Switch>(switchFinder).value, isTrue);
          await _tapPanelChip(tester, 'viewer-color-height');
          expect(c.settings.colorMode, ViewerColorMode.height);
          expect(c.perspective, isTrue, reason: '切着色不应丢失透视投影状态');
          // 切到单色 → 立即生效（两种布局都含该芯片）；透视 / 密度保持。
          await _tapPanelChip(tester, 'viewer-color-flat');
          expect(c.settings.colorMode, ViewerColorMode.flat);
          expect(c.perspective, isTrue, reason: '切到单色不应丢失透视投影状态');
          expect(c.settings.density, ViewerDensity.sparse);
          expect(
            tester
                .widget<PtChoiceChip>(
                  find.byKey(const ValueKey<String>('viewer-color-flat')),
                )
                .selected,
            isTrue,
          );
          await _tapPanelChip(tester, 'viewer-bg-deepBlue');
          expect(c.settings.background, ViewerBackground.deepBlue);
          expect(c.perspective, isTrue, reason: '切背景不应丢失透视投影状态');
          expect(tester.widget<Switch>(switchFinder).value, isTrue);
          expect(find.text('透视'), findsOneWidget);

          // 4) 恢复默认（两种布局都有）：投影回正交 + 密度回超密 + 其余回默认。
          await _tapPanelChip(tester, 'viewer-reset-defaults');
          expect(c.perspective, isFalse, reason: '恢复默认重置为正交投影');
          expect(c.settings.density, ViewerDensity.ultra);
          expect(c.settings.colorMode, ViewerColorMode.distance);
          expect(c.settings.background, ViewerBackground.black);
          expect(c.settings.showAxes, isTrue);
          expect(tester.widget<Switch>(switchFinder).value, isFalse);
          expect(find.text('正交'), findsOneWidget);
          expect(find.text('关：正交（边界更清晰）'), findsOneWidget);
          expect(
            tester
                .widget<PtChoiceChip>(
                  find.byKey(const ValueKey<String>('viewer-density-ultra')),
                )
                .selected,
            isTrue,
          );
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets('360 宽 + 1.3× 字体：两种布局滚到底部（恢复默认）不溢出，透视投影行可点可用', (tester) async {
      for (final includeMapTools in const <bool>[false, true]) {
        final c = PointCloudViewerController();
        addTearDown(c.dispose);
        await _pumpPanel(
          tester,
          c,
          includeMapTools: includeMapTools,
          size: const Size(360, 640),
          textScale: 1.3,
          label: 'compact-${includeMapTools ? 'full' : 'display'}',
        );
        expect(tester.takeException(), isNull);
        final scrollable = find.descendant(
          of: find.byKey(const ValueKey<String>('viewer-settings-scroll')),
          matching: find.byType(Scrollable),
        );
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey<String>('viewer-reset-defaults')),
          140,
          scrollable: scrollable.first,
          maxScrolls: 40,
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey<String>('viewer-reset-defaults')),
          findsOneWidget,
        );
        // 透视投影行本身（1.3× 下标题 / 说明 / 模式 / Switch 不溢出）。
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey<String>('viewer-toggle-perspective')),
          -140,
          scrollable: scrollable.first,
          maxScrolls: 40,
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.text('透视投影'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey<String>('viewer-toggle-perspective')),
        );
        await tester.pump();
        expect(c.perspective, isTrue);
        expect(tester.takeException(), isNull);
      }
    });
  });
}

/// 把 [ViewerSettingsPanel] 放进一个固定尺寸的浅色 / 深色 Material 容器里，
/// 模拟浮窗（宽 360 / 默认高 720，可调 1.3× 字体）。
Future<void> _pumpPanel(
  WidgetTester tester,
  PointCloudViewerController controller, {
  required bool includeMapTools,
  Size size = const Size(360, 720),
  double textScale = 1.0,
  String label = 'panel',
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      key: ValueKey<String>('panel-$label-$includeMapTools'),
      debugShowCheckedModeBanner: false,
      theme: buildPointTrailTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        backgroundColor: const Color(0xFF101820),
        body: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: size.width,
            height: size.height,
            // 与宿主（回看页 / 实时建图页）一致：监听控制器变化后重建面板，
            // 让透视投影开关 / 模式文字 / 密度选中态跟随 controller 状态。
            child: ListenableBuilder(
              listenable: controller,
              builder: (context, _) => ViewerSettingsPanel(
                controller: controller,
                includeMapTools: includeMapTools,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

/// 点面板内带 key 的控件（先滚动到可见再点；用于密度 / 着色 / 背景 / 恢复默认）。
Future<void> _tapPanelChip(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey<String>(key));
  expect(finder, findsOneWidget, reason: 'missing panel key $key');
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump(const Duration(milliseconds: 80));
}
