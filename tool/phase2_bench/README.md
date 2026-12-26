# Phase 2 benchmark harness (non-product)

Read-only measurement tools for **Phase 2 — live mapping dynamic display** (plus
picking/selection). Not part of the app build; not in `flutter test`'s default
suite. Evidence & full tables: [`docs/evidence/phase2/README.md`](../../docs/evidence/phase2/README.md).

## Files

- `live_display_bench.dart` — **live 10 Hz dynamic display** workload on the
  accepted datasets (real 279k / synthetic 1M): live follow first-person at
  origin + initial display set as raw source; each of 8 ticks = append 8,000
  new raw points + move device pose +0.5m (`updateDevicePose`) + append a
  trajectory pose + one headless `PointCloudScenePainter.paint`
  (`ui.PictureRecorder`). Reports `appendAvg`, `poseAvg`, `trajAvg`,
  `paintAvg/Max`, `tickAvg/Max`, submitted/stride, `fullColorDelta`,
  `anchorGenDelta`, RSS and settle paint. Used P2-1→P2-5 A/B (same host/script);
  P2-1 baseline worktree was `b804612`. **JIT/headless, not device FPS.**
- `pick_selection_bench.dart` — same-process A/B of legacy allocation-based
  projection/pick/selection vs P2-4 zero-allocation scratch path, with exact
  result parity checks. Real 279k origin-first-person; synthetic 1M Orbit.
  Not a device latency claim (phone P2-0 baseline: pick 41.39ms / selection
  `selection_finish` 18.01ms, not re-run per user steer).

Phone P2-0/P2-1 probe baseline is under `docs/evidence/phase2/p2-0/`
(`scripts/` has `phone_reg.py`, `phone_driver.py`, `phone_parse.py`; P2-0 also
has the opt-in `PT_PERF_PROBE` probe in `lib/viewer/viewer_perf_probe.dart`).

### Phase 2.7 additions (live stability + smoothing)

- `live_stability_bench.dart` — temporal stability / churn bench (P0 baseline & P1
  verification): 8 ticks, 8k new raw points/tick in the visible frontier, moving
  follow pose; compares actual `debugSubmittedDisplayIndices()` sets across ticks
  (`oldRetention`, candidate-scoped `oldCandidateRetention`, `Jaccard`,
  `oldDropped`, `newShown`, stride/chunk changes); `combined` vs `pose_only`.
  Run: `--plain-name STAB_REAL_COMBINED / STAB_REAL_POSEONLY / STAB_1M_COMBINED /
  STAB_1M_POSEONLY`.
- `alpha_fade_probe_test.dart` — feasibility probe for P2: rasterises a
  `drawVertices(BlendMode.dst)` quad with vertex alpha 255/128/32/0 and prints the
  center pixel (proves per-vertex alpha works; not part of product tests).
- Stability results: P0 real candidate retention 0.644 → P1 0.956; synth 0.314
  → 0.941; pose-only 1.000. Tuning: `PT_LIVE_FRONTIER_PERMILLE` (default 100 =
  10%); `PT_LIVE_COLOR_INTERVAL_MS` (default 200); `PT_STATIC_POINT_LIMIT` /
  `PT_INTERACTION_POINT_LIMIT`. P2 smoothing test: `test/viewer_live_visual_smoothing_test.dart`;
  P1 tests: `test/viewer_stable_submission_live_test.dart`, scheduler group P2.7.
  See `docs/evidence/phase2/p2-7-p0|p1|p2/README.md`.

## Run

```powershell
flutter --no-version-check test --no-pub tool/phase2_bench/live_display_bench.dart --plain-name LIVE_REAL --reporter expanded
flutter --no-version-check test --no-pub tool/phase2_bench/live_display_bench.dart --plain-name LIVE_1M --reporter expanded
flutter --no-version-check test --no-pub tool/phase2_bench/pick_selection_bench.dart --plain-name PICK_REAL --reporter expanded
flutter --no-version-check test --no-pub tool/phase2_bench/pick_selection_bench.dart --plain-name PICK_1M --reporter expanded
```

Tuning defines (used only for experiments; defaults are in `viewer_settings.dart`):

- `--dart-define=PT_STATIC_POINT_LIMIT=25000` — persistent render-only point budget.
- `--dart-define=PT_INTERACTION_POINT_LIMIT=25000` — gesture LOD budget.
- `--dart-define=PT_LIVE_COLOR_INTERVAL_MS=200` — live-follow colour/anchor cadence.
- `--dart-define=PT_PERF_PROBE=true` — opt-in PTPERF FrameTiming/stage prints (profile/phone baseline only).

## Headline (headless JIT; not device FPS; details/limitations in evidence)

| metric | real 279k | synthetic 1M |
|---|---:|---:|
| live tick avg (P2-1 baseline → P2-5) | 41.87 → **22.50 ms** | 231.38 → **47.83 ms** |
| live pose avg (P2-1 → P2-5) | 21.66 → **4.19 ms** | 86.97 → 13.14 ms* |
| live paint avg (P2-1 → P2-5) | 8.70 → **7.73 ms** | 127.14 → **22.71 ms** |
| live append avg (P2-1 → P2-5) | 10.54 → 10.52 ms | 16.73 → **11.93 ms** |
| live full colour passes / 8 ticks (P2-1 → P2-5) | 8 → **1** | 8 → **2** |
| live RSS MB (P2-1 → P2-5) | 235 → 209 | 523 → 401 |
| pick legacy → new (headless) | 6.188 → **2.040 ms** (3.03×) | 15.943 → **7.530 ms** (2.12×) |
| selection legacy → new (headless) | 5.333 → **2.259 ms** (2.36×) | 31.076 → **25.715 ms** (1.21×) |

`*` synth pose P2-3 was 10.37 / P2-5 13.14 — within timer/host noise; not claimed
as improvement. Headless single-run 8 ticks, JIT, noisy; use relative trends +
counters + tests. No phone re-test after P2-1 per user steer; 5M+ untested.
