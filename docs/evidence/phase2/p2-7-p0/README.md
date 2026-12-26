# Phase 2.7 / P0 — 实时动态显示“跳动”诊断：提交集 churn 基线（只读，不改用户可见行为）

> 用户反馈：P2-6 后“确实不会那么卡了”，但点云**一直跳动的出现**、影响体验。按用户批准顺序：先 P0 诊断量化（不动行为），再 P1 稳定选点。本轮代码只新增 read-only 诊断 helper + headless 稳定性基准，不改变渲染行为；手机未测（沿用用户之前“不再真机测试”的要求；本轮仅 headless）。

## 诊断工具

- `PointCloudViewerController.debugChunks` / `debugRenderPlan` / `debugSubmittedDisplayIndices()`（`lib/viewer/point_cloud_viewer.dart`）：返回当前计划实际提交的 display 索引集合（P0 版本镜像 legacy 全局 ordinal stride 规则；P1 后返回稳定采样列表）；只读、仅诊断/测试使用。
- 新 `tool/phase2_bench/live_stability_bench.dart`：模拟 10Hz live tick（8 ticks），初始为真实 279k / 合成 1M 的 live display；每 tick 在**第一人称可见前沿**（viewer x=40m 起、随 tick +1m；y 2–3.9m、z −1–0.9m，2m 立方）追加 8,000 raw 新点（首 tick 新增 8k display，之后约 4k 因区域与上一批重叠/dedup），设备 pose +0.5m/tick、追加轨迹 pose、一次整场景 paint；`debugSubmittedDisplayIndices()` 取实际提交集，与上一 tick 比较：
  - `oldRetention = |prev∩curr| / |prev|`（旧提交点有多少还在提交集里）
  - `oldDropped = |prev\curr|`
  - `newShown = |curr ∩ 新追加 display 索引|`
  - `jaccard = |∩| / |∪|`
  - `stride`/可见 chunk/chunk 数变化。
- 场景：`combined`（追加+移动）与 `pose_only`（只移动相机、不追加）对照，区分 append 与相机/剔除/stride 的影响。新点区域在视锥内（newShown>0 验证）。

## P0 基线结果（`logs/stability_baseline.log`；Windows Dart JIT/headless；8 ticks；非设备 FPS）

| 数据集 / 场景 | avg oldRetention | avg Jaccard | totalOldDropped（8 ticks） | totalNewShown / totalNewDisplay | stride 变化 | 可见 chunk 变化 |
|---|---:|---:|---:|---:|---:|---:|
| real 279k / combined | **0.553** | **0.403** | **71,222** | 18,000 / 36,000（50%） | 1 | 8 |
| real 279k / pose_only | **0.586** | **0.476** | **51,462** | 0 / 0 | 2 | 8 |
| synth 1M / combined | **0.309** | **0.252** | **129,319** | 3,644 / 36,000（10%） | 2 | 8 |
| synth 1M / pose_only | **0.332** | **0.293** | **127,217** | 0 / 0 | 3 | 7 |

示例（real combined tick1）：起始 submitted 14,474（stride1）；tick1 追加 8k、相机移动后 visibleChunks 88→151、submitted 20,818、stride2；旧提交点只剩 6,900（oldRetention 0.477），7,574 个旧点消失；新点 8k 只显示 4,000（50%）。tick2 旧留存进一步跌到 0.386。合成 1M 更严重：每 tick 约 3/4 的旧提交点被换掉（oldRetention 0.31，Jaccard 0.25）。

## 结论（证据驱动）

1. **主因不是“点太多”或 append 本身，而是移动相机下每帧重新按全局 ordinal stride 选点 + 硬 chunk 剔除**：`pose_only`（完全不加新点）已经造成 real 每 8 tick 掉 51,462 个旧提交点（avg oldRetention 0.586），synth 掉 127,217（0.332）；相机每 tick 移动 → 可见 chunk 集合/候选序列变化 → `candidateOrdinal % stride` 对所有后续点换相位；stride 在 1↔2（real）或 8↔9↔10（synth）跳变时整集重排。
2. **append 叠加影响**：combined 相比 pose_only real 再多掉约 20k 旧点；新追加点只有 50%（real）/10%（synth）被显示，且显示哪些由全局相位决定，因此“新点跳动着出现”。
3. 这解释了用户体感：帧率/CPU 已改善（P2-5），但**时间稳定性没有解决**；下一步 P1 必须把“全局 ordinal stride”替换为世界空间稳定选点（稳定优先级/分层 + 预留 + 滞回），并以本基线的 oldRetention/Jaccard/oldDropped/newShown 作为验收对照。

## 下一步（P1）

- 稳定世界空间优先顺序（每 chunk 内稳定 hash 顺序，append 只影响本 chunk，不全局重排）；
- 连续预算填充（每 chunk 配额/前缀，不再整数 stride 悬崖；总提交接近 25k）；
- 前沿点份额/权重（新点可见、可预期）；
- 滞回/驻留 + live 可见 chunk 滞回；
- 保持全 display/选区/Focus/锚点/数据完整与单次 draw；P1 完成后重跑同一 stability bench 对照并补测试。

