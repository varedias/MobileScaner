# P2-1 — 交互期间延迟 Orbit 全量颜色/锚点刷新

## 改动（commit 见 git log；产品行为只在交互期间变化）

- `lib/viewer/point_cloud_viewer.dart` `_refreshDynamicColorsImpl`：当 `_isInteracting && _usesDynamicColors` 且真实相机位置 C 相对锚点已变化时：
  - 不更新锚点、不重写全 display 颜色缓冲（保留手势开始前的最后有效颜色）；
  - 设置 `_forceFullColorRefresh = true` 与显式 `_dynamicColorsGloballyInvalid = true`；`update_render_plan` 仍照常更新（提交/裁剪/LOD 正常）；
  - 手势结束经既有 `kViewerInteractionRestoreDelay`（180ms）把 `_isInteracting=false` → `_refreshActive` → 同一 C-change 策略：**一次**全 display EMA 锚点更新 + 一次 full-display 重着色（`debugLastFullColorWriteCount == displayPointCount`，`debugColorsGloballyInvalid=false`）。
- 同 C 的 pose 更新（旋钮收敛/第一人称 pinch 缩放）不触发全量颜色；Focus/模式/数据/密度强刷不在此延迟范围（若其 C 相同仍即时；C 不同且在拖动中则延到手势结束，保证不加倍）。
- 非交互 `camera.update`（测试/程序化相机）保持原语义：立即 EMA 锚点 + 全量刷新；第一人称旋转-only 仍不改锚点/颜色。
- **不变**：数据/显示/base/chunks/`submittedPointCount`/选区/Focus 计数/颜色最终一致性；`visiblePointCount` 定义；单次 draw / typed buffer / 计划耗时。

## 手机 A/B（vivo V2301A Profile，120Hz；4 段 `adb input swipe`，每段间隔 120ms → adb 下形成 4 个手势；真实连续手指拖动将是 1 个手势/1 次结束刷新）

| 指标 | 真实 279k 基线 | P2-1 | 合成 1M 基线 | P2-1 |
|---|---:|---:|---:|---:|
| 帧数（同 4 段 swipe 窗口） | 51 | 86 | 14 | 27 |
| build avg / p50 / p90 / p95 / max (ms) | 18.65 / 15.75 / 20.13 / 53.42 / 58.70 | **17.36 / 15.42 / 23.74 / 26.88 / 54.72** | 146.67 / 28.57 / 497.02 / 511.20 / 511.20 | **86.63 / 29.46 / 389.41 / 490.28 / 491.04** |
| build >16.67ms 帧占比 | 39.2% | 43.0%（帧数翻倍、分母变高；绝对值见下） | 100% | 92.6% |
| build >33.33ms 帧 | 4 | 4（全是全量恢复帧） | 4 | 6 |
| raster avg / p95 / max (ms) | 5.91 / 13.57 / 18.62 | 4.91 / 9.88 / 14.94 | 21.98 / 63.55 / 63.55 | 13.73 / 53.70 / 59.36 |
| Frame total avg / p50 / p90 / p95 / max (ms) | 42.93 / 41.93 / 53.34 / 67.86 / 76.45 | **23.35 / 21.15 / 30.25 / 33.06 / 69.30** | 227.52 / 139.90 / 553.54 / 566.86 / 566.86 | **103.84 / 35.29 / 436.47 / 546.26 / 552.14** |
| `colors_refresh` 调用数 / **全量 pass 数** | 110 / **100**（avg 11.08ms） | 259 / **4**（4 个手势各 1 次；avg 0.28ms，guard 返回 ~0；全量 17.2–19.0ms） | 29 / **17**（avg 29.73ms，p50 48.33） | 133 / **4**（全量 44.3–54.6ms；其余 guard ~0.01ms） |
| `paint` 次数 / avg / p95 / max (ms) | 51 / 18.12 / 51.40 / 56.20 | 86 / **16.96** / 26.46 / 53.25 | 14 / 145.82 / 509.67 / 509.67 | 27 / **86.09** / 489.20 / 489.82 |
| 全量恢复 paint（672k / 3.06M vertices） | 51.4–56.2ms（4 次） | 44.2–53.3ms（4 次，仍存在） | 358.5–509.7ms（4 次） | 367.1–489.8ms（4 次，仍存在） |
| plan update avg / max (ms) | 0.072 / 0.431 | 0.046 / 0.181 | 0.108 / 0.171 | 0.062 / 0.211 |

结论：P2-1 **按预期把 Orbit 拖动期间的全量颜色刷新从 100 次（real）/17 次（synth）降到 4 次（每手势结束 1 次）**；颜色工作从每帧 ~11ms / 30–60ms 变为 guard ~0，Frame total avg real 42.93→23.35ms、synth 227.52→103.84ms；build p95 real 53.42→26.88ms、synth 511→490ms。**仍不够**：剩下主要是 `paint`（LOD 25k real ~15–17ms、synth ~27ms；全量恢复 real 44–53ms、synth 367–490ms）→ P2-2 静止/大云 LOD 点预算必须做。`build >16.67ms` 占比未改善（real 43% vs 39%），因帧数变多、LOD 帧 paint 仍 ~15ms，且 adb 4 段 swipe 各触发一次全量恢复；连续拖动时恢复帧会更少（1 次）。目标 60fps 尚未达成，如实记录。

## 正确性 / 测试

- 新增 `test/viewer_interaction_color_deferral_test.dart`（3 项）：
  1. Orbit 手势 4 次相机更新：锚点/颜色缓冲/全量计数/锚点代际均冻结；`debugColorsGloballyInvalid=true`；显示/数据/提交不变；松手 240ms 后恰好 1 次全量 pass、锚点 EMA 更新、12/12 新颜色与最终 C/锚点逐位一致、invalid 清除；
  2. 第一人称 pinch（同 C）：手势中与恢复后锚点/颜色/全量计数不变、invalid 始终 false、无 full pass；
  3. 非交互 `camera.update`：仍立即更新锚点+全量刷新（验证 deferral 只限交互）。
- 既有 378 项 + 新增 3 项，P2-1 提交前 `flutter test --no-pub` **381 项全过**（`logs/full-test-381.log`）；`flutter analyze` clean。
- 限制：4 段 adb swipe 的“每段都是独立手势”与真实手指连续拖动不同；P2-1 的颜色延迟在拖动中会让距离色沿用开始前 C（松手后收敛），这是明确的 render/交互近似；不能宣称这是最终 FPS。

## 归档

`logs/`（real/synthetic P2-1 A/B PTPERF 日志、测试日志）；`screenshots/`；基线对照见 `../p2-0/baseline.md` 与 `../p2-0/logs/`。
