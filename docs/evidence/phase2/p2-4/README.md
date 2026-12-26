# P2-4 — 拾取（Focus 轻点 / 双击 pivot）与多边形选区投影加速

> 按用户指示不做真机测试。本步是纯 CPU 同步计算优化，用**旧实现作为独立 oracle** 做逐结果 parity 测试 + 同进程 headless A/B（`tool/phase2_bench/pick_selection_bench.dart`）。手机 P2-0 基线只作量级参考（real 279k：`pick_nearest` 41.39ms / `focusAt` 55.19ms；`selection_finish` 18.01ms）；本步没有重跑手机，不把 headless 数字当设备延迟。

## 改动（`lib/viewer/point_cloud_viewer.dart`）

- 旧 `_projectToScreenWithMatrix` 每个候选点：`vm.Vector3.copy` + `sub` + `perspectiveTransform` + 第一人称 `fp.forward.dot(worldPoint - _pivotCenter)`（每点新建 Vector3 + `firstPersonCameraPose`/config 反复访问）+ 每点 `Offset` + `_ProjectedPoint` 分配。真实 111k→约 11.2 万候选、合成 509k（stride 5→约 10.2 万候选）都会产生大量短命对象。
- 新增**零分配投影** `_projectToScreenFast`：复用 `_projScratch`；结果写入 `_projScreenX/Y/_projDepth`；第一人称深度用同一 `forward · (world − pivot)` 展开式（不创建 Vector3 减法）；`poseActive/forward/near/far/halfW/halfH` 每次操作缓存一次。`_projectToScreenWithMatrix` 改为内部调用它（公开 `projectToScreen` 语义/数值不变，仍只为公开返回分配 Offset/record）。
- `_findNearestPointImpl`：直接使用 `_projScreenX/Y/_projDepth`；**保持**原 `kViewerPickPointBudget=120000` stride、`kViewerPickRadius=30`、最近屏幕距离优先、等距时深度小者优先、仅返回 `Vector3.copy(best)`。
- `_computeSelectionIndicesImpl`：零分配投影 + 原始 double 的 even-odd 射线法 `_isXYInsidePolygon`（与旧 `_isPointInsidePolygon` 同公式/同 `1e-9` 除数保护、同顶点顺序/边界含入）；bounds 用 double；保持返回索引按 display 升序、<3 顶点/无矩阵返回 null。
- 新增诊断/基准入口（不改状态）：`debugPickPointAt(Offset)`、`debugSelectionIndicesForPolygon(List<Offset>)`；probe 时间名仍为 `pick_nearest`/`selection_indices`。
- 不变：picking/选区始终基于**完整 display 集**（与 render-only LOD 无关）；Focus 计数/高亮仍按全 display；选区结果/最近点/深度平手/第一人称 near/far/behind 规则逐位一致；不引入新的索引/结构，因此无数据语义变化。

## 正确性：parity 测试（新增 `test/viewer_pick_selection_parity_test.dart`，2 项）

测试内**独立重写旧实现**（Vector3.copy + sub + perspectiveTransform + Offset + `_ProjectedPoint` 风格 record；旧 ray-cast；旧 bounds；旧 stride/radius/最近距离/深度平手）作为 oracle，对以下状态全覆盖：

- **Picking**：200 点测试云；Orbit 默认正交、旋转缩放、Orbit 透视；原点第一人称透视、第一人称正交。每状态 10 个 tap：屏幕中心、首/中/末投影点、±29px（半径内）、±31px（半径外不命中）、离云角点等；`debugPickPointAt` 与 legacy oracle **逐点 x/y/z 完全相等**（含 null 命中一致）。另对恰好投影点 tap 断言命中非空。
- **选区**：同一组状态；4 种多边形（全屏大矩形、左下象限框、角落空选、凹多边形）+ 空/2 顶点退化；`debugSelectionIndicesForPolygon` 与 legacy oracle **索引列表完全一致（顺序也一致）**；空选返回 `[]`、退化返回 null 一致。
- 结果：**2 项全过**（`logs/pick_selection_parity_test.log`）；既有 controller/widget/selection/Focus 测试全部通过（共 **389 tests all pass**，`logs/full-test-389.log`）；`flutter analyze` clean。

## Headless 同进程 A/B（同一 controller 状态/数据集；旧实现 vs 新实现交替计时；Dart JIT/flutter_tester；非设备延迟）

| 数据集 / 场景 | display | reps pick/selection | pick old→new avg ms | pick 加速 | selection old→new avg ms | selection 加速 | parity |
|---|---:|---|---:|---:|---:|---:|---|
| real 279k / 原点第一人称 | 111,841 | 16 / 8 | **6.188 → 2.040**（old 4.77–19.93；new 1.75–3.97） | **3.03×** | **5.333 → 2.259**（old 4.88–5.92；new 2.16–2.49） | **2.36×** | pick/sel 均 true |
| synth 1M / Orbit | 509,544 | 8 / 4 | **15.943 → 7.530**（old 11.89–28.26；new 5.22–14.78） | **2.12×** | **31.076 → 25.715**（old 29.54–34.48；new 23.76–28.08；选中 179,235） | **1.21×** | pick/sel 均 true |

- 合成 1M 选区只快 1.21×：选中 17.9 万点，耗时主要在结果 `List<int>` 构建 + 几何判定（仍 ~25.7ms）；若后续仍需压，可改 `Uint32List` 输出/空间预筛/后台 isolate（本轮不做，不冒进）。
- 对 live/PCD 动态显示的直接意义：Focus 轻点路径的 pick 部分约 3×（real）；selection 约 2.4×（real）；手机 P2-0 的 `pick_nearest` 41ms/`selection_finish` 18ms 预期同向改善，但**未在手机重测**（用户要求）；headless 绝对值不可直接与手机 A/B 比较。
- 限制：同一进程、单次 reps、JIT；未含 Focus recount/colour refresh（Focus 总计仍含全 display 颜色 pass，P2-2/P2-3 已降）；不包含 raster/设备调度；合成 Orbit 选区大结果构建是剩余项。

## 归档

`logs/{pick_real,pick_1m,pick_selection_parity_test,full-test-389}.log`；脚本 `tool/phase2_bench/pick_selection_bench.dart`。无需改 README 指标/UI；无截图（未跑真机）。
