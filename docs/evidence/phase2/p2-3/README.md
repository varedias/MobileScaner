# P2-3 — 实时建模（live）动态显示管线优化：pose 节流 / 锚点沉降 coalescing / append 批处理与热循环 / 轨迹跳过

> 用户指示：不再做真机测试，重点优化**实时建模过程中的动态显示**。本步没有手机验证；使用自动化测试（387 全过）+ headless live display 基准（`tool/phase2_bench/live_display_bench.dart`，Windows Dart JIT/flutter_tester；非设备 FPS）。对照 P2-1 基线 `b804612` 与 P2-2 提交 `2ca8fbd`（同一脚本/环境）。

## 改动（都是 live 动态显示路径）

### 1) Live 跟随的相机/颜色节流（核心）
- 新增 `kViewerLiveColorRefreshIntervalMs`（默认 **200 ms**；`--dart-define=PT_LIVE_COLOR_INTERVAL_MS` 可调；200 vs 250 实测见日志）。
- `updateDevicePose`（live device-follow，真实 C 每 tick 移动）→ `_refreshDynamicColors`：
  - 首次/超过间隔：按既有规则 EMA 更新锚点 + 一次全 display pass；
  - 间隔内继续移动：**不刷新锚点/不重写全 display 颜色**，保留最后有效颜色缓冲；显式 `_dynamicColorsGloballyInvalid=true`、`_liveColorRefreshPending=true`、`_forceFullColorRefresh=true`；`_scheduleLiveColorRefresh(remain)` 只挂一个 timer；
  - 到期（或同 C settle）时由 timer/同 C settle 执行**一次受控全 display pass**（写满 `debugLastFullColorWriteCount == displayPointCount`，清 invalid/pending、重置节拍）；
  - Focus/颜色模式/数据/密度/非交互相机更新不受节流（仍即时/强制刷新）；手势交互仍走 P2-1 deferral；timer 在 `_enterInteractionMode` / reset / dispose 取消。
- 同 C 的 pose 流（静止但持续更新姿态）：EMA 锚点仍逐 tick 更新（`anchorGeneration` 增加），但 live 模式下 full pass 合并到同一节拍（不再每 tick 全量颜色）；非 live（post 第一人称/测试）仍保持逐 tick EMA+full。
- **Live append 在延迟期内**：`_appendDistanceColors` 识别 `_liveColorRefreshPending || _isInteracting`：不触发 C-change/full，不丢颜色层；只写新增 display 索引（当前冻结锚点 + 当前相机 C），旧索引逐位保持；invalid 标记保持，待节拍/手势结束 full pass 统一重着色。新增 2 个守卫避免延迟期被 append 强制 full（P1-7 append 规则不变）。

### 2) Pose 路径去冗余（live 每 tick）
- `updateDevicePose` 在 chunk plan 生效时改走 `_refreshCameraOnly`：只 `_updateRenderPlan()` + `_refreshDynamicColors()`；**跳过** `_refreshActive()` 的 `_activePoints = _currentRenderPoints()` 全量拷贝与 Focus `recount(_displayPositions())` 全量扫描（pose 不改变 display/选区/Focus 成员；append 已增量维护 Focus 计数）。
- 无 chunks/fallback 路径仍走旧 `_refreshActive`（其 Dynamic figure 依赖 active list）；全量测试通过。
- 诊断计数 `debugActiveListRebuildCount` 用于测试证明 live pose tick 不重建 active list。

### 3) Append 热循环优化（10Hz live 每 tick 8k raw）
- `appendLivePreviewPointsImpl`：4 字节对齐时用 `Float32List.view` 直读 raw payload（避免 3× ByteData.getFloat32/点）；内联 `_toViewerAxes`（直接 `vm.Vector3(x,z,-y)`）；无效非有限点仍跳过；voxel key/顺序/数值不变。
- `ChunkManager.appendDisplayRange`：`touched.putIfAbsent(key, () => ...)` → 显式 `touched[key]` 查找 + 新建，去掉每点闭包分配（live 每 tick 数千点）。
- `_appendDistanceColors` / `_fullDynamicColorPass`：内联 `colorFor` 的 span/t/`CameraDistanceColors.at(t)`（与 mapper 同一运算；无 `colorFor` 函数调用/重复 span 计算）；`at` 仍 clamp。测试与旧颜色逐位一致（P1-7/P2-1/P2-3 测试）。
- `_fullDynamicColorPass` 末尾统一收尾 live 节拍状态（任何 full pass 都结束 pending、取消 timer、更新时间戳）。

### 4) 映射任务（实时建模 tick）的 live 输入管线
- `MappingTaskController._previewOnce`：同一 10Hz tick 最多 drain 4 个 `readPreviewChunk`（每块 8192），**收集为一次 `BytesBuilder` 批量 append**，而不是最多 4 次 `appendLivePreviewPoints`（原来每块都做 chunk 更新/颜色/plan/notify/`notifyListeners`）。顺序/重置/分块边界语义保留；`_previewOffset` 等照旧；每 tick 一次 notify。
- `_readTrajectory`：先 `File.stat`；大小+mtime 未变且非 force 时直接跳过 I/O+CSV 解析（10Hz preview tick 不再反复解析同一 CSV）；`force`（stop/finalize）仍全读。文件变化时仍全读（逐步 tail 读取留待后续，当前 CSV 小）。
- 15 列完整姿态行：只调用 `updateDevicePose`（不再先 `updateLivePose` 触发 legacy orbit follow 再激活 pose camera 的首次双重刷新）；旧 12 列无 pose 仍走 `updateLivePose` 兼容。
- 现有 preview/chunk/重置/revision/轨迹/回放/映射任务测试全部通过；2 块 preview 已在既有测试中覆盖（现在走同 tick 批处理）。

## Headless live display 基准（10Hz 模拟；8 ticks，每 tick append 8,000 + follow 位置 +0.5m + 轨迹 pose + 整场景 PictureRecorder paint；非手机）

| 数据集 | 版本 | append avg | pose avg | paint avg / max | tick avg / max (ms) | fullColor Δ / anchor Δ | submitted / stride |
|---|---|---:|---:|---:|---:|---:|---|
| real 279k | P2-1 基线 `b804612` | 10.54 | 21.66 | 8.70 / 22.33 | **41.87 / 69.54** | 8 / 8 | 33,635→5,019（全量） |
| real 279k | P2-2 `2ca8fbd` | 11.77 | 24.43 | 10.97 / 41.12 | **47.22 / 81.98** | 8 / 8 | 16,818→5,019（前 2 tick stride 2） |
| real 279k | **P2-3（默认200ms）** | 13.44* | **5.31** | 9.30 / 26.47 | **28.08 / 60.45** | **2 / 2** | 16,818→5,019（同 P2-2） |
| synth 1M | P2-1 基线 | 16.73 | 86.97 | **127.14 / 155.56** | **231.38 / 323.86** | 8 / 8 | 206–235k（全量） |
| synth 1M | P2-2 | 15.86 | 80.31 | **21.21 / 35.88** | 117.43 / 168.45 | 8 / 8 | ~24k（stride 8–10） |
| synth 1M | **P2-3（默认200ms）** | **13.53** | **10.37** | 21.82 / 42.64 | **45.80 / 113.43** | **2 / 2** | ~24k（同 P2-2） |

`*` real append 的单次 headless 测量有 host 噪声（10.5→13.4ms）；**不声称 real append 改善**；合成 append 16.73→13.53ms（~19%，来自 Float32List/无闭包/内联色算与批处理）。real paint 也有噪声。仍写明 `settlePaint`：real 1.0–1.5ms、synth 12–15ms（节拍 timer 后一次全 display pass + 一次 LOD paint 的录制时间）。

相对结论（headless，JIT，非设备 FPS）：
- **synth 1M live**：tick avg 231.38（P2-1）→117.43（P2-2 LOD）→**45.80ms**（P2-3 节流+append）；pose avg 86.97→80.31→**10.37ms**；fullColor 8→8→**2**；tick max 323.86→168.45→**113.43**。
- **real 279k live**：tick avg 41.87（P2-1）→47.22（P2-2，噪声）→**28.08ms**（P2-3）；pose avg 21.66→24.43→**5.31ms**；fullColor 8→8→**2**；tick max 69.54→81.98→**60.45**。
- 调参对照（日志 `p23_live_*_250ms.log`/`_200ms.log`/160ms 首跑）：real 250ms pose 0.41/tick 21.43/fullColor 1；synth 250ms tick 53.45/fullColor 2；200ms 为折中：real tick 26.76/fullColor 2，synth tick 49.46/fullColor 2。**默认取 200ms**（5Hz 锚点/颜色更新节拍；拖动中距离色沿用上一有效 C，随后一次全量收敛——与 P2-1 同样的近似，显式 invalid 标记；数据/显示/选区/Focus/最终锚点一致）。
- 限制：headless 单次 8 tick、no raster/GPU/手机；harbor 噪声大；不以 `build`/`tickAvg` 当 FPS；P2-3 **未做真机验证**（按用户要求）。剩余 live 成本：append 13–14ms/8k；synth 每次节拍 full colour ~40–50ms（3.06M 顶点 LOD paint 仍 ~22ms）；这些是下一步/后续可继续压缩（append 数据布局、全量色 pass 的并行/GPU、paint 微观等）。

## 正确性 / 测试

- 新增 `test/viewer_live_color_cadence_test.dart`（3 项）：
  1. live pose 两次快速移动：锚点/颜色缓冲冻结、invalid/pending 显式、`fullColor` 不增、active list 不重建；等待节拍 timer → 一次 full pass（`lastFullWrite=display`，12/12 颜色等于最终 C/锚点）、锚点代际+1、invalid/pending 清除；随后同 C pose 流：EMA 锚点继续前进但 full pass 合并到节拍，timer 后一次 full；所有旧/新像素颜色逐位核对。
  2. 延迟期 append：旧颜色逐位不变；新索引用冻结锚点+当前 C；pending/invalid 保持；节拍后 full pass 覆盖新旧全部；`lastIncrementalWrite=2`。
  3. Focus 活跃时 live pose tick：Focus 计数不变、active list 不重建、submitted 仍受预算限制；节拍 full pass 后 highlight 数=全 display Focus 计数。
- 新增 3 项后 **387 tests all pass**（`logs/full-test-387.log`）；analyze clean；P2-1/P1-7/P1-3/颜色/映射任务/回放测试全部通过。
- 兼容性/回退：非交互 camera.update、post 第一人称立即 EMA+full 语义未变；无 chunks fallback 仍走 `_refreshActive`；legacy 12 列 live 仍 `updateLivePose`。

## 归档

`logs/`：`p23_live_real.log`、`p23_live_1m.log`（默认 200ms final）、`p23_live_*_200ms/250ms` 调参日志、`live_color_cadence_test.log`、`full-test-387.log`；基准脚本 `tool/phase2_bench/live_display_bench.dart`；基线 worktree P2-1 `b804612`（临时）与 P2-2 对照日志见 `../p2-2/logs/`。`screenshots/` 无（本步未做真机/模拟器截图）。
