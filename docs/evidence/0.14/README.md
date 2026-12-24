# 0.14.0 evidence index

All screenshots captured on the AVD `Medium_Phone_API_36.1` (x86_64, API 36.1, 1080×2400, SwiftShader) from debug APK 0.14.0+23 unless noted.

| File | What it shows |
|---|---|
| 01-idle-capture-viewer.png | Idle core page: HUD, idle import card, black Capture viewer canvas, rail (适配/显示), dock |
| 02-live-distance-62k.png | Live replay (0.5× FAST-LIO2 `.pcap`, ~6 s): 62,823 registered points, Capture distance colouring + legend, replay strip |
| 03-complete-distance-289k.png | First fixed-build replay complete: 289,685 pts / 774 matches / 38.5 ms; distance cloud, axes + amber pivot, legend 0.82–40.68 m |
| 04-display-settings.png | New display-settings overlay (point size, colour mode, background, axes, display budget 2.5万 default, selection, data overview) |
| 05-height-coloring.png | Height mode: teal→orange cloud, legend “Z 高度 · -15.96 ~ 19.29 m” |
| 06-flat-deepblue-noaxes.png | Flat white mode + deep-blue background + axes off; solid legend “单色 · #FFFFFF” |
| 07-distance-restored.png | Back to distance / pure black / axes on |
| 08-selection-mode-armed.png | Free-form selection armed (semantics says 当前处于自由选区模式; overlay closed) |
| 09-selection-result-1902.png | After drawing the polygon: SnackBar “选区完成：显示 1902 / 24141 个点”, only selected points rendered |
| 10-selection-cleared.png | After 清除选区: SnackBar “已取消选中，恢复全量显示”, full cloud restored |
| 11-rotate-gesture.png | One-finger drag rotates the cloud/axes (same painter repainted) |
| 12-fit-reset-view.png | After 适配: initial camera/pivot restored |
| 13-export-full-pcd.png | After 导出 PCD via SAF: full 289,685-point PCD written (snackbar visible) |
| 14-doubletap-pivot.png | After double-tap pivot pick (-5.41, 0.31, -3.67): cloud re-centred around the new pivot |
| 15-pivot-reset-fit.png | After 适配 following pivot pick: initial view/pivot restored |
| 16-final-apk-smoke.png | Final release APK smoke run: 284,800 pts / 752 matches / 45.6 ms, complete |
| diagnostics-OOM-before-painter-fix.png | **Before fix**: red Flutter “Out of Memory” screen + ANR dialog after toggling selection |
| diagnostics-systemui-anr-before-fix.png | **Before fix**: System UI ANR dialog from the memory pressure (first launch) |
| exported-289685-points.pcd | Full PCD exported from the app: 4,635,119 B, POINTS 289685, SHA-256 F3E5BBDC…C5173 |
| segment.json | Telemetry for the 289,685-point fixed-build run: complete / pcap_eof / 228 scans / 774 matches / 38.54 ms / tracked / 0 dropped |
| segment-final-apk.json | Telemetry for the final release APK smoke: 284,800 pts / 752 matches / 45.61 ms / tracked / 0 dropped |
| snapshotPcd-calls.log | PointTrailBridge log excerpt: 23 `snapshotPcd` calls ~2 s apart during the replay, final snapshot after completion, then `exportPcd` |
| memory.txt | dumpsys meminfo before/after the painter fix (Unknown 1.37 GB → stable ~106–128 MB) |
| doubletap-pivot.txt | Double-tap pivot uiautomator text + method |

See `docs/CAPTURE_VIEWER_FUSION.md` for the full write-up and `docs/VIEWER_COMPARISON.md` for the Capture-vs-CloudView comparison.
