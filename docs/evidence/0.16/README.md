# 0.16.0 evidence — Capture-style landscape UI + import-test replay

Device: AVD `Medium_Phone_API_36.1`, **2400×1080 landscape** (SwiftShader). All app screenshots are from the final 0.16.0 APK unless noted. Numbers/telemetry: [`verification.txt`](verification.txt).

| File | What it shows |
|---|---|
| 01-home.png | Capture-style light home in landscape: white rounded top tabs (建图/文件/地图/设置; active #DCEBFB + bold blue), white control card (待机 / 状态; 实时建图｜保存录包; FAST-LIO2·有效匹配; green 开始建图; outlined 导入测试), large black live viewer canvas. **No explanatory text.** |
| 02-replay-hud.png | Import-test replay running: 回放建图中, 回放测试 · mid360_archive.zz, progress `sent / total 包` + bar, metrics 注册点数 / 有效匹配 / 单帧耗时, elapsed + task `L_..._H`, amber 停止并保存 PCD; live cloud + legend + 适配/显示. |
| 03-replay-result.png | Compact centered result card over the canvas: 建图完成, `L_20261224_075105_H.pcd`, 用时 00:47, 完整点云 284,915 点, 3-metric strip (284,915 / 748 / 46.7 ms), green 再次建图 + outlined 查看地图 — all visible without scrolling. |
| 04-task-status-replay.png | Optional 任务状态 panel during replay: 回放建图中, 模式 回放测试, 回放文件 `mid360_archive (2).zz`, task name, engine, elapsed; light white card over the map. |
| 05-pcd-viewer.png | Post viewer rebuilt to Capture's layout: white header (back / filename / 适配·显示·分享), white `数据概览` (`原始: 289,478 · 显示: 24,124`), black canvas, compact white legend, floating 适配/显示 pills. Same shared viewer as live. |
| 06-viewer-settings.png | Light display-settings overlay: 点大小, 着色方式 (距离/高度/单色), 背景 (纯黑/深蓝), 坐标轴, 显示点数…; all features kept, no blurbs. |
| 07-files.png | 文件 page: Capture-like header + import/refresh icons, 全部/录包/点云 filters, white rounded cards with POINTS/size/time and 3-dot menus. |
| 08-maps.png | 地图 page: summary `2 个成果 · 8.49 MB`, Capture-like cards; tap → same PCD viewer. |
| 09-settings.png | 设置: two white cards — 注册码 (已激活 / 2468…9D58 / 激活时间 / 永久有效 / 注销注册码) and 关于 (MobileScaner · PointTrail / 0.16.0（Build 25） / storage dir); no architecture prose. |
| 10-license-activation.png | Capture-style activation screen after 注销注册码: light blue-grey bg, blue key icon, 请输入注册码, format hint, big white input, 粘贴/清空, blue 激活并进入 (SnackBar during transition). Reactivated with `246813579D58` → `246-813-579-D58` → shell restored. |
| 11-system-file-picker.png | Android DocumentsUI (Downloads) opened from 导入测试; the system picker is portrait (external app), then returns to the app's landscape replay. `mid360_archive.zz` / `mid360_sample.pcap` staged there. |
| 12-file-menu-replay.png | 文件 card 3-dot menu: 分享 / **回放测试** / 重命名 / 删除 (回放测试 only for `.zz` / `.pcap`). |
| 13-pcap-import-replay.png | Replay started from a Capture-style `.pcap` picked via DocumentsUI (lead intermediate build; final UI same result card). |
| capture-reference/ | Screenshots of the user's Capture release app on the same emulator used as the redesign reference: capture-home, capture-pcd-viewer, capture-map-list, capture-file-manager, capture-activation. |
| L_20261224_075105_H.pcd | Final-build replay result: 4,558,799 B, POINTS 284915 (x y z intensity binary), SHA-256 `779f2ee2…1744382`. |
| verification.txt | Full record: APK hash, changes, replay numbers (`.zz` & `.pcap`, 0.5×; auto-stop; PCD checks), UI walkthrough, tests (200), limitations. |

Key replay facts: the import test copies the picked recording into the library, then **Java `LoopbackPcapReplay`** feeds the raw Mid-360 payloads back into `127.0.0.1:56301/56401` at **0.5×**; the normal capture receiver → SLAM → shared viewer → PCD flow runs unchanged; it auto-stops at EOF and saves the complete PCD. Both Capture-style `.pcap` (src 56300/56400) and app-archived `.zz` (dst 56301/56401) work. 历史 0.15 证据仍在 `../0.15/`。
