# Phase 2.7 / P1 — 稳定世界空间选点（替换全局 ordinal stride）：sticky 配额 + 前沿份额 + 滞回

> 用户反馈 P2-6 后“不卡了，但点云一直跳动的出现”。按用户批准顺序：P0 诊断（`../p2-7-p0/`）→ **P1 稳定选点** → P2 视觉平滑（`../p2-7-p2/`）。本步只改“提交哪些点”的策略，不改数据/显示/选区/Focus/锚点/颜色语义。手机未测（沿用用户之前“不再真机测试”的要求；用户自己在真机体验后反馈）。

## P0 诊断结论（候选范围；`../p2-7-p0/` + `logs/p0_stability_candidate_scoped.log`）

P0 基线（8 ticks，10Hz 模拟：第一人称可见前沿追加 8k raw/tick、follow 移动 +0.5m/tick；`combined` 追加+移动 / `pose_only` 只移动）显示真实提交集 churn 极大：

| 数据集/场景 | 旧提交留存 oldRetention | **仍为候选的旧提交留存** oldCandidateRetention | Jaccard | 旧点被换 oldDropped | 新点显示 newShown/newDisplay |
|---|---:|---:|---:|---:|---:|
| real / combined | 0.553 | **0.644** | 0.403 | 71,222 | 18,000 / 36,000（50%） |
| real / pose_only | 0.586 | **0.837** | 0.476 | 51,462 | — |
| synth / combined | 0.309 | **0.314** | 0.252 | 129,319 | 3,644 / 36,000（10%） |
| synth / pose_only | 0.332 | **0.337** | 0.293 | 127,217 | — |

`pose_only`（完全不追加）也掉 51k/127k 旧提交点、旧候选留存 0.837/0.337 → **主因是移动相机下每帧按全局 `candidateOrdinal % stride` 重新选点 + 硬剔除 + 整数 stride 悬崖**，不是 append 本身；append 再叠加新点跳动（仅 50%/10% 新点立刻显示）。

## P1 改动

### 1) 稳定世界空间顺序（`lib/viewer/chunk_manager.dart`）
- `ViewerChunk.displayIndices` **保持原到达顺序**（Phase 1 全可见时与 Dynamic fallback 顶点/颜色逐字节一致、既有测试不变）。
- 新增 `ViewerChunk.samplingOrder`：chunk 内按 `stablePriority(index) = (index * 0x9E3779B1) & 0xFFFFFFFF`（32-bit 奇数乘法置换 → 均匀、无并列，纯确定性）升序。
  - `buildFromDisplayPoints` 为每个世界 chunk 生成排序的 samplingOrder；
  - `appendDisplayRange` 仅对本 chunk 的 samplingOrder 做**线性归并**（旧相对顺序不变）；displayIndices 末尾追加；其它 chunk 完全不动；新 chunk 的 samplingOrder 对首 batch 排序。
  - 任意前缀 = 该 2m 世界单元内的均匀子集；Q 版预算选前缀，因此不是“到达顺序前 N 个”，也不会因别的 chunk 追加/视锥变化而全局换相位。
- 新增 `generation`（build/clear 递增）与 `appendEpoch`（每次非空 append 递增），chunk 记录 `lastAppendEpoch`，用于前沿份额和 scheduler 状态重置。`clear`/build 重置。
- append 仍局部更新（touched chunk 才新建 index 数组 + AABB）；无全局 chunk 重建。

### 2) Scheduler：sticky 世界单元配额 + 前沿份额 + 滞回（`lib/viewer/point_cloud_render_scheduler.dart`）
- `ViewerRenderPlan` 新增：`stableSampling`、`submittedDisplayIndices`（复用 `Uint32List`）、`submittedIndexCount`、`rawVisibleChunkCount`；`submittedPointCount` = 实际提交数；`submittedStride` 变为**有效派生除数** `ceil(candidates / submitted)`（1 = 全部提交），UI `画质降采样/交互降采样` 仍真实（提交 < 候选）。
- 候选 ≤ 预算：走原 fast path（全部提交、**按到达顺序**，不改输出顺序/内容）。
- 候选 > 预算：按 chunk 分配**连续配额**（选 `samplingOrder` 前缀；mask 下按选中候选计数/前缀）：
  1. **base**：每个 raw-visible 非空 chunk 至少 1 点（覆盖；chunk 多于预算时 base=0）；
  2. **sticky 旧配额**：上一 plan 的该 chunk 配额保留（已选前缀全部保留；不因别处追加/相机变化而重算比例）；新可见 chunk 从 base 开始；
  3. **frontier 份额**：被**最新 live append** touch 的 chunk 获得至少 `kViewerLiveFrontierBudgetPermille=100`（10%）预算的共享份额（按候选数分配；rounding +1 轮转）；其余新点仍未丢，会在 headroom 增长/旧点离开后渐进出现；
  4. **headroom 增长**：只在有剩余预算时追加配额（只增不减），按剩余容量加权、frontier 权重 `1.5`（`kViewerLiveFrontierWeight`）优先；
  5. **超预算裁剪顺序**：① 仅被“可见性 hold”保留、已不在原始视锥内的 held chunk → 配额 0；② 非 frontier 的 raw-visible chunk 中**配额最大的先裁到 base**；③ frontier chunk 裁到 base；④ 最后兜底。只动尾部点，不重排旧前缀。
  6. **base/quota 初始**只对 raw-visible chunk 给 base；held 无新 base。
- **滞回/驻留**：sticky 配额 = 配额滞回（不每帧重算比例）；新可见 chunk 先 base，不会一下把旧 chunk 全换掉；`kViewerLiveChunkVisibilityHoldFrames=3`（约 300ms @10Hz）：**仅 live-follow** 把刚刚离开视锥的 chunk 保留在可见集合（`rawVisibleChunkCount` 记录真正通过 AABB/frustum 的数量）；静态 Orbit / post 第一人称 `hold=0`，Phase 1 精确 culling/测试不变。
- selection mask 改变 / chunk generation 改变 → sticky 配额重置（重新分配）；query/fallback 路径、`ChunkedPointCloud3D` legacy（手建 plan `stableSampling=false`）保持原 ordinal stride 行为（测试兼容）。
- 设置：`kViewerLiveFrontierBudgetPermille`（默认 100；`PT_LIVE_FRONTIER_PERMILLE` 可调）、`kViewerLiveFrontierWeight`、`kViewerLiveChunkVisibilityHoldFrames`。

### 3) Figure / controller 接线
- `ChunkedPointCloud3D.paint`：`plan.stableSampling` 时只遍历 `plan.submittedDisplayIndices`（`emitted` 数=submittedIndexCount；writer 仍是同一顶点/z/颜色逻辑与同一单次 draw）；legacy 路径保留用于手建 plan/回退。`verticesCount()` 仍 = submitted × 6（P2 叠加 outgoing overlay 后另见 p2-7-p2）。
- `debugSubmittedDisplayIndices()` 返回稳定列表副本（P0 helper 更新）；`debugChunks`/`debugRenderPlan` 仍只读诊断。
- `_updateRenderPlanImpl` 传 `visibilityHoldFrames`（livePreview && followActive → 3，否则 0）与 `frontierWeight`。
- 无新数据/颜色/锚点/选区/Focus 语义变更：picking/选区/Focus 仍全 display；颜色仍走 P2-3 cadence；P2 的视觉状态另见 p2-7-p2。

## 结果：P0 → P1（同一 headless stability bench；`logs/p1_final_stability_default_100.log`）

| 数据集/场景 | oldRetention P0→P1 | **oldCandidateRetention P0→P1** | Jaccard P0→P1 | oldDropped P0→P1 | 候选旧点被换 P0→P1 | newShown（/36,000）P0→P1 |
|---|---:|---:|---:|---:|---:|---:|
| real / combined | 0.553 → **0.909** | 0.644 → **0.956** | 0.403 → **0.786** | 71,222 → **18,159** | 51,032 → **7,473** | 18,000 → **21,989（61%）** |
| real / pose_only | 0.586 → **0.898** | 0.837 → **1.000** | 0.476 → **0.813** | 51,462 → **18,801** | 19,454 → **0** | — |
| synth / combined | 0.309 → **0.924** | 0.314 → **0.941** | 0.252 → **0.861** | 129,319 → **15,114** | 121,805 → **11,300** | 3,644 → **14,999（42%）** |
| synth / pose_only | 0.332 → **0.987** | 0.337 → **1.000** | 0.293 → **0.976** | 127,217 → **2,518** | 118,962 → **0** | — |

- **Pose-only（只移动、不追加）仍为候选的旧提交点 100% 保留**（P0：real 83.7% / synth 33.7%）；旧点减少只来自真正离开视锥（out-of-view），不再整云换集。tick 间旧提交更多保留（real oldRetention 0.553→0.909；synth 0.309→0.924）。
- Combined 下候选旧点 95.6%（real）/94.1%（synth）保留；remaining drops = 为 frontier 份额只裁“上一批前沿/最大配额 chunk 的尾部”，不再全局相位重排。new 点立刻显示 61%/42%（P0 50%/10%），其余保留在数据/显示里，后续随 headroom 出现。
- 前沿份额调参（同一 bench，`logs/tuning_frontier_*.log`）：10% → real candidate retention .956 / synth .941，新点立刻显示 61%/42%；15% → .938/.901，75%/62%；20% → .933/.878，83%/75%。**默认 10%**（优先旧云稳定；新点渐进显现）。
- 预算连续填满：`submitted` 在 live 变 25,000（不再 12.5k↔25k 整数 stride 悬崖）；`submittedStride` 仅作 UI 的有效派生值（如 2/3）。

### P1 性能（headless live display bench，P2-5 → P1；`logs/p1_live_display_*.log`；非设备 FPS）

| 指标 | real P2-5 → P1 | synth P2-5 → P1 |
|---|---:|---:|
| tick avg / max (ms) | 22.50 / 34.59 → **26.68 / 56.18** | 47.83 / 136.01 → **47.97 / 132.24** |
| paint avg / max (ms) | 7.73 / 15.58 → **11.03 / 26.48** | 22.71 / 47.76 → **19.81 / 33.47** |
| append avg | 10.52 → 12.07（噪声） | 11.93 → 16.13（噪声/plan 成本） |
| pose avg | 4.19 → 3.54 | 13.14 → 11.96 |
| submitted / stride | 先前 16.8k→5k（预算未用满）→ **25k 填满，后段 14.9k/11.7k（可见候选本身变少）** | ~24k → 25k |

- real 提交更多（预算填满 25k vs 之前 16.8k→5k），paint/tick 上升约 4ms，属“把 25k 预算真正用起来”的成本；synth tick 持平、paint 反而下降（显式提交列表只迭代 25k 而非全候选）。Plan 构建/配额成本在 append/pose 平均值内；无全量重建/复制。P2 视觉平滑的额外成本见 `../p2-7-p2/README.md`。

## 测试（P1 新增 6 项；全量 391 → 397）

- `test/point_cloud_render_scheduler_test.dart` 新 group（4 项）：
  1. 5 预算/12 候选 → exactly 5（C2/A2/B1），每 chunk 提交=其 samplingOrder 前缀；向 chunk A 追加 3 点后 **chunk B/C 的已选集合与顺序完全不变**，A 只按自身新 hash 前缀变化；总提交仍 5。
  2. 新 frontier chunk D（3 点）获 base 1 + 预留份额 1；超预算 1 只裁剪非 frontier 最大配额 chunk（C 2→1）的尾部；A/B 不变；总=5。
  3. live culling hold=2：离开视锥的 C/B 保留 2 个 plan update，第 3 个 update 丢弃；`rawVisibleChunkCount`=1；hold=0 静态立即精确剔除（Phase 1 语义）。
  4. 3001 候选/1000 预算 → exactly 1000；同 chunk 再追加 500 点仍 1000（不再整数 stride 悬崖）；旧前缀保留 ≥800（仅 hash 边界位移 ~143，新点显示 ~143）。
- `test/viewer_stable_submission_live_test.dart`（2 项，controller 集成）：
  - 27k live display → 首 plan 25,000；追加新可见 frontier chunk 1,000 点 → newShown=1,000，retainedOld=24,000，总=25,000，data/display/source=28,000，颜色缓冲 28,000；同状态再 pose update → churn 0。
  - 仅 pose 移动：仍为 raw 候选的旧提交点 **0 个被丢弃**；总提交≤25k。
- 既有测试仅更新预期（P2-2/P1-5/P1-6）：`viewer_render_lod_test` 32k→submitted 25,000（原 16,000/stride2→有效 stride 2）；`viewer_chunked_cloud_figure_test` 稳定 gesture 预算改为验证显式前缀；`point_cloud_render_scheduler_test` 预算填充值改为 5/10 等；其余 Phase 1/2 测试全部保持通过。
- P1 阶段 **397 tests all pass**（`logs/full-test-397.log`），analyze clean。P2 后最终 400 见 p2-7-p2。

## 限制 / 未做

- frontend 手机真实观感/FrameTiming 未测（用户要求不再真机测试）；上述为 headless JIT（非设备 FPS）。用户需在实际使用中确认跳动是否消除。
- Combined 场景中为给前沿份额让路，仍会裁掉上一批前沿/最大配额 chunk 的尾部（旧候选留存 0.956/0.941）；这是 25k 固定预算下“新点出现 vs 旧点不动”的显式取舍；P2 fade-out 使这些移除渐隐（见 p2-7-p2）。若用户更希望“新点慢一点出现、旧点更稳”，可把 `PT_LIVE_FRONTIER_PERMILLE` 调低（如 50）；若更希望新点更快，调到 150–200。
- selection mask 变化会重置 sticky 配额（重新分配）；进入/退出选区本身改变候选集，非 live 常态。chunk visibility hold 仅 live-follow（300ms）；orbit 拖动仍 P2-1 手势延迟 + 配额。
- 初始 load/density rebuild 重建 chunk/samplingOrder（一次性；无 live 每 tick 重建）；采样仍以 2m chunk 为世界单元 + 1 点 base，不是完整八叉树多级；未做 5M+。
- P1 未做相机 pose 插值/额外重绘（P3 候选）；未在真机/模拟器复测。P2 见下。
