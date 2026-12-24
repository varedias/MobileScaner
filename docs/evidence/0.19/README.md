# 0.19.0 evidence — 距离着色恢复（无提示框）· 右侧竖排建模信息 · 控制左上角 · 空闲「等待数据输入」· PCD 查看器全屏 + 右下工具

Device: AVD `Medium_Phone_API_36.1`, **2400×1080 landscape**. All screenshots from the final 0.19.0 APK. Full numbers: [`verification.txt`](verification.txt).

| File | What it shows |
|---|---|
| 01-idle-waiting-data.png | **Idle live page (no black screen)**: tabs + start card; right viewer area is a light placeholder with radar icon + `等待数据输入`. |
| 02-fullscreen-right-vertical-rail.png | **Fullscreen mapping after clarification**: `控制` pill at **top-left**; **narrow vertical info rail at far right** (回放建图中 / 用时 00:13 / 任务 L_20261224_100129_H / 回放 13470/51666 包 + bar / 注册点数 62,293 / 有效匹配 1,033 / 单帧耗时 39.5 ms — one item per line); **distance rainbow colouring is back**; **no legend/hint box**; centre/left pure canvas. |
| 03-control-top-left-panel.png | Tap `控制`: **left-docked** floating panel (replay block, metrics, 00:27 + task, amber 停止并保存 PCD, 状态/显示/适配/退出全屏) while the **right vertical rail stays visible**; canvas centre still clear; no legend. |
| 04-result-right-docked.png | Result card right-docked (建图完成, `L_20261224_100129_H.pcd`, 用时 00:47, 完整点云 280736 点, 280,736 · 737 · 156.6 ms, 再次建图 + 查看地图) over the rainbow cloud. |
| 05-post-viewer-windowed-tools.png | Post PCD viewer opened from 地图, windowed: header + 数据概览 + rainbow canvas; **bottom-right tools directly visible: 适配 · 显示(蓝) · 分享 · 全屏** (no legend). |
| 06-post-viewer-fullscreen.png | Post PCD viewer **fullscreen**: header & overview hidden, black canvas fills 2400×1080; bottom-right tools **适配 · 显示 · 分享 · 退出全屏** remain visible; system back exits fullscreen first. |
| L_20261224_100129_H.pcd | Final replay PCD: 4,491,935 B, POINTS 280736 binary, SHA-256 `3d8588fc…f34ae`. |
| verification.txt | APK hash, viewer restore + UI changes, replay telemetry (46,005 point / 4,560 IMU, tracked=true, 280,736 pts / 737 / 156.6 ms), emulator walkthrough, tests 212, limits. |

Summary: **distance colouring restored** (`ViewerColorMode.distance` default; rainbow cloud; 3 colour chips) but **the legend/hint box stays removed** everywhere. Fullscreen live: **`控制` top-left** with a left-docked panel; **modeling info (status / elapsed / task / replay progress / metrics) is a narrow vertical rail at the far right**; centre/left pure canvas; result right-docked. **Idle/waiting shows `等待数据输入`** instead of black. Post PCD viewer adds **fullscreen** and a **direct bottom-right tool cluster** (适配/显示/分享/全屏|退出全屏); top bar reduced to back + filename; system back exits fullscreen first.

历史：0.18 在 `../0.18/`；0.17 在 `../0.17/`；0.16 在 `../0.16/`；0.15 在 `../0.15/`。
