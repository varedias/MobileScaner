# P2-2 — Render-only 点预算 / LOD（静止 + 交互 + 实时跟随同一预算；面向实时建模显示）

> 用户指示：不再做真机测试，重点转向**实时建模过程中的动态显示**。本步没有手机验证；效果用自动化测试 + headless live display 基准（同一 Windows JIT/flutter_tester）衡量；手机 P2-0 基线只作为 paint 绝对量级的参考。

## 改动

- `lib/viewer/viewer_settings.dart`：新增 `kViewerStaticRenderPointLimit`（默认 **25,000**；`--dart-define=PT_STATIC_POINT_LIMIT` 仅用于调参）；`kViewerInteractionPointLimit` 仍 25,000（可用 `PT_INTERACTION_POINT_LIMIT` 调参）。
- `PointCloudRenderScheduler.update`：新增 `staticPointLimit`；**所有帧**都应用 render-only 点预算：
  - 交互中（`interacting=true`）用 interaction budget；
  - 静止 / live follow 非交互帧用 static quality budget；
  - 统一的确定性 stride = `ceil(candidates / budget)`；`plan.pointBudget`、`plan.interacting`、`submittedStride`、`submittedPointCount` 显式记录。
  - 候选 = 可见 chunk ∩ 选区 mask；**不改变** `visibleChunkPointCount`（AABB 层）与 `visiblePointCount` 定义。
- Controller：`renderPointBudget`、`isRenderLodActive`、`isStaticRenderLodActive`；fallback 路径（无 chunks/视口）同样使用预算规则；`_currentRenderPoints` 旧回退也按预算采样。
- UI（`map_tools_panel.dart`、`viewer_settings_page.dart`）：`提交点数` trailing：`交互降采样` > `画质降采样`（若同时有选区：`已筛选 · 画质降采样`）> `已筛选`。实时页的 `提交点数` 也来自 `submittedPointCount`（现在会≤25k）；数据概览 `原始/显示` 不变。
- **不变**：`sourcePointCount`、`displayPointCount`、`_basePoints`、全 display 颜色缓冲（长度=display）、距离锚点、picking、选区计算（全 display）、Focus 计数/highlight（全 display）、chunk/plan 的正确性；只减少“提交/绘制”的点与顶点。**单次 draw、typed buffer 复用不变**；不使用 indexed quads（P2-0 证据：`Vertices.raw` 的 indices 为 Uint16，最大 65,536，无法单 draw 覆盖 67 万/306 万顶点；已放弃该假设）。
- 注意：`submittedPointCount` 在 Phase 1 的“静止=全部可见 chunk 点”语义由此改变为“受 render budget 限制”；`visibleChunkPointCount` 仍是全量 AABB 指标；所有文档/README/测试已按新语义更新。Phase 1 的 P1-8 静态 plan 基准（submitted=display）是历史数据，不再代表 P2 行为。

## Headless live display 基准（新 `tool/phase2_bench/live_display_bench.dart`）

模拟实时建图 10Hz tick（每 tick：append 8,000 新 raw 点 + 设备位置沿 +X 移动 0.5m 的 `updateDevicePose` + 追加一个轨迹位姿 `setTrajectory` + 一次整场景 `PointCloudScenePainter.paint` 的 PictureRecorder 录制）。8 ticks；follow 第一人称+距离；Dart JIT/headless；**不是手机/设备 FPS**。对照 P2-1 基线 worktree `b804612`，同一脚本/同一 host。

| 数据集 | 版本 | initial submitted / stride | tick submitted | paint avg / max (ms) | append avg | pose avg | tick total avg / max (ms) | fullColor Δ / anchor Δ |
|---|---|---:|---|---:|---:|---:|---:|---:|
| real 279k | P2-1 基线 | 14,474 / 1 | 33,635→5,019（全量，随后可见点自然低于25k） | 8.70 / 22.33 | 10.54 | 21.66 | 41.87 / 69.54 | 8 / 8 |
| real 279k | **P2-2** | 14,474 / 1 | 16,818,16,961,14,770,20,444,14,624,11,518,9,625,5,019（前两 tick stride 2） | 10.97 / 41.12* | 11.77 | 24.43 | 47.22 / 81.98 | 8 / 8 |
| synth 1M | P2-1 基线 | 206,661 / 1 | 235,074→188,913（全量） | **127.14 / 155.56** | 16.73 | 86.97 | **231.38 / 323.86** | 8 / 8 |
| synth 1M | **P2-2** | 22,963 / 9 | 23,508,24,589,24,589,23,546,23,505,24,727,24,727,23,615（stride 8–10） | **21.21 / 35.88** | 15.86 | 80.31 | **117.43 / 168.45** | 8 / 8 |

- **合成 1M live 动态显示**：submitted 从 19–24 万降到 ~2.4 万（预算 25k）；paint avg **127.14→21.21ms（约 6×）**、max 155.56→35.88ms；tick total avg 231.38→117.43ms。说明对大云实时跟随，LOD 是主要 paint 降本。
- **真实 279k live**：初始/后段可见点本来常低于 25k；前两 tick 33.6k→16.8k（stride 2），paint 应下降但 headless 单次测量被 JIT/GC/调度噪声盖过（avg 8.70 vs 10.97，max 22.33 vs 41.12* 的单点异常）；**不声称 real live paint 改善**。真实 live 的主要剩余成本是 append ~11ms/tick + pose ~22–24ms/tick（每 tick 全量颜色/全量 `_activePoints` 拷贝）→ P2-3。
- 仍存在的 live 成本（P2-2 未改）：`updateDevicePose` 每 tick C 变化 → `colors_refresh` 全量 111k/509k（`fullColorDelta=8/8`、`anchorGenDelta=8`）；`_refreshActive` 全量 `_activePoints = _currentRenderPoints()`；append ~11–16ms/8k；真实轨迹 `_readTrajectory` 全量 CSV/重复 pose（bench 的 traj 仅 overlay 设置 0.05–0.97ms，不含 CSV 读取）。这些是 P2-3 的目标。
- 限制：headless 单进程、每 case 仅 1 次（8 ticks）；真实 `paint` 录制含 `Vertices.raw` 复制+Dart 填充，不含光栅化/GPU；host 噪声较大（real paint max 异常）；不作为设备 FPS。手机只保留 P2-0/P2-1 已采数据；本步按要求未跑真机。

## 自动化测试

- `test/point_cloud_render_scheduler_test.dart` +1（7 项）：静态预算下 12 候选/5 预算→stride3/submitted4、等于预算全量、交互预算优先于 static、选区 mask+预算只作用候选、visibleChunkPointCount 不变。
- 新 `test/viewer_render_lod_test.dart`（2 项）：
  - 32,000 点（40×40×20，超密独立 voxel）Orbit：source/display/base/缓冲=32,000；`visibleChunkPointCount=32,000`；static `submittedStride=2`、`submitted=16,000`；cloud figure points=32,000；Focus 轻点后 Focus 计数=全 display 手算、highlight 数= focusCount、submitted 仍 16,000、锚点不变；闭合选区：selectedCount 全 display，submitted≤selected∩budget，清除后回 16,000；全程数据/显示/缓冲=32,000。
  - 12 点小云：stride1 无 LOD；32k 交互：`isInteracting`、interaction budget、stride2；手势结束后回 static LOD 16,000、数据完整。
- `test/point_cloud_viewer_controller_test.dart` 3 万点 burst 一步：display/source 26,003 保留；submitted 13,002（stride2，预算25k）——原断言 `submitted==display` 更新为 LOD 语义（数据/显示仍 26,003）。
- **全量 `flutter test --no-pub`：384 项全过**（`logs/full-test-384.log`）；`flutter analyze --no-pub` clean。`rendered`/`选区`/`Focus`/旧颜色/锚点既有测试全部通过。

## 归档

`logs/{baseline_p21_live_real,baseline_p21_live_1m,p22_live_real,p22_live_1m,render_lod_test,full-test-384}.log`；基准脚本 `tool/phase2_bench/live_display_bench.dart`；P2-1 基线 worktree `b804612`（临时，最终清理）。`screenshots/` 无（本步未跑真机；实时显示效果由指标/基准与自动化证明）。
