# v0.38 — 选点 UI 重做：主 3D 画面不变 + 两个局部俯视/侧视小屏；P2 特征候选并入主界面

> 用户 2026-12-27 19:47：上一版**全屏三视图**不符合预期；想要的是：选点时**主屏幕仍是原来的 PCD 查看器画面**，**加上两个小屏幕**分别显示**这个点（当前候选）的俯视图和侧视图**用于辅助判断。
> 因此 v0.37 的全屏 `PcdThreeViewPicker` 已移除（p2-19 保留为历史）；P2 特征候选（最高/最低/OBB 角点/2D 凸包顶点）保留并并入主界面：`特征` 胶囊 + 小屏菱形标记 + `换一个` 循环。

## 1. 新的选点布局（主 3D 保持不变）

- **主屏幕完全保留原 PCD 查看器**：3D 场景/相机/操作不变；左上雷达、十字准星、顶部状态胶囊、右上结果/窗口胶囊、右侧中部选区、右下选点 FAB、换一个、飞行 D-pad/复位/FOV、小悬浮窗、Focus/工具全部照旧；**不再有全屏三视图覆盖层**，不再有 `三视图` 入口。
- **两个小屏**（新 `lib/ui/library/pcd_pick_aux_views.dart` 的 `PcdPickAuxViews`，只读 `IgnorePointer`，不拦截主屏手势）：
  - 底部中央（D-pad 右侧、选点 FAB 左侧；800×360 window 模式 x≈293–507、y≈143–227，不遮准星中心/雷达/选区/窗口）。
  - **俯视**：重力对齐水平面 (e1,e2)，以当前候选为中心 ±**0.8m** 局部窗口；**侧视**：水平 e1 × up 高度，±0.8m。两小屏独立按窗口适配缩放；中心十字淡线、点云白点、当前候选氰色环、其它候选橙色环、P2 特征琥珀菱形（激活特征青色大菱形）。仅显示局部范围（±0.8m），不是全量正交地图。
  - 候选为空（未对准）时自动隐藏小屏；候选刷新/换一个/特征切换后小屏中心实时跟随。
  - 小屏数据：`controller.measurementSourcePoints(selectedOnly: _viewer.hasSelection)`（选区或全部 display 源坐标），按选中/显示点数缓存；只扫描局部窗口；候选变化时重建局部点集。
- **布局调整**：`完成`（面积≥3 点）从底部中央移到左列：环绕 bottom:52、飞行 bottom:94（飞行：复位10 / 特征52 / 完成94；环绕：特征10 / 完成52），避免与小屏重叠；选区右中、选点 FAB/换一个不变。

## 2. P2 特征候选并入主界面（保留 v0.37 能力）

- 新 `lib/measure/pick_features.dart`：`buildPickFeatures(points,{up})`，与 v0.37 同样规则：**最高/最低**（沿 up 实际点）、**OBB 8 角点**（OBB 有效时合成精确角，顺序 bottom4+top4）、**每视图 2D 凸包顶点**（≤12k 抽样、每视图 ≤8、实际点、0.01m 去重）；上限 48。按范围 key 缓存，首次点 `特征` 时惰性计算。
- HUD 左下 **`特征`** 胶囊（`measure-feature`，仅点选类工具；飞行时在复位上方 bottom:52）：
  - 点按：进入特征选择，默认 **`最高`**；状态候选显示 `特征 · 最高`；主 overlay 候选环落在该特征位置；小屏中心跟随特征、展示局部点云与全部特征菱形；
  - **`换一个`**（`measure-cycle`，特征激活时可见）：按 `最高 → 最低 → OBB 1..8 → 俯视/正视/侧视轮廓…` 循环；
  - 再次点按胶囊（此时显示 **`回准星`**）：清除特征选择，恢复十字准星候选与普通小屏；
  - `选点`：若特征激活 → 直接把特征源坐标送入原草稿（OBB 角点为精确合成角，其余为实际点）；清空特征状态后继续普通 3D 选点；长度/角度/三点基准等同一管线；`选点` 仍可换候选、撤销/清空/换工具/选区变化会清掉特征选择。
  - 小屏内特征菱形（琥珀）与其它候选橙环只作辅助显示；不自动吸附/不自动选中。
- 主 overlay 未改大逻辑：候选环/雷达/十字/记录/预览照旧；`_featurePick` 复用 `_measureCandidates` 合成单候选（source=特征坐标），因此小屏/候选环/选点按钮统一。

## 3. 测试/验证（v0.38）

- 新增 2 项 widget 测试（测量 11 项）：
  - **辅助小屏**：0.15m 点簇 → 多个候选；断言主屏 `PointCloudViewer`/`measure-confirm`/`measure-region`/`measure-window-toggle` 仍在、无全屏 picker/无 `measure-finish`；`pick-aux-views`、`pick-aux-top`、`pick-aux-side` 出现；`PcdPickAuxViews.halfExtent==0.8`；中心等于当前候选源坐标、其它候选数=len-1；`换一个` 后中心跟随下一候选；确认仍进草稿（step 第2点）。
  - **特征**：8 角点盒；`特征`→`最高`（中心 (0,0,0.5)）→`换一个`→`最低`（中心 (0,0,0)）→`回准星`（activeFeature null）→`特征`→`换一个`×2→`OBB 1`（中心=`measureObbVolume.corners[0]`）→`选点` 确认特征角点→普通 3D 选 (2,1,0.5) 完成长度=预期距离；全程主 3D 仍在。
- 全量 **483 tests all pass**（第二次全量；首次运行出现无关的 `viewer_live_color_cadence_test` 计时 flaky（Expected 2/Actual 3），单独运行 3/3 通过、再次全量通过）；`flutter analyze --no-pub`：No issues；`dart format`：**121 files 0 changed**（删 `pcd_three_view_picker.dart`，增 `pcd_pick_aux_views.dart`/`pick_features.dart`）。
- 日志：`logs/full-test-483.log`、`logs/measure-widgets-11.log`、`logs/v038-aux-feature.log`、`logs/analyze.log`、`logs/format-check.log`。
- 未真机/未性能基准：小屏每次候选变化扫描范围点建局部点集（112k/1M 未测）；小屏无平移/缩放（固定 ±0.8m 局部）；未做轮廓角点/3D自动拐角；记录仍内存；教程未做。

## 4. 限制/后续

- 小屏为**局部 ±0.8m** 固定范围；若点很稀疏/很远可能看到点少，后续可加 ± 半径档；小屏只读不可在屏内点选（`换一个`/`特征` 在主 HUD）。
- 小屏居中在**当前候选**；未对准时隐藏；多个候选用橙环在小屏中同时显示，`换一个` 切换居中目标。
- P2 特征仍是辅助候选（非自动拐角识别）：OBB 角点为包围盒角；2D 凸包为抽样外轮廓；内凹角不一定有标记；未做轮廓角点实验/P3。
- v0.37 全屏三视图已移除；如后续仍需要全局三视图可作为独立功能再加。
- 不改测量计算/记录/选区/漫游/FOV；记录仅内存；教程未做。

## 5. 改动文件

| 文件 | 改动 |
|---|---|
| `lib/ui/library/pcd_pick_aux_views.dart`（新） | `ThreeViewTransform`（保留测试/未来复用）+ `PcdPickAuxViews`（俯/侧两小屏、局部 ±0.8m、候选环/特征菱形、局部点缓存、IgnorePointer） |
| `lib/measure/pick_features.dart`（新） | `PickFeature` + `buildPickFeatures`（最高/最低/OBB角/2D凸包，上限48） |
| `lib/ui/library/pcd_three_view_picker.dart`（删） | v0.37 全屏三视图移除 |
| `lib/ui/library/pcd_viewer_page.dart` | 移除三视图状态/入口/全屏层/返回分支；新增 `_auxRange*`、`_featurePick`/`_pickFeatures`/`_featureCursor` 与 handlers；`_refreshMeasureCandidates` 特征时保持；`确认/换一个/选点/撤销/清空/工具/选区` 接入；HUD：`measure-feature` 胶囊、完成移左列、底部中央 `PcdPickAuxViews`、cycle 条件 |
| `lib/ui/library/pcd_measure_widgets.dart` | 移除小窗 `三视图` 按钮与 `onThreeView` prop |
| `test/files/pcd_measure_test.dart` | 旧 v0.37 两项替换为 v0.38 辅助小屏/特征并入 2 项测试；imports 更新 |
| `docs/evidence/phase2/p2-19-three-view-picking/README.md` | 顶部标注 v0.38 已被主屏+双小屏方案取代（历史） |
| `README.md` / `docs/evidence/phase2/README.md` / `MD/PCD优化说明.md` | v0.38 说明、483 tests、121 files |
