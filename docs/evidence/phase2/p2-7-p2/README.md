# Phase 2.7 / P2 — Live 视觉平滑：新点淡入 + 移除点淡出 overlay + 距离颜色插值（live-only）

> 在 P1 稳定选点（`../p2-7-p1/`）之后：旧点不再被全局重排，但新点首次出现、少量被裁掉的旧点、以及 200ms 颜色节拍仍可能显得“跳/闪”。P2 用**时间驱动的轻量平滑**（按现有 tick paint 推进 + 一次防抖 settle 重绘；**不增加 30/60fps 渲染循环**）。没有真机验证（按用户之前要求）；需要用户体感确认。

## 可行性小实验：Flutter 逐顶点 alpha 可用（`tool/phase2_bench/alpha_fade_probe_test.dart` + `logs/alpha_fade_probe.log`）

用 `PictureRecorder` + `drawVertices(..., BlendMode.dst, Paint())` 画红色 quad 到白底，读回中心像素（flutter_tester 软件光栅）：

| vertex alpha | 中心像素 (r,g,b) | 结论 |
|---:|---|---|
| 255 | (255, 0, 0) | 不透明红 |
| 128 | (255, 127, 127) | 与白底 50% 混合 → **alpha 生效** |
| 32 | (255, 223, 223) | 12.5% 混合 |
| 0 | (255, 255, 255) | 完全透明 → 白底 |

Flutter SDK 文档也明确 `BlendMode.dst` = 仅使用 vertices colours（paint 忽略），而 vertex alpha 在 canvas 合成时生效。→ 可直接给新点/淡出点写 ARGB alpha；不需要换 painter、不需要拆多 draw、不需要改 blend mode。实验文件留在 tool/phase2_bench（非产品测试）。

## 实现（仅 live preview；静态 PCD 浏览/post 完全不启用）

设置（`lib/viewer/viewer_settings.dart`）：
- `kViewerNewPointFadeInMs = 220`：新点**首次进入提交集**后 220ms alpha 0→1；
- `kViewerPointFadeOutMs = 180`：被移出提交集的旧点在 180ms 内 alpha 1→0（作为短暂 overlay）；
- `kViewerLiveColorTransitionMs = 180`：距离颜色全量 pass 后 prev→current 插值 180ms（200ms cadence 不变）；
- `kViewerVisualSettleDelayMs = 240`：**防抖** trailing settle repaint；`kViewerMaxFadeOutPoints = 4096`：淡出 overlay 上限。

### 1) 新点淡入（alpha 生效；不改 base 颜色缓冲）
- `Float32List _displayRevealMs` aligned display：0 = live 新点尚未显示；1.0 = 已显示（静态 load/density rebuild/首个 live batch）；>1 = 首次被提交时的 `_visualNowMs()`。
- 首个 live batch（`start == 0`）全部立即 revealed（避免开始映射时第一帧空白/整体淡入）；之后 append 的新 display index 为 0。
- `buildFigures` paint 时 `_syncVisualTransitions`：对当前提交列表中 reveal==0 的点记 `now`（**首次出现才淡入**；被预算隐藏若干 tick 的点真正出现时才开始 fade）。
- `ChunkedPointCloud3D` 新增 `colorModulator(index, baseColor)`；controller `_modulateSubmittedColor` 在写顶点色时乘 alpha：`age = now - reveal`，`alpha = age/220`，`(base & 0x00FFFFFF) | (a << 24)`；**不写回 `_dynamicColorBuffer`**（数据/缓冲区指标不变；测试验证颜色缓冲仍完整）。
- 旧点（reveal=1）不经过淡入；静态路径不传 modulator，零额外成本。

### 2) 移除点淡出 overlay（同一单次 draw；显式指标）
- controller 在 paint 时比较**上次提交集**与当前 plan 提交集：被移除的 display index（仍 < display length、未重新提交）进入 `_fadeOutIndices` + `_fadeOutStartMs`，按 `alpha = 1 - age/180` 淡出；最多 4096 个（超出丢弃，最旧先保留/新移除按 prev 顺序）；已经重新提交或过期则移除。
- `ChunkedPointCloud3D` 新增 `outgoingIndices` / `outgoingAlphas`：`verticesCount = (submittedPointCount + outgoingCount) * 6`；稳定分支在主提交列表之后，**同一次 `drawVertices`** 的同一顶点缓冲里写这些点（outgoing alpha × vertex alpha）。
- **指标明确**：
  - `submittedPointCount` / `pointBudget` 只含 active 提交集，**不含**淡出 overlay；overlay 不占 25k 预算；
  - 新 getter `transitionPointCount`（live + dynamic + chunk path 才非 0）= 当前淡出 overlay 数量；上限 4096；
  - overlay 点不计入 `visiblePointCount`（`countVisible:false`），也不进入 `submittedDisplayIndices`/选区/Focus/锚点；
  - 测试：27k→25k + 1k frontier 后，plan submitted 仍 25,000，overlay=1000，`verticesCount=(25000+1000)*6`；90ms 时 alpha≈0.5；>180ms 后 overlay 清空、vertices=25000×6、settle timer 结束。
- 静态/非 live 测试不启用 overlay（避免 Phase 1 精确 vertices 断言/定时器），全部原测试保持。

### 3) 距离颜色插值（200ms anchor cadence 不变）
- `_fullDynamicColorPass` 在覆盖 buffer 前，将**上一有效颜色缓冲**快照到 `_prevColorBuffer`（`_colorValidLength` 记录有效长度；仅 live + distance + prevValid>0 才启用）；`_colorTransitionStartMs = now`。
- `_modulateSubmittedColor`：`t = age/180`，`color = lerp(prevColor, currentColor, t)`（`_lerpArgbWeighted` 整数 0..256 权重；比 double/round 便宜）。**t=0 返回旧色**（与上一帧连续），t≥1 返回当前色。base `_dynamicColorBuffer` 始终是新的全量 pass 结果。
- 只对 active 提交点（≤25k）在写顶点色时插值；**不重写 509k 全量缓冲、不增加全量颜色 pass**；全量 pass 数量/cadence/锚点语义保持 P2-3（fullColorDelta 8 ticks=2）。静态 height/flat 立即切换（无过渡）。

### 4) 防抖 trailing settle：不增加持续帧率
- 没有周期性动画 Timer。每次 paint 的 `_syncVisualTransitions` 若仍有 fade/颜色过渡，就把**一个** trailing settle Timer 重置为 `now + 240ms`；只要 live tick 仍每 ~100ms 来一次 paint，timer 被不断后推，**fade 在正常 10Hz tick paint 上推进，不增加绘制次数**。
- 数据流停止/暂停后 ~240ms 触发**一次** settle repaint（`_sceneNotifier.notifyListeners()`，只重绘场景；不触发宿主 setState），把最后一段 alpha/颜色补到终值；下一次 sync 无动画则取消 timer。
- 新点首帧 alpha=0 到下一 tick 中间值、再过 1–2 tick 到 1；颜色在 180ms 内的 tick 间插值。**没有 30/60fps 渲染循环**；P3 相机插值/更高刷新率仍未做。
- 所有 Timer 在 dispose/reset/重建/离开 live 时取消；`_resetDynamicColorState` 清 smoothing 状态；`_rebuildDensityViewImpl` 把 reveal 重置全 1 并清 prev 提交/overlay/颜色过渡（静态/重建不淡入）。

## 测试（新增 `test/viewer_live_visual_smoothing_test.dart` 3 项；全量 397 → 400）

1. **新点 fade-in**：首 live batch 500 点立即 alpha=255；无 settle timer；追加 20 点 → 首帧新点 alpha<80（~0）、旧点 alpha=255、`transitionPointCount=0`（淡入不用 overlay）、settle timer armed；+120ms → 新点 alpha 60..235（≈139）；+160ms → alpha=255、settle timer 清除。`verticesCount` 不含 overlay。
2. **移除 fade-out overlay**：27k live → 25k；加新 frontier chunk 1k → plan 仍 25,000；paint 后 `transitionPointCount=1000`、figure outgoing 1000、alpha≈1、vertices=(25000+1000)×6、settle armed；90ms → alpha∈(0.2,0.8)（≈0.5）、submitted 仍 25k；+130ms → overlay 0、vertices 25000×6、settle timer 结束。
3. **颜色插值**：500 点 live；移动 C → cadence 一次 full pass（full 计数增加、base buffer 已全为新色）；`debugColorTransitionAgeMs` 早龄时 modulator(idx,new) ≈ lerp(old,new,age/180)（alpha 通道/各通道 ±24；未直接 snap 到新色）；+80ms 仍按 age 插值；+140ms 后返回 newC 精确值、无残留 tint、alpha=255。
- 既有 391+6 P1 测试全部保持；P2 期间调试过的静态定时器问题通过 **live-only** 解决（静态 pcd viewer/widget/chunk metrics 测试无 pending timer）；最终 **400 tests all pass**（`logs/full-test-400.log`），`flutter analyze` clean，`dart format --output=none --set-exit-if-changed lib test tool/phase1_bench tool/phase2_bench` 112 files 0 changed（`logs/`）。

## 性能（headless live display bench；最终 P1+P2；**非设备 FPS**；`logs/live_display_final_*.log`）

| 指标 | real P1 → **P1+P2** | synth P1 → **P1+P2** |
|---|---:|---:|
| tick avg / max (ms) | 26.68 / 56.18 → **32.82 / 70.63** | 47.97 / 132.24 → **51.84 / 132.12** |
| paint avg / max (ms) | 11.03 / 26.48 → **16.14 / 40.45** | 19.81 / 33.47 → **24.75 / 49.27** |
| append avg | 12.07 → 11.46 | 16.13 → 15.97 |
| pose avg | 3.54 → 5.19 | 11.96 → 11.09 |
| submitted / stride | 25k 填满 → 后段 14.9k/11.7k；stride 2…1 | 25k；stride 10…8 |
| settlePaint (ms) | 3.73 | 15.21 |

- P2 成本：每 paint 逐点调制（颜色整数插值/fade alpha）+ 小 overlay（≤4096）+ `_syncVisualTransitions`（复用 `Uint8List` mark，无 25k Set 分配）。headless synth paint 19.81→24.75ms（+~5ms）；real 在多次运行 13.5–16.1ms（噪声大；P1 11.03）。tick avg real 30.9–33.1 vs 26.7 P1；synth 51.8–71.0（一次 pose 23ms 噪声的 67.6 已排除），最终 51.84 vs 47.97。**这是用一点 CPU 换视觉平滑**；相比 P2-1 基线（real 41.87 / synth 231.38 tick avg）仍显著更低；不称“无成本”。
- **没有增加持续绘制帧率**：防抖 settle 只在数据流暂停后画一次；连续 10Hz tick 时 fade/颜色在 tick paint 上推进（tick paint 的 modulate/overlay 成本已计入上表 paint）；headless bench 的 tick 计数不包含 settle；`settlePaint` 仅记录等待 280ms 后的一次收尾（有 overlay/过渡时）。若用户希望更顺滑可后续 P3 做相机插值/条件性 30–60Hz 重绘，再用真机评估功耗/帧时。
- P1 稳定性指标不因 P2 改变（`p2-7-p1/logs/p1_final_stability_default_100.log` 同一默认配置）；P2 不改变提交集/预算/数据。

## 限制 / 未做 / 待用户验证

- **没有设备真机测试**（用户要求停止真机；用户自己在真机使用反馈）。headless 的 paint/时间不代表手机 GPU/光栅/功耗；需用户在手机确认“点云跳动出现”是否明显改善。
- 淡入首帧 alpha=0（新点先不可见，然后 1–2 个 tick 内渐显）；如果用户觉得新点出现太慢：可降低 `kViewerNewPointFadeInMs`（如 150ms）或提高 frontier 份额；如需新点更即时，可调 `PT_LIVE_FRONTIER_PERMILLE`。
- 淡出 overlay **不占 25k 预算**（显式 `transitionPointCount`、上限 4096、同单次 draw）；这是 Phase 1“submitted=figure 写入数”语义的一个明确扩展（active submitted 仍严格 ≤ 预算；overlay 为 transient，不计 visiblePointCount/Focus/选区）。若审计要求总写入数严格 ≤ 预算，需要改为预算内交叉替换（会降低新点即时显示），本阶段未做。
- 颜色插值只在 live distance 模式 + 全量 cadence pass 后；静态 height/flat 立即切换；手势/颜色模式切换时 prev buffer 可能 snap（不保证跨模式连续）；最大颜色过渡 180ms < 200ms cadence（正常情况下在下次 pass 前完成）。
- 视觉平滑只在 `_livePreview`；旧 12 列 legacy 路径无 fade；静态 PCD 查看器不淡入（保持 Phase 1 精确输出/测试）；fallback 无 chunks 路径无 fade/overlay。
- **P3 相机 pose 插值 / 移动时更高重绘频率未做**（本轮按批准顺序完成 P0→P1→P2；P3 是“视需要”项，等用户体感：如果主要剩余问题是整云/相机 10Hz 步进而非新点出现，再做 P3；需考虑额外绘制与功耗，真机评估）。
- 5M+ 未测；未引入新的依赖。
