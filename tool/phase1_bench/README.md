# Phase 1 benchmark harness (non-product)

Read-only measurement tools for Phase 0.5 / Phase 1. **Not** part of the app
build and **not** part of `flutter test`'s default suite (file name does not end
in `_test.dart`). They live outside `test/` so the normal regression suite
stays fast; run them explicitly. Phase 1 evidence: `docs/evidence/phase1/`.

## Files

- `phase05_bench.dart` — Phase 0.5 benchmark:
  - `P05_AT`: same-process A/B of the legacy list-based `CameraDistanceColors.at`
    formula vs the optimized implementation (1,000,000 calls, 5 reps).
  - `P05_REAL`: real map `docs/evidence/0.25/L_20261225_074816_H.pcd`
    (279,110 raw / 111,841 display at 超密 0.08 m) + its trajectory.
  - `P05_1M`: synthetic 1,000,000-point PCD
    `build/phase1_bench/synthetic_1m_warehouse.pcd`
    (509,544 display at 0.08 m; 66,069 at `standard` 0.25 m).
- `calibrate_chunks.dart` (P1-8) — 13 chunk candidates × 17 camera scenarios
  (orbit global/rot/zoom/perspective, post-origin first-person yaws, live
  device-follow) on real 279k + synthetic 1M; records chunk count / avg / P95 /
  max / build ms / AABB chunk & point cull rates. Writes
  `build/phase1_bench/chunk_calibration.json`. **Calibrated default: fixed
  `cellSizeMeters: 2.0`** (see `docs/evidence/phase1/p1-8.md`).
- `phase1_perf_bench.dart` — `P1_PLAN_REAL/1M`: `PointCloudRenderScheduler.update()`
  ms with default fixed 2 m chunks + realistic frustums (plan only; no colour
  refresh/paint). `P1_LIVE_REAL/1M`: default live device-follow distance path,
  append 8,000 new points/tick for 12 ticks; prints tick avg/p50/min/max and
  counters (`chunkBuildDelta=0`, `fullColorRefreshDelta=0`, `anchorGenDelta=0`,
  `lastIncrementalWriteCount=8000`, anchors/camera frozen). P1-6 baseline A/B
  archive: `docs/evidence/phase1/p1-8/logs/live_baseline_p16_*.log`.
- `synthetic_pcd.dart` — deterministic 1M-point warehouse-shell fixture
  generator (used if `build/phase1_bench/synthetic_1m_warehouse.pcd` is absent).
  The Phase 0.5 baseline/after runs used the fixture copied from
  `build/phase0/synthetic_1m_warehouse.pcd` (Python-seeded); the Dart generator
  produces the same scale/distribution, not bit-identical points.

## Run

```powershell
# each in its own process (memory + JIT comparability)
flutter --no-version-check test --no-pub tool/phase1_bench/phase05_bench.dart --plain-name P05_AT --reporter expanded
flutter --no-version-check test --no-pub tool/phase1_bench/phase05_bench.dart --plain-name P05_REAL --reporter expanded
flutter --no-version-check test --no-pub tool/phase1_bench/phase05_bench.dart --plain-name P05_1M --reporter expanded
```

Output lines start with `P05_AT`, `P05_REAL`, `P05_1M`; logs from the Phase 0.5
run are under `docs/evidence/phase1/phase05/logs/`.

## What is measured / what is NOT

- Environment: Windows host, `flutter test` → Dart **JIT** / `flutter_tester`
  (not AOT/profile). CPU load on the host varied by up to ~2× between process
  runs; Phase 0.5 therefore includes an **interleaved A/B** (baseline worktree
  at `a581b2b` + diagnostic refresh counter only, no behaviour change, vs the
  optimized working tree) and a **same-process** A/B for `at()`.
- `paintMs` = headless `ui.PictureRecorder` recording of
  `PointCloudScenePainter.paint` (Dart matrix transforms, typed-buffer fill,
  `ui.Vertices.raw` + display-list recording). It **excludes Skia
  rasterization, GPU upload, and emulator/device FrameTiming**. It is not FPS.
- `perRefreshMs` = elapsed / `debugDynamicColorRefreshCount` delta during Focus
  toggles (one `_refreshDynamicColors` pass with Focus off; distance mode).
- `poseMs` = elapsed per `updateDevicePose` call; `poseRefreshDelta` is the
  colour-refresh pass count for the loop. Before Phase 0.5 it is 2 per sample
  (`_refreshActive` + explicit duplicate); after it is 1.
- `focusTapMs` = elapsed per `focusAt` (includes 120k-budget CPU pick, Focus
  recount and one colour refresh; includes the pick allocation cost, which
  Phase 0.5 does not optimize).
- `rss` = `ProcessInfo.currentRss` / `maxRss` of the test process; includes the
  Flutter test isolate/VM and uncollected temporary allocations → indicative
  only, not a precise heap measurement.
- `P05_AT` checksum = sum of ARGB over all calls; `same=true` proves the old
  and new formulas output identical ARGB for the 1M-sample sequence. The unit
  test `Phase 0.5 at() is bit-identical ...` checks 10k+ samples incl. stops.

## Baseline vs optimized (Phase 0.5 summary)

See `docs/evidence/phase1/phase05.md` for the full table. Short version:
dedupe removed the 2nd dynamic-colour pass (pose update refreshes 2→1, real
~33.6 ms → ~19.1 ms; synthetic 1M ~136.6 ms → ~71.2 ms in the interleaved A/B),
`at()` became allocation-free and 1.25× faster in the dedicated-loop A/B with
bit-identical output; absolute refresh/Focus targets were **not** met on the
current JIT host (see the report for actual numbers, environment and remaining
bottlenecks: per-point distance/colour arithmetic, 120k-budget picking
allocations, host JIT variance). Phase 1 Chunk/Frustum/render-scheduling/anchor-consistency work is complete; see the next section and `docs/evidence/phase1/`.


> **Phase 2 note (P2-2+)**: static/live `submittedPointCount` is now capped by the
> render-only 25k point budget (`kViewerStaticRenderPointLimit` / interaction
> budget), so Phase 1 P1-8 static plan output (`submitted == display`) is
> historical. Phase 2 live dynamic-display benchmarks & evidence live in
> `tool/phase2_bench/` and `docs/evidence/phase2/README.md`.

## Phase 1 additions (P1-4 / P1-7 / P1-8)

```powershell
flutter --no-version-check test --no-pub tool/phase1_bench/calibrate_chunks.dart --plain-name CAL --reporter expanded
flutter --no-version-check test --no-pub tool/phase1_bench/phase1_perf_bench.dart --plain-name P1_PLAN_REAL --reporter expanded
flutter --no-version-check test --no-pub tool/phase1_bench/phase1_perf_bench.dart --plain-name P1_PLAN_1M --reporter expanded
flutter --no-version-check test --no-pub tool/phase1_bench/phase1_perf_bench.dart --plain-name P1_LIVE_REAL --reporter expanded
flutter --no-version-check test --no-pub tool/phase1_bench/phase1_perf_bench.dart --plain-name P1_LIVE_1M --reporter expanded
```

Headline numbers (Windows host, Dart JIT/flutter_tester, 1200×540; not device
FPS; details & limits in `docs/evidence/phase1/p1-8.md`):

- Plan update (scheduler only): real 279k avg **0.012 ms** / p95 0.019 ms
  (target ≤ 2 ms); synthetic 1M avg **0.026 ms** / p95 0.038 ms (target ≤ 5 ms).
  Orbit global is the heaviest (all 583 / 1048 chunks visible): 0.015–0.021 /
  0.032–0.045 ms avg.
- Live append 8k/tick: real avg **37.18 → 11.48 ms** (P1-6 baseline → P1-7,
  3.24×); synthetic avg **114.47 → 11.60 ms** (9.87×). New path counters show
  zero chunk rebuilds, zero full colour refreshes, zero anchor moves, exactly
  8,000 incremental colour writes per tick; old colours bit-stable.
- Chunk default calibrated to fixed 2 m: real 583 chunks avg 191.8 / P95 811 /
  max 2,738, FP+live AABB point cull avg 57.2%; synth 1,048 chunks avg 486.2 /
  P95 969 / max 1,448, cull avg 78.2%. Orbit whole-map framing culls ~0% by
  design. Auto-cbrt remains opt-in via `cellSizeMeters: null`.
