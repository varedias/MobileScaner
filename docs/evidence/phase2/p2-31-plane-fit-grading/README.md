# v0.50 — 平面拟合质量分级（高 / 中 / 低）

> 用户 2026-12-29 要求：先对拟合质量设置分级，当前主要目的是自己测试这个功能。**本轮不推送 GitHub，未真机验证。**
>
> **v0.51 更新**：测量页面新增强制精度按钮（默认高，可切中/低）；页面默认把 `forcedQuality` 设为高，不再使用本页描述的自动最高档选择。`fitGraded` 自动分级仍保留在服务层/测试；页面 HUD 及几何吸附按所选强制档工作。详见 [p2-32-forced-fit-precision](../p2-32-forced-fit-precision/README.md)。

## 1. 背景与目标

1 GB 长录包地面样本的实测显示：最终 PCD 的局部地面点密度充足，但相对 3 cm 单平面门槛存在大量厚尾（局部内点比例中位约 0.44–0.55，约 8 成地面斑块低于 60%）。直接放宽 60% 会接受明显混合面，继续固定 60% 又让大量真实地面无法锁定。因此改为**平面几何仍由最紧的 3 cm 核心拟合，按局部一致程度分高/中/低三档接受并显示统计**，先服务于功能测试。

## 2. 默认分级策略（工程暂定，可调）

| 档位 | 点-平面带宽 | 最低内点比例 | 内点 RMS 上限 | 锁定后局部吸附 RMS 上限 | HUD |
|---|---|---:|---:|---:|---|
| 高（高精度） | ±3 cm | 60% | 3 cm | 3.5 cm（原值，不变） | `拟合质量：高` |
| 中（中等） | ±5 cm | 55% | 4 cm | 5 cm | `拟合质量：中` |
| 低（粗略） | ±8 cm | 55% | 5 cm | 8 cm | `拟合质量：低` |

- 判定顺序为高 → 中 → 低；每档要求该带宽内点数占**局部查询范围内全部有限点**的比例达到门槛，同时通过 RMS、覆盖格（≥4，格宽 10 cm）和面内最小展布（≥1.5 cm）检查。
- 局部吸附最大点残差上限变为 `max(8.5 cm, 带宽 × 1.5)`：高/中仍为 8.5 cm，低为 12 cm。高等级与旧（无 quality）约束保持原吸附行为。
- 锁定服务不再用旧的 4 cm 总 RMS 上限否决已分级约束；该 4 cm 门仅保留给旧的全点 PCA 约束。分级约束的 RMS 由各自档位门检查。
- 锁定平面与质心**始终来自 3 cm 核心 RANSAC + PCA 精修**；中/低档只扩大一致性统计与锁定快照的内点集合，不另拟合一个更厚/更斜的平面。
- 成功锁定后约束保存 `quality / qualityThresholdMeters / inlierRatio / inlierCount / inputCount / planeRmsMeters / coverageCells`；HUD 持续显示类似：
  `拟合质量：中（5cm内 66%，RMS 2.5 cm，265/400点）`
  解锁后该提示消失。原始点回退时，等级提示与回退原因同时显示。
- 所有档位都不过时，失败原因列出各档诊断，例如：
  `3 cm 内 54% < 60%；5 cm 内 54% < 55%；8 cm 内 RMS 0.0509 m > 0.05 m`

## 3. 1 GB 地面校准（近似复现，仅用于定档）

对象为旧完整地图 `registered.bin`（10,758,023 点，当前快速结果 10,758,005 点，差 18 点；轨迹约 379 s / 640 m / 约两圈）。Python 近似：0.08 m 显示体素、3 cm 核心 RANSAC（固定种子、种子门 0.12 m）、按内点数×覆盖格评分、对核心内点 PCA 精修，未逐项复刻生产精修细节。地面类斑块按局部法向 `|nz|>0.9` 选取。

| 局部球半径 | 地面类斑块数 | 高档累计通过 | 中档累计通过 | 低档累计通过 | 8 cm 带内 RMS ≤5 cm |
|---|---:|---:|---:|---:|---:|
| 0.32 m | 192 | 32.3% | 69.8% | 88.0% | 100% |
| 0.50 m | 197 | 16.8% | 49.2% | 71.1% | 100% |

（3/5/8 cm 带内 RMS 中位：0.32 m 半径分别 1.43 / 2.07 / 3.05 cm；0.50 m 半径 1.48 / 2.20 / 3.03 cm。）实际生产半径由候选间距 ×4 并 clamp 到 0.25–0.50 m，随选区/显示密度而变，因此上表是覆盖范围区间而非单点承诺。**分级只表示局部几何一致程度，不承诺对应 cm 级测量精度。**

## 4. 实现

- `lib/picking/robust_plane_fit.dart`
  - 新增 `PlaneFitQuality`、`RobustPlaneFitTier`、默认 `kRobustPlaneFitTiers` 与 `RobustPlaneFit.fitGraded()`。
  - 严格单档 `RobustPlaneFit.fit()` 保留原语义，原有底层测试不变。
  - 核心定位后用每个档位的带宽重新分类残差、计算比例/RMS/覆盖/展布并返回通过的最高档；平面/质心不因档位重拟合。
- `lib/picking/surface_lock.dart`
  - `tryFromSurfaceRobust` 改用 `fitGraded`；约束保存 planefit quality 及带宽；新增 `qualityNote` 供 HUD 使用；旧 `tryFromSurface` 的 `quality=null`，不显示等级。
- `lib/picking/surface_snap_service.dart`
  - 新增 `_withinLockRms`：有 quality 的约束按分级自身门限（已由 fitGraded 校验），旧约束继续用 4 cm 门；锁定与切换均适用。
- `lib/picking/surface_geometry_snap.dart`
  - 锁定后局部 PCA 的 RMS/最大残差上限按约束等级自适应，confidence 的 residual 因子使用同一有效上限，避免低/中档锁定成功后立刻因 3.5 cm 旧门退回原始点。
- `lib/ui/library/pcd_viewer_page.dart`
  - 测量状态条在 LOCKED 且存在预览时显示 `qualityNote`；与既有的原始点回退 notice 合并显示。

## 5. 行为变化与测试

- 新增 6 项测试：`robust_plane_fit_test.dart` +4（清晰平面→高；7 cm 离散厚度→中；7.2 cm 第二层只过高/中失败、低档通过；54/46 且 16 cm 间隔、随机、共线均拒绝）；`surface_geometry_snap_test.dart` +1（低档约束局部 RMS≈3.6 cm，超过旧 3.5 cm 门但在低档 8 cm 带内，仍走几何吸附而非原始点回退）；`pcd_measure_test.dart` +1（7 cm 厚地面锁定，HUD 显示等级/带宽/RMS，预览为几何。
- v0.48 局部凸起用例追加断言：质量=高、HUD 显示 `拟合质量：高`，其余锁定/预览行为不变。
- 旧“5/9 点同层 + 4/9 点错开 16 cm”粗糙目标在 60% 旧门失败，但在新中档（5 cm 带内 55.6% ≥55%）会以**中档**锁定。这是分级放宽的预期行为，因此两张切换失败回归夹具改为 8/8（50/50、16 cm 间隔）以确保所有档位都拒绝：`surface_snap_service_test.dart` 的 `_roughBack` 改为 4×4；`pcd_measure_test.dart` v0.42 目标改为 4×4 8/8。
- 50/50 双层、54/46 且间隔 16 cm、随机立方点云、共线点集在默认三档下全部拒绝；随机/共线另由严格 `fit()` 用例覆盖。
- 全量 `flutter test --no-pub`：**630 pass**（v0.49 为 624，+6）；picking 全套 **107 项**（102+5）；`pcd_measure_test.dart` 23 项。

## 6. 验证记录

- 全量测试：630 pass。
- `flutter analyze --no-pub`：No issues found。
- `dart format --output=none --set-exit-if-changed lib test tool/phase1_bench tool/phase2_bench`：153 files, 0 changed。
- `flutter build apk --debug --no-pub`：成功（`build/app/outputs/flutter-apk/app-debug.apk`）。
- 未真机；用户自行测试。未提交、未推送 GitHub。

## 7. 已知限制

- 0.03/0.05/0.08 m 与 60%/55%/55% 是本次基于 1 GB 地面近似统计的暂定值，不是设备标定结论；全部集中在 `kRobustPlaneFitTiers`，便于后续调整。
- 等级衡量“相对核心平面的局部一致性”。两层点若共同落入同一 3–8 cm 带，可能被相应档位接受；不是独立的多层/漂移检测器。
- 尚未增加与 AUTO 初始组平面法向的一致性校验；局部球内更大且通过种子门的相邻主导平面仍可能胜出。测试中要留意锁定后的平面方向是否正是目标表面。
- 等级显示只在锁定状态；测量结果记录尚未持久化质量档。几何吸附 confidence 只通过残差因子使用分级上限，未额外设置低置信度上限。
- 等级用于本次功能测试，不代表高精度测量保证；低档 8 cm 带内积分有平均多层/起伏的风险，后续如需正式使用应做真机标定、按质量档展示置信度并限制可用的测量工具。
