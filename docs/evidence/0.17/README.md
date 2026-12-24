# 0.17.0 evidence — fullscreen-by-default mapping · floating controls · 3× PCD view · no engine selector

Device: AVD `Medium_Phone_API_36.1`, **2400×1080 landscape**. All screenshots from the final 0.17.0 APK. Full numbers: [`verification.txt`](verification.txt).

| File | What it shows |
|---|---|
| 01-home-idle-no-engine.png | Idle home: tabs visible; start card is now just 待机 / 状态 · 实时建图｜保存录包 · 开始建图 · 导入测试 — **no SLAM engine selector**. |
| 02-fullscreen-live.png | **Mapping fullscreen by default**: top tabs gone, black canvas fills 2400×1080; only floating chrome: top-left chip (`回放建图中 · 00:20 · L_20261224_084905_H · 回放 21202/51666 包`), top-right `控制`, bottom-left legend. No left panel/metrics/stop/engine; cloud ~3× bigger. |
| 03-control-panel-active.png | Floating `控制` panel over the canvas: replay progress, 注册点数 / 有效匹配 / 单帧耗时, elapsed + task, amber `停止并保存 PCD`, `状态` / `显示` / `适配` / `退出全屏`. Everything else is hidden until this floating window is opened. |
| 04-result-fullscreen.png | Result compact card centered over the fullscreen cloud: 建图完成 `L_20261224_084905_H.pcd`, 用时 00:48, 281,516 点, 281,516 / 742 / 45.2 ms, `再次建图` + `查看地图`; tabs still hidden. |
| 05-terminal-fullscreen.png | After dismissing the result: full-screen result cloud with only floating chip (`建图完成 · 00:48 · … · 回放 51666/51666 包`), `控制` and legend — maximum visibility of the mapping result. |
| 06-control-panel-terminal.png | Terminal `控制` panel: filename, 完整点云 281516 点, metrics, `再次建图` / `查看地图` / `导入测试` / `切换模式` + `状态` / `显示` / `适配` / `退出全屏`. |
| 07-windowed-exit-fullscreen.png | After `退出全屏`: top tabs come back with the windowed layout (left terminal dock with `全屏`, 查看地图, 再次建图…); `全屏` re-enters fullscreen. |
| 08-pcd-viewer-3x-zoom.png | Post PCD viewer with the new **3.0× default zoom** (`kViewerDefaultUserScale`): the room detail is clearly larger than before; 适配 also returns to 3.0×. |
| 08b-pcd-viewer-before-0.16-1x.png | Previous 0.16 viewer (1.0× default) for direct comparison — the cloud was tiny in the centre. |
| 11-files-replay-fullscreen.png | File manager `.zz` 3-dot → `回放测试` auto-switches to 建图 in fullscreen and starts replay (`L_20261224_085317_H · 00:08 · 回放 8048/51666 包`). |
| L_20261224_084905_H.pcd | Final replay PCD: 4,504,415 B, POINTS 281516 binary, SHA-256 `4ecf5aeb…5dbcc7`. |
| verification.txt | APK hash, change list, replay telemetry (46,214 point / 4,560 IMU, tracked=true, 281,516 pts / 742 / 45.2 ms), UI walkthrough, tests 207, remaining limits. |

Key behaviours: **while mapping (and while viewing the result) the app is fullscreen by default — tabs, metrics, stop, status, display, adapt, import/retry are all tucked into the floating `控制` panel/overlays**; only a tiny status chip, `控制`, and the legend float over the map. Idle still shows tabs + start card. `退出全屏` reveals tabs/windowed layout; `全屏` or the next task start returns to fullscreen. Engine selection UI is gone (engine stays internal `fastlio2`). PCD default zoom is `kViewerDefaultUserScale = 3.0` for both live and post viewer; `适配` returns to that 3.0× default.

历史：0.16 证据在 `../0.16/`（Capture 风格浅色 UI、横屏、导入回放）；0.15 在 `../0.15/`。
