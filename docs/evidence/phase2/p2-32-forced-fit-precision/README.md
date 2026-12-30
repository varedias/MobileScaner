# v0.51 — 测量 HUD 强制精度按钮（高 / 中 / 低）

> 用户要求“提供转换精度的按钮”，并确认采用“测量 HUD 强制精度：高/中/低”方案：强制按所选档位的带宽和门限拟合与标注，不自动升级或降级。**未真机验证、未提交、未推送 GitHub。**
>
> **v0.52 更新**：测量流程改为“先选平面、再面内选点”，平面锁定不再要求当前射线命中；锁定后平面按精度带宽高亮并淡化其他点，选点吸附到平面带内离射线最近的真实点；俯视/侧视辅助视图已移除。本文件中的强制精度按钮与 `fitForQuality` 语义仍有效。详见 [p2-33-plane-first-two-stage](../p2-33-plane-first-two-stage/README.md)。

## 1. 交互

- 测量 HUD 中，锁定按钮右侧新增 `精度：高` 按钮（key `measure-fit-precision`，icon `tune`）；默认 **高**。
- 每次点击在 **高 → 中 → 低 → 高** 之间循环：
  - 高：±3 cm、内点 ≥60%、RMS ≤3 cm；
  - 中：±5 cm、内点 ≥55%、RMS ≤4 cm；
  - 低：±8 cm、内点 ≥55%、RMS ≤5 cm。
- 所选档位只影响下一次“锁定/切换目标”的拟合；仅改变按钮不重算当前 AUTO 预览。按钮在 `AUTO` 表面模式下显示；锁定/切换状态隐藏，需先点“锁定（解锁）”回到 AUTO 后再换档，避免在已有锁定平面下静默改变精度。
- 切换档位会清除当前失败提示；在页面实例内该选择在解锁、切换表面、数据重载（`SurfaceSnapService.reset()`）后保持；新建页面回到默认“高”。
- 强制档位不通过时**不会**自动尝试更低档：锁定失败、保持 AUTO、原预览不变，只显示所选档位的失败诊断（例如 `表面拟合失败：平面内点比例不足（54/100 = 54% < 60%）`）。用户需手动切到中/低再锁定。
- 强制档位达成时，锁定约束的 quality 就是所选档位，HUD 继续显示对应的 `拟合质量：高/中/低（带宽内比例 / RMS / 点数）`；锁定后的局部几何吸附仍按该档位放宽 RMS/最大点残差上限（与 v0.50 相同）。

## 2. 实现

- `lib/picking/robust_plane_fit.dart`
  - `RobustPlaneFit.fit(..., {quality})` 增加可选标注参数，门限行为不变；
  - 新增 `RobustPlaneFit.fitForQuality(..., quality: ...)`：按匹配 `RobustPlaneFitTier` 的带宽、内点比例、RMS 运行**完整** RANSAC/PCA 并返回带该 quality 的结果，不调用 `fitGraded`、不降级/升级；缺少该档配置时返回失败。
  - `fitGraded()` 的自动最高档逻辑保留，服务层/既有测试仍可用。
- `lib/picking/surface_lock.dart`
  - `SurfaceLockConstraint.tryFromSurfaceRobust(..., {forcedQuality})`：`forcedQuality == null` 用 `fitGraded`，否则用 `fitForQuality`。约束的 `quality / threshold / note` 直接来自所选档位结果。
- `lib/picking/surface_snap_service.dart`
  - 新增公开可空字段 `forcedQuality`（null = 自动最高档，仅服务层保留；重置不清除该偏好）；
  - `_fitLockSurface` 把 `forcedQuality` 传给 `tryFromSurfaceRobust`，锁定与表面切换均生效。
- `lib/ui/library/pcd_viewer_page.dart`
  - `initState` 把服务强制档设为 `高`；
  - `_measureFitQuality` 从服务读取，`_cycleMeasureFitQuality()` 循环高→中→低并在 AUTO 才生效；
  - 在锁定按钮同排加入 `精度：高/中/低` pill（仅 AUTO 表面模式显示）；`measure-fit-precision`。

## 3. 测试

- `test/picking/robust_plane_fit_test.dart` 新增 1 项“forced precision never auto-upgrades or downgrades”：
  - 完美平面强制中/低仍标注中/低、带宽 5/8 cm（不自动升档）；
  - ±7 cm 离散粗糙平面强制高档失败（`lowInlierRatio`）、强制中/低成功且分别标注中/低（不自动降档）。
- `test/files/pcd_measure_test.dart` 更新 v0.50 用例为 v0.51 流程：
  - 默认按钮 `精度：高`；对 7 cm 厚地面先以高档锁定失败，候选标签仍是“表面 …”、锁定按钮仍是“锁定”、显示失败 hint；
  - 点两次精度按钮，按钮依次显示 `精度：中`、`精度：低`；再次锁定成功；
  - 锁定后精度按钮隐藏；HUD note 为 `拟合质量：低`；预览中心 x 位于 3.01–3.07 m（几何吸附而非原始点回退）； confirm 进入第 2 点。
- 原先 v0.50 的分级/几何容差单测继续通过；页面其他锁定场景用干净平面，默认强制高档均成功。切换失败夹具仍是 8/8 50% 双层，全档拒绝。
- 结果：全量 `flutter test --no-pub` **631 pass**（v0.50 为 630，+1）；picking **108 pass**（107+1）；pcd_measure_test 仍为 23 项。

## 4. 验证

- `flutter test --no-pub`：631 pass。
- `flutter analyze --no-pub`：No issues found。
- `dart format --output=none --set-exit-if-changed lib test tool/phase1_bench tool/phase2_bench`：153 files, 0 changed。
- `flutter build apk --debug --no-pub`：成功（`build/app/outputs/flutter-apk/app-debug.apk`）。
- 未真机；用户自行测试。未提交、未推送 GitHub。

## 5. 限制

- 档位阈值仍是工程暂定值（集中在 `kRobustPlaneFitTiers`）。强制档位意味着：干净平面强制“低”也会标注为低、缺少自动升级；粗糙地面强制“高”会明确失败。这是为测试提供的显式控制，不是测量精度保证。
- 强制档位使用该档带宽重新运行完整核心拟合，因此不同档位得到的平面几何可能不同（低档可能把多层/起伏一起纳入平面），并非只改 HUD 文案。
- 只能在 AUTO 表面前换档；已锁定状态需先解锁。未实现锁定中原地重拟合换档。
- v0.50 的其余限制仍在：未做与 AUTO 初始组平面法向的一致性校验；测量结果记录未持久化质量档；低档不能当高精度保证。
