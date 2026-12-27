# v0.36 — G1 几何/面积/体积/截面：角度、面积、OBB/AABB、高度场体积、截面

> 用户 2026-12-27 17:55 审计后授权：「G1 可以做这五项，高度场的方案接受，口径可以，默认 OBB，本轮先只做内存记录，UI 可以」。
> 本文件记录 G1 实现范围、口径、交互、测试与限制。**未做持久化/导出、房间/墙面等 G2 内容**。

## 1. 本轮交付（5 项）

| 工具 | 输入 | 结果 | 记录/覆盖 |
|---|---|---|---|
| **角度** | 3 点（第 2 点为顶点） | 夹角 0–180°、补角；零长度退化 → `—` | 完成自动记录；overlay 两边+顶点+角度标签 |
| **面积** | ≥3 点闭合多边形（点 `完成`） | 3D 面积（Newell）、水平投影面积、周长/边长、PCA 平面度 RMS/最大偏差；非平面标记 `非平面`；自交拒绝；共线/退化提示 | 完成记录；overlay 边线+低透明填充+顶点序号+面积标签 |
| **OBB/AABB 体积** | 当前选区（若有）否则全部 display 点 | 水平 2D 凸包 + 旋转卡壳最小外接矩形 → 长×宽、yaw（长轴，相对投影 +X，[0,180)）；高度沿 up 取 1%–99% 分位（并保留 raw min/max）；OBB 体积、底面积；**AABB 对照**（e1/e2×raw 高度） | 方法标签 `OBB`；overlay 12 边线框+体积标签 |
| **高度场体积** | 当前选区/全部 display；基准：水平（自动 5% 低分位，可 ±5cm 手动）/三点基准面 | 网格默认 **8cm**（可选 5/10/15cm）、顶部 90%（可选 最高/中位）；输出上方/下方/净方量、投影面积、足迹面积、覆盖率、最大/平均高、有效格数；覆盖率 <60% 标 `采样不足` 短提示+detail 警告；`点云过少` 等 warnings | 方法标签 `高度场`；detail 含覆盖/基准/网格/顶部；overlay 足迹凸包+体积标签 |
| **截面** | 全部 display 点；轴 X/Y/Z；位置默认轴范围中点，±5cm 步进；厚度 3/5/10cm（默认 5cm） | slab 内点；截面平面 2D 凸包面积、宽/高、周长、点数；3D 高亮切片点（≤1200 采样）+ 轮廓线 + 实时预览 | `计算` 记录；detail 含轴位置/厚度/宽高 |

## 2. 口径（与审计方案一致，并记录实现选择）

- **坐标系**：源世界坐标（米）；`up` = 现有 `_viewer.upSource`（轨迹重力优先，回退 +Z）。
- **数据源**：`PointCloudViewerController.measurementSourcePoints(selectedOnly: ...)` 返回**完整 display 点**（`viewerToSource` 转源坐标；不用 25k submitted/LOD）。选区存在 → 仅选区内点作为范围；否则全部。**测量不改渲染/数据/选区/Focus**。
- **角度**：`acos(clamp(u·v/(|u||v|),-1,1))`；补角=180−angle；任一光线 <1e-9 → degenerate（0/0，label `—`，detail `无法计算角度`）；180° 共线合法。
- **面积**：顶点按点选顺序；Newell（相对质心/原点）3D 面积；水平投影 = 投影到垂直 up 平面后的 shoelace；周长/边长含闭合边；PCA 协方差 + Jacobi 最小特征向量平面；RMS/max 顶点到平面距离；阈值 `max(0.05, 0.02*sqrt(area3d))`；超过 → `非平面`（仍给结果，UI 短提示 `非平面，面积为近似`）；自交（拟合平面 2D 投影非相邻边相交）→ UI 拒绝并提示 `选区自交`；<3/面积≈0 → degenerate。
- **OBB**：e1=+X 投影到水平面（退化用 +Y），e2=up×e1；2D Andrew 凸包；旋转卡壳/枚举最小面积矩形（长≥宽）；高度按 up 的 1%/99% 分位线性插值；`V=L×W×H`；AABB = e1/e2 全范围 × up raw 高度范围；`corners[0..3]` 底（robustMinHeight）(-u,-v),(+u,-v),(+u,+v),(-u,+v)，`[4..7]` 顶同样顺序；yaw ∈ [0,180) 长轴从 e1 向 e2。水平方向离群点会扩大 hull（预期）；垂直离群点被分位抑制。点数不足/无效 → null → UI `点数不足`。
- **高度场**：
  - 水平基准：`horizontalBase` 显式值 → manual；null → 5% 分位自动。三点基准：过 3 点平面，法向取向 up 同向；高 = 相对基准面的有符号法向距离；三点基准有效时优先于水平。无效三点（共线/非有限）**回退水平**并在 warnings/detail 标 `三点基准无效`（UI 不把它当计算失败；detail 可见）。
  - 基准坐标：a/b 在基准平面，n 指向 up；格 = floor(u/grid), floor(v/grid)；每格取 h 的 `topPercentile`（默认 90%）作为顶部；要求 ≥1 点。
  - 足迹：范围点 (u,v) 的 2D 凸包；足迹格 = 格中心在凸包内/边界；有效格 = 有点的格；`coverage = clamp(valid/footprint, 0,1)`（边界格可能使原始比 >1）。
  - `V_above = Σ max(h,0)·cellArea`；`V_below = Σ max(-h,0)·cellArea`；`net = above - below`；`projectedArea=valid·cellArea`；`footprintArea=footprint·cellArea`；`maxHeight`/`meanHeight` 为有效格顶部高（有符号，相对基准）；`maxHeight` 对坑为负。
  - 默认网格 **8cm**（对齐 0.08m 体素，避免假精度/低覆盖）；可选 5/8/10/15cm；顶部 90%/最高/中位；覆盖率 <60% → `lowCoverage`、warnings 含 `采样不足`；`pointCount<10 || validCellCount<4` 加 `点云过少`；valid=0 → null → UI `采样不足`。detail 示例：`高度场 · 上方 1.000 m³ · 下方 0.000 m³ · 覆盖 100% · 投影 2.00 m² · 基准 自动 0.000 m · 网格 8 cm · 顶部 90%`。
- **截面**：轴 X→(Y,Z)、Y→(X,Z)、Z→(X,Y)；slab `|p[axis]-position| ≤ thickness/2 + 1e-9*scale`；2D 凸包面积/宽/高/周长；`hullPoints` 源 3D 有序开环；`slicePoints` 源 3D 采样 ≤1200；无点/面积≈0 → null → UI `截面无点`。
- **记录**：`MeasureRecord`（id、tool、name、value、detail、data payload）；**仅内存**（页面会话内保留；离开页面丢失；不写 sidecar/不导出）。名称按工具分别计数：`长度 1`、`角度 1`、`面积 1`、`体积 1`、`截面 1`…；id 全局递增；删除/撤销/清空沿用原逻辑（撤销优先撤草稿点，否则撤最后一条记录）。退出测量仍清空选区/草稿/预览，但已生成记录留在页面内存（与之前长度行为一致）。

## 3. UI（保持紧凑 HUD，无教程长文）

- 现有 **测量小悬浮窗**顶部新增工具 chips：`长度 / 角度 / 面积 / 体积 / 截面`（`measure-tool-*`）；无占位/禁用工具。
- 点选类工具（长度/角度/面积、高度场三点基准）使用现有左上雷达、十字准星、`选点` FAB（`measure-confirm`）与 `换一个`；状态胶囊按工具显示：`角度 2/3`、`面积 2`、`基准 2/3`、`OBB`/`高度场`、`截面 X`。
- **面积**：≥3 点后底部中央出现 **`完成`** 小胶囊（`measure-finish`）→ 校验/记录/清草稿；自交 → `选区自交`；非平面 → 记录后短提示 `非平面，面积为近似`。
- **体积**：小窗内方法 chips `OBB` / `高度场`；`范围 选区 N 点`/`范围 全部 N 点`（`measure-volume-range`）；OBB 显示 `高度取 1%–99% 分位，AABB 对照`；高度场参数：`水平`/`三点`（`measure-height-base-horizontal`/`-3pt`）、基准 `自动`/±（`measure-height-base-value`、`-dec/-inc/-auto`）、网格 5/8/10/15cm（`measure-height-grid-*`）、顶部 90%/最高/中位（`measure-height-top-*`）、基准点 `基准点 N/3`；`计算` 按钮（`measure-calc`）+ 右下 `计算` FAB（`measure-calc-fab`，与选点 FAB 互斥切换）。三点基准选满 3 点前 FAB 为 `选点`，满 3 点变 `计算`。无点/点数不足/采样不足/先选基准点 → 短提示。
- **截面**：轴 X/Y/Z（`measure-section-axis-*`）、位置 `X 1.00 m` ±5cm（`measure-section-position`、`-pos-dec/-inc`）、厚度 3/5/10cm（`measure-section-thickness-*`）、切片点数 `N 点`（`measure-section-count`）、`计算`；切换工具/调参自动重算预览（同步）。**无拖动滑杆**（本轮用 ±5cm 步进；原方案“滑动/±”取 ± 实现，如需滑杆后续补）。
- **overlay**：历史/当前类型分派绘制：长度线、角度两边、面积边线+填充、OBB 线框、高度场足迹、截面切片点+凸包；选区预览/雷达/十字仅点选工具显示。体积/截面不显示十字/雷达/候选，页面更干净。
- 选区/继续选（交集）、FOV、漫游速度/复位、小窗开关等 v0.35 行为不变；选区仍右侧中部；`完成` 放底部中央避免与右侧选区组/选点 FAB/D-pad 重叠。
- 结果：右上胶囊显示最新 `name · value`；小窗内 `measure-result-name/value/detail`、`measure-record-*` 列表/删除/撤销/清空/退出；`measure-result-value` 对面积/体积/截面为 `m²`/`m³`/`m²`，角度 `°`。

## 4. 算法实现与测试

- 新增 `lib/measure/g1_geometry.dart`（纯 Dart：dart:math + vector_math；无 Flutter）与 `test/measure/g1_geometry_test.dart`（**71 项**）。
- 测试覆盖：格式/非有限；角度 90/180/0/60/退化；面积 4×3=12、旋转 3D 不变/水平投影 cosθ、非平面/自交/共线/重复/up 覆盖；OBB 30° 旋转盒≈2×1×0.5 体积≈1、垂直离群分位、翻译、yaw、AABB、corners 顺序、非法输入；高度场 4×3×0.5 顶面≈6 m³、自动/手动基准、坑负体积、基准平移不变、三点斜基准≈4 m³、网格 5/8/10cm 稳定、洞→低覆盖警告、点云过少、无效输入；截面 2×1≈2 m²、X/Y/Z、厚度/采样上限/空 slab/非法轴。
- 新增 `lib/measure/measurement_models.dart`（工具/方法枚举 + `MeasureRecord`）。
- 新增 widget 测试 2 项（测量共 9 项）：角度 45°+面积 12 m²（完成按钮）；OBB≈1 m³、高度场 8cm/90%≈1 m³、三点基准≈1 m³（选 3 点→计算 FAB）、选区范围 OBB、截面 X 中段厚 10cm≈0.5 m²、记录/删除/详情。
- 全量 **481 tests all pass**（408 + 71 geometry + 2 widget）；`flutter analyze --no-pub`：No issues；`dart format`：**119 files 0 changed**（新增 3 个源文件）。
- 日志：`logs/full-test-481.log`、`logs/g1-geometry-71.log`、`logs/measure-widgets-9.log`、`logs/analyze.log`、`logs/format-check.log`。

## 5. 限制与未做（请知悉）

- **本轮仅内存记录**：不写 sidecar、不导出 CSV/JSON/PNG/PDF；离开 PCD 页记录丢失；重进测量页保留本页会话内记录（同原长度行为）。持久化/导出建议 G2。
- **同步计算**：体积/高度场/截面在 UI isolate 同步执行；真实 112k/合成 1M 的手机耗时**未基准/未真机**；1M 级可能需要 isolate/进度（下一轮优化；功能正确性已由合成测试覆盖）。
- **无真机**：手势、性能、观感仅 widget 测试 800×360（含 1.3× 既有布局）；未真机卷尺对照。
- **截面**：位置用 ±5cm 步进（未做拖动滑杆）；仅 X/Y/Z 源轴（未做三点法向/轨迹切向）；凸包面积对凹形偏大；厚度变化会改变结果（属敏感性，非错误）。
- **高度场**：默认 8cm/90%/覆盖 60% 按审计确认；单视角看不到背面/内部/悬空；基准/范围选错直接错；三点基准无效回退水平（detail 警告 `三点基准无效`）；覆盖 clamp 到 100%。
- **OBB**：是包围盒体积不是实体体积；水平离群点会扩大凸包；高度分位抑制垂直离群；AABB 对照按水平基 e1/e2 × raw 高度范围。
- **面积**：非平面仅近似并标记；自交直接拒绝；曲面/多面需拆多个多边形或 M3。
- **未做**：房间/墙面/开洞/圆柱/体素/凸包体积/多法对照/通道净空/配准变化检测/报告/教程；不改 PCD 格式、SLAM、渲染/live。
- `PcdMeasureConfirmFab` 改为可传 `label/icon/buttonKey`（默认仍是 `选点`/`measure-confirm`，既有测试不变）。
- 历史 `MD/PCD测量与数据利用功能方案（审计稿）.md` 顶部已添加 v0.36 实施状态。

## 6. 改动文件

| 文件 | 改动 |
|---|---|
| `lib/measure/g1_geometry.dart`（新） | 角度/面积/OBB+高度分位/高度场/截面纯几何 + 格式 helper |
| `lib/measure/measurement_models.dart`（新） | `MeasureTool`/`VolumeMethod`/`HeightBaseMode`/`MeasureRecord` |
| `lib/viewer/point_cloud_viewer.dart` | `measurementSourcePoints({selectedOnly})` 生产只读源坐标 API（全 display，选区 mask 过滤） |
| `lib/ui/library/pcd_measure_widgets.dart` | overlay 重写支持 G1 记录/预览/按工具显示 picker；panel 加 5 工具 chips、体积/高度场/截面参数、通用记录行；confirm FAB 可配 label/icon/key；status pill 候选可选 |
| `lib/ui/library/pcd_viewer_page.dart` | 工具状态/切换、角度/面积点选与完成、OBB/高度场计算、三点基准点选、截面预览/参数/计算、选区作为体积范围、记录命名/结果、HUD FAB（计算/完成）与 panel 接线 |
| `test/measure/g1_geometry_test.dart`（新） | 71 项几何真值/边界/异常单测 |
| `test/files/pcd_measure_test.dart` | 工具 chips 更新；新增 2 项 G1 widget 测试（角度/面积；OBB/高度场/三点基准/选区范围/截面） |
| `MD/PCD测量与数据利用功能方案（审计稿）.md` | 顶部实施状态：G1 五项已实现（v0.36） |
| `README.md` / `docs/evidence/phase2/README.md` / `MD/PCD优化说明.md` | v0.36 G1 说明、481 tests、119 files |
