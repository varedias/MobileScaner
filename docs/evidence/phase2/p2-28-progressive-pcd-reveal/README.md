# v0.47 — 大 PCD 事后查看：渐进显示（方案一：渐进预算 + 帧耗时反馈 + 默认流畅上限 + 完整可选）

> 用户反馈：快速出图修复后，大 PCD（10,758,005 源点 / 3,740,417 display 点）在事后查看时，停止转动会突然全量显示导致明显卡顿；希望“逐渐变完整”。用户批准按“方案一”实现。本轮按用户要求**不操作真机**（不做 adb/安装/点击），只做代码、测试、本地构建与审计；真机验证待用户允许后另行进行。

## 1. 审计结论（为什么会突然卡）

旧 post-view 策略（v0.31–v0.46）：
- 手势中 `kViewerInteractionPointLimit = 25,000`；`_enterInteractionMode → _refreshActive()` → `_updateRenderPlan`（interaction budget）。
- 手势结束 `180 ms`（`kViewerInteractionRestoreDelay`）后 `_scheduleInteractionRestore`：`_isInteracting=false; _refreshActive(); notify`。
- `_updateRenderPlanImpl` 在 `postViewMode` 下把 `staticPointLimit` 设为 `_displayPoints.length` → **25,000 → 3,740,417 点单帧切换（约 150×）**。
- `ChunkedPointCloud3D.verticesCount() = submittedPointCount * 6` → 3.74M 点约 **2,240 万顶点/帧**；`paint` 每帧对所有提交点做变换/裁剪/写缓冲，再 `drawVertices`。代码注释里的历史真机（同型号 V2301A Profile）基线：全量 279k 点 38–56 ms/帧；合成 1M 点 312–510 ms/帧 → 3.74M 单帧在数百 ms~秒级，与用户“停手后突然卡顿”一致。
- 额外隐藏成本：`_refreshActive()` 里 `_currentRenderPoints()` 先 `toList()` 复制完整 3.74M 引用（约 30MB 指针数组），手势开始/结束各一次；`_updateRenderPlan()` 全量调度；高度/平面色时恢复还会追加一次全量颜色 pass。picking/测量/选区/Focus 始终用完整 display，数据未丢，卡的是纯渲染提交。

## 2. 方案一实现（已落地）

### 2.1 纯策略：`ProgressiveRevealRamp`（`lib/viewer/progressive_reveal.dart`，无 Flutter 依赖）
- 目标：
  * `targetFor(display, showFull=false) = display <= 25k ? display : min(display, smoothCap)`；默认 `smoothCap = kViewerProgressiveSmoothPointLimit = 300,000`（`--dart-define=PT_PROGRESSIVE_SMOOTH_LIMIT` 可调）。
  * `showFull=true` → 目标 = 全部 display 点。
- 生命周期：
  * `reset(display, showFull)`：首次加载 / reload / 密度变化 / 恢复默认 → 直接停在目标（默认流畅档=300k 上限；完整档=全量），不渐进。
  * `beginRamp(display, showFull, fromBudget)`：手势结束后从 25k（或切换模式时的当前预算）开始；目标更大才 active。
  * `tick(frameWorkMs)`：每 60ms 一档（`kViewerProgressiveRevealIntervalMs`）。
    - 快速增长 ×1.7；软慢 24ms（`kViewerProgressiveSoftFrameMs`）/硬慢 42ms（`kViewerProgressiveHardFrameMs`），frameWork = `FrameTiming.buildDuration + rasterDuration`。
    - 流畅：硬慢立即回退到上一个快速档 `_safeBudget` 并停住；软慢先保持 1 tick，连续 2 tick 则回退/停住；目标档那一帧也会验证（硬慢回退/软慢两次回退）；在基准 25k 仍慢则停在 25k。
    - 完整：慢帧只降到 ×1.25 增长，**永不回退**，持续爬到全量（用户主动选择，接受最后可能卡顿）；快帧 ×1.7。
    - 无耗时样本（null/0）按快帧处理；控制器在反馈开启时会先等最多 2 tick（≈120ms）采样再兜底增长（`kViewerProgressiveMaxNoSampleHold`），避免 FrameTiming 异步延迟时盲速连涨。
  * `cancelRamp()`：新手势开始 / 数据变化，保留当前预算但停止增长。
- 仅渲染提交预算；display 点、picking、选区、测量、Focus、概览“显示”数都不变。

### 2.2 控制器接线（`lib/viewer/point_cloud_viewer.dart`）
- 新增 `PointCloudViewerController(..., int progressiveSmoothPointLimit = kViewerProgressiveSmoothPointLimit, bool progressiveFrameFeedback = true)`（测试注入/关闭反馈用）。
- `_postStaticLimit`：post-view 的 `staticPointLimit` 当前取 `_postRevealRamp.budget`（clamp 1..display）；`_activeRenderBudget` 同步；`_renderScheduler` 沿用 P2.7 sticky world-cell 配额 + `samplingOrder` 前缀：预算增长时旧点保留、只追加新点（不洗牌）；到全量预算时 `candidates <= limit` 走原全量快路径（可见点全部提交）。
- `_syncPostRevealWithDisplay()`：`_updateRenderPlanImpl` 开头检测 display 点数变化 → 停止计时器、`reset` 到当前目标（数据加载/密度切换自动立即到流畅上限/完整全量）；reload 若点数不变则保持状态。
- 手势：`_enterInteractionMode` → 取消 ramp/计时器，25k 交互预算；`_scheduleInteractionRestore` 180ms 后 → `_beginPostRevealAfterGesture()`（25k 起）→ 渲染计划 → 启动 60ms 周期计时器。`_onCameraChanged` 仍只更新 plan；计时器只在 `_onProgressiveRevealTick` 中 `_updateRenderPlan() + _safeNotify(scene:true)`（**不**跑 `_refreshActive`/颜色 pass/全量拷贝）。
- `FrameTiming`：`SchedulerBinding.instance.addTimingsCallback(_onRevealFrameTimings)`（仅在 ramp 活跃时注册，结束/手势/数据变化/销毁时移除）；取每批最大 `build+raster` 存 `_lastFrameWorkMs`。`kDebugMode` 下输出 `[viewer-reveal] start/ budget=... target=... frameMs=... active=... backedOff=...`。
- 模式切换 `setPostRevealFull(bool)`：流畅→完整从当前预算继续渐进（不瞬跳）；完整→流畅若当前预算 > 流畅目标则立即回上限；手势中切换仅记标记，松手后按新目标执行。
- `restoreDefaults`：恢复流畅 + 默认密度 + 目标重置；`clear`/`setPostViewMode`/`dispose` 清理计时器与状态。
- 低风险优化（方案一第 5 点）：
  * `_refreshActive({rebuildActiveList})`：post-view chunk 路径可用时，手势开始/结束跳过 `_currentRenderPoints()` 的 3.74M `toList()` + 降采样拷贝（chunk 路径只用 `_basePoints` + plan；fallback 流程仍照旧）。
  * ramp 每档只 `_updateRenderPlan + notify`，不做 colour / active-list 重建；post-view 距离色仍冻结。
  * 保持 `submittedPointCount / visibleChunkPointCount / displayPointCount` 既有语义与调度器测试不变。

### 2.3 UI
- 「显示 → 显示设置」新增区块 **静置显示**（仅 `postViewMode` 显示；实时建图面板不变）：
  * `流畅`（默认，选中；`viewer-reveal-smooth`）：按帧率自适应，上限 300k（可 dart-define 调）。
  * `完整`（`viewer-reveal-full`）：全部点；继续渐进到全量，超大点云最后可能卡顿。
  * `PanelNote`：`松手后逐级加密；流畅按帧率自动控制上限，完整显示全部点（超大点云最后可能卡顿）`。
  * `恢复默认` 同时回到流畅。
- 数据概览：
  * 小图/全量时文案保持 `原始: N · 显示: M`（既有测试不变）。
  * 当 `submittedPointCount < visibleChunkPointCount` 时追加 ` · 渲染: X`（渐变/停在流畅档时实时更新；完整全量且全部可见时后缀消失）。
  * 展开项新增 `模式: 流畅/完整`（key `pcd-viewer-fact-reveal`）；`提交` 仍实时显示 submitted 数。
  * 概览“显示: M”仍是完整 display 点数（不是渲染上限）；测量/选区/Focus 始终用全量数据。

## 3. 验证（本轮未真机）

- **新增测试**
  * `test/viewer/progressive_reveal_test.dart`：**17** 个纯策略用例——目标（小图/流畅上限/完整/自定义 cap/下限保护）、reset/beginRamp/cancel/fromBudget、快帧几何增长至目标再 settle、硬慢立即回退、连续软慢保持→回退、软慢后快帧继续、目标帧硬慢回退、基准档慢帧停止、完整模式慢帧不回退且到全量、快/慢增长差、默认常量来源。全过。
  * `test/files/pcd_measure_test.dart` 新增控制器/页面测试：29,791 点云注入流畅 cap=26,000（`progressiveFrameFeedback:false` 使帧反馈确定性）：
    - 初始加载停在流畅上限（submitted ≤ 26,000 < visible；`isStaticRenderLodActive` true；概览含 `渲染:`；模式=流畅；提交=26,000）；
    - 手势中 25k；松手 190ms 后 ramp 启动 budget=25,000；第一个 60ms tick → 26,000（仍 active）；下一 tick 采样无慢帧 → settle；提交 >25,000 且 ≤26,000；
    - 切「完整」：从 26,000 继续渐进（active，不瞬跳），下一 tick 到目标 → 提交全部可见点（26,381；display 仍 29,791，frustum 裁剪存在）、`isStaticRenderLodActive` false、概览无 `渲染:`、模式=完整、提交=26,381；
    - 切回「流畅」：立即回到 26,000 上限（active false，提交≤26,000 < visible；后缀恢复；模式=流畅）；display/debugDisplayPoints 始终 29,791（数据未删减）。
  * `test/files/pcd_viewer_page_test.dart` 新增页面测试：打开「显示」→ 存在「静置显示」区块/`viewer-reveal-smooth`/`viewer-reveal-full`/流畅/完整；默认流畅选中、完整未选；点完整 → controller.postRevealFull=true，完整选中/流畅未选，display 仍 8（小图目标=全部）；点回流畅→false；再切完整后点恢复默认→false 且流畅选中；无异常。
- **既有测试**：`pcd_measure_test`（21+1=22）、`pcd_viewer_page_test`、`point_cloud_viewer_widget_test`、`point_cloud_render_scheduler_test` 等全部通过；v0.31 的 29,791 点“静态全量/仅移动降采样/恢复全量”测试在默认 300k 上限下仍通过（29,791 < 300k → 目标是全量；松手后 450ms 内渐进到全量）。
- **命令/结果**（logs/）：
  * `flutter test --no-pub` → **617 tests all passed**（v0.46.1 后 598；+17 策略 +1 controller +1 page = 617）；
  * `flutter analyze --no-pub` → **No issues found!**；
  * `dart format --output=none --set-exit-if-changed lib test tool/phase1_bench tool/phase2_bench` → **150 files, 0 changed**；
  * `flutter build apk --debug --no-pub` → **exit 0，Built app-debug.apk**（本地构建仅编译；**未安装/未运行真机**）。
- **未做 / 真机待验证（如实）**：按用户本轮“不要在真机上操作”，**没有 adb/安装/注入/截图/真机帧耗时数据**；`FrameTiming` 在高负载大图上的实际数值、软/硬阈值是否合适、默认 300k 上限在该机的实际体感都未实测。建议允许真机时：
  * 看 `adb logcat | grep viewer-reveal`：`start budget=25000 target=300000` → 各档 `frameMs/active/backedOff`；流畅应停在某个 `active=false` 的预算；`完整` 应最终到 display 数。
  * 在设备上按日志调参：`--dart-define=PT_PROGRESSIVE_SMOOTH_LIMIT=...` 或在 `viewer_settings.dart` 调 `kViewerProgressiveSoftFrameMs/HardFrameMs/IntervalMs/MaxNoSampleHold`。
  * 若认为首屏 300k 的首次加载本身偏重，可把默认上限调低（如 150k）或后续把首屏也做成渐进（本轮未做，首屏仍立即到目标）。

## 4. 限制与后续可选
- 渐进只影响 post-view 渲染提交；测量/选区/picking/数据全保留。默认流畅是“自适应上限”，不是固定 300k：帧慢会停在更低的快速档；完整模式会到全量，最后几步本身仍可能卡（方案二分层缓存才可能彻底消除；本轮未做）。
- 实际帧耗时取决于相机可见 chunk、点大小、着色、设备 release/debug；阈值需真机校准（代码注释历史基线来自 profile）。本轮未改引擎/着色/painter 结构。
- 渐进顺序是 P2.7 sticky chunk 配额 + `samplingOrder` 前缀：旧点保留、只加新点；覆盖按 chunk 配额增长，不保证全局均匀铺满（交互中的 25k 是均匀 Bresenham；首帧切换到 sticky 顺序有一次轻微选择变化）。未做逐点 alpha 淡入（现有 `_displayRevealMs` 只用于实时追加点），避免 3.74M 透明混合额外成本。
- 首屏/密度切换/恢复默认是立即到目标（不做渐进）；只有手势结束触发 ramp。重载若 display 点数变化会重置到目标；同点数 reload 保持当前 ramp。
- 未真机；未做 release/profile 构建对比；未做 3.74M 完整模式的实际耗时定量；方案二（分块/缓存层）待需要时再评估。

## 5. 关键文件
- `lib/viewer/progressive_reveal.dart`（纯策略）
- `lib/viewer/viewer_settings.dart`（`kViewerProgressiveSmoothPointLimit` 300k、interval/soft/hard/no-sample 常量）
- `lib/viewer/point_cloud_viewer.dart`（控制器：budget/ramp/timer/FrameTiming/模式切换/低风险优化）
- `lib/ui/viewer_settings_page.dart`（静置显示：流畅/完整 + note）
- `lib/ui/library/pcd_viewer_page.dart`（概览 `渲染:` 后缀 + `模式` fact）
- 测试：`test/viewer/progressive_reveal_test.dart`、`test/files/pcd_measure_test.dart`、`test/files/pcd_viewer_page_test.dart`
- 日志：`logs/full-test-617.log`、`analyze.log`、`format-check.log`、`targeted-tests.log`、`apk-debug-build.log`
