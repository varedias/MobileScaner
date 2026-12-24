# 0.15.0 evidence — MobileScaner fusion (Capture + PointTrail)

All screenshots are from AVD `Medium_Phone_API_36.1` (x86_64, 3 GB, SwiftShader), build f (same runtime behaviour as final release APK; final APK differs only by `dart format` whitespace). Input: real Mid-360 recording `TestData 14-08-29` (22.85 s, 47,608 point packets + 4,570 IMU packets) replayed **inside the emulator** by `tools/replay_pcap_to_udp.c` (raw SDK2 payloads → 127.0.0.1:56301/56401).

Full numbers / telemetry / hashes: [`verification.txt`](verification.txt).

| File | What it shows |
|---|---|
| 01-license-activation.png | Startup gate: Capture's offline registration code (no login/server). Test key typed → activated. |
| 02-live-idle-start-card.png | 建图 tab idle: 实时建图 (default) / 保存录包 switch, engine FAST-LIO2·有效匹配, start button, naming `L_<采集开始时间>_H.pcd`. |
| 03-live-mapping-96k.png | Earlier valid run (build e, 0.5× host replay): 96,016 pts / 666 matches / 107.9 ms; live cloud + axes + legend. |
| 03b-final-build-live-152k.png | Final build f (0.5× in-device replay) mid-run: 152,525 pts / 710 / 108.4 ms; `L_20261224_070556_H`. |
| 04-live-mapping-final-265k.png | Build e run after replay end: 265,428 pts / 739; 43,387 point packets / 4,554 IMU; legend 0.86–41.18 m. |
| 04b-final-build-live-287k.png | Final build f after replay end: **287,729 pts / 722 / 46.2 ms**, 47,313 point packets / 4,552 IMU / 62.5 MB; legend 0.82–42.46 m. |
| 05-result-map-complete-267k.png | Build e: 建图完成 `L_20261224_064008_H.pcd` — 267,176 points, 768 matches, 159.6 ms, output path, 再次建图 / 查看地图. |
| 05b-final-build-result.png | Final build f: 建图完成 `L_20261224_070556_H.pcd` (289,478 points in final telemetry). |
| 06-pcd-library.png | 地图库: PCD 成果 list with POINTS, size, time; open → same viewer. |
| 07-post-pcd-viewer.png | Post-viewing `L_20261224_064008_H.pcd`: 267,176 点 · 4.08 MB · BINARY; same shared PCD viewer + legend + 适配/显示 + share. |
| 08-post-viewer-settings.png | Post viewer's 显示设置 overlay: 点大小 / 距离·高度·单色 / 背景 / 坐标轴 / 显示点数 2.5–20 万 (density) / 选区 / 恢复默认 / 数据概览. |
| 09-file-manager.png | 文件管理: filters 全部/录包/点云, import, PCD card (POINTS/size/time), actions menu. |
| 10-settings-license.png | 设置: 已激活 (masked key 2468…9D58, activated time, 永久有效), 注销注册码, about (0.15.0 Build 24), storage dir, architecture notes. |
| 11-archive-mode-idle.png | Start card switched to 保存录包: "不启动 SLAM; 保存 `L_<采集开始时间>_H.zz`". |
| 12-archive-recording.png | Archive mode active HUD: 点云包 / IMU 包 / 采集大小, 停止并保存录包 (no SLAM metrics). |
| 13-archive-complete.png | Final archive (new `_ArchiveSink`): `L_20261224_070414_H.zz`, 点云包 47,096 / IMU 4,570 / 采集大小 62.2 MB; file 67,540,008 B = 51,666 complete PCAP records (stats == file). |
| 14-task-status-top.png | Optional 任务状态 floating panel (task / capture / algorithm / viewer / output). |
| 15-task-status-diagnostics.png | Same panel scrolled: processed scans, queue, inputDropped, invalid/outOfOrder, tracked/stalled, silence ms, budget, snapshot, output dir. |
| 16-failure-no-radar-data.png | Failure path when no radar data arrived: "建图结束，但未生成 PCD…"; previous cloud/controls remain; retry. |
| diagnostics-archive-truncated-before-sink-fix.png | **History**: IOSink-only archive reported saved (47,381/62.6 MB) but file was 52.4 MB / 40,077 records (tail truncated). Fixed by `_ArchiveSink` over RandomAccessFile; see verification.txt. |
| L_20261224_070556_H.pcd | **Final live PCD** from build f: 4,631,807 B, POINTS 289478, x y z intensity binary; SHA-256 `7D665EED…7D084A`. |
| verification.txt | Full verification record: static/tests, live telemetry, archive record math, hashes, memory, limits, changed files. |

Not kept in the repo (on emulator at time of writing): final `.zz` 67.5 MB (SHA-256 `c85e2142…DA06A11`), earlier 267k PCD copy (SHA `4C2BA90B…B675B`), 52.4 MB truncated diagnostic archive.
