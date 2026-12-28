# v0.43（第五阶段）— 表面约束下的局部平面几何吸附 + 原始点回退

> 用户 2026-12-28 22:12：在 LOCKED 目标表面上做局部几何拟合/射线求交，减少离散原始点依赖；结果字段要求 surfaceId/snapType/confidence/fittingError/supportPointCount；质量检查；回退当前锁定表面原始点，原始点不可靠则明确失败、不切面；测试密度/噪声/视角/倾斜/近并行/出支持/退化/回退；报告误差、不承诺固定毫米精度。

## 1. 模块

- `lib/picking/surface_geometry_snap.dart`（新，纯 Dart，无 Flutter 依赖）：
  - `SurfaceGeometrySnapConfig`、`SurfaceGeometrySnapper.snap(constraint, ray)`；
  - `SurfaceGeometryAttempt`（成功 `SurfacePlaneSnap` / 失败原因 `SurfaceGeometryFailure` + detail + support count）；
  - `SurfacePlaneSnap`：position、局部 `PlaneModel`、center（局部质心）、normal、fittingError（RMS）、maxResidual、supportPointCount、confidence + `SurfaceSnapConfidence` 分量、hullArea、edgeClearance、nearestSupportDistance、rayPlaneSin、localSpacing、meanNearestNeighbor、localRadius、supportDisplayIndices。
- `lib/picking/geometric_pick_result.dart`（扩展）：新增 `GeometricSnapType`（rawPoint/surfacePoint/planeSnap/planeProjection/lockedRawFallback）、字段 `surfaceId`、`snapType`、`fittingError`、`supportPointCount`；原 `kind`/`residualMeters`/`confidence`/`model`/`anchorRawCandidate` 保留。`surfaceId`：AUTO=当前 option surface id；LOCKED/SWITCH 几何/回退=锁定约束的世界几何稳定 key（`lock-…`），不是动态候选 id/下标。
- `lib/picking/surface_snap_service.dart`（修改）：LOCKED/SWITCH 预览从 phase-4“全成员平面直接求交”升级为“**局部几何吸附 → 失败回退当前锁定表面原始点 → 仍不可靠明确失败**”；`SurfaceSnapState.snapNotice`（回退时提示，几何成功为 null）、`isRawFallback`；`SurfacePreviewIssue` 增加 rayIncidenceTooShallow/insufficientLocalSupport/localGeometryDegenerate/localFitResidualTooHigh。
- `lib/picking/surface_lock.dart`：新增 `memberSpacingMeters`（成员最近邻中位数，约束创建时一次 O(n²)）供自适应局部半径；既有世界约束/射线/稳定 identity 不变。
- `lib/ui/library/pcd_viewer_page.dart`：`_surfaceNote` 在 LOCKED/SWITCH 有预览时显示 `snapNotice`（仅回退时非空）；其余 HUD/确认路径沿用 phase 4。
- 未改测量草稿/记录/工具计算；AUTO 仍是表面 anchor（几何吸附仅用于锁定目标表面）。

## 2. 局部拟合与质量检查

1. 以 `lockedConstraint` 为粗模型：粗平面求交得到粗命中；粗 patch 检查；根据锁定表面 `memberSpacingMeters` 取自适应局部半径 `clamp(max(.16, 1.8×spacing), .16, .75)`；不足 4 点时半径 ×1.5 重选一次。
2. 取锁定表面成员中、到粗命中**面内距离 ≤ radius** 的点作为局部支持点；做 PCA 最小二乘平面（协方差 + Jacobi 3×3），得到局部平面法线/中心（质心）/RMS/max residual。
3. 质量门（默认）：
   - 支持点数 ≥ `minSupportPoints=4`（4 点非共线才可用；目标 16 点用于置信度）；
   - `maxFitRmsMeters=.035`、`maxPointResidualMeters=.085`（噪声/曲面/边缘异常点）；
   - 面内分布：最小/最大二维标准差 ≥ `.015 m`、凸包面积 ≥ `.003 m²`（退化/共线/过窄条拒绝）；
   - 射线-平面 `|dir·normal| ≥ minRayPlaneSin=.18`（≈10.4°；接近平行拒绝；真正平行单独原因）；
   - 射线与**局部平面**求交，t>0；交点必须在局部支持点 2D 凸包内（CCW 半平面距离 ≥0），且距凸包边界 ≥ `minEdgeClearanceMeters=.008 m`（边缘/外推保护）；
   - 交点到最近局部支持点 3D 距离 ≤ `.30 m`（避免稀疏凸包内大空洞无限外推）；
4. 置信度（不是只按残差；全部∈[0,1]）：
   `total = .22×support + .18×residual + .15×distribution + .15×density + .12×boundary + .10×incidence + .08×proximity`
   - support：`(count-min+1)/(target-min+1)`；
   - residual：`1 - rms/maxFitRms`；
   - distribution：`sqrt(hullArea)/(2×.16)`；
   - density：`1 - meanNearestNeighbor/.25`（下限 .05）；
   - boundary：`edgeClearance/.05`；
   - incidence：`(sin-minSin)/(1-minSin)`；
   - proximity：`1 - nearestSupportDist/.30`。
   测试验证稠密平面各分量均高、稀疏 4 点 support/density 低、噪声 residual 下降、浅视角 incidence 下降；置信度不参与“通过/拒绝”硬门（门控由上面的质量检查负责），用于结果质量/后续排序或 UI 提示扩展。

## 3. GeometricPickResult 新字段（v0.43）

| 字段 | 含义 |
|---|---|
| `position` | 最终源坐标（几何=局部平面∩射线；回退=锁定表面原始点源坐标） |
| `surfaceId` | 稳定表面身份（LOCKED/SWITCH=`lock-…` 世界几何 key；AUTO=当前 option surface id；旧 raw=null） |
| `snapType` | `planeSnap`（局部几何吸附）/ `lockedRawFallback`（锁定表面原始点回退）/ `surfacePoint`（AUTO anchor）/ `planeProjection`（phase4 兼容）/ `rawPoint` |
| `kind` | 几何吸附=`planeProjection`；回退=`rawPoint`（anchorRawCandidate=该原始点）；AUTO=`surfacePoint` |
| `confidence` | 几何=多因子 total；回退=`0.2+0.6×(1-rayDist/.12)`；AUTO 仍为 auto score |
| `fittingError` | 几何=局部平面 RMS（m）；回退/AUTO=null |
| `supportPointCount` | 几何=局部支持点数；回退=1（单个原始锚点）；AUTO=null |
| `model` | 几何=局部拟合 `PlaneModel`（法线/平面中心=pointOnPlane）；回退=null |
| `residualMeters` | 几何=anchor→交点距离；AUTO 原含义；回退=null |
| `label` | `表面 … · 几何吸附` / `表面 … · 原始点回退` |

## 4. 回退与明确失败（LOCKED/SWITCH）

- 几何失败原因：`insufficientLocalSupport`、`degenerateDistribution`、`fitResidualTooHigh`、`nearParallelRay`、`rayParallel`、`behindCamera`、`outsideLockedPatch`、`outsideLocalSupport`、`nearSupportEdge`、`supportTooDistant`、`noCameraRay`。
- **回退**：仅在**当前锁定表面**的原始点（`constraint.surface.rawCandidates`）中选距当前准星射线最近、且位于射线前方的原始点；要求射线距离 ≤ `rawFallbackMaxRayDistanceMeters=.12 m`。命中 → `GeometricPickResult.rawPoint(... snapType: lockedRawFallback, surfaceId: lockId, surfaceCandidates:[locked surface], supportPointCount:1, confidence:... )`；预览/确认用该原始点源坐标；`SurfaceSnapState.isRawFallback=true`，`snapNotice='原始点回退：<几何失败原因>'`；不自动切换表面。
- **明确失败**：原始点也不可靠（无点/超过 .12 m）→ `preview=null`、`snapResult=null`、`anchorRawCandidate=null`；`previewIssue` 映射（出 patch/局部支持/边缘/过远 → `outsideLockedPatch`；局部不足/退化/残差/夹角 → 对应新 issue）；`previewErrorMessage='几何吸附失败：…；原始点回退不可靠（最近原始点距射线 X m > .12 m）'`；`选点` 灰禁；状态仍 LOCKED（不自动切面/不解除锁定），用户解锁或切其他面。
- SWITCH：目标表面约束 RMS 门（phase-4 `.04 m`）仍先执行；目标几何吸附失败但原始点可靠 → 锁定新面并以回退预览；几何与原始点都不可靠 → 保持 SWITCH、无 preview/旧坐标、原因；rough 目标（全表面 RMS 超门）仍为切换失败（phase-4 widget 测试保持通过）。
- 锁定成功条件（`lockSurface`）：全表面约束 RMS ≤ .04 m，且 `_lockedAttempt` 有可靠预览（几何或合格原始点回退）；两者都失败 → 不锁定，AUTO+hint。
- UI：几何成功无额外 note（HUD 同 phase 4）；回退时 `measure-surface-note` 显示 `原始点回退：<原因>`（v0.43 widget 测试）；失败时原有原因 note + 灰禁；`已锁定 · 表面 i/N` 不变。

## 5. 测试结果

- `test/picking/surface_geometry_snap_test.dart` **9 项通过**：
  - 稠密平面（9×9, .04m）：误差<1e-4 m、fittingError<1e-6、support≥40、confidence>0.75、七因子、置信度分量 total；法线/中心/hull/raySin；
  - 稀疏平面 4 点：几何成功、误差≈0、support=4、confidence 低于稠密且 >0.2，support/density 分量低；
  - 倾斜 30° 平面 + sin 1/.5/.25 三视角：均成功且误差<1e-4 m、正常/斜视/浅视 confidence 递减；sin .05 → `nearParallelRay` 拒绝；
  - 噪声 σ=.01/.02：均过门、fittingError 增、confidence 降、residual 分量降；误差在 <2cm/<4cm 宽松界内（实测见精度报告）；
  - 退化：两条平行线（全局平面有效、局部支持共线）→ `degenerateDistribution`；3 点 → `insufficientLocalSupport`；
  - Service：稠密锁定 → `planeSnap`、稳定 surfaceId、fittingError/support/confidence/model；
  - 局部 bump（全局 lock RMS≈.027<.04，局部 RMS≈.08>.035）→ `lockedRawFallback`，位置=中心 bump 原始点（±.08，不是平面交点）、fittingError null、support=1、snapNotice=`原始点回退：局部拟合残差过大…`；
  - 9×9 边缘外：目标 (.47,.47) 在数据凸包外 → 原始点回退（anchor 是锁定成员、position==anchor）；远处 (.8,0) → 几何+原始点都不可靠 → preview/snapResult/anchor null、注意/原因文本、仍 LOCKED、auto 推荐不变、解锁回 AUTO；
  - 近并行射线 sin=.05：几何拒绝；射线穿过锁定原始点 → raw fallback 锁定成功（position=原始点、非平面交点、fittingError null、notice 夹角过小）。
- `test/files/pcd_measure_test.dart` **18 项通过**（17 + 新 v0.43 1 项）：
  - v0.43 widget：显示点云降采样后中心 bump（±.06）→ 全局约束 RMS≈.039<.04 锁定成功；局部拟合失败 → `已锁定 · 表面 1/1` + note `原始点回退` + `拟合残差`；aux center≈3±.06（原始点，不是 x=3 平面交点）；`选点` 成功；解锁后 note 消失；无异常。
  - 既有 phase-4/3/2/1 测量测试全部保持通过（含 quick tap=选点 0.600m、切换失败禁用确认、单表面、1.3×、G1、选区、P2 特征）。
- 精度：`test/picking/surface_geometry_accuracy_test.dart` **2 项通过**；合成 48 配置 ×12 样本 + 实际 2 个 PCD 样本（各 14 锚点×3 视角）结果见 [accuracy-report.md](accuracy-report.md)。
- 全量 `flutter test --no-pub` → **591 tests all pass**（v0.42 的 579 + 9 几何 + 2 精度 + 1 widget = 12）；`test/picking` **91**；`measure` **18**；`flutter analyze --no-pub` → **No issues found**；`dart format` → **146 files 0 changed**。
- 日志：`logs/full-test-591.log`、`picking-91.log`、`measure-widgets-18.log`、`geometry-snap-9.log`、`accuracy.log`、`analyze.log`、`format-check.log`。
- 兼容性变更：phase-4 LOCKED 的 `snapResult.model` 现在是局部拟合平面（不再是 `lockedConstraint.plane` 同一对象）；`surfaceId` 为稳定 lock key；phase-4 单测断言已相应更新。几何成功结果 `kind` 仍 `planeProjection`、position 仍=射线∩平面；rough 目标切换失败、quick tap 同选点等行为不变。

## 6. 限制（如实）

- 只做**局部平面**几何吸附；不做曲面/圆柱/角点/复杂边缘识别（用户也明确本阶段不做）；曲面/边缘/跨面局部点会因残差/分布/凸包门失败并回退/明确失败。
- 默认阈值/权重是工程初值，未按每个设备/场景自动调参；真实样本参考平面并非外部真值（参考 RMS 中位数 ~9.6–10.3 mm）；真实精度需外部标定/靶标验证；**不承诺固定毫米精度**。
- 实际样本浅视角 sin=.25 时几何误差中位 5.3/9.0 mm，0.21 样本略高于原始最近点（4.8 mm）；几何并非所有视角都优于原始点；质量门目前不按参考误差/置信度回退，只按几何质量门；后续可加置信度/视角门控或融合原始点。
- 置信度权重/参考距离为启发式；未做用户研究/UI 置信度展示；`snapNotice` 只在回退时显示，几何成功 HUD 不显示 confidence 数值。
- 计算：局部支持提取 O(n)，局部拟合 O(k)，局部 NN 密度 O(k²)；`memberSpacingMeters` 在约束创建时 O(n²)（≤512 成员）；每次刷新最多一次几何尝试；未真机/性能基准。
- 仍保留 phase-4 已知限制：轨道 pan 准星射线未做屏幕反投影补偿；P2 特征确认与 AUTO 无可靠表面旧稀疏 raw 回退是显式保留例外。
- 实际 PCD 精度测试为离线测试脚本（自实现最小 binary PCD 读取，样本来自仓库 `docs/evidence`），未使用 Flutter 运行时/真机采集链路。
