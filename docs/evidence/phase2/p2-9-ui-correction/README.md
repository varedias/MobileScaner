# v0.28 — 用户更正：实时建模聚焦保留/恢复；全屏停止并保存放回右下角

> 用户 22:03 更正：①「聚焦不应该去除掉！」②「停止并保存还是放置在右下角」。本步只改这两点；其余 v0.27 显示整理（蓝线移除、显示替代控制、独立停止、视野模式 1m/5m/10m 移除、MD 文档）保留。

## 改动

### 1) 实时建模聚焦恢复
- `lib/ui/viewer_analysis_bar.dart`：撤销 v0.27 的 `showFocus` 逻辑，恢复为 PCD 查看器与 live 都显示 Focus 工具栏（`查看器分析条`：聚焦 / 清除 / 退出 / Focus 状态提示 + 可选回到第一人称）。
- `lib/ui/live/live_mapping_page.dart`：移除 live 两处 `showFocus:false`。
- 行为（恢复 v0.26 语义）：live fullscreen/windowed 跟随态左下显示 **聚焦**（`viewer-focus-toggle`）；Focus ON → 状态 `聚焦模式 · 轻点画布选择关注区域 · 1.2m` + 清除/退出；选中后状态显示 `聚焦中 · 1.2m · 已选中 N 点 …`；手动拖动离开第一人称 → `聚焦` + `回到第一人称`；点击回到第一人称 → follow 恢复、`回到第一人称` 消失、`聚焦` 保留；无覆盖/热力 UI。PCD 查看器 Focus 不变。
- Focus controller API/全 display 语义不变；`showFocus` 参数已从 `ViewerAnalysisBar` 移除（无调用方再使用）。

### 2) 停止并保存回到右下角
- `lib/ui/live/live_mapping_page.dart`：全屏 active/starting/stopping 的独立 `live-stop`（`LiveActionButton` warning 琥珀色，height 44，expand:false）从左上角移到 **右下角悬浮**：`Positioned(right: 10, bottom: 10)`（info rail 展开时 `right: _infoWidthFor(width)+18`，移到 rail 左侧避免遮挡）。
- 左上角只剩 `显示`（`live-display-button`）+ `退出全屏`（`live-exit-fullscreen`）；显示设置 overlay 打开时（覆盖全屏 chrome）停止暂不显示，关闭 overlay 后恢复；terminal 无停止。
- 左下 `ViewerAnalysisBar` 的 right 预留：active 时 `250 + (infoExpanded ? railWidth+8 : 0)`（maxWidth 430），保证聚焦/回到第一人称 bar 与右下停止按钮/展开 rail 不重叠（widget 测试在 1280×720@1、914×411@1、800×360@1.3 验证 rect 不相交、无 overflow）。
- 窗口模式不变：停止仍在左侧 HUD 底部（`LiveHud` 的 amber 按钮）；全屏独立停止回右下后与窗口布局各自合理。

## 测试更新

`test/live_mapping_page_test.dart`：
- v0.27 全屏显示/停止组：左上角断言改为 `显示` + `退出全屏` 顺序；停止断言 `right≈width-10、bottom≈height-10、top>height*0.6`，与显示/退出/聚焦 bar 不相交；Focus 断言改为存在 `viewer-analysis-bar`/`viewer-focus-toggle`/`聚焦`；terminal 仍保留聚焦 bar。
- 全屏布局循环标题/断言改为 v0.28：显示+退出全屏左上，停止右下，info pill 上方不遮挡，聚焦 bar 与停止不重叠；1280×720@1、914×411@1、800×360@1.3 无 overflow。
- 全屏 replay：Focus 恢复为 findsOneWidget；停止仍独立（右下）可结束回放。
- 窗口跟随：聚焦 bar/聚焦 toggle 存在（不再断言不存在）；跟随/terminal 仍无 range/视野模式。
- 原 v0.27“live Focus 移除”组整体替换为 **v0.28 恢复 Focus** 组（2 项）：
  1. fullscreen 15 列 full-pose：跟随中 bar 显示 聚焦；toggle ON → 状态/清除/退出；exit → 清理；手动拖动 → bar 含 聚焦 + 回到第一人称；点击回到第一人称 → follow 恢复、仅保留聚焦；无覆盖/热力/百分比。
  2. windowed legacy 位置跟随：bar 聚焦 + 无回到第一人称；toggle/status/clear/exit 正常工作；无 coverage/热力。
- 最终 **387 tests all pass**（与 v0.27 同数：v0.27 的 live Focus 移除组替换为恢复组）；analyze clean；format 0 changed。

## 验证 / 未做

- 证据日志：`logs/live-page-31.log`（live 页面 31 项全过）；完整全量日志将在最终归档 `p2-9-ui-correction/logs/full-test-387.log`（见下）。
- 未跑手机/模拟器（沿用用户之前要求）；请用户在真机确认：live 左下角可见 聚焦，停止并保存位于右下角；其余 v0.27 改动（蓝线消失/显示直达/无视野模式）保持。
- 说明：`docs/evidence/phase2/p2-8-ui/README.md` 为 v0.27 历史记录，其中“移除 Focus / 停止在左上角”已被本 v0.28 更正覆盖；以本文件与当前代码/README/MD 文档为准。
