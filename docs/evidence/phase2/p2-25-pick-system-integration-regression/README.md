# v0.44（第六阶段）— 新旧选点系统完整集成与回归（统一入口 / 状态一致性 / 性能 / 回归）

> 用户 2026-12-28 22:34：不新增复杂算法，统一所有测量入口到同一表面选择+几何选点服务；保留全部测量业务；检查状态一致性（旧结果/版本）；性能（大 PCD、缓存、不要每次 build/微小移动重建）；回归测试；最终交付新旧对照/模块/调用链/兼容/测试/性能/未解精度/旧路径能否移除。

## 1. 新旧架构对照

| 方面 | 旧（v0.38–v0.43 混合期） | 新（v0.44） |
|---|---|---|
| 每次刷新候选 | 页面 `_refreshMeasureCandidates` 先 `pickCandidatesAt`（全 display 扫描 #1，cap 12 legacy）→ 再 `SurfaceSnapService.updateFromController`（`collectPickCandidatesAt` 全 display 扫描 #2 + 分组） | **一次** `SurfaceSnapService.updateFromController`：`collectPickCandidatesAt` 单次全 display 扫描 → 同一 pool 既分组又生成 legacy raw fallback 候选；页面不再调用 `pickCandidatesAt` |
| 候选列表/切换 | 页面 `_measureCandidates`/`_measureCandidateIndex` 自己持有 legacy 列表；`换一个` 改 index | `SurfaceSnapState.rawCandidates` / `rawCandidateIndex` 由 service 拥有；`换一个` → `selectNextRawCandidate()`；按 displayIndex 对账、相机大移动重置到新准星最近候选；页面仅镜像显示 |
| 普通确认 | 特征优先；AUTO/LOCKED/SWITCH 走 service fresh；**无可靠表面时另走页面 `pickCandidatesAt` fresh raw 分支** | 特征优先；其余所有普通状态统一 service `updateFromController(force:true)` 后按 preview/raw fallback 解析；**页面零 raw 分支**；无候选 `无候选点` hint；版本守卫 |
| 快速点击 | 表面/特征/raw 分支；raw fallback 走 28px 点击位置最近原始点 | **始终** `_confirmMeasurePoint()`：与准星选点同服务/同 fresh/同约束/同 raw 候选/同版本守卫；无 tap 原始点捷径 |
| 表面切换/锁定 | service | service（不变）；锁定/解锁前 force fresh；`_pickMode` 明确优先级 |
| P2 特征 | 特征确认优先，但锁定时 aux/overlay 仍可能取到 surface preview（v0.43 发现的泄漏） | 明确 `_pickMode=feature` 最高优先；`_uiPreview` 在特征模式返回 null → overlay/aux/雷达/标签全部用特征点；service 锁定状态保留；回准星恢复锁预览；特征确认不触碰锁定约束 |
| 数据重载 | 仅 `reset` surface | `_invalidateMeasurePicksForReload`: 取消 timer + reset surface/feature/aux/features/raw 镜像 + 清草稿/提示（已提交 records 保留）；随后加载新数据 |
| 微小相机抖动 | 每次刷新都全量扫描+分组+几何拟合 | `_ViewSignature` 缓存：同一数据/选区/参数且眼点<0.5mm、视角<0.09° → 直接返回旧 state（revision 不变，不扫描/不分组/不拟合）；confirm/lock 强制 `force:true` 绕过 |
| 状态版本 | 无显式版本；靠 fresh 调用 | `SurfaceSnapState.revision` 单调整数（真实重算/raw 切换/锁定等递增；缓存命中不变）；confirm 保存 priorRevision，要求 fresh.revision > priorRevision，否则“选点结果已过期，请重试”不提交 |
| 构建期计算 | 无重型计算在 build；aux 有缓存 | 保持：build 只读 state/缓存；`_getAuxRange()` 按 selection/data key 缓存；`PcdPickAuxViews` 缓存局部投影；特征按 key 缓存；无 build 期扫描/拟合 |

## 2. 模块与职责

- `lib/viewer/point_cloud_viewer.dart`：既有底层 `collectPickCandidatesAt`（单次全 display 投影/pool，选区/pose 过滤、scan budget 500k、cap 512）仍由统一服务使用；旧 `pickCandidatesAt` **无生产调用方**，仅作为低层兼容/测试 API 保留（见 §8）。
- `lib/picking/surface_pick_service.dart`（phase3）：AUTO 推荐、有效性/评分、manual 目标重叠对账、options/snap anchor；v0.44 未改语义。
- `lib/picking/surface_lock.dart`（phase4）：世界约束（源平面/成员/displayIndex token/patch/稳定 identityKey/memberSpacing）与 `CameraRay` 求交。
- `lib/picking/surface_geometry_snap.dart`（phase5）：局部支持、PCA 平面、质量门、7 因子置信度；LOCAL fit 只在 LOCKED/SWITCH 预览触发，AUTO 不做。
- `lib/picking/surface_snap_service.dart`（phase4–6 统一门面）：`SurfaceSnapService`：
  * 单 pool 收集（`updateFromController`）、raw legacy 排序/cap12（`rawCandidates`）、raw 选中/循环（`selectNext/Previous/SampleRawCandidate`）、`isRawFallbackMode`；
  * AUTO / LOCKED / SWITCH 状态机、锁定/解锁/失效、世界约束、几何吸附+原始点回退+明确失败、稳定关联、`snapNotice`；
  * `_ViewSignature` tiny-motion 缓存；`force`；`revision`；`SurfaceSnapState` 新增 `rawCandidates/rawCandidateIndex/revision/isRawFallbackMode/selectedRawCandidate/withRawSelection`；
  * `updateFromGrouping`/`updateFromCandidates` 仅测试/诊断；生产只走 `updateFromController`。
- `lib/ui/library/pcd_viewer_page.dart`：`_pickMode` 优先级枚举（feature > surfacePreview > surfaceUnavailable > rawFallback > none）；`_uiPreview`；`_refreshMeasureCandidates` 单服务调用；`_confirmMeasurePoint` 强制 fresh+版本守卫；`_onMeasureTapAt` 始终 confirm；`_cycleMeasureCandidate` 委托 service；`_toggleSurfaceLock` force fresh；`_invalidateMeasurePicksForReload`；镜像 `_measureCandidates/_measureCandidateIndex` 仅用于显示（与 service state 同步）。
- `lib/ui/library/pcd_measure_widgets.dart` / `pcd_pick_aux_views.dart`：未改；仍由页面传入的 service/feature 结果驱动。
- 测量业务：`_addMeasurePoint`、长度/角度/面积/高度场/OBB/截面计算、记录/展示/完成/撤销/清除/选区代码未改。

## 3. 选点完整调用链（普通入口）

```
相机/数据通知 _onViewerChanged
  └─ 90ms debounce → _refreshMeasureCandidates
       guard: mounted+measuring; feature==null (特征模式不刷新/不覆盖); picker active
       └─ SurfaceSnapService.updateFromController(force:false)
            ├─ _ViewSignature.nearlySame? → 命中缓存：直接返回旧 state（revision 不变，0 扫描）
            ├─ collectPickCandidatesAt(center, radius, cap512, budget500k)   // 唯一一次全 display 扫描
            ├─ _rebuildRawCandidates(pool)  // legacy inner/depth/screen 排序、cap12；displayIndex 对账
            ├─ SurfacePickService.updateFromCandidates → CameraDepthAxis → 分组 → 有效性/auto/manual → options
            └─ _buildState (revision++):
                 AUTO     → preview = activeOption.snapResult (surfacePoint)
                 LOCKED   → _lockedAttempt: 局部几何吸附 → 失败回退当前锁定面原始点(≤.12m) → 失败 preview=null+原因
                 SWITCH   → 重试目标（几何/回退）→ 成功 LOCKED(new) / 失败 SWITCH preview=null
       └─ 页面仅同步镜像 rawCandidates/index → setState（不扫描/不拟合）
  └─ 换一个：feature cycle | surface selectNext/prev (service) | raw selectNextRawCandidate (service, displayIndex)
  └─ 表面切换：selectNext/PreviousSurface → service（AUTO=manual；LOCKED/SWITCH=切换）；锁定/解锁 → force fresh → lock/unlock

选点/_confirmMeasurePoint：
  feature != null → _addMeasurePoint(feature.source) → 清特征 → immediate refresh（锁定状态保留）
  else → fresh = updateFromController(force:true)   // 绕过缓存
         if fresh.revision <= priorRevision → hint 选点结果已过期，请重试（不提交）
         preview != null → _addMeasurePoint(preview.result.position)；immediate refresh
         isRawFallbackMode → _addMeasurePoint(fresh.selectedRawCandidate.sourcePosition)；immediate refresh
         else → 表面管理失败原因 hint / legacy `无候选点`；不添点、无 raw 旁路

_onMeasureTapAt（轨道快速点击）→ 始终 _confirmMeasurePoint()（与准星选点完全同路径）
P2 特征：_toggleFeaturePick/_cycleFeaturePick/_applyFeaturePick → _featurePick；
  _pickMode=feature；_uiPreview=null（overlay/aux 只显示特征点）；选点/快速点击/换一个均走特征；
  service 的 LOCKED 状态原样保留；特征确认后 feature 清空 → immediate refresh 恢复锁预览。
```

## 4. 兼容情况（全部回归通过）

| 功能 | 覆盖 | 结果 |
|---|---|---|
| 长度（2 点） | v0.30/0.33 等旧测；v0.41 表面 0.600m；v0.42 锁定 quick tap=选点 0.600m；v0.43 fallback；v0.44 stale、raw quick tap、feature+lock | 通过；`_addMeasurePoint` 未改 |
| 角度（3 点） | v0.36 G1 45°；v0.44 可靠表面 45.0° | 通过 |
| 面积（≥3 点+完成） | v0.36 G1 12.000 m²；v0.44 可靠表面 0.040 m² + 完成闭合 | 通过 |
| 体积 OBB / 高度场三点基准 | v0.36 G1 体积 1m³、高度场三点基准 3 点→计算；工具/基准切换 reset | 通过（这些工具不走普通选点，但共用 `_addMeasurePoint` 前路径未受影响；G1 使用 raw 回退场景） |
| OBB/最高/最低特征 | v0.38 8 点盒；v0.44 密集盒锁定+特征优先→回锁预览 | 通过；修复锁定态下 aux/overlay 取到 surface preview 的泄漏（`_uiPreview`） |
| 选区过滤/细化/取消/清除 | v0.35 选区 widget 测试全部通过；选区动作 reset surface/feature + immediate refresh；`collectPickCandidatesAt` 保留选区 mask | 通过 |
| 撤销/清除/草稿/删除记录 | v0.30 草稿测试；`_undoMeasure/_clearMeasure/_deleteMeasureRecord` 未改；不清锁定；立即刷新 raw/service | 通过 |
| 结果展示/完成/窗口 | 所有既有断言（record/value/detail/finish/窗口/1.3×布局） | 通过 |
| P2 特征兼容 | 见上；特征优先于锁定/几何吸附，不覆盖锁定约束 | 通过 |
| 无可靠表面旧 raw 回退 | v0.41；v0.44 raw quick tap 等价性；G1/选区/特征等 raw 场景 | 通过；现在由 service 从同一 pool 生成，页面不再直调 raw API |
| 无候选 | v0.30 `未对准`→选点提示 `无候选点`，不加点 | 通过（none 模式仍可点 FAB 显示 hint） |
| 锁定失败/切换失败/禁用确认/回退提示 | v0.42/v0.43/v0.44 | 通过 |

## 5. 状态一致性 / 旧结果 / 版本

- **90ms debounce 旧预览**：UI 可能仍显示旧预览；`选点`/快速点击**强制 fresh**（`force:true` 绕过 tiny-motion 缓存），不读缓存预览。
- **版本守卫**：`priorRevision = _surfaceState.revision`；fresh 后 `fresh.revision <= priorRevision` → 提示 `选点结果已过期，请重试`，不添加；revision 在真实重算、raw 选择、lock/unlock/switch 时递增，cache 命中不变。
- **旧预览过期 widget 测试**（v0.44）：可靠表面上预览先稳定在 C；移动准星到 D 后**不等 90ms** 立即确认 → 用 D 的 fresh 结果；再移到 E 立即确认 → 结果 = D→E 距离（若复用旧 D 会重复/无结果；若用旧 C 则长度不同）。通过。
- **raw 候选过期/移除**：`_rawSelectedDisplayIndex` 同视图刷新按 displayIndex 保留（换一个后移动不变不丢）；候选消失 → 重置到新列表最近项；显著相机/枢轴移动 → 重置到新准星最近候选（不保留旧视图候选）；立即确认 force 重新计算。服务单测 3 项通过。
- **表面 ID 变化/重排**：phase4/5 稳定世界 key + 成员重叠 ≥50% 关联 label/切换目标；新增更近前表面不跳锁定目标；单测保持通过。
- **锁定失效**：离开支持 → 仍 LOCKED、preview null+原因、禁用（phase5 测试）；数据重载 `_invalidateMeasurePicksForReload` 释放全部 pick 状态；`invalidateLock(reason)` 单测；选区/工具/退出 reset。
- **相机模式/飞行**：进入/退出飞行/相机切换保留锁定，只清 raw 镜像并立即刷新；飞行移动重算射线；特征模式不清锁定。
- **工具切换**：`_setMeasureTool` reset surface/feature/镜像/草稿；立即刷新；`_pickMode` 随 picker active 切换（体积 OBB/高度场自动模式非 picker 时刷新短路 `if (!_measurePickerActive) return;` 省扫描）。
- **特征进入/退出**：进入时 service 不更新（`_refreshMeasureCandidates` early return if feature）→ 锁定/auto 预览冻结但不丢；UI `_uiPreview=null` 只显示特征；确认特征后立即 refresh 恢复；`回准星` 清特征 + immediate refresh。特征确认不修改锁定约束/锁定 key/label。
- **数据重载**：`_load` 起始取消 timer、reset surface/feature/缓存、清 raw 镜像、清草稿/提示（`_measuring` 时）；已提交 records 保留；随后新数据到达并 refresh。未单独写 widget 重载测试（代码路径 + `invalidateLock`/reset 单测）；如实说明。
- **选区变化**：`_measureRegionAction/_clearMeasureRegion/_cancelMeasureRegionSelection` reset surface/feature；`_pickRangeKey` 变化使 aux/features 缓存失效；所有选区 widget 测试通过。
- **90ms 防抖期旧结果**：已有 stale 测试；`_confirmMeasurePoint` 不读镜像 `_measureCandidates` 作为确认结果（只读 fresh.preview / fresh.selectedRawCandidate）。

## 6. 测试结果

- 新增 **phase-6**：
  * `test/picking/surface_pick_integration_test.dart` **3 项**：raw fallback 同一 pool 排序/cap12；同视图按 displayIndex 保留/消失重置；可靠表面/锁定下 raw 选择禁用（无 raw 旁路）；revision 单调（update/cycle/grouping reset）与 grouping fixture 清 raw。
  * `test/files/pcd_measure_test.dart` +**4 项**（共 22）：v0.44 旧预览过期（不等防抖 force fresh）；raw 回退快速点击与准星选点结果一致（消除 tap 位置原始点捷径）；P2 特征优先于锁定表面（特征不被几何吸附覆盖、锁定保留、回准星可用）；可靠表面多工具（角度 45.0°、面积 0.040 m²）。
  * `test/picking/surface_pick_perf_test.dart` **1 项**：大点云性能（见 §7）。
  * 既有完整回归：全量 **599 tests all pass**（v0.43 的 591 + 3 + 4 + 1）；`test/picking` **95**；`test/files/pcd_measure_test.dart` **22**。
  * 既有 phase2/2.7/3/4/5 suites（surface_grouping、surface_pick_service、surface_snap_service、surface_geometry_snap、surface_geometry_accuracy、viewer_pick_pool、viewer_measure_candidates、files/pcd_measure 等）全部通过；详见日志 `full-test-599.log`、`picking-95.log`、`measure-widgets-22.log`。
- `flutter analyze --no-pub` → **No issues found**；`dart format` → **148 files 0 changed**。
- 日志：`logs/full-test-599.log`、`picking-95.log`、`measure-widgets-22.log`、`perf-large-cloud.log`、`pick-service-integration-3.log`、`analyze.log`、`format-check.log`。

## 7. 性能测试（Windows 桌面测试 VM，非真机；合成大点云）

- 场景：`FakePcdParser` 121,225 源点（局部 35×35 平面 + 120k 远景随机点）→ **display 117,579**；viewer 800×360，snapRadius 16，pool cap 512；默认轨道视图，局部平面 y=0。日志 `logs/perf-large-cloud.log`。
- 结果（n=6 / 5 / 3 / 100，见日志）：

| 项目 | 结果 |
|---|---|
| 单次强制全量刷新（1 次全 display 扫描 + 分组 + AUTO 状态） | **中位 11.40 ms**，max 81.10 ms（n=6；含一次 JIT/GC 峰） |
| 同视图刷新（90ms debounce 命中 tiny-motion 缓存；revision 不变） | **2.92 µs/次**（n=100；0 扫描/0 分组/0 拟合） |
| 确认路径 force fresh（确认实际使用，绕过缓存） | **中位 12.22 ms**，max 20.80 ms（n=6） |
| 显著相机移动（pivot 交替，cache miss，revision++） | **中位 9.80 ms**（n=3，非强制刷新） |
| LOCKED 几何吸附强制刷新（planeSnap） | **中位 11.65 ms**，max 12.49 ms（n=5）；support=9，fittingError≈0，confidence=.764 |
| pool / 分组 | analyzed=512，validOptions=3，raw fallback candidates=12；局部平面 n=41（pool 截断后），另两个远景簇 238/231 点 |

- 结论（限本环境）：单次真实刷新 ~10–12ms，远低于 90ms debounce 周期（理论 ≤11.1 次/s），桌面测试 VM 上预算充足；tiny-motion 缓存 ~3µs 可忽略；确认约 12ms；**未做真机性能/长期稳定性/大 PCD 设备内存测试**。
- 已做的优化：① 去掉页面旧 `pickCandidatesAt` 第二遍全 display 扫描（单次 `collectPickCandidatesAt`）；② 同视图/tiny motion（眼<0.5mm、视角<0.09°、参数/数据/选区不变）直接返回缓存，不重建；③ 90ms debounce 保留；④ 锁定全表面模型/成员间距缓存；局部几何只在 LOCKED/SWITCH 做（AUTO 不做平面拟合）；⑤ 无 build 期重型计算；aux range/features 按 key 缓存；aux widget 自身缓存；⑥ 非 picker 工具不刷新候选。
- 未单独做“辅助小屏刷新”微基准；其输入 `_getAuxRange()` 缓存 + `PcdPickAuxViews` 局部缓存仍保留，测试只覆盖功能/布局，不声称其耗时数据。未做真机/不同设备 GPU/CPU 基准。

## 8. 尚未解决的精度问题（沿用并明确）

- 第五阶段：局部平面 only；曲面/边缘/角点/圆柱未建模；真实 PCD 参考平面是自参照（RMS≈10mm），非外部真值；浅视角 sin=.25 下几何误差中位 5.3/9.0mm，0.21 样本几何略差于原始最近点；质量门不按置信度/参考误差择优；无固定毫米精度承诺；需外部靶标/标定/真机验证。
- phase4 遗留：轨道平移 pan 的准星射线未做屏幕反投影补偿；坐标/精度与真实设备标定未验证；未做多帧融合/时序平滑。
- raw fallback 置信度仅基于射线距离；阈值 .12m 固定；点云稀疏/新前候选场景需继续验证。

## 9. 是否可以安全移除旧的直接点选路径？

**可以（就生产测量入口而言）。** 已确认：
- `lib/ui/` 与 `lib/picking/` 中**没有任何 `pickCandidatesAt` 调用**（`rg` 校验）；页面所有普通/快速点击/确认/候选/表面/特征入口均走统一 service（特征为显式高阶优先级）。
- 旧的直接 raw 逻辑仍保留在 `PointCloudViewerController.pickCandidatesAt`，仅作为**低层兼容/测试 API**（`test/measure/viewer_measure_candidates_test.dart`、`viewer_pick_pool_test.dart`、部分 `pcd_measure_test.dart` 的预期值直接调用它）；本次**未删除**以避免破坏旧测试/外部调用，但生产路径已无引用。
- 建议后续清理：把这些测试迁到 `collectPickCandidatesAt`/unified service 的断言，再删除/标记 deprecated `pickCandidatesAt`。在“所有测量入口统一且测试通过”这一前提下，删除旧直接点选入口不会影响当前测量功能；保留仅为兼容/回归对照。
