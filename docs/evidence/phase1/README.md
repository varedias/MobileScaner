# PointTrail Phase 1 — 渲染调度 / 分块剔除 / 指标 / Live 锚点一致性

状态：**Phase 1（P1-1 … P1-9）已完成；按约定停止，不进入 Phase 2。** P1-9 只做最终验证、证据归档与清洁提交，不改产品行为。

验收数据（仅此两组；**5M+ 未测，不做承诺**）：

| 数据集 | raw | display @ 超密 0.08 m | 说明 |
|---|---:|---:|---|
| 真实 279k `docs/evidence/0.25/L_20261225_074816_H.pcd` | 279,110 | 111,841 | 实机录制地图 + 15 列轨迹侧车 |
| 合成 1M `build/phase1_bench/synthetic_1m_warehouse.pcd` | 1,000,000 | 509,544 | 40×20×4 m 仓库壳（Phase 0.5 同源副本） |

环境：Windows host；`flutter test` → Dart **JIT / flutter_tester**；视口 1200×540（基准/校准）或 914×411（Phase 0.5 既有基准）。**不是 AOT/Profile，不是设备 FPS**；Skia 光栅化、GPU 上传、模拟器 FrameTiming 均不在这些计时内。Phase 1 的最终验收是自动化测试 + 真实/合成基准；模拟器回归记录见 §7（如实标注是否执行）。

---

## 1. 提交序列（每一步独立实现、测试通过后提交）

| 步骤 | commit | 内容 | 新增测试（累计） |
|---|---|---|---:|
| Phase 0.5 | `b957d2e` | 去掉重复动态色刷新（pose 2→1 次/样本）；`at()` 去逐点分配；Frustum/刷新计数基础 | 338 |
| P1-1 | `1cb4ecf` | 共享 Orbit 视图矩阵 `composeOrbitViewMatrix`、`ViewerClipSpec`、`kViewerOrbitMaxDepth`；painter/controller 同源 | +3 (341) |
| P1-2 | `df7d735` | `ViewerAabb` / `ViewerFrustum`（Orbit 正交/透视、第一人称 6 平面、保守跨 w=0）+ `VisibilityManager` p-vertex 测试、复用 `Uint32List` | +8 (349) |
| P1-3 | `d260285` | `ChunkManager` 固定空间网格 + 紧 AABB + `Uint32List` display 索引；live 局部 append（未触及 chunk 保持对象/索引/bounds） | +9 (358) |
| P1-4 | `a3b124a` | `PointCloudRenderScheduler` + `ViewerRenderPlan`：chunk 剔除、手势 stride、选区 mask、三种计数输入、buffer 复用 | +6 (364) |
| P1-5 | `b20b7e3` | `ChunkedPointCloud3D`：只遍历 plan 提交的可见 chunk/索引，写共享 typed buffers；不新增 draw 调用；与原 `DynamicPointCloud3D` 全可见逐字节一致 | +5 (369) |
| P1-6 | `063bbea` | Controller 集成（ChunkManager + Scheduler + Chunked figure）；`prepareViewerCameraScale` 让 painter/picking/frustum 同缩放；显式指标；移除 `renderedPointCount/renderedPoints`；UI `提交点数`；Focus/锚点/选区改全 display 解耦 | +3 (372) |
| P1-7 | `d31e999` | Live 默认距离路径：原地增长 display、局部 chunk、几何增长颜色缓冲、仅写新索引、冻结锚点；锚点变更显式全局失效 + 一次全量刷新；Focus 增量计数；静态模式仍全量重建 | +5 (377) |
| P1-8 | `4454947` | 13 候选 × 17 场景 × 2 数据集校准；默认改为固定 2 m 网格；plan 耗时 / live A/B 基准；证据 | +1 (378) |
| P1-9 | 本提交（docs/evidence/logs） | 最终 analyze/format/test、README/证据、模拟器回归记录（若执行）、清洁提交；不进入 Phase 2 | 378 |

验证快照：`flutter analyze --no-pub` **No issues found**；`dart format --output=none --set-exit-if-changed lib test tool/phase1_bench` **0 changed**；`flutter test --no-pub` **378 tests all passed**。日志：`docs/evidence/phase1/p1-9/logs/`。

---

## 2. 代码结构与职责（Phase 1 新增/改动）

| 文件 | 职责 |
|---|---|
| `lib/viewer/viewer_projection.dart` | P1-1 共享 Orbit 矩阵 + `ViewerClipSpec` + `kViewerOrbitMaxDepth`；P1-6 `prepareViewerCameraScale` 统一由 scene bounds/viewport 推导 `camera.modelScale/viewScale`（painter、controller 拾取/选区矩阵、frustum 同一套）。**未重写** Controller 相机/手势/picking/Focus 语义。 |
| `lib/viewer/visibility_manager.dart` | `ViewerAabb`、`ViewerFrustum.fromViewProjection`（从矩阵行 + clip 构建半空间；Orbit ortho 无 near；Orbit perspective wMin≤eps 保守保留；第一人称 wMax≤eps cull、跨 0 保留、6 平面）；`VisibilityManager.selectVisible` 复用 `Uint32List`，零分配 p-vertex AABB 测试。 |
| `lib/viewer/chunk_manager.dart` | `ViewerChunkConfig`（默认 fixed 2.0 m，cbrt auto 需显式 null）；`ViewerChunk`（稳定 id、格坐标、紧 AABB、`Uint32List displayIndices`，不复制 `Point3D`）；`ChunkManager.buildFromDisplayPoints` 全量空间重建、`appendDisplayRange` live 局部追加、`stats()`（chunkCount/min/avg/P95 nearest-rank/max/estimatedIndexBytes）。 |
| `lib/viewer/point_cloud_render_scheduler.dart` | `PointCloudRenderScheduler.update`：ChunkManager + frustum → 复用的 `ViewerRenderPlan`（visibleChunkCount、visibleChunkPointCount、submittedPointCount、submittedStride、allVisible 回退、visibleChunkIndices）。手势 LOD 沿用旧 `ceil(candidateCount/limit)` 规则；选区 mask 只过滤提交点。 |
| `lib/viewer/chunked_cloud_figure.dart` | `ChunkedPointCloud3D extends DynamicPointCloud3D` / `ChunkedGroupCloud3D extends Group3D`（保持旧类型断言/基类 points 列表）。`verticesCount = submittedPointCount*6`；`paint` 只遍历 plan 可见 chunk/索引，颜色按 **display index** 取全量缓冲；每个提交点用与 painter 相同的 `viewPort.isVectorVisible` 计入 `lastVisiblePointCount`/回调；不可见点写零面积顶点；不调用 `drawVertices`。 |
| `lib/viewer/scene_painter.dart` | 仍一次 `drawVertices`、复用 typed buffers（`vertices/colors/zIndices`）。Orbit 矩阵改用共享 builder；scale 改用共享 `prepareViewerCameraScale`；未改 paint 缓冲策略。 |
| `lib/viewer/point_cloud_viewer.dart` | P1-6/1-7 集成：生命周期内重建/局部追加 chunks；`_updateRenderPlan` 用与 painter 相同矩阵/clip（`M × T(-pivot)`）与手势/选区状态；新指标 getters；移除 `renderedPointCount/renderedPoints`；动态色 buffer 全 display 索引；Focus 计数对全 display；锚点策略；默认 live 增量路径。 |
| `lib/viewer/focus_manager.dart` | + `addSelectedCount(delta)`（live 追加时只统计新点在球内的数量，不重扫全 display）。 |
| `lib/ui/map_tools_panel.dart`、`viewer_settings_page.dart`、`library/pcd_viewer_page.dart`、`live/task_status_panel.dart` | 旧 `渲染点数` → **提交点数**（tooltip/trailing 保持"交互降采样/已筛选"）；`pcd` 概览 `渲染` → `提交`。数据概览的 `原始/显示` 仍分别是 `sourcePointCount/displayPointCount`。 |
| `test/*` | 新增 7 个 Phase 1 测试文件（见 §5）；既有 controller/widget/live/post 测试随语义迁移（旧 `renderedPointCount/renderedPoints` 全量替换为 `submittedPointCount/debugBasePoints` 并按 culling 语义改写断言；buffer 长度断言改 `displayPointCount`）。 |

**回退路径**：无 chunks / 视口为 0 / display 空时 `ViewerRenderPlan.usesChunkPath=false`，`buildFigures` 保留旧 `DynamicPointCloud3D`/`Group3D` 全量列表路径；`visiblePointCount=null`（未发生 chunked paint），`visibleChunkPointCount` 回退为 display 数，`submittedPointCount` 由选区/手势规则计算（不依赖已不再每次重建的 `_activePoints` 缓存）。正常数据+视口下走 chunk 路径。

---

## 3. 指标字典（禁止混用）

| 指标 | 定义 | 备注 |
|---|---|---|
| `sourcePointCount` | 原始/已注册源点数（voxel 前的全量保留） | 数据完整性口径；不因渲染变化 |
| `displayPointCount` | 体素密度后的完整显示集（`_displayPoints.length`） | 选区/Focus/chunk/手势 LOD 都不减少它 |
| `totalChunkCount` | `ChunkManager.chunks.length` | AABB/chunk 空间统计 |
| `visibleChunkCount` | 通过 AABB/frustum 的 chunk 数（plan） | 含边界/保守保留 |
| `visibleChunkPointCount` | Σ 可见 chunk 的 `pointCount`；AABB 层，**不含**点级裁剪、选区、手势 stride | 主剔除率口径 `1 − visibleChunkPointCount/displayPointCount`；chunk 权重用 `1 − visibleChunkCount/totalChunkCount` |
| `submittedPointCount` | 云图元本次实际遍历/写入的点数：可见 chunk ∩ 选区 mask，再按手势 stride 采样；不含坐标轴/轨迹/环/pivot | 选区激活时 ≤ selectedCount；手势降采样时 `ceil(submitted/limit)` 规则与旧 `_downsamplePoints` 一致 |
| `submittedStride` | 当前手势 LOD stride（1=无） | 仅手势交互时且候选 > `kViewerInteractionPointLimit`（25,000）非 1 |
| `visiblePointCount` | **最近一次 chunked paint** 中云点 `viewPort.isVectorVisible` 为 true 的数量（点级视口/近远裁剪） | `int?`；尚未 paint/回退路径 = null。不含 overlay。**不是屏幕可辨认独立像素数**；部分遮挡/密集叠点仍逐点计数；提交但被点级裁剪的点写零面积顶点不计数 |
| `lastVertexCount`（painter） | 实际提交给 `drawVertices` 的顶点数 = `submittedPointCount*6 + overlayVertexCount`（axis/trajectory/ring/pivot/marker） | 测试验证；overlay 不计入云点数 |
| `selectedCount` | 选区内 display 点数（全 display 计算） | 与可见性/手势 LOD/提交数无关；`hasSelection` 独立 |
| `focusState.selectedCount` | Focus 球内 display 点数（全 display 重算/增量） | 与选区、可见性、提交数无关 |

`renderedPointCount` / `renderedPoints` 已从 `lib/`、`test/`、`tool/phase1_bench/` 全量移除（`rg` 0 命中）；新增 `debugDisplayPoints`、`debugBasePoints`、`debugDynamicColorBuffer`（长度 = displayPointCount，隐藏容量）供测试/基准读取。

---

## 4. 正确性不变量与锚点策略

### 4.1 裁剪 / 提交 / 绘制 / 选区 / Focus

- **零 false negative**：P1-2 用真实 `PointCloudScenePainter.isVectorVisible` 作 oracle 对 Orbit ortho/persp、第一人称多 pose、near/far、跨 w=0 保守保留做对比；p-vertex 只做保守剔除。P1-6 plan 与 painter 共用矩阵/clip/scale（`prepareViewerCameraScale` + `T(-pivot)`）。
- **提交数 == 图元遍历数**：P1-5 单测验证 `verticesCount == submittedPointCount*6`、可见 chunk∩mask/stride 输出与手算一致、全可见时顶点/颜色与 `DynamicPointCloud3D` 逐字节一致；P1-6 指标测试验证 `visibleChunkPointCount ≥ submittedPointCount ≥ visiblePointCount` 与 `lastVertexCount` 关系。
- **选区**：计算始终对完整 `_displayPoints` 投影；`_selectedMask` 仅过滤提交（非零=选中）；新选区/清除/密度/数据更新时重建或扩展 mask（live append 追加零位）；`selectedCount` 不随可见性/LOD/提交数变化。旧手势/选区/重新加载保留语义测试全部通过。
- **Focus**：`_focus.select/recount` 用全 display；`focusAt` picking 仍扫完整 display（最多 120k 候选预算不变）；highlight/dim 写全 display 颜色缓冲（即使点在不提交的 chunk/被裁剪）；live 追加增量 `addSelectedCount` 只数新增球内点；Focus 不改变 plan/submitted/选区。测试：旧 Focus 测试 + `viewer_chunk_metrics_test.dart`（第一人称 submitted<display 时 Focus 计数等于全 display 手算）+ `viewer_live_incremental_anchor_test.dart`（Focus 追加）。
- **Live 增量**：`_displayPoints` 用 `addAll` 原位增长（`debugDisplayListIdentity` 不变）；`ChunkManager.appendDisplayRange` 只动新增/受影响 chunk；旧 chunk 对未触及者保持对象/索引/bounds；`debugChunkBuildCount` 不增；颜色 buffer 几何扩容（`debugDynamicColorBuffer.length == displayPointCount`）；默认距离路径不调 `_rebuildColorLists` / 不重建 `_activePoints` / 不整表扫 bounds/stats；一次 `notifyListeners` + scene repaint。
- **静态 height/flat**：颜色依赖全云高度范围/单色，live 追加仍走 `_rebuildColorLists`（全量静态色表）+ `_rebuildSceneBounds` + plan；chunk 仍局部 append；不承诺该路径的 10Hz 性能（默认距离路径才是 P1-7 优化对象，文档如实注明）。颜色模式切换/数据/密度/恢复默认会重置锚点并在下次距离刷新时 snap。
- **Live 范围冻结**：device-follow 第一人称 C=设备位置，±15 m 本地窗固定；free-orbit live 预览第一批扩展 bounds 以框住初始云，**之后冻结 bounds**，因此 orbit eye C 不随追加漂移（旧行为每次 `_rebuildSceneBounds` 会因 bounds 扩大移动 eye 并触发全量颜色重算）。数据/显示/chunk 仍持续增长；`适配` 可重新取景。
- **Anchors / colour 失效策略**：
  - 采样永远来自 **完整 display 集**（≤4096 步长），与可见 chunk、选区、手势 LOD、render list 无关；P1-6 起 buffer 也按完整 display 索引。
  - 首次 / 数据 / 密度 / 颜色模式切换 / 恢复默认：reset → 全 display sample **snap** → 一次 full colour pass（`debugLastFullColorWriteCount == displayPointCount`）。
  - **Live append（默认距离）**：anchors 冻结、C 不变；仅写新 display 索引（`debugLastIncrementalColorWriteCount == added`）；旧索引逐位不变；若颜色层当前全局失效/未初始化 → 一次受控 full pass（含旧点）；free-orbit 若 C 因外部原因变化 → 同 camera C 变化处理（防静默混合）。
  - **相机位置 C 变化**（跟随移动 / 退化 legacy pose / Orbit 旋转导致 eye 改变 / 等）：全 display EMA 更新 anchors → 显式 `_dynamicColorsGloballyInvalid = true` → **一次 full-display 重着色**（12/12 测试、`debugLastFullColorWriteCount=display`；`debugFullColorRefreshCount+1`、`debugAnchorGeneration+1`），不清旧点/不只更新可见或新增点。
  - **同一 C 的 pose 更新**：可继续 EMA 收敛到同一距离分布（保留旧 v0.26 多 pose settle 测试）；仅当 near/far 值真的变化才 invalidate+full；若已 snap/收敛，旋转-only 更新不改 anchors、不改 buffer、不增加 full/生成计数（旧点颜色逐位相等）。
  - **第一人称旋转-only**：C 不变 → anchors/buffer 不变（test）。
  - **viewport / chunk 可见性 / 选区 / 手势 LOD / 点大小**：只更新 plan/提交或静态色，不触 anchors、不重算颜色（test：resize 后 plan generation 增加，但 anchors/buffer/full 计数不变；picking/选区仍全 display）。
  - **Focus 开关/点选/半径/清除**：强制一次 full-display 重着色（用当前 anchors，不推进 anchors），以覆盖球内/球外所有点的 highlight/dim 或恢复。
  - Anchors 相关公开诊断（无 `@visibleForTesting`，供 tool）：`debugAnchorGeneration`、`debugColorsGloballyInvalid`、`debugFullColorRefreshCount`、`debugIncrementalColorAppendCount`、`debugLastFullColorWriteCount`、`debugLastIncrementalColorWriteCount`、`debugDistanceAnchorNear/Far`、`debugDisplayListIdentity`、`debugChunkBuildCount`、`debugRenderPlanGeneration`。

> Orbit 旋转的物理语义：自由 Orbit 旋转会移动真实 eye C（`cameraWorldPositionViewer` 是实际相机位置，不是 pivot），因此按"相机位置变化"处理（anchors EMA + 一次全量刷新）；第一人称原地旋转 C 不变，anchors 不变。这是按 0.26 真实相机距离语义的明确选择，不用 pivot 冒充相机。

---

## 5. 新增测试（P1 共 +40；378 总数）

| 文件 | 数量 | 覆盖 |
|---|---:|---|
| `test/viewer_projection_test.dart` | 3 | 共享 Orbit 矩阵与旧 Painter 等价；controller.projectToScreen 同源；maxDepth 常量 |
| `test/viewer_visibility_manager_test.dart` | 8 | Orbit ortho 无 near / z>5000 cull；Orbit persp w 跨 0 保留；inval fallback；真实 painter oracle 对比多相机/缩放/平移/第一人称 near/far/behind；零 false negative；buffer 复用 |
| `test/viewer_chunk_manager_test.dart` | 10 | 空间固定网格（交错点）、负坐标/远点、紧 AABB、auto/explicit/clamp、P95 nearest-rank、stats/index bytes、局部 append（仅触及 chunk 变化；未触及 identity/索引/bounds）、空/越界 guard、**校准默认 fixed 2 m 测试** |
| `test/point_cloud_render_scheduler_test.dart` | 6 | AABB 可见计数；null/invalid fallback；无 chunks fallback；手势 stride；选区 mask；plan/buffer 复用与 generation |
| `test/viewer_chunked_cloud_figure_test.dart` | 5 | 全可见 vs Dynamic 逐字节一致；部分 chunk + mask + colour index + 可见计数；stride；静态 fallback；submitted==vertices/6 + 回调 |
| `test/viewer_chunk_metrics_test.dart` | 3 | 真实 widget paint：三计数 ordered、`lastVertexCount` 关系、buffer 全 display；第一人称 culling + Focus 全 display 计数；controller 选区全 display/提交交集/清除恢复 |
| `test/viewer_live_incremental_anchor_test.dart` | 5 | follow 与 free-orbit live 冻结（旧色不变、新色用冻结锚点、原地列表、chunk 不重建、无 full pass）；rotation/zoom/viewport 不变性；相机移动=anchors 变 + 一次全量写满 display；Focus 追加计数/highlight/dim；height/flat 追加路径 |
| 既有 `test/viewer_dynamic_color_refresh_test.dart`、`viewer_color_pipeline_test.dart` | — | P0.5 刷新计数/色彩管线（随 Phase 1 语义更新后仍全过） |

既有测试迁移（非削弱）：`renderedPointCount`→`submittedPointCount`、`renderedPoints`→`debugBasePoints`；buffer 长度→`displayPointCount`；原先假设"所有点都提交"的断言在 culling 后改为有序/范围+计数器断言，并对数据/显示/base 完整性、lastVertexCount、选区和 Focus 不变量补强显式断言。

---

## 6. 校准与性能（摘录；完整表/限制见 [`p1-8.md`](p1-8.md)）

- **Chunk 默认**：`cellSizeMeters: 2.0`（fixed）。real 583 chunks avg 191.8 / P95 811 / max 2,738；synth 1,048 chunks avg 486.2 / P95 969 / max 1,448；第一人称+live AABB 点剔除均值 real **57.2%**、synth **78.2%**（旧 auto-cbrt real 40.9% / synth 65.6%）。Orbit 全局取景按设计 ~0% 剔除。fixed 1 m 在 1M 上 4,153 chunks > maxChunks 2,048，已否决。
- **Plan 更新**（`PointCloudRenderScheduler.update`，仅调度；fixed 2 m；11 场景 × 120 次，warmup 12）：real avg **0.012 ms** / p95 0.019（目标 ≤2 ms）；synth avg **0.026 ms** / p95 0.038（目标 ≤5 ms）→ **JIT/headless 达标**。不含颜色层/painter/Skia。
- **Live append 8,000/tick × 12（A/B，独立进程；默认 follow+distance）**：
  - real：P1-6 avg **37.18 ms** → P1-7 avg **11.48 ms**（p50 9.93；min–max 4.48–32.05；**3.24×**）
  - synth：P1-6 avg **114.47 ms** → P1-7 avg **11.60 ms**（p50 5.39；min–max 2.93–61.17；**9.87×**）
  - 新路径每次 tick：`chunkBuildDelta=0`、`fullColorRefreshDelta=0`、`anchorGenDelta=0`、`incrementalAppendDelta=12`、`lastIncrementalWriteCount=8000`、anchorsFrozen=true、cameraFrozen=true；旧颜色逐位不变。
  - 注意：这是 JIT/headless，不含 rasterization/GPU/设备 FrameTiming；新路径 avg ~11.5 ms，但 host 偶发尖峰到 32–61 ms；**不据此声称稳定 10Hz 或设备 FPS**。`_readTrajectory` 整读 CSV、pose 更新的 `_refreshActive` 全量 `_activePoints` 拷贝仍未在 Phase 1 优化（后续项）。
- **P0.5 既有基准**（见 [`phase05.md`](phase05.md)）：`at()` 1.25×（同进程 A/B，checksum 相同）；pose 刷新 2→1 后 real 33.6→19.1 ms、synth 136.6→71.2 ms；绝对毫秒目标未稳定达成，瓶颈是逐点数学与 120k 候选拾取分配。

---

## 7. 最终验证与平台范围

- `flutter analyze --no-pub`：**No issues found**（全仓库含 tool）。
- `dart format --output=none --set-exit-if-changed lib test tool/phase1_bench`：**0 changed**。
- `flutter test --no-pub`：**378 tests all passed**（日志 `p1-9/logs/full-test-378.log`）。
- 基准日志：`p1-8/logs/`（校准、plan、live A/B 及 P1-6 基线）。
- 模拟器：**已执行** Android 模拟器 `Medium_Phone_API_36.1`（x86_64, 2400×1080, debug APK 153,228,229 B，P1-8 代码树的 `flutter build apk --debug`）+ `adb` 冒烟：真实 279k 原点第一人称（原始 279,110 / 显示 111,841 / 提交 65,947→Focus 66,121）、Focus 1577 点亮青高亮、拖动→Orbit（提交 111,841）→回到第一人称、自由选区（提交 14,847）+ 清除恢复、密度标准（显示 20,742）/超密、全屏、旧图 280,217/111,652 Orbit fallback、live 回放（283,744 点 / 739 匹配 / 52.8 ms / 00:33，live 截图）均正常，无崩溃/ANR。**未采 FrameTiming / 设备 FPS**；真机 vivo 未测。详见 [`p1-9/emulator-regression.md`](p1-9/emulator-regression.md) 与 `p1-9/screenshots/`（9 张截图）。
- 平台范围：仅 Flutter/Dart 代码与 Windows host 的 headless 测试/基准已执行；Android 模拟器见上；**iOS / Web / macOS / Windows 桌面 / Linux / 鸿蒙未运行**；vivo 真机仍未测。5M+ 未测。未采 FrameTiming/设备 FPS（无 Profile/真机采集），所有性能数字均为 JIT/headless 相对比较。

---

## 8. 已知限制（如实）

- 5M+ 未测；不承诺；后续需 typed-array 紧凑存储 / 后台构建 / Native 化（Phase 2+ 范围，本阶段未做）。
- 固定网格不做超满单元二次分裂；`maxPointsPerChunk` 目前仅校准诊断用（实测最大 2,738/1,448 远低于 24k）。
- 默认 live 增量优化仅 **distance** 路径；height/flat live 追加仍全量重建静态色表/bounds（正确性测试覆盖；性能未优化）。
- free-orbit live 追加冻结取景 bounds（第一次框住）；新远点可能不在视口内（数据/显示完整，可 `适配` 重新取景）。
- 自由 Orbit 旋转/缩放/平移期间相机 eye C 可能变化 → 按相机 C 变化触发锚点 EMA + 一次全量颜色刷新（不是每帧；Orbit 全局 framed 时 culling ~0% 属设计）；第一人称原地旋转/可见性变化不改锚点。
- live 颜色层若处于全局失效（例如刚切模式/刚改密度/从未初始化）时追加，会安全退化为一次全量刷新（正确性优先，非默认稳态）。
- `visiblePointCount` 是点级裁剪计数，不是屏幕可辨认点数；未在设备上做像素级遮挡/可读性度量。
- Emulator / FrameTiming 情况见 §7；host JIT 计时波动大（min–max 已保留）；数字不可直接当设备 FPS。
- 前 Phase 0.26 的截图/模拟器证据仍归档在 `docs/evidence/0.26/`，不冒充 Phase 1 实测。

---

## 9. 产物索引

- `phase05.md`、`phase05/logs/`：Phase 0.5 基准/测试。
- `p1-8.md`、`p1-8/chunk_calibration.json`、`p1-8/logs/`、`p1-8/p16_baseline_live_bench.dart.txt`：P1-8 校准、plan/live 基准与 P1-6 基线 A/B。
- `p1-9/logs/`：最终 analyze/format/full-test 日志、模拟器回归（若执行）记录；`p1-9/README` 即本文件。
- 工具：`tool/phase1_bench/{calibrate_chunks.dart, phase1_perf_bench.dart, phase05_bench.dart}`；说明 `tool/phase1_bench/README.md`。
