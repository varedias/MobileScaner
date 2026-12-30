# PointTrail Phase 2 — 实时建模动态显示优化（PCD 查看器 → live mapping display）

状态：**P2-0 … P2-6 已完成；P2.7（P0 诊断 → P1 稳定选点 → P2 视觉平滑）已实现/测试（P3 相机 pose 插值/更高重绘率待用户体感确认）；v0.27 显示界面整理（蓝线/控制→显示/视野模式）已完成；v0.28 按用户更正恢复实时建模聚焦、全屏停止回右下角；v0.29 新增「快速出 PCD」（录包 8× 后台直出、无建模界面、直接打开 PCD 结果）；v0.30 实现选点（环绕准星磁吸 P0 + 漫游飞行 P1）、两点长度、测量浮窗（其余工具占位，后续添加）；**v0.29-fix**：快速出 PCD 的 8× 真机出现保存 PCD 离散错误点 → 改 **2× 安全档 + 停止前排空尾部**（见 p2-12）；v0.31 实时/事后查看器分离（live 无测量、事后完整静态+冻结颜色、去除适配）；v0.32 事后交互均匀稀疏 + 测量紧凑 HUD/小悬浮窗/选点 FAB/雷达左上/漫游速度可调；v0.33 事后默认不显示轨迹 + 测量自由选区 + 近看 1m；v0.34 选区可多次叠加、选区按钮右中、移除近看 1m、漫游视野可调；v0.35 继续选改为交集缩小、漫游默认速度/转向灵敏度下调；v0.36 G1 五项（角度、面积、OBB/AABB、高度场、截面，内存记录）；v0.37 全屏三视图 + 特征候选；v0.38 主 3D + 局部俯/侧小屏、特征并入 HUD；v0.39 新增 picking 数据层（SurfaceCandidate/GeometricPickResult/PlaneModel，未接入）；v0.40 深度分层 + 局部聚类服务 + collector；v0.41 Auto Surface Snap 推荐/切换；v0.42 表面锁定状态机；v0.43 局部平面几何吸附+精度；v0.44 新旧选点完整集成；v0.45 特征按钮移除 + 快速屏计时/极简；v0.46 快速出图数据丢失根因（开环盲速/3 槽扫描队列溢出/UDP 静默丢包）→ 原生直连 + 扫描队列闭环背压。** 全量测试最终 **617 pass**（v0.47 +19：17 策略 +1 controller +1 page）（v0.46 仅改接线/注释/新增断言，用例数不变），format 148 files；未在手机重新测试（用户要求），需用户真机体感验收。

> **方向调整（用户 19:17 指示）**：不再在真机上测试，重点从独立 PCD 查看器转向**实时建模过程中的动态显示**；先把代码推 GitHub，再继续。已执行：`b804612`（P2-1）时推送到 GitHub `main` + `feature/live-capture-fusion`；后续 P2-2… 也会在收尾前再推一次（见 §6）。**P2-2 起未再跑手机测试**；P2-0/P2-1 的手机数据保留作基线/量级参考；P2-2…P2-5 由自动化测试 + headless live/pick 基准验证。手机端性能结论不冒充；真实设备 FPS 未采。

## 1. 提交序列

| 步骤 | commit | 内容 | 测试 |
|---|---|---|---:|
| P2-0 | `de3b65c` | opt-in perf probe（`PT_PERF_PROBE`）+ vivo V2301A Profile 基线（11 份 PTPERF 日志 / 8 张截图 / 脚本） | 378 |
| P2-1 | `b804612` | 交互（Orbit 拖动）期间延迟全量颜色/锚点刷新：冻结缓冲 + 显式 invalid/pending → 手势结束一次 EMA+full pass | 381 |
| P2-1 push | — | `git push origin HEAD:feature/live-capture-fusion HEAD:main` 成功（`a581b2b..b804612`） | — |
| P2-2 | `2ca8fbd` | Render-only 点预算/LOD：静止 + 交互 + live follow 统一 25k 预算；UI `画质降采样`；数据/显示/选区/Focus/锚点不变；indexed quads 证伪后放弃 | 384 |
| P2-3 | `4012655` | Live 动态显示管线：live pose/颜色节拍（默认 200ms，显式 invalid/pending，定时/同 C settle 一次 full pass）、手势/延迟期 append 安全、pose 路径跳过 active 全拷贝/Focus recount、preview 批量 append、trajectory stat 跳过、append 热循环（Float32List/无闭包/内联色算） | 387 |
| P2-4 | `69901c4` | 零分配 picking/选区投影（scratch Vector3/缓存 pose/near/far/half；同 math/depth 公式）+ legacy oracle parity；debug hooks；headless 同进程 A/B | 389 |
| P2-5 | `d819195` | Live raw source 紧凑 typed 存储（`Float32List`，不再每个 raw 点 Point3D+Vector3）；密度切换按注册顺序重采样 parity；append 少分配/降 RSS | 391 |
| P2-6 | 本提交（docs/evidence/logs/README/push） | 最终验证/证据/README/清理；不改进产品行为 | 391 |

验证快照：`flutter analyze --no-pub` **No issues found**；`dart format --output=none --set-exit-if-changed lib test tool/phase1_bench tool/phase2_bench` **108 files, 0 changed**；`flutter test --no-pub` **391 tests all passed**。日志 `p2-6/logs/`。

## 2. 为什么这样排序（P2-0 手机基线 → P2-1/P2-2/P2-3 证据驱动）

手机 vivo V2301A（Android 16，1260×2800，120Hz mode）Profile probe 基线（详 `p2-0/baseline.md`）：

- **plan 更新不是瓶颈**：0.05–0.11ms。
- **UI isolate build 远大于 raster**：real Orbit 拖动 build p50 15.75 / p95 53.42ms vs raster p50 4.07ms；synth 1M Orbit build p50 28.57 / p90 497ms。
- **瓶颈 1：Orbit 相机移动每帧全量颜色刷新**：real 4 段 swipe 51 帧里 `colors_refresh` 110 次（其中 100 次全量）×~11ms；synth 29 次（17 全量）×~30–60ms。P2-1 用显式 invalid/pending + 手势结束单次 full pass：real 全量 100→4（4 个 adb swipe=4 手势；连续手指拖动为 1），synth 17→4；Frame total avg real 42.93→23.35ms、synth 227.52→103.84ms。
- **瓶颈 2：松手全量恢复 paint**：real 51–56ms（672k vertices）/ synth 358–510ms（3.06M vertices），而手势中 LOD 25k 只 ~15–27ms。P2-2 把 25k 预算应用到**所有帧**（含 live follow）：synth live paint 127.14→21.21ms（headless），submitted 206k–235k→~24k；real 只有前两 tick 33.6k→16.8k（后续可见点本来 <25k）。UI `画质降采样` 显式展示；数据/显示/选区/Focus/锚点仍全 display。
- **瓶颈 3（live 特有）：device-follow 每 pose tick 全量颜色 + `_activePoints` 全拷贝 + Focus recount**：headless live bench P2-2 pose avg real 24.43ms / synth 80.31ms、fullColorΔ 8/8（8 ticks）。P2-3：live C 变化按 200ms 节拍合并锚点/full pass（首动/到期/timer/同 C settle），延迟期保留旧缓冲+显式 invalid/pending；同 C EMA 沉降的 full pass 也合并；pose 路径只 plan+colour（chunk path 不重建 active list、不 recount Focus）；synth pose 80.31→10.37ms、real 24.43→5.31ms；fullColorΔ 8→2；tick avg synth 117.43→45.80ms、real 47.22→28.08ms（P2-3 headless，P2-1 基线分别是 231.38 / 41.87）。
- **瓶颈 4（live 输入管线）**：10Hz tick 最多 4 块 preview 原各自 append/notify；trajectory 每 tick 全读 CSV；首 pose 先 legacy 再 pose 双刷新。P2-3 合并为一次 append+notify、CSV stat 不变则跳过、15 列直接 updateDevicePose。
- **瓶颈 5（交互延迟）**：手机 Focus tap 55ms（pick 41.4ms）、selection 18ms。P2-4 零分配 pick/selection：headless 同进程 legacy→新 real pick 6.19→2.04ms（3.03×）、selection 5.33→2.26ms（2.36×）；synth Orbit pick 15.94→7.53ms（2.12×）、selection 31.08→25.72ms（1.21×，179k 选中）；结果与旧 oracle 逐位一致。
- **瓶颈 6（live 源存储）**：每 tick 8k raw 都创建 Point3D+Vector3 存入 `_sourcePoints`（即使已是重复 voxel）。P2-5 改为 `Float32List` 紧凑源：headless synth append 16.73→11.93ms（P2-1→P2-5）；RSS real 230→209MB、synth 494→401MB；real append 10.5ms 持平（不称改善）；密度切换按注册顺序重采样 parity 测试通过。

## 3. Live 动态显示 headless 基准（最终表；`tool/phase2_bench/live_display_bench.dart`）

模拟 10Hz tick ×8：append 8,000 新 raw 点 + follow 设备位置 +0.5m（`updateDevicePose`）+ 追加轨迹位姿（`setTrajectory`）+ 整场景 `PointCloudScenePainter.paint` 的 PictureRecorder 录制。Dart JIT/flutter_tester，Windows host；**不是手机/设备 FPS**；单次测量、host 噪声较大，保留 avg/max/counters。

| 数据集 | 版本 | submitted / stride | append avg | pose avg | paint avg / max | tick avg / max (ms) | fullColorΔ | RSS MB |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| real 279k | P2-1 `b804612` | 33,635→5,019 / 全1 | 10.54 | 21.66 | 8.70 / 22.33 | 41.87 / 69.54 | 8 | 235 |
| real 279k | P2-2 `2ca8fbd` | 16,818→5,019 / 1–2 | 11.77 | 24.43 | 10.97 / 41.12 | 47.22 / 81.98 | 8 | — |
| real 279k | **P2-5 `d819195`** | 16,818→5,019 / 1–2 | **10.52** | **4.19** | **7.73 / 15.58** | **22.50 / 34.59** | **1** | **209** |
| synth 1M | P2-1 `b804612` | 188,913–235,074 / 全1 | 16.73 | 86.97 | 127.14 / 155.56 | 231.38 / 323.86 | 8 | 523 |
| synth 1M | P2-2 `2ca8fbd` | ~24k / 8–10 | 15.86 | 80.31 | 21.21 / 35.88 | 117.43 / 168.45 | 8 | — |
| synth 1M | **P2-5 `d819195`** | ~24k / 8–10 | **11.93** | 13.14* | **22.71 / 47.76** | **47.83 / 136.01** | **2** | **401** |

`*` synth pose avg P2-3=10.37 / P2-5=13.14 在 timer 触发与 host 噪声内；不声称 P2-5 改善 pose/synth tick avg。real P2-5 tick avg 22.50 vs P2-3 28.08（同受噪声/节拍影响；不全部归因 typed source）。P2-5 的明确收益：synth append 16.73→11.93ms、RSS 降（real -21MB / synth -93MB，headless 进程值，非精确 heap）；append 分配/GC 减少由 `viewer_live_source_storage_test` 正确性覆盖。

调参对照（P2-3 日志）：160ms real pose 5.56/tick 23.57、synth pose 23.13/tick 63.02；200ms（默认）real 6.11/26.76、synth 12.69/49.46；250ms real 0.41/21.43、synth 10.88/53.45（另有噪声）。默认 **200ms**：5Hz 距离色/锚点更新节拍，移动中沿用上一有效色并在 timer/同 C settle 一次全量收敛；数据/显示/选区/Focus/最终锚点一致；`kViewerLiveColorRefreshIntervalMs` 可由 `--dart-define=PT_LIVE_COLOR_INTERVAL_MS` 调整，`kViewerStaticRenderPointLimit`/`kViewerInteractionPointLimit` 由 `PT_STATIC_POINT_LIMIT`/`PT_INTERACTION_POINT_LIMIT` 调整（测试/审计可改）。

## 4. Picking / selection headless A/B（`tool/phase2_bench/pick_selection_bench.dart`）

| 数据集/场景 | display | pick legacy→new avg ms | 加速 | selection legacy→new avg ms | 加速 | parity |
|---|---:|---:|---:|---:|---:|---|
| real 279k / 原点第一人称 | 111,841 | 6.188 → **2.040** | **3.03×** | 5.333 → **2.259** | **2.36×** | 均 true |
| synth 1M / Orbit | 509,544 | 15.943 → **7.530** | **2.12×** | 31.076 → **25.715**（选 179,235） | **1.21×** | 均 true |

新 `viewer_pick_selection_parity_test.dart`（独立 legacy oracle；Orbit 正交/旋转/透视 + 第一人称透视/正交；10 taps/状态；4 多边形+退化；逐点/逐索引一致）。手机 P2-0 的 pick 41ms / selection 18ms 未重新测（用户要求）；预期同向，不把 headless 当手机延迟。

## 5. 正确性不变量（Phase 1/2 全部保留）

- 数据：`sourcePointCount` 只增不减（snapshot + live raw 全部保留，含重复 voxel、NaN/Inf 跳过）；`displayPointCount` 完整密度集；picking/选区/Focus 基于全 display，与 render-only LOD/延迟颜色无关。
- `submittedPointCount` = 可见 chunk ∩ 选区 mask 后按 render budget stride（P2-2 起所有帧 ≤25k）；`visibleChunkPointCount`/`visiblePointCount` 原有定义；UI `画质降采样` / `交互降采样` 显式。
- **P2-1/P2-3 颜色/锚点**：手势中冻结、live 移动中按节拍 coalesce；延迟期间显式 `debugColorsGloballyInvalid=true` / `debugLiveColorRefreshPending=true`；旧缓冲保持；延迟期 append 只写新索引（冻结锚点+当前 C），旧索引逐位不变；到期/手势结束/同 C settle 做**一次全指 display pass**（`debugLastFullColorWriteCount==display`，invalid/pending 清除，锚点 EMA 更新）；数据/显示/选区/Focus 不变；Focus 高亮/计数仍全 display；非交互 camera.update 立即 EMA+full 语义保留；post 第一人称测试全过。
- P2-4 结果与 legacy oracle 逐位相等；P2-5 密度重建逐点 parity（含 snapshot+live 混合、重复 voxel、非有限点、切回超密同序）；只做单次 draw、typed buffer 复用（未改 painter 缓冲策略/indexed）。
- 全量测试 **391**（新增 P2-0 probe 无行为；P2-1 +3、P2-2 +3、P2-3 +3、P2-4 +2、P2-5 +2；另有若干现有断言迁移 LOD 语义）。

## 6. 最终验证 / 平台 / 推送

- 最终 `flutter analyze --no-pub` clean；`dart format --output=none --set-exit-if-changed lib test tool/phase1_bench tool/phase2_bench` 108 files 0 changed；`flutter test --no-pub` **391 pass**（`p2-6/logs/`）。
- 平台：Windows host 的 Flutter/Dart tests + headless 基准已跑；**手机**：仅 P2-0/P2-1 阶段（vivo V2301A Profile probe）跑过，用户随后要求停止真机测试 → P2-2…P2-5 **未在手机/模拟器重跑**；无 FrameTiming/设备 FPS 新采集；iOS/Web/桌面/鸿蒙未运行；**5M+ 未测**。P2-0/P2-1 手机数据只作基线与量级参考，不作为 P2-5 当前版本设备表现。
- GitHub：`origin` `main` 与 `feature/live-capture-fusion` 在 P2-1 后已推至 `b804612`；P2-2…P2-6 在本轮收尾时再推（见最终交付/push 记录）；未 force。

## 7. 已知限制 / 未做候选（如实）

- 实时显示节拍（200ms）：移动中距离色/锚点最多 5Hz 更新；拖动/移动期间颜色沿用上一有效 C，随后一次全量收敛；这是明确的动态显示近似（invalid 标记 + 最终全量一致），不再每 tick 11–44ms 全量颜色。若审计要求每 pose 都即时距离色，需要把全量颜色移出 UI isolate/GPU 或降低采样，本阶段未做。
- 全量颜色 pass 本身仍 ~40–50ms（synth 1M 509k）每 200ms 节拍；`_fullDynamicColorPass` 内联了 colorFor，但逐点 sqrt/色带仍是 CPU 成本；手机/GPU 并行、后台 isolate、着色器/缓冲区复用等未做。
- Append 仍 10.5–11.9ms/8k（headless JIT）；display 仍是 `List<Point3D>`（新 voxel 仍分配一个 Point3D+Vector3）；Chunk 索引/ChunkManager、UI notify/paint 等未 typed 化；5M+ 不承诺。
- Paint（LOD 25k 下）仍 real ~7.7 / synth ~22.7ms 的 headless 录制时间；overlay/`ui.Vertices.raw` 复制/光栅化未进一步优化；没有做 indexed quads（16-bit index 不可行，多 draw 违反单次 draw 约束）。
- 未做：`setPointWidth` O(1)（仍整表重建 Point3D/色表；UI 修改点大小可能卡顿）、静态 height/flat 色表去对象、体素化/Chunk 构建后台 isolate（初始 load/synth ~405ms 体素化 headless/手机 958ms load 基线）、trajectory CSV 增量 tail 读取（只做 stat 跳过）、live legacy 12 列路径节流、后台 isolate 颜色/选区、设备真机 FPS/FrameTiming 复测、5M+。
- Headless 基准 host 噪声大（单次 8 ticks、JIT）；优先看相对趋势 + 计数器 + 测试，不把单个 avg 当 FPS。

## 9. Phase 2.7 — 用户后续反馈“点云一直跳动的出现”（P0 → P1 → P2；P3 待定）

> 用户 20:20 反馈：P2-6 后“确实不会那么卡了”，但点云**一直跳动的出现**；要求先上网调研、不改代码提方案。调研与方案（autoparking 稳定空间降采样、pointcloud-lod 滞回、flutter_scene LodComponent `hysteresis`+`blendRange` dither、Unity LOD cross-fade、VRVis 连续 LOD、Schütz 渐进渲染、Potree/Cesium 节点 SSE、PlotJuggler 位姿插值、Temporal GMMs 等）获用户批准按 P0→P1→P2→(P3) 实施。

| 步骤 | commit | 内容 | 结果/证据 |
|---|---|---|---|
| P0 | `faebcdc` | 只读诊断 helper + headless `live_stability_bench.dart`；不改行为 | 基线：real combined 仍为候选的旧提交留存 **0.644**、pose_only 0.837；synth combined **0.314**、pose_only 0.337；旧点大量换集；newShown 仅 50%/10%。→ 主因是移动相机下每帧全局 ordinal stride 重排 + 硬剔除；append 叠加。`p2-7-p0/` |
| P1 | 本轮提交（见 git log） | **稳定世界单元选点**：chunk 内 hash `samplingOrder`（前缀稳定均匀；displayIndices 保持到达顺序）；explicit `submittedDisplayIndices`；sticky 配额 + base 1 + frontier 10% 份额 + 有效 stride；裁剪顺序 held → 非 frontier 最大配额 → frontier；live culling hold 3 frames | real combined 候选留存 **0.956**、pose_only **1.000**；synth combined **0.941**、pose_only **1.000**；Jaccard real .403→.786 / synth .252→.861；旧点掉 real 71,222→18,159 / synth 129,319→15,114；newShown 50→61% / 10→42%；全量 **397 pass**。`p2-7-p1/` |
| P2 | 同一本轮提交（见 git log） | **live 视觉平滑**：alpha 实验确认 `drawVertices(BlendMode.dst)` 逐点 alpha 可用；新点首次显示 220ms fade-in；移除点 180ms fade-out overlay（同单次 draw、≤4096、显式 `transitionPointCount`、不占 25k 预算/不计 visible）；距离颜色 prev→current 180ms 插值（base buffer 仍是新色）；防抖 settle repaint（连续 tick 不加帧率）；**live-only** | `viewer_live_visual_smoothing_test` 3 项；全量 **400 pass**；analyze clean；format 112 files 0 changed；headless live final：real tick avg 32.82 / paint 16.14（P1 26.68 / 11.03），synth tick avg 51.84 / paint 24.75（P1 47.97 / 19.81）——约 +5ms synth paint 换平滑；无持续额外帧率；稳定性指标不变。`p2-7-p2/` |
| P3 | 未做（待定） | 相机 pose 样本间插值（位置 linear / 朝向 slerp）+ 移动时条件性更高重绘/防抖；需测额外绘制/功耗与真机体感 | 待用户体感：若主要是整云/相机 10Hz 步进而非点出现，再做；本轮不抢跑 |

- P2.7 代码位于：`lib/viewer/chunk_manager.dart`（stablePriority、samplingOrder、generation/appendEpoch）、`point_cloud_render_scheduler.dart`（显式提交列表、sticky 配额、frontier、hold）、`chunked_cloud_figure.dart`（stable 前缀迭代、colorModulator、outgoing overlay）、`point_cloud_viewer.dart`（接线、reveal/fade/颜色过渡/settle、debug getters）、`viewer_settings.dart`（调参常量）。基准：`tool/phase2_bench/live_stability_bench.dart`、`alpha_fade_probe_test.dart`；证据：`p2-7-p0/`、`p2-7-p1/`、`p2-7-p2/`。
- 保持不变量：数据/source/display/base/全 display 颜色缓冲/选区/Focus/锚点完整；picking/选区/Focus 基于全 display；active submitted ≤25k；overlay 显式且不计预算；静态 PCD 浏览无 fade/timer/overlay（Phase 1/2 精确输出保持）；legacy 手建 plan 的 ordinal stride 路径保留（fallback/旧测试）。
- 限制：**无真机/模拟器复测**；headless 单次 JIT 噪声大；P2 增加 ~5ms synth paint 成本；P3 未做；frontier 10% 是“旧云稳定 vs 新点即时”显式取舍（调 `PT_LIVE_FRONTIER_PERMILLE`）；未做 5M+。

## 10. v0.27–v0.28 — 显示界面整理（用户 21:40 反馈 + 22:03 更正；本次）

- **蓝线**：第一人称跟随参考环（`0x6600E5FF` 40 段圆环）在相机水平面内投影为横贯画面中央的蓝/青色细线；`point_cloud_viewer.dart` 已删除 ring 绘制（轴线/轨迹/跟随窗口保留）；controller 两个 ring 测试改为断言 ring 为空。
- **全屏「控制」→「显示」直接替代（用户选 A）**：删除 `live_control_panel.dart`/`LiveActiveControlPanel`/`LiveTerminalControlPanel`/`ControlActions`/`_LiveOverlay.control`；左上角 `live-display-button`（显示）直接打开显示设置 overlay（`live-overlay-display`）；**独立琥珀色停止** `live-stop`（active/starting/stopping；terminal 无）；退出全屏仍独立。全屏不再有跟随位姿/状态/适配/回放速度（窗口 HUD/terminal dock/rail 保留）；回到第一人称仍在左下角（手动 Orbit 后）。
- **视野模式 1m/5m/10m 移除**：删除 `FollowRangeRow`/`_RangeChip`/`followRangeLabel`；`FollowPoseRow` trailing=跟随中/全局；`FollowControls` 仅 follow toggle（窗口 HUD/terminal dock）；内部默认 standard 5m；`ViewerFollowRange`/`setFollowRange` API 保留但无 UI；全屏无跟随行。
- **实时建模聚焦移除**：`ViewerAnalysisBar(showFocus:false)` 用于 live（fullscreen/windowed）；无 focus 控件/状态/文本，跟随中不渲染空 bar，手动 Orbit 后仅 `回到第一人称`；PCD 查看器默认 `showFocus:true` 保留 Focus（原 PCD 测试全过）。
- **测试**：`test/live_mapping_page_test.dart` 旧 v0.19 控制面板、v0.21 全屏回放、v0.23 全屏跟随、v0.24 视野模式、v0.26 live Focus、旧全屏控制面板布局组已替换为 v0.27 新用例（全屏显示直开/独立停止/布局、窗口回放速度、窗口跟随、range 移除、live Focus 移除 + 回到第一人称）；responsive/AppShell/等改为新 UI；最终 **387 tests all pass**（`p2-8-ui/logs/full-test-387.log`，旧废弃 UI 用例移除；此前 400）、analyze clean、format 111 files 0 changed。证据：`p2-8-ui/README.md`、`MD/PCD优化说明.md`。
- **v0.28 用户更正**：① **实时建模 Focus 保留/恢复**——撤销 v0.27 的 `showFocus:false`/移除逻辑，`ViewerAnalysisBar` 恢复对 PCD 与 live 均显示 聚焦/清除/退出/状态；跟随态左下显示聚焦，手动 Orbit 后聚焦 + 回到第一人称；live Focus 恢复用例（全屏/窗口）替换原 v0.27 移除用例。② **全屏停止并保存回到右下角**——独立 `live-stop` 从左上移到右下悬浮（right:10/bottom:10；info rail 展开时移到 rail 左侧；聚焦 bar 右侧预留避让，rect 不相交）；左上仅 显示 + 退出全屏；窗口 HUD 停止仍在左侧面板底部。测试更新后仍 **387 tests all pass**；证据：`p2-9-ui-correction/README.md` + logs。
- **未做/说明**：未跑手机/模拟器（无截图）；全屏不再有跟随/状态/适配/回放速度入口（窗口模式保留）；视野模式固定内部 5m；**live Focus 保留**（PCD 同样保留）；需用户真机确认蓝线消失、显示直达、聚焦恢复、停止在右下可用。

## 11. v0.29 — 「快速出 PCD」：录包一键极速出图、无建模过程、直接出结果（用户 22:14）
> **v0.29-fix（后续更正，用户 23:22 真机反馈）**：v0.29 使用的 **8×** 快速回放导致保存后的 PCD 出现离散错误点（仅快速出 PCD/8×；实时建模与显示层无关）。根因：8× ≈23.6MB/s/≈18,260 包/s（TestData 379.5s/1.13GB = 2.95MB/s/2,282 包/s）超出实时回放链路容量 → UDP 丢包/点云-IMU 错配；且 `finished` 后立即停止会截断尾部积压。修复：`fastReplaySpeed` **8×→2×** + **停止前等待原生遥测稳定排空**（≈300ms，5s 上限）。本节以下 8× 描述为初始记录，当前状态见 [p2-12-fast-replay-outlier-fix](p2-12-fast-replay-outlier-fix/README.md)。

- **用户确认方案 A**：对已录 `.zz` / `.pcap` 文件一键极速出图，后台最高速跑算法，不进入建模界面，完成后直接打开 PCD/结果。
- **入口**：文件 → 录包卡片三点菜单 + 底部信息弹层新增「⚡ 快速出 PCD」（`file-action-fastpcd-<name>` / `archive-sheet-fastpcd`）；点云无；未注入回调时隐藏。
- **后台**：`MappingTaskController.startFastPcd` = `startReplay(path, fast:true)`；同一 native `startMapping → startReplay(speed: 8×) → stopMapping(pcdPath)` → 保存 PCD + 轨迹 sidecar；8× 为 native 上限（`fastReplaySpeed=8.0`，`MappingBridge.startReplay` 限制 `speed<=8`；不改 native）。fast 模式：仅 100ms status 轮询；**无** UI tick/preview/snapshot/轨迹轮询、**跳过** `_viewer.loadSnapshot`；用户 `replaySpeed` 不变；普通回放不受影响；`retryReplay` 保持 fast。
- **无建模界面**：AppShell `task.isFastPcdMode && phase != idle` → 整壳替换 `_FastPcdScreen` 浅色卡片进度屏（title/文件名/进度条/已处理包数/8× 极速 · 耗时/说明/取消）；**不构建** tabs、LiveMappingPage、PointCloudViewer、HUD/info rail/显示/停止/聚焦等 chrome；`PopScope(canPop:false)` 拦系统返回；错误态「快速出 PCD 失败」+ 重试/返回文件；取消 = stopTask（保存已注册部分、不自动打开）→ 回文件页。
- **直接结果**：回放结束自动 finish → 保存 → AppShell 直接 `Navigator.push(PcdViewerPage(filePath, fileName))`；返回后 `task.clearResult()` → 文件 tab（新 PCD 在点云列表）、idle、fast 清除。
- **测试**：+6 → **393 pass**；`p2-10-fast-pcd/README.md` + logs（controller fast 2、file action 1、AppShell flow 3、full 393、format）；analyze clean、format 111 files 0 changed。
- **限制/审计**：未真机/真实 PCAP 验证 8× 丢包/地图质量（可降速/自适应）；取消保留部分 PCD；进度是回放发送包数；实时采集无此模式（仅录包）；未跑原生构建/真机；无截图。

## 12. v0.30 — 选点功能（准星磁吸 P0 + 漫游飞行 P1）+ 两点长度 + 测量浮窗（用户 22:48 讨论 / 随后授权实现）

- **范围**：按用户「选点功能完善 + 先做两点长度 + 浮窗先做，其他工具后续添加；按选点节奏推进」：一次交付 **P0 环绕准星磁吸** 与 **P1 漫游飞行**；仅实现两点长度，角度/面积/体积/截面为禁用占位。
- **P0**：PCD 查看器左下独立「测量」入口（`pcd-viewer-measure`；不进右下四工具簇）；测量模式隐藏 Focus/原工具，右侧 `OverlayPanel` 测量浮窗；画布中心准星 + **全 display** `pickCandidatesAt`（无 120k stride/LOD/Focus/选区过滤；紧半径近深度优先，其余屏幕距离→深度；半径 8/16/26px；候选 `1/N` + 换一个；无候选不静默取远点）；`选点` 同步全 display 精确重算；放大镜（3.2×真实候选）；圆环/连线按真实源点实时投影；Orbit 保留轻点选点（`onTapPosition`）；撤销/清空/删除；进入测量关 Focus/清选区，返回优先退出测量。
- **P1**：`PointCloudViewerController` 新增 6DoF `freeFly` 相机（beginFreeFly / freeFlyLookBy / freeFlyMoveBy / freeFlyResetView / endFreeFly；复用 first-person 投影/拾取；完整保存/恢复原 Orbit/第一人称状态；AABB+1.5m 软边界；entry 复位）。UI：D-pad 前后左右（按住连续/单击 0.09m）、▲升/▼降、精调（0.015m）、复位视角、全画布拖动转向（0.16°/px，pitch±85°）、环绕↔漫游切换；退出/返回/dispose 自动结束 fly。
- **长度**：`lib/measure/measure_geometry.dart`（3D 直线距离 + 水平 + 带符号高差 + 坡度%；`upSource` 轨迹重力优先→源 +Z；NaN/零向量/重复点安全）；浮窗结果 `长度 N · X.XXX m` + 详情 + 草稿预览 + 记录列表；未持久化（会话内）。
- **测试**：+12 → **405 pass**（geometry 5、候选 API 2、widget 5：完整 5.000/2.236 m、无候选、多候选换一个、800×360@1.3、漫游飞行）；既有测试 0 改动；PCD 查看器原 27 项回归全过；analyze clean；format 116 files 0 changed；证据 `p2-11-measure-crosshair/README.md` + logs。
- **未做/限制**：仅长度；未持久化/导出；测量时 Focus 状态不自动恢复；未做平面/边缘/角点吸附、端点拖动；漫游仅触屏 D-pad+拖动（无桌面 WASD）；精调只降速；无真机验证/截图/golden；1M 候选性能未单独基准；快速点选未单独 widget 测试。

## 13. v0.31 — 实时建模查看器 vs 事后结果查看器分离；事后完整静态 + 颜色冻结；去除适配（用户 23:47）

- **分离**：测量/漫游只在事后 `PcdViewerPage`；live 内嵌查看器只保留 Focus/显示/状态等（新增 live 断言无 `pcd-viewer-measure`/`pcd-measure-*`；测量入口本来只在 PcdViewerPage）；live 渲染仍用 25k 稳定选点/动态颜色/fade（不设 postViewMode）。
- **事后 `postViewMode`**（`PointCloudViewerController.setPostViewMode`，仅 PcdViewerPage 启用）：静态非交互时 budget=完整 display 长度，所有**视锥可见**点全提交（无 25k LOD；chunk frustum 剔除仍保留）；交互手势期间仍 25k 预算，松手恢复全量。测试：29,791 display / 26,381 visible；静态 submitted=26,381；交互 ≤25k；松手 26,381。
- **颜色冻结**：post 距离色以首次/切模式参考相机 `_postColorCameraViewer` 冻结；Orbit/缩放/平移/手势恢复不再重算变色；Focus/颜色模式切换仍更新（同一冻结锚点）；高度/单色静态不变；live 动态颜色/节拍/fade 不变。测试：旋转后/交互中/交互后 `debugDynamicColorBuffer` 逐项相等。
- **适配移除**：PCD 查看器工具簇 4→3（`pcd-viewer-fit` 移除：工具/显示/全屏）；live 窗口 rail 只保留显示（`live-rail-fit` 移除）；`resetView` API 保留（测试 `_resetView` 直接调 controller）；PCD 测试 27 项、live 34 项更新后全过。
- **测试**：+1 post-view 测试 → **406 pass**；analyze clean；format 116 files 0 changed；证据 `p2-13-post-view-separation/README.md` + logs。
- **限制**：静态全量在 111k/509k/1M 的真机性能未测；不关闭视锥剔除；颜色冻结锚定首次/切模式相机；resetView API 保留；未真机/无截图。

## 14. v0.32 — 事后交互均匀稀疏；测量紧凑 HUD + 悬浮窗；雷达左上；漫游速度可调（用户 2026-12-27）

- **均匀稀疏**：`PointCloudRenderScheduler.update(uniformInteraction:true)`（仅 postViewMode）：interacting 超预算时用 Bresenham 按候选到达顺序等间距选恰好 limit 个；替换 P2.7 hash 配额；静态仍全量、松手恢复全量、live 不变。测试：scheduler 12 候选/预算 4 → `[10,1,4,7]`；post 26,381 可见 → 交互恰好 25,000、保持到达顺序、松手 26,381。
- **测量紧凑 UI**：进入测量默认无大面板；左上雷达/放大镜（r=38，顶左）；顶部状态胶囊 `第 1 点 · 候选 1/2` + 短提示；右上结果/窗口胶囊（显示 `长度 1 · 5.000 m`）；右下独立 68px 选点 FAB（多候选左侧「换一个」）；小悬浮测量窗（≤270×232，右上，默认隐藏，`measure-window-toggle` 开、`measure-window-close` 收、切换相机自动收），只留长度/吸附/相机/结果 name+value+detail/撤销/清空/退出/记录；删除说明段落、脚注、角度/面积/体积/截面占位；提示缩短（无候选点/两点重合/此处无点/无法进入漫游）。
- **漫游速度**：基准 2.0m/s（0.11m/55ms）；倍率 1×/2×/4×/8×，默认 2×≈4.0m/s（原 1.64）；`measure-fly-speed` 循环，显示 `速度 2×`；精调 0.15×；飞控 left:100 避开左上雷达；复位在选点上方，窗口打开时隐藏；切相机自动收起窗口。
- **测试**：+1 scheduler；measure 6 重写/更新（含 1.3×、速度档 2×→4×→8×→1×、长按/精调/复位/选点）；全量 **407 pass**、analyze clean、format 116；证据 `p2-14-uniform-thinning-compact-measure/`。
- **限制**：未真机（手势/观感/性能）；均匀=候选顺序等间距非屏幕 tile；live 交互仍 hash；教程模式未做；说明文字已精简。

## 15. v0.33 — 事后查看器默认不出现轨迹；测量自由选区；近看 1m 第一人称跳转（用户 2026-12-27 15:26）

- **事后默认无轨迹**：`PcdViewerPage.initState` → `setShowTrajectory(false)`；概览轨迹事实仅 `hasTrajectory && showTrajectory`；`restoreDefaults` 在 post 模式 showTrajectory=false；侧车/数据/第一人称仍加载；`显示 → 轨迹` 可开/关；重载保持；手动开启后重载跟随。PCD viewer 27 项测试更新全过（原默认显示改为默认隐藏 + 打开验证；轨迹开关重写；恢复默认/重载/12/15 列侧车适配）。
- **测量自由选区**：`measure-region` 左下胶囊（`选区`/`清除选区`）；进入原有 viewer 自由绘制（HUD/十字/雷达/选点/飞控隐藏，仅 `绘制选区`+`取消`）；闭合圈完成 → 选区 mask 生效、短提示 `已选 N 点`；`pickCandidatesAt` 跳过未选中点（`_selectedMask`），圈外 `未对准`/不能选点，区内正常测量；清除恢复全量；取消/退出清理；`_onViewerMessage` 测量中抑制选区/旋转中心长 SnackBar；返回键先取消选区→收窗→退出测量。
- **近看 1m**：`freeFlyJumpNearSources`：候选集合（`pickCandidatesAt(center, snapRadius,12)`）源坐标均值→viewer `(x,z,-y)`；从当前相机方向 1.0m 处、正对中心（pitch ±85°、边界软夹）；自动进入/保持飞控，收窗；`近看 1m`（`measure-jump`）在选点 FAB 上方，飞行 `复位` 再上方，窗口开时隐藏；新姿态成为 `复位` 位，`endFreeFly` 还原原视角；无候选短提示 `无候选点`；飞行中可再跳。
- **测试**：新增 2 项（选区、近看 1m）；PCD 27 更新；measure 共 8；全量 **409 pass**、analyze clean、format 116；证据 `p2-15-measure-region-jump-trajectory-default/`。
- **限制**：未真机（选区手势/大点云耗时/近看舒适度）；1m 为候选集合中心距离；屏幕空间闭合选区；轨迹默认隐藏但数据保留；教程未做。

## 16. v0.34 — 测量选区多次叠加（右中）；移除近看 1m；漫游视野可调（用户 2026-12-27 15:41）

- **多区域选区**：`_selectionPolygons` 列表 + `_selectionAdditive` + `_selectionFilterSuppressed`；`startSelectionMode(additive:true)`（`继续选`）保留原选区并在绘制期间显示全量云；闭合后并入；`cancelSelectionMode` 取消追加保留原选区；`clearSelection`/清除清空；退出清理；`_computeUnionSelectionIndices` 用于密度/重载重投影；测试覆盖 A/B → C 未对准 → 继续选叠加 C → C→A=5.000m → 清除 → 取消保留/退出清理。
- **移除近看 1m**：删除 `measure-jump`/`_jumpNearCrosshair`/`freeFlyJumpNearSources`/近看测试；飞行复位移到左下（left:12,bottom:10）。
- **选区按钮右中**：`measure-region` 右侧垂直居中；无选区 `选区`；已有选区 `继续选` + 下方 `清除`（`measure-region-clear`）；窗口开时让位；800×360 canvas 高 237 布局不重叠（选点 FAB/换一个/复位/顶部胶囊）。
- **漫游视野可调**：`PcdMeasureFovControl`（`视野 65°`，`measure-fov-dec/inc` ±5°，controller 35–85°）；仅漫游显示；进入保存原 FOV 并默认 65°，切回环绕/退出恢复；测试 65→70→75→65、切环绕恢复/控件消失。
- **测试**：measure 7（选区重写、近看删除、FOV 断言）；PCD 27、live 34 全过；全量 **408 pass**、analyze clean、format 116；证据 `p2-16-multi-region-fov/`。
- **限制**：未真机（多选手势/大点云耗时/FOV 观感）；屏幕空间闭合多边形；继续选时显示全量；近看 1m 已移除；教程未做。

## 17. v0.35 — 选区「继续选」改为交集缩小；漫游默认速度/灵敏度下调（用户 2026-12-27 16:56）

- **选区语义修正**：v0.34 并集式继续选在旧选区内再画圈 → 并集=旧选区（看起来没变化）；v0.35 改为 `refine` 交集缩小：`继续选` 保留旧选区显示（移除全量重置/`_selectionFilterSuppressed`），画圈后 `selected = base ∩ hits`；空交集保留原选区 + 短提示 `未选中新点`；取消保留原选区；清除/退出清空；`_computeIntersectionSelectionIndices` 用于密度/重载重投影；测试：A/B → 窄圈只剩 A（2→1、B 排除、A 可选）→ 空交集保留 → 清除/取消保留/退出。
- **漫游灵敏度**：默认 **1×≈2.0m/s**（原 2×≈4.0）；预设 **0.5×/1×/2×/4×**（最高 ≈8m/s）；周期 55→**45ms**、步长 0.11→**0.09m**；单次点按 0.22→0.09m；精调 0.15×；转向 0.16→**0.12°/px**；修复 `0.5×` 标签；FOV 不变。飞行测试更新。
- **测试**：measure 7、PCD 27、live 34；全量 **408 pass**、analyze clean、format 116；证据 `p2-17-refine-selection-fly-sensitivity/`。
- **限制**：未真机确认新手感；继续选仅缩小（不支持加选）；屏幕空间闭合多边形；教程未做。

## 18. v0.36 — G1 测量五项：角度 / 面积 / OBB·AABB / 高度场 / 截面（用户审计通过）

- **范围**：用户 17:55 审计确认：五项 G1、高度场方案接受、口径接受、默认 OBB、仅内存记录、UI 接受。
- **算法**：`lib/measure/g1_geometry.dart`（纯 Dart）+ 71 项真值单测：角度 3 点；面积 Newell+投影+PCA 平面度/自交；OBB 2D 凸包+旋转卡壳+1–99% 高度分位+AABB 对照（corners 有序）；高度场水平自动/手动/三点基准、网格默认 8cm、顶部 90%、覆盖 60% 告警、上/下/净方量；截面 X/Y/Z slab 凸包面积宽高。
- **UI**：小窗 5 工具 chips；角度/面积点选+`完成`（底部中央）；体积方法 OBB/高度场、范围（选区/全部）、基准/网格/顶部参数、三点基准选点（选点 FAB→计算 FAB）、`计算`；截面轴/位置 ±5cm/厚度/预览/切片点数/`计算`；overlay 绘制角度、面积填充、OBB 线框、高度场足迹、截面切片+凸包；`measurementSourcePoints` 全 display 源坐标 API（选区 mask 过滤）。
- **测试**：全量 **481 pass**（408+71+2）；analyze clean；format 119 files；证据 `p2-18-g1-angle-area-volume-section/`（含日志）。
- **限制**：仅内存记录/无导出；同步计算未真机/未 1M 基准；截面位置无滑杆；折线/周长、平面吸附、视图预设、房间/墙面/凸包/体素/多法、持久化、教程未做。

## 19. v0.37 — 选点 P1 三视图选点模式 + P2 特征候选（用户审计确认）

- **P1 三视图**：`lib/ui/library/pcd_three_view_picker.dart`；全页覆盖；重力对齐俯/正/侧三正交视图；u/v/h 数组 + fit/transform；参考点抽样显示，命中/候选完整范围；点击候选 22px ≤12、跨视图同点高亮互证、`换一个`/`确认`/`返回`；每视图平移+双指缩放；确认走原 `_addMeasurePoint`；长度/角度/三点基准完成自动关，面积留模式；浮动/小窗入口；系统返回先关。
- **P2 特征候选**：最高/最低、OBB 8 角点、每视图 2D 凸包顶点（抽样≤12k，每视图≤8）；琥珀菱形三视图；`特征` 循环或点菱形；不自动吸附；上限48；未做轮廓角点/3D自动拐角。
- **测试**：P1 消歧（俯视重合 A/B→正视选 B→长度 1.118m 非 1.000m）；P2 最高/最低/OBB1 合成角点坐标与几何一致、确认→3D 完成；全量 **483 pass**、analyze clean、format 120；证据 `p2-19-three-view-picking/`。
- **限制**：未真机/未 500k–1M 打开耗时；三视图仅点选工具/无 3D 预览；OBB 角点为包围盒角、2D 凸包抽样外轮廓；未做轮廓角点/3D自动拐角；记录仅内存；教程未做。

## 20. v0.38 — 选点 UI 重做：主 3D 不变 + 两个局部俯视/侧视小屏；P2 特征并入主界面（用户 19:47）

- **移除**：全屏 `PcdThreeViewPicker`、三视图入口/小窗按钮/返回分支；p2-19 标历史。
- **新增**：`PcdPickAuxViews` 底部中央两小屏（俯视 e1–e2 / 侧视 e1–up，当前候选 ±0.8m 局部；白点/氰环当前候选/橙环其它候选/琥珀特征菱形；IgnorePointer；候选为空隐藏）；`完成`移左列（环绕52/飞行94）；主 3D/HUD/选区/选点 FAB/漫游/FOV 全不变。
- **P2 保留并入**：`pick_features.dart`（最高/最低/OBB8角点/2D凸包，≤48）；HUD 左下 `measure-feature`（特征/回准星）；`换一个`循环特征；`选点`确认特征坐标；撤销/清空/换工具/选区变化清除。
- **测试**：辅助小屏 center/otherCandidates/换一个跟随/主屏不变；特征 最高→最低→回准星→OBB1(=corners[0])→确认→3D 完成；全量 **483 pass**（首次无关 live color cadence flaky，单跑3/3、重跑全量过）、analyze clean、format 121；证据 `p2-20-main-aux-pick-views/`。
- **限制**：未真机/未大点云局部扫描耗时；小屏固定 ±0.8m 无缩放/平移、只读；未做轮廓角点/3D自动拐角；记录仅内存；教程未做。

## 21. v0.39 — 选点第一阶段：新数据结构（纯新增，未接入运行路径）

- **新增**：`lib/picking/`：`SurfaceModel` 接口 + 不可变 `PlaneModel`（显式 point+normal，归一化/有符号距离/投影，无拟合）；`SurfaceCandidate`（`id/kind/rawCandidates/model?/label?/confidence?`，centroid/bounds/radius；成员为现有 `ViewerPickCandidate`）；`GeometricPickResult`（`rawPoint` 包装旧原始点且 position==sourcePosition；`computed` 承载 surfacePoint/planeProjection/edgePoint/cornerPoint/custom，anchor/surfaces/model/residual/confidence/label + `referencedRawCandidates`）；barrel `picking.dart`。
- **不改**：`point_cloud_viewer.dart`/`pcd_viewer_page.dart`/`pick_features.dart`/widgets/measurement；无运行时 import `lib/picking/`。
- **测试**：`test/picking` 33 项；全量 **516 pass**（483+33）；analyze clean、format 129 files。证据：`MD/PCD选点逻辑说明.md` §18。
- **限制**：无聚类/拟合；仅数据模型；未接入确认/UI。

## 22. v0.40 — 选点第二阶段：深度分层 + 局部空间聚类（服务 + collector；未改 HUD/确认）

- **collector**：`PointCloudViewerController.collectPickCandidatesAt`（与 `pickCandidatesAt` 共用 `_collectPickScratch`：全量 display、`_selectedMask`、pose/first-person near..far 裁剪、投影/源坐标）；默认 cap **512**（硬 4096），扫码预算 `maxScanPoints=500000`（超出按 `stride=ceil(n/budget)` 确定性采样，不改 display）；确定性顺序 screenDistance→legacyDepth→displayIndex；**无 12 预截断**。`pickCandidatesAt` 旧排序/半径/cap 24 不变。
- **相机深度**：`CameraDepthAxis`（源米制 `forward·(p−origin)`）；控制器新增 `cameraForwardViewer/cameraForwardSource`（freefly/first-person 实际 pose；orbit 与 `cameraWorldPositionViewer` 同源）；不使用 `ViewerPickCandidate.depth`（NDC）。
- **服务**：`lib/picking/surface_grouping_service.dart`：自适应 `spacing`（3D NN 中位）、`noise`（局部深度平面残差中位）；`gapThreshold=max(2×spacing,3×noise,0.01×|medianDepth|,0.01m)`；层内 3D 聚类半径 `max(2.4×spacing,2.4×noise,0.03m)`；输出稳定 ID `surface-l{层+1}-g{组+1}`；`SurfaceCandidate` 新增 `representativeDepthMeters`（深度中位）+ `geometricQuality`（`SurfaceQuality{score,rms/max spread,depthThickness,planeResidual=null}`，confidence=score）；`DepthLayer`/`SurfaceGroupingStats`（含 checks/elapsed）；`CrosshairSurfaceGrouper` 门面（collector→axis→service）。
- **场景结果**（`test/picking/surface_grouping_service_test.dart` 13）：单平面 1层/1组 support36 score0.888；前后两平面 2/2（2.00/2.40，25/25）；三平面 3/3（2.00/2.35/2.80）；倾斜平面 1/1（深度跨1.811–2.189）；同深度分离 1层/2组（−0.5/+0.5，16/16）；稀疏倾斜 1/1（6点，跨1.790–2.210）；噪声平面 1/1（noise 0.0216 vs clean 0；score 0.823 vs 0.888）；噪声前后两平面 2/2（2.01/2.41）；空/无效 0/0；确定性（重复/打乱 ID+成员一致）；1200→1024 cap（3/3，checks 1.22M）。
- **collector 测试**（`viewer_pick_pool_test.dart` 10）：25 选点保留>12（旧 cap24）；第一人称 behind 点剔除+源坐标；选区 mask（25→15）；cap/scan budget；空区；端到端；1600 点→512 候选（≈4ms standalone）；1500→1024 服务（≈36–93ms standalone；checks≈1.22M）。
- **验证**：全量 **548 pass**；analyze clean；format **138 files**；日志 `p2-21-pick-depth-clustering/`。
- **限制**：未接入页面/确认/HUD；无表面锁定 UI；无平面拟合（kind=unknown/model=null）；1D 深度空档对“倾斜且深度重叠的双面”不保证分离；孤立点可成低质量小组；collector cap 优先近 screenDistance、scan budget 可能漏稀疏点；O(n²) 以 cap 1024 为界；未真机/未 1M 全量扫描基准。

## 23. v0.41 — 第三阶段 Auto Surface Snap：自动表面推荐 + 人工切换

- **服务**：`lib/picking/surface_pick_service.dart`：`SurfacePickConfig`（minSupport 6+5%、minContinuity .5、minClusterQuality .30、fitTolerance .05/minFit .2、权重 depth .40/support .20/continuity .15/cluster .15/fit .10 可用才归一化）；`SurfacePickEvaluation`+`SurfaceRejectionReason`；`SurfacePickOption`（surface/eval/anchor/snapResult）；`SurfacePickState`（autoRecommendedSurfaceId / manualSelectedSurfaceId / isLocked=false / activeSurfaceId / activeIndex / validSurfaceCount / canSwitch / origin / activeOption / snapResult）；`selectNextSurface/selectPreviousSurface/selectSurface/clearManualSelection`；`updateFromController/Candidates/Grouping`；按 displayIndex 重叠对账 manual（≥.5 旧成员保留）；≤1 valid 清 manual。
- **评分**：有效性=深度+支持+连续性+聚类质量+可用拟合质量；frontness=1−(d−min)/max(span,spacing,.01)；score 归一化加权；auto 最高分 tie-break frontness→support→near depth→id。真实场景：前 2.0/后 2.4 → 前；同深度左9/右25 → 右（support）；2 点前噪点→拒；fit .01→fitQ .8。
- **UI**：`_refreshMeasureCandidates` 同步 `SurfacePickService.updateFromController`；HUD `measure-candidate`=`表面 i/N`/`表面 i/N · 手动`；`measure-surface-prev/next`（valid>1），manual 时 `measure-surface-auto`；`measure-cycle` 仅回退原始/P2 特征；overlay 青色表面成员点/表面标签/雷达表面成员（≤56+anchor）；aux `highlightedSurfaceSources` 青环、center=snap、其它面 snap 橙环；`measure-surface-note`=`无可靠表面`（raw fallback 保留）；`选点` 特征优先→表面 fresh recompute→snapResult.position（surfacePoint；有 model 则投影）→原 `_addMeasurePoint`；无可靠→旧 raw fresh；草稿/工具/记录未改；`_pivotTo` 接受表面文本。
- **测试**：service 13（自动前置/同深度支持优先/噪点过滤/空/仅噪点/连续性/质量/拟合/投影/三面切换/单面/动态 ID 重排跟随、消失/单面清 manual、无效清 manual）；widget +3（双面 1.3× 自动→next→prev→自动→后面前面确认→0.600m；单面无切换；无可靠显式提示+raw 回退）；全量 **564 pass**、analyze clean、format 140；证据 `p2-22-auto-surface-snap/`。
- **限制**：未实现正式锁定（isLocked 恒 false）；无平面拟合（model null，snap=anchor）；表面分组在刷新时同步执行（collector 第二遍扫描 + O(n²)），未真机/性能重测；快速点击仍原始点；倾斜且深度重叠双面不保证分离。

## 24. v0.42 — 第四阶段 Auto Surface Snap 表面锁定状态机

- **服务/数据**：`surface_lock.dart`：`CameraRay`；`SurfaceLockConstraint`（源坐标成员快照 + displayIndex token + PCA/Jacobi 最小二乘局部平面 + 质心/patch 半径/RMS + 几何派生 `identityKey`）；`intersectRay` 返回命中或 miss（parallel/behindCamera/outsidePatch）；锁定几何 RMS ≤ .04 m、交点面内距质心 ≤ patchR×1.15+.02 m；结果 `planeProjection`（anchor=最近锁定成员，residual=anchor→交点，model=plane）。`surface_snap_service.dart`：`SurfaceSnapService` 统一门面（内部委托既有 `SurfacePickService` 的 AUTO/options/人工目标）；`SurfaceSnapState`（mode/preview/previewIssue/ErrorMessage/lockedConstraint/lockedSurfaceId/lockedSurfaceLabel/switchTarget…）；`SurfaceSnapMode auto/locked/switching`；`SurfaceLockOutcome`。`surface_pick_service.dart` 语义不变。
- **状态机**：AUTO（推荐/manual；lockSurface → LOCKED；失败留 AUTO+msg）；LOCKED（不自动跳转；准星/相机/飞行用新射线与原平面求交；无命中→仍锁定、preview=null、原因、确认禁用；unlock→AUTO 清 manual；prev/next/select→SWITCH）；SWITCH（旧约束/预览立即清；目标约束+当前射线；成功→LOCKED(new)；失败→保持 SWITCH、preview/snapResult/anchor=null、原因，可重试/再切/解锁；绝不保留旧坐标）。稳定关联：label/切换目标按成员 displayIndex 重叠 ≥50% 匹配 options；`lockedSurfaceId` 几何 key，跨层/ID 重排保持不变；新增更近前表面不跳转（lock 后 label 表面 2/3、旧平面 z=2、2 个可切换目标）。
- **确认/快速点击**：`_confirmMeasurePoint` 表面管理态（AUTO 可靠 / LOCKED / SWITCH）fresh update 后仅取 preview.result；无 preview → hint+不添点，移除 raw fresh 分支；`_onMeasureTapAt` 在 feature 或 surface-managed 时转调 `_confirmMeasurePoint`（与选点同路径）；P2 特征确认与 AUTO 无可靠表面旧稀疏 raw 回退保留（显式例外）。`PcdMeasureConfirmFab.enabled` 禁用灰态。
- **UI**：`measure-lock`（AUTO`锁定` / LOCKED·SWITCH`解锁`）；HUD `已锁定 · 表面 i/N`、`切换失败 · 表面 j/N`；原因 note（出 patch/平行/后方/拟合不足/目标缺失）；无预览隐藏表面 overlay/aux；有效时 aux center=service preview、青环成员、橙环其他面；单表面 `已锁定 · 表面 1/1` 无切换器；AUTO 自动 pill 仅 manual。
- **边界**：进入/退出测量、切工具、改选区、清选区取消、PCD 重载（`_load`）→ reset/失效；相机模式/飞行/清草稿/撤销/删记录/特征切换 → 保留（特征临时覆盖，回准星恢复）；`invalidateLock(reason)` → AUTO+reason。详见证据 `p2-23-surface-lock-state-machine/README.md` §5。
- **测试**：service +12（几何/射线/锁定跨准星与相机/新前候选不跳/有效与失败切换/解锁回自动/单面/失效/reset）；widget +3（手动后表面锁定→quick tap→解锁→0.600 m 确认不绕过；粗糙目标切换失败→无预览+禁选+原因→解锁恢复；有效后表面切换 label/aux 即时更新）；全量 **579 pass**、picking **80**、measure **17**、analyze clean、format 143；证据 `p2-23-surface-lock-state-machine/`。
- **限制**：未真机/性能重测；局部平面假设（曲面/粗糙面可能锁定/切换失败并提示）；轨道 pan 未做屏幕反投影补偿（相机位置+视线穿 pivot；旋转/第一人称/飞行精确）；P2 特征/旧稀疏 raw 回退为显式保留例外；无 RANSAC/通用曲面；边界部分为代码检查+服务单测，未逐一 widget 边界测试。

## 25. v0.43 — 第五阶段 表面约束下的局部平面几何吸附 + 原始点回退

- **几何**：`surface_geometry_snap.dart`：`SurfaceGeometrySnapConfig`（minSupport 4、target 16、local radius max(.16,1.8×spacing)≤.75 扩选、maxFitRms .035、maxPointResidual .085、minInPlaneStd .015、minArea .003、minRaySin .18、minEdgeClearance .008、maxNearestSupport .30、rawFallbackMaxRayDistance .12）；`SurfaceGeometrySnapper.snap` → `SurfaceGeometryAttempt`（`SurfacePlaneSnap`：position/局部 PlaneModel/center/normal/fittingError/maxResidual/supportPointCount/confidence+7 因子/hullArea/edgeClearance/nearestSupportDistance/rayPlaneSin/… 或 failure+detail）；PCA+Jacobi，凸包内+边界净距+最近点距离+夹角门；`SurfaceGeometryFailure` 11 种。
- **结果字段**：`GeometricPickResult` 增 `GeometricSnapType`、`surfaceId`、`snapType`、`fittingError`、`supportPointCount`；LOCKED 几何=`planeSnap`+`kind planeProjection`+局部模型；回退=`lockedRawFallback`+`kind rawPoint`+anchor=原始点；AUTO 仍 `surfacePoint`/auto score。
- **服务**：`SurfaceSnapService._lockedAttempt`：几何优先；失败仅回退当前锁定表面原始点（最近射线、≤.12m）；成功 `snapNotice='原始点回退：<原因>'`、`isRawFallback`；若原始点也不可靠 → preview/snapResult/anchor=null、原因、issue 映射（出支持→outsideLockedPatch；其余新增 4 类）、仍 LOCKED/不切面；SWITCH 仍先过约束 RMS 门，失败不保留旧坐标；lockSurface 要可靠 preview（几何或回退）才锁定。UI：`_surfaceNote` 显示回退 notice；HUD/确认路径沿用 phase 4（confirm 用 preview.position）；AUTO 不变。
- **测试**：geometry 9（稠密/稀疏4/倾斜+斜视+近并行/噪声 σ.01-.02/退化共线+3点/局部 bump 回退/边缘回退+远处明确失败/近并行回退）；accuracy 2（合成 48 配置×12 样本 + 实际 0.26/0.21 两 PCD 各 14 锚点×3 视角；见 `p2-24-surface-geometry-snap/accuracy-report.md`）；widget +1（bump → note 原始点回退，aux=原始点非平面交点，解锁消失）；全量 **591 pass**、picking **91**、measure **18**、analyze clean、format 146；证据 `p2-24-surface-geometry-snap/`。
- **精度结论**：无噪声合成≈0；误差随噪声↑、间距↑、视角变浅（1/sinθ）↑；实际样本参考面自参照：几何中位 1.4–9.0 mm vs 原始最近点 4.8–9.0 mm；sin=.25 时几何 5.3/9.0 mm，0.21 样本几何略差于原始点；不承诺固定毫米精度；参考面 RMS ~9.6–10.3 mm。
- **限制**：仅局部平面（不识别曲面/角点/圆柱/复杂边缘）；实际精度非外部真值；默认阈值/置信度权重启发式；质量门不按置信度/参考误差回退；未真机/性能基准；轨道 pan 射线、P2 特征与 AUTO 旧 raw 回退例外同前。

## 26. v0.44 — 第六阶段 新旧选点系统完整集成与回归

- **统一入口**：`_refreshMeasureCandidates` 单次 `SurfaceSnapService.updateFromController`（一次 `collectPickCandidatesAt` 扫描 → 分组 + raw legacy 列表）；页面零 `pickCandidatesAt`。raw 列表/选中由 `SurfaceSnapState.rawCandidates/rawCandidateIndex` 持有；`换一个`→`selectNextRawCandidate`；同视图 displayIndex 保留、消失重置、显著移动重置到新准星最近候选。`_confirmMeasurePoint` 所有普通状态 force fresh + `revision` 版本守卫（fresh≤prior → 过期提示不提交）→ preview / `isRawFallbackMode` 选中 raw / 表面失败原因 / `无候选点`；无 raw 分支。`_onMeasureTapAt` 始终 `_confirmMeasurePoint`（raw tap 捷径删除）。`_pickMode` 优先级 feature > surfacePreview > surfaceUnavailable > rawFallback > none；`_uiPreview` 修复特征模式泄漏 surface 预览；特征确认不动锁定，回准星恢复。`_invalidateMeasurePicksForReload`（取消 timer、reset surface/feature/aux/features/镜像、清草稿/提示；records 保留）。
- **缓存/性能**：`_ViewSignature`（数据/选区/参数+眼点<0.5mm、视角<0.09°）tiny-motion 直接返回旧 state（revision 不变）；confirm/lock `force:true` 绕过；去重旧第二遍全 display 扫描；90ms debounce；aux/feature 缓存；无 build 期重型计算；AUTO 不做局部拟合。桌面测试 VM 合成 121,225 源点 / display 117,579：强制全量中位 **11.40ms**（max 81.10，n=6）、同视图缓存 **2.92µs**、confirm force 中位 **12.22ms**、相机移动 cache miss 中位 **9.80ms**、LOCKED 几何刷新中位 **11.65ms**（planeSnap/support 9）；pool 512、validOptions 3、raw 12；非真机/未单独基准 aux。
- **测试**：`surface_pick_integration_test.dart` 3（raw 同 pool 排序/cap12、displayIndex 对账/消失重置、可靠表面/锁定禁用 raw、revision 单调/grouping 清 raw）；`pcd_measure_test.dart` +4（旧预览过期 force fresh；raw 快速点击=选点等价；特征优先锁定+锁定保留；可靠表面多工具 角度45.0°/面积0.040m²）；`surface_pick_perf_test.dart` 1；全量 **599 pass**、picking **95**、measure **22**、analyze clean、format **148**；证据 `p2-25-pick-system-integration-regression/`（含新旧对照/调用链/兼容表/性能/精度/旧路径移除结论）。
- **旧直接路径**：生产 `lib/ui`、`lib/picking` 零 `pickCandidatesAt` 调用；旧 API 仅兼容/测试保留（viewer_measure_candidates_test 等直接调用），可后续迁移测试后删除；raw fallback 已由 service 从同一 pool 统一提供；P2 特征为显式几何特征优先级（非普通 raw 旁路）。
- **精度遗留**：同 v0.43（局部平面、参考面自参照、浅视角可劣于原始点、无固定毫米承诺、轨道 pan 射线未反投影、未真机）；性能仅桌面测试 VM。
- **未单独验证**：数据重载 widget 测试（代码路径+invalidateLock 单测）；辅助小屏独立耗时；真机长期稳定性。

## 27. v0.45 — 测量「特征」按钮移除 + 快速出 PCD 4× / 计时修复 / 极简进度屏

- **特征按钮移除**：页面删 `measure-feature`（特征/回准星）及 P2 特征选点模式（`_pickFeatures/_featurePick/_featureCursor`、`_ensurePickFeatures/_applyFeaturePick/_toggleFeaturePick/_cycleFeaturePick/_resetFeatureState`、确认 feature 分支、换一个 feature 循环、aux/overlay features 入参、`_pickMode.feature`）；`_pickMode`=surfacePreview>surfaceUnavailable>rawFallback>none；`pick_features.dart` + aux 可选 `features/activeFeature` API 保留未接线；OBB/体积/其它测量未动。删除 v0.38/v0.44 两个特征模式 widget 测试，新增 v0.45 特征按钮缺席测试（表面/锁定）；measure 22→21。
- **快速出 PCD 4×**：`MappingTaskController.fastReplaySpeed` 2.0→4.0；startFastPcd/startReplay fast 分支、ReplayStatus、retry 均 4×；普通回放 0.5–2× 默认 0.75 不变；注释/文件页说明更新为 4×；**4× 未真机验证**（8× 历史丢包、2× 原保守；无自适应背压）。测试断言更新为 4.0。
- **计时修复**：根因=快速模式只启 `_pollTimer` 无 `_tickTimer`；`AppShell._onTaskChanged` 同相位 early-return 不 setState；`_FastPcdScreen` Stateless 无自计时 → 只有 starting→capturing 那次重建（约 2s）后卡住。修复=`_FastPcdScreen` 改 Stateful + 250ms `Timer.periodic` 只 setState 刷新 `已用时 mm:ss`（dispose 取消）；`_onTaskChanged` 快速模式 capturing/stopping 同相位也 setState（poll 100ms 更新进度条）。新 key `fast-pcd-elapsed`；测试 fake clock +5s→`已用时 00:05`、+3s→`00:08`。
- **极简快速屏**：仅图标 + `正在建图`（`fast-pcd-title`）+ `请耐心等待…`（`fast-pcd-wait`）+ 进度条（`fast-pcd-progress`）+ `已用时 mm:ss`（`fast-pcd-elapsed`）+ `取消`；stopping 文案 `正在停止…`/indeterminate/取消禁用；完成瞬间 `正在打开结果…` + indeterminate 后自动开结果页；移除文件名（fast-pcd-file）、已处理包数（fast-pcd-stats）、速度 chip、解释段、`_FastDoneRow` 长文案；失败保留 `快速出 PCD 失败`/错误/返回文件/重试。
- **测试**：measure 21、live_mapping 快速组 3（4×/极简/计时）、mapping task 26；全量 **598 pass**、analyze clean、format 148；首次全量遇 `udp_capture_service_test` 存档时序波动（期望 6000 实际 5991），单独重跑与全量重跑均通过（非本次路径）；证据 `p2-26-measure-hud-fast-pcd-polish/`。
- **限制**：4× 未真机验证；计时为墙钟（含 stopping/收尾）；特征模块/aux API 未接线保留；极简屏保留失败/取消；精度遗留同前。

## 28. v0.46 — 快速出图数据丢失：原生直连 + 扫描队列闭环背压（最快且完整）

- **根因**：固定 4×/8× 开环 UDP 回放无反馈；native `SlamPipeline::submit` 扫描队列容量 3（超速 `inputDropped` 丢最旧扫描）；PCAP→Dart（2MB）/Dart→Java（4MB）UDP 内核静默丢包不计入 Dart `droppedPackets`；8× 的稀疏错点来自丢包/缺 IMU；4× 盲速仍可能溢出/丢扫描。2× 是之前真机验证保守档。
- **修复**：fast 模式 `startReplay(direct:true)` → Java `LoopbackPcapReplay.playDirect()` 直接调用 `NativeBridge.ingest(0,payload,len,imu)`（跳过 Dart 采集/80ms reorder/UDP/Java 接收线程）；`ReplayFlowPolicy`：每 32 个传感器包采样 telemetry，`queuedScans>=1` 暂停 ingest，2ms 轮询待队列空（唯一 feeder → 3 槽队列不溢出）；尾部等队列空（2 连续采样/8s 上限；20s stall 报错），`NativeBridge.stop` flush pending + drain pipeline；`fastReplaySpeed` 8.0 仅为 bridge 请求/上报值（直连不限速），普通回放 0.5–2× 走原 UDP。`MappingBridge` replayJson/log 增 `direct/queuedScans/observedScanDrops`；Dart bridge/fake 加 `direct`；fast UI 仍极简/计时正常。
- **验证**：JDK 纯 Java 仿真（`ReplayFlowPolicyTest`，200 扫描、SLAM 45ms/scan≈2.22×、队列 3）：开环 8× 处理 53/200、丢 147 扫描；队列背压直连 200/200、0 丢、2.15×（用满 SLAM 吞吐）；策略断言通过；Loopback+Policy+PcapReader 以最小 stubs `javac` 编译通过（完整 Android 未构建）。Flutter：mapping task 26（fastReplaySpeed=8.0、direct=true；普通直连=false）、live fast 3（8.0+direct）、mapping bridge 11（direct 参数透传）；全量 **598 pass**、analyze clean、format 148；证据 `p2-27-fast-pcd-direct-flow/`。
- **限制**：未真机/未完整 APK；直连绕过 Dart 80ms reorder（依赖 PCAP 时间有序 + native 20ms reorder）；实际速度=SLAM 吞吐（可能<4×）；要更快需提升引擎/降低输入密度；4× 不再保证；仿真非真机吞吐数据；真机验证看日志 `observedScanDrops=0`、native `inputDropped` 不增长、PCD 完整度。

## 29. v0.47 — 大 PCD 事后查看渐进显示（方案一）

- **审计根因**：post-view 手势 25k → 松手 180ms 后 `_isInteracting=false` + `_refreshActive`，`staticPointLimit=_displayPoints.length` → 3.74M 单帧（≈22.4M 顶点；历史基线 279k 38–56ms、1M 312–510ms → 数百 ms~秒）；`_currentRenderPoints().toList()` 3.74M 引用拷贝；高度/平面色恢复追加全量颜色 pass；picking/测量数据未丢（纯渲染预算）。
- **实现**：`ProgressiveRevealRamp` 纯策略（25k 起 ×1.7/60ms；流畅上限 min(display,300k) + FrameTiming 软 24/硬 42ms 闭环：硬慢立即回退安全档、软慢 2 tick 回退、目标帧验证、无样本等 2 tick；完整=渐进到全量、慢帧 ×1.25 不回退）；controller 接 `_postStaticLimit`/`_syncPostRevealWithDisplay`/`setPostRevealFull`/计时器/FrameTiming/`[viewer-reveal]` 日志；post chunk 路径手势开始/结束跳过 `_activePoints` 全量拷贝，ramp 只更新 plan+notify；UI 静置显示 流畅（默认）/完整 + note；概览 LOD 时 `渲染: X`、展开 `模式` fact；恢复默认→流畅；`clear`/`dispose` 清理。
- **验证**：新增 17 纯策略 + 1 controller + 1 page 测试；全量 **617 pass**（原 598 + 19）；analyze clean；format 150；本地 debug APK 构建成功（仅构建，无 adb/真机操作）。
- **限制**：按用户要求**未真机验证**（阈值/300k 默认/体感待日志调参）；完整模式最后仍可能卡（未做方案二分层缓存）；首屏/密度/恢复默认立即到目标（仅手势结束 ramp）；未做逐点 alpha/全局均匀揭示顺序（P2.7 sticky 前缀）；完整模式未量化耗时。

## 41. v0.59 — 漫游自由旋转无角度上限

- **问题**：漫游 `freeFlyLookBy` 的俯仰 clamp(-85°,85°)，且 yaw/pitch 球面姿态在正上/正下有奇点。
- **修复**：姿态改成权威 forward/up 向量；拖动 yaw 绕世界 up、pitch 绕局部 right，Rodrigues 更新并正交归一化；pitch 无限制可越过 ±90°/180°，entry 保存/复位 forward/up；yaw/pitch getter 由 forward 反算兼容旧选点夹具。
- **验证**：measure 漫游新增 200° / -200° 往返（forward.y/up.y 与 Rodrigues 期望一致、回到 entry）；measure 29、locked_region 2、picking 116；全量 665、controller 34、page 28、analyze clean、format 157、debug APK 成功；未真机。详见 [p2-40-free-fly-rotation](p2-40-free-fly-rotation/README.md)。
- **限制**：允许倒置/任意 roll；pitch getter 是 forward 主值，不是累计角度；未真机量化连续高频体感。

## 40. v0.58 — 统一密度上限均匀抽稀、稀疏块完整保留、截面改「记录」

- **反馈与根因**：v0.57 后仍局部缺失；根因是调度器剩余预算仍按各 chunk 原始候选数比例分配，密集块保留更多点、稀疏块也按比例抽稀，原始密度差没有消除。空间顺序只保证“块内怎么取”，未保证“各块取多少”。
- **修复**：post 层级路径做水填充：可见候选超预算时二分最大统一上限 `T` 使 `Σmin(count_i,T)≤limit`；每块 `q_i=min(count_i,T)`，稀疏块（count≤T）100% 保留，密集块统一降到 T，整数零头给密集块 +1（差≤1）；块内仍取层级空间前缀。全量/未超预算原快路径；live 哈希比例不变；数据/量测全量不变。
- **截面按钮**：预览已实时得到，FAB 从「计算」改「记录」（bookmark_add，语义“记录截面结果”），`_recordSection()` 直接保存当前 `_sectionPreview`，不再重扫/重算；无预览提示“截面无点”；体积仍为「计算」。
- **验证**：scheduler 新增稀疏3点+密集100/100点预算53 → 稀疏3全保留、密集各25；3×27预算30每块10；measure 断言截面「记录」/体积「计算」；全量 **665 pass**、picking **116**、scheduler **14**、measure **29**、controller **34**、chunk **14**、page **28**、format 157、debug APK 成功；未真机、未提交/推送。详见 [p2-39-density-cap-section-record](p2-39-density-cap-section-record/README.md)。
- **限制**：T 随可见 chunk 与预算变化；极低预算下物理点数不足；按 2m chunk 统计密度、未做逐点核密度/跨块全局重排；完整模式帧耗时未改。

## 39. v0.57 — 非完整显示整体结构不变、先选工具、边缘分散 HUD

- **用户反馈**：非完整显示局部缺块/局部正常；锁定与精度要放最左；测量应先显示全部工具，选中后只显示相关操作并分散到屏幕四周，不遮挡中央画面。
- **缺块根因与修复**：post 层级顺序的部分层前缀会偏向局部角，且 chunk 配额低于 9 时会缺少整个八分体；v0.56 默认预算降到 150k 放大了问题。`_hierarchicalOrder` 每层按最深坐标位优先位反转并用互补角顺序轮转；scheduler 在 post 层级模式给每个可见非空 chunk 预留 9 点基数（预算够时），其余按比例增长；默认流畅上限恢复 300k，完整仍全量；live 哈希不变。
- **HUD**：锁定/精度移到 x≈10 最左竖栏（雷达下方），切换工具/吸附同栏；精度仅 AUTO；中央状态列限宽，pivot 保留原位；非选点工具不画雷达。
- **流程**：点「测量」先出现五工具选择器，未选前不显示 overlay/FAB/窗口/锁定/精度/选区/参数；选中后只显示对应工具操作；切换工具重开选择器，未选关闭退出，已选关闭返回原工具并保留草稿/窗口开合；不同工具才清空草稿。
- **操作布局**：截面拆成左下“轴/厚度/移动”和“位置/点数/±”两张卡 + 右下计算 FAB；体积拆成“方法/范围/基准”和“网格/顶部/三点进度”两张卡，三点选点时自动右移避开左栏；悬浮窗只保留相机、结果、撤销/清空/退出、记录。
- **验证**：全量 **664 pass**、picking **116**、`pcd_measure_test.dart` **29**、controller **34**、chunk manager **14**、scheduler **13**、page **28**、analyze clean、format 157、本地 debug APK 成功；未真机、未提交/推送。详见 [p2-38-hud-tool-flow-uniform-sparse](p2-38-hud-tool-flow-uniform-sparse/README.md)。
- **限制**：按 chunk 局部包围盒采样；9 点基数依赖预算 ≥9×可见块数；自适应降预算仍可能降低密度；完整模式帧耗时未变；量测算法、跨 chunk 采样与分层缓存未改；未真机量化首帧排序。

## 38. v0.56 — 雷达随准星、HUD 重新布局、可移动截面框、事后 PCD 均匀稀疏

- **雷达**：改用 latest `poolCandidates` 并合并活动锚点；相机监听 90ms 节流刷新，手势中跟准星。新增平移候选变化测试。
- **HUD**：解锁按钮位于雷达右缘与中央状态列之间，旋转中心工具位于中央状态列与右上控件之间，中央列限宽/窄屏图标退化。新增布局几何断言。
- **截面**：全显示点云范围生成可见截面框四角；`measure-section-move` + 全屏手势层支持拖动或点击点云定位，实时移动、按新位置计算面积；原 +/-/厚度/凸包保留。v0.36 回归覆盖移动和计算。
- **均匀稀疏**：post chunk 改用八叉树 BFS 层级采样顺序（每层每个占用子单元一个代表，再细分），静态/手势配额前缀都空间均匀；live 仍哈希；默认流畅 300k→150k；完整仍全量。新增 ChunkManager 层级前缀与 post/live 开关测试。
- **验证**：全量 **658 pass**、picking **116**、`pcd_measure_test.dart` **27**、controller **34**、chunk manager **11**、scheduler **12**、page **28**、analyze clean、format 157、本地 debug APK 成功；**未真机、未提交/推送**。详见 [p2-37-radar-hud-section-uniform](p2-37-radar-hud-section-uniform/README.md)。
- **限制**：雷达 11Hz 节流；截面轴对齐/凸包面积/占单指拖动；层级采样只在 chunk 内且构建成本未量化；完整模式仍全量。

## 37. v0.55 — 准星射线修正、点选旋转中心

- **选点根因**：自由环绕平移只作用于投影矩阵，v0.54 的相机射线仍由旋转+pivot 派生，屏幕中心已移动的平面最终仍指向旧 pivot（初始世界原点/坐标轴交点）；旧缓存签名未包含平移。`cameraRayThroughScreen` 对实际投影矩阵求逆，反投影屏幕中心为真实射线；`SurfaceSnapService` 的选点、分组深度轴和缓存签名统一使用它，锁定选点仍按 region 成员+真实点。
- **旋转中心**：新增 `pivotPickMode/beginPivotPick/cancelPivotPick`；下一次单击由 viewer 优先消费到 `pickPivotAt`，命中最近显示点后更新 pivot，失败保持，取消/加载/选区/归零清除。地图工具 `viewer-pick-pivot` 与测量 HUD `measure-pick-pivot` 入口，仅自由 Orbit，原双击/归零保留。
- **验证**：新增 4 项（正交/透视平移准星射线、锁定区域平移后选点、单击设中心消费宿主 tap、测量 HUD 入口）；全量 **654 pass**、picking **116**、`pcd_measure_test.dart` **25**、controller **33**、widget **10**、analyze clean、format 157、本地 debug APK 成功；**未真机、未提交/推送**。详见 [p2-36-crosshair-ray-pivot-pick](p2-36-crosshair-ray-pivot-pick/README.md)。
- **限制**：旋转中心只选 30px 内显示点；第一人称/free-fly 没有独立 Orbit 中心；无数字坐标输入；未做 1GB 性能专项。

## 36. v0.54 — 多平面切换、锁定后局部真实点吸附、实时建模慢启动渲染

- **用户反馈**：真机测试出现①准星处两个平面只能随机锁定一个；②锁定后准星在平面区域内仍无法选点；③实时建模希望数据慢启动出现。
- **多平面**：测量分组启用 `PlanarPatchSplitter`：簇内主平面 + 余点平面，法向差 ≥18°、两组均 ≥12 点/12% 时拆分（≤4 次递归），平行层不拆；新增 `表面 1/N` 可切换候选。锁定拟合增加“按当前选中表面参考平面过滤局部邻域”，手动选择较小墙面的法向不会被更大邻面替换。
- **点吸附**：锁定后按射线与平面交点查询完整 display 局部支撑球（半径 max(锁定半径, 2×区域格)），过滤 region 成员后取最近真实点；世界近距门加区域格×1.5；候选池为空仍可选到区域远端成员。
- **慢启动**：`LiveStartupRevealRamp` 从 1200 提交点平滑增长到 25k，默认 6s/100ms tick；只限渲染提交，数据/显示/测量全量，首批也淡入；`MappingTaskController` 开启，静态事后 viewer 不受影响。
- **验证**：全量 **650 pass**、picking **115**、`pcd_measure_test.dart` **24**、controller **32**、analyze clean、format 157、本地 debug APK 成功；**未真机、未提交/推送**。
- **限制**：极小第二平面（<12点或<12%）不拆；近似平行不拆；锁定选点需有真实点/局部球查询；慢启动仅首段提交预算，稳态 25k，未做 1GB 手机性能优化。详见 [p2-35-plane-switch-picking-live-ramp](p2-35-plane-switch-picking-live-ramp/README.md)。

## 35. v0.53 — 连通平面区域约束拟合、区域重拟合与连续平面网格

- **范围**：实现上一张难度表中“中等及以下”的部分：连续约束拟合、区域重拟合/统计、平面区域网格化、查看器接入；不做 1 GB 手机实时性能专项优化、逐面深度排序/严格遮挡、任意曲面重建。
- **模型**：从种子出发、在精度带宽内按 `max(显示体素, 分组点距)×1.25` 的二维占用格做 8 邻域连通生长，只保留种子连通分量；再用连通成员迭代重拟合平面。返回成员遮罩/成员数/格数/面积估计/RMS/迭代次数；`SurfacePlanarRegion` 转成升序 display 索引并保存 `inputPointCount`。远处共面但隔空白的点块与带外点不进入区域。
- **接入**：锁定阶段先稳健拟合再建连续区域并替换约束平面/质心，HUD 追加“连续区域 N点/M格（RMS x cm）”；选点只接受 region 成员的候选，再做射线最近真实点吸附。查看器只高亮区域成员并淡化其他点，同时把区域占用格生成半透明双面 `Mesh3D`（只占用格、不填凸包/大孔洞；≤6000 格、≤24000 三角；格长自适应粗化）。显示集变化时页面使旧锁失效。
- **验证**：新增 6 项纯算法 + 1 项查看器（遮罩、64 三角正反绕序、`Mesh3D`、重复提交不重复着色、密度失效）测试，更新 service/widget 断言。全量 **640 pass**、picking **109**、`pcd_measure_test.dart` **23**、analyze clean、本地 debug APK 成功；**未真机、未提交/推送**，用户自行测试。
- **限制**：无逐面/逐像素深度排序，网格与点/线严格互遮未解决；连通/网格同步扫描完整显示集，未做 1 GB 手机性能优化；面积是占用格估计，小孔洞可能被格合并；网格只是拟合平面片，不做曲面重建。详见 [p2-34-connected-planar-region](p2-34-connected-planar-region/README.md)。

## 34. v0.52 — 先选平面，再在平面内选点；移除俯/侧辅助视图

- **用户流程**：AUTO 只选平面（长度/角度/面积禁用直接选点并提示；主画面无吸附圈）；`锁定`/切换只拟合保存约束，不再要求射线命中；锁定后按精度带宽高亮该平面带内全部 display 点、其余点降亮度；之后在当前候选池中过滤平面带，选离射线最近的真实点（`planeMemberSnap`/`rawPoint`），不做平面投影/旧 raw 回退；无点则“准星附近没有选定平面上的点”。
- **隔离**：`setSurfacePlaneIsolation` 扫描完整 display 点、保留带内原色、带外 Focus 同款降亮度（不删点），同平面缓存，解锁/重载/密度清除；高亮为全部共面点而非连通分割。
- **清理**：删除测量页 `PcdPickAuxViews` 两个小视图块、aux 缓存/导入与 `lib/ui/library/pcd_pick_aux_views.dart`。体积高度场三点基准保留原直接选点。
- **验证**：新增 2 项（平面隔离着色；射线未命中仍可选面）；更新 picking 与 widget 流程用例。全量 **633 pass**、picking **109**、analyze clean、format 152、本地 debug APK 成功；**未真机、未提交/推送**，用户自行测试。详见 [p2-33-plane-first-two-stage](p2-33-plane-first-two-stage/README.md)。
- **限制**：高亮不是连通平面分割、平面仍为局部拟合；选点依赖屏幕候选池且有世界近距门；AUTO 分组未改；低/中档可能纳入多层/起伏。

## 33. v0.51 — 测量 HUD 强制精度按钮（高 / 中 / 低）

- **用户确认**：提供“转换精度”按钮；明确选择“测量 HUD 强制精度：高/中/低”，按所选档带宽/门限拟合与标注，不自动升级/降级。
- **交互**：锁定按钮右侧 `精度：高/中/低` pill（key `measure-fit-precision`，默认高），点击 高→中→低→高；仅 AUTO 表面模式显示，锁定/切换隐藏（解锁后换档）；切换清除失败 hint；页面实例内选择跨解锁/`reset()` 保留。
- **实现**：`RobustPlaneFit.fitForQuality` 按档完整 RANSAC/PCA，失败不自动试他档；`SurfaceSnapService.forcedQuality` 传给 `tryFromSurfaceRobust`；页面 `initState` 设强制高。HUD 质量提示、失败诊断、锁定后几何吸附容差都跟随所选档。服务层 `fitGraded` 自动最高档仍保留。
- **验证**：新增 1 项强制档单测；更新 v0.50 widget 用例（7cm 厚地面默认高失败→切中/低→低档成功→按钮隐藏→HUD `拟合质量：低`）；全量 **631 pass**、picking **108**、analyze clean、format 153、本地 debug APK 成功；**未真机、未提交/推送**，用户自行测试。详见 [p2-32-forced-fit-precision](p2-32-forced-fit-precision/README.md)。

## 32. v0.50 — 平面拟合质量分级（高 / 中 / 低）

- **动机**：1 GB 长录包地面在 3 cm/60% 单档下大量失败；点密度足够，问题是局部几何厚尾。用户要求先做质量分级用于自行测试。
- **策略**：高 ±3 cm / ≥60% / RMS≤3 cm；中 ±5 cm / ≥55% / ≤4 cm；低 ±8 cm / ≥55% / ≤5 cm（`kRobustPlaneFitTiers`，可调）。`fitGraded` 始终用 3 cm 核心拟合平面，逐档重分类并返回通过的最高档；旧严格 `fit` 保留。
- **接入**：`tryFromSurfaceRobust`/锁定约束保存质量档、带宽与统计；HUD 在 LOCKED 显示 `拟合质量：中（5cm内 66%，RMS 2.5 cm，…）`；服务 RMS 门改由档位保证，几何吸附按档放宽局部 RMS/最大残差门（高档不变）。失败信息带各档诊断。
- **校准（Python 近似，仅定档）**：1 GB 地面显示点，0.32 m 球高档累计 32.3% / 中 69.8% / 低 88.0%；0.50 m 球 16.8% / 49.2% / 71.1%；8 cm 带 RMS 全 ≤5 cm。
- **验证**：新增 6 项（`fitGraded` 4、几何低档吸附 1、HUD 分级 1）；50/50 或 54/46、16 cm 双层、随机、共线仍全档拒绝；旧 5/9 主导层目标按中档通过，切换失败夹具改为 4×4 8/8。全量 **630 pass**、picking 107、analyze clean、format 153、本地 debug APK 成功；**未真机、未提交/推送**，用户自行测试。详见 [p2-31-plane-fit-grading](p2-31-plane-fit-grading/README.md)。

## 31. v0.49 — 稳健平面锁定（密集点云拟合修复）

- **根因**：16 px/512 候选池限制、分组无法向约束、全量 PCA + 刚性最大残差门，单个坏点/混合平面即可导致密集点云锁定失败。
- **实现**：`lib/picking/robust_plane_fit.dart` 确定性 RANSAC/PCA 内点拟合；`localPickCandidatesAroundSource` 完整 display 局部球查询（.25–.50 m）；生产锁定/切换用 `tryFromSurfaceRobust`，快照只存内点，原组 id 单列关联；失败信息带原因/数值；旧 `tryFromSurface` 仅保留兼容测试。
- **验证**：新增稳健拟合 6 + 局部查询 1；picking 102、全量 **624 pass**、analyze clean、format 153、本地 debug APK 构建成功；旧 bump raw 回退用例改为稳健平面成功；**未真机、未推送**。详见 [p2-30-robust-plane-fit](p2-30-robust-plane-fit/README.md)。

## 30. v0.48 — PCD 漂浮远点修复（公共传感器域回波过滤）

- **根因**：不是快速模式丢包/位姿跳变；原始 LiDAR 远距离/孤立回波被直接送入 SLAM 并保留到 PCD。1.06 GB 录包原始 >40 m 209,320 点、>70 m 7,071 点、最远 99.99 m；旧非快速完整地图 203,081 / 7,009 个；当前快速 10,758,005 点与旧离线 10,758,023 点只差 18 点；旧轨迹相邻有效帧最大位移约 0.16 m。
- **实现**：`native/include/point_filter.h` / `native/src/point_filter.cpp`、`PointFilterConfig(40,70,1m,3)`；在公共 `SlamPipeline::submit(Scan)` 过滤（≤40 m 保留；40–70 m 需同帧 1 m 内至少 3 个其它点；>70 m 删除；保留顺序/强度/时间）；原始录包不改；实时/普通回放/快速 PCD 共用；查看器不改。
- **遥测/UI**：`overRangePoints/unsupportedFarPoints/invalidInputPoints/filteredPoints` + 状态面板“回波过滤”。
- **验证**：原生过滤回归 8/8；`flutter analyze --no-pub` clean；Flutter 全量 **617 pass**（其中 mapping bridge + live 45 项定向通过）；`:app:externalNativeBuildDebug` 双 ABI 成功；证据 [p2-29-range-filter](p2-29-range-filter/README.md)。
- **限制**：阈值启发式；旧 PCD 需重生成；未真机复测；暂未加 UI 设置。详见 [p2-29-range-filter](p2-29-range-filter/README.md)。

## 8. 归档

- `p2-0/`：手机 Profile 基线（`baseline.md`、`logs/`、`screenshots/`、`apk.txt`、`scripts/`）。
- `p2-1/`：交互颜色 deferral 证据（手机 A/B logs、测试、README）。
- `p2-2/`：LOD 证据（headless live A/B、测试、README）。
- `p2-3/`：live 管线的 README + 日志（`p23_live_*`、cadence tests）。
- `p2-4/`：pick/selection parity + A/B（README、日志）。
- `p2-5/`：typed live source（README、日志）。
- `p2-6/`：最终 analyze/format/full-test-391 + live/pick final 日志。
- 脚本：`tool/phase2_bench/{live_display_bench.dart, pick_selection_bench.dart}`；`tool/phase2_bench/README.md`；P2-0/P2-1 手机脚本在 `p2-0/scripts/`。
- 基线 worktree（P2-1 `b804612`、P2-2 前 P2-1；用于对照）最终清理；不提交 build/。
