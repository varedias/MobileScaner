# v0.55 — 准星射线修正（不再命中坐标轴/旧旋转中心）＋点选旋转中心

> 本轮针对用户反馈：① 锁定后选到的点像是“坐标轴和平面的交点”，而不是“准星与平面的交点”；② 希望增加自己选定旋转轴中心的功能。**未真机验证、未提交、未推送 GitHub。**

## 1. 选点偏移的根因

查看器的自由环绕相机有两条不同的“相机”表示：

- 绘制/点击投影使用 `composeOrbitViewMatrix`，它把 `camera.translation`（平移手势）应用在投影矩阵里；
- v0.54 之前，`SurfaceSnapService.updateFromController` 仍用 `cameraWorldPositionSource + cameraForwardSource` 构造锁定时选点/分组用的 `CameraRay`。这两个 getter 只由旋转欧拉角和 `_pivotCenter` 决定，**不包含屏幕平移**。

结果是：在自由环绕模式下平移画面后，绘制出来的平面已经移到屏幕中心，但选点射线仍穿过旧旋转中心（初始时就是世界原点、RGB 坐标轴的交点）。因此看起来像“选到了坐标轴和平面的交点”，而不是准星下的点。类似的缓存也使用这对旧的 eye/forward，只把微小旋转视为“几乎没动”，平移后可能复用旧预览。

### 1.1 修复

`PointCloudViewerController.cameraRayThroughScreen(Offset screenPoint)`：

1. 用与绘制完全相同的 `_buildProjectionMatrix()`（Orbit 走 `composeOrbitViewMatrix`，第一人称/free-fly 走 `buildFirstPersonCameraMatrix`）；
2. 对矩阵求逆，把屏幕中心（或任意 `screenPoint`）反投影到投影深度 z=0 和 z=1 两个位置；
3. 两点连线得到真实射线方向；
4. 第一人称/free-fly 的射线原点使用真实相机位置；Orbit 使用投影深度点沿射线向后退 `orbitDistance` 的位置，保证可见场景点在射线上有正的参数 `t`，不会因取反被丢弃；
5. 转回 source/PCD 坐标，得到 `(originSource, directionSource)`。

`SurfaceSnapService.updateFromController` 现在统一使用这条射线：

- 作为选点/锁定预览的 `CameraRay`；
- 作为分组 `CameraDepthAxis` 的中心射线；
- 作为 `_ViewSignature` 的 eye/forward（因此平移/旋转/旋转中心变化会使旧的微小运动缓存失效）。

选点最终仍以 `region.containsDisplayIndex` 过滤连通区域成员，再在局部真实点中取离该射线最近的点；不会伪造平面投影点。锁定界面的所有尺寸/上下文中，平移后的准星现在与真实射线一致。

### 1.2 验证

- 控制器测试：把 y=0 平面上的一个偏轴目标通过轨道平移移到画布中心，`cameraRayThroughScreen(center)` 与平面的交点回到该目标；旧 rig 射线与目标相距 > 0.1m（证明旧 bug 存在）。
- 同一测试还覆盖透视投影（投影变换的齐次 w），平移后反算交点仍回到目标。
- 锁定区域测试：先锁定 y=0 平面，再把画面平移，使远离旋转中心的平面位置落在准星；用 `SurfaceSnapService` 刷新后选中的是平移后准星附近的真实成员，而不是旧 pivot/坐标轴交点。

## 2. 点选旋转中心

### 2.1 交互

保留原双击设置旋转中心的行为，另加一次性“点选旋转中心”模式：

- 控制器新增 `pivotPickMode`、`beginPivotPick()`、`cancelPivotPick()`；
- `beginPivotPick` 仅对自由 Orbit 相机开放；第一人称/free-fly（相机位置本身即观察点，旋转中心就是相机）和自由选区绘制中不允许；
- 激活后，`PointCloudViewer` 的 `onTapUp` 优先把下一次单击交给 `pickPivotAt(details.localPosition)`，并**消费该次手势**，不会同时触发宿主 `onTap`/测量快速选点；双击识别暂时关闭，避免与模式冲突；
- 单击命中显示点（最近显示点采样，屏幕半径沿用 `kViewerPickRadius=30px`）后更新 `_pivotCenter`、重建场景边界和渲染；失败则保留模式，提示“旋转中心未命中点，请点击更靠近点云区域的位置”；
- 取消、成功、数据加载/清空、新实时会话、进入选区、旋转中心归零都会退出该模式。

### 2.2 入口

- **地图工具 → 旋转中心**：新增 `viewer-pick-pivot` 按钮“点选旋转中心”，点击后关闭面板，下一次点击画布设为中心；第一人称/飞行或选区模式下禁用。
- **测量 HUD**：新增 `measure-pick-pivot`（“设旋转中心”/“点击画面…”），只在自由 Orbit 且测量界面可用时显示；提示文本进入测量 HUD 的 hint，不使用会遮挡 HUD 的 SnackBar。
- 原 `viewer-reset-pivot`（旋转中心归零）、双击选点、当前旋转中心坐标显示和 `viewer-pivot-current` 保留。

### 2.3 限制

- 旋转中心只能基于**当前显示的最近点**选择，不会选择空白处或平面投影点；屏幕附近 30px 内没有显示点时会提示重试。
- 第一人称/free-fly 视角不能设置独立的 Orbit 旋转中心；需要回到自由环绕视角。
- 选中心模式只接受下一次画布点击；点击面板/控件或取消不算场景点击。没有新增数字坐标输入框。
- 旋转中心变化后，测量缓存会失效并在下一轮刷新；已提交的测量结果保留。

## 3. 验证

- 新增/更新：
  - `point_cloud_viewer_controller_test.dart`：轨道平移后中心射线回到准星目标（正交＋透视）；
  - `locked_region_pick_test.dart`：锁定区域平移后按准星射线选中真实点，不再选中旧 pivot/坐标轴附近；
  - `point_cloud_viewer_widget_test.dart`：点选模式下一次单击设置中心、消费宿主 tap、未命中保持模式、取消退出；
  - `pcd_measure_test.dart`：测量 HUD 的 `measure-pick-pivot` 进入点选模式，点击平面设中心并退出模式。
- 回归全量 `flutter test --no-pub`：**654 pass**；`test/picking`：**116 pass**；`test/files/pcd_measure_test.dart`：**25 pass**；`test/point_cloud_viewer_controller_test.dart`：**33 pass**；`test/point_cloud_viewer_widget_test.dart`：**10 pass**；`flutter analyze --no-pub`：无问题；格式检查 **157 个 Dart 文件，0 处改动**；本地 debug APK 构建成功。

## 4. 关键文件

- `lib/viewer/point_cloud_viewer.dart`：投影矩阵反算准星射线、`pivotPickMode`/点选旋转中心状态、手势消费与生命周期；
- `lib/picking/surface_snap_service.dart`：使用真实准星射线，缓存签名/深度轴/锁定选点一致；
- `lib/ui/map_tools_panel.dart`：地图工具“点选旋转中心”入口；
- `lib/ui/library/pcd_viewer_page.dart`：测量 HUD 旋转中心按钮与提示；
- 测试：`test/point_cloud_viewer_controller_test.dart`、`test/picking/locked_region_pick_test.dart`、`test/point_cloud_viewer_widget_test.dart`、`test/files/pcd_measure_test.dart`。
