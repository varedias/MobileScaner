# v0.52 — 先选平面，再在平面内选点；移除俯视/侧视辅助视图

> 用户要求：先拟合并选定一个平面，屏幕只突出这个平面区域、其他无关区域淡化；然后在这个平面内选点，按当前射线吸附到最接近该选点的真实点，而不是一上来就“拟合＋吸附＋选点”一步完成。同时移除测量页的俯视/侧视辅助小视图。**未真机验证、未提交、未推送 GitHub。**

## 1. 新流程

1. **AUTO 选平面**：仍由准星 16 px 候选池给出候选表面（表面 1/N、上一个/下一个/自动）。此阶段：
   - 长度/角度/面积工具的“选点”被禁用（快速点击也会被拦截并提示“请先点‘锁定’选定平面，再在平面内选点”）；
   - 测量 HUD 显示“先锁定选定平面，再在平面内选点”；
   - 主画面不再画吸附圆环/候选到准星的连线（候选雷达与表面成员点仍保留，便于选面）；
   - 体积高度场三点基准不在本流程内，保持原有直接选点行为。
2. **“锁定”= 选定平面**：`lockSurface()` / 切换目标只运行稳健平面拟合并保存世界约束；**不再要求当前准星射线命中平面，也不再在锁定前用几何吸附/原始点回退否决锁定**。拟合失败才留在原状态。
3. **平面高亮 + 其余淡化**：锁定成功后，查看器按所选精度带宽（高 ±3 cm、中 ±5 cm、低 ±8 cm，见 v0.50/v0.51）高亮该拟合平面带内的所有 display 点，其余点降亮度保留（不删除）。解锁/切换失败/数据重载/密度变化后清除，恢复普通显示。
4. **平面内选点**：锁定态每次刷新取当前准星的候选池（默认 16 px、最多 512；仍可用吸附半径控件调整），先按锁定平面带过滤，再选**真实点**中离当前射线最近的一个。HUD 的“选点”、环绕快速点击都只在该真实点存在时可用；没有平面带内的真实点时只显示“准星附近没有选定平面上的点，请将准星移到高亮的平面区域”，不伪造平面投影点、不跨面回退。

## 2. 实现

### 2.1 锁定与切换不再以预览为先决条件

- `SurfaceSnapService.lockSurface()`：移除了 `_lastRay` 前置条件；拟合成功直接进入 LOCKED 并重建状态。随后由 `_buildState()` 计算当前射线在平面内可吸附到的真实点；此时 preview 可以为空。
- `SurfaceSnapService._attemptSwitch()`：拟合成功直接提交 LOCKED(new)，再重建状态；目标拟合失败仍保持 SWITCHING 并给出原因。
- 因此用户截图中的“锁定前因射线距拟合面 31–34 m 报几何吸附失败、无法锁定”场景不再阻断选平面；它会成功锁定并高亮那个平面；若准星不在该平面带内，只是暂时无法选点并显示新的原因。

### 2.2 平面区域隔离着色（查看器）

- `PointCloudViewerController.setSurfacePlaneIsolation({planePointSource, planeNormalSource, halfBandMeters})`：
  - 在查看器源→视图轴转换后，扫描**完整 display 点集**（不受 25k/300k 渲染 LOD 或 16 px 候选池限制），生成 `Uint8List` 选区：到平面的距离 ≤ 精度带宽的点保留原色，其余点应用与 Focus 相同的降亮度调制（`FocusColorModulator.apply(color, focused: false)`；亮度 ×0.42、饱和度 ×0.92，仍为不透明绘制、点不删除）；
  - 同一平面/带宽的重复调用命中缓存（不重复扫描/全量着色）；新平面或带宽变化才重算；
  - 锁定/吸附/完整颜色 pass 的既有索引路径保持不变；焦点+平面隔离可叠加（隔离最后应用）；
  - 在精确/静态颜色模式和增量颜色路径同样应用隔离调制，`_usesDynamicColors` 在隔离激活时强制走颜色缓冲；
  - 数据加载、清空、实时预览重建、密度切换、恢复默认显示时清理隔离状态。
- `PcdViewerPage._syncSurfaceIsolation()` 在每次表面状态更新后调用：只有 LOCKED 且约束带质量档（生产稳健约束）时设置平面隔离；AUTO/SWITCHING/解锁/legacy 约束清除。

### 2.3 面内真实点吸附

- `SurfaceSnapService._planeMemberAttempt()`（所有带 quality 的生产锁定约束）：
  1. 取最近一次更新保存的候选池（`_lastPoolCandidates`；无池的场景/测试回退到约束自身内点）；
  2. 只保留到锁定平面的距离 ≤ `qualityThresholdMeters` 的真实点；
  3. 在射线前方的点中，取点到射线的垂直距离最小者；距离相同时按 screenDistance → depth → displayIndex 确定；
  4. 增加较小世界空间近距门：`max(0.15 m, spacingEstimate × 2.5)`，防止服务级调用传入整片点云时在远离准星处乱吸（仍明显宽于旧 raw 回退的 12 cm）；
  5. 返回 `GeometricPickResult.rawPoint(...)`，位置就是该真实点坐标；`snapType` 新增 `GeometricSnapType.planeMemberSnap`（文案“面内点吸附”），`fittingError` 记录该点到拟合平面的残差，`supportPointCount=1`；
  6. 找不到时为 `SurfacePreviewIssue.noPlanePointNearRay`（新增，文案“准星附近没有选定平面上的点”）。
- 生产稳健约束不再使用局部 PCA 平面投影，也不再有“原始点回退”；`SurfaceGeometrySnapper` 与旧的平面投影/raw fallback 路径只为 legacy（无 quality）约束及既有底层几何测试保留。

### 2.4 移除俯视/侧视辅助视图

- 删除测量页底部的 `PcdPickAuxViews` 两个小视图块、相关 `_auxRangePoints/_auxRangeKey/_getAuxRange` 缓存和 `_isPreviewSurface` 辅助；删除 `lib/ui/library/pcd_pick_aux_views.dart` 文件及其导入。
- HUD 不再显示俯视/侧视窗口；原始点回退、表面切换、锁定/解锁和测量结果面板不受影响。

### 2.5 AUTO 阶段提示与选点门禁

- `_requiresPlaneFirst` 仅覆盖长度、角度、面积工具；体积高度场的三点基准保持原流程。
- AUTO 有可靠表面时：`_confirmMeasurementEnabled` 为 false，持久 note 为“先锁定选定平面，再在平面内选点”；`_confirmMeasurePoint` 对环绕快速点击等待入口同样拦截并 hint。
- `PcdMeasureOverlay` 新增 `showSnap` 参数：AUTO 平面选择阶段为 false（不画吸附圆环/连线），锁定后为 true。

## 3. 测试与结果

- 新增/更新：
  - `surface_snap_service_test.dart` 新增“射线未命中平面时选平面仍成功，仅预览不可用”的回归；原有锁定/切换/相机移动/切换到其它平面的断言改为真实点吸附语义（`rawPoint`/`planeMemberSnap`，位置为最近真实成员而非射线与无限平面的交点）。
  - `surface_geometry_snap_test.dart` 的 SurfaceSnapService 组改为验证平面内真实点吸附、边角处吸到最近真实点、远离点云时无预览、近平行射线仍可吸真实点；底层 `SurfaceGeometrySnapper` 的 legacy 几何精度测试保持。
  - `point_cloud_viewer_controller_test.dart` 新增平面隔离测试：16 个带宽内点保持原色、2 个带外点变暗、同平面重复设置不重复全量着色、清除后恢复普通颜色。
  - `pcd_measure_test.dart` 更新/新增：AUTO 直接选点被拦截并显示提示；选面后高亮/淡化；在锁定平面内吸附真实点；切换平面后继续选点并得到 0.600 m；7 cm 厚地面强制低档锁定并面内吸点；移除俯视/侧视后的 raw 候选流程。
- 结果：全量 `flutter test --no-pub` **633 pass**（v0.51 为 631，+2）；picking **109 pass**（108+1）；`pcd_measure_test.dart` 23 项通过；`flutter analyze --no-pub`：No issues found；`dart format --output=none --set-exit-if-changed lib test tool/phase1_bench tool/phase2_bench`：152 files, 0 changed；`flutter build apk --debug --no-pub` 成功（`build/app/outputs/flutter-apk/app-debug.apk`）。
- 未真机；用户自行测试。未提交、未推送 GitHub。

## 4. 限制

- **平面高亮范围**是“所选精度带宽内的全部共面 display 点”，不是连通平面分割；远处/近处的其它共面物体只要落在该平面带内也会被高亮。平面模型仍由选中位置附近的局部点拟合（0.25–0.50 m 查询球），平面法向误差会在远处放大。
- **面内选点搜索**沿用当前屏幕候选池（默认 16 px / 512，可用吸附半径调整）再过滤平面带，不是对整张点云做全平面最近点搜索；候选池内没有选中平面点时要靠近平面点或增大吸附半径。世界空间近距门为 `max(0.15 m, spacing×2.5)`。
- 选点阶段不影响 AUTO 的候选分组；平面选择成功不保证当前准星在平面上，只是允许先在平面上选面、再移动准星选点。
- 低/中档的 8/5 cm 带会纳入更多多层/起伏点，高亮和吸附都以该带为准；这是测试用分级，不是高精度测量保证。
- 体积高度场三点基准仍直接选点（未强制选面）；其它工具/选区/测量记录逻辑不变。
- 由于生产稳健锁定改为真实点吸附，旧版“平面投影”固定坐标语义仅保留在 legacy 底层几何 API/测试中；测量结果是实际点云成员坐标。
