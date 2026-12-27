> **v0.38 更正（用户 19:47 反馈）**：本文件的全屏三视图模式不符合用户预期，已**移除**；现为「主 3D 画面不变 + 两个局部俯视/侧视小屏 + 特征胶囊并入主界面」。P2 特征候选能力保留并并入新方案。本文件保留为 v0.37 历史记录；当前见 [p2-20-main-aux-pick-views](../p2-20-main-aux-pick-views/README.md)。

# v0.37 — P1 三视图选点模式 + P2 特征候选（极值 / 2D 轮廓凸包 / OBB 角点）

> 用户 2026-12-27 18:37 提出选点痛点与两个想法（特别点/拐角自动处理；独立三视图模式）；经审计后用户 18:?? 确认：「先推进 P1 和 P2」。
> P1 = 独立三视图选点模式；P2 = 低风险特征候选层（极值/凸包/OBB 角点，人工确认，不自动吸附）。**未做**：轮廓角点实验（2D 占据轮廓转角）、真正 3D 平面交线/拐角自动吸附（P3，先离线评估再议）。

## 1. P1 — 独立三视图选点模式

- 新文件 `lib/ui/library/pcd_three_view_picker.dart`：`PcdThreeViewPicker`（轻量 2D 投影选择器，不创建额外 3 个 `PointCloudViewerController`，不复制渲染管线）。
- **入口**：
  - 测量 HUD 左下浮动 `三视图` 胶囊（`measure-three-view`；漫游时位于复位胶囊上方 bottom:52，避免重叠；窗口打开/选区绘制中隐藏）；或
  - 小悬浮窗内 `三视图`（`measure-three-view-window`）。
  - 仅点选类工具（长度、角度、面积、高度场三点基准）；OBB/高度场水平基准/截面不需要选点，无入口。
- **数据**：
  - 打开时取 `controller.measurementSourcePoints(selectedOnly: _viewer.hasSelection)`：当前选区（若有）或全部 display 点，源世界坐标；**完整范围**用于命中/候选，不用 25k LOD；界面参考点按 stride 抽样 ≤~22k/视图，仅作视觉参考。
  - 重力对齐基：`up`（现有 upSource，回退 +Z）；`e1`=+X 投影到水平面（回退 +Y），`e2`=up×e1；三视图：**俯视 (u,v)**、**正视 (u,h)**、**侧视 (v,h)**；`h=p·up`，屏幕 y 向上为正。
  - 初始每视图 fit 到范围包围盒（padding 14）；每视图独立**单指拖动平移 + 双指缩放**（以焦点缩放，0.25×–40× 初始比例）。
- **交互**：
  - 点击任一视图：① 命中已列候选（14px）→ 切换该候选（**跨视图候选互证**）；② 命中特征标记（12px）→ 选该特征；③ 否则在该视图以点击点 22px 内搜索完整范围点，按屏幕距离排序（同时距按索引），最多 12 个候选。
  - 候选在**三个视图同时高亮**（同一点身份；当前氰色大环，其余橙色小环）；`换一个` 循环候选；`确认` 把当前候选源坐标送入原 `_addMeasurePoint` 草稿（与 3D 选点完全同一逻辑）。
  - 多选工具：长度/角度/三点基准在未完成前保持三视图模式、候选清空、步骤更新；完成（长度第2点/角度第3点/三点基准第3点）自动关闭并回到 3D 显示结果；**面积**不自动完成，继续留模式选点，`返回` 回 3D 后点底部中央 `完成`。
  - `返回`（`three-view-close`）只退出模式，不撤销已确认点；系统返回先关三视图；退出测量/进入测量会清理。
  - 顶部栏：`三视图选点 · 步骤`（`three-view-step`）、`特征`（`three-view-feature`）、`换一个`（`three-view-next`）、`确认`（`three-view-confirm`）、`返回`（`three-view-close`）；第二行候选/坐标（`three-view-candidate` / `three-view-coords`，源 X/Y/Z 两位小数）与微型图例 `◆ 特征 ● 候选`。面板 key `three-view-top/front/side`，角标 `俯视 水平面` / `正视 e1–高度` / `侧视 e2–高度`（纯标签，无教程长文）。
  - 三视图只改变**选点获取**；记录/计算/选区/漫游/FOV 不变。

## 2. P2 — 特征候选（可靠、人工确认）

- 进入三视图时一次性计算：
  1. **最高 / 最低**（沿 up 的实际 display 点，扫描范围）；
  2. **OBB 8 个角点**（`measureObbVolume(range, up)` 有效时；合成精确角点；顺序 bottom 4 + top 4）；
  3. **每视图 2D 凸包顶点**（在 ≤12k 抽样点上 Andrew 凸包；每视图最多 8 个实际点；与已有候选按 0.01m 去重）。
  - 特征总数上限 48；不自动选中/不自动吸附；仅作为可选项。
- 显示：三视图中**琥珀色菱形**（`◆`）；当前选中特征转氰色大菱形；候选仍为圆环。
- 选择：
  - 顶部 `特征` 按钮循环：`最高 → 最低 → OBB 1..8 → 俯视/正视/侧视轮廓…`；选中时 `three-view-candidate` 显示 `特征 · 最高` / `特征 · OBB 1` 等，`three-view-coords` 给出坐标；
  - 直接点击任一视图中的菱形（12px）也可选该特征；
  - `确认` 使用特征源坐标（OBB 角点为合成精确角；其余为实际点）。
- **未做**：2D 占据栅格/轮廓角点（P2 实验项）、3D 平面拟合/交线拐角自动吸附（P3）。理由：单视角+0.08m 体素+噪声下自动拐角误检风险高；先验证三视图 + 可靠特征候选。
- 说明：OBB 角点只有在 OBB 有效（非共线有效 2D 凸包）时存在；平面/线状点云可能无 OBB 角点。2D 凸包来自抽样，不保证覆盖所有极端；实际点与合成 OBB 角点均已支持。

## 3. 测试与验证（v0.37）

- 新增 2 项 widget 测试（`pcd_measure_test.dart`，测量共 11 项）：
  - **P1 消歧**：A(0,0,0)/B(0,0,0.5) 在俯视完全重合、C(1,0,0)；在俯视偏移 16px（避开 B 的最高特征 12px 命中区）点选 → `候选 1/2`；`换一个` 坐标在 Z=0.00/0.50 间切换；在**正视**点 B 的标记 → 坐标 `Z 0.50`；确认后三视图留在第 2 点、候选重置；返回 3D 选 C → 长度 **1.118 m**（B→C；若误选 A 会是 1.000 m），detail 高差 −0.500 m。
  - **P2 特征**：8 角点 2×1×0.5 盒；`特征` 循环：`最高`（(0,0,0.5)）→ `最低`（(0,0,0)）→ `OBB 1`（坐标与 `measureObbVolume(...).corners[0]` 完全一致，合成角点）；确认 OBB 角点进入长度第 1 点，三视图留在第 2 点；返回 3D 选 (2,1,0.5)，记录长度等于 OBB1→该点距离。
- 复测：P1/P2 单点通过；测量 11 项全过；几何 71 项不变；全量 **483 tests all pass**（481 + 2）；`flutter analyze --no-pub`：No issues；`dart format`：**120 files 0 changed**（新增 `pcd_three_view_picker.dart`）。
- 日志：`logs/full-test-483.log`、`logs/measure-widgets-11.log`、`logs/three-view-p1-p2.log`、`logs/analyze.log`、`logs/format-check.log`。
- 未真机/未性能基准：三视图打开时 O(n) 建 u/v/h 数组 + OBB（排序）；500k/1M 首次打开可能数百 ms；平移/双指缩放已实现但未做单独 widget 手势断言；三视图 800×360 由当前测试布局通过（未另做 1.3× 专项，面板自适应）；未做真实房间拐角体验对照。

## 4. 限制/后续

- 三视图仅点选工具；三视图内无 3D 小预览（返回 3D 可看已选点/结果）；横屏三栏，窄屏未专门设计。
- 特征候选是辅助，不是自动拐角识别：房间内凹角/斜角不一定有标记；OBB 角点为包围盒角（对非盒体可能不在物体表面）；2D 凸包只覆盖外轮廓，内角无候选。
- 若 P1/P2 真机验证“拐角仍难选”：下一步先做 P2 实验（正交视图 2D 占据轮廓 + 简化转角，仅高亮候选、默认关）评估误检；再决定是否做 3D 平面交线/拐角（P3）。
- 不改测量计算/记录/选区/漫游/FOV；记录仍仅内存；教程未做。

## 5. 改动文件

| 文件 | 改动 |
|---|---|
| `lib/ui/library/pcd_three_view_picker.dart`（新） | `ThreeViewTransform`（fit/toScreen/toData）；`PcdThreeViewPicker`：u/v/h 缓存、三视图 painter（参考点/候选环/特征菱形）、点击候选/特征/搜索、跨视图点选、平移/缩放、特征生成（最高/最低/ OBB 角点/2D 凸包）、顶栏与坐标读数 |
| `lib/ui/library/pcd_viewer_page.dart` | `_threeViewOpen/_threeViewPoints/_threeViewToken`；`_openThreeView/_closeThreeView/_onThreeViewConfirm`；`_addMeasurePoint` 返回是否完成；浮动 `measure-three-view` 与小窗 `measure-three-view-window` 入口；页面级 `Positioned.fill` 覆盖层；返回键优先关三视图 |
| `lib/ui/library/pcd_measure_widgets.dart` | 小窗增加 `onThreeView` / `三视图` 按钮（仅点选工具） |
| `test/files/pcd_measure_test.dart` | 新增 P1 消歧、P2 特征候选 2 项测试（imports g1_geometry/three-view picker） |
| `README.md` / `docs/evidence/phase2/README.md` / `MD/PCD优化说明.md` | v0.37 说明、483 tests、120 files |
