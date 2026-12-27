> **v0.34 更正（用户 15:41 反馈）**：本版本新增的「近看 1m」已按反馈**移除**；选区改为**可多次叠加**（继续选）、按钮移到**屏幕右侧中部**；漫游增加**视野可调**。本文件保留为 v0.33 历史记录，当前行为见 [p2-16-multi-region-fov](../p2-16-multi-region-fov/README.md)。

# v0.33 — 事后查看器默认不显示轨迹；测量模式自由选区；「近看 1m」跳到准星候选点集合附近第一人称

> 用户 2026-12-27 15:26：
> ① 代码推送到 GitHub；② PCD 事后查看器**默认不出现轨迹**；③ 测量模式提供**自由选区模式**，自己进行选区；④ 可**立即跳转到当前准心所对准的点集合附近，以第一人称距离该点集合 1m 左右**。

## 1. 事后 PCD 查看器：默认不出现轨迹

- `PcdViewerPage.initState`：`setPostViewMode(true)` 后调用 `_viewer.setShowTrajectory(false)`；侧车 `_trajectory.csv` 仍照常异步读取（`hasTrajectory` / `trajectoryPointCount` / 第一人称姿态数据保留），只是默认不绘制暖金折线 + 最新位姿标记。
- 概览「轨迹 N 点」事实也仅在 `hasTrajectory && settings.showTrajectory` 时出现（默认无「轨迹」事实；简洁）。
- `PointCloudViewerController.restoreDefaults()`：`_postViewMode` 时用 `ViewerSettings.defaults.copyWith(showTrajectory: false)` → 事后「恢复默认」仍不显示轨迹；live 默认不变。
- 用户可随时在「显示 → 轨迹」打开；打开后同一份侧车立即绘制（暖金折线/标记/概览事实出现）；关闭后数据保留但不再绘制、无事实；重载 PCD 时默认隐藏状态保持；手动开启后重载跟随新轨迹（测试覆盖）。
- 测试更新（PCD viewer 27 项全过）：原「默认显示轨迹」的用例改为默认隐藏 + 通过显示面板/接口打开后验证；新「轨迹开关」用例完整覆盖默认隐藏 → 打开 → 关闭 → 再开；`恢复默认` 预期 showTrajectory=false；保留原轨迹数据/持久化/不重载断言。
- 未改 live 的 `PointCloudViewer` 默认（仍 `showTrajectory=true`）；未删除侧车读取/轨迹数据。

## 2. 测量模式自由选区（自己选区）

- 新增悬浮胶囊 **`选区`**（`measure-region`，左下角；与左上雷达、右下选点/近看/复位错开）：
  - 无选区时点按 → 调用现有 `PointCloudViewer.toggleSelectionMode()` 进入自由绘制；测量 HUD/十字/雷达/选点/飞控全部隐藏，只显示顶部小条 `绘制选区` + `取消`（`measure-selection-cancel`）；单指在画布画闭合圈，松手自动完成筛选（复用原 viewer 自由选区算法）。
  - 选区完成后自动回到测量 HUD：按钮文字变 **`清除选区`**；顶部短提示 `已选 N 点`（`measure-hint`）；状态胶囊候选数/选点均基于选区。
  - 有选区时点 `清除选区` → `clearSelection()` 恢复全量显示，按钮回到 `选区`；再选需重新点 `选区`。
  - 选区绘制中可点 `取消` / 系统返回：清除模式，不留下选区。
  - 退出测量：自动清除选区/模式，恢复全量显示与常规工具/Focus（进入测量时也会清除旧选区，避免沿用工具选区意外过滤）。
- **候选/选点仅限选区内**：`PointCloudViewerController.pickCandidatesAt` 在 `_selectedMask` 生效时跳过未选中点（数据/display 数组仍全量，选区只是过滤）；因此：
  - 准星在选区外点（如测试中的 C）→ `未对准`，按 `选点` 不产生点；
  - 选区内可正常磁吸/换一个/选点/两点长度；
  - 清除选区后，圈外点重新可选。
- 选区时点云显示沿用原 viewer 的筛选渲染（仅选区内点可见；v0.31 post 静态全量策略对可见集合生效）。
- 文字精简：选区相关 viewer 消息在测量中不弹长 SnackBar（`自由选区已开启…`/`选区完成：显示 N / M 个点` 等 → 短提示 `已选 N 点` / `选区太小`）；测量中旋转中心 SnackBar 也不再弹出（避免遮住左下 `选区`/右侧 `近看 1m`）。
- 返回语义：测量中若正在选区 → 先取消选区；窗口开着 → 先收窗口；否则退出测量。

## 3. 「近看 1m」：跳到准星候选点集合附近的第一人称

- 新增 `PointCloudViewerController.freeFlyJumpNearSources(List<vm.Vector3> sourcePoints, {double distance = 1.0})`：
  - 目标 = 候选点集合（`pickCandidatesAt(准星中心, snapRadius, maxCandidates:12)`）源坐标 → viewer 轴 `(x, z, -y)` 的**均值中心**；
  - 若当前不在漫游飞行则 `beginFreeFly()`（保存原 Orbit/第一人称相机，退出测量仍还原原视角）；已在飞行则直接在当前位置计算；
  - 方向 = 目标 → 当前相机位置的单位向量（从用户原本观察的一侧靠近）；若相机已在目标内，回退 `(0, 0.35, 1)` 上方略俯视；
  - 新相机位置 = 目标 + 方向 × distance（1.0m，软夹在点云世界边界内）；朝向精确看向目标（yaw/pitch，pitch 限 ±85°）；
  - 该姿态成为新的 `复位` 姿态（`freeFlyResetView()` 回到跳转位；`endFreeFly()` 仍还原进入前的 Orbit/位姿视角）；
  - 返回 false 当无数据/无候选；不改点云/选点数据。
- 页面按钮：右下 **`近看 1m`** 胶囊（`measure-jump`，位于选点 FAB 上方；飞行模式下 `复位` 在其上方；窗口打开时隐藏）；环绕与漫游模式都可用。点它：
  - 取准星当前候选集合；无候选 → 短提示 `无候选点`；
  - 成功 → 自动进入/保持在漫游第一人称，收起小悬浮窗，切到飞控（D-pad/速度/精调/复位）；准星立即重新对准目标（候选刷新，`选点` 可用）；
  - 飞行中可再次 `近看 1m` 重新对当前准星集合跳转；`复位` 回最近一次跳转/进入位。
- 测试（新 v0.33 用例）：4 点云，初始准星候选集合中心 target；跳转后 `freeFlyActive=true`、`(position-target).length ≈ 1.0`（±0.12）、`forward·normalize(target-position) > 0.999`、候选仍可找；前进后 `复位` 回跳转位；飞行中再跳仍 ≈1m；确认选点进入第 2 点；退出恢复 Focus/释放飞控。

## 4. 测试/验证（v0.33）

- 新增 2 项测量测试（自由选区、近看 1m）；PCD viewer 27 项按默认隐藏轨迹更新/重写全部通过；live 34、measure 共 8、scheduler 等全过。
- 全量 **409 tests all pass**（407 + 2）；`flutter analyze --no-pub`：No issues found；`dart format`：**116 files 0 changed**。
- 日志：`logs/full-test-409.log`、`logs/analyze.log`、`logs/format-check.log`、`logs/measure-v033-2.log`、`logs/pcd-viewer-27.log`。
- 未真机测试：自由选区手势/选区后测量观感、近看 1m 的舒适距离/朝向、真实大点云选区计算耗时未在手机验证；1m 是候选集合中心距离（软夹边界可能导致略小于 1m）；选区为屏幕空间闭合多边形（沿用原有自由选区）；轨迹默认隐藏可用 显示→轨迹 打开；教程未做。

## 5. 改动文件

| 文件 | 改动 |
|---|---|
| `lib/viewer/point_cloud_viewer.dart` | `pickCandidatesAt` 尊重 `_selectedMask`（选区外不可选）；`restoreDefaults` post 模式 showTrajectory=false；新增 `freeFlyJumpNearSources`（候选集合中心、1m、朝向、进入/已漫游、复位位、边界夹取） |
| `lib/ui/library/pcd_viewer_page.dart` | 默认 `setShowTrajectory(false)`；概览轨迹事实条件 `&& showTrajectory`；测量中选区消息/SnackBar 精简（短提示、旋转中心抑制）；`_measureSelecting` + 选区流程/取消/清除/退出清理/返回语义；`_jumpNearCrosshair`；HUD：左下 `选区/清除选区`、右下 `近看 1m`、飞行 `复位` 上移、窗口开时隐藏；选区绘制小条 `绘制选区/取消`；选区/飞控/十字隐藏条件 |
| `test/files/pcd_viewer_page_test.dart` | 轨迹默认隐藏 + 显示面板打开/关闭/再开/重载/恢复默认/12/15 列侧车等 27 项更新；断言恢复默认后默认隐藏 |
| `test/files/pcd_measure_test.dart` | 新增 v0.33 自由选区与近看 1m 两项测试；其他测量用例保持通过 |
| `README.md` / `docs/evidence/phase2/README.md` / `MD/PCD优化说明.md` | v0.33 说明、测试数 409 |
