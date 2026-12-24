# 0.18.0 evidence — 去掉距离着色/图例 · 信息与控制全部靠最右 · 结果卡右停靠

Device: AVD `Medium_Phone_API_36.1`, **2400×1080 landscape**. All screenshots from final 0.18.0 APK. Full numbers: [`verification.txt`](verification.txt).

| File | What it shows |
|---|---|
| 01-home.png | Idle home (unchanged): tabs + start card, no engine selector. |
| 02-fullscreen-right-info.png | **Fullscreen mapping, centre/left pure canvas**: only right-edge column — white info card (`回放建图中 · 00:29 · L_20261224_092245_H`, `回放 31646/51666 包` + bar, 注册点数 166,596 · 有效匹配 568 · 单帧耗时 22.1 ms) and `控制` at the far right below. **No legend, no top-left chip, no distance colouring** (cloud uses height ramp teal→orange). |
| 02b-before-0.17-left-chip-and-legend.png | 0.17 before-state for comparison (top-left status chip + bottom-left 距离着色 legend + rainbow cloud). |
| 03-result-right-docked.png | **Result card right-docked** (not centred): 建图完成 `L_20261224_092245_H.pcd`, 用时 00:48, 283,559 点 / 752 / 93.7 ms, `再次建图` + `查看地图`; cloud stays visible in the centre/left. |
| 04-terminal-fullscreen-right.png | After dismissing result: right column only — `建图完成`, task, `回放 51666/51666 包`, `控制`; centre clear. |
| 05-post-viewer-height-no-legend.png | Post PCD viewer: **no legend**, clean black canvas, height-coloured cloud at 3.0× default zoom; 适配/显示 remain bottom-right. |
| 05b-before-0.17-viewer-with-legend.png | 0.17 post viewer before-state (distance rainbow + legend). |
| 06-display-settings-height-flat.png | Display settings: 着色方式 only `高度着色` / `单色`; no `距离着色`; no near/far labels. |
| L_20261224_092245_H.pcd | Final replay PCD: 4,537,103 B, POINTS 283559 binary, SHA-256 `d9d85216…5aea3e9`. |
| verification.txt | APK hash, model/UI changes, replay telemetry (46,514 point / 4,560 IMU, tracked=true, 283,559 pts / 752 / 93.7 ms), emulator walkthrough, tests 206, limits. |

What changed: **distance colouring is gone** — `ViewerColorMode` now only `高度着色` (default) + `单色`; all legend cards and distance labels removed (live + post viewer; `legend_card.dart` deleted). In fullscreen the **only chrome is at the far right**: modeling info card (status, elapsed/task, replay progress, 3 metrics) + `控制` button; the centre/left canvas contains nothing but the cloud. Control/status/display overlays and the **result card are all right-docked** (no centred overlays). AppShell/tabs/fullscreen toggle/replay/zoom (3.0×) unchanged from 0.17.

历史：0.17 在 `../0.17/`；0.16 在 `../0.16/`；0.15 在 `../0.15/`。
