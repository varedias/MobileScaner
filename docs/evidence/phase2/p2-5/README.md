# P2-5 — Live 源点紧凑 typed 存储（append 少分配/少 GC；密度切换仍完整重采样）

> 面向**实时建模动态显示**：10Hz 每 tick 追加 8k raw 点时，旧实现为每个 raw 点创建 `Point3D(vm.Vector3(...))` 存入 `_sourcePoints`（即使该 voxel 已占用、不产生显示点也分配）；同时 `_appendDistanceColors` 等对新增显示点再创建 Point3D。长时间实时建图造成 UI isolate 分配/GC 压力与内存膨胀。本步只改 live 源点存储，不改变数据保留/显示/颜色/选区/Focus/锚点语义。未做真机测试（按用户要求）。

## 改动（`lib/viewer/point_cloud_viewer.dart`）

- 新增 `_liveSourceXyz`（growable `Float32List`，每有效 raw 点 3 个 float：PCD/source 轴的 x,y,z）与 `_liveSourceCount`。
- `appendLivePreviewPointsImpl`：
  - 不再对每个 raw 点分配 `Point3D`+`Vector3`；有限 raw 点直接写入 `_liveSourceXyz`（批量前按 `(liveStart+n)*3` 预扩容；只收 finite，NaN/Inf 仍跳过且不计入 source）。
  - 只为**新 voxel**创建 display `Point3D`（与原逻辑一致）；voxel key 仍用 raw source 坐标、原 cell、原注册顺序。
  - `_previewSourceCount = max(totalPoints, snapshotSourceCount + liveSourceCount)`；`sourcePointCount` 语义不变（不丢、不封顶）。
- `_rebuildDensityViewImpl`（live/回放中改密度、恢复默认等）：先遍历 snapshot `_sourcePoints`，再按注册顺序遍历 `_liveSourceXyz`，使用同一个 `_voxelKey`/cell、同一“每 voxel 第一个点”规则、同一 viewer 轴转换 `(x,z,-y)`、同一当前宽度；保证与旧 `_sourcePoints` 合并列表重建结果一致（顺序/代表点/计数）。
- `loadSnapshot` / `clear` / `beginLivePreview` / “snapshot→live fallback” 分支重置 typed live storage；snapshot source `_sourcePoints` 保留（含颜色），live raw 无颜色（与原 `color:null` 一致）。
- 其余不变：display 列表/ChunkManager/颜色缓冲/锚点/选区/Focus/LOD；`_sourcePoints` 仍用于 snapshot；旧 `_activePoints` 等不动。

## 正确性 / 测试（新增 `test/viewer_live_source_storage_test.dart`，2 项）

1. **live 纯追加**：72 点批次 → source/display 72；第二批次含重复 voxel、3 个新 voxel、NaN/Inf（跳过）→ source 77、display 75；核对原 72 位置不变、新代表点 5.0/5.3/5.6（float32 容差）；切 `标准 0.25m`：按 raw 注册顺序独立计算首点代表（合并旧/新 voxel）→ 位置逐点一致；切回 `超密 0.08m` → display 位置与切换前逐点一致；颜色缓冲长度=display；`clear` 清空 typed source。
2. **snapshot + live 混合**：loadSnapshot 12 源点 → 首次 append 自动切 live，保留 snapshot 源 + 追加 4 raw 点；source 16、display 16；切 `标准`（raw 独立首点参考）→ 逐点一致；切回 `超密` → 16 点逐点一致；证明 snapshot 源未丢、live typed 源加入重建。
- 既有 P1-7 live 增量和密度、P2-3 cadence、controller/live mapping/task 测试全部通过；新增后 **391 tests all pass**（`logs/full-test-391.log`）；`flutter analyze` clean。

## Headless live display 基准（`tool/phase2_bench/live_display_bench.dart`；与 P2-3 同脚本/环境；JIT/headless，非设备 FPS）

| 数据集 | 指标 | P2-1 基线 | P2-2 | P2-3 | **P2-5** |
|---|---|---:|---:|---:|---:|
| real 279k | append avg | 10.54 | 11.77 | 13.44* | **10.52** |
| real 279k | pose avg | 21.66 | 24.43 | 5.31 | **4.19** |
| real 279k | paint avg / max | 8.70/22.33 | 10.97/41.12 | 9.30/26.47 | **7.73/15.58** |
| real 279k | tick avg / max | 41.87/69.54 | 47.22/81.98 | 28.08/60.45 | **22.50/34.59** |
| real 279k | fullColorΔ / RSS MB | 8 / 235 | 8 / — | 2 / 230 | **1 / 209** |
| synth 1M | append avg | 16.73 | 15.86 | 13.53 | **11.93** |
| synth 1M | pose avg | 86.97 | 80.31 | 10.37 | **13.14** |
| synth 1M | paint avg / max | 127.14/155.56 | 21.21/35.88 | 21.82/42.64 | **22.71/47.76** |
| synth 1M | tick avg / max | 231.38/323.86 | 117.43/168.45 | 45.80/113.43 | **47.83/136.01** |
| synth 1M | fullColorΔ / RSS MB | 8 / 523 | 8 / — | 2 / 494 | **2 / 401** |

- 结论（保守）：typed live source **append 合成 1M 16.73→11.93ms（vs P2-1）/13.53→11.93（vs P2-3），约省 1.6–4.8ms/tick**；real append 10.5ms 与基线持平（host 噪声下不称改善）。**RSS：real 230→209MB（-21），synth 494→401MB（-93MB）**（headless 进程指标，含其它对象；非精确 heap）。real tick avg 28.08→22.50ms（同时受 pose 节拍/绘图噪声影响，不单独归因）；synth tick avg 45.80→47.83ms（噪声内，**不声称改善**）；synth pose 10.37→13.14ms（噪声/节拍 timer 触发差异）。
- 限制：headless 单次 8 tick、JIT、no raster；手机未测；RSS 仅指示。未做的 P2-5 候选（如实）：`setPointWidth` O(1)（仍重建 Point3D/色表；需改宽度 override 与测试）、静态 height/flat 色表去对象、快照体素化/Chunk 构建后台 isolate、`_readTrajectory` 增量 tail 读、typed-array display/Chunk 全量紧凑化、5M+。这些留待后续/用户审计。

## 归档

`logs/{live_real,live_1m,live_source_storage_test,full-test-391}.log`；脚本 `tool/phase2_bench/live_display_bench.dart`；对照 P2-1/P2-2/P2-3 日志见前几步 evidence。
