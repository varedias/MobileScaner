# v0.49 — 稳健平面锁定：完整局部点云 + 确定性 RANSAC + 内点质量门

> 用户反馈：即使对很密集的数据执行“锁定”，仍会出现拟合失败。用户已批准“稳健平面拟合 + 完整局部点集 + 内点质量评价”的策略；本轮**不推送 GitHub**。

## 1. 根因

旧生产锁定路径（不是 Jacobi/PCA 数学实现本身）有三个结构性弱点：

1. **点集被屏幕候选池限制**：页面只传入准星 16 px、最多 512 个候选；后续分组、锁定拟合、局部吸附、原始点回退都局限于此。近距离/高密度时 16 px 可能只覆盖很小面积，点密不等于平面展布足够；超过 512 时还会按屏幕距离截断。
2. **分组没有法向约束**：`SurfaceGroupingService` 按深度差 + 3D 连通性分组。默认显示间距 0.08 m 时聚类半径可达约 0.19 m，墙角/边缘两侧点容易同组。随后对整组做普通最小二乘 PCA，混入另一面会直接拉高 RMS。
3. **质量门对离群点/单个坏点过于敏感**：全局锁定要求所有成员 PCA RMS ≤ .04 m；局部吸附要求所有入选局部点 RMS ≤ .035 m 且最大残差 ≤ .085 m。一个突起、边缘点或相邻平面点即可拒绝健康平面；密集场景反而增加边缘混入概率。旧提示只有笼统“拟合质量不足”。

## 2. 实现

### 2.1 确定性稳健平面拟合

新增 `lib/picking/robust_plane_fit.dart`：

- 固定 LCG 种子生成确定性三点平面假设（最多 768 次），无随机状态/时钟依赖；
- 默认内点阈值 0.03 m、最少 4 点、内点比例 ≥ 60%、内点 RMS ≤ 0.03 m；
- 候选平面另须通过距锁定种子 ≤ 0.12 m 的门，避免局部 patch 内较大背景平面压过准星目标；
- 排序同时考虑内点数与 0.10 m 面内覆盖格数（`count × (1 + occupiedCells)`），避免致密小点簇胜过更广的平面；
- 对内点做 3 轮“分类 → PCA 精修”，只按内点计算 RMS/P95/max residual；要求平面内最小展布 ≥ 0.015 m、覆盖格 ≥ 4；
- 结果完整记录 `inputCount/inlierCount/inlierRatio/rmsMeters/p95ResidualMeters/maxResidualMeters/coverageCells/inPlaneStdMin/Max`。

### 2.2 锁定前重取完整局部 display 点

- `PointCloudViewerController.localPickCandidatesAroundSource()`：按源世界球半径扫描**完整 display 点集**（不受 25k/300k 渲染预算、提交 LOD 影响；仍尊重当前选区与全局密度），返回含真实 `displayIndex` 的候选。
- 生产 `SurfaceSnapService` 的锁定/切换在拿到控制器时，以目标锚点为种子，按 `spacing × 4`、clamp 到 0.25–0.50 m 重取局部 patch，不再受 16 px / 512 个候选限制。无控制器（纯服务单测）时仍可用所选组点集。
- 原始 `.zz`、显示点集、渲染预算都未被保存/改写；锁定只改变拟合与预览/测量采用的点集。

### 2.3 锁定快照只保留内点

- 新增 `SurfaceLockConstraint.tryFromSurfaceRobust()`，生产 `lockSurface` / 切换动作使用它；旧 `tryFromSurface` 保留供已有底层几何/精度测试兼容，不参与生产锁定。
- 锁定 `SurfaceCandidate` 改为**内点快照**（平面模型、内点成员、内点 id），所以预览、测量确认、原始点回退都不会再访问被排除的边缘/凸起点。
- 单独保存原选中组的 `associationDisplayIndices` 用于表面标签/切换重叠匹配；内点可包含完整局部 display 点而不破坏表面编号/关联。
- `SurfaceSnapPreview` 带原组关联 id，页面“其它表面”过滤仍正确；状态机 AUTO/LOCKED/SWITCH 的语义与稳定性 identity key 保持。
- 锁定/切换失败时消息带具体原因与数值（例如内点比例、覆盖不足、RMS 超限），不再只有笼统“拟合质量不足”。成功时约束对象保留完整内点诊断字段。

## 3. 验证

- 新增 `test/picking/robust_plane_fit_test.dart`（6 项）：675 点密集带 50 离群点仍锁定正确平面且 RMS <6 mm、角点混合平面取主导平面不取平均、致密点簇不压过宽平面、种子门优先准星前表面而非更大的背景面、随机非平面拒绝、共线拒绝；并验证相同输入+种子输出一致。
- 新增 `test/picking/local_patch_query_test.dart`（1 项）：961 个 display 点的局部查询可返回超过 512 个点，半径过滤/displayIndex 唯一。
- 更新原“局部 bump 导致原始点回退”用例为新的正确行为：稳健拟合排除中央 9 个 ±0.08 m 凸起点，外圈 72 个健康点锁定平面，预览/确认落在真实平面上；粗糙/无法找到一致平面的目标仍拒绝且切换不保留旧坐标。
- 结果：picking 全部 **102 pass**；全量 `flutter test --no-pub` **624 pass**；`flutter analyze --no-pub` **No issues found**；`dart format --output=none --set-exit-if-changed lib test tool/phase1_bench tool/phase2_bench` **153 files, 0 changed**；本地 `flutter build apk --debug --no-pub` 成功（仅在并发 analyze+build 时一次无关的 live color cadence 时序断言波动；该测试单跑与随后串行全量均通过）。
- 未做：真实手机/用户本次失败的密集 PCD 上锁定成功率对比；GitHub 推送（用户明确要求本轮不推）。

## 4. 已知限制

- 平面模型仍只是局部平面；明显双平面各占近半时会按内点比例/RMS/展布门拒绝或选主导面，不提供多平面联合模型；曲面/角点/圆柱不在本轮范围。
- 0.03 m 内点阈值、0.60 内点比例、0.12 m 种子门、0.10 m 覆盖格等为工程默认，需按真实设备和场景噪声标定；场景噪声更大时可能偏严。
- 成功锁定后的内点统计保存在 `SurfaceLockConstraint`，UI 仅在失败提示中直接显示具体原因；成功的持续数值展示/调试面板未做。
- 生产锁定路径使用完整局部 patch，但 AUTO 候选选择/分组仍是原来的 16 px 池；只有点“锁定”/切换时重新扩大取点，未改变用户挑选表面时的候选逻辑。
