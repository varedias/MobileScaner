# P2-0 — 手机 Profile 基线（Phase 2，先测后改）

## 1. 设备 / 构建 / 采集方式

- 手机：**vivo V2301A**（型号 `PD2301`，Android 16），`adb` 设备 `10AD6A05GG0013P`。
  - 物理屏幕 1260×2800，density 560；应用横屏 2800×1260。
  - 设备报告刷新率：支持 120 / 144 / 90 / 60 Hz（`dumpsys display` 当前 mode 120Hz）。
- 构建：`flutter build apk --profile --no-pub --android-project-arg=kotlin.incremental=false --dart-define=PT_PERF_PROBE=true`（**Profile/AOT**，非 debug）。
  - `build/app/outputs/flutter-apk/app-profile.apk`：**75,148,196 B**，SHA-256 `CE3F2B3B4A4EF71ED35C0854CB982BBDFB38C37CFD1028EB6CA350C2C8B8B3C9`（见 `apk.txt`）。
  - 安装：`adb install -r`（保留手机原数据；Phase 2 probe 代码基于 Phase 1 `f853321` 产品代码，只增加 opt-in probe，无行为/渲染/指标变化）。
- 探针（`lib/viewer/viewer_perf_probe.dart`，仅 `--dart-define=PT_PERF_PROBE=true` 生效；否则全部 no-op）：
  - `PTPERF_FRAME build=… raster=… total=…`：Flutter `FrameTiming`（ms）；`build` = UI isolate 构建/绘制提交，`raster` = raster 线程（含 GPU 工作的一部分），`total` = vsync 到帧完成。
  - `PTPERF_EVENT name=… us=…`：controller/painter 阶段耗时：`paint`（Dart 填缓冲 + `ui.Vertices.raw` + `drawVertices` 记录）、`colors_refresh`（全 display 颜色层）、`pick_nearest`、`focusAt`、`selection_indices/finish`、`rebuild_density_view`、`rebuild_color_lists`、`density_switch`、`loadSnapshot`、`update_render_plan`、`append_live`。
  - `adb logcat -d -s flutter` 由 Python 直接读取（PowerShell 文本管道会截断长事件行）；日志在 `logs/`。
- 操作：`adb shell input tap/swipe/motionevent` 驱动；截图通过 `screencap -p` + `adb pull`（`screenshots/`）。
- 负载：真实 279k `L_20261225_074816_H.pcd`（279,110 raw / 111,841 display，侧车 pose+重力→原点第一人称）；合成 1M `synthetic_1m_warehouse.pcd`（1,000,000 raw / 509,544 display，无侧车→Orbit）。两者都推到手机 `Android/data/com.pointtrail.flutter/files/ZZ/`；手机无合成图时从「文件→筛选点云→卡片」打开（地图 Tab 当时只识别 `L_*` 真实图）。
- 手势：`input swipe` 是 adb 合成事件，不是手指真实节奏；焦点/选区用 `input tap` / `motionevent`。**没有测双指捏合**（adb `input` 不支持多点触控；本轮不把捏合数据写进结论）。真机由用户实际操作时有轻微差异；请以相对 A/B 为准。

**限制（先声明）**：Profile + probe（每帧一条 `print` 到 logcat，会增加少量 UI 开销；A/B 两边同 probe，相对可比）；单次测量、未做多轮统计显著性；真机已连续使用/温度未知；`total` 受系统调度影响大（偶发 100–900ms 含启动/系统抖动）；**不是 Release 版 FPS 承诺**。`raster` 仅 FrameTiming 的 raster duration；GPU 细分未采。

## 2. 基线数字（Phase 1 产品代码 + probe；单位 ms；手机 vivo V2301A Profile）

### 2.1 真实 279k

| 场景 | 关键计数 / 事件 | 结果 |
|---|---|---|
| 冷加载（loadSnapshot） | 111,841 display / 583 chunks；`rebuild_density_view` 68.28；`rebuild_color_lists` 1.29；`colors_refresh` 10.13（全 111,841） | **loadSnapshot 215.0 ms**；首帧 paint 38.07（Orbit 全量 671,070 vertices）；激活原点第一人称后 paint 50.11（66,256 submitted → 398,802 vertices）；Frame build 43.35 / 53.35（两个大帧），raster 平均 6.33 |
| 原点第一人称 → 轻点 Focus | `focusAt` **55.19**（`pick_nearest` **41.39** + `colors_refresh` 8.44 + recount/其它）；之后 paint 18.08；`聚焦` 模式开启时 `colors_refresh` 25.89 + paint 22.62 | pick 是最大单项；Focus 计数 1,244（全 display） |
| 第一人称单指拖动 → Orbit | 9 帧；`colors_refresh` 19 次 avg 11.24；`paint` 9 次 avg 20.35（p95 55.07；max 55.07，672k vertices = 全量恢复） | Frame **build p50 17.42 / p90 58.20**；total p50 43.98；9/9 build > 8.33，5/9 > 16.67 |
| Orbit 拖动（4 段 swipe） | **51 帧**；`colors_refresh` **110 次 avg 11.08**（p50 11.97 / p95 14.77 / max 18.24）；`paint` 51 次 avg 18.12（p50 15.46 / p95 51.40 / max 56.20）；vertices avg 176,954 / max 672,312；`update_render_plan` avg 0.072 / max 0.431 | Frame **build avg 18.65 / p50 15.75 / p90 20.13 / p95 53.42 / max 58.70**；raster avg 5.91 / p95 13.57；total avg 42.93 / p50 41.93 / p95 67.86；**51/51 build > 8.33，20/51 > 16.67（39.2%），4/51 > 33.33（7.8%）** |
| `回到第一人称`（return） | `colors_refresh` 16.59；`paint` 24.13（398,802 vertices） | build max 25.31；raster max 24.86；total max 63.70 |
| 选区完成（闭合框，选中 2,073 / 111,841） | `selection_indices` 17.32；`selection_finish` **18.01**；plan 0.19；paint 1.54（13,704 vertices） | 选区手势帧 build avg 1.92 / p95 6.90 / max 21.54；total p95 23.32 |
| 密度 标准 0.25 m | `rebuild_density_view` 72.92；`rebuild_color_lists` 0.55；`colors_refresh` 3.33；paint 3.53（76,038 vertices）；display 20,742；chunks 583 | **`density_switch` 86.69 ms** |
| 密度 超密 0.08 m（恢复） | `rebuild_density_view` 117.22；`rebuild_color_lists` 1.00；`colors_refresh` 9.41；paint 17.75；display 111,841 | **`density_switch` 172.32 ms**；Frame total p95 204.25 |

### 2.2 合成 1M（压力验收，无侧车 → 自由 Orbit）

| 场景 | 关键计数 / 事件 | 结果 |
|---|---|---|
| 冷加载 + 首次整图 paint | 509,544 display / 1,048 chunks；`rebuild_density_view` **404.91**；`rebuild_color_lists` 5.92；`colors_refresh` **44.22**（全 509,544）；`paint` **349.20**（**3,057,288 vertices**） | **loadSnapshot 957.57 ms**；Frame build max 350.74；raster max 65.02；total max 914.47 |
| Orbit 拖动（4 段 swipe） | **14 帧**；`colors_refresh` **29 次 avg 29.73 / p50 48.33 / p95 58.51 / max 60.70**；`paint` 14 次 **avg 145.82 / p50 27.59 / p95 509.67 / max 509.67**；vertices avg 977,517 / max 3,057,288；plan avg 0.108 | Frame **build avg 146.67 / p50 28.57 / p90 497.02 / p95 511.20**；raster avg 21.98 / p50 13.53 / p90 55.63；total avg 227.52 / p50 139.90 / p90 553.54；**14/14 build > 16.67；4/14 > 33.33** |
| Focus 轻点 | `focusAt` **84.74**（`pick_nearest` 13.42、`colors_refresh` 63.40）；Focus 模式 colors_refresh avg 56.02（max 63.40）；paint **312.68**（3,057,288 vertices） | Frame build max 314.53；raster max 94.66；total max 463.04 |

（合成 Focus 的 `pick_nearest` 13.42 比真实 41.39 低：合成 display 509k 使 pick stride=5→约 10.2 万候选，真实 111k→约 11.2 万；差异可能含首次/GC/热状态，不能简单按点数推。两者都是 UI 同步阻塞。）

## 3. 证据支持的结论（与最初 P2 假设的差异）

1. **plan 更新确认不是瓶颈**：手机 avg 0.05–0.11ms；Phase 1 的 scheduler 工作无需再“优化”。
2. **UI isolate 的 `build` 远大于 `raster`**：真实 Orbit 拖动 build p50 15.75 vs raster p50 4.07；synthetic build p50 28.57（大帧 511）vs raster p50 13.53。**优先减 UI 侧工作**（颜色层、逐点 paint），而不是先折腾 GPU/后端。
3. **Orbit 旋转期间每个相机更新都做全量颜色刷新**：真实 51 帧里 `colors_refresh` **110 次 × ~11ms**；合成 14 帧里 **29 次 × ~30–60ms**。原因是自由 Orbit 旋转改变真实 eye C → 锚点/全 display 着色随每次 camera listener 重算。这是比预想更大的第一瓶颈，且这些成本部分落在帧构建之外（阻塞事件循环→拉长 total）。
   - 可行优化（不破坏语义）：**手势进行期间冻结锚点/颜色（显式标全局失效，缓冲保持上一有效状态）；手势结束（180ms restore）时对最终 C 做一次 EMA 锚点更新 + 一次受控全量刷新**。即把 110 次全量刷新降为 1 次；颜色在拖动中暂时沿用旧 C，松手后收敛到最终 C。属于 render/交互层近似，须在证据中明确；数据/锚点最终一致性保留。
4. **松手后的“全量恢复”是最大单帧尖峰**：真实 paint 15→**56ms**（672k vertices）；合成 27.6→**510ms**（3.06M vertices）。Phase 1 的 LOD 只在 `isInteracting` 时生效；静止/恢复到全量会卡一下。
   - 需要 **render-only 点预算**（交互期间 + 大云静止时都限制提交；带明确 `submittedStride`/`submittedPointCount`/UI 标签，数据/显示/picking/选区/Focus/锚点不变）；预算需实测调（先在真实 279k 目标 60fps、合成 1M 目标 30fps 量级）。
5. **计划中的 P2-2「索引四边形 4 顶点+6 索引」在实际 API 下不可行（已证伪，不实施）**：`ui.Vertices.raw` 的 `indices` 被编码为 `Uint16List`，最大索引 65,535；真实全量 671k vertices / 合成 3.06M vertices 远超 16-bit；要索引必须拆成多次 `drawVertices`（破坏 Phase 1“单次 draw”约束，并增加提交开销），收益不确定。**改为**：保留 6 顶点/点单次 draw，把 P2-2 名额用于 **LOD/点预算**；额外做低成本 paint 热路径清理（缓存静态 overlay、减少每帧构列表/闭包，测后保留）。
6. **Focus 点选的同步阻塞主要来自 `_findNearestPoint`**：真实 41.39ms（focusAt 55.19）；选区 17.32ms；合成 Focus 颜色 63.4ms（全 509k 重着色）也是大头。P2-4 用零分配屏幕投影（不改变候选/最近点/深度平手规则）与选区同样的无分配路径；Focus 的 63ms 颜色刷新可用后续颜色优化 + 预算外全 display（必须全算，不抽样改语义）——若仍慢，再考虑把全 display Focus 调制/选区投影移到后台 isolate（带请求序号，防竞态）。
7. **加载/密度切换是同步 UI 阻塞**：真实 load 215ms（其中体素化 68ms）；合成 load 958ms（体素化 405ms + chunk/其它 + 首次 paint 349ms）；真实密度 标准 86.7 / 超密 172.3ms。P2-5 先消除冗余（`setPointWidth` 重建全部 Point3D/色表、live pose `_activePoints` 全量拷贝等），再评估体素化/Chunk 构建后台 isolate；不在第一步就重构核心数据管线。
8. **未测**：手机 live 8k/tick 追加、双指缩放、长时热稳定/内存、5M+；这些不在本轮主验收承诺内。真实 279k 是主验收；合成 1M 仅作为压力验收。

## 4. 基于基线的 Phase 2 修订计划（仍每步独立测试/提交，先手机 A/B 再决定保留）

| 步骤 | 内容 | 验收（手机 Profile + 自动化） |
|---|---|---|
| P2-1 | **交互期间延迟颜色/锚点刷新**：`isInteracting` 时 Orbit 相机移动只更新 plan，显式标 `colorsGloballyInvalid`、不推进锚点/不写全 display 缓冲；`_restoreAfterInteraction` 后对最终 C 执行一次锚点 EMA + full pass。Focus/模式/数据等强制刷新保持即时；非交互 `camera.update` 仍按旧策略全量刷新（既有语义测试保留）。 | 真实 Orbit 拖动：`colors_refresh` 110→约 1/手势结束；build/total 下降；拖动结束颜色/锚点与最终 C 一致；旧颜色/锚点/旋转测试更新并补“invalid flag、拖动期间锚点不变、结束时一次 full pass”测试。合成同样。 |
| P2-2 | **Render-only 点预算 / LOD**：`PointCloudRenderPlan` 增加静止预算（默认先 25,000，与交互预算同量级；实测后调）；`submittedStride` 对静止大云也生效；无全量“松手恢复”尖峰；UI trailing 显示 `画质降采样`；`submittedPointCount/Stride` 明确；数据/display/picking/选区/Focus/锚点全 display 不变；颜色 buffer 不重算。 | 真实 Orbit/FP & 合成 1M：提交 ≤预算、build p95 目标（真实 ≤16.7ms、1M ≤33.3ms 量级）；old colours / anchors 不变；picking/选区/Focus 一致；全量测试迁移并新增 LOD 关闭/打开边界（≤预算仍全量）。 |
| P2-3 | **Paint/overlay 热路径**：缓存静态 overlay 几何/列表（axes/trajectory/ring/marker/pivot），减少每帧构建与临时对象；只保留实测有收益的改动（每项 A/B；无收益回退）。不在大云上用多 draw。 | 全可见输出与旧实现逐字节/像素等价；单次 draw、typed buffer 复用；手机 paint 事件下降（目标 ≥5–10%）；若主要是 `Vertices.raw`/raster 则如实报告不再硬凑。 |
| P2-4 | **Picking / 选区加速**：`_findNearestPoint` 与 `_computeSelectionIndices` 用零分配/typed 局部计算 + chunk 空间预筛（只做保守候选剔除，结果与旧全量逐点一致作 oracle）；focusAt 目标 ≤30ms、selection_finish 目标 ≤10ms（真实 279k）；合成同步改善。 | 旧/新 picking 完全一致、选区索引集合一致、Focus 计数一致；边界/budget/stride 测试；手机 A/B。 |
| P2-5 | **加载/密度/点大小/冗余重建**：先做 `setPointWidth` O(1)（不重建 Point3D/色表/Chunk；render 层用 width override）、去掉 live pose `_refreshActive` 的 `_activePoints` 全量拷贝（chunk 路径不需要；fallback 惰性），再评估 `_rebuildDensityView`/Chunk 构建后台 isolate 或 typed-array（若做，带快照交接/竞态测试）；不承诺 5M+。 | 点大小切换/pose 更新/密度/load 手机 A/B；数据/显示/颜色/Focus/选区一致；无 UI 卡死；记录未解瓶颈。 |
| P2-6 | 最终手机 + 模拟器回归、FrameTiming 分表、证据归档、停止。 | 全部测试/analyze/format；真实/合成 A/B 前后表；目标未达如实报告；不进入下一阶段。 |

**工作目标（按基线定的草案，最终报告如实对照）**：

- 真实 279k（手机 Profile，120Hz 设备，目标按 60fps 帧预算）：Orbit 拖动/第一人称切 Orbit：build p95 **≤16.7ms**、build >33ms 帧基本消失；松手/回第一人称不再有 50ms+ 全量尖峰（LOD 后）；Focus tap p95 **≤30ms**；selection_finish **≤10ms**；密度超密切换 **≤100ms**；load 目标 **≤150ms**（若 P2-5 未达则报告实际）。
- 合成 1M（压力）：Orbit 拖动 build p95 **≤33.3ms**、无 300–500ms 级单帧；Focus tap **≤50ms**；load/density 记录实际值（不承诺 5M+）。
- 正确性硬门槛：Phase 1 指标语义/选区/Focus/锚点/旧颜色不变量、单次 draw/typed buffer、全部测试通过；所有 LOD/延迟刷新显式可见，不静默。

## 5. 归档

- `logs/`：`real_load.log`、`real_focus.log`、`real_fp_to_orbit.log`、`real_orbit_drag.log`、`real_return_fp.log`、`real_selection.log`、`real_density_standard.log`、`real_density_ultra.log`、`synthetic_load.log`、`synthetic_orbit_drag.log`、`synthetic_focus.log`（均为从 `adb logcat -s flutter` 直接提取的 `PTPERF_*` 行）。
- `screenshots/`：真实/合成的 Focus、Orbit 拖动、选区、密度等 8 张。
- `apk.txt`：profile probe APK 大小/SHA-256/构建 commit。
- 复现：`tool/phase2_bench` 与 `build/phase2_bench/{phone_reg.py,phone_driver.py,phone_parse.py}`（本轮脚本；最终会归档到证据/工具目录）。
