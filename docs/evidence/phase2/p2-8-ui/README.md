# v0.27 — 显示界面整理（用户 21:40 反馈；本次提交）

> 用户要求：① 去掉实时建模时画面中央的蓝线；② 实时建模的「控制」里的「显示」直接替代「控制」；③ 去掉「视野模式」的 1m 等选项；④ 去掉「聚焦」；⑤ 把 PCD 优化说明写入 `MD/` 文件夹并推送 GitHub。
> 方案确认（用户选 A）：全屏左上角「控制」→「显示」，点击直接打开显示设置；停止按钮保留为独立按钮；全屏不再有原控制面板的跟随位姿/状态/适配/回放速度（窗口模式保留）；回到第一人称保留在左下角。

> **v0.28 更正（用户 22:03）**：用户明确「聚焦不应该去除掉」「停止并保存还是放置在右下角」。v0.28 已恢复实时建模 Focus（`ViewerAnalysisBar` 恢复默认 Focus；live 不再传 showFocus:false），并把全屏独立停止按钮移到右下角；本文件中“移除实时建模 Focus / 停止在左上角”的 v0.27 描述已被 [p2-9-ui-correction](../p2-9-ui-correction/README.md) 覆盖。其余 v0.27 内容（蓝线移除、显示替代控制、独立停止、视野模式移除、MD 文档）仍有效。

## 改动

### 1) 去掉蓝线 = 移除第一人称跟随参考环（follow ring）
- 根因：`buildFigures` 在 `_followActive && showAxes` 时绘制以 pose 为中心、重力水平面内的 40 段 `Color(0x6600E5FF)` 圆环。第一人称相机位于该平面内 → 圆环投影成横贯画面中央的蓝/青色细线（0.26 截图 `docs/evidence/0.26/10-live-first-person-follow.png` 可见）。
- v0.27 删除 `point_cloud_viewer.dart` 中 follow ring 绘制（含未用的 `kViewerFollowRingSegments`）；保留轴线/轨迹/琥珀 pivot 点；跟随窗口/局部 5m 取景/相机逻辑不变。PCD Orbit 视图的坐标轴不改。
- 测试：`point_cloud_viewer_controller_test.dart` 两个跟随/range 测试改为断言 ring line 为空（axes/trajectory 仍在；range 改边界/轴长仍验证）；全部通过。

### 2) 全屏「显示」直接替代「控制」+ 独立停止（方案 A）
- 删除全屏控制面板：`lib/ui/live/live_control_panel.dart`（`LiveActiveControlPanel`、`LiveTerminalControlPanel`、`ControlActions`）与 `_LiveOverlay.control`、`_openControl`、`_openStatus`、`_fitViewer`。
- 左上角 `_FullscreenControlButton`（控制）→ `_FullscreenDisplayButton`：label **显示**、icon tune、key **`live-display-button`**、semantic「打开显示设置」；`onTap: _openDisplay` → 直接 `显示设置` overlay（右 dock，`live-overlay-display` / `viewer-settings-scroll`）。
- 全屏 active/starting/stopping 时在左上角显示**独立琥珀色停止按钮**（复用 `LiveActionButton` warning/`liveStopLabel`/`liveStopIcon`/`liveCanStop`，key **`live-stop`**，height 34，非 stretch）；terminal 无停止。
- 退出全屏仍独立；`_buildStack` 移除 control panel 的 keepRail 逻辑；所有剩余 overlay（显示/状态/result）右 dock 覆盖 info rail 区。
- 全屏**不再有**：跟随位姿 toggle、状态/适配 pill、回放速度 chips（原控制面板内）；这些**窗口模式仍保留**（LiveHud 的 follow/status/replay speed/fullscreen + viewer rail 适配/显示）。「回到第一人称」仍在左下角 analysis bar（手动拖动后出现）。
- 窗口模式不变：HUD/terminal dock + 右 rail 适配/显示。

### 3) 去掉「视野模式」1m/5m/10m 选项
- `live_widgets.dart`：删除 `FollowRangeRow`、`_RangeChip`、`followRangeLabel`；`FollowControls` 只剩 `FollowPoseRow`；`FollowPoseRow` 移除 `rangeLabel`，trailing 为 **跟随中**（ON）/ **全局**（OFF）；semantic「跟随当前位姿」/「切换为全局视角」。
- 内部仍用默认 standard 5m（`kViewerFollowRangeMeters`）；`ViewerFollowRange` / `setFollowRange` / `MappingTaskController.setFollowRange` API 保留（无 UI 入口）；窗口 HUD、terminal dock 的跟随开关保留；全屏无跟随行。
- 不再存在 keys `live-follow-range-row` / `live-follow-range-indoor|standard|outdoor`；文本 `视野模式`/`室内 1m`/`标准 5m`/`室外 10m` 从 live UI 移除。

### 4) 实时建模去掉「聚焦」
- `ViewerAnalysisBar` 新增 `showFocus`（默认 `true`：PCD 查看器保留 聚焦/清除/退出/状态）；live mapping 两处（fullscreen/windowed）传 `showFocus:false`。
- `showFocus=false` 时不再渲染 `viewer-focus-toggle`/`viewer-focus-status`/`viewer-focus-clear`/`viewer-focus-exit`/`聚焦`；当无「回到第一人称」可显示时（跟随中）返回 `SizedBox.shrink()`，不再有空的 `viewer-analysis-bar`；手动拖动离开第一人称后只显示「回到第一人称」（`viewer-return-first-person`），点击恢复跟随后 bar 消失。
- Focus 的 controller API/状态保留（PCD 查看器、单测/程序化使用不受影响）；live 无 UI 入口且默认关闭。
- PCD 查看器 `ViewerAnalysisBar(controller: c, compact: ...)` 默认 showFocus=true，原 Focus 测试/功能保持（`test/files/pcd_viewer_page_test.dart` 等全过）。

### 5) 文档
- 新增 **`MD/PCD优化说明.md`**（用户要求的 MD 文件夹汇总：背景、P2.1–P2.7 各优化算法/参数/指标/结果、v0.27 UI 整理、限制与复现命令；证据链接）。
- 更新本 README、`docs/evidence/phase2/README.md`、根 `README.md`、`tool/phase2_bench/README.md`（本次 UI 与测试数 387）。

## 测试更新（UI 简化 → 旧 UI 用例替换/删除）

`test/live_mapping_page_test.dart`：
- 删除/替换旧的 v0.19 全屏控制面板、v0.21 全屏回放速度/紧凑、v0.23 全屏跟随、v0.24 视野模式 range、v0.26 live 聚焦组、旧全屏控制面板布局组（这些 UI 已按用户要求移除）。
- 新增 **v0.27** 组：
  1. fullscreen：`live-display-button`（显示）直接打开 `显示设置`（`live-overlay-display`），无 `live-control-button`/`live-overlay-control`；独立 `live-stop`（停止→结果→terminal）；无 follow/range/focus；terminal 也直接 显示。
  2. 全屏布局循环 1280×720@1.0、914×411@1.0、800×360@1.3：显示 + 停止 + 退出全屏都在顶部一行、不压数据 pill、无 overflow；显示可开关。
  3. replay speed v0.27：窗口 HUD 回放速度 5 chips 仍可用（0.75→1.5，terminal 无速度行、再次建图沿用 1.5×）；全屏 replay 无控制面板/速度 chips，只有显示 + 独立停止 + 退出全屏，停止可结束回放。
  4. 跟随：窗口 HUD/terminal dock 保留跟随开关（默认 跟随中，OFF→全局，ON→跟随中，局部 5m/±15 bounds/pose pivot 仍验证）；无视野模式/range keys/文本；全屏无跟随行；无 Focus。
  5. Focus 移除：全屏 15 列 full-pose live 跟随中无 analysis bar/聚焦/coverage；手动拖动→仅「回到第一人称」pill；点击恢复跟随、bar 消失；窗口 legacy 位置跟随无 bar/聚焦；Focus API 默认状态未变。
- 其余 live 测试（idle/archive/窗口回放/窗口跟随/显示设置/状态/result/AppShell/响应式）改为新 UI 并通过；responsive 的 `标准 5m` 断言改为 `跟随中`。
- 测试数：P2.7 后 400 → 本次 **387**（旧废弃 UI 用例移除；新增 v0.27 用例；PCD Focus 与全部非 live 测试保留）。

## 验证（本次最终；`logs/`）

- `flutter analyze --no-pub`：**No issues found**（`logs/analyze.log`）。
- `dart format --output=none --set-exit-if-changed lib test tool/phase1_bench tool/phase2_bench`：**111 files 0 changed**（`logs/format-check.log`；删除 live_control_panel.dart 后少 1）。
- `flutter test --no-pub`：**387 tests all pass**（`logs/full-test-387.log`）；live 页面单独 31 项全过（`logs/live-page-31.log`）；各新 v0.27 组单独日志见 `logs/`。
- 无手机/模拟器复测（沿用用户之前“不再真机测试”的要求）；本次是 UI 行为变化，**需要用户真机确认**：① 建图画面中央蓝线消失；② 全屏左上角显示直达显示设置、独立停止可用；③ 无视野模式/聚焦/控制面板；④ 窗口模式功能仍可用。

## 已知限制 / 说明

- 全屏不再提供跟随位姿、状态、适配、回放速度入口（按用户方案 A；窗口模式仍全部保留；回到第一人称仍在手动 Orbit 后出现）。如后续需要在全屏恢复某个入口，可单独加回（例如状态/跟随）。
- 实时建模无 Focus；PCD 查看器仍保留 Focus（用户仅要求实时建模去掉）。
- 视野模式固定 standard 5m（内部默认）；`setFollowRange` API 保留但无 UI 入口；若后续想调整默认范围需改代码/常量。
- `live_mapping_page.dart` 顶层注释部分旧措辞（控制/聚焦）在最终清理中未全部重写；以本 README 与代码为准（不影响行为）。
- 无 UI 截图归档（未跑真机；widget 测试验证 key/文本/布局/无 overflow）。MD 汇总见 `MD/PCD优化说明.md`。
