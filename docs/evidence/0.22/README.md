# 0.22.0 evidence — 全屏右侧建模数据可折叠（默认折叠）· PCD 查看器「显示 / 地图工具」双浮窗（选区、旋转中心、重新加载、数据概览）

Device: AVD `Medium_Phone_API_36.1`, **2400×1080 landscape**, SwiftShader. All screenshots from the 0.22.0 build. Full numbers: [`verification.txt`](verification.txt).

| File | What it shows |
|---|---|
| 01-fullscreen-data-collapsed.png | **Default collapsed rail**: fullscreen mapping chrome only has `控制` (top-left) + compact **`数据` pill** (top-right, bar-chart icon + chevron). No rail card, no 用时/任务/回放/指标 text. (Shown after result closed; same chrome while capturing — see 03.) |
| 02-fullscreen-data-expanded.png | Tapped `数据` → expanded right rail (`live-right-info`) with new **`收起`** toggle at its top, 建图完成, 用时 00:32, `L_20261224_150508_H`, 回放 51666/51666, 注册点数 **285,061**, 有效匹配 **777**, 单帧耗时 **36.9 ms**. `收起` returns to the pill. |
| 03-active-collapsed-data.png | **While replaying (active)**: default collapsed — canvas + `控制` + `数据` pill only; cloud is building (run `L_20261224_150631_H`). |
| 04-active-expanded-data.png | Active replay after tapping `数据`: rail expands beside the canvas — 回放建图中, 00:13, `L_20261224_150631_H`, 回放 19699/51666, **0.75×**, 96,978 pts, 672 matches, 19.9 ms, plus `收起`. `live-replay-speed` only appears in this expanded, capturing state. |
| 05-post-viewer-four-tools.png | Post PCD viewer bottom-right tools are now **4**: `适配` · **`工具`** (blue) · `显示` (blue) · `全屏`; 分享 still absent. Map `L_20261224_150631_H.pcd`, overview 原始 284,871 · 显示 20,746. |
| 06-map-tools-panel.png | Tap **`工具`** → separate right-docked floating window **`地图工具`** (non-modal, same OverlayPanel style): **自由选区** (`开始选区`), **旋转中心** (current value `(0.00, 0.00, 0.00)` + `旋转中心归零`), **地图 → `重新加载`**, 数据概览 below the fold. The `显示` window no longer holds these. |
| 07-map-reload.png | Tap `重新加载` in 地图工具: Toast **`已重新加载`**; panel stays open, camera/pivot/current map stay; source 284,871 / display 20,746 unchanged. |
| 08-selection-mode.png | Tap `开始选区` in 工具: the tools panel **auto-closes** so the canvas is unobstructed; selection mode is active (semantic hint mentions 自由选区模式); bottom tools remain available. |
| 09-selection-applied.png | Drew a closed polygon on the canvas by touch: filtered view + SnackBar **`选区完成：显示 18804 / 20746 个点`**; only the selected region's points remain rendered. |
| 10-tools-with-selection.png | Reopen `工具` while a selection is active: summary **`已筛选：显示 18,804 / 20,746 点`**, `清除选区` + `退出选区` available (map operation lives in 工具, not 显示). |
| 11-tools-after-clear.png | Tap `清除选区`: selection removed, full cloud restored, summary cleared, panel stays open. |
| 12-display-only-panel.png | `显示` now opens a display-only **`显示设置`** window: 点云显示 (点大小 / 着色方式 / 背景 / 坐标轴 / 轨迹) → 点云密度 → 恢复默认. No 自由选区 / 旋转中心 / 数据概览 / 重新加载 (all in 工具). |
| 13-post-overview.png | 数据概览 expanded for `L_20261224_150631_H.pcd`: 原始 **284,871** · 显示 **20,746**; 渲染 20,746; 大小 4.35 MB; BINARY; 距离着色; **轨迹 208 点**; gold path visible. |
| L_20261224_150631_H.pcd | Map used for post-viewer screenshots: 4,558,095 B, `POINTS 284871`, binary, SHA-256 `3CD678B2D8B6114AFEA0474EA989956AC2C57D695E62079CFE0CDA6E866F24F9`. |
| replay-022-run1.txt | Run `L_20261224_150508_H`: pointReceived 46,868/47,096 = 99.5%, IMU 4,560, inputDropped 1, processed 227, **285,061 pts**, mapPoints 6,461, **777 matches**, 36.9 ms, **tracked=true**, PCD 4,561,135 B. |
| replay-022-run2.txt | Run `L_20261224_150631_H`: pointReceived 46,862 = 99.5%, IMU 4,560, inputDropped 1, processed 227, **284,871 pts**, mapPoints 6,460, **742 matches**, 89.8 ms, **tracked=true**, PCD 4,558,095 B. |
| verification.txt | APK hash, implementation summary, emulator walkthrough, tests 245, limits. |

Summary: the fullscreen right modeling-info rail is **collapsed by default** behind a small `数据` pill and can be expanded/collapsed at any time (while capturing, with the 控制 panel open, in terminal state); it resets to collapsed for each new task. The post PCD viewer now has **two separate floating windows**: **显示设置** (only display controls: point size/colour/background/axes/trajectory/density/restore defaults) and **地图工具** (Capture-style map operations: **自由选区 / 清除选区**, **旋转中心 + 归零**, **重新加载**, **数据概览**), opened from a new `工具` tool (4 tools: 适配·工具·显示·全屏; share stays removed). Live pages keep their previous full `显示` panel (display + map tools) so in-task selection/pivot still work. 0.21's density/all-points retention, optional trajectory, file select-all, Capture icon and active-only replay speed are unchanged.
