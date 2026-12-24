# 0.21.0 evidence — 简洁建图首页 · 回放中调速度 · 文件全选 · Capture 图标 · PCD 查看器去分享 · 密度控制（不按点数/不丢旧点）· 轨迹可开关

Device: AVD `Medium_Phone_API_36.1`, **2400×1080 landscape**, SwiftShader (app icon screenshot is portrait 1080×2400 system App info). All screenshots from the 0.21.0 build (final APK differs only by removal of a debug log line). Full numbers: [`verification.txt`](verification.txt).

| File | What it shows |
|---|---|
| 01-idle-simple.png | **Simplified 建图 home**: only 待机 + `状态`, 实时建图/保存录包 switch, `开始建图`; **no 导入测试, no replay-speed row**. |
| 02-files-select-mode.png | Files tab → `选择`: header `已选 0 个` + `完成`; selection bar with `全选` / disabled 分享/删除; cards show circular checkboxes, 3-dot menus hidden. |
| 02b-files-select-all.png | Tap `全选`: **已选 24 个** (all 24 files at that moment), `全选` becomes `取消全选`, 分享/删除 enabled, all cards checked. 全选 is filter-aware (only currently visible files). |
| 02c-file-replay-sheet.png | Where replay now starts: 文件 → 录包卡片 → sheet with **回放测试** as the primary blue action (分享/重命名/删除 remain). 回放测试 → AppShell → same `startReplay` path. |
| 03-replay-density-default.png | Clean 0.75× replay (run `L_20261224_120344_H`), **default density 标准 0.25m**, 00:12 / 回放 18673/51666 / **注册点数 87,074** / 有效匹配 672 / 22.2 ms; cloud keeps filling, gold path visible; right rail 0.75× (only shown while capturing). |
| 04-replay-result.png | Result of the clean run: `L_20261224_120344_H.pcd`, **279,980** points, 737 matches, 28.9 ms, 用时 00:33; rainbow cloud + warm-gold trajectory. |
| 05-post-viewer-density-path.png | Post viewer for `L_20261224_115817_H.pcd` (283,385 pts): overview `原始: 283,385 · 显示: 20,707` (standard 0.25 m voxels), 着色 距离着色, **轨迹: 208 点**; **bottom-right only 适配 · 显示 · 全屏 — no 分享**. |
| 06-display-settings-density-trajectory.png | 显示设置 top: 点云显示 (点大小/着色方式/背景/坐标轴/轨迹 switch) — capture shows 坐标轴 + top of 轨迹 switch. |
| 07-density-and-trajectory-controls.png | Scrolled 显示设置: **轨迹 switch (ON)** + **点云密度** chips **稀疏 0.40m / 标准 0.25m (selected) / 密集 0.15m / 超密 0.08m**; no 显示点数/budget control. |
| 08-density-ultra.png | Tap `超密 0.08m`: overview `原始: 283,385 · 显示: 112,186` — same 283,385 source points, finer voxel density; no PCD reload, camera/pivot/trajectory preserved. |
| 09-density-sparse.png | Tap `稀疏 0.40m`: overview `原始: 283,385 · 显示: 9,443` — whole cloud still covered at coarse density (source stays 283,385). |
| 10-trajectory-hidden-sparse.png | `轨迹` switch OFF + panel closed: gold path is gone from the canvas, but data remains (`hasTrajectory`), overview still shows `轨迹: 208 点`; cloud at 稀疏 9,443. Toggling back ON restores the same path. |
| 11-active-control-speed-only.png | Active replay `控制` panel: **回放速度 5 chips only while capturing** (`0.5× / 0.75× / 1× / 1.5× / 2×`, 0.75× selected), 回放块, 指标, 停止并保存 PCD, 状态/显示/适配/退出全屏; **no 导入测试**; right rail 0.75×; 00:10 / 65,318 pts / 1,009 matches / 166.7 ms. |
| 12-terminal-no-import-no-speed.png | After replay ends (result closed): terminal fullscreen has 控制 + rail only; **no speed readout**, no 导入测试. |
| 13-terminal-panel.png | Terminal `控制` panel: 再次建图 / 查看地图 / 切换模式 + 状态/显示/适配/退出全屏; **no 回放速度 row, no 导入测试**. |
| 14-app-icon-and-version.png | System App info (portrait): **launcher icon is now Capture's blue radar-reticle logo** (copied from Capture's mipmaps/adaptive foreground; in-app `BrandMark` now uses `LoGo.jpg`). |
| L_20261224_115817_H.pcd | Saved map used for post-viewer/density screenshots: 4,534,319 B, `POINTS 283385`, binary, SHA-256 `A28BE8768C06D46E645D93084F3667FC6938C3CEC6A69C1ED8DCA5ACA4B18105`. |
| preview-chunks-excerpt.log | Clean run: 111 preview reads, **93 non-empty incremental chunks** (2,320 → 8,192 pts), total 2,320 → 278,299 (mid), **only 2 fallback `snapshotPcd` calls**; no per-chunk logs in final build (removed after capture). |
| replay-021-telemetry-clean.txt | Clean run `L_20261224_120344_H`: pointReceived 45,798 (97.2%), tracked=true, 279,980 pts / 737 / 28.9 ms, PCD 4,479,839 B. |
| replay-021-telemetry.txt | Run `L_20261224_115817_H`: pointReceived 46,456 (98.6%), tracked=true, 283,385 pts / 742 / 26.3 ms, PCD 4,534,319 B. |
| verification.txt | APK hash, implementation summary, all runs incl. failed ones, tests 240, walkthrough, limits. |

Summary: **建图 home is simple** (no 导入测试, no speed control; replay starts from 文件 → 录包 → 回放测试). **Speed chips appear only while an active replay is capturing** (控制 panel + windowed HUD; right-rail readout while capturing); terminal/idle show none. **文件 supports multi-select + 全选 + batch 分享/删除**. **Launcher icon & in-app brand mark now use Capture's logo**. **PCD viewer's 分享 tool is removed** (适配/显示/全屏 | 退出全屏 only). **Display is controlled by voxel density, not a point-count budget**: all source points are parsed & retained; live preview keeps the cumulative cloud and never halves/evicts old points (no 12k cap); `稀疏 0.40m / 标准 0.25m / 密集 0.15m / 超密 0.08m` is user-selectable at any time (re-samples from the retained full cloud, no PCD reload; camera/pivot/selection/trajectory preserved). **Trajectory is optional** via a `轨迹` switch (default ON; hiding keeps the data & overview fact). Distance colouring (no legend), 3.0× default, right rail, left control, full-screen post viewer remain.

History: 0.20 in `../0.20/`, 0.19 in `../0.19/`, 0.18 in `../0.18/`, 0.17 in `../0.17/`.
