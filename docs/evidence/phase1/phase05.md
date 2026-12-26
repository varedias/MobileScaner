# Phase 0.5 报告 — 动态颜色刷新去重 + `CameraDistanceColors` 去临时 List 分配

> 状态：**Phase 0.5 完成并独立验证**；Phase 1 尚未开始（等待确认）。  
> 基线提交：`a581b2b`。本轮改动未涉及 Chunk/Frustum/Painter/手势/UI/数据来源，未改变颜色输出。  
> 环境：Windows 主机、Dart 3.9.2 / Flutter 3.35.6、`flutter test` → **Dart JIT + flutter_tester**。**没有**模拟器/真机 FPS 或 FrameTiming 数据；`paint` 为 `ui.PictureRecorder` 的 headless 录制耗时。  
> 原始日志：`docs/evidence/phase1/phase05/logs/`；基准脚本：`tool/phase1_bench/phase05_bench.dart`（非产品代码，不随 App 构建，也不在默认 `flutter test` 套件中）。

## 1. 改动摘要

### 1.1 去除重复动态颜色刷新

`PointCloudViewerController` 原逻辑中 `_refreshActive()`（1485–1489）已经调用 `_refreshDynamicColors()`，但 11 处调用方在 `_refreshActive()` 之后又显式调用一次；另外 `_applyDefaultCamera()` / `_handoffPoseToOrbit()` 内的 `_camera.update()` 会触发 `_onCameraChanged()` 做一次「旧 active/pivot 状态」的瞬时刷新，随后调用方再刷新一次。

修改（`lib/viewer/point_cloud_viewer.dart`）：

1. 删除 11 处重复的 `_refreshDynamicColors()` 调用：`setFollowEnabled`、`resetDevicePose`、`updateDevicePose`、`activatePostDevicePose`、`updateLivePose`、`setFollowRange`、`setPointWidth`、`setColorMode`、`setDisplayDensity`、`restoreDefaults`、`_handoffPoseToOrbit`。
2. 新增 `_suppressCameraColorRefresh` + `_withCameraColorRefreshSuppressed()`：仅包住内部批处理（`_applyDefaultCamera` 与 `_handoffPoseToOrbit` 内的 `_camera.update`），抑制 `_onCameraChanged` 的瞬时颜色刷新；**Painter 仍由 camera 通知重绘**，调用方在 pivot/bounds/active 一致后统一刷新一次。用户手势（`onScaleUpdate` 的 `_camera.update`）不抑制，保持每次相机变化一次刷新。
3. `_onCameraChanged`：若处于抑制窗口直接返回；否则如旧逻辑刷新一次。
4. 新增诊断计数 `debugDynamicColorRefreshCount`（每次 `_refreshDynamicColors` 实际执行 +1；仅诊断，不参与业务）。
5. 刷新入口现为：`setFocusMode`、`focusAt`、`clearFocus`、`setFocusRadius`、`_refreshActive`（所有数据/模式/密度/跟随/适配/交接触发）、`_onCameraChanged`（用户相机变化）；`rg _refreshDynamicColors` 确认无重复调用。
6. `clear()` 走抑制的 `_applyDefaultCamera` 后不额外刷新（原本显式重置 `_dynamicColorBuffer`/`_cameraDistanceColors` 已保证空状态），测试确认无回归。

效果（计数器）：`updateDevicePose` 每次样本的刷新次数 **2 → 1**（真实/合成 A/B 中 `poseRefreshDelta`：5 个样本 10→5；3 个样本 6→3）。其余路径在新增测试中全部断言为恰好 1 次（或明确的 0 次：非颜色设置）。

### 1.2 `CameraDistanceColors.at()` 去逐点临时 `List<int>`

旧实现（`lib/viewer/viewer_color_pipeline.dart`）：每次 `at(t)` 调 `_rgb(a)`、`_rgb(b)` 各创建一个 `List<int>`（3 个 int）；一次 111,841 点刷新 ≈ 22 万个小 List，1M 显示集（509,544）≈ 100 万个。  
新实现：

- 通道值直接从 const ARGB stop 位提取（`(a >> 16) & 0xFF` 等），**零 List/对象分配**；
- 有限值/clamp 用显式 `if`，段选择用固定 4 段 `if-chain`（替代 `while` + `_stopT` 列表查找）；
- `_lerp` 用显式 `v < 0 / v > 255` 替代 `int.clamp`；
- 保留 `nearArgb/cyanArgb/midArgb/lightMidArgb/farArgb`、`legendArgb`、`_stopT`、`_stopArgb` 与 `CameraDistanceColorMapper`/`FocusColorModulator` 公式不变。

正确性：新增 `Phase 0.5 at() is bit-identical to the legacy _rgb list-based formula`（`test/viewer_color_pipeline_test.dart`）：对 5 个 stop、边界 ±1e-9、越界/NaN/±∞、0..1 共 10,001 个采样，与旧 `_rgb` 公式逐 ARGB 位相等；原有 11 项颜色管线测试全过。A/B 两实现的 1M 调用 checksum `25708624271908764` 完全一致。

## 2. 实测：优化前 / 优化后

### 2.1 测试环境与口径（重要）

- **Dart JIT / flutter_tester / headless**，不是 AOT/profile，更不是手机 FPS。
- 单独进程启动的 `flutter test` 在主机负载波动下同一实现可相差约 **2×**（见 §2.4 原始 before/after 日志）。因此下表用 **同进程 A/B**（`at`）与 **交替运行的 baseline worktree A/B**（控制器路径）作主对比：
  - baseline worktree：`git worktree` 检出 `a581b2b`，仅补 `debugDynamicColorRefreshCount` 计数器（不改变行为；无去重、旧 `at`、旧 `_applyDefaultCamera`/`_onCameraChanged`）；
  - optimized：当前工作树；
  - 两个 worktree 使用同一份 `tool/phase1_bench/phase05_bench.dart`、同一 PCD/轨迹/合成 PCD；交替执行 baseline→optimized，减少主机负载漂移。
- `paint` 为 `ui.PictureRecorder` 录制 `PointCloudScenePainter.paint`（含所有点矩阵变换、typed buffer 写入、`ui.Vertices.raw`/`drawVertices` 录制），**不含 Skia 光栅化/GPU 上传**。
- `PERF` 数字仅用于相对比较；**不代表设备 FPS**。本轮未采集模拟器/真机 FrameTiming；Phase 1 若可采会补充。
- `focusTap` 包含 120k 预算 CPU 拾取 + Focus recount + 一次颜色刷新；Phase 0.5 **未**优化拾取分配（见 §3）。
- 数据规模：真实 `L_20261225_074816_H.pcd` **279,110 原始 / 111,841 display**（超密 0.08 m）；合成 1M 仓库 **1,000,000 原始 / 509,544 display**（`build/phase1_bench/synthetic_1m_warehouse.pcd`）。无 5M+ 数据。

### 2.2 `CameraDistanceColors.at` — 同进程 A/B（1,000,000 次调用）

日志：`logs/after-at-ab3.log`（独立循环；排除每调用间接函数指针开销）。

| 实现 | 5 次 reps（ms） | 中位（ms） | 每百万次 | 输出 checksum |
| --- | --- | --- | --- | --- |
| 旧 `_rgb` list 公式（reference） | 130.1 / 127.9 / 128.0 / 127.7 / 125.4 | **127.9** | ≈128 ns/call | `25708624271908764` |
| 新 `at()`（无临时 List；显式分段/边界） | 105.7 / 102.2 / 103.1 / 102.0 / 99.4 | **102.2** | ≈102 ns/call | `25708624271908764`（same=true） |

**实测加速 1.25×**（另一次早先 A/B：144.8→109.8 ms，1.32×；量级一致）。  
**未达到计划中「≥2×」目标**：去掉 List 分配本身只贡献约 5–7%；当前 `at()` 主要耗时在 5 段插值/浮点除/`.round()`/边界分支与 headless JIT 循环开销，而不是分配。输出逐位一致；未为了速度改用 LUT 或近似插值（那会改变颜色）。

### 2.3 控制器路径 — 交替 baseline vs optimized A/B

真实 279k（2 个交替 cycle；日志 `logs/ab2-*-real.log`）：

| 指标 | baseline（`a581b2b` + 计数） | optimized | 变化 |
| --- | --- | --- | --- |
| 每样本 `updateDevicePose` 刷新次数 | **2.0**（5 样本 10 次） | **1.0**（5 样本 5 次） | −50% 刷新次数 |
| `poseMs`（每次 `updateDevicePose`） | 35.33 / 31.84 ms（中位 33.59） | 19.57 / 18.57 ms（中位 19.07） | **−43%** |
| `perRefreshMs`（单次动态颜色 pass） | 15.20 / 15.12 ms（中位 15.16） | 13.80 / 14.27 ms（中位 14.04） | −7.4% |
| `focusTapMs`（拾取+recount+刷新） | 49.5 / 53.9 ms（中位 51.7） | 46.3 / 47.1 ms（中位 46.7） | −9.7% |
| `paint` orbit / first-person（对照） | 22.09/20.90；20.27/23.28 ms | 24.63/19.92；21.57/19.36 ms | 噪声内（未改） |
| `loadSnapshot`（对照） | 256 / 244 ms | 261 / 259 ms | 噪声内（未改） |
| 选中点数（同目标） | 1241 | 1241 | 相同 |

合成 1M（1 个交替 cycle；日志 `logs/ab2-1-*-1m.log`；受内存/主机波动影响，仅相对参考）：

| 指标 | baseline | optimized | 变化 |
| --- | --- | --- | --- |
| `updateDevicePose` 刷新次数 | **2.0**（3 样本 6 次） | **1.0**（3 样本 3 次） | −50% 刷新次数 |
| `poseMs` | 136.61 ms | 71.22 ms | **−47.9%** |
| `perRefreshMs` | 65.95 ms | 67.47 ms | ≈噪声（−2%/+2%） |
| `focusTapMs` | 189.1 ms | 187.6 ms | ≈不变（拾取主导） |
| `paint` orbit / first-person（对照） | 92.92 / 96.35 ms | 94.75 / 95.98 ms | 噪声内 |
| `loadSnapshot`（对照） | 660 ms | 724 ms | 主机波动（未改） |
| 选中点数 | 1078 | 1078 | 相同 |

### 2.4 计划目标 vs 实际（如实报告，不改口径）

| 计划中的 Phase 0.5 目标 | 实际（JIT/headless；交替 A/B 为公平对比） | 结论 |
| --- | --- | --- |
| `at()` 1M 次 ≥2× | **1.25×**（127.9→102.2 ms；bit-identical）；旧分配仅占约 5–7% | **未达 2×**；但「每点零临时 List」已达成 |
| 单次刷新真实 ≤6.0 ms（基线 7.7；−25%） | 交替 A/B 15.16→14.04 ms（−7.4%）；独立运行中曾出现 6.71 ms（主机快）与 14.0 ms（主机慢） | **未稳定达标**；受主机 JIT 波动约 2×；当前主要成本是逐点距离/颜色数学，不是 List |
| 单次刷新 1M ≤32 ms（基线 42.2） | 交替 A/B 65.95→67.47 ms；独立运行 63.6–65.8 ms（主机慢于 Phase 0 时的 42.2） | **未达标**（当前主机状态整体慢约 1.5×；未调口径） |
| `updateDevicePose` 真实 ≤13 ms *(19.3 基线)* | 交替 A/B 33.59→19.07 ms（**−43%**）；独立运行 8.51 ms（快）/16.07 ms（慢） | **未在慢速主机状态稳定 ≤13 ms**；刷新次数 2→1 与相对改善确定 |
| `focusAt` 真实 ≤30 ms *(35 基线)* | 交替 A/B 51.7→46.7 ms（−10%）；独立运行 27.1 ms（快）/50.3 ms（慢） | **未稳定达标**；瓶颈是 120k 候选拾取的逐点 `Vector3.copy`+`_ProjectedPoint` 分配，未在 P0.5 范围 |
| `paint` / `load` 不劣化 | 交替 A/B 均在噪声范围内；Phase 0.5 未改相关路径 | 通过（对照） |
| 输出颜色逐位一致 | 10,001 采样 reference 对照通过；1M checksum 相同；既有颜色测试通过 | **通过** |
| 全量回归 | `flutter test`: **338 项全过**（329 + 8 新刷新计数 + 1 颜色 reference）；`analyze` clean；`format` 86 文件 0 变更 | **通过** |

**当前剩余热点（实际瓶颈，供 Phase 1/后续参考）**：

1. `_refreshDynamicColors` 每次 pass 仍逐 active 点做 `sqrt(dx²+dy²+dz²)` + `colorFor` → `at`（≈111k/509k 次；当前 JIT 下约 100 ns/点量级 → 11–14 ms / 55–65 ms）；Focus 叠加时更多。
2. `focusAt` / `_findNearestPoint`：最多 120,000 个候选，每个 `vm.Vector3.copy` + `_ProjectedPoint` 分配 + 30px 半径/最近比较；真实 1.2m 球选中 1241 点；合成为 1078 点。预计 Phase 1 解耦后仍保留（Phase 2+ 可做 raw 空间查询/去分配）。
3. 主机 JIT/flutter_tester 受系统负载影响可达 ~2×；上述基线/优化交替 A/B 用于减少该影响；**不可将 headless 录制时间解读为设备 FPS**。
4. Phase 0.5 未触碰：Chunk、Frustum、拾取、Painter、Live `append` 路径、LOD/缓存等（Phase 1+）。

### 2.5 早期（未交替）before/after 日志（保留供审计）

`logs/before-p05_real.log`、`before-p05_1m.log`（本轮最早，未加 warm-up/主机较慢状态）、`logs/after-p05_real.log`、`after-p05_1m.log`（最终 `at` 前的一版；含主机快/慢差异）。这些数字与 §2.3 的交替 A/B 不完全同条件，**报告中以交替 A/B 为主**；原始数字不改写。

## 3. 本轮修改文件

| 类型 | 文件 | 说明 |
| --- | --- | --- |
| 修改 | `lib/viewer/point_cloud_viewer.dart` | 删除 11 处重复刷新；新增抑制窗口 + `_withCameraColorRefreshSuppressed`；`_onCameraChanged` 抑制判断；`debugDynamicColorRefreshCount`；注释。 |
| 修改 | `lib/viewer/viewer_color_pipeline.dart` | `at()` 内联通道提取（去掉 `_rgb` 两处 List 分配）；显式有限/clamp/段选择；`_lerp` 显式边界；输出逐位不变。 |
| 新增（测试） | `test/viewer_dynamic_color_refresh_test.dart` | 8 项：post 激活/pose 更新各 1 次；follow on/off、resetView、resetDevicePose 各 1；用户 camera.update 各 1；pointWidth/color/density/restoreDefaults 各 1；focus toggle/pick/radius/clear 各 1；selection/pivot/非颜色设置 0 或 1；live follow/range/resetView；legacy livePose。 |
| 新增（测试） | `test/viewer_color_pipeline_test.dart`（+1 项） | 旧 `_rgb` 公式 reference 逐位对照（5 stop、边界、10,001 采样、NaN/∞/越界）。 |
| 新增（非产品） | `tool/phase1_bench/phase05_bench.dart`、`synthetic_pcd.dart`、`README.md` | 同进程 `at` A/B；真实/合成控制器基准；合成 1M fixture 生成器；运行说明/口径。 |
| 新增（证据） | `docs/evidence/phase1/phase05.md`、`logs/*` | 本报告与原始日志（含 338 测试日志）。 |

未修改：Painter（`scene_painter.dart`）、`DynamicPointCloud3D`、手势逻辑、颜色值/图例/Focus 公式、Chunk/Frustum（未开始）、UI、原生代码。

## 4. 验证结果

- `dart format lib test tool/phase1_bench` → **86 files (0 changed)**。
- `flutter analyze --no-pub` → **No issues found**（全项目，含 `tool/phase1_bench`）。
- `flutter test --no-pub --reporter compact` → **`00:45 +338: All tests passed!`**（日志 `logs/full-test-338.log`）。
  - 新增刷新计数测试 8 项全过；颜色 reference 逐位一致；既有 329 项全过（含 post/live/选区/Focus/手势/旧地图/版本）。
- 未运行模拟器/真机（Phase 0.5 不改 UI；无设备 FPS/FrameTiming 数据）。未做 Phase 1 的 Chunk/Frustum 指标（尚未实现）。
- `git status` 仅上述文件；已作为一个独立本地 commit 提交（未推送远端；commit hash 见最终汇报）。

## 5. 结论与待确认

**Phase 0.5 已完成**：重复动态颜色刷新已消除（pose update 刷新次数 2→1，真实约 −43% / 合成 1M 约 −48% 的 pose 更新耗时）；`CameraDistanceColors.at()` 不再创建逐点临时 `List<int>`，输出逐位不变（同进程 A/B 1.25×）；338 项测试全过、analyze clean。  
**未达标项已如实报告**：`at()` ≥2×、刷新/pose/focusAt 的绝对毫秒目标在当前慢速 JIT 主机上未稳定达到；剩余热点为逐点距离/颜色数学与 120k 候选拾取分配，而非 List 分配；headless 录制不等于设备 FPS。

请确认：
1. 是否接受 Phase 0.5 结果并进入 **Phase 1**（P1-1 起逐步实现/测试/提交，不一次性实现后续阶段）？
2. Phase 0.5 已作为独立本地 commit 保存；是否现在推送 GitHub，还是等 Phase 1 结束后一起推送？
3. Phase 1 将按你上一条消息补充的约束执行：**Live 锚点默认冻结；新增点用当前锚点；锚点变化需全局失效并一次受控完整刷新；旋转/Chunk 可见性不改锚点；新增 Live 多次追加旧点颜色不变测试**；同时 `visiblePointCount` 仅表示通过点级裁剪的点数、不混用 5 个计数、删除 `renderedPointCount` 前全量检查调用点、分步提交、前一步正确性未过不进下一步。
