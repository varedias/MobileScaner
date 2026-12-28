# v0.45 — 测量「特征」按钮移除 + 快速出 PCD 4×、计时修复、极简进度屏

> 用户 2026-12-28 23:13：① 测量特征按钮可以去掉；② 快速出图模式改为 4×；③ 快速出图计时只到 2 秒就卡住；④ 快速出图界面不用很多提示，只告诉用户正在建图、耐心等待。

## 1. 测量「特征」按钮移除

- `lib/ui/library/pcd_viewer_page.dart`：
  * 移除 HUD 左下 `measure-feature`（`特征`/`回准星`）按钮及其 P2 特征选点模式：`_pickFeatures/_pickFeaturesKey/_featurePick/_featureCursor`、`_ensurePickFeatures/_applyFeaturePick/_toggleFeaturePick/_cycleFeaturePick/_resetFeatureState`、确认中的 feature 分支、换一个的 feature 循环、aux/overlay 的 features/activeFeature 入参、`_pickMode.feature` 优先级；`_pickMode` 现在 = surfacePreview > surfaceUnavailable > rawFallback > none。
  * 测量入口仍为：准星 `选点`、环绕快速点击（=选点）、`换一个`（raw fallback）、表面 `上一个/下一个`、锁定/解锁；`选点` 行为不变。
  * **保留但不再接线**：`lib/measure/pick_features.dart`（PickFeature/buildPickFeatures）与 `PcdPickAuxViews.features/activeFeature` 可选 API 未删除；页面不再构建/传入，无 UI 入口。OBB 体积测量（`measureObbVolume`）与其它测量工具完全未动。
- 测试：删除 2 个 P2 特征模式测试（v0.38 特征选点、v0.44 特征优先于锁定）；新增 v0.45「特征按钮已移除」测试（可靠表面 + LOCKED 下 `measure-feature`/`特征`/`回准星` 均 findsNothing；锁定/解锁/选点仍正常）；raw 回退测试加 `measure-feature` findsNothing 断言。`test/files/pcd_measure_test.dart` 22 → **21 项全过**。
- 副作用：`feature` 模式测试删除后 `pcd_measure_test.dart` 不再使用 `g1_geometry.dart` import（已清理）；全量测试 599 → **598**（-2 +1）。

## 2. 快速出 PCD 4×（原 2×）

- `lib/task/mapping_task_controller.dart`：`static const double fastReplaySpeed = 4.0;`（原 2.0）。`startFastPcd`/`startReplay` 的 fast 分支、`ReplayStatus(speed: …)`、retry fast 路径均继续使用该常量，因此 bridge 收到 `4.0`；普通回放速度选项（0.5–2×，默认 0.75×）与用户选择不变。
- 注释如实更新：v0.29 的 8× 在真机丢包/产生离群点，后被降到 2×；本次按用户要求升到 4×；**4× 未做真机验证**（介于已验证 2× 与已否决 8× 之间），需在目标设备检查保存 PCD 是否出现丢包/离群点；未加自适应节流/背压。
- 测试更新：`mapping_task_controller_test` 快速组断言 `fastReplaySpeed/任务 replayStatus/bridge.lastReplaySpeed` = **4.0**（原 2.0；普通回放 0.5–2× 的 2.0 断言保留）；`live_mapping_page_test` 快速组 `lastStartReplaySpeed` = 4.0，ReplayStatus fixtures speed 4.0。
- 文档：`lib/task/mapping_task_controller.dart`、`lib/ui/files/file_manager_page.dart`、`lib/app/app_shell.dart` 快速模式注释由 2× 更新为 4×（历史上 2× 安全档说明保留，后续 README 说明）。

## 3. 计时卡在约 2 秒 — 根因与修复

**根因**：
- 快速模式在 `_startTimers` 中只启动 `_pollTimer`（100ms），**不启动 `_tickTimer`**（非快速模式用 tick 驱动 UI 刷新）。
- `AppShell._onTaskChanged` 开头 `if (phase == _lastPhase) return;`：相位不变时直接 return，**不 setState**。任务从 starting→capturing 那次相位变化触发了一次重建，此时启动耗时约 2s（elapsed≈2s）；之后 capturing 期间每次 poll 的 `notifyListeners` 被该 early-return 丢弃，`_FastPcdScreen` 又是 StatelessWidget、自身无 timer → 界面停留在约 2s，计时卡住。
- 另：`_FastPcdScreen` 的进度条/速度等也依赖 AppShell 重建；之前同样只在相位变化或别处 setState 时才更新。

**修复（双保险）**：
1. `_FastPcdScreen` 改为 **StatefulWidget**，拥有 `Timer.periodic(250ms)` ticker：仅 `setState` 刷新 `已用时 ${formatClock(task.elapsed)}`（挂载期间；`dispose` 取消）。即使 task poll 暂停（如 stopping/收尾），墙钟计时仍前进。
2. `AppShell._onTaskChanged`：fast 模式下 `capturing/stopping` 相位不变时也 `setState`，让 100ms poll 通知实时更新进度条；其余行为不变。
3. `elapsed` 仍由 `MappingTaskController` 的 `_startedAt/_endedAt/_now()` 墙钟计算，不是回放进度；`formatClock` 显示 `mm:ss`；新增 key `fast-pcd-elapsed`，文本 `已用时 mm:ss`。250ms ticker 仅轻量 setState，不触碰 SLAM/回放/预览；`dispose` 取消。
- **回归测试**（`live_mapping_page_test` 快速组）：启动后推进 fake clock +5s、pump 300ms → `fast-pcd-elapsed == '已用时 00:05'`；再 +3s → `'已用时 00:08'`；文本较初始变化、标题/等待文案保持；通过。旧逻辑下无 ticker + 同相位 early-return 会停留在初始值。

## 4. 快速出图极简进度屏（v0.45）

**保留**：图标 + 标题 **`正在建图`** + 副文案 **`请耐心等待…`** + 细进度条 + **`已用时 mm:ss`** + `取消` 按钮；`stopping` 时副文案 `正在停止…`、进度条 indeterminate、取消禁用。完成瞬间标题 `正在打开结果…` + indeterminate 条，随即自动打开 PCD 结果页（`FastPcdScreen` 被结果页替换）。
**移除**：文件名（`fast-pcd-file`）、已处理/总包数（`fast-pcd-stats`）、速度 chip（`× 快速 · 计时`）、解释性段“后台直接运行 SLAM 算法，不显示实时点云与建模界面。完成后自动打开…”、“处理完成，正在打开 PCD 结果…”的 `_FastDoneRow` 长文案。用户只被告知正在建图、请耐心等待 + 计时/进度/取消。
**保留必要异常路径**：失败时仍显示 `快速出 PCD 失败`、错误文本、`返回文件`/`重试`（不显示进度/取消）；无建模界面/Tabs/Viewer/HUD，仍不加载 live viewer、不写 snapshot；文件页入口/直接打开结果/返回文件页流程不变。

## 5. 测试结果

- `test/files/pcd_measure_test.dart`：**21 项全过**（22 - 2 特征测试 + 1 特征按钮移除测试；raw quick tap 加缺按钮断言；其余测量/选点/性能回归不变）。
- `test/live_mapping_page_test.dart` 快速出 PCD 组：**3 项全过**（4× 档 + 极简屏 + 计时 00:05→00:08；取消；失败重试/返回）。
- `test/task/mapping_task_controller_test.dart`：**26 项全过**（快速 4.0；普通回放速度不变）。
- 全量 `flutter test --no-pub`：**598 tests all pass**。首次全量出现 1 个与本次改动无关的时序波动：`test/acquisition/udp_capture_service_test.dart` 的 `saveArchive keeps writing across many stats ticks…` 期望 6000 实际 5991；该测试单独重跑通过、随后全量重跑 **598 全过**（记录在案，非本次代码路径）。
- `flutter analyze --no-pub`：**No issues found**；`dart format`：**148 files 0 changed**。
- 日志：`logs/full-test-598.log`、`measure-widgets-21.log`、`fast-pcd-3.log`、`mapping-task-26.log`、`analyze.log`、`format-check.log`。

## 6. 限制 / 说明

- **4× 未真机验证**：8× 曾真机丢包/离群；2× 为原保守档；用户要求 4× 已设定，无自适应背压；请以真机保存 PCD 验证为准（若出现离群/丢包需回退或加节流）。本环境只跑了单元/Widget 测试与 fake bridge 速度断言，无真机回放。
- 快速屏计时是“墙钟”：`已用时` 为任务开始至今时间，不是回放进度；stopping/收尾期间也会继续计时，直到 done/失败切走。
- 250ms ticker 只在快速屏挂载时运行；done/失败后屏幕被结果页/错误态替换或退出时 `dispose` 取消；无其他模式影响（仅 `_FastPcdScreen` 自身）。
- 极简屏保留错误/重试/返回与取消；若还需要“退出/返回”等其它入口需另加；本次按用户要求不加提示文字。
- 特征功能：仅移除 UI 按钮/特征选点模式；`pick_features.dart` 与 aux 可选 features API 作为未接线代码保留，如确认永不恢复可后续一并删除。OBB/体积/其它测量工具未受影响。
- 另有历史遗留：选点精度问题（见 v0.43/v0.44 证据）不变。
