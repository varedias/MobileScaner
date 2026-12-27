# v0.32 — 事后查看器：交互稀疏改为「均匀稀疏」；测量 UI 紧凑重做；漫游速度可调

> 用户 2026-12-27 15:03（基于 v0.31）：
> ① 事后 PCD 查看器旋转/移动时点云可以变稀疏，但**不能随机选一大部分稀疏**；应该**均匀稀疏**，观感最好。
> ② 点击测量后，测量窗口应**变小/直接用悬浮窗隐藏**；**选点按钮做成独立悬浮按钮**，让页面干净整洁。
> ③ 选点的雷达图（放大镜）放到**左上角**。
> ④ **漫游飞行速度太慢**，希望**速度可调**。
> ⑤ 总体：提高可交互性与实用性；**说明性文字不要那么多**，保留核心功能，简洁实用；教程以后单独加。

## 1. 事后查看器交互降采样：均匀稀疏（非 hash 随机）

- v0.31 事后查看器在交互（拖动/缩放相机）时沿用 P2.7 的 stable-hash per-chunk quota：配额稳定，但选出的 25k 点是散乱的——看起来像随机撒点、空洞无规律。
- v0.32 `PointCloudRenderScheduler.update(..., uniformInteraction: true)`（仅 postViewMode 传入；live 不变）：
  - 当 `interacting && candidates > limit` 时走新的 **均匀 Bresenham 采样**：按候选顺序（可见 chunk 顺序 + chunk 内 `displayIndices` 到达顺序）用一个累加器 `acc += limit; if (acc >= candidates) { acc -= candidates; 选该点 }`，在全量候选中**等间距**挑出恰好 `limit` 个点。
  - 相比 hash 顺序：没有任何随机打散；候选序列中的相邻被选点间隔恒定（`ceil(candidates/limit)` 附近），稀疏后的点云保持规则、均匀的节奏；且不会像「简单 stride=2」那样在 26k→25k 时只剩一半（Bresenham 精确选出 25,000 个）。
  - 其他情况不变：静态（非交互）仍全量可见点；交互结束恢复全量；live 交互仍用原 P2.7 稳定选点。
- 测试：
  - 新增 `test/point_cloud_render_scheduler_test.dart` 用例：12 候选 / budget 4 → 提交索引为 `[10, 1, 4, 7]`（每 3 个候选选 1 个，均匀；非 hash 顺序），且 `uniformInteraction:false` 保持原路径。
  - 事后查看测试（29,791 点网格 / 26,381 可见）：交互提交**恰好 25,000**（此前只是 ≤25k），选中索引保持到达顺序（>75% 相邻对递增；hash 会打散），松手恢复 26,381 全量。

## 2. 测量 UI：紧凑 HUD + 小悬浮窗 + 独立选点悬浮按钮

### 默认状态（进入测量后）不再有右侧大面板
- **左上角**：选点雷达/放大镜（v0.30 中贴准星左侧；v0.32 移到画布左上角，r=38，3.2× 放大，保留候选点/当前候选高亮）。
- **顶部中间**：小状态胶囊 `第 1 点 · 候选 1/2`（`measure-step` / `measure-candidate`；无候选时 `未对准`）；需要时下方一行短提示（`无候选点` / `两点重合` / `此处无点` / `无法进入漫游`，`measure-hint`）。不再有长句指导。
- **右上角**：结果/窗口胶囊（`measure-window-toggle`）：无结果时 `测量`；有结果时直接显示 `长度 1 · 5.000 m`（`measure-result-name` / `measure-result-value`）。点按打开**小型悬浮测量窗**。
- **右下角**：独立大号圆形 **「选点」FAB**（68×68，`measure-confirm`，蓝底白字 + 准星图标）；多个候选时在其左侧出现小圆 **「换一个」**（44×44，`measure-cycle`）；单候选时隐藏，避免杂乱。
- **漫游模式**：左下 D-pad（前进/后退/左移/右移 + 升/降 + 精调 + 速度）在雷达右侧（left:100, bottom:8），不再与左上角雷达重叠；右上方 `复位` 胶囊（`measure-fly-reset`）在选点 FAB 上方；窗口打开时隐藏复位/窗口胶囊，窗口关闭后恢复。
- 测量模式下仍隐藏常规工具簇、Focus 条、测量入口；退出后恢复。

### 小型悬浮测量窗（默认隐藏）
- 默认 `_measureWindowOpen=false`；从右上胶囊点开；`pcd-measure-window` 为自绘小卡片（`width ≤270`，`maxHeight ≤232`；不再是几乎全高的 `OverlayPanel`），右上角 `×` 收起（`measure-window-close`），也可直接点右上胶囊重开。
- 只保留核心：
  - 工具：仅 `长度`（`measure-tool-length`），**移除** 角度/面积/体积/截面占位芯片与全部说明性段落/脚注；
  - `吸附 16px`（`measure-snap`，循环 16→26→8→16；label 更短）；
  - 相机 `环绕` / `漫游`（`measure-camera-orbit` / `measure-camera-fly`；切换后**自动收起窗口**，让出画布）；
  - 最新结果 `长度 N` + 数值 + 一行 `水平 … · 高差 … · 坡度 …`（`measure-result-name/value/detail`；窗口关闭时 name/value 在右上胶囊显示）；
  - `撤销`（`measure-undo`）、`清空`（`measure-clear`）、`退出`（`measure-exit`）小按钮；
  - 记录列表（`measure-record-*`、`measure-record-delete-*`），无记录时 `未选点`/`已选第 1 点`（`measure-empty`）。
- 窗口无结果时 / 有结果时，右上胶囊与窗口按键名互斥存在（不会重复 key）：窗口打开时胶囊隐藏，name/value 在窗口内；窗口关闭时胶囊显示，name/value 在胶囊内；测试按此断言。
- 退出测量：窗口内 `退出`（`measure-exit`）或系统返回；退出后 `pcd-measure-window`/`measure-confirm`/`measure-window-toggle`/overlay 均移除，工具/ Focus 恢复。

## 3. 漫游飞行速度可调（更快默认）

- 原实现：粗调 0.09 m / 55 ms ≈ **1.64 m/s**；精调 0.015 m / 55 ms ≈ 0.27 m/s；无速度档。
- v0.32：基准 0.11 m / 55 ms ≈ 2.0 m/s；速度倍率档 **1× / 2× / 4× / 8×**；**默认 2× ≈ 4.0 m/s**（约原速 2.4 倍），点 `measure-fly-speed` 循环：`2× → 4× → 8× → 1× → 2×`（可快可慢）；`精调` 为基准 ×0.15（默认 2× 下 ≈0.6 m/s，仍明显小于粗调）。
- 速度按钮（`measure-fly-speed`，显示 `速度 2×`；`measure-fly-speed-value` 文本为 `2×` 等）放在 D-pad 右侧列：升/降 → 精调 → 速度；飞控容器在雷达右侧，紧凑尺寸（D-pad 120×128，按钮 40），顶部居中状态胶囊/右上胶囊不重叠，800×360 + 1.3× 无溢出。
- 测试：默认 2× 单步 >0.15 m；切 4× 单步 > 默认 2× 的 1.7 倍；循环到 8×/1×/2×；长按 420ms 位移 >0.5m；松手停；拖动转向；复位；精调 < 粗调一半；飞行中仍可选点；切回环绕后选点状态保留；退出恢复。
- 说明：速度只影响漫游移动，不改点云/选点/测量数据。

## 4. 测试与验证（v0.32）

- 新增 1 项 scheduler 均匀采样单测；测量测试重写/更新为 6 项（紧凑 HUD、悬浮窗开关、选点 FAB/换一个、短提示、1.3× 布局、速度档/飞控）；事后查看测试增强为恰好 25k + 保持到达顺序。
- 全量 **407 tests all pass**（406 + 新 scheduler 单测 1；测量仍 6、PCD 27、live 34）；`flutter analyze --no-pub`：No issues found；`dart format`：**116 files 0 changed**。
- 日志：`logs/full-test-407.log`、`logs/analyze.log`、`logs/format-check.log`、`logs/measure-6.log`。
- 未真机验证 UI 观感/布局：800×360 + 1.3× 与现有 widget tests 通过；真实手机手势/性能未测。均匀采样是**候选顺序**（可见 chunk + 到达顺序）上的等间距，非屏幕空间栅格；视觉上比 hash 规则均匀，若要更强屏幕空间均匀可后续做屏幕 tile 采样。
- 说明性文字：测量面板/提示已精简（无操作教学、无脚注、无 disabled 占位工具）；其他页面未动。教程模式未做（用户后续单独加）。

## 5. 改动文件

| 文件 | 改动 |
|---|---|
| `lib/viewer/point_cloud_render_scheduler.dart` | `update` 新增 `uniformInteraction`；交互超预算时 Bresenham 均匀采样（候选顺序）；静态/全量/live 路径不变 |
| `lib/viewer/point_cloud_viewer.dart` | `_updateRenderPlanImpl` 传 `uniformInteraction: _postViewMode`（仅事后） |
| `lib/ui/library/pcd_measure_widgets.dart` | 雷达左上（r=38, top-left）；`PcdMeasurePanel` 重写为紧凑核心（无占位工具/说明/脚注；最新结果 name/value 也显示在窗内）；新增 `PcdMeasureStatusPill`、`PcdMeasureWindowToggle`、`PcdMeasureConfirmFab`、`PcdMeasureCycleButton`；飞控：左移 left:100、40px 按钮、去掉 reset（移至页面）、新增速度按钮/`measure-fly-speed-value`；移除 `_ToolChip` |
| `lib/ui/library/pcd_viewer_page.dart` | `_measureWindowOpen` 默认 false；短提示；`_measureStepLabel`/`_measureCandidateLabel`；左上雷达依赖 overlay；HUD 浮层（状态胶囊/窗口胶囊/选点 FAB/换一个/复位）；`_buildMeasureWindow` 改为小悬浮卡片（≤270×232，右上、默认隐藏）；相机切换自动关窗；飞行速度倍率/循环/步长（默认 2×≈4.0m/s）；退出/撤销等接入 |
| `test/point_cloud_render_scheduler_test.dart` | 新增 v0.32 uniformInteraction 单测 |
| `test/files/pcd_measure_test.dart` | 测量 6 项更新为紧凑 HUD/小窗流程；新增速度档位断言；修改短文案断言；事后查看测试增强（恰好 25k + 到达顺序） |
| `README.md` / `docs/evidence/phase2/README.md` / `MD/PCD优化说明.md` | v0.32 说明与测试数 407 |
