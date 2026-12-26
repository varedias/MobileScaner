# v0.31 — 实时建模查看器 vs 事后结果查看器分离；事后查看完整静态数据 + 颜色冻结；去除「适配」

> 用户 23:47：
> ① 实时建模的 PCD 查看器和结果查看 PCD 混了：实时建模查看器主要显示聚焦等功能即可，测量等事后功能不显示；
> ② 事后查看 PCD 不用采取那么多优化方案，点云颜色不要一直变化；事后应以**最完整的数据**展示，允许不影响静态展示的优化（如移动时少显示点）；
> ③ PCD 查看器的「适配」功能可以去除。

## 1. 两个查看器的职责/渲染策略（v0.31 分离）

| | 实时建模查看器（`LiveMappingPage` 内嵌 `PointCloudViewer`，同一 controller） | 事后结果查看器（`PcdViewerPage`，含快速出 PCD 直达/地图库打开） |
|---|---|---|
| 入口/组件 | 实时建图页内嵌的画布；不做整页替换 | 独立 `PcdViewerPage` |
| 功能 | **聚焦**（ViewerAnalysisBar，v0.28 已恢复）、保存/停止/显示等实时 chrome | **测量**（准星/漫游/长度浮窗，v0.30）、Focus、工具（选区/旋转中心/重载）、显示、全屏 |
| 测量/漫游 | **无**：不构建测量入口/overlay/浮窗（新增测试断言 `pcd-viewer-measure`/`pcd-measure-window`/`pcd-measure-overlay` 均 findsNothing） | 有（仅事后） |
| 渲染 | 保持 P2.x 实时优化：25k 稳定选点/frontier/sticky、live 颜色节拍、fade-in/out、颜色过渡；不因为 post 模式改变 | **v0.31 新增 `postViewMode`**：静态全量可见点（无 25k LOD）；手势移动时 25k 交互 LOD；手势结束恢复全量 |
| 颜色 | 实时动态相机距离色（保持原行为） | **冻结**相机距离色（见下）；高度/单色本来就是静态 |
| 适配 | 窗口模式右侧 rail 移除「适配」，只剩「显示」；全屏本来就是「显示+退出全屏」 | 右下工具簇移除「适配」，剩「工具 · 显示 · 全屏」 |
| resetView API | 保留（程序化/内部用），不再有 UI 按钮 | 同左（测试用 `_resetView(tester)` 调 controller API） |

- **代码事实**：`postViewMode` 默认 `false`，只有 `PcdViewerPage.initState` 调 `_viewer.setPostViewMode(true)`；LiveMappingPage 从不设置。因此实时建模的渲染/颜色/25k/fade 全不受影响（原 34 项 live 测试通过）。
- 测量本来只在 `PcdViewerPage`；本轮新增 live 断言防止回归；`PointCloudViewer.onTapPosition` 测量快速点选仅在 PcdViewerPage 测量模式传入，live 不传。

## 2. 事后查看器：完整静态数据 + 移动时降采样

`PointCloudViewerController`（`lib/viewer/point_cloud_viewer.dart`）：
- 新增 `bool _postViewMode` + `postViewMode` getter + `setPostViewMode(bool)`（重置颜色锚点、刷新 active/plan）。
- `_activeRenderBudget`：post 且非交互 → `max(1, _displayPoints.length)`；交互 → `kViewerInteractionPointLimit`（25k）；非 post 保持原 `kViewerStaticRenderPointLimit`（25k）。
- `_updateRenderPlanImpl`：`staticPointLimit` 在 post 模式 = `max(1, displayPoints.length)`；`interactionPointLimit` 仍 25k；`visibilityHoldFrames` post 仍 0（精确剔除）。
- 效果：post 静止时所有**视锥可见** display 点都提交（无 hash 配额/LOD 降采样；chunk frustum culling 仍正常——屏幕外点不绘制，转动即出现；用户选区仍作为有意过滤）；手势期间 25k（stable hash 交互选点，原有优化），松手恢复全量。**不修改 display/source/pick/selection/Focus 数据**。
- 「最完整」口径：可见点全部提交；不关闭视锥剔除（否则只是绘制屏外不可见点）。测试：31×31×31 网格 = **29,791 display**；默认视图 **26,381 visible（>25k）**；静态 `submitted == visibleChunkPointCount == 26,381`；交互时 `submitted ≤ 25,000`；松手恢复 26,381。

## 3. 事后查看器：颜色冻结（不再随相机一直变化）

`_refreshDynamicColorsImpl`：
- 新增 `_postColorCameraViewer`；post 且 `colorMode == distance` 时首次刷新捕获当前相机为**冻结参考相机**；之后所有颜色刷新（Orbit 旋转/缩放/平移、手势恢复、`_onCameraChanged` 等）都用该冻结相机 → 同一颜色缓冲，不再随观察位置变色。
- `_resetDynamicColorState` 清空 `_postColorCameraViewer`：换数据/切着色模式（距离→高度→距离）/密度重建后，以当时相机重新锚定一次，然后继续冻结（颜色模式切换由用户主动触发；Focus 高亮仍会由 Focus 状态更新，属用户主动操作）。
- 交互期间保持同一颜色缓冲（不再因移动而 re-anchor）；`_forceFullColorRefresh`（Focus/模式）仍在冻结参考下重算。
- 高度/单色模式本来就是静态色，不变；实时建模（post=false）仍用原动态相机距离色/节拍/fade，不受影响。
- 测试：post 静态初始 buffer 复制；`camera.update(rotationY+12, rotationX+6)` 后 `debugDynamicColorBuffer` 与之前逐项相等；交互中/交互结束后仍逐项相等。

## 4. 去除「适配」

- `PcdViewerPage._buildTools`：删除 `pcd-viewer-fit` 按钮；右下工具簇 **工具 / 显示 / 全屏**（3 个 CapturePillButton）；保留 `工具`（选区/旋转中心/重载/数据概览）、`显示`、`全屏`。
- `LiveMappingPage._ViewerRail`：删除 `live-rail-fit` 与 `onFit`；窗口模式右侧 rail 只剩 **显示**；全屏仍「显示 + 退出全屏」。实时建模查看器更聚焦于 聚焦/显示/状态。
- `ViewerSettingsPanel` 内没有单独的“适配”按钮（此前 `includeMapTools:false` 只有显示/密度/恢复默认；恢复默认是重置显示设置，不是相机适配，保留）。
- `PointCloudViewerController.resetView()` **API 保留**（内部/测试/程序化使用；例如手势双击 pivot、重置视图逻辑）；只是 UI 不再暴露“适配”按钮。用户要求的“适配功能去除”= UI 入口移除；如需连 API 一并移除可后续单独清理（会波及测试/双击/内部逻辑）。
- 测试更新：PCD viewer 测试原先点 `pcd-viewer-fit` 的 6 处改为调用 `_resetView(tester)`（controller.resetView，同样验证复位效果）；布局/按钮/文案断言改为“三工具、无适配”；live 测试改为 rail 只有显示、无适配；`live-control-fit` 仍为不存在。

## 5. 测试/验证（v0.31）

- 新增测试 1 项（`test/files/pcd_measure_test.dart` 的 `v0.31 事后查看器`）：全量静态(>25k) / 交互 25k / 恢复全量 / 颜色冻结（旋转、交互中、交互结束）/ 无适配 / 测量入口仍在 post。
- 更新测试：PCD viewer 27 项（适配移除相关；其余全部通过）；live 34 项（rail fit 移除 + 新增 live 无测量入口断言）；测量 6 项（退出测量后无适配、工具三枚）。
- 全量 **406 tests all pass**（405 + 1）；`flutter analyze --no-pub`：No issues found；`dart format`：**116 files 0 changed**。
- 日志：`logs/full-test-406.log`、`logs/format-check.log`、`logs/pcd-viewer-27.log`、`logs/live-34.log`、`logs/post-view-test.log`、`logs/measure-6.log`。
- 未跑真机：静态全量在真实 111k / 合成 509k / 1M 点云上的手机帧时/内存未测（用户明确要最完整静态数据；若某超大 PCD 静止时过重，可后续只在超大时提供“性能/完整”开关，当前默认完整）；颜色冻结是“以首次/切模式时的相机为参考”，不是改默认颜色模式；zoom/Orbit 后颜色不随距离重算（这是需求）。
- 实时建模显示仍为原 25k 稳定选点/动态颜色/fade，未变；测量仍只在事后 viewer（live 测试断言）。

## 6. 后续可讨论

- 若“最完整”希望连**视锥外**也提交（不剔除）可调 `_postViewMode` 下 visibilityHold/禁用 frustum，但会浪费绘制屏外点，不建议。
- 若 509k/1M 静态全量在真机卡：可加“完整显示”开关或按点数上限（例如 >500k 才静态 LOD）；当前按用户要求默认完整。
- 若希望事后颜色默认改「高度着色/单色」而非冻结距离色：只需改 `PcdViewerPage`/post 默认 colorMode + 相应测试；当前保留距离着色但冻结。
- `resetView` API 是否彻底移除待用户确认；当前只移除 UI 适配按钮与 live rail。
