# v0.54 — 多平面切换、锁定后局部真实点吸附、实时建模慢启动渲染

> 本轮针对用户真机测试反馈修复三项问题：① 准星处有两个平面时只能随机锁定一个，无法切换；② 锁定后准星已在平面区域内仍无法选点；③ 实时建模希望数据慢启动出现，而不是一上来突然大面积显示。**未真机验证、未提交、未推送 GitHub。**
>
> **v0.55 更新**：后续真机反馈“选到的点像坐标轴与平面的交点”已定位为自由环绕平移后准星射线仍指向旧 pivot（初始即坐标轴原点），与“16px 候选池为空”是两个独立问题。v0.55 通过实际投影矩阵反算准星射线修复，并新增点选旋转中心，详见 [p2-36-crosshair-ray-pivot-pick](../p2-36-crosshair-ray-pivot-pick/README.md)。

## 1. 多平面候选与手动锁定

### 1.1 根因

原有测量分组（`SurfaceGroupingService`）只做“深度分层 + 三维空间邻接聚类”，不判断平面法向。墙面和地面在拐角处空间上相邻，会被合并成一个表面组；所以 HUD 只有 `表面 1/1`，自然没有可切换的第二个平面。即使分组恰好给出多个选项，锁定拟合原先只用准星附近的完整点集，若邻面点更多，RANSAC 也可能再次选中邻面，表现为“手动选了但仍然随机锁定”。

### 1.2 测量专用平面拆分

新增 `lib/picking/planar_patch_splitter.dart`：

- 对每个空间聚类先用稳健平面提取主平面；剩余点若还能形成一个法向夹角 ≥ 18° 的平面，且两组支持度均 ≥ `max(12 点, 原聚类 12%)`，则拆成两个候选；
- 对剩余部分可继续拆分，最多 4 次；法向近似平行的两个面**不拆分**（平行层仍由深度分层负责）；
- 拟合带随点距变化：`spacing × 0.75`，限制在 2–8 cm；不再因过小簇/局部噪声产生“伪平面”；
- 通用分组的 `enablePlanarSplit` 默认仍为 false，保持原有 phase-2 分组契约与测试；只有测量用的 `SurfaceSnapService` 启用它。

结果：墙面+地面的拐角会显示为 `表面 1/2`、`表面 2/2`；`上一个/下一个/自动` 控件由现有 HUD 直接展示。手动选择通过现有的 `SurfacePickService` 保留。

### 1.3 锁定必须服从手动选择

`SurfaceSnapService._fitLockSurface` 在测量路径中额外执行：

1. 用当前选中的 `SurfaceCandidate` 做一次简单的组内 PCA 参考平面拟合；
2. 只保留选中种子局部球内、到该参考平面距离 ≤ `max(6 cm, spacing × 1.25)` 的候选点；
3. 再在这些候选点上走原有稳健 RANSAC/PCA 质量分级与连通区域拟合。

这样，手动选中较小的墙面时，即使局部球里地面点更多，也不会在锁定阶段重新选回地面。专项用例中墙体 90 点、地面 240 点，手动选择墙体后锁定法向仍保持 z 轴。

### 1.4 限制

- 小于 12 点或不足该聚类 12% 的极小第二平面不会拆出，仍会与主平面合并；
- 只有法向差 ≥ 18° 才拆分；近似平行的薄层由原来的深度分层判断；
- 对真正弯曲的表面，若局部法向变化显著，可能被拆成多个近似平面片；本轮只在测量路径启用，仍需真机确认实际场景效果。

## 2. 锁定后点吸附

### 2.1 根因

v0.53 的锁定后预览只在准星当前的 **16 px 候选池**（或锁定时的局部原始候选）中找区域成员。连续平面网格把点之间的空隙视觉上填成面后，准星可能落在面中央、离最近真实点的屏幕距离大于 16 px；此时候选池里没有锁定区域成员，界面虽然高亮/成面，仍会提示“没有选定平面上的点”。此外原世界近距门只按 `spacing × 2.5`，对粗网格可能过紧。

### 2.2 修复

`_planeMemberAttempt` 对带 `region` 的生产约束新增：

- 计算当前相机射线与锁定平面的交点；
- 在查看器中以该交点为中心，调用已有局部完整点云查询，半径取  
  `max(锁定局部半径, 2 × region.cellSizeMeters)`，并限制在 0.05–5 m；
- 查询结果仍严格用 `region.containsDisplayIndex` 过滤为锁定连通区域成员，再选择射线前方离射线最近的真实点；
- 世界近距门扩展为 `max(0.15 m, spacing × 2.5, region.cellSizeMeters × 1.5)`，避免粗显示密度/大网格导致点虽在面内却被距离门拒绝；
- 若局部查询没有区域成员，仍回退到原候选池/约束局部成员；不会回到平面投影点或跨面原始点。

结果：即使 16 px 候选池为空，只要准星射线落在锁定连通区域内、附近有真实成员，仍能吸附到该成员。专项用例用隐藏候选池的测试控制器，在 289 点平面网格的远端真实成员处成功选点；选中点是扩展区域的成员，而不是锁定初始小邻域里的旧点。

### 2.3 限制

- 仍要求锁定平面上存在真实点，不生成平面投影虚构点；完全的空洞/遮挡区域只能提示无点；
- 查询半径是该平面局部球，不是全图最近点搜索；超大图没有专项性能优化；
- 选区遮罩存在时，查询仍尊重选区，不会选取选区外点。

## 3. 实时建模慢启动渲染

### 3.1 实现

- `viewer_settings.dart` 新增默认参数：起始提交预算 1200 点、时长 6000 ms、更新间隔 100 ms（均可用 `PT_LIVE_STARTUP_*` dart-define 调整）；
- `progressive_reveal.dart` 新增纯状态机 `LiveStartupRevealRamp`：从起始预算用 smoothstep（慢起、慢收）增长到正常实时静态预算 25,000 点；
- `PointCloudViewerController` 新增 live 启动 ramp：仅当实时会话实际显示点数超过起始预算时启动；`_updateRenderPlan` 在 ramp 活跃期间使用该提交预算；定时器每 100 ms 更新一次提交计划；完成后恢复 25k 常驻预算并停止定时器；
- **只限制提交渲染的点数**：source/display 点集、测量候选、选区、Focus、颜色数据仍按全量接收与维护；未提交的点在预算增长后通过既有 220 ms 淡入机制出现；
- 启用慢启动时，首批点不再被强制标为“已显示”（原先会跳过淡入），因此首批也不会硬切入；
- `MappingTaskController` 在创建/接管 viewer 后启用该功能；`beginLivePreview` 开始新会话时重新武装。普通静态 PCD/事后查看器不受影响；直接嵌入 viewer 且未启用该开关的测试/调用保持原有即时预算。

当前默认表现为：新实时会话超过约 1200 个显示点后，提交预算约 6 秒内平滑增长到 25,000 点并稳定；数据持续到达时，新增点在预算内逐步显示，而不是在首个数据块突然全部出现。

### 3.2 限制

- 这是**渲染提交**慢启动，不是数据采集/落盘节流；1 GB 大地图的处理、内存与稳态渲染性能未做专项优化；
- 稳态仍是原有 25k 渲染预算，不会因为慢启动而提高最终提交数；
- ramp 期间约 10 Hz 的额外计划更新/重绘只持续启动阶段；未真机确认耗时与观感，阈值/时长可调；
- 实时数据如果非常稀疏，始终低于起始预算时 ramp 没有可见作用；
- 首批点淡入与慢启动同时生效，实际透明度/视觉节奏需真机体感验收。

## 4. 验证

- 新增/更新测试：
  - `planar_patch_splitter_test.dart`：墙角拆成两个法向、倾斜单平面不拆、平行层不拆；
  - `surface_snap_service_test.dart`：墙地角产生两个可切换选项；手动锁定采用选中平面；手动选择较小墙面时不被更大邻面覆盖；
  - `locked_region_pick_test.dart`：候选池为空时，锁定区域通过局部真实点查询仍可吸附到扩展区域成员；
  - `pcd_measure_test.dart`：HUD 显示 `表面 1/2` 并可切到 `表面 2/2 · 手动`，锁定后区域连续成面、可继续选点；
  - `progressive_reveal_test.dart`：慢启动纯状态机起始/平滑中间值/稳定值/取消；
  - `point_cloud_viewer_controller_test.dart`：起始 200 点 → 增长 → 25k 目标的控制器级验证，数据/显示完整；
  - 既有 picking、controller、live smoothing、stable submission、mapping task 测试均回归。
- 全量 `flutter test --no-pub`：**650 pass**；`test/picking`：**115 pass**；`test/files/pcd_measure_test.dart`：**24 pass**；`test/point_cloud_viewer_controller_test.dart`：**32 pass**；`flutter analyze --no-pub`：无问题；格式检查 **157 个 Dart 文件，0 处改动**；debug APK 构建成功。

## 5. 关键文件

- `lib/picking/planar_patch_splitter.dart`：测量用平面拆分；
- `lib/picking/surface_grouping_service.dart`：可选 `enablePlanarSplit` 接入；
- `lib/picking/surface_snap_service.dart`：按选中平面过滤锁定邻域、测量分组启用拆分、锁定后局部支撑查询；
- `lib/viewer/progressive_reveal.dart`、`lib/viewer/viewer_settings.dart`、`lib/viewer/point_cloud_viewer.dart`：实时慢启动预算与接入；
- `lib/task/mapping_task_controller.dart`：在实时建模任务中启用慢启动；
- `test/picking/planar_patch_splitter_test.dart`、`test/picking/locked_region_pick_test.dart`、`test/picking/surface_snap_service_test.dart`、`test/files/pcd_measure_test.dart`、`test/viewer/progressive_reveal_test.dart`、`test/point_cloud_viewer_controller_test.dart`。
