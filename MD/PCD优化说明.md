# PointTrail PCD 优化说明（查看器 + 实时建模动态显示）

> 更新时间：2026-12-26 · 代码基线：`4cfaff7`（Phase 2.7 P1+P2） + 显示界面整理（v0.27，含 v0.28 用户更正：恢复实时聚焦、停止按钮回右下角） + v0.29 快速出 PCD（录包极速直出） + v0.30 选点测量（准星磁吸/漫游飞行/两点长度） + v0.31 事后查看分离（完整静态/冻结颜色/去适配） + v0.32 均匀稀疏/紧凑测量 HUD/速度可调 + v0.33 默认无轨迹/测量自由选区/近看 1m + v0.34 选区多次叠加/去近看/选区右中/漫游视野可调 + v0.35 继续选=交集缩小/漫游灵敏度下调 + v0.36 G1 角度/面积/OBB·AABB/高度场/截面 + v0.37 三视图选点/特征候选 + v0.38 主屏不变+俯侧小屏/特征并入主界面 + v0.39 picking 数据层 + v0.40 深度分层/局部聚类服务 + v0.41 Auto Surface Snap 自动推荐/表面切换 + v0.42 表面锁定状态机（AUTO/LOCKED/SWITCH） + v0.43 锁定表面局部平面几何吸附+原始点回退 + v0.44 新旧选点统一集成/性能/回归 + v0.45 特征按钮移除/快速屏计时修复/极简屏 + v0.46 快速出图原生直连+扫描队列闭环背压 + v0.47 大PCD渐进显示（方案一）
> 适用：PCD 点云加载/浏览、实时建模（live mapping）动态显示、拾取/选区/Focus 性能与稳定性。
> 说明：本文是面向使用/维护/审计的汇总；逐项原始日志与截图见 [docs/evidence/phase2/README.md](../docs/evidence/phase2/README.md)、[docs/evidence/phase1/README.md](../docs/evidence/phase1/README.md)。
> **性能口径**：手机数据仅来自 P2-0/P2-1 的 vivo V2301A Profile probe；之后按用户要求未再真机测试。其余为 Windows host 的 headless（Dart JIT / flutter_tester）基准，**不是设备 FPS**，单次运行噪声大，应看相对趋势 + 计数器 + 自动化测试。

---

## 1. 背景与数据规模

- 真实数据集：279,110 原始点 → 111,841 显示点（超密 0.08 m voxel，583 chunks）。
- 合成 1M 压力集：1,000,000 原始点 → 509,544 显示点（超密，1,048 chunks）。
- 实时建模：10 Hz preview tick，每 tick 最多追加 8,000 raw 点；第一人称 device-follow（15 列轨迹带姿态/重力），同时叠加轨迹、跟随窗口、连续距离着色。
- 目标：在**不丢数据、不降显示/选区/Focus 语义**的前提下，让加载、浏览拖动、实时建图的动态显示更顺、更稳；所有降质只作用于“提交/绘制”，并在 UI/指标中显式说明。

---

## 2. 关键结果总览

### 2.1 手机基线（vivo V2301A，Android 16，1200×540 视口，Profile + opt-in probe；仅 P2-0/P2-1）

| 项目 | 真实 279k | 合成 1M |
|---|---:|---:|
| 加载（loadSnapshot） | 215 ms | 958 ms |
| Orbit 拖动 build p50 / p95 | 15.75 / 53.42 ms | p90 497 ms |
| Orbit 拖动 colors_refresh | 110 次 ×~11 ms（100 次全量） | 29 次 ×30–60 ms（17 次全量） |
| 全量 paint（Orbit） | max 56 ms（672k 顶点） | 349 ms（3,057,288 顶点） |
| Focus 轻点总耗时 | 55.19 ms（pick 41.39 + colors 8.44） | 84.74 ms（colors 63.4 + pick 13.4） |
| 选区完成 | 18.01 ms（indices 17.32） | — |
| 密度切换（超密） | 172.32 ms（rebuild_density_view 117） | — |

**P2-1 手机 A/B（交互中延迟全量颜色，松手一次 EMA+全量刷新）**：

- 真实：全量颜色 100→4 次（4 个 adb swipe=4 手势；连续手指拖动为 1 次）；Frame total avg **42.93→23.35 ms**。
- 合成：全量 17→4 次；total avg **227.52→103.84 ms**。

### 2.2 Headless 基准（相对趋势；非设备 FPS）

**Picking / 选区**（同进程旧实现→新实现，结果逐位一致）：

| 场景 | pick | 选区 |
|---|---:|---:|
| 真实 279k / 原点第一人称 | 6.188 → **2.040 ms（3.03×）** | 5.333 → **2.259 ms（2.36×）** |
| 合成 1M / Orbit | 15.943 → **7.530 ms（2.12×）** | 31.076 → **25.715 ms（1.21×，选 179k）** |

**实时动态显示（10Hz 模拟：append 8k + follow 移动 0.5m + 轨迹 + 整场景 paint；8 ticks）**：

| 指标 | real P2-1 基线 | real P2-5 | real P1 | real P1+P2 |
|---|---:|---:|---:|---:|
| tick avg (ms) | 41.87 | 22.50 | 26.68 | 32.82 |
| paint avg (ms) | 8.70 | 7.73 | 11.03 | 16.14 |
| append avg (ms) | 10.54 | 10.52 | 12.07 | 11.46 |
| pose avg (ms) | 21.66 | 4.19 | 3.54 | 5.19 |
| 全量颜色 pass / 8 ticks | 8 | 1 | 2 | 2 |
| RSS (MB) | 235 | 209 | ~ | ~ |

| 指标 | synth P2-1 基线 | synth P2-5 | synth P1 | synth P1+P2 |
|---|---:|---:|---:|---:|
| tick avg (ms) | 231.38 | 47.83 | 47.97 | 51.84 |
| paint avg (ms) | 127.14 | 22.71 | 19.81 | 24.75 |
| append avg (ms) | 16.73 | 11.93 | 16.13 | 15.97 |
| pose avg (ms) | 86.97 | 13.14 | 11.96 | 11.09 |
| 全量颜色 pass / 8 ticks | 8 | 2 | 2 | 2 |
| RSS (MB) | 523 | 401 | ~ | ~ |

> 解释：P2-1→P2-5 的下降来自交互颜色延迟、render-only LOD、live 颜色节拍、pose 路径去冗余、preview 批处理、append 热循环与 typed live source。P1 让 submitted 真正持续填满 25k 预算（此前常只提交 16.8k→5k），paint/tick 小幅上升；P2 再增加约 +5 ms synth paint（逐点颜色插值/淡入 + 小 overlay）换视觉平滑；均无持续额外帧率（见 §4.8）。相对 P2-1 基线仍显著降低。

**时间稳定性（P0 基线 → P1；候选范围为“仍为当前可见候选的旧提交点”）**：

| 场景 | oldRetention | **仍为候选的旧提交留存** | Jaccard | 旧点被换 | 新点立刻显示（/36,000） |
|---|---:|---:|---:|---:|---:|
| real / combined | 0.553 → **0.909** | 0.644 → **0.956** | 0.403 → **0.786** | 71,222 → **18,159** | 50% → **61%** |
| real / pose_only | 0.586 → **0.898** | 0.837 → **1.000** | 0.476 → **0.813** | 51,462 → **18,801** | — |
| synth / combined | 0.309 → **0.924** | 0.314 → **0.941** | 0.252 → **0.861** | 129,319 → **15,114** | 10% → **42%** |
| synth / pose_only | 0.332 → **0.987** | 0.337 → **1.000** | 0.293 → **0.976** | 127,217 → **2,518** | — |

- **只移动相机、不追加新点**时，仍为候选的旧提交点 100% 保留（P0：real 83.7% / synth 33.7%）；旧点减少只来自真正离开视锥。
- 因为优化前是全局 `candidateOrdinal % stride` 重排，相机一移动/新点一追加，旧点就成批被换——这是用户反馈“点云一直跳动的出现”的主因，P1/P2 专门解决。

---

## 3. 优化项（按阶段）

### 3.1 投影 / 渲染基础（Phase 0.5 + Phase 1）

- **共享投影与矩阵**：picking、选区、frustum、painter 使用同一套 Orbit/第一人称投影（`viewer_projection.dart`、`first_person_camera.dart`）；避免各处公式漂移。
- **空间分块**：`ChunkManager` 固定 2m 世界网格（校准默认；real 583 / synth 1,048 chunks）；`ViewerFrustum` + `VisibilityManager` 做保守 AABB/frustum 剔除（第一人称+live AABB cull 均值 real 57.2% / synth 78.2%）。
- **渲染调度**：`PointCloudRenderScheduler` 产出复用 plan（可见 chunks、计数、预算）；`ChunkedPointCloud3D` 只写入选中的点；**单次 `drawVertices`、typed buffer 复用**保持（不使用 indexed quads——P2-0 证据：Flutter `Vertices.raw` 索引为 Uint16 上限 65,536，无法单 draw 覆盖 67 万/306 万顶点）。
- **指标拆分**：`visibleChunkPointCount` / `submittedPointCount` / `visiblePointCount` / `displayPointCount` / `sourcePointCount` / `selectedCount` / Focus 计数严格区分；删除 `renderedPointCount/renderedPoints`；UI 用“提交点数”。见 §5。

### 3.2 P2-1 — 交互期间延迟全量颜色/锚点刷新

- 问题：Orbit 拖动每帧全量距离颜色（real ~11 ms、synth 30–60 ms）。
- 做法：手势中 C 相对锚点变化时**不**重算锚点/不写全量颜色缓冲；只标 `_dynamicColorsGloballyInvalid`、`_forceFullColorRefresh`；旧缓冲继续显示；手势结束（180 ms restore）同一 C-change 分支做**一次 EMA 锚点 + 全量 display pass**。同 C 的 pinch/旋转不做颜色工作；非交互相机更新仍立即刷新。
- 收益：手机 real 全量颜色 100→4、total 42.93→23.35 ms；synth 17→4、227.52→103.84 ms。

### 3.3 P2-2 — Render-only 点预算 / LOD（所有帧）

- 问题：松手后全量恢复 paint（real 51–56 ms / synth 358–510 ms）与 live follow 提交 200k+ 顶点。
- 做法：`kViewerStaticRenderPointLimit = 25000`（`PT_STATIC_POINT_LIMIT` 可调）、`kViewerInteractionPointLimit = 25000`；**静止、交互、live follow 所有帧统一预算**；只减少“提交/绘制”的点，不改变 source/display/base/颜色缓冲/锚点/picking/选区/Focus。
- UI：`画质降采样` / `交互降采样` / `已筛选 · 画质降采样` 显式标注；无效/空候选不误标。
- 收益：synth live paint 127→21 ms；submitted 206–235k→~24k；real 前段 33.6k→16.8k；后续 P1 改为连续配额填满 25k。
- 说明：P2-2 采用“全局 ordinal stride”，虽然降本但引入时间不稳定 → 被 P2.7-P1 的稳定世界单元配额取代（`submittedStride` 仅保留为有效派生展示值）。

### 3.4 P2-3 — 实时建模（live）动态显示管线

- **Live 颜色/锚点节拍**：`kViewerLiveColorRefreshIntervalMs = 200`（`PT_LIVE_COLOR_INTERVAL_MS` 可调）。device-follow C 移动时：首动立即；间隔内继续移动则合并，冻结锚点/上一有效颜色缓冲，显式 `_dynamicColorsGloballyInvalid`、`_liveColorRefreshPending`；到节拍由 timer 或同 C settle 执行一次 full display pass。同 C 静止 pose 流的 EMA 锚点仍逐 tick 更新，但 full pass 同样合并到节拍。Focus/颜色模式/数据/非交互相机更新不节流。
- **延迟期 append 安全**：`_appendDistanceColors` 识别延迟（`_liveColorRefreshPending || _isInteracting`）：只写新增 display 索引（冻结锚点 + 当前 C），旧索引逐位不变，invalid 保持，待节拍/手势结束统一重着色。
- **Pose 路径去冗余**：`updateDevicePose` 在 chunk plan 生效时只 `_updateRenderPlan + _refreshDynamicColors`，跳过 `_activePoints` 全量拷贝与 Focus 全量 recount（pose 不改 display/选区/Focus 成员；append 已增量维护 Focus 计数）；fallback 路径保留旧逻辑。
- **MappingTaskController 管线**：
  - `_previewOnce` 同一 10Hz tick 最多 drain 4 × 8,192 点的 preview chunks，合并为**一次 `BytesBuilder` append**（原最多 4 次 append/notify）→ 每 tick 一次 notify；语义/重置/边界保持。
  - `_readTrajectory` 先 `File.stat`，大小+mtime 未变且非 force → 跳过 I/O+CSV 解析；stop/finalize `force` 仍全读。
  - 15 列完整 pose 直接 `updateDevicePose`（不再先 `updateLivePose` 造成首个 pose 双重刷新）；旧 12 列仍走 legacy `updateLivePose`。
- **Append 热循环**（8k raw/tick）：
  - 对齐时 `Float32List.view` 直读 raw payload（避免每点 3 次 `ByteData.getFloat32`）；内联坐标轴转换 `(x,z,-y)`；保留非有限点过滤。
  - `ChunkManager.appendDisplayRange` 显式 `touched[key]` 查找（去掉每点 `putIfAbsent` 闭包分配）。
  - `_appendDistanceColors` / `_fullDynamicColorPass` 内联 `colorFor` 的 span/t/`CameraDistanceColors.at(t)`（与 mapper 同运算、同 clamp；颜色逐位测试一致）。
- 收益：headless synth pose avg 80.31→10.37 ms、fullColor 8→2、tick 117.43→45.80 ms；real tick 47.22→28.08 ms；P2-5 后 append synth 16.73→11.93 ms。

### 3.5 P2-4 — Picking / 选区零分配加速

- 旧 `_projectToScreenWithMatrix` 每候选点分配 `Vector3.copy` + sub + perspectiveTransform + `Offset` + `_ProjectedPoint`，picking（120k 预算）与多边形选区（全 display）产生大量短命对象。
- 新 `_projectToScreenFast`：复用 `vm.Vector3 _projScratch`，结果写 `_projScreenX/Y/_projDepth`；第一人称深度用同一 `forward·(world−pivot)` 展开式；`poseActive/forward/near/far/halfW/halfH` 每次操作缓存一次；`_projectToScreenWithMatrix` 与公开 `projectToScreen` 委托它（数值不变）。
- `_findNearestPointImpl`：同 `kViewerPickPointBudget=120000` stride、`kViewerPickRadius=30`、最近屏幕距离优先、等距深度小者优先、仅返回 `Vector3.copy(best)`。
- `_computeSelectionIndicesImpl`：double 版偶奇射线法 `_isXYInsidePolygon`（同公式/同 1e-9 保护/同顶点顺序）；bounds 用 double；索引按 display 升序；<3 顶点/无矩阵返回 null。
- 始终基于**全 display 集**（与 LOD 无关）；新增诊断 `debugPickPointAt` / `debugSelectionIndicesForPolygon`。
- 测试：`test/viewer_pick_selection_parity_test.dart` 用独立重写的 legacy oracle 对 Orbit 正交/旋转/透视 + 第一人称透视/正交覆盖 picking taps 与 4 种多边形+退化，逐点/逐索引一致。
- 收益：real pick 6.188→2.040 ms、选区 5.333→2.259 ms；synth pick 15.943→7.530 ms、选区 31.076→25.715 ms（选 179k）。

### 3.6 P2-5 — Live 源点紧凑 typed 存储

- 旧：每 raw 点创建 `Point3D(vm.Vector3(...))` 存入 `_sourcePoints`（即使重复 voxel 不产生显示点也分配）；10Hz 8k/tick 造成分配/GC/内存压力。
- 新：`Float32List _liveSourceXyz`（growable，x,y,z / 有限点；raw source 轴）+ `_liveSourceCount`；append 不再为 raw 源点分配对象，只为新 voxel 创建 display `Point3D`。`_previewSourceCount = max(totalPoints, snapshotSourceCount + liveSourceCount)`；不淘汰点。
- 密度切换/重建：`_rebuildDensityViewImpl` 先遍历 snapshot `_sourcePoints`，再按注册顺序遍历 live typed source（同 voxel key/cell、每 voxel 首点代表、同 viewer 轴、当前宽度）；NaN/Inf 仍跳过、不计。
- 测试：`test/viewer_live_source_storage_test.dart`（纯 live 批次含重复/新 voxel/NaN/Inf；标准↔超密位置/计数 parity；snapshot+live 混合重建）。
- 收益：synth append 16.73→11.93 ms；headless RSS real 230→209 MB、synth 494→401 MB；密度/显示/颜色完整性不变。

### 3.7 P2.7 — 稳定性（用户反馈“点云一直跳动的出现”）

**P0 诊断**：新增只读 `debugSubmittedDisplayIndices()` 与 `live_stability_bench.dart`（可见前沿追加 8k/tick + follow 移动；`combined` vs `pose_only`）。证明主因是**移动相机下每帧全局 ordinal stride 重排 + 整数 stride 悬崖 + 硬 chunk 剔除**（pose-only 也大量换旧点），append 只是叠加。基线见 §2.2。

**P1 稳定世界单元选点**（`chunk_manager.dart` / `point_cloud_render_scheduler.dart` / `chunked_cloud_figure.dart` / `point_cloud_viewer.dart`）：

1. **稳定 hash 顺序**：`ViewerChunk.displayIndices` 保持到达顺序（Phase 1 全可见 fast path 与 Dynamic fallback 逐字节一致）；新增 `samplingOrder`：chunk 内 `stablePriority(index) = (index * 0x9E3779B1) & 0xFFFFFFFF`（奇数乘法置换，均匀无并列）升序。build 时生成；append 仅对本 chunk 线性归并（旧相对顺序不变）；其它 chunk 完全不动。
2. **显式提交列表**：`ViewerRenderPlan.submittedDisplayIndices`（复用 `Uint32List`，`submittedIndexCount`）；figure 的 `stableSampling` 分支只遍历这份列表（no global ordinal/stride）；legacy 手建 plan/fallback 保留旧行为。`submittedStride` 变为有效派生值 `ceil(candidates / submitted)`（仅 UI/诊断展示）。
3. **连续配额（替换 stride）**：
   - 候选 ≤ 预算：全部提交（到达顺序，保持既有一致性）。
   - 超预算：每 chunk 分配 `samplingOrder` 的**前缀配额**；base = 1（每 raw-visible 非空 chunk 保底覆盖；chunk 数超预算时 base=0）；
   - **sticky**：上一 plan 的该 chunk 配额保留；新可见 chunk 从 base 开始；不每帧按比例重算旧 chunk；
   - **frontier 份额**：被最新 live append 触碰的 chunk 至少获得 `kViewerLiveFrontierBudgetPermille = 100`（10%；`PT_LIVE_FRONTIER_PERMILLE` 可调）× 预算的共享份额（按候选数分配 + round 余数）；`kViewerLiveFrontierWeight=1.5` 用于 headroom 增长加权；
   - **headroom 增长**：仅追加配额（只加不减），按剩余容量加权（frontier 权重）；旧前缀保留。
   - **超预算裁剪顺序**：① 仅被可见性 hold 保留的 held chunk → 0；② 非 frontier raw-visible chunk 中配额最大的先裁到 base；③ frontier chunk 裁到 base；④ 兜底。只动尾部，不重排旧前缀。
   - **滞回/驻留**：sticky 配额 = 配额滞回；`kViewerLiveChunkVisibilityHoldFrames = 3`（~300ms @10Hz）仅 live-follow：刚离开视锥的 chunk 保留几帧（`rawVisibleChunkCount` 记录原始通过 AABB/frustum 的 chunk 数）；静态 Orbit/post `hold=0`，Phase 1 精确剔除/测试不变。
   - selection mask 改变或 chunk generation 改变（load/clear/density rebuild）→ sticky 配额重置。
4. **调参取舍**（同一 bench；`p2-7-p1/logs/tuning_frontier_*.log`）：10% → real 旧候选留存 0.956 / synth 0.941，新点立刻显示 61% / 42%；15% → 0.938 / 0.901、75% / 62%；20% → 0.933 / 0.878、83% / 75%。**默认 10%**（优先旧云稳定；未立刻显示的新点仍保留在 display 中，随 headroom 渐进出现）。
5. 结果见 §2.2：P0→P1 旧候选留存 real .644→.956、synth .314→.941，pose-only 1.000；旧点被换 real 71,222→18,159、synth 129,319→15,114；新点立刻显示 50→61% / 10→42%。

**P2 live 视觉平滑**（live-only；静态 PCD 浏览保持立即切换、无 timer/overlay）：

- 可行性：`tool/phase2_bench/alpha_fade_probe_test.dart` 验证 `drawVertices(..., BlendMode.dst)` 逐顶点 alpha 生效（alpha 128 红点在白底读回 (255,127,127)）；无需换 painter/拆 draw。
- **新点淡入**：`_displayRevealMs`（aligned display）；首 live batch 立即 revealed；新点首次进入提交集时记录时间 → 220 ms（`kViewerNewPointFadeInMs`）alpha 0→1；被预算隐藏的点真正出现时才起算。`colorModulator` 在写顶点色时乘 alpha，不写回 base 颜色缓冲。
- **旧点淡出 overlay**：paint 时比较上次/当前提交集；被移出且仍在显示的点进入 `_fadeOutIndices`（≤`kViewerMaxFadeOutPoints=4096`），180 ms（`kViewerPointFadeOutMs`）alpha 1→0；与 active 点在同一次 `drawVertices` 的同一顶点缓冲（`verticesCount = (submitted + transition) × 6`）；**不占 25k 预算、不计入 submitted/visible/选区/Focus**；显式 `transitionPointCount`。
- **距离颜色插值**：`_fullDynamicColorPass` 覆盖前快照上一有效缓冲到 `_prevColorBuffer`；`_modulateSubmittedColor` 在 180 ms（`kViewerLiveColorTransitionMs`）内以整数 0..256 权重 lerp prev→current；t=0 返回旧色（与上一帧连续）；base buffer 始终是新全量 pass 结果；只作用于 ≤25k 提交点，不增加全量 pass。
- **防抖 settle**：无持续动画 Timer；每次 paint 若仍有 fade/颜色过渡，把单个 trailing settle Timer 重置为 `now + 240 ms`（`kViewerVisualSettleDelayMs`）；连续 10Hz tick 时 timer 不断后推 → **不增加绘制帧率**，fade 在正常 tick paint 上推进；数据流停止后一次 settle repaint（`_sceneNotifier`，不触发宿主 setState）补终值；dispose/reset 取消。
- 视觉平滑只在 `_livePreview`；静态/legacy/fallback 不启用；P2 测试 `test/viewer_live_visual_smoothing_test.dart` 3 项；P1 测试 `test/viewer_stable_submission_live_test.dart` 2 项 + scheduler P2.7 4 项。
- 成本：headless paint real +~3–5ms、synth +~5ms；无持续额外帧率；见 §2.2。

### 3.8 v0.27–v0.28 — 显示界面整理（v0.27 首次调整 + v0.28 按用户更正）

- **移除实时建模第一人称画面中央的蓝线**：根因是“跟随位姿参考环”——`buildFigures` 里以相机/pose 为圆心、在重力水平面画 40 段 `0x6600E5FF` 圆环；第一人称相机正好在该平面内，圆环投影成横贯画面中央的蓝/青色细线（见 0.26 截图）。v0.27 删除 follow ring 绘制（`point_cloud_viewer.dart`）；跟随位姿/局部 5m 窗口/轨迹/坐标轴保留；PCD Orbit 视图中的坐标轴不动。
- **实时建模「聚焦」保留（v0.28 用户更正）**：v0.27 曾误删 live Focus（`showFocus:false`），用户明确「聚焦不应该去除掉」，v0.28 已**恢复**：`ViewerAnalysisBar` 恢复为对 PCD 与 live 都显示 `聚焦` /（开启后）清除·退出/状态提示；跟随态左下 bar 显示 `聚焦`，手动拖动离开第一人称后显示 `聚焦` + `回到第一人称`，点击恢复跟随后 `回到第一人称` 消失、`聚焦` 保留；Focus 全 display 语义/原有 controller 测试继续；无覆盖/热力 UI。
- **移除「视野模式」1m/5m/10m 选项**：删除 `FollowRangeRow`、range chips 与跟随行 trailing 的 `标准 5m`；`FollowControls` 只保留「跟随位姿」开关（trailing `跟随中` / `全局`）；内部默认仍为 standard 5m（`kViewerFollowRangeMeters`），`ViewerFollowRange` / `setFollowRange` API 保留但 UI 不再暴露；窗口 HUD 与 terminal dock 仍可用跟随开关。
- **全屏「显示」直接替代「控制」**（用户确认方案 A）：删除全屏控制面板（`LiveActiveControlPanel` / `LiveTerminalControlPanel` / `ControlActions` / `live_control_panel.dart`）与 `_LiveOverlay.control`；左上角由「控制」改为 **「显示」**（key `live-display-button`），点击直接打开「显示设置」overlay；原控制面板里的 **停止** 保留为独立琥珀色悬浮按钮（`live-stop`，active/starting/stopping 时显示；terminal 无）；**v0.28 按用户更正：停止并保存放回右下角**（`right:10 / bottom:10` 悬浮；info rail 展开时移到 rail 左侧、`live-analysis` bar 右侧预留避让，不重叠）；「退出全屏」仍独立在左上角（与显示并排）；原全屏跟随位姿/状态/适配/回放速度入口移除（窗口模式仍保留 HUD 跟随/状态/回放速度与 viewer 适配/显示 rail）；窗口模式 HUD 的停止仍在左侧 HUD 底部（未改）。
- 测试：更新/重写 live 页面测试（旧的 v0.19 控制面板、v0.21 全屏回放速度、v0.23 全屏跟随、v0.24 视野模式、v0.26 live 聚焦、全屏控制面板布局组已替换为 v0.27/v0.28 测试）；v0.27 全屏显示直开、独立停止、布局、窗口跟随、range 移除断言；**v0.28 恢复 live Focus 测试**（全屏：聚焦 toggle/状态/清除/退出 + 回到第一人称；窗口：聚焦 toggle；no coverage）并把停止位置断言改为右下角/不与聚焦 bar 重叠；PCD Focus 测试保留；controller 环测试改为断言 ring 为空。全量 **387 tests all pass**（旧废弃 UI 用例删除；live Focus 恢复用例替换原删除用例，总数仍 387）；analyze clean。
  - 说明：实时建模 UI 简化 / 旧废弃用例移除使总测试从 400 降至 387；PCD 查看器与 live 的 Focus 测试均保留/恢复。

### 3.9 v0.29 — 「快速出 PCD」：录包后台极速直出、不显示建模过程、直接打开结果

- **定位**：面向已录 `.zz` / `.pcap` 的离线/回放场景；用户确认方案 A。实时采集仍按真实时间（不在本模式范围）。
- **入口**：`文件` tab → 录包卡片三点菜单 / 底部信息弹层 →「⚡ 快速出 PCD」；点云无、未注入回调时隐藏。`FileManagerPage.onFastPcdFile` → AppShell `_onFastPcdFile` → `task.startFastPcd(path)`。
- **同一算法、最快速度**：`startFastPcd` = `startReplay(path, fast:true)`；仍走 `startMapping → 回放注入雷达 loopback → SLAM → stopMapping(pcdPath)` 保存 PCD + 轨迹 sidecar，**不另写简化算法、不绕过 SLAM**。回放速度 `fastReplaySpeed`：v0.29 初版用 native 上限 8×；**v0.29-fix 已改为安全档 2.0×**（8× 真机反馈保存 PCD 出现离散错误点：≈23.6MB/s/≈18,260包/s 超链路容量 → UDP 丢包/点云-IMU 错配）。
- **算法优先的运行时**：fast 模式仅启动 100 ms 一次的 `status` 轮询；**不启动** UI tick（10Hz）、`preview`（`readPreviewChunk`）、`snapshot`（`snapshotPcd`）与逐 tick 轨迹 CSV 读取；停止时**跳过** `_viewer.loadSnapshot(saved)`（结果由 PcdViewerPage 自行加载）。普通回放/实时建图路径不变；用户 `replaySpeed` 不被篡改（fast 用 effective 8×），`clearResult`/下次普通回放仍用用户设置；`retryReplay` 保持上次 fast。
- **无建模过程**：`AppShell` 在 `task.isFastPcdMode && phase != idle` 时整壳替换为 `_FastPcdScreen`（浅色卡片：图标 + 标题 + 文件名 + 进度条 + 已处理 N/M 包 + `2× 快速 · mm:ss` + 说明 + 取消）；不构建 tabs、`LiveMappingPage`、`PointCloudViewer`、HUD、info rail、显示/停止/聚焦等任何建模 chrome。`PopScope(canPop:false)`；取消 = `stopTask()`（保存已注册部分、不自动打开、回文件页）；失败 = 错误卡片 + 重试/返回文件。
- **直接结果**：回放结束由 `_pollOnce` 自动 `finishActiveTask` → 保存成功且 PCD 存在 → AppShell 直接 `Navigator.push(PcdViewerPage(filePath: pcdPath, fileName: baseName.pcd))`；从结果查看器返回 → `task.clearResult()` → 文件 tab（新 PCD 在「点云」列表），任务 idle、fast 标记清除。没有 live 结果 overlay /「建图完成」过程卡片。
- **测试**：controller +2（fast 8× 无 preview/snapshot/viewer、自动保存、不污染普通回放速度；失败重试保持 fast）；文件入口 +1（仅录包、菜单/弹层、回调、异常提示）；AppShell flow +3（成功：从文件入口到进度屏→无建模/无 viewer→直接 PcdViewerPage→返回文件；取消；失败/返回文件）。总 **393 tests all pass**；analyze clean；format 111 files 0 changed；证据 `docs/evidence/phase2/p2-10-fast-pcd/`。
- **v0.29-fix 根因/修复**：用户真机反馈 8× 快速出 PCD 保存的 PCD 整体正确但夹少量离散错误点（仅 8×；普通实时建图/普通回放/显示/测量无关）。8× 真实录包速率 ≈23.6MB/s、≈18,260 包/s（TestData 379.5s/1.13GB 为 2.95MB/s、2,282 包/s）超过雷达 loopback→Dart 80ms 重排/逐包转发→native ingest 安全容量 → 丢包/点云-IMU 错配；且 `replay.finished` 只代表发送完，旧逻辑立即停止会截断尾部。修复：**fastReplaySpeed 8→2×** + **停止前排空**（继续 100ms 轮询，等原生 telemetry.totalPoints/processed 连续 2 次不变且 ≥3 次轮询≈300ms，或 5s 上限再 finish）；controller 新增对应断言测试。8× 已禁用；2× 需用户同一录包复测；若仍异常下一步丢包检测/自动降速或 1×。未真机复测。
- **限制/审计**：仅 `.zz/.pcap` 录包；取消按原停止语义保留已注册部分 PCD（只是不自动打开）；进度是回放已发送包数，不是 SLAM 逐帧进度；未跑原生构建/真机、无截图。

### 3.10 v0.30 — 选点与两点长度（独立测量模块，不改变 PCD 优化管线）

- **范围**：静态 PCD 结果页（`PcdViewerPage`），实时建模页不变。新增 `lib/measure/measure_geometry.dart`（纯几何）+ `lib/ui/library/pcd_measure_widgets.dart`（overlay/浮窗/飞行控件）+ `PcdViewerPage` 测量会话；PCD 查看器既有渲染/25k LOD/live 平滑/Focus/第一人称不参与测量。
- **选点 P0**：全 display `pickCandidatesAt`（不走 120k 采样 budget；不受 25k render LOD/淡出/Focus/选区影响）；准星磁吸 + 候选圆环/连线 + 放大镜 3.2× + 候选 `1/N` 换一个 + 无候选提示（不静默取远点）；吸附 8/16/26px；`选点` 时全 display 精确重算；Orbit 轻点选点保留；撤销/清空/删除；进入测量关 Focus/清选区，退出恢复工具/Focus；测量浮窗右侧停靠。
- **漫游飞行 P1**：`beginFreeFly/endFreeFly` 6DoF 相机复用 first-person 投影/拾取；完整保存/恢复原 Orbit/第一人称；D-pad + 升降 + 精调（0.015m）+ 复位视角 + 拖动转向（0.16°/px，pitch±85°）；软边界 AABB+1.5m；与环绕切换；不改变 live/轨迹/位姿语义（`firstPersonActive` 等 getter 排除 fly）。
- **长度**：`measurePointPair`：3D 欧氏距离（主值）+ 水平（⊥up）+ 带符号高差 + 坡度%/坡角；up 优先轨迹重力→源 +Z；3 位小数显示，标注「点云估算，非计量级」；`LengthRecord` 列表（当前页面会话，未持久化/导出）。
- **未做**：角度/面积/体积/截面（禁用占位）；sidecar/报告；平面/边缘/角点吸附、端点拖动；桌面 WASD；真机验证。
- **测试**：+12 → **405 all pass**；analyze clean；format 116 files 0 changed；原 PCD 查看器 27 项回归全过；证据 `docs/evidence/phase2/p2-11-measure-crosshair/`。

### 3.11 v0.31 — 实时建模查看器 vs 事后结果查看器分离；事后完整静态 + 冻结颜色；去除适配

- **职责分离**：实时建模查看器（`LiveMappingPage` 内嵌 `PointCloudViewer`）只保留 Focus/显示/状态等实时功能，**不显示测量/漫游等事后功能**；测量（准星/漫游/长度）只在事后 `PcdViewerPage`。live 渲染仍保持 25k 稳定选点/frontier/sticky、动态相机距离色、fade/颜色过渡（`postViewMode` 默认 false，仅 PcdViewerPage 设 true）。live 测试新增断言 `pcd-viewer-measure`/`pcd-measure-*` 不存在。
- **事后最完整静态数据**：`PointCloudViewerController.postViewMode`；静态非交互时 `_activeRenderBudget` = display 长度、`staticPointLimit` = display 长度，所有**视锥可见** display 点提交（无 25k LOD；保留 chunk 视锥剔除）；交互手势时仍 25k 预算；松手恢复全量。29,791 点网格测试：默认视图 26,381 visible → 静态 submitted 26,381（>25k）；交互 ≤25,000；松手 26,381。不修改 display/source/pick/selection/Focus。
- **事后颜色冻结**：post 距离色首次刷新捕获 `_postColorCameraViewer`；之后 Orbit/缩放/平移/手势恢复均用冻结参考相机，不再随相机重算（`debugDynamicColorBuffer` 逐项不变）；Focus/颜色模式切换在冻结锚点下仍更新；数据加载/密度/模式切换重置锚点一次再冻结；高度/单色本来静态；live 动态颜色不变。
- **去除适配**：PCD 查看器右下工具 4→3：工具/显示/全屏（`pcd-viewer-fit` 移除；`工具` 的选区/旋转中心/重载/数据概览保留）；live 窗口右侧 rail 只保留「显示」（`live-rail-fit` 移除）；`resetView` API 保留（测试直接调 controller.resetView 验证复位）。
- **测试**：+1（v0.31 事后查看器）→ **406 pass**；PCD 27、live 34、measure 6 更新后全过；analyze clean；format 116 files 0 changed；证据 `docs/evidence/phase2/p2-13-post-view-separation/`。
- **限制**：静态全量在 111k/509k/1M 的真机帧时/内存未测（用户要求最完整；若过大可后续加开关/上限）；不关闭视锥剔除；冻结锚定首次/切模式相机；live 25k/动态颜色/fade 未变。

### 3.12 v0.32 — 事后交互均匀稀疏；测量紧凑 HUD/悬浮窗/选点 FAB；雷达左上；漫游速度可调

- **均匀稀疏**：`uniformInteraction`（仅 postViewMode）→ 交互超预算时 Bresenham 在候选到达顺序上等间距选恰好 limit 个；替代 hash 配额（不再随机散点；26k→25k 不再只剩一半）；静态全量、松手恢复全量、live 仍 hash。新增 scheduler 单测（12 候选/4 → `[10,1,4,7]`）+ 事后测试恰好 25,000 且保持到达顺序。
- **测量 UI 紧凑化**：默认隐藏大面板；左上雷达/放大镜（r=38）；顶部状态胶囊 `第 1 点 · 候选 1/2` + 短提示；右上结果/窗口胶囊（`长度 1 · 5.000 m`）；右下独立 68px 选点 FAB（多候选左侧「换一个」）；小悬浮测量窗（≤270×232，右上，默认隐藏；点胶囊开、× 收、切相机自动收），内容只留长度/吸附/相机/结果详情/撤销/清空/退出/记录；**移除全部说明段落、脚注和角度/面积/体积/截面占位**；提示缩短。测量入口/Focus/工具在测量时仍隐藏，退出恢复。
- **漫游速度**：基准 2.0m/s；1×/2×/4×/8×，默认 2×≈4.0m/s（原 1.64）；`measure-fly-speed` 循环（`2×→4×→8×→1×`）；精调 0.15×；飞控 left:100 避开左上雷达；复位胶囊在选点上方；窗口打开时隐藏胶囊/复位。
- **测试**：+1 scheduler；measure 6 重写/更新；全量 **407 pass**；analyze clean；format 116 files 0 changed；证据 `p2-14-uniform-thinning-compact-measure/`。
- **限制**：未真机测手势/观感/性能；均匀为候选顺序等间距（非屏幕空间 tile）；live 交互仍 hash；说明文字已精简但教程模式未做。

### 3.13 v0.33 — 事后默认不出现轨迹；测量模式自由选区；「近看 1m」第一人称跳转

- **事后默认无轨迹**：`PcdViewerPage` 初始化 `setShowTrajectory(false)`；概览轨迹事实仅当 `showTrajectory` 才显示；`restoreDefaults` 在 post 模式回默认仍关闭；侧车数据/第一人称姿态仍加载；`显示 → 轨迹` 可随时开关（即时绘制/隐藏，不重载）；重载保持关闭；手动开启后重载跟随新轨迹；live 默认不变。
- **测量自由选区**：`measure-region` 左下胶囊：`选区` → 进入 viewer 自由绘制（HUD/十字/雷达/选点/飞控隐藏；顶部短条 `绘制选区` + `取消`）→ 闭合圈完成；按钮变 `清除选区`、短提示 `已选 N 点`；`pickCandidatesAt` 按 `_selectedMask` 跳过未选中点：圈外准星 `未对准`/不能选点，区内正常磁吸/换一个/长度；清除恢复全量；取消/退出清除；返回键先取消选区→收窗→退出；测量中选区/旋转中心长 SnackBar 被抑制（短提示代替）。
- **近看 1m**：`freeFlyJumpNearSources(sourcePoints, distance=1.0)`：候选点集合源坐标均值 → viewer `(x,z,-y)`；从当前相机朝目标方向距 1.0m（软夹边界）并正对中心（pitch ±85°）；自动进入/保持漫游，收窗切飞控；新姿态成为 `复位` 位；`endFreeFly` 还原原 Orbit/位姿；`近看 1m` 胶囊（`measure-jump`）位于选点 FAB 上方（飞行时 `复位` 在其上；窗口开时隐藏）；环绕/漫游均可用；飞行中可再跳；无候选短提示 `无候选点`。
- **测试**：新增 2 项（自由选区、近看 1m）；PCD viewer 27 项轨迹默认/开关/恢复默认/重载/12/15 列侧车适配全过；测量 8 项；全量 **409 pass**；analyze clean；format 116 files 0 changed；证据 `p2-15-measure-region-jump-trajectory-default/`。
- **限制**：未真机（选区手势/大点云耗时/近看舒适度）；1m 为候选集合中心距离；选区为屏幕空间闭合多边形；轨迹默认隐藏、数据保留；教程未做。

### 3.14 v0.34 — 测量选区可多次叠加；移除「近看 1m」；选区按钮右中；漫游视野可调

- **多区域选区**：`_selectionPolygons` + 并集 `_selectedIndices`；已有选区时 `继续选` → `startSelectionMode(additive:true)`：保留旧选区/计数，绘制期间显示全量（`_selectionFilterSuppressed`），闭合后并入新区域；`取消`追加保留原选区；`清除`/退出清空；密度/重载用 `_computeUnionSelectionIndices` 重投影并集；`pickCandidatesAt` 仍只考虑最终并集选区。测试：A/B→C 未对准→继续选 C→C→A=5.000m→清除→取消保留→退出清理。
- **移除「近看 1m」**：删除按钮、页面 handler、控制器 `freeFlyJumpNearSources`、近看测试；飞行 `复位` 从左下（left:12,bottom:10）保留；p2-15 标注历史。
- **选区按钮右中**：`measure-region` 右侧垂直居中；`选区`/`继续选`；已有选区时下方 `清除`（`measure-region-clear`）；窗口开时隐藏该组；与选点 FAB/换一个/复位/顶部胶囊不重叠（800×360 canvas 237 布局通过）。
- **漫游视野可调**：@状态胶囊下方 `视野 65°` + `−/+`（`measure-fov-dec/inc`；5° 步进，controller 限幅 35–85°）；仅漫游显示；进入保存原 FOV 默认 65°，切回环绕/退出恢复；测试 65→70→75→65、切环绕后控件消失/FOV=65。
- **测试**：measure 7（选区重写/近看删除/FOV）；PCD 27、live 34；全量 **408 pass**；analyze clean；format 116 files 0 changed；证据 `p2-16-multi-region-fov/`。
- **限制**：未真机（多选手势/大点云耗时/FOV 观感）；选区为屏幕空间闭合多边形；继续选显示全量；近看 1m 已移除；教程未做。

### 3.15 v0.35 — 选区「继续选」改为交集缩小；漫游默认速度/灵敏度下调

- **选区**：v0.34 并集继续选在旧选区内再画圈无变化 → 改为 **refine 交集**：`继续选` 保留旧选区显示（不再显示全量），画圈后 `selected = base ∩ hits`；空交集保留旧选区 + `未选中新点`；取消保留旧选区；清除/退出清空；重投影使用 `_computeIntersectionSelectionIndices`（P1∩P2∩…）；测试覆盖 A/B→窄圈只剩 A→空交集保留→清除/取消/退出。当前不支持“加选”。
- **漫游灵敏度**：默认 **1×≈2.0m/s**（原 2×≈4.0）；预设 **0.5×/1×/2×/4×**（原 1/2/4/8）；按住周期 55→**45ms**、步长 0.11→**0.09m**；单次点按 0.22→0.09m；精调 0.15×；转向 0.16→**0.12°/px**；速度标签支持 `0.5×`；FOV 行为不变。
- **测试**：measure 7（选区/飞行更新）；PCD 27、live 34；全量 **408 pass**；analyze clean；format 116 files 0 changed；证据 `p2-17-refine-selection-fly-sensitivity/`。
- **限制**：未真机确认新手感；继续选仅缩小/交集；选区为屏幕空间闭合多边形；教程未做。

### 3.16 v0.36 — G1 测量五项：角度、面积、OBB/AABB 体积、高度场体积、截面（仅内存记录）

- **范围**：用户审计通过 G1 五项；高度场方案/口径接受；默认 OBB；仅内存记录；UI 接受。
- **算法**（`lib/measure/g1_geometry.dart`，纯 Dart；71 项单测）：角度（3 点，夹角+补角，退化）；面积（Newell 3D + 水平投影 + 周长 + PCA 平面度/非平面/自交）；OBB（2D 凸包 + 最小外接矩形 + 1%/99% 高度分位 + AABB 对照 + 8 cornors 有序 + yaw [0,180)）+ 高度场（水平自动 5%/手动 ±/三点基准，网格默认 8cm，顶部 90%/最高/中位，上/下/净、投影、覆盖率、警告；无效三点回退水平）+ 截面（X/Y/Z slab、凸包面积/宽高/周长、切片点采样）。
- **UI**：小窗工具 chips（长度/角度/面积/体积/截面）；面积≥3 点 `完成`（底部中央）；体积/截面 `计算` FAB 或窗内 `计算`；体积方法 OBB/高度场、范围 选区/全部、高度场基准/网格/顶部、三点基准点选；截面轴/位置 ±5cm/厚度/实时预览；overlay 线/填充/线框/足迹/切片；记录通用 `MeasureRecord` 按工具编号；结果 name/value/detail 含方法/覆盖/警告。
- **数据源**：`controller.measurementSourcePoints(selectedOnly)` 全 display 源坐标（选区 mask 过滤）；不用 25k LOD；不改渲染/live。
- **测试**：全量 **481 pass**（408 + 71 + 2）；analyze clean；format 119 files；证据 `p2-18-g1-angle-area-volume-section/`。
- **限制**：仅内存记录（无 sidecar/导出）；同步计算未真机/未 1M 基准；截面位置 ±5cm 无滑杆；折线/周长、平面吸附、视图预设、房间/墙面/凸包/体素/多法、持久化、教程未做。

### 3.17 v0.37 — P1 三视图选点模式 + P2 特征候选（极值/凸包/OBB 角点）

- **P1 三视图**：新 `PcdThreeViewPicker`（独立全页覆盖，仅点选工具）；重力对齐 `e1/e2/up`；俯视(u,v)/正视(u,h)/侧视(v,h)；参考点抽样、命中/候选完整范围（选区或全部 display 源坐标）；点击候选（22px，≤12）→ 三视图同点高亮 → 其他视图点候选互证切换 / `换一个` / `确认` 进原草稿；长度/角度/三点基准完成自动关，面积留模式后 `返回`+`完成`；`返回`/系统返回不丢已选；每视图平移/双指缩放；浮动 `measure-three-view` + 小窗 `measure-three-view-window`。
- **P2 特征候选**：最高/最低（实际点）、OBB 8 角点（合成精确角，OBB 有效时）、每视图 2D 凸包顶点（≤12k 抽样，每视图≤8，实际点）；琥珀菱形三视图同步；`特征` 循环或点菱形；不自动吸附；上限 48；未做 2D 轮廓角点/3D 自动拐角（P3）。
- **测试**：P1 俯视重合 A/B 消歧→正视选 B→长度 1.118m（非 1.000m）；P2 8 角盒 最高→最低→OBB1 坐标与 `measureObbVolume.corners[0]` 一致→确认→3D 完成；全量 **483 pass**、analyze clean、format 120 files；证据 `p2-19-three-view-picking/`。
- **限制**：未真机/未 500k–1M 打开耗时；三视图仅点选工具、无 3D 预览；OBB 角点为包围盒角；2D 凸包为抽样外轮廓；未做轮廓角点/3D自动拐角；记录仅内存；教程未做。

### 3.18 v0.38 — 选点 UI 重做：主 3D 画面不变 + 两个局部俯视/侧视小屏；特征候选并入主界面

- **用户反馈**：v0.37 全屏三视图不符合预期；想要主屏仍是原 PCD 查看器画面 + 两个小屏显示当前点的俯视/侧视图辅助判断。→ 移除全屏三视图；保留主 3D/HUD/手势；新增 `PcdPickAuxViews`（底部中央两小屏，当前候选 ±0.8m 局部俯视 e1–e2 / 侧视 e1–up；白点/当前候选氰环/其它候选橙环/特征琥珀菱形；IgnorePointer；候选空隐藏）；`完成`移左列（环绕52/飞行94）。
- **P2 特征保留并入主 HUD**：`buildPickFeatures`（最高/最低/OBB 8角点/2D凸包≤8/视图，上限48）；左下 `特征`→最高；`换一个`→最低→OBB1..8→轮廓；再点`回准星`；`选点`确认特征坐标（OBB 合成精确角）；撤销/清空/换工具/选区变化清除；不自动吸附。未做轮廓角点/3D自动拐角。
- **测试**：v0.38 辅助小屏/特征 2 项（测量共11）；全量 **483 pass**（首次无关 live color cadence flaky：单跑通过、重跑全量通过）、analyze clean、format 121 files；证据 `p2-20-main-aux-pick-views/`。
- **限制**：未真机/未大点云局部扫描耗时；小屏固定 ±0.8m 无缩放/平移只读；记录仅内存；教程未做。

### 3.19 v0.39 — 选点第一阶段：新数据结构（纯新增，未接入）

- `lib/picking/`：`SurfaceModel`/`PlaneModel`、`SurfaceCandidate`、`GeometricPickResult`、barrel；33 项单测；现有运行时代码零修改、无运行引用；全量 516 pass、format 129。详见 `MD/PCD选点逻辑说明.md` §18。

### 3.20 v0.40 — 选点第二阶段：深度分层 + 局部空间聚类（服务 + collector；未改 HUD/确认）

- **collector**：`collectPickCandidatesAt`（共用 `_collectPickScratch`：全量 display/选区 mask/pose 裁剪/投影/源坐标；默认 cap 512、硬 4096、scan budget 500k 确定性 stride；无 12 预截断）；旧 `pickCandidatesAt` 顺序/半径/cap24 不变。
- **相机深度**：`CameraDepthAxis` + 控制器 `cameraForwardSource`/`cameraForwardViewer`；源米制 `forward·(p−origin)`；不用 NDC `depth`。
- **服务**：`SurfaceGroupingService`（`maxInputCandidates=1024`；spacing=NN 中位；noise=局部深度平面残差中位；gapT=max(2×spacing,3×noise,0.01×|medianDepth|,0.01m)；层内聚类半径 max(2.4×spacing,2.4×noise,0.03m)；稳定 ID `surface-l{层+1}-g{组+1}`）；`SurfaceCandidate` + `representativeDepthMeters`/`geometricQuality`（`SurfaceQuality`，planeResidual null）；`DepthLayer`/`SurfaceGroupingStats`；`CrosshairSurfaceGrouper`（collector→axis→service）。
- **场景**：单面 1/1；前后两面 2/2；三面 3/3；斜平面 1/1；同深度分离 1/2；稀疏斜 1/1；噪声 1/1（noise .0216, score .823 vs .888）；噪声两面 2/2；空/无效 0/0；确定性通过。
- **性能**（standalone Windows VM debug test）：collector 1600 display→512 候选 ≈4ms；服务 1200→1024 ≈88ms；1500→1024 ≈36–93ms（checks≈1.22M）；小场景 0.2–10ms；全量并行时峰值 ≈333ms。未真机/未 1M 全量扫描基准。
- **未做**：页面/确认/HUD 接入；表面锁定 UI；平面拟合/RANSAC；倾斜且深度重叠双面的分离保证。全量 **548 pass**、analyze clean、format 138；证据 `p2-21-pick-depth-clustering/`。

### 3.21 v0.41 — 第三阶段 Auto Surface Snap：自动推荐 + 人工表面切换

- **服务** `SurfacePickService`：有效性（支持≥max(6,5%)、连续性≥.5、聚类质量≥.30、可用拟合质量）；综合评分（depth .40/support .20/continuity .15/cluster .15/fit .10 可归一化；frontness=1−(d−min)/max(span,spacing,.01)）；auto 最高分；`SurfacePickState{autoRecommendedSurfaceId, manualSelectedSurfaceId, isLocked=false, activeSurfaceId/index, validSurfaceCount, canSwitch, origin, activeOption.snapResult}`；next/prev/select/clear；manual 按 displayIndex 重叠跟随组重排、消失/无效/单面清除；`updateFromController/Candidates/Grouping`。
- **UI**：HUD `表面 i/N`/`· 手动`；`measure-surface-prev/next`（valid>1），manual 时 `measure-surface-auto`；主屏表面成员青点+标签+雷达表面成员；俯/侧小屏青环成员、其它面橙环；`选点` fresh 表面 snapResult.position（surfacePoint=anchor；有模型→投影）；无可靠→`无可靠表面` note+旧 raw 回退；P2 特征优先；旧 12 点/特征/草稿/工具流程保留。
- **测试**：service 13 + widget 3（含 1.3× 双面切换/确认 0.600m、单面无切换、无可靠回退）；全量 **564 pass**、analyze clean、format 140；证据 `p2-22-auto-surface-snap/`。
- **限制**：未实现正式锁定；无平面拟合；分组在每次刷新同步运行（未真机/性能重测）；快速点击仍原始点；倾斜重叠双面不保证分离。

### 3.22 v0.42 — 第四阶段 Auto Surface Snap 表面锁定状态机

- **服务/数据**：`SurfaceLockConstraint`（源坐标局部平面 PCA+Jacobi、成员源点/displayIndex token、质心/patch 半径/RMS、几何派生 identityKey）；`CameraRay`；`SurfaceSnapService`（包装既有 `SurfacePickService`，AUTO 语义不变）提供 `auto/locked/switching`；锁定 ID 稳定、label/切换目标按成员重叠 ≥50% 关联；SWITCH 清旧约束/预览，成功锁新面，失败 preview/snapResult=null+原因、可重试/解锁；出 patch/平行/后方→仍 LOCKED、确认禁用+原因；`invalidateLock(reason)`→AUTO。
- **确认/快速点击**：表面管理态（AUTO 可靠/LOCKED/SWITCH）`_confirmMeasurePoint` fresh 后仅用 `preview.result`；无预览 hint+不添点、不回退 raw；`_onMeasureTapAt` 在特征/表面管理态=同 `_confirmMeasurePoint`；`PcdMeasureConfirmFab.enabled=false`；P2 特征与 AUTO 无可靠表面旧稀疏 raw 回退显式保留。
- **UI**：`measure-lock` 锁定/解锁；`已锁定 · 表面 i/N`、`切换失败 · 表面 j/N`；原因 note；无预览隐藏表面预览/aux；有效时预览=射线∩锁定平面；单面锁定无切换器。
- **边界**：进入/退出/切工具/选区/重载→释放；相机模式/飞行/清草稿/撤销/删记录/特征切换→保留（`_load` reset、`invalidateLock` 单测；其余代码检查）；详见 `p2-23-surface-lock-state-machine/README.md`。
- **测试**：service +12、widget +3（quick tap=选点且确认 0.600m；粗糙目标切换失败→禁用+原因；有效切换 label/aux）；全量 **579 pass**、picking **80**、measure **17**、analyze clean、format 143；证据 `p2-23-surface-lock-state-machine/`。
- **限制**：未真机/性能重测；局部平面非曲面拟合；轨道 pan 未做反投影补偿；P2 特征/旧稀疏 raw 回退为显式例外。

### 3.23 v0.43 — 第五阶段 表面约束下的局部平面几何吸附 + 原始点回退

- **几何**：`SurfaceGeometrySnapper`（`surface_geometry_snap.dart`）：锁定表面成员近准星局部支持（自适应半径/≥4/扩选）→ PCA 局部平面（法线/中心/RMS/max residual/支持数）→ 质量门（残差、面内分布/凸包面积、射线夹角 sin≥.18、凸包内+边界净距 .008m、最近支持≤.30m）→ 局部平面∩射线；`confidence` 7 因子（support .22/residual .18/distribution .15/density .15/boundary .12/incidence .10/proximity .08）；`GeometricPickResult` 增 `surfaceId/snapType/fittingError/supportPointCount`。
- **回退**：几何失败 → 仅当前锁定表面原始点（最近射线≤.12m）`lockedRawFallback`（anchor/original point、fittingError null、supportPointCount 1、note `原始点回退：<原因>`）；原始点也不可靠 → preview/snapResult=null+原因+选点禁用，仍 LOCKED、不切面；SWITCH 约束 RMS 门仍先行；AUTO 不变。
- **精度**：合成 48 配置×12 + 实际 2 PCD 各 14 锚点×3 视角；合成无噪声≈0，噪声/稀点/浅视角增大；实际参考平面（0.6m 邻域，RMS~10mm）自参照：几何中位 1.4–9.0 mm vs 原始最近点 4.8–9.0 mm；浅视角几何可更差；**无固定毫米承诺**；见 `p2-24-surface-geometry-snap/accuracy-report.md`。
- **测试**：geometry 9 + accuracy 2 + widget 1 → 全量 **591 pass**、picking **91**、measure **18**、analyze clean、format 146；证据 `p2-24-surface-geometry-snap/`。
- **限制**：仅局部平面；实际精度自参照非外部真值；默认阈值/权重启发式、不按置信度回退；未真机/性能基准；轨道 pan、P2 特征/AUTO 旧 raw 回退例外同前。

### 3.24 v0.44 — 第六阶段 新旧选点系统完整集成与回归

- **入口统一**：页面单次 `SurfaceSnapService.updateFromController`（一次全 display 收集 → 分组 + raw legacy 列表）；零 `pickCandidatesAt`；raw 拥有/循环/按 displayIndex 对账在 service；`选点`/快速点击统一 force fresh + revision 版本守卫；raw 分支移除；`_pickMode` 优先级（feature > surfacePreview > surfaceUnavailable > rawFallback > none）；特征模式 `_uiPreview=null` 修复泄漏，锁定保留；重载 `_invalidateMeasurePicksForReload` 清 pick 状态/草稿（records 保留）。
- **缓存/性能**：`_ViewSignature` tiny-motion 命中直接返回（revision 不变）；confirm/lock force 绕过；单次扫描；90ms debounce；aux/feature 缓存；无 build 期重型计算。桌面测试 VM 合成 121k 源点/117,579 display：全量中位 11.40ms、缓存 2.92µs、confirm 12.22ms、相机移动 9.80ms、锁定几何 11.65ms；非真机。
- **测试**：service 集成 3 + widget 4（旧预览过期、raw 快速点击=选点、特征优先锁定、多工具角度/面积）+ perf 1；全量 **599 pass**、picking **95**、measure **22**、analyze clean、format **148**；证据 `p2-25-pick-system-integration-regression/`。
- **旧路径**：生产已不调用 `pickCandidatesAt`；旧 API 仅测试/兼容保留，可后续删除；精度遗留同 v0.43；数据重载 widget/aux 独立耗时/真机未单独验证。

### 3.25 v0.45 — 体验优化：测量「特征」按钮移除 + 快速出 PCD 4× / 计时修复 / 极简屏

- **特征按钮移除**：`pcd_viewer_page.dart` 删 `measure-feature` 及 P2 特征选点模式（状态/方法/确认循环/aux features 入参/`_pickMode.feature`）；`pick_features.dart` 与 aux 可选 API 保留未接线；OBB/其它工具不变；删除 2 个特征模式 widget 测试，新增特征按钮缺席测试；measure 21。
- **快速出 PCD 4×**：`fastReplaySpeed` 2.0→4.0（bridge/ReplayStatus/retry 全走常量；普通 0.5–2× 不变）；4× 未真机验证；8× 历史丢包保留说明；测试更新 4.0。
- **计时修复**：快速模式无 tickTimer + `_onTaskChanged` 同相位 early-return + Stateless 屏 → 卡在启动约 2s；`_FastPcdScreen` 改 Stateful + 250ms ticker 刷 `已用时`；`_onTaskChanged` 快速模式 capturing/stopping 同相位 setState；测试 +5s→00:05、+3s→00:08。
- **极简快速屏**：正在建图 / 请耐心等待… / 进度条 / 已用时 / 取消；完成→正在打开结果…；失败保留错误+重试/返回；移除文件/包数/速度/解释段/完成长文案。
- **测试**：measure 21、fast 3、mapping task 26；全量 **598 pass**、analyze clean、format 148；证据 `p2-26-measure-hud-fast-pcd-polish/`；首次全量 UDP 存档时序波动已记录并重跑通过。

### 3.26 v0.46 — 快速出图数据丢失根因修复：原生直连 + 扫描队列闭环背压

- **根因**：固定 4×/8× 开环 UDP 回放无消费端反馈；native 扫描队列仅 3 槽（`SlamPipeline::submit` 超速 `inputDropped` 丢扫描）；UDP socket（2MB/4MB）静默丢包不计入 `droppedPackets`；导致少点/离群；4× 仍是盲速。
- **修复**：fast 模式 `direct:true` → Java 直调 `NativeBridge.ingest`（跳过 Dart/UDP/Java 接收链）；`ReplayFlowPolicy` + `playDirect` 每 32 包采样 telemetry，`queuedScans>=1` 暂停 ingest、2ms 轮询待空（唯一 feeder → 队列不溢出），尾部等队列空 + native stop drain；实际速度=SLAM 吞吐（最快且完整）；`fastReplaySpeed=8.0` 仅上报/请求值，直连不限速；普通回放不变。
- **验证**：Java 仿真（200 扫描/2.22× SLAM/队列 3）：开环 8× 53/200、丢 147；直连背压 200/200、0 丢、2.15×；stub 编译通过；Flutter 598 pass（task 26、fast UI 3、bridge 11）；analyze clean、format 148；证据 `p2-27-fast-pcd-direct-flow/`。
- **限制**：未真机/未完整 APK；直连依赖 PCAP 有序（native 20ms）；实际速度可能<4×；仿真非真机；真机看 `observedScanDrops=0`/`inputDropped` 不增长/PCD 完整。

### 3.28 v0.48 — PCD 漂浮远点修复（公共传感器域回波过滤）

- **根因**：`filterScanPoints` 之前没有任何最大距离/孤立回波过滤；解码器仅删 <0.5 m。1.06 GB 录包原始回波中 >40 m 209,320 点、>70 m 7,071 点、最远 99.99 m；旧版非快速完整地图（10,758,023 点）已有 203,081 个 >40 m、7,009 个 >70 m 远点，当前快速结果 10,758,005 点，历史轨迹平稳、没有位姿跳变。
- **实现**：新增 `native/include/point_filter.h` + `native/src/point_filter.cpp`；`PointFilterConfig` 默认 reliable 40 m / max 70 m / support radius 1 m / min neighbors 3。`SlamPipeline::submit(Scan)` 在进入任意引擎前原地筛选：≤40 m 保留；40–70 m 需同帧至少 3 个其它点在 1 m 内；>70 m 删除；保持点序/强度/时间偏移，超量程点不作为支持。原始 `.zz`/`.pcap` 不修改；实时建模、普通回放、快速 PCD 及所有引擎共用；查看器/测量/显示不变。
- **可观测**：`PipelineStats`、原生遥测新增 `overRangePoints/unsupportedFarPoints/invalidInputPoints/filteredPoints`；`MappingTelemetry` 解析；原生状态诊断与可选任务状态面板显示“回波过滤”。
- **验证**：`tool/phase2_bench/point_filter_test.cpp` 8/8；`flutter analyze --no-pub` clean；`mapping_bridge_test` + `live_mapping_page_test` 45 项通过；全量 `flutter test --no-pub` **617 pass**；Android `:app:externalNativeBuildDebug` arm64-v8a + x86_64 成功；证据见 `docs/evidence/phase2/p2-29-range-filter/README.md`。
- **限制**：40–70 m 的稀疏真实远目标可能被删；>70 m 一律删；≤40 m 无孤立过滤；既有 PCD 需从 `.zz` 重生成；阈值可改但未加 UI；未真机复测。

### 3.27 v0.47 — 大 PCD 事后查看渐进显示（方案一）

- **根因**：post-view 手势 25k → 松手 180ms 后一次性提交 3.74M 显示点（约 22.4M 顶点/帧；历史基线 279k 38–56ms、1M 312–510ms）；额外 `_currentRenderPoints().toList()` 3.74M 拷贝；单帧数百 ms~秒级 → 突然卡顿。
- **实现**：`ProgressiveRevealRamp`：25k 起每 60ms ×1.7；默认流畅目标=min(display, 300k)（`PT_PROGRESSIVE_SMOOTH_LIMIT`），FrameTiming build+raster 软 24/硬 42ms 反馈（硬慢立即回退安全档、软慢 2 tick 回退、目标帧验证、无样本等 2 tick）；「完整」渐进到全量（慢帧 ×1.25 不回退，最后可能卡）。controller：ramp 预算→`staticPointLimit`（sticky 前缀只加不洗牌）；手势结束 180ms 启动、新手势取消；每档只更新 plan+notify；post chunk 手势开始/结束跳过 `_activePoints` 全量拷贝；`setPostRevealFull` 切换/恢复默认；`[viewer-reveal]` debug 日志。UI：显示设置→静置显示 流畅（默认）/完整+note；概览 LOD 时 `· 渲染: X`、展开 `模式: 流畅/完整`；测量/选区/picking/Focus/display 全量不变。
- **验证**：17 纯策略 + 1 controller（29,791 注入 cap=26,000：初始上限→25k→渐进→完整到全量→回流畅回上限）+1 page（面板切换/恢复默认）；全量 **617 pass**；analyze clean；format 150；本地 debug APK 构建成功；**未真机**（用户要求本轮不动真机）。
- **限制**：阈值/300k 体感待真机 `[viewer-reveal]` 日志校准；完整最后仍可能卡（未做分层缓存）；首屏/密度切换立即到目标（只手势结束 ramp）；未做 alpha 淡入/全局均匀顺序；释放后渐进总耗时尚未真机测量。

---

## 4. 参数与开关（构建期 `--dart-define`）

| 常量 | 默认 | 说明 |
|---|---:|---|
| `kViewerStaticRenderPointLimit` / `PT_STATIC_POINT_LIMIT` | 25000 | 静止/live follow 的 render-only 提交预算 |
| `kViewerInteractionPointLimit` / `PT_INTERACTION_POINT_LIMIT` | 25000 | 手势交互提交预算 |
| `kViewerLiveColorRefreshIntervalMs` / `PT_LIVE_COLOR_INTERVAL_MS` | 200 ms | live follow 颜色/锚点 full pass 节拍 |
| `kViewerLiveFrontierBudgetPermille` / `PT_LIVE_FRONTIER_PERMILLE` | 100 (10%) | 最新 append frontier 的预算份额（旧云稳定 vs 新点即时） |
| `kViewerLiveFrontierWeight` | 1.5 | headroom 增长时 frontier 权重 |
| `kViewerLiveChunkVisibilityHoldFrames` | 3 | live-follow chunk 可见性 hold（≈300ms@10Hz）；静态为 0 |
| `kViewerPickPointBudget` / `kViewerPickRadius` | 120000 / 30 px | picking 采样预算 / 半径 |
| `kViewerNewPointFadeInMs` | 220 ms | 新点首次显示淡入 |
| `kViewerPointFadeOutMs` | 180 ms | 移除点淡出 overlay |
| `kViewerLiveColorTransitionMs` | 180 ms | 全量颜色 pass 间插值 |
| `kViewerVisualSettleDelayMs` | 240 ms | 防抖 trailing settle（非持续帧率） |
| `kViewerMaxFadeOutPoints` | 4096 | 淡出 overlay 上限 |
| `MappingTaskController.fastReplaySpeed` | 2.0 | v0.29-fix：安全档（原 8× 真机出现离散点已禁用；非 dart-define） |
| fast status poll | 100 ms | v0.29 快速出 PCD 仅保留的定时器（无 tick/preview/snapshot） |
| `PT_PERF_PROBE` | false | opt-in 手机/诊断探针（FrameTiming + 阶段事件；默认关闭无开销） |

> 实时稳定性的调参建议：更看重旧点稳定 → `PT_LIVE_FRONTIER_PERMILLE` 调到 50；更看重新点即时出现 → 150–200。新点淡入过快/过慢可改 `kViewerNewPointFadeInMs`（150–260）。这些是显式取舍，不是静默降质。

---

## 5. 指标语义与不变量

- **数据完整**：`sourcePointCount` 只增不减（snapshot + live raw 全部保留，含重复 voxel；NaN/Inf 跳过）；`displayPointCount` 完整密度集；`base`/全 display 颜色缓冲长度 = display；picking、选区、Focus 始终基于**全 display**。
- **渲染指标**：`visibleChunkPointCount` = AABB/frustum 通过（live 含 hold 的 chunk）；`rawVisibleChunkCount` = 真正通过原始剔除；`submittedPointCount` = active 稳定提交/legacy stride 后的点数，**≤25k 预算**；`submittedStride` = 有效派生除数（UI 降采样标签用）；`visiblePointCount` = 最近 chunked paint 中点级裁剪通过数（不含 overlay/坐标轴/轨迹）；`transitionPointCount` = 淡出 overlay 数（live-only、≤4096、不占预算、不计入 visible/Focus/选区）；`selectedCount` / Focus 计数全 display。
- **颜色/锚点**：手势/live 节拍延迟中旧缓冲保持、invalid/pending 显式；延迟期 append 仅写新索引（冻结锚点+当前 C）、旧索引逐位不变；到期/手势结束/同 C settle 一次全 display pass；锚点/颜色最终一致；Focus 高亮全 display。
- **稳定性**：追加只影响本 chunk 的 hash 前缀/相邻 chunk 配额尾部；不再全局换相位；live P1 测试断言 steady churn 0、新 frontier 1000 点全部出现且旧 24,000/25,000 保留、pose-only 旧候选 0 丢弃。
- **显示平滑**：静态 PCD 浏览无 fade/overlay/timer（Phase 1 精确输出保持）；live-only；overlay 显式计数。
- **不重排/不丢数据的降质**：所有 LOD/降采样仅作用于提交/绘制层；UI 显式 `画质降采样`/`交互降采样`/`已筛选`。

---

## 6. 验证与测试

- **自动检查**（本次）：`flutter analyze --no-pub` clean；`dart format --output=none --set-exit-if-changed lib test tool/phase1_bench tool/phase2_bench` 0 changed；`flutter test --no-pub` **598 tests all pass**（v0.45：599 - 特征模式测试 2 + 特征按钮缺席测试 1；P2.7 优化相关：稳定采样 scheduler 4 + live controller 2 + visual smoothing 3 + picking parity 2 + live source storage 2 + cadence 3 + interaction deferral 3 + LOD 2 等；v0.27 UI 新测试见 §3.8）。
- **证据**：`docs/evidence/phase2/p2-7-p0/`、`p2-7-p1/`、`p2-7-p2/`（README + 原始日志）；`docs/evidence/phase2/README.md` 总览；`docs/evidence/phase0.5`、`phase1` 为早期证据；`tool/phase2_bench/` 基准脚本（`live_display_bench.dart`、`live_stability_bench.dart`、`pick_selection_bench.dart`、`alpha_fade_probe_test.dart`）；`tool/phase1_bench/` 为 Phase 1 基准。
- **验证范围**：Windows host Flutter/Dart tests + headless 基准已跑；**手机仅 P2-0/P2-1（vivo V2301A Profile）**；P2-2 之后未真机/模拟器复测（用户要求）；iOS/Web/桌面/鸿蒙未运行；5M+ 未测。未采集新设备 FrameTiming/FPS。

---

## 7. 文件地图（主要改动）

| 模块 | 文件 |
|---|---|
| 分块/稳定顺序 | `lib/viewer/chunk_manager.dart`（stablePriority、samplingOrder、generation/appendEpoch、lastAppendEpoch） |
| 调度/配额/滞回 | `lib/viewer/point_cloud_render_scheduler.dart`（ViewerRenderPlan 显式提交列表、sticky 配额、frontier、hold） |
| 渲染图元 | `lib/viewer/chunked_cloud_figure.dart`（stable 前缀迭代、colorModulator、outgoing overlay） |
| 查看器控制器 | `lib/viewer/point_cloud_viewer.dart`（投影/颜色/锚点/选区/Focus/P2/P2.7 状态与管线、live 批处理、视觉平滑、ring 移除） |
| 颜色管线 | `lib/viewer/viewer_color_pipeline.dart`、`viewer_settings.dart`（常量/调参） |
| 投影/剔除/调度依赖 | `viewer_projection.dart`、`first_person_camera.dart`、`visibility_manager.dart`、`viewer_pose.dart`、`scene_painter.dart` |
| 任务管线 | `lib/task/mapping_task_controller.dart`（preview 批处理、trajectory stat 跳过、pose 路径） |
| Live UI | `lib/ui/live/live_mapping_page.dart`（v0.27 显示/无控制面板；v0.28 停止回右下角）、`live_widgets.dart`（无视野模式）、`live_control_panel.dart` 已删除；`viewer_analysis_bar.dart` 恢复 live 聚焦 |
| 选点/测量 | `lib/measure/measure_geometry.dart`（两点长度纯几何）、`lib/ui/library/pcd_measure_widgets.dart`（准星 overlay/浮窗/飞行控件）、`lib/viewer/point_cloud_viewer.dart`（pickCandidatesAt/upSource/projectSourceToScreen/freeFly）、`lib/ui/library/pcd_viewer_page.dart`（测量会话/入口/接线） |
| 快速出 PCD | `lib/task/mapping_task_controller.dart`（fastReplaySpeed=8、fast 定时器/跳过 preview/snapshot/viewer load）、`lib/app/app_shell.dart`（`_FastPcdScreen`、直达 `PcdViewerPage`）、`lib/ui/files/{recorded_file_card,file_manager_page}.dart`（⚡ 入口） |
| 分析条 | `lib/ui/viewer_analysis_bar.dart`（`showFocus`；live=false，PCD=true） |
| 基准 | `tool/phase2_bench/{live_display_bench,live_stability_bench,pick_selection_bench,alpha_fade_probe_test}.dart` |
| 测试 | `test/{point_cloud_render_scheduler,viewer_live_color_cadence,viewer_live_incremental_anchor,viewer_live_source_storage,viewer_stable_submission_live,viewer_live_visual_smoothing,viewer_render_lod,viewer_pick_selection_parity,viewer_chunked_cloud_figure,viewer_chunk_manager,viewer_chunk_metrics,point_cloud_viewer_controller,live_mapping_page,...}_test.dart` |

---

## 8. 已知限制与后续候选

- **H3/P3 未做**：相机 pose 样本间插值（位置 linear / 朝向 slerp）+ 移动时条件性更高重绘率；当前 live 相机/点云仍随 10Hz tick 更新（fade/颜色在 tick 上推进，无持续额外帧率）。需要真机体感与功耗评估后再决定。
- **视觉平滑成本**：P2 的逐点调制/小 overlay 使 headless paint real ~+3–5ms、synth ~+5ms；真实手机 GPU/光栅/功耗未测。可将 `kViewerNewPointFadeInMs`、`kViewerPointFadeOutMs` 调短或关闭 overlay 以回到更轻量状态（需改常量/特性开关）。
- **frontier 10% 取舍**：combined 场景中为让新点出现，仍会裁掉上一批 frontier/最大配额 chunk 的尾部（候选旧留存 real .956 / synth .941）；靠 fade-out 平滑。可调 `PT_LIVE_FRONTIER_PERMILLE`。
- **淡出 overlay** 不占 25k 预算但占同次 draw 顶点（显式 `transitionPointCount` ≤4096）；若审计要求总写入严格 ≤预算，需改为预算内交叉替换。
- **未做**：`setPointWidth` O(1)（仍重建 Point3D/色表）、height/flat 静态色表去对象、体素化/Chunk 构建后台 isolate（初始 load 仍重）、trajectory CSV 增量 tail 读（仅 stat 跳过）、选区 `Uint32List`/空间预筛、5M+ 压测、live legacy 12 列节流。
- **v0.47 大 PCD 查看**：渐进显示（方案一）已实现/测试；未真机验证；默认流畅 300k 自适应 + 完整可选；完整最后仍可能卡。
- **v0.46 快速出图**：开环盲速→原生直连+扫描队列背压；最快且完整（实际速度=SLAM 吞吐）；未真机验证；普通回放不变。
- **v0.45 体验**：特征按钮/模式已移除（模块未接线保留）；快速出图 4×（未真机验证）；计时已改 ticker+同相位重建修复；快速屏极简；UDP 存档测试偶发时序波动已记录；精度遗留同前。
- **选点 v0.44**：测量入口已统一，页面零 raw 直调；旧 `pickCandidatesAt` 仅兼容/测试保留，可后续移除；版本守卫/特征优先/单次扫描缓存已接入；性能仅桌面 VM；精度遗留同 v0.43；未真机。
- **选点 v0.43**：LOCKED 局部几何吸附已接入；仅局部平面；实测精度见 accuracy-report（不承诺固定毫米）；质量门不按置信度回退；未真机/性能基准；轨道 pan 未反投影；P2 特征/AUTO 旧 raw 回退例外同前。
- **选点 v0.42**：锁定状态机已接入（AUTO/LOCKED/SWITCH）；未真机/性能重测；局部平面非曲面拟合；轨道 pan 未做反投影补偿；P2 特征与 AUTO 无可靠表面旧稀疏 raw 回退为显式保留例外。
- **选点 v0.41**：Auto Surface Snap 已接入 UI；未实现锁定/平面拟合；无可靠→提示+raw 回退；快速点击仍 raw；未真机/性能重测。
- **选点 v0.40**：新增深度分层/聚类服务与 collector 池（未接入 UI/确认）；cap 512/1024、scan budget 500k；未真机；无平面拟合；深度重叠双面不保证分离；教程未做。
- **选点 v0.39**：新增 picking 数据层（未接入）。
- **选点 v0.38**：全屏三视图已移除；主 3D + 局部 ±0.8m 俯/侧小屏（只读）；特征胶囊并入主 HUD；未真机；记录仍内存；教程未做。
- **选点 v0.37**：三视图 + 特征候选（最高/最低/OBB角/2D凸包）；未做轮廓角点/3D自动拐角；未真机；记录仍仅内存；教程未做。
- **G1 测量 v0.36**：仅内存记录/无导出；未真机/未 1M 性能；截面位置 ±5cm 无滑杆；高度场三点无效回退水平；折线/周长/平面吸附/房间/墙体/报告未做；教程未做。
- **测量/事后查看 v0.35**：继续选=交集缩小（不支持加选）；漫游默认 2.0m/s、0.09m/45ms、0.12°/px，真机手感待确认；教程未做。
- **测量/事后查看 v0.34**：选区可多次叠加（右侧中部 `继续选`/`清除`）；近看 1m 已移除；漫游视野 65°±5°（35–85°）；未真机；教程未做。
- **测量/事后查看 v0.33**：轨迹默认隐藏但数据仍在；选区/近看 1m 未真机验证；1m 为候选集合中心距离；选区为屏幕空间闭合多边形；教程未做。
- **测量/事后查看 v0.32**：小悬浮窗/选点 FAB/雷达左上/速度档未真机验证；均匀采样为候选顺序；live 交互仍 hash；说明已精简、教程未做。
- **事后查看 v0.31**：完整静态=全部视锥可见点（屏外点转动即现）；未真机测 509k/1M 静态全量；颜色冻结锚定首次/切模式相机；live 渲染未变；适配 UI 已移除、resetView API 保留。
- **选点/测量 v0.30**：仅两点长度；记录仅会话内（未持久化/导出）；测量进入关 Focus/清选区，退出不恢复；未做平面/边缘吸附/端点拖动/桌面 WASD；放大镜仅半径内候选；候选 90ms 防抖；未真机验证/无截图；1M 级候选耗时未基准。
- **快速出 PCD v0.29**：仅录包；8× 已禁用改为 2× + 停止前排空（仍需真机复测）；取消保留部分 PCD；进度为回放发送包数；实时采集不在范围；无截图。
- **UI v0.27/v0.28**：全屏不再有跟随位姿/状态/适配/回放速度入口（窗口模式保留）；**live 保留/恢复 Focus**（v0.28 更正；PCD 同样保留）；视野模式固定默认 5m（无 UI 选项）；停止并保存：全屏右下角悬浮（窗口模式仍在左侧 HUD 底部）；蓝线跟随环已删除；未跑真机/截图，需用户体感确认。
- **基准噪声**：headless 单次 8 ticks、Dart JIT、Windows host；同一指标多次运行有 ±几 ms 波动（real paint 13.5–16.1ms 等）；不把单次 avg 当设备 FPS。手机数据为 P2-0/P2-1 旧基线，不代表当前版本真机表现。

---

## 9. 快速复现基准

```powershell
# 实时动态显示（headless；非设备 FPS）
flutter --no-version-check test --no-pub tool/phase2_bench/live_display_bench.dart --plain-name LIVE_REAL --reporter expanded
flutter --no-version-check test --no-pub tool/phase2_bench/live_display_bench.dart --plain-name LIVE_1M --reporter expanded
# 时间稳定性（P0 基线 / P1 验收：oldRetention / oldCandidateRetention / Jaccard / oldDropped / newShown）
flutter --no-version-check test --no-pub tool/phase2_bench/live_stability_bench.dart --reporter expanded
# Picking / 选区 A/B
flutter --no-version-check test --no-pub tool/phase2_bench/pick_selection_bench.dart --plain-name PICK_REAL --reporter expanded
flutter --no-version-check test --no-pub tool/phase2_bench/pick_selection_bench.dart --plain-name PICK_1M --reporter expanded
# alpha 可行性探针（新点 fade-in）
flutter --no-version-check test --no-pub tool/phase2_bench/alpha_fade_probe_test.dart --reporter expanded
# 全量测试
flutter --no-version-check test --no-pub
```

更细的参数说明、对照表与限制见：

- [docs/evidence/phase2/README.md](../docs/evidence/phase2/README.md)
- [P2.7-P0 诊断](../docs/evidence/phase2/p2-7-p0/README.md)
- [P2.7-P1 稳定选点](../docs/evidence/phase2/p2-7-p1/README.md)
- [P2.7-P2 视觉平滑](../docs/evidence/phase2/p2-7-p2/README.md)
- [Phase 2.1/P2-2/P2-3/P2-4/P2-5 证据索引](../docs/evidence/phase2/README.md)
