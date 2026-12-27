> **v0.35 更正（用户 16:56 反馈）**：v0.34 的「继续选」为并集（加选）；用户反馈“在第一次选区上再选后仍显示第一次的区域、没有进一步操作”，故 v0.35 改为**交集/缩小**（保留第一次选区显示，继续画圈 → 取交集；空交集保留原选区并提示 `未选中新点`），并下调漫游默认速度/灵敏度。本文件保留为 v0.34 历史记录；当前行为见 [p2-17-refine-selection-fly-sensitivity](../p2-17-refine-selection-fly-sensitivity/README.md)。

# v0.34 — 测量选区可多次叠加（右侧中部）；移除「近看 1m」；漫游模式视野可调

> 用户 2026-12-27 15:41：
> ① 选区可以多次选择，在第一次基础上进一步选择；② 「近看」功能去掉（效果不好）；③ 选区按钮放到屏幕右侧中间；④ 漫游模式交互不好，建议在漫游基础上**视野可调**。

## 1. 选区可多次叠加（additive multi-region）

- 控制器新增多区域状态：`_selectionPolygons: List<List<Offset>>`、`_selectionAdditive`、`_selectionFilterSuppressed`；`_selectedIndices` 为所有已选区域的并集。
- 新增 `startSelectionMode({bool additive})` / `cancelSelectionMode()`：
  - 无选区时 `选区` → 普通新选区；
  - 已有选区时**继续选** → `additive:true`：**保留现有选区和计数**，绘制期间**暂时显示全量点云**（`_selectionFilterSuppressed` → `_selectedMask=null`，否则圈外点看不见没法继续选）；完成闭合圈 → 新区域命中点与原选区**并集**（`{...base, ...indices}` 排序），两个区域都保留；`_selectionPolygons` 追加该多边形；`选区完成：显示 union / total` → 短提示 `已选 N 点`。
  - 追加绘制中 `取消`/返回 → `cancelSelectionMode()`：退出绘制、**保留原选区**并恢复筛选（不会把第一次选区清掉）。
  - `clearSelection()` / `清除` 才真正清空所有区域、恢复全量；退出测量也清理全部选区。
  - 密度切换 / live 重载的选区重投影改为**多边形列表求并集**（`_computeUnionSelectionIndices` / `_reapplySelectionWithPredictedScale(polygons)`），多次选区在重投影后仍保留。
- 测量选点仍只考虑最终并集选区（`pickCandidatesAt` 尊重 `_selectedMask`）；追加选完 C 后可磁吸选点，A 仍在选区内。
- 测试（v0.34 选区，7 项测量测试通过）：第一次 A/B 选区 → C 未对准；`继续选` → 检查模式开启、旧选区/计数保留、HUD 隐藏、清除按钮让位；在 C 处画第二圈 → `selectedCount` 增加、C 候选恢复、A 仍可选；测 C→A = 5.000 m；`清除` 恢复全量/按钮回 `选区`；取消新绘制无残留；已有选区时取消追加 → 保留原选区计数；退出清理。

## 2. 移除「近看 1m」

- 删除页面 `measure-jump` 胶囊与 `_jumpNearCrosshair` 处理；删除控制器 `freeFlyJumpNearSources` 及 v0.33 近看测试；文档/README 标记 v0.33 的该功能已按反馈移除。
- 飞行「复位」胶囊从原来的选点上方（right:10,bottom:128）移到**左下**（left:12,bottom:10；雷达下方、D-pad 左侧），避免与右侧中部选区按钮冲突。

## 3. 选区按钮移到屏幕右侧中部

- `measure-region` 从 bottom-left 移到**右侧中部**（`right:10, top:0, bottom:0 → Center`）：
  - 无选区：`选区`；已有选区：`继续选`；下方多一个 `清除`（`measure-region-clear`）小胶囊，只有已有选区时出现。
  - 小悬浮窗打开时该组让位（隐藏）；关闭后恢复；绘制中 HUD 隐藏、只留顶部 `绘制选区` + `取消`。
  - 右侧布局（800×360 实测 canvas 800×237）：窗口胶囊 top-right 8..46；选区组（继续选 38 + gap5 + 清除 32 ≈ 75 高）垂直居中 ≈ 81..156；选点 FAB top ≈ 159（gap 5）；换一个在其左侧；飞行复位左下 193..227；互不重叠（1.3× 布局测试通过）。
- 选点 FAB、换一个、近看（已删）原位置不变；`measure-region-clear` 新增；原「清除选区」行为改由该按钮承担。

## 4. 漫游模式视野（FOV）可调

- 新增 `PcdMeasureFovControl`（`pcd_measure_widgets.dart`）：顶部状态胶囊下方的小深色胶囊 `视野 65°` + `−` / `+`（`measure-fov-dec` / `measure-fov-value` / `measure-fov-inc`），仅**漫游模式**显示；每次 ±5°，控制器 `setFirstPersonFov` 限幅 35°–85°；不退出漫游即时生效（第一人称投影 FOV 改变）。
- 页面：
  - 进入漫游：保存进入前 FOV（`_fovBeforeFly`）并以默认 65° 开始；
  - 飞行中 −/+ 调；`_changeMeasureFov` 更新标签；
  - 切回环绕 / 退出测量 / dispose：恢复 `_fovBeforeFly`（默认 65°）；环绕模式下 FOV 控件不显示、第一人称/环绕投影不受影响。
- 测试（v0.32 飞行测试扩展）：进入漫游 → 控件一键、标签 `视野 65°`、控制器 65；+ 两次 → 70/75；− 两次 → 65；切回环绕 → FOV 控件消失、`firstPersonFovDegrees == 65`；其余速度/长按/精调/复位/选点断言不变。

## 5. 测试/验证（v0.34）

- 测量测试 7 项全部通过（选区用例重写为多次叠加；移除近看 1m 用例；FOV 断言加入飞行用例）；PCD 查看器 27、live 34、scheduler 等全过。
- 全量 **408 tests all pass**（409 − 近看 1m 1 项；选区仍 1 项扩展覆盖）；`flutter analyze --no-pub`：No issues found；`dart format`：**116 files 0 changed**。
- 日志：`logs/full-test-408.log`、`logs/analyze.log`、`logs/format-check.log`、`logs/measure-7.log`、`logs/selection-additive.log`。
- 未真机测试：多次选区/显示全量再叠加的手势观感、大点云选区耗时、FOV 调整后的观感与舒适度；选区沿用屏幕空间闭合多边形；每次继续选都重新显示全量（完成后显示并集）；1.3× 布局仅 widget 测试；教程未做。
- 历史：v0.33 的「近看 1m」已按用户 15:41 反馈移除（p2-15 保留为历史记录）。

## 6. 改动文件

| 文件 | 改动 |
|---|---|
| `lib/viewer/point_cloud_viewer.dart` | 多区域选区：`_selectionPolygons`/`_selectionAdditive`/`_selectionFilterSuppressed`；`startSelectionMode`/`cancelSelectionMode`；并集完成；取消保留原选区；`_computeUnionSelectionIndices`；重投影/密度/重载按多边形列表求并集；`_syncSelectedMask` 在追加绘制时暂时显示全量；移除 `freeFlyJumpNearSources` |
| `lib/ui/library/pcd_measure_widgets.dart` | 新增 `PcdMeasureFovControl` / `_FovStepButton`（视野 65° −/+；35–85° 由 controller 限幅） |
| `lib/ui/library/pcd_viewer_page.dart` | 选区动作改为 additive/继续选 + 清除 + 取消保留原选区；`选区` 组移到右侧中部；移除近看按钮/处理；飞行复位移左下；FOV 保存/恢复/±5°；状态胶囊列加入 FOV 控件 |
| `test/files/pcd_measure_test.dart` | 选区用例重写为多次叠加/继续选/清除/取消保留；删除近看 1m 用例；飞行测试加入 FOV 调整/恢复断言 |
| `docs/evidence/phase2/p2-15-.../README.md` | 顶部注明 v0.34 已移除近看 1m、选区改为叠加/右侧中部（历史记录保留） |
| `README.md` / `docs/evidence/phase2/README.md` / `MD/PCD优化说明.md` | v0.34 说明、测试数 408 |
