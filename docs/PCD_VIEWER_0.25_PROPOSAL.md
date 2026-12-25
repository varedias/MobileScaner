# PCD Viewer 视角与可视化升级 — 现状分析、差距与实施方案（v0.25.0 已实施）

> 状态：**已按本方案增量实施并验证，发布为 `0.25.0+34`**（基线 `0.24.0+33` / `95e486f`）。最终实现/接口/实测与校准以 `README.md` §0.25、`docs/evidence/0.25/` 与源码为准；本文保留为方案与差距分析背景。实现与方案之差异（如 Coverage viewer 默认 `sufficientPassCount=1`、Focus 半径仅 API 可调、`resetDevicePose` 防重载旧位姿泄漏、分析条 compact 模式）见证据文档。  
> 目标：在现有 PCD Viewer 上增量实现 ① IMU 视角定位与跟随 ② 相机距离动态着色 ③ Focus Mode ④ 扫描完整度热力图；**不裁剪/隐藏/过滤点云**，不修改原始点云，不转为 Mesh，不做实体遮挡，不推翻现有架构。下文关于 0.24 局部球裁剪/轨迹截断的描述属历史现状，已由 P0 撤销。

---

## 0. 结论先行

- 现有 Viewer 是一个 **CPU 投影 + Canvas.drawVertices 的离散点阵渲染器**：orthographic 默认、超密 0.08m 默认、按位置跟随（只移动 pivot）、1m/5m/10m 缩放模式、参考环、重力/姿态/相机物理位姿都还没有接入。
- **最大缺口是数据接口，而不是 UI**：
  - 位置：有（telemetry `position` + 轨迹 CSV `x,y,z`）。
  - 姿态四元数：**原生已算出、CSV 已写出（`qx,qy,qz,qw`）**，但 Dart `TrajectoryCsv` 丢弃了它，telemetry 也没有。
  - 重力：**只在 native 引擎内部**（FAST-LIO2 的 `state.grav`），`SlamResult` / telemetry / 轨迹 / Dart 均没有。且默认引擎 FAST-LIO2 的世界系是初始 IMU 系，**不能假设世界 z 轴竖直**；各引擎重力约定也不同。必须先在 native 增加并逐引擎校验，不能凭空用 `(0,0,-9.81)` 或屏幕朝向代替。
  - IMU 原始加速度/角速度只到 native；Dart 采集层只有计数，没有原始 IMU。
  - 每点观测来源（scan id / 观测次数 / 观测时位姿 / 入射角 / 质量）、点法线、目标表面模型都不存在；PCD Viewer 只保留 x/y/z(+可选 rgb)，intensity 不进入 `Point3D`。
- **0.24 的局部球渲染裁剪/轨迹截断与本次原则冲突，必须先撤掉**：`_renderPointsForPaint()` 当前只画 `max(range,3.5m)` 球内的点，`buildFigures()` 只画 1.15×range 内的轨迹。新原则要求所有点云继续参与显示 → 跟随只改相机/缩放/参考环，**不裁剪点云和轨迹**。现有体素密度、手势期间 25k 降采样、用户主动多边形筛选也需要明确边界（见 §2/§9）。
- **建议顺序**：先做数据契约（native 重力/姿态 + Dart 模型 + 旧的裁剪回退）→ 功能一 IMU 视角/跟随（基础）→ 功能二 相机距离着色（可独立叠加）→ 功能三 Focus Mode（独立，复用现有点拾取）→ 功能四 Coverage Heatmap（最后，先做诚实的局部启发式评估；真正的重复观测/角度/质量需要 native 追加逐观测统计）。
- **需要你确认的关键决策**在 §9（尤其：0.24 裁剪撤掉、密度“全量 vs 体素”、正前方用走动方向还是融合姿态/原地转向、第一人称是否做近裁剪、无重力/无位姿时回退）。

---

## 1. 当前 PCD Viewer 架构地图

| 层 | 文件 / 类 | 现状 | 与本次相关的限制 |
|---|---|---|---|
| Viewer 状态 | [`lib/viewer/point_cloud_viewer.dart`](../lib/viewer/point_cloud_viewer.dart) `PointCloudViewerController` (L98) | 持有 `_sourcePoints`（全量原始点）→ `_displayPoints`（按体素密度的代表点）→ `_activePoints`（选区/手势降采样后的渲染列表）；相机 `DiTreDiController`（rotationX/Y/Z、translation、userScale）；pivot；follow/range/perspective；选区 `_selectedIndices`；消息流；`_findNearestPoint` (L1542) CPU 拾取；`projectToScreen` (L1536) | 相机是 **围绕 pivot 的转台式 Euler 相机**（默认 rotationX=-8°, rotationY=180°, 平移/缩放），不是“在设备位置的相机”；follow 只把 pivot 移到最新位置、朝向固定；无设备姿态/重力/物理相机位置；颜色为静态列表 |
| 渲染器 | [`lib/viewer/scene_painter.dart`](../lib/viewer/scene_painter.dart) `PointCloudScenePainter` (L36) | 每帧 CPU 用 `Matrix4` 变换全部顶点 → 单次 `canvas.drawVertices(ui.Vertices.raw(triangles, vertices, colors: _colors), BlendMode.dst, paint)` (L171)；复用的 Float32List/Int32List；`supportZIndex:false` 平面绘制；无深度测试/排序；单例 painter 由 `RepaintBoundary + CustomPaint` 持有 | **逐点颜色来自 `Point3D.color`**（ditredi `Point3DPainter` 写 `_colors`）；**无自定义 Shader**；`config.perspective` 由 `perspectiveBuilder` 动态读（0.24）；无 GPU Picking |
| 颜色/密度设置 | [`lib/viewer/viewer_settings.dart`](../lib/viewer/viewer_settings.dart) | `ViewerColorMode { distance('距离着色'), height, flat }` (L103)；`ViewerDensity` 四档，默认 `ultra 0.08m` (L100)；`ViewerSettings`；`kViewerInteractionPointLimit=25000` (L28)；`kViewerPickPointBudget=120000`、`kViewerPickRadius=30` (L32–33) | “距离着色”是 **到世界原点/支点的距离**（`_rebuildColorLists` 里 `p.length`，随 pivot 归一化，不是相机物理位置）；加载/密度/着色切换时一次算好；相机移动不会重算 |
| 渲染数据模型 | [`lib/viewer/pcd_file_parser.dart`](../lib/viewer/pcd_file_parser.dart) | PCD x/y/z + 可选 rgb/rgba → `Point3D(position,color,width)`；无点上限 | 不保留 intensity、normal、时间、scan/observation 信息 |
| 轨迹 | [`lib/viewer/trajectory.dart`](../lib/viewer/trajectory.dart) `TrajectoryCsv` | CSV 列：`scan_s,tracked,x_m,y_m,z_m,qx,qy,qz,qw,imu_gaps,matches,processing_ms`；`parse()` 只取 tracked 的 x/y/z | **quat 丢弃**；无重力；post viewer 只 setTrajectory(位置) |
| 任务接线 | [`lib/task/mapping_task_controller.dart`](../lib/task/mapping_task_controller.dart) | `_readTrajectory` (L871) 把 `points.last` 传给 `viewer.updateLivePose` (L884)；telemetry 轮询 400ms、预览 100ms、轨迹随预览 tick 读取；`MappingTelemetry` 只有 `position` | 没有 orientation/gravity 传递；位置更新无平滑/预测；`updateLivePose` 只设 pivot |
| Native SLAM | [`native/include/slam_engine.h`](../native/include/slam_engine.h) `SlamResult` | `position`、`orientation`（body→world）、`world` 新点、`tracked`、`effective`、`mapPoints` 等 | **没有 gravity 字段**；各引擎内部有重力（FAST-LIO `state.grav`；Small Point-LIO `x.gravity`；2Fast 水平化后 z-up）；`out.orientation` 已输出 |
| Native 运行/桥 | [`native/src/runtime.cpp`](../native/src/runtime.cpp) telemetry JSON；[`native/src/slam_pipeline.cpp`](../native/src/slam_pipeline.cpp)；[`native/src/engine_registry.cpp`](../native/src/engine_registry.cpp) | 默认引擎 = 第一个注册项 **`fastlio2`**；telemetry 只输出 `position`；轨迹 CSV 每 scan 写 position+quaternion；引擎由 `SlamResult.orientation` 给出 IMU 姿态 | 重力、orientation 不在 telemetry；需在 native 改动并重新编 native（`native/` 由根 CMake + Gradle 源码构建，NDK 27 离线可用） |
| 手势/UI | [`point_cloud_viewer.dart`](../lib/viewer/point_cloud_viewer.dart) L1627+ `PointCloudViewer` | `GestureDetector`：`onTap`（宿主关浮层）、`onDoubleTapDown`→`pickPivotAt`、`onScaleStart/Update/End`（1 指旋转 / 2 指平移缩放 / 选区模式画多边形）；double-tap 存在会延迟单次 tap 的识别 | Focus 需要新的 tap 路由；现有选区是 **筛选（只显示选中点）**，不是“高亮+其它降低权重” |
| UI 面板 | [`lib/ui/live/live_mapping_page.dart`](../lib/ui/live/live_mapping_page.dart)、[`lib/ui/viewer_settings_page.dart`](../lib/ui/viewer_settings_page.dart)、[`lib/ui/library/pcd_viewer_page.dart`](../lib/ui/library/pcd_viewer_page.dart) | 0.24：控制面板只有按钮、正交/透视、超密默认、1m/5m/10m 跟随缩放、独立退出全屏；post 4 工具 + 显示/工具双浮窗；控制面板无数据 | 需新增 Focus/热力的开关/图例入口；不能破坏 0.24 的“控制面板只留按钮” |

---

## 2. 当前“数据完整性”审计（与新原则冲突点）

| 机制 | 现状 | 是否丢原始数据 | 与新原则的关系 |
|---|---|---|---|
| 原始点保留 | PCD 解析无点数上限；live 所有 preview 点进入 `_sourcePoints`；密度切换重采样自全部源点 | 原始不丢 | ✓ 保持 |
| 体素密度（默认超密 0.08m） | `_displayPoints` 每个体素保留 1 个代表；源点全部保留可切回 | 原始保留，但**当前显示不是每个原始点** | ⚠ 与“所有点云数据仍然参与显示”字面有张力；是既有用户可调显示设置。建议：**新功能绝不额外过滤**；是否把默认改为“原始全量/新增原始档”需你确认（性能代价大） |
| 0.24 跟随时局部球渲染裁剪 | `_renderPointsForPaint()` 仅画 `max(range,3.5m)` 球内点；`renderedPointCount`/`renderedPoints` 只反映该子集；轨迹段 >1.15×range 不画 | 源/显示列表保留，但**当前画面隐藏**了球外点与远处轨迹 | ❌ **与本次原则直接冲突 → 必须移除**（保留缩放/环/跟随，不裁剪） |
| 手势期间降采样 | `_isInteracting` 时 `_currentRenderPoints` 若 >25,000 点则降采样到 25k，手势结束 180ms 后恢复 | 源/显示保留，仅手势中临时 LOD | ⚠ 既有性能机制；新原则字面上也算“暂时隐藏”。是否保留需确认（若去掉，超密/大点云交互可能卡） |
| 用户多边形选区 | `_selectedIndices` 过滤，只渲染选中点（显示“已筛选 N/M”） | 源/显示保留；用户主动筛选 | 既有功能，非视觉优化；建议**保留**，但 Focus 必须走独立高亮状态，不能复用该过滤 |
| 原生/GPU 视口裁剪 | `isVectorVisible` / `isLineVisible` 仅仅裁掉屏幕外顶点；`_maxDepth=5000`，当前无近裁剪 | 屏幕外不可见属自然视口 | 新相机若加近裁剪 = 隐藏设备后方点，需作为明确设计决策（§9 D4） |
| 轨迹叠加 | 全量轨迹数据保留；开启时画所有段（去掉 0.24 局部截断后） | 不丢 | 跟随不再截断；是否“只看局部轨迹”由用户显式开关决定，不默认 |
| 覆盖热力图（新） | 不存在 | — | 必须是**独立附加图层**：原始点云仍按当前着色/焦点显示；热力图可开关；不能替代点云 |

**结论**：先做“0.24 裁剪回退”到“全量 `_activePoints` 参与渲染 + 完整轨迹”；其余（体素密度、手势 25k、用户选区）是可解释的既有显示设置/主动操作，需按 §9 确认边界。

---

## 3. 坐标、姿态与重力：现状与缺口

### 3.1 已知坐标关系

- 点云/世界坐标：`P_w = (x,y,z)`（FAST-LIO2 的 world；默认引擎 fastlio2）。Viewer 内部轴映射 **`_toViewerAxes(x,y,z) = (x, z, -y)`**（源 z 当 viewer y；源 y 取负当 viewer z）。所有 `Point3D.position`、`_trajectory`、pivot、参考环、投影都在 viewer 轴。
- 当前相机：`DiTreDiController(rotationX, rotationY, rotationZ, translation, userScale)`；`PointCloudScenePainter` 对 `(p - pivot)` 做 Euler 旋转 + 缩放；`_buildProjectionMatrix` 与拾取/选区使用同一套矩阵。**相机位置不是一个世界点**；`translation` 是屏幕平移，`userScale` 是缩放。orthographic 由矩阵不设置 (3,2) 透视项实现。
- 0.23/0.24 跟随：`updateLivePose(sourcePose)` 把 pivot 设为该位置（viewer 轴），相机旋转固定 `-8°/180°/0°`、范围由 `followRange` 设定局部 scene bounds；**没有用姿态四元数，也没有重力轴/正前方**。ring 半径 = range，水平面固定为 viewer y=0（假设竖直为 viewer y）。
- 设备/IMU 位姿：`SlamResult.position` = IMU 在世界系的位置；`SlamResult.orientation` = body(IMU)→world 四元数（`s.rot`）；Mid-360 LiDAR→IMU 外参 `t_IL ≈ [-0.011, -0.02329, 0.04412]` m（`native/src/engine.cpp` Config）；**设备几何中心相对 IMU 的偏移仓库没有定义**。
- 重力：
  - FAST-LIO2：初始化时世界系=初始 IMU 姿态（`init_state.rot` 保持单位阵），重力向量在 world 系 `state_ikfom.grav`（S2，约 `-mean_acc` 方向）；**world z 不保证是竖直方向**（除非起始水平）。
  - Faster-LIO：委托 fastlio 前端，同理。
  - Small Point-LIO：状态中 `x.gravity` 向量（ESKF 重力状态）。
  - 2Fast-2Lamaa：用初始加速度把地图位姿水平化到 `UnitZ`，world z 朝上。
  → **必须逐引擎输出 `gravityWorld`，不能在 Dart 假设 z-up 或固定 (0,-9.81,0)**。
- 四元数/姿态：FAST-LIO2 的 `rot` 为 IMU 姿态；`SlamResult.orientation` 已写入轨迹 CSV；`TrajectoryCsv.parse` 未读；telemetry 未输出。

### 3.2 数据可得性表

| 数据 | 现在哪里 | Dart 是否可用 | 缺口/需要补的接口 |
|---|---|---|---|
| 设备位置（world） | telemetry `position`；轨迹 CSV x/y/z；`SlamResult.position` | ✓（`MappingTelemetry.position`；`_readTrajectory` 取 points.last） | 增加带时间戳的 pose（已有 scan_s） |
| 姿态四元数 | native `SlamResult.orientation`；轨迹 CSV `qx,qy,qz,qw` | ✗（CSV 被丢弃；telemetry 无） | `TrajectoryCsv.parsePoses` 读 q；或 telemetry 加 `orientation` |
| **世界重力向量** | native 引擎内部（fastlio `s.grav`；smallpoint `x.gravity`；twofast 水平化） | ✗ | **`SlamResult.gravityWorld` + telemetry `gravity` + 轨迹/侧车持久化** |
| IMU 原始 accel/gyro | 采集→native engines | ✗（Dart 只统计包数） | 不建议把原始 IMU 灌到 Dart；重力由 native 引擎输出 |
| 每点观测信息（scan id、次数、观测位姿、range、incident angle、quality） | ✗（预览/归档点已聚合；PCD 仅 x/y/z/intensity；Viewer 丢弃 intensity） | ✗ | Coverage 若要真“重复观测/扫描角度/质量”需 native 新增逐观测统计并持久化；否则只能做局部启发式（§6） |
| 目标表面/应扫描区域 | ✗（无 CAD/平面图/语义/真值） | ✗ | 不能算真实完成率；只能做“已观测/证据不足/未知”局部评估 |
| 设备正前方轴 / 设备几何中心偏移 | ✗ 未文档化；外参只有 LiDAR↔IMU | ✗ | 需确认/标定：IMU 轴向（建议用走动方向与姿态对比验证）；设备中心偏移可选配置 |
| 记录结束后的“当前设备位姿” | 仅在任务运行时由 live 引擎产生 | post viewer 无 | post 用轨迹最后一帧 pose+持久化重力作为“设备最后位置”；旧图无重力 → 回退自由视角/灰显评估 |

---

## 4. 四项功能差距与我建议的方案

### 功能一：IMU 视角定位与跟随（最高优先级）

**现状差距**
1. 当前跟随仅 pivot 跟位置；朝向固定（-8°/180°/0° 斜俯视），不是“相机在设备处、朝设备正前方、观察方向水平”。
2. 没有重力 → 无法确定竖直轴/水平面。
3. 没有把设备姿态转到 viewer 轴；没有走动方向/上一时刻前方逻辑。
4. 没有物理相机位置 C；距离着色、透视相机后续都依赖它。
5. post viewer 无初始设备位姿（只 setTrajectory 位置，不 setFollow）。
6. 位置更新来自 CSV（~10Hz）；无平滑；pivot 直接跳。

**建议方案（不重构现有渲染器，新增“设备位姿相机”模式）**

- **数据契约**
  - native：`SlamResult.gravityWorld`（m/s²，world 系，指向下）；各引擎填充：
    - fastlio/fasterlio：`Eigen::Vector3d(s.grav)`；
    - smallpoint：`estimator.kf.x.gravity`；
    - twofast：水平化后的世界重力 `(0,0,-9.81)`。
    写入：telemetry JSON 增加 `"orientation":[qx,qy,qz,qw]`、`"gravity":[gx,gy,gz]`（及 `scanSeconds` 已有）；轨迹 CSV 在现有 12 列后追加 `gx,gy,gz`（保持旧列索引，旧侧车缺列视为未知）。
  - Dart：`MappingTelemetry` 增加 orientation/gravity；`TrajectoryCsv` 新增 `TrajectoryPose {t, tracked, position, quaternion, gravity?}` 与 `parsePoses()`（保留旧 `parse()` 兼容）；`TaskController._readTrajectory` 把最新完整 pose 传给 viewer；post viewer 读 sidecar 最后一帧 pose+gravity，作为初始“设备最后位姿”。
  - 单位与轴：world 重力向量与 native 同系；viewer 转换 `(gx,gz,-gy)`；四元数共轭/轴映射 `v_v = A · (R_w · (A^{-1} v_v))`，A 为 `(x,y,z)→(x,z,-y)`；**在实现前用已知朝向数据/走动方向做符号校验**。
- **相机模型**
  - 新增 `ViewerCameraPose { worldPosition C, forwardWorld, upWorld, valid }`（viewer 轴），在设备跟随模式下由 `DevicePose` 计算：
    - `up = -normalize(g_w)`（重力反方向）；
    - `forwardDevice_w = R(q) · forwardBody`（body 轴需确认；默认 +x，先验证）；
    - `heading` 见下；`forward = normalize(heading - (heading·up)up)`（保证严格水平、与重力正交）；
    - `right = normalize(cross(forward, up))`（或等价右手系，需与现有屏幕方向约定验证）；
    - **不让 roll 影响画面**：屏幕 up = 重力 up，保持地平线水平（设备侧倾不歪画面；如需 roll 可后续加选项）。
  - 复用现有 `Matrix4`/投影/拾取：新增“pose basis → 投影矩阵”路径（对 `(p - C)` 用 right/up/forward 基向量 + 现有 ortho/perspective/scale）。**不重写 `DiTreDiController` 的 orbit 路径**：`跟随位姿` ON = 设备位姿相机；OFF = 现有自由 orbit/全局。用户拖拽旋转/平移/缩放时 → 自动退出设备跟随（或暂停 yaw），显示“回到设备视角”按钮；选区/Focus 单指 tap 不受影响。切回 ON 时按最新 pose 重置。
  - 初始视角：live/replay 首个 tracked 且重力有效的 pose 到达后立即进入设备跟随（之前保持等待/原视角，不伪造原点）；post 用 sidecar 最后一帧 pose+重力作为初始；无 pose/重力 → 回退现有全局视角并提示“缺少位姿/重力数据，使用自由视角”。**设备中心**：默认用 `SlamResult.position`（IMU 原点；LiDAR↔IMU 外参已知，差异约 2–4cm）；如要求几何中心，增加 `deviceCenterOffset` 配置并标定（不擅自假设）。
- **正前方（heading）**
  - 需求里同时有“设备转动时相机朝向同步变化”和“走动方向为正前方；没走动保持上一时刻前方”。二者在**原地转身**时冲突：只按走动方向，原地转向不会转；只按姿态 yaw，走动方向漂移又不受约束。
  - 建议 **推荐混合方案**：
    1. 初始 heading：优先用姿态 `R(q)·forwardBody` 水平投影；若姿态/重力无效，则等首次有效走动方向；都没有 → 不启用跟随。
    2. 走动中（水平位移速度 > 阈值，如 0.12–0.2 m/s，在 0.5–1.0s 窗口内）：目标 heading = 走动方向（world 水平投影）；姿态仅做短期/初始参考，避免走动方向抖动。
    3. 静止/原地：使用姿态四元数的**相对 yaw 增量**（记录停止时的姿态参考）旋转 heading → 原地转身也能跟；若姿态无效则保持上一时刻 heading（用户的原兜底）。
    4. 从静止恢复走动：walking 方向与当前 heading 夹角小则连续；大则平滑对齐（避免跳变）。
  - 备选：严格按用户字面（走动才转向；静止保持），但原地转不跟，需要你确认接受。
- **平滑**
  - 位置：One-Euro/EMA（时间常数约 80–120ms）+ 小 deadband（1–2cm），大跳变（重定位/新任务）直接重置。
  - heading：单位向量 EMA（约 150–250ms）或 shortest-angle 低通；走动方向来自窗口位移；静止时相对 yaw 增量低通。
  - gravity：低通 + 每帧归一化（时间常数约 300–500ms；通常是常量，变化很小）。
  - 姿态：quaternion 可 slerp 用于初始/相对 yaw；**渲染跟随用 pose 更新**；如 10Hz 有可见台阶，增加 vsync 插值（位姿采样间 lerp/角度插值），延迟预算 <150ms；用回放/真机测抖动。
- **重要决策：第一人称近裁剪**
  - 严格全量（orthographic 不裁剪、设备后方点也投影）→ 所有点一直可见，但前后叠在一起（点云本性）。
  - 自然视锥（裁掉相机后方/近平面内点）→ 前方视角干净，但“后面”点暂时看不到（数据仍在，可转身/切全局/Focus）。属于视锥自然可见性，不是数据过滤；但字面上会隐藏点。**需确认**（见 §9 D4）。

### 功能二：基于相机距离的动态深度着色

**现状差距**：现有 `distance` 是到原点/支点的静态径向色（加载时算一次）；无相机位置；无每帧动态重着色；颜色在 `_rebuildColorLists` 预生成 `Point3D.color`；Canvas 批绘制没有逐点 Shader。

**建议方案（渲染层动态，不改源数据）**
- 新增独立着色模式 `ViewerColorMode.cameraDistance`（界面名建议 **`相机距离`**），与现有 `距离着色`（原点距离）、`高度着色`、`单色` 并列；原模式保留不删。默认是否切到“相机距离”待确认（推荐实时跟随默认启用，post 也默认或记忆上次）。
- **距离**：`d = ||P_world - C||`，其中 `C` 为 `ViewerCameraPose.worldPosition`（设备跟随=当前设备位置；自由/全局模式见 §9 D5）。使用完整 **display/active 点集**（不因距离过滤；远点 alpha 仍 0xFF）。
- **动态颜色映射（连续、无断层、无固定米数区间）**：
  - 每次相机 C 更新时，从当前点云距离分布取稳健锚点：`dNear = P10(d)`、`dFar = P90(d)`（可采样估计），对锚点做时间 EMA 防止闪；`t = clamp((d - dNear)/(dFar - dNear), 0, 1)`；`dFar≈dNear` 时给默认跨度。
  - 三停靠点连续插值（不是三段独立区间）：`t=0` 亮黄（如 `#FFE45C`）→ `t≈0.5` 蓝（如 `#2F7BFF`）→ `t=1` 暗蓝（如 `#0B1F5C`）；可在 RGB 或 HSV 上平滑插值；近越黄、中蓝、远暗蓝，无阈值断层。所有点保持不透明可见。HUD legend 用渐变条（可显示当前 dNear/dFar 或仅“近/远”）。
  - 相机移动（设备/位姿、自由模式 pivot）→ 重算全部点颜色；静止时缓存不重算；避免频繁闪烁（锚点 EMA + 相机 deadband）。
- **性能/平台现实**：
  - 当前是 `CustomPainter` + `Canvas.drawVertices`，颜色是逐顶点静态 ARGB；Flutter 的 `FragmentProgram` 只有 fragment 阶段，**无法给 `drawVertices` 的每个点传入逐点属性和逐点片段着色**；`ditredi` 也没有 shader/instancing。要 GPU 逐点算距离需要 `flutter_gpu`/原生 GL/自写 Impeller 管线，属于高风险大改，不建议本次引入。
  - 因此推荐：**在渲染层 CPU 重算颜色**（不修改 `_displayPoints`/`_sourcePoints`）：把“点位置 → 基础色 → 相机距离色 → Focus 调制 → 写入 `Int32List _colors`”合并进一次遍历；复用现有顶点缓冲；只在相机位姿/颜色模式/焦点/数据变化时重算；可用距离平方、LUT、按活动点集并行/隔离优化。当前 `buildFigures`+painter 本来每帧也遍历全部顶点做矩阵变换，新增一次距离/插值开销需压测（目标：不显著增加 10Hz 预览掉包/帧时间）。
  - 性能验收：真机/模拟器记录 paint 时长、掉包率；若超预算，再评估 GPU spike 或把动态颜色降级为“相机移动结束后重算”（但需求要实时，优先优化 CPU）。
- **数据完整性**：只换颜色；不删点、不移除远点、不设透明、不改 PCD；与超密/稀疏 density 的关系：只对当前 display 点着色（若最终决定“全量原始点”模式，则对全量着色）。
- **组合**：作为基础色模式之一；Focus 在其上做高亮/压暗；覆盖热力图是独立图层（不替换底色）。

### 功能三：Focus Mode（区域聚焦）

**现状差距**：没有 Focus；只有用户多边形选区（过滤，只显示选中点）；`_findNearestPoint` 已能 CPU 拾取最近点（双键：双指双击用作 pivot），可直接复用；单指 tap 目前被宿主用来关闭浮层。

**建议方案**
- 新状态 `FocusState { enabled, centerWorld, radiusMeters, selectedCount }`，**完全独立于 `_selectedIndices` 过滤**；不修改点/不删点。
- **开启与交互**：
  - 独立 `聚焦` 开关（see UI）；开启后单指 **轻点** 画布 → 复用的 CPU 点拾取（`_findNearestPoint`，120k pick budget、30px 半径；可针对 Focus 用更密/全 display 候选并 depth tie-break）；命中点 `Pc`（viewer 坐标）→ `centerWorld`；未命中 → toast `未命中点云`，保持原焦点/等待。
  - 区域：**以 Pc 为球心的世界空间球形半径** `focusRadiusMeters`（默认建议 **0.6m**；可选 0.3/0.6/1.0/2.0m 或先在设置里调），只选空间邻近点，避免屏幕多边形把前后无关点全选进来；显示 `已聚焦 N 点 · 半径 0.6m`。可随时再点重新选择（Focus 开启期间单指 tap 都用于重选，不关浮层）。
  - 关闭 Focus：恢复原基础色；再开保留/清空上次焦点可配置（建议开启时保留上次，或清空；推荐清空更直观）。
  - 手势：双指缩放/单指拖动仍操作相机；Focus 开启时**暂时禁用双点 pivot**（避免单击等待 double-tap 超时，反馈才“立即”；pivot 仍可从工具/重置操作）；退出 Focus 恢复。是否允许长按选中保留为选项。
- **高亮/压暗**：
  - 焦点内点：向暖白/亮青的高亮色混合（提高亮度/饱和度，RGB 向 `#FFF2B0`/`#7DF9FF` 混合，保持 alpha 1）。
  - 其他点：降低亮度/饱和度（如 RGB 乘 0.4–0.55 + 去饱和 40–60%，alpha 保持 0xFF），**不隐藏、不透明、不删除**；仍可见形状。
  - 先应用基础色（相机距离/高度/单色），再应用 Focus 调制；与覆盖热力图独立（点仍按 Focus 调制；热力图层单独绘制；二者开关互不影响）。
  - Focus 选中点集合可在相机/设备移动时保持 **世界空间固定**（不随屏幕漂移）；直到重新点选/退出；若扫描新点进入球内 → 自动纳入高亮（每帧/数据更新时判断）。
- **UI**：建议在查看器加一个小型 `分析` 浮动条（见 §7）：`聚焦` 开关（key 如 `viewer-focus-toggle`）；开启后显示顶部/底部提示条 `聚焦模式：轻点选择区域 · 再点重新选择` + 关闭按钮；`聚焦半径` 选择放显示/工具面板或提示条。保留现有 4 工具/显示/工具双浮窗的结构，不重排。

### 功能四：Coverage Heatmap（扫描完整度热力图）

**数据是否足够？**
- 没有目标表面模型/平面图/真值 → **不能计算真实“场景完成率”或“还应扫多少”**；也不能把“无点”直接等同“未扫描”（可能是空旷、遮挡、FOV 外、超出量程、被移走）。
- 没有每点观测来源 → 不能直接统计“同一点被几个不同位置观测过”、真实入射角/扫描质量；PCD Viewer 也没有 normals/intensity/scan id。
- 有的：全量点坐标、轨迹位置/时间（每 scan）、姿态四元数（CSV）、（新增后）重力向量、每 scan 的 effective/matches/imuGaps/processing_ms。可做**局部、可解释、启发式**的覆盖评估，明确标注为估计，不显示伪精确百分比。

**建议 v1：局部覆盖评估（只用现有数据，不新增 native 逐观测统计）**
- 新模块 `CoverageEvaluator`：
  - 坐标：用重力对齐的水平面（up=-g_w）；将点投影到水平面做 **1m × 1m 网格**（可配 0.5–2m），聚合整列高度；每个 cell 记录：原始全量点数 N（`_sourcePoints`/PCD 全点，**不是 current display subset / density 采样**）、高度范围/垂直分布、最近传感器距离 `dNear`、邻域占用、以及轨迹的**经过次数 passCount**（把轨迹按时间切成访问段；一段内任一 pose 距 cell 中心/点 ≤ `R_eval` 算一次“接近”；这是“重复观测机会”的代理，不是真实逐点重复观测）。
  - `R_eval` 数据驱动：如全体点“到最近轨迹位姿距离”的 P95（并设合理上下限），超过它的 cell 标为**未知/无法判断**而不是红；不能用随意固定米数阈值。
  - 评估范围（footprint）：轨迹附近且有点/邻接已有点的局部区域；不把整张地图或空旷区域都算“未扫描”。
- **分类（只显示类别 + cell 数；不显示 %）**：
  - **绿色「已观测·证据充分」**：有足够原始点、局部密度/分布良好、距离较近、≥2 次经过/重访机会。阈值按采集数据校准并可配置（不同 cell 面积/高度/场景；不要单看“有 1 个点”）。
  - **黄色「覆盖不足」**：有点但证据弱：点数/局部密度低、距离远、仅单次经过、垂直分布缺失等。
  - **红色「无有效数据/严重不足」**：仅在**评估范围内**（轨迹可达且邻近已观测区域）但无点或极少点 —— 文案写成“评估范围内无有效点，建议复核”，**不断言未扫描**。
  - **灰色「无法判断/范围外」**：无重力/无轨迹/无数据依据/远离轨迹/空旷无表面证据；**未知 ≠ 未扫描**。
  - 说明：2D 地面网格把整列高度聚合，不区分“墙的背面/高度层”；这是 v1 局限，不能宣称完整覆盖。
- **显示**：
  - 独立 `覆盖热力图` 开关；开启后在**原始点云（当前基础色/Focus）之上/之下**叠加独立半透明色块（按重力水平面 grid 投影，与点云同坐标、同投影矩阵），可加细边线；可调透明度；关闭即移除；**不替换原始点云、不修改颜色数据/源点**。
  - 图例/状态：绿/黄/红/灰四色 + 各类 cell 数 + 评估参数（cell 大小、R_eval、说明“局部启发式，非完成率”）。控制面板仍不显示数据（图例放在 viewer 的独立浮条/状态浮层）。
  - 更新：live 扫描中按 debounce（约 0.5–1s）增量更新 cell 点计数/轨迹经过；新数据进入即更新；post 打开时从全量 PCD + 轨迹 sidecar 计算；无重力/无轨迹 → 灰显/提示不可评估。计算量：275k 点分箱 + 轨迹网格遍历 ~几十 ms 级（需实测），不要每帧全算；放 isolate/缓存。
- **v2（可选，若需要更真实的“重复观测/角度/质量”）**：
  - native 在每次 scan 配准后，对当前 scan 的 world points 按网格累计：`obsCount`（不同 scan 数）、每 cell 的 range/入射角（需要点法线或平面拟合）、有效匹配/残差质量；持久化 sidecar（或 PCD 旁 `_coverage.json`）。这需要改 native 数据结构 + 重建 `.so` + post 读取；成本高于 v1，但才能支撑更接近“覆盖质量”的判断。建议 v1 先上线、与真实数据校准后再决定是否做 v2。

---

## 5. 建议新增 / 修改的类与模块

| 类型 | 文件 / 类 | 说明 |
|---|---|---|
| 修改 | `lib/viewer/point_cloud_viewer.dart` `PointCloudViewerController` | 移除 0.24 `_renderPointsForPaint` 局部球裁剪 + 轨迹 1.15× 截断（改回全部 active 点/完整轨迹）；接入 `DevicePose`/`ViewerCameraPose`；新增动态颜色解析、Focus 状态、拾取路由、Coverage 状态/刷新；保留现有相机 orbit、选区、密度、透视、follow/range 外观 |
| 修改 | `lib/viewer/scene_painter.dart` | 增加 pose-camera 矩阵路径（或从 controller 取 camera basis）；增加**渲染层颜色解析**（基础色→相机距离→Focus 调制→颜色缓冲），不依赖 `Point3D.color` 静态值；覆盖层绘制入口（独立于点云 vertices）；保持单例 painter & 缓冲复用 |
| 修改 | `lib/viewer/viewer_settings.dart` | 新增 `ViewerColorMode.cameraDistance`（label 相机距离）；Focus 半径/覆盖网格默认参数/常量；不改现有默认超密/正交；明确 `kViewerInteractionPointLimit` 是否保留 |
| 修改 | `lib/viewer/trajectory.dart` | 保留 `parse()`；新增 `TrajectoryPose`/`parsePoses()` 解析 `qx..qw` 与新增重力列；兼容旧 CSV；sidecar 读取 pose/gravity |
| 修改 | `lib/engine/engine_models.dart` / `lib/engine/mapping_bridge.dart` | `MappingTelemetry` 增 orientation/gravity（及解析/测试）；如有必要暴露新 native 字段 |
| 修改 | `lib/task/mapping_task_controller.dart` | `_readTrajectory`/轮询把完整 pose 传给 viewer；平滑所需时间戳；post 无变化（另见 pcd page）；新任务重置 smoothing |
| 修改 | `lib/ui/library/pcd_viewer_page.dart` | post 初始：读取最后 pose+重力 → viewer 初始设备相机；无数据回退；analysis 图层开关/图例接线 |
| 修改 | `lib/ui/live/live_mapping_page.dart`、`live_widgets.dart`、`live_control_panel.dart`、`live_hud.dart`、`live_controls.dart` | Focus/热力入口（推荐共享 `分析` 浮条，不动控制面板零数据原则）；跟随状态提示/回退；保留 0.24 独立退出全屏、视野模式等 |
| 修改 | `lib/ui/viewer_settings_page.dart`（及 `map_tools_panel.dart` 如需要） | 相机距离着色 chip/图例；Focus 半径；热力图参数/图例（若放显示面板）；不改现有 keys 语义 |
| 修改 | native：`native/include/slam_engine.h`、`native/src/engine.cpp` / `smallpoint_engine.cpp` / `twofast_engine.cpp`、`runtime.cpp`、`slam_pipeline.cpp` | `SlamResult.gravityWorld`；telemetry JSON orientation/gravity；轨迹 CSV 追加 gravity 列；逐引擎填充/有限性校验；重新 native 构建（Gradle externalNativeBuildDebug / assembleDebug，离线 NDK 27）；`native/` 由根 CMake 编译，非预编译黑盒 |
| 新增 | `lib/viewer/viewer_pose.dart`（建议） | `ViewerDevicePose`（position/quaternion/gravity/timestamp/tracked）、`ViewerCameraPose`（worldPosition/forward/up/valid）；坐标轴转换、basis 构造、heading/smoothing（`PoseHeadingTracker`、`ViewerPoseSmoother`，One-Euro/EMA） |
| 新增 | `lib/viewer/viewer_color_pipeline.dart`（建议） | `CameraDistanceColorMapper`（动态锚点/连续渐变）、`ViewerColorResolver`（base→cameraDistance→focus 调制→ARGB；纯函数，便于单测/基准）；不修改原始点 |
| 新增 | `lib/viewer/focus_state.dart`（或合入 controller 附近） | `FocusState`、`FocusRadius` 预设；焦点选择/重选/关闭；world 球判定；与 `_selectedIndices` 明确隔离 |
| 新增 | `lib/viewer/coverage_grid.dart`（建议） | `CoverageClass { sufficient, weak, noData, unknown }`、`CoverageCell`、`CoverageGridAccumulator/Evaluator`；全量源点+轨迹+重力；无 % 输出；可测试纯逻辑 |
| 新增 | `lib/viewer/coverage_overlay.dart` 或 scene painter 内 | 独立覆盖层绘制（半透明色块/边线，同一投影矩阵）；不替换点云颜色 |
| 新增 | `lib/ui/viewer_analysis_bar.dart`（建议） | 共享 `聚焦` / `热力` 开关 + Focus 提示条 + 热力图例（绿/黄/红/灰 + cell 数 + “局部评估，非完成率”）；live/post 共用，避免控制面板堆数据 |
| 修改 | 现有测试 + 新单测 | 见 §8；native 侧需用实机/回放验证重力/姿态符号；不删现有 0.23/0.24 覆盖（除按新原则调整的裁剪断言） |

> 不新增第三方依赖；不引入 Mesh/法线估计库（除非你同意 v2 coverage 做局部法线）；不重构 `DiTreDiController`/ditredi 主体。

---

## 6. 实现顺序、交付与验证

| 阶段 | 内容 | 交付/验证 | 主要风险 |
|---|---|---|---|
| **P0 数据契约 + 完整性回退** | ① 撤 0.24 局部球/轨迹裁断（全部 active 点、全轨迹；`renderedPointCount` 恢复为 active 点；更新 0.24 测试/文档）；② native `gravityWorld` 逐引擎 + telemetry/CSV 输出；③ Dart pose 模型/解析（quat+gravity）；④ 用已有回放校验轴向/单位/符号 | native 构建通过；Dart 解析单测（旧/新 CSV）；回放录一段含转身的轨迹，输出 pose/gravity 序列核对；全量渲染计数测试（不再有球外被隐藏） | native 构建/ABI；FAST-LIO2 world 非 z-up；各引擎重力符号/朝向；旧侧车兼容 |
| **P1 功能一：IMU 视角定位与跟随** | pose→viewer 轴/重力水平面/heading；pose 相机矩阵（复用现有投影）；平滑/走动方向/相对 yaw；live 默认进跟随；初始终态等待/回退；post 用最后 pose+gravity 初视角；手动手势切自由/回到设备视角；范围仅缩放/环，不裁剪 | 单测：坐标变换（已知 quat/gravity→期望 forward/up）、水平性（forward·up≈0）、heading 走动/静止/原地转、平滑无跳变/延迟界；回放/真机：初始在设备位、朝正前、随移动/转动；记录抖动/延迟；模拟重力缺失回退 | 坐标系符号；走动方向噪声/原地转向；CSV 延迟（~100ms+IO）；首帧/重定位跳变；orthographic 近裁剪决策 |
| **P2 功能二：相机距离动态着色** | `cameraDistance` 模式；渲染层距离→动态锚点→连续渐变→ARGB；与现有距离/高度/单色并存；图例；颜色随 C 更新；缓存/性能 | 纯函数单测（d 连续、三色停靠、无断层、无透明、远点仍在）；渲染计数不因颜色减少；相机移动前后颜色变化；性能基准（275k/112k 点、10Hz 回放掉包与帧时间） | CPU 重着色开销（无逐点 shader）；锚点抖动/闪烁；全局/自由模式 C 的定义；超密/原始全量点性能 |
| **P3 功能三：Focus Mode** | `Focus` 开关；tap 拾取（复用 CPU picking）；世界球半径；高亮/压暗（alpha 保持）；重选/关闭；手势与 double-tap 冲突处理；与基础色/热力组合；UI + 提示 | 单测：点选中/半径边界、渲染点数不变（无隐藏）、非焦点仍可见、颜色调制、重选/关闭、相机拖动不误选、关掉恢复；回放/截图 | 拾取密度/重叠点误选；tap 延迟（double-tap）；大半径误选；与选区/热力 UI 混淆；颜色对比 |
| **P4 功能四：Coverage Heatmap** | 数据驱动 `R_eval`；1m（可配）重力水平网格；全量源点+轨迹经过/距离/密度证据；四类（绿/黄/红/灰）；独立叠加图层 + 图例（无 %）；live 增量更新、post 静态；缺重力/轨迹→灰/不可评估 | 纯逻辑单测：已知合成点/轨迹 → 四类边界、未知不误报、更新增量、无重力/无轨迹；真实 0.24 PCD 回放显示；图例 cell 计数；性能（网格计算耗时）；不修改点云颜色/点数的断言 | 观感误导（假精度/假“未扫描”）；阈值校准；2D 高度聚合局限；缺 per-point 观测；覆盖层遮挡/杂乱；post 旧图无重力/轨迹；实时刷新开销 |
| **收尾** | 全量 `dart format`/`flutter analyze`/`flutter test`；回放 + 真机（若可用）验证；APK；证据/文档；GitHub（按你确认后） | 版本 0.25.0+34（建议）；证据目录；不删除 0.21–0.24 功能 | 回归/性能；native/Flutter 两个构建链路 |

顺序理由：**P1 是基础**（相机 C/朝向/重力全部依赖它，也决定相机距离与覆盖率坐标）；P2 依赖相机 C，可先做样式/纯函数但需 P1 的 C 才能完整；P3 与 P1/P2 基本独立，可在 P2 之后或并行（渲染颜色管线就绪后最省）；P4 数据缺口最大、最容易误导，放最后并在 P1 数据契约与真实回放上校准。

---

## 7. UI 建议（不改 0.24 的“控制面板零数据”）

- **共享 `分析` 浮条**（live/post 共用，建议放 viewer 左下或底部居中；与 控制/退出全屏/数据胶囊/现有 4 工具分开）：
  - `聚焦` 开关（选中高亮）+ `热力` 开关；开启 Focus 后提示条 `轻点选择关注区域 · 半径 0.6m · 再点重新选择`（可点 `退出`）；点热力后显示图例（绿/黄/红/灰 + cell 计数 + `局部评估，非完成率`）。
  - 不把指标放进 `控制` 面板（保留 0.24 按钮-only）。
- 备选：post 底部工具加 `聚焦`/`热力` 两个 pill；live 放 `控制`/`显示` 面板。若你偏好在现有 `显示设置` 里加“辅助分析” section，也可；但 Focus 要“顺手点选”，独立开关更直观。
- 保持 `跟随位姿` 现有开关（语义升级为设备姿态跟随）；`视野模式` 保留为缩放/环（不再影响点是否显示）；`全局` 回到自由 orbit；新增 `回到设备视角` 提示按钮；`显示` 中新增 `相机距离` 着色 chip；`聚焦` 与现有 `自由选区` 明确区分（选区=筛选，Focus=高亮）。

---

## 8. 主要技术风险与缓解

1. **Native 坐标系/重力符号**：FAST-LIO2 world=初始 IMU 系；不能 z-up。逐引擎输出 `gravityWorld`，用回放 + 走动方向/姿态交叉验证；未知/无效 → 不启用设备跟随并明确提示。风险高、必须先做。
2. **相机模型改造**：现有为 orbit/Euler；引入 pose basis 必须与现有矩阵/拾取/选区/参考环/环半径一致；用已知点投影单测 + 与现有 orbit 模式回归；手动手势与自动跟随冲突策略需明确。
3. **GPU Shader 不可直接用**：`drawVertices` 无逐点 shader/属性；FragmentProgram 仅 fragment；GPU Picking 也不存在。用 CPU 渲染层重着色 + 复用缓冲 + 按需重算；压测不达标再评估 `flutter_gpu`/原生 GL（大改，需另批）。
4. **性能**：默认超密 0.08m 下 ~112k 显示点；全量原始 275k+ 如果做“原始档”更重；动态颜色、Focus、覆盖计算、pose 平滑都可能增 CPU；缓存、增量、debounce、只在变化时重算、避免对象 churn；真机 + 回放掉包/帧时间双验收。
5. **Coverage 误导**：无目标模型/观测来源 → 不能称完成率；用四类 + cell 计数 + 明确“局部估计”，红色仅“评估范围内无有效点”，灰色未知；阈值按真实数据校准；v2 需 native 逐观测统计。
6. **Focus 拾取**：点云密集/重叠、屏幕投影距离半径、picked 点与所选区域歧义；复用 `_findNearestPoint` 但调高候选密度/深度 tie-break；半径默认小（0.6m）；显示选中点数；相机手势不触发重选（仅 tap）。
7. **0.24 回归**：去掉 cull 后 1m 室内视图不再被裁剪（可能看到更多远层——符合新原则）、测试/文档/证据需更新；保留 0.24 超密任务追踪证据的边界；Focus/热力不能改现有 `ViewerSettings`/选择/持久化 keys 语义。
8. **旧图/旧侧车**：无 quat/gravity 的旧 PCD 侧车；post 初始回退自由视角、覆盖灰显/不可评估；新轨迹列向后兼容。
9. **延迟/抖动**：CSV IO+轮询 ~100ms+，位置/朝向 EMA 不能过大；需实测走动/转向曲线调整时间常数；大跳变重置避免拖尾。
10. **UI 拥挤/误触**：额外开关不能挡住画布/控制；Focus 单指 tap 与 double-tap/浮层关闭的冲突；用小浮条 + 提示 + 退出；保留 0.24 布局回归测试。

---

## 9. 需要你确认的决策（建议项在括号内）

- **D1 0.24 局部球渲染裁剪 / 轨迹局部截断**：按新原则**撤掉**，跟随只改相机/缩放/环；所有 `_activePoints` 与完整轨迹参与渲染。（推荐：撤掉，必做）
- **D2 “所有点云数据参与显示”的严格程度**：
  - A（推荐先这样）：撤掉 0.24 的球/轨迹裁剪；保留既有**用户可调体素密度**（原始 `_sourcePoints` 全部保留；默认超密 0.08m 仍是体素代表点）；新功能（距离着色/Focus/热力）不再过滤任何点。
  - B：字面要求每个原始点都绘制 → 新增“原始全量”密度档并设为默认（275k+ 点，10Hz 预览/颜色重算性能风险大，需要重新压测/可能需 GPU 或更低帧率）。
  - 另：手势期间现有 25k 临时降采样保留还是取消？（推荐保留，属于交互 LOD，手势后恢复；若你要求任何时刻全量则取消，性能风险同 B）
- **D3 设备中心**：用 SLAM/IMU 位置（`SlamResult.position`；LiDAR↔IMU 外参已知）作为“设备空间中心”近似（误差约 2–4cm）？还是需要精确设备几何中心偏移（请提供/允许配置 `deviceCenterOffset`）？（推荐先 IMU 原点 + 可配置偏移）
- **D4 第一人称近裁剪**：orthographic 下是否裁掉设备后方/近平面内的点？
  - A 严格全量：不裁，前后都投影（所有点始终可见，但前后叠加；点云本性）。
  - B 自然视锥：裁设备后方（前方画面干净；后方点仍在数据里，转身/切全局/Focus 可见）。
  - 推荐 B（自然第一人称），但与你“所有点仍参与显示”的字面冲突，请确认；若选 A，设备转身后后方点仍会在屏幕叠加。
- **D5 正前方来源**：推荐**混合**（走动中=走动方向；静止=姿态四元数相对 yaw 增量，原地转身也跟随；初始=姿态前向/首次走动；无姿态=上一时刻前方）。还是严格按字面“走动方向 + 静止保持上一时刻”（原地转向不跟）？（推荐混合）
- **D6 距离着色的相机位置 C**：设备跟随模式下 C=设备位置；自由/全局模式 C=最近一次设备位置 还是 视图中心(pivot)？无位姿的 post 图 C=？焦点/距离是否在设备移动时保持为世界点？（推荐：有设备位姿时始终用设备位置；无位姿 post 用初始视图中心/可切换；焦点世界固定）
- **D7 “相机距离”是否设为默认着色**：新增独立 `相机距离` 模式（保留旧 `距离着色`）；推荐实时跟随默认启用、post 也默认或记忆上次？（请确认默认）
- **D8 Coverage v1 范围**：接受**局部启发式 1m 地面网格**（全量源点 + 轨迹经过/距离；四类；无百分比；不声称完成率）作为 v1？是否要求 v1 就加入 native 逐观测统计（观测次数/入射角/质量）——成本/时间更高？（推荐先 v1，用真实回放校准后再决定 v2）
- **D9 UI 入口**：推荐共享 `分析` 浮条的 `聚焦`/`热力` 两开关 + Focus 提示/热力图例；还是放进 post 底部工具/显示面板？Focus 半径默认 0.6m 是否 OK？

---

## 10. 本轮未做

- 仅阅读与分析代码/数据；**未修改任何现有代码、未新增代码文件、未改动 native、未重新构建 APK、未提交/推送 GitHub**。
- 本文档 `docs/PCD_VIEWER_0.25_PROPOSAL.md` 为本次分析交付；等你确认 §9 的决策后，再按 P0→P4 分阶段改动并逐步验证。
