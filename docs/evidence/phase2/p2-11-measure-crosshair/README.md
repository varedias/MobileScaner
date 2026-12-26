# v0.30 — 选点功能（准星磁吸 P0 + 漫游飞行 P1）+ 两点长度 + 测量浮窗

> 用户 22:48 讨论选点方案（《我的世界》式按钮自由移动 + 屏幕中心准星）；确认采纳「准星磁吸 + 双相机（环绕准星先做 → 漫游飞行）」。24:xx（v0.30）授权实现：「先把选点功能完善并且…先制作一个两点之间长度的建议功能，功能浮窗可以先做出来，其他功能后续会添加；现在只需要最简单的长度功能，主要还是选点功能给完善。按照你的选点功能节奏推进」。
> 本轮同时完成 **P0 环绕准星磁吸** 与 **P1 漫游飞行**，并实现 **两点长度** 与 **右侧测量浮窗**（其他工具为禁用占位）。测量只针对静态 PCD 结果页（`PcdViewerPage`）；实时建模页不变。

## 已实现

### 1) 选点核心：准星磁吸（P0）
- PCD 查看器新增左下独立 **「测量」** 浮入口（key `pcd-viewer-measure`；不塞进右下四工具簇，保持既有布局/测试）。点按进入测量模式：隐藏原工具簇与 Focus 分析条，显示准星 overlay + 右侧测量浮窗（`OverlayPanel` 同款，key `pcd-measure-window`，标题「测量」）。
- **准星**固定在画布中心（`PcdMeasureOverlay`，key `pcd-measure-overlay`）：候选时青色 + 磁吸圆环 + 准星→候选细线；无候选时灰色；圆环/标签/放大镜都按**候选真实源点**每帧重新投影（移动时不会粘在旧屏幕位置）。
- **候选查询** `PointCloudViewerController.pickCandidatesAt(center, radius, maxCandidates)`：
  - 全 **display** 点（不走 120k 采样 budget / 不受 25k render LOD、Focus、选区过滤影响）；
  - 屏幕半径内候选；紧半径内优先较近深度（可见表面），其余按屏幕距离再深度；`换一个` 循环切换（`候选 1/N` → `2/N` …）；
  - 无候选返回空 → UI「未对准点 · 请靠近或转向」，按「选点」只提示「准星附近没有点…」，**绝不悄悄取远处点**；
  - `depth` 复用既有 pick 的投影深度 key；候选带 `displayIndex` / 源坐标 / 屏幕位置 / 屏幕距离。
- **吸附档位**：精确 8px / 标准 16px（默认）/ 宽松 26px（`measure-snap` 循环）。
- **确认式选点**：右下浮窗内大按钮 **「选点」**（`measure-confirm`）；按下时**重新对全 display 精确查询**（不信任预览/旧候选）→ 采用当前候选；第一点后实时预览长度；第二点后生成记录；两点重合/重复会提示而不产生错误值。
- **放大镜**：准星左侧 86px 圆形放大区（3.2×），显示半径内真实候选点分布与当前候选高亮（视觉元素，仅 overlay）。
- **辅助**：Orbit 模式保留轻点选点（`PointCloudViewer.onTapPosition`；28px 内最近全 display 点）；漫游模式只用准星+选点（look layer 拦截点按，避免误触）。
- **撤销/清空/删除**：`measure-undo`（撤销草稿点或最后一条记录）、`measure-clear`、记录行删除按钮 `measure-record-delete-<id>`；记录 `长度 N` 保留在本次页面会话（**未做 sidecar 持久化**，见限制）。
- 进入测量自动 `setFocusMode(false)`；若自由选区在绘制/已开启则 `clearSelection()`；退出不自动恢复 Focus 高亮（普通查看能力仍可用；后续可改为保存/恢复）。
- 系统返回 / 浮窗关闭/返回箭头：先关闭测量模式（未退出页面）；再次返回才退出全屏/页面（`PopScope` 同步）。

### 2) 相机 A：环绕准星（默认）
- 复用现有 Orbit：拖动旋转、双指缩放/平移、双击 pivot；准星固定中心；`适配` 在测量模式中隐藏（退出测量恢复）；旋转/缩放/移动后 **90ms 防抖**重算全 display 候选；`选点` 时同步精确重算。

### 3) 相机 B：漫游飞行（P1，《我的世界》式）
- `PointCloudViewerController.beginFreeFly()` / `freeFlyLookBy` / `freeFlyMoveBy` / `freeFlyResetView` / `endFreeFly`：
  - 复用首人称投影/拾取数学（`FirstPersonCameraProjection` + `firstPersonCameraPose`），新增 `_freeFlyPose` 6DoF 状态（position + yaw/pitch + FOV 65° 透视 + 用户 zoom），`poseCameraActive` 覆盖之；`firstPersonActive` 等语义 getter 排除 fly；`endFreeFly` **完整恢复**进入前的 Orbit 数值 / pivot / `followEnabled` / 设备位姿跟随状态 / 透视设置 / 颜色。
  - 从当前视角进入：Orbit → 以当前 orbit 眼位置/朝向初始化；第一人称 → 当前 pose 初始化；保存 entry 视角供「复位视角」。
  - 前进=沿视线（含 pitch，真 6DoF）；左右=相机水平 right；升降=世界 up（轨迹重力 up，缺失回退 viewer +Y）；**软边界**=全点云 AABB 外扩 1.5 m，不丢用户；移动/转向实时更新 `_updateRenderPlan` + 颜色/边界，notify 场景重绘。
  - 退出恢复原相机的 canvas/颜色/pivot；`dispose` 时若仍在 fly 会先 `endFreeFly`。
- UI（`PcdMeasureFlyControls`）：
  - 左下 **D-pad**：`measure-fly-forward/back/left/right`（按住连续移动，55ms/步；单击小步 0.09m）；旁边 **▲升 / ▼降**（`measure-fly-up/down`）；**精调**（`measure-fly-fine`：步长 0.015m ≈ 0.27m/s）；**复位视角**（`measure-fly-reset`）左上。
  - 全画布 **拖动转向**：`measure-look-area`（`onPanUpdate`：右拖右转/上拖上看，0.16°/px，pitch 限制 ±85°）；准星/overlay `IgnorePointer` 不拦截；D-pad/面板按钮在上层正常接收。
  - 面板「漫游飞行」/「环绕准星」切换；切回环绕自动 `endFreeFly`；退出测量/返回也自动结束 fly。
- 未做桌面 WASD/鼠标键位（本轮只触屏；可在后续加）。

### 4) 两点长度（最简单可用功能）
- `lib/measure/measure_geometry.dart`：`PointPairMeasurement`；`measurePointPair(a,b,{up})`：
  - **长度 = 3D 欧氏直线距离**（源世界坐标，米）；
  - 同时算：水平距离（垂直 up 的平面）、带符号高差（`(b−a)·up`）、坡度%（垂直/水平×100，纯垂直为 ∞）、坡角°；
  - up：`controller.upSource`（优先设备位姿重力 up→viewer→source 归一化；缺失回退源 +Z）；坏值/NaN/零向量安全回退；重复点 `isDegenerate`；
  - `formatMeters` 3 位小数（显示 mm 精度但不宣称 mm 级准确度）。
- 浮窗结果：`measure-result-name`（长度 N）、`measure-result-value`（如 `5.000 m`）、`measure-result-detail`（`水平 … · 高差 … · 坡度 …`）；草稿含第一点时 `长度预览`；无结果时提示「尚未选点 / 继续选第 2 点」。
- 记录列表：`measure-record-<id>`、`measure-record-value-<id>`、删除；倒序显示最近 20 条。
- 测试合成真值：A(0,0,0)→B(3,4,0)=**5.000 m**（水平 5.000/高差 +0.000/坡度 0.0%）；C(1,0,2)→A(0,0,0)=**2.236 m**（水平 1.000/高差 −2.000/坡度 −200.0%，顺序符号正确）。

### 5) 测量浮窗（功能骨架）
- `PcdMeasurePanel`：工具 chips `长度`（激活）/`角度`/`面积`/`体积`/`截面`（**禁用占位，本轮不实现**）；相机模式切换；步骤 `第 1/2 点`；候选 `候选 n/N · 距准星 x px` / `未对准点`；提示/结果/记录；选点/换一个/撤销/清空/吸附；说明「长度=两点直线距离…点云估算，非计量级」。
- 侧车持久化、多测量工具、区域/高度场等按审计稿 M1/M2 后续（本轮未做，也未改那些功能的代码）。

## 改动文件

| 文件 | 改动 |
|---|---|
| `lib/measure/measure_geometry.dart` | 新增：PointPairMeasurement / measurePointPair / formatMeters / LengthRecord（纯 Dart，无 Flutter 依赖） |
| `lib/viewer/point_cloud_viewer.dart` | 新增 `ViewerPickCandidate` + `pickCandidatesAt`（全 display 准星候选）；`projectSourceToScreen`、`upSource`、`onTapPosition`；**free-fly**：`_freeFlyPose`/begin/look/move/reset/end + getters；`poseCameraActive`/`firstPerson*`/`firstPersonCameraPose`/`cameraWorldPositionViewer` 适配；`PointCloudViewer.onTapPosition`（测量快速点选，禁用双击） |
| `lib/ui/library/pcd_measure_widgets.dart` | 新增：`PcdMeasureOverlay`（准星/磁吸/放大镜/记录线/草稿预览）、`PcdMeasurePanel`（浮窗内容/工具占位/记录/操作）、`PcdMeasureFlyControls`（D-pad/升降/精调/复位） |
| `lib/ui/library/pcd_viewer_page.dart` | 测量状态机（进入/退出、候选防抖/精确确认、选点/换一个/撤销/清空/删除、相机模式切换、fly 移动/转向/精调/复位）；左下独立「测量」入口（不破坏四工具簇）；测量浮窗、overlay、fly 控件接入；测量时隐藏 Focus/工具；返回优先退出测量；`dispose` 清理 |
| `test/measure/measure_geometry_test.dart` | 新增 5 项：3-4-5、水平/高差/坡度、带符号与纯垂直、坏 up/NaN/重复、记录模型 |
| `test/measure/viewer_measure_candidates_test.dart` | 新增 2 项：全 display 候选/源坐标往返/唯一性；cap/空/小半径边界 |
| `test/files/pcd_measure_test.dart` | 新增 5 项：完整两点测量（5.000/2.236、吸附档位、删除/清空/撤销、退出恢复）；无候选不产生点→转到真实点可选；多候选 1/N→换一个 2/N→采用切换后候选；800×360@1.3 浮窗/漫游无溢出；漫游飞行（进入/按住前进/松开停/拖动转向/精调小步/复位/切回环绕/退出） |
| 既有测试 | **0 改动**；PCD 查看器 27 项回归全过（测量入口不破坏原四工具/布局/Focus/第一人称/全屏等） |

## 验证（最终）

- `flutter analyze --no-pub`：**No issues found**（`logs/analyze.log`）。
- `dart format --output=none --set-exit-if-changed lib test tool/phase1_bench tool/phase2_bench`：**116 files 0 changed**（111 + 5 新文件；`logs/format-check.log`）。
- `flutter test --no-pub`：**405 tests all pass**（393 原有 + **12 新增**：geometry 5、controller candidates 2、measurement widgets 5；`logs/full-test-405.log`）。
  - 单独日志：`logs/measure-units-7.log`（7 项）、`logs/measure-widgets-5.log`（5 项）、`logs/pcd-viewer-regression-27.log`（27 项原测试全过）。
- 未跑真机/模拟器（沿用用户之前要求）：触控手感、飞行眩晕、真实点云上准星磁吸体验、放大镜可读性、800×360 真机密度需用户确认。无 UI 截图/golden。

## 已知限制 / 本轮未做

- **只实现长度**：角度/面积/体积/截面等为禁用占位；未做高度场/高度测量/区域/高度差显示（高差只在长度详情中）。
- **未持久化**：记录仅当前页面会话（切页/重进丢失）；未写 sidecar JSON、未导出 CSV/PNG；按测量方案后续 M1 做。
- **测量模式进入时关闭 Focus 高亮 / 清除选区**：退出不自动恢复原 Focus 状态；不影响数据/颜色默认；如要保留需后续存快照。
- **未做吸附进阶**：只有真实点磁吸；未做局部平面吸附、边缘/角点吸附、端点拖动精修；放大镜仅显示半径内候选（不是完整邻域点云）。
- **候选刷新防抖 90ms**：相机停稳后候选/面板距离才更新（overlay 的环按真实点实时投影，不粘屏）；移动中按下 `选点` 会强制全 display 精确重算；全 display 候选在 1M 级点云上的耗时未单独基准（real 111k 推测可接受；未真机测）。
- **漫游飞行**：软边界 clamp 到点云 AABB+1.5m；无碰撞检测；无桌面 WASD/鼠标（仅触控 D-pad+拖动）；`freeFly` 移动每步调用 `_updateRenderPlan + _refreshDynamicColors`，性能/功耗未真机测；精调只降速（未加窄 FOV）；未做摇杆（仅 D-pad 按钮；用户方案为按钮）；复位回到进入时视角（不是回适配全图）。
- **快速点选**（Orbit 下轻点）已实现但未单独写 widget 测试；主路径为「准星 + 选点」。
- 未做测量数据与 PCD 的 sidecar/重命名联动/报告导出；未做高度场等建议中的 M1/M2。
