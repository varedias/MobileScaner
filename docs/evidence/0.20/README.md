# 0.20.0 evidence — 回放速度可调（默认 0.75×）· 增量流式连续出图 · 路径/轨迹显示

Device: AVD `Medium_Phone_API_36.1`, **2400×1080 landscape**, SwiftShader. All screenshots are from the 0.20.0 build (format/label/5-chip final); the final release APK was repackaged after the run without visual changes. Full numbers: [`verification.txt`](verification.txt).

| File | What it shows |
|---|---|
| 01-idle-speed-0.75.png | **Idle start card with `回放速度` row**: `0.5× · 0.75× · 1× · 1.5× · 2×`, default **0.75×** selected (blue). Speed can be chosen before importing. |
| 02-replay-075-warmup.png | Replay at **0.75×** (elapsed 00:04, `回放 4663/51666 包`, rail shows `0.75×`). FAST-LIO2 is still initialising, so the light `等待数据输入` placeholder is shown; registration appears once SLAM emits its first preview revision (~3–4 s). |
| 03-replay-075-mid.png | **Continuous mid-replay frame** at 00:11 / `回放 17070/51666 包` / **0.75×**: cloud already at **80,435** registered points, 616 matches, 62.8 ms — built up incrementally instead of jumping every 1–2 s; warm-gold path visible near the pivot. |
| 04-control-speed-panel.png | Tap `控制`: left-docked control panel now contains **`回放速度` chips** (0.75× selected) + replay block + metrics + `停止并保存 PCD`; right rail stays visible with current speed `0.75×`; 00:15 → 111,639 points / 676 matches / 32.3 ms. |
| 05-speed-changed-to-05x.png | **On-the-fly speed change**: tapped `0.5×` while replaying (no restart) — chip moves to 0.5×, right rail reads `0.5×`; 00:18 → 28,264/51666 packets, 140,885 points / 671 matches / 126.7 ms. |
| 06-after-speed-change.png | Control panel closed: rail continues at **0.5×**; 00:22 → 32,408 packets, 165,033 points / 565 matches; cloud keeps growing smoothly. |
| 07-completed-278853.png | Result: `L_20261224_105227_H.pcd`, **278,853** points, 735 matches, 85.3 ms, 用时 00:40; rainbow cloud + warm-gold trajectory near the pivot. |
| 08-post-viewer-trajectory.png | Post PCD viewer: `数据概览` expanded shows **`轨迹: 207 点`** beside the distance-colour fact; warm-gold path is drawn on the canvas; saved PCD 4.26 MB, display 23,238 of 278,853 points. |
| preview-chunks-excerpt.log | Native preview stream excerpt for the run: 141 chunk reads, **113 non-empty incremental chunks** (`n=2321…8192`), total grows 2,321 → 277,171; only **2 `snapshotPcd` fallback calls** (early warm-up), no periodic full-PCD snapshots while streaming. |
| replay-020-telemetry.txt | Final telemetry + replay closed/stopped lines of the fresh 0.75×→0.5× run. |
| L_20261224_105227_H.pcd | Saved map: 4,461,807 B, `POINTS 278853`, binary, SHA-256 `7BA6882C239E2DD7360453DE127335BC04F6AE5A985341CBFC6D588D1E106095`. |
| verification.txt | APK hash, implementation summary, telemetry across runs (0.5× baseline, 0.75× runs, 1.0× diagnostic), on-the-fly speed change, trajectory sidecar, tests 231, emulator walkthrough, limits. |

Summary: **replay speed is user-selectable** (`0.5× / 0.75× / 1× / 1.5× / 2×`; default 0.75× = 50% faster than before, still tracks on this emulator) from the idle card, control panel, HUD/terminal dock, and **can be changed during playback without restarting** (native anchor-preserving `setSpeed`). **Live rendering is incremental**: native `PreviewFrame` deltas are appended to the shared viewer at ~10 Hz (no full-PCD snapshot/parse per frame; fallback only), with a 12,000-point live display cap for cheap repaints and the full 25,000 budget after stop. **The trajectory is back**: tracked poses from the native CSV are drawn as a warm-gold polyline + newest-pose marker during capture and after stop, and a sidecar `..._trajectory.csv` next to the saved PCD lets the post viewer show the same path (`轨迹: N 点`). Distance colouring (no legend), right vertical rail, left control panel, fullscreen post viewer and bottom-right tools are unchanged from 0.19.

History: 0.19 in `../0.19/`, 0.18 in `../0.18/`, 0.17 in `../0.17/`, 0.16 in `../0.16/`, 0.15 in `../0.15/`.
