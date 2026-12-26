# Phase 1 benchmark harness (non-product)

Read-only measurement tools for Phase 0.5 / Phase 1. **Not** part of the app
build and **not** part of `flutter test`'s default suite (file name does not end
in `_test.dart`). They live outside `test/` so the normal 338-test regression
suite stays fast; run them explicitly.

## Files

- `phase05_bench.dart` — Phase 0.5 benchmark:
  - `P05_AT`: same-process A/B of the legacy list-based `CameraDistanceColors.at`
    formula vs the optimized implementation (1,000,000 calls, 5 reps).
  - `P05_REAL`: real map `docs/evidence/0.25/L_20261225_074816_H.pcd`
    (279,110 raw / 111,841 display at 超密 0.08 m) + its trajectory.
  - `P05_1M`: synthetic 1,000,000-point PCD
    `build/phase1_bench/synthetic_1m_warehouse.pcd`
    (509,544 display at 0.08 m; 66,069 at `standard` 0.25 m).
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
allocations, host JIT variance). Phase 1 Chunk/Frustum work is not started yet.
