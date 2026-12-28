# v0.40（第二阶段）— 选点：深度分层 + 局部空间聚类（服务 + 池收集器；未改 HUD/确认）

> 用户 2026-12-28 21:15：在 v0.39 数据结构基础上，将准星附近的离散点候选划分为多个独立空间候选组；本阶段**不做表面锁定 UI、不改 `_confirmMeasurePoint` 最终确认语义**。
> 当前状态：新增 collector 池 API、相机深度轴、分层/聚类服务、结果/质量模型与 `CrosshairSurfaceGrouper` 门面；**尚未接入 `pcd_viewer_page.dart` 的选点/确认/HUD**（保持 v0.38 行为），供下一阶段接线。

## 1. 新增/修改

| 文件 | 内容 |
|---|---|
| `lib/viewer/point_cloud_viewer.dart`（改） | ① `cameraForwardViewer` / `cameraForwardSource`：与实际相机一致的前向（free-fly/first-person pose forward，否则 orbit view forward）。② 抽出 `_collectPickScratch`：`pickCandidatesAt` 与新池 API 共用全量 display 扫描、`_selectedMask`、pose/first-person near..far 裁剪、投影与源坐标转换；`pickCandidatesAt` 的排序（内圈深度优先/外圈距离优先）、半径 clamp 1–200、cap clamp 1–24 **逐字保持**。③ 新增 `collectPickCandidatesAt(center,{radius=16,maxCandidates=512,maxScanPoints=500000})`：不经过 12 截断；硬 cap 4096；扫描预算超过时按 `stride=ceil(n/budget)` 采样 display 下标（不改 display）；按 screenDistance→legacyDepth→displayIndex 确定性排序。 |
| `lib/picking/camera_depth_axis.dart`（新） | `CameraDepthAxis(originSource, forwardSource)`：`depthOf(p)=forward·(p−origin)`（源米制；前向归一化；防御性拷贝/校验）。控制器用 `cameraWorldPositionSource` + `cameraForwardSource` 构建。**不使用** `ViewerPickCandidate.depth`（NDC/legacy orbit depth，非米制；仅保留供旧排序）。 |
| `lib/picking/surface_quality.dart`（新） | `SurfaceQuality{score, rmsSpreadMeters, maxSpreadMeters, depthThicknessMeters, planeResidualMeters?}`：每组的几何质量；phase 2 `planeResidualMeters=null`（不要求每组拟合平面）；校验范围。 |
| `lib/picking/surface_candidate.dart`（改） | 新增可选字段 `representativeDepthMeters`（组内相机深度中位数）与 `geometricQuality: SurfaceQuality?`；phase 1 调用/字段保持；校验有限深度。 |
| `lib/picking/surface_grouping_result.dart`（新） | `DepthLayer{index,candidateCount,min/max/medianDepthMeters,groupIds}`；`SurfaceGroupingStats`（输入/有效/分析/无效/截断数量、层/组数、自适应 spacing/noise/gap/cluster 阈值、medianDepth、`neighborDistanceChecks`、`elapsedMicroseconds`）；`SurfaceGroupingResult{groups,layers,stats,groupById,isEmpty}`。 |
| `lib/picking/surface_grouping_service.dart`（新） | `SurfaceGroupingConfig` + `SurfaceGroupingService.analyze(List<ViewerPickCandidate>, {required CameraDepthAxis camera})`：纯服务，无 Widget/Flutter 依赖；自适应尺度估计 → 深度分层 → 层内 3D 聚类 → `SurfaceCandidate`。 |
| `lib/picking/crosshair_surface_grouper.dart`（新） | `CrosshairSurfaceGrouper` 门面：`group(controller,{center})` = collector（准星默认 canvas centre）→ CameraDepthAxis → service；只读，不触碰确认/选区/HUD。 |
| `lib/picking/picking.dart`（改） | barrel 导出新增文件。 |
| 测试 | `test/picking/surface_grouping_service_test.dart`（13）、`surface_grouping_result_test.dart`（5）、`surface_quality_test.dart`（2）、`surface_candidate_test.dart` +2；`test/measure/viewer_pick_pool_test.dart`（10，含 collector/mask/first-person/cap/预算/性能/门面）。 |

## 2. 算法（全部阈值以相机空间米制自适应，无固定 10cm 阈值）

1. **输入清洗/预算**：过滤源坐标非有限候选（`invalidCandidateCount`）；确定性截断至 `maxInputCandidates=1024`（先 screenDistance 近，再相机深度，再 displayIndex；`cappedCandidateCount`）。collector 默认池 cap 512（硬 4096），扫描预算 500k。
2. **自适应尺度**：
   - `spacing` = 所有分析候选的 **3D 最近邻距离中位数**（相机空间米制；同时反映密度、点间距与距离尺度；floor `minSpacingMeters=0.005`）。
   - `noise` = 每点取自身 + 8 个最近邻（相机空间），局部拟合 `z ≈ a·x + b·y + c`（相机平面坐标），取残差 RMS；再取全体中位数（对倾斜平面鲁棒：斜率被拟合而非当噪声；局部共线/垂直退化返回 0）。
3. **深度分层**：按相机深度排序；相邻深度差 `gap > depthGapThreshold` 时切层：
   `depthGapThreshold = max(2.0×spacing, 3.0×noise, 0.01×|medianDepth|, 0.01m)`。
   - 连续倾斜平面：深度按采样连续变化，没有大于阈值的深度空档 → 不拆（实测 49 点斜平面深度跨 0.378m 仍 1 层；6 点稀疏斜平面跨 0.42m 仍 1 层）。
   - 前后不连续表面：深度空档大于自适应阈值 → 分层（且任意跨层 3D 距离 ≥ 深度空档 > 阈值，空间上也分离，不会被并入）。
   - 层按深度升序 `DepthLayer.index`（0=最近）。
4. **层内局部空间聚类**：每层内按 3D 相机空间距离做连通分量（union-find），阈值
   `clusterRadius = max(2.4×spacing, 2.4×noise, 0.03m)`。
   - 同深度但空间分离的结构 → 同一深度层、不同连通分量 → 不同 `SurfaceCandidate`。
   - 连续表面/噪声平面：NN 间距+噪声决定半径 → 保持一组。
5. **输出**：
   - 稳定 ID：`surface-l<layerIndex+1>-g<clusterIndex+1>`（层 front→back；层内簇按源质心 x→y→z→min displayIndex 排序；成员按 displayIndex 升序；输入打乱/重复运行 ID 与成员集合不变）。
   - `SurfaceCandidate`: `kind=unknown`（本阶段不拟合平面/不判面）、`model=null`、`label='层 i · 组 j'`、`rawCandidates` 原对象（保留 displayIndex/源坐标/顺序确定性）、`representativeDepthMeters`=成员相机深度中位数、`confidence=quality.score`、`geometricQuality`：
     * `rmsSpreadMeters`（源质心 RMS）、`maxSpreadMeters`、`depthThicknessMeters`（组内相机深度跨度）、`planeResidualMeters=null`；
     * `score = clamp(0.5×min(memberCount/8,1) + 0.25/(1+rms/(3×spacing)) + 0.25/(1+noise/spacing), 0, 1)`（透明启发式：支持度+紧致度+噪声；非校准概率、非平面拟合分）。
   - `SurfaceGroupingStats` 记录输入/有效/分析/无效/截断数量、层数/组数、spacing/noise/阈值、中位深度、`neighborDistanceChecks`、`elapsedMicroseconds`。

> 说明：深度分层基于“1D 相机深度空档 + 自适应间距/噪声”。两个**倾斜且深度范围互相重叠**的平行面不保证分开（纯深度空档会被重叠范围掩盖；本阶段不要求该场景）；竖直面局部深度拟合可能退化→噪声估 0，由 spacing 主导；无平面拟合/RANSAC/表面锁定。`SurfaceCandidate.kind` 保持 `unknown`，未做平面分类。

## 3. 测试场景与结果（`test/picking/surface_grouping_service_test.dart`，独立运行 p50 日志）

| 场景 | 候选构造 | 结果（层/组） | 关键断言/数值 |
|---|---|---|---|
| 单一平面 | 6×6 @ z=2.0, 间距 0.06m | **1 层 / 1 组** | support 36（>12 保留）；depth 2.000；spacing 0.060；noise≈0；gapT 0.120；score 0.888；36 个 raw 原对象保留；ID `surface-l1-g1` |
| 前后两平行平面 | 5×5 z=2.0 + 5×5 z=2.4，间距 0.06 | **2 层 / 2 组** | 深度 2.000 / 2.400；support 25/25；层0→组1, 层1→组2；前组 indices 0..24，后组 25..49 |
| 同深度两分离结构 | 4×4 z=2.0 位于 x=−0.5 与 x=+0.5（间距 0.06） | **1 层 / 2 组** | 层 support 32；质心 x −0.50/+0.50；support 16/16；clusterR 0.144；同层 groupIds 两 ID |
| 三不同深度平面 | 4×4 z=2.0/2.35/2.8，间距 0.08 | **3 层 / 3 组** | 中位深度 2.00/2.35/2.80；support 16/16/16；gapT 0.160 |
| 倾斜平面（连续） | 7×7，z=2+0.8x+0.25y，间距 0.06 | **1 层 / 1 组** | 深度跨 1.811–2.189（0.378m）仍不拆；support 49；noise≈0；gapT 0.124；quality depthThickness>0.2 |
| 稀疏倾斜 | 3×2，间距 0.35，z=2+0.5x+0.2y（6 点） | **1 层 / 1 组** | support 6；深度跨 1.790–2.210（0.42m）；spacing 0.357；gapT 0.714；clusterR 0.857；score>0.4 |
| 噪声平面 | 6×6 z=2.0 + σ=0.025 高斯噪声（seed 7） | **1 层 / 1 组** | support 36；noise 0.0216（clean 0.0000）；score 0.823 vs clean 0.888；质心/代表深度≈2.0±0.02；planeResidual null |
| 噪声前后两平面 | 5×5 z=2.0 + 5×5 z=2.4，各 σ=0.02 | **2 层 / 2 组** | 深度 2.01/2.41；support 25/25；noise 0.0174；gapT 0.1208（噪声抬高阈值但不合并明显分离的前后层） |
| 无有效候选 | 空列表；以及 3 个 NaN/±Inf 源候选 | **0 层 / 0 组** | 空：stats 全 0、no throw；3 无效：invalid 3、valid/analyzed 0、groups/layers 空 |
| 确定性 | 3 结构 27 点；重复/打乱输入 | 同 ID/同成员集合 | 打乱后 groups IDs、layer groupIds、displayIndices、代表深度、质量分数一致（另测：1200 候选 cap→1024，全部落入恰好一组） |

## 4. Collector / 门面测试（`test/measure/viewer_pick_pool_test.dart`，10 项）

- **>12 保留**：25 点 display 点簇（0.1m 间距，避开 0.08m 体素合并）→ `collectPickCandidatesAt(center, radius:24, maxCandidates:256)` 返回 **25** 个（旧 `pickCandidatesAt` 仍 cap 24；旧 API 结果仍是新池子集）。source/screen/depth 与 `projectSourceToScreen` 一致；原始 display 不变。
- **第一人称裁剪**：`activatePostDevicePose`（原点姿态，朝 +X）；x<0 的 18 个 behind 点不返回；池子 = 手工投影期望集合；`cameraForwardSource.x≈1`；`CameraDepthAxis.depthOf(2,0,0)≈2`、(-2,0,0)<0；分组后所有候选深度>0。
- **选区 mask**：程序化绘制 16×16px 选区 → full 25 → selected 15 = `selectedCount`；池只含选中源点；旧 API 同样只取选中候选。
- **cap/预算**：`maxCandidates:7`→7；`maxCandidates:0`→clamp 1；`maxScanPoints:7`（n=29→stride=5）→只取 displayIndex 为 5 的倍数的池，≤7，且少于全池。
- **空区**：远处点 → 空池；旧 API 也空；display 不变。
- **端到端**：`cameraWorldPositionSource/cameraForwardSource` → `CameraDepthAxis` → service；25 候选全部入组；`CrosshairSurfaceGrouper(poolRadius:24).group(controller)` → pool 25、layers/groups 非空、stats 一致；不修改显示/相机。
- **性能边界**：
  * 大候选池：40×40=1600 display 点（0.1m 间距，避开体素合并），radius 200px → collector 默认 cap **512**；扫描 1600 + 排序；standalone 实测 **≈4.0 ms**（全量并行套件下峰值 ≈6.4 ms）。
  * 大服务池：3 平面 × 500 = **1500** 候选 → 默认 cap **1024**、`cappedCandidateCount=476`；3 层/3 组；`neighborDistanceChecks≈1.22M`；standalone **≈36–93 ms**（多次运行波动；全量并行测试时为 ≈215 ms 上限；Dart VM debug test，Windows）。1200 候选（3×400）→ analyzed 1024/capped 176；≈83–88 ms standalone（全量并行 ≈333 ms）。
  * 小场景 standalone 约 **0.17–9.6 ms**（首例含预热 ≈9.6ms；其余 1–3ms）。

**性能结论**：O(n²) 邻域/聚类（n≤1024 服务；collector 扫描 ≤budget=500k 显示点 + 池 cap 512/4096），无随机数/无 UI 阻塞；对 1024 级候选在桌面 VM 约 30–100ms；未做真机/1M 显示点全量扫描基准。计算预算由 `maxScanPoints`、`maxCandidates`、`maxInputCandidates` 三层限制。

## 5. 验证

- `dart format --output=none --set-exit-if-changed lib test tool/...` → **138 files 0 changed**。
- `flutter analyze --no-pub` → **No issues found**。
- 新/相关：`test/picking` 55 项 + `viewer_pick_pool_test.dart` 10 项；phase-2 两组独立运行 **23 passed**。
- 全量 `flutter test --no-pub` → **548 tests all pass**（v0.39 后 516 + 本阶段 32）。
- 未真机/未平台构建；未接 UI/确认/HUD；未做平面拟合/表面锁定；既有 `pickCandidatesAt` 行为与确认流程未改（既有选点/测量测试与全量 548 通过）。

## 6. 限制 / 后续（第三阶段建议）

- **未接入**：`pcd_viewer_page.dart` 仍用 `pickCandidatesAt` + 12 候选 + `_confirmMeasurePoint`；`CrosshairSurfaceGrouper` 尚无 UI 调用点。第三阶段可基于 `SurfaceCandidate.id/representativeDepth/quality` 做表面锁定 UI / 候选组切换；确认时可用 `GeometricPickResult.surfacePoint`/`planeProjection` 等（需新增语义，当前未改）。
- 深度分层是 1D 深度空档 + 自适应阈值；**倾斜且深度重叠的双面**不保证分开；层内是 3D 连通分量（不是密度聚类/DBSCAN，极小孤立点可能成为小组，质量分低）。
- 噪声估计基于局部深度线性拟合：竖直面/共线局部退化时噪声估 0；极端噪声/单点离群可能形成单独小组。
- collector cap 按 screenDistance 取近者，极大候选数时可能优先保留前层、丢弃远层样本；扫描预算 stride 可能漏掉稀疏点（默认 500k，常规 112k–500k 不采样）。服务 cap 确定性截断，统计会显示 `cappedCandidateCount`。
- 性能为桌面 VM debug 测试实测；真机/JIT/AOT、1M 显示点、多候选同时变化未测；O(n²) 在 1024 以上依赖 cap。
- 未做平面拟合/RANSAC/PCA 面分类；`SurfaceCandidate.kind` 仍为 `unknown`；`planeResidualMeters` 保留 null。
