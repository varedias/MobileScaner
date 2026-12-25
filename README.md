# MobileScaner · PointTrail — Mid-360 实时采集建图（Capture 融合版）

> **0.26.0+35** · Flutter 3.35.6 / Dart 3.9.2 · Android（arm64-v8a / x86_64）· **横屏 · Capture 风格浅色 UI · 默认全屏 · 第一人称相机（初始=世界原点第一人称；实时=设备实际位置跟随；FOV 65° 透视 · 近 0.08m/远 300m · 可切正交 · 重力水平前向 · 回到第一人称）· 重设计距离着色（默认三模式：距离着色/高度着色/单色；亮黄→青→饱和蓝→浅蓝连续渐变 · P10/P90 动态锚点 + 平滑 · 真实相机位置 C）· Focus Mode（1.2 m 世界球邻域 · 亮青高亮 · 非聚焦保留距离色相仅降权重 · 不筛点 · 独立于选区）· 彻底取消 Coverage/热力/覆盖率（无分析器/网格/图例/UI）· 全量点与完整轨迹渲染（无距离裁剪）· 轻量分析栏（聚焦 / 回到第一人称）· 默认超密 0.08m · 视野模式（室内 1m / 标准 5m / 室外 10m = 参考环；第一人称下仅作局部参考环/自由观察范围）· 控制面板只留按钮 · 退出全屏独立按钮 · 右侧建模数据折叠（`数据` 胶囊）· PCD 查看器四工具（适配/工具/显示/全屏）· 双浮窗 · 回放中调速度（默认 0.75×）· 体素密度控制（不按点数、不丢旧点）· 路径/轨迹可开关 · 文件多选/全选**
> Capture 的采集 / 文件管理 / PCD 查看器 / 注册码 + PointTrail 的 C++ SLAM 算法，融合为一个**无服务器、无登录**的实时建图应用。

一句话：**Mid-360 UDP 数据 → 采集层 → 实时 SLAM → 同一个 PCD 查看器实时显示 → 保存 `L_<采集开始时间>_H.pcd`**；也可切换「保存录包」只保存 `L_<采集开始时间>_H.zz`（classic PCAP）。测试阶段可 **回放 `.zz` / `.pcap` 建图**：从 **文件 → 录包卡片 → 回放测试** 进入（建图首页不再放导入按钮）。完整架构、数据流、生命周期与限制见 **[`docs/FUSION_ARCHITECTURE.md`](docs/FUSION_ARCHITECTURE.md)**；本版（0.26）验证记录见 **[`docs/evidence/0.26/README.md`](docs/evidence/0.26/README.md)** 与 [`docs/evidence/0.26/verification.txt`](docs/evidence/0.26/verification.txt)**（含真实回放、第一人称/FOV/距离渐变/Focus 截图、性能与回归）；0.25（首版 IMU 位姿相机/动态相机距离/Focus/Coverage；**其中 Coverage 已在 0.26 彻底取消**）见 `docs/evidence/0.25/`；0.24（正交投影默认/超密/视野模式/控制面板只留按钮）在 `docs/evidence/0.24/`，0.23（跟随当前位姿/5m 近场/参考环）在 `docs/evidence/0.23/`，0.22（右侧数据折叠/显示与地图工具双浮窗）在 `docs/evidence/0.22/`，0.21（简洁首页/回放中变速/文件全选/Capture 图标/密度控制/轨迹可开关）在 `docs/evidence/0.21/`，0.20（速度可调/流式出图/路径）在 `docs/evidence/0.20/`，0.19 在 `docs/evidence/0.19/`，0.18 在 `docs/evidence/0.18/`，0.17 在 `docs/evidence/0.17/`，0.16 在 `docs/evidence/0.16/`，0.15 在 `docs/evidence/0.15/`。GitHub：`varedias/MobileScaner`（`main` 与 `feature/live-capture-fusion` 持续推送至 0.26.0）。

> 0.14 及更早版本（PCAP 回放 + PCD 查看器、选型对比）保留在历史文档：[`CAPTURE_VIEWER_FUSION.md`](docs/CAPTURE_VIEWER_FUSION.md)、[`VIEWER_COMPARISON.md`](docs/VIEWER_COMPARISON.md)、[`SIMPLIFIED_CORE.md`](docs/SIMPLIFIED_CORE.md)。

### 0.26.0 更新（第一人称原点相机 + FOV 65° 透视 · 亮黄→青→蓝→浅蓝距离渐变 · Focus 1.2m 亮青高亮 · 彻底取消 Coverage）

按 P1 第一人称相机 → P2 动态距离颜色 → P3 Focus Mode → P4 清理 Coverage 实施；保留 `PointCloudViewerController` / `PointCloudScenePainter` / `DiTreDiController` / Canvas+Skia，无新依赖/无新 GPU 框架；不改原始点云/加载/文件管理；不通过删点/过滤/隐藏点实现视觉效果（仅标准投影的视口/近远平面裁剪，数据、显示集、渲染列表、颜色缓冲始终完整）。真实回放与截图见 [`docs/evidence/0.26/README.md`](docs/evidence/0.26/README.md)。

- **P1 第一人称相机（原点初始 / 实时设备跟随）**：新增 `lib/viewer/first_person_camera.dart`（`ViewerFirstPersonConfig`、`FirstPersonCameraProjection`、FOV/near/far/缩放常量）。**默认第一人称 = 真实透视 + 垂直 FOV 65°**（2400×1080 逻辑 914×411 → 水平 FOV ≈109.5°；16:9 ≈96°；比旧 60° 水平视角更开阔，边缘畸变可接受；`setFirstPersonFov` 35°–85° 可调）；focal = `(viewportHeight/2)/tan(vFOV/2) × (userScale/3.0)`（userScale=3 为中性，双指缩放 0.5–12×，保留缩放能力）；near=0.08m、far=300m；深度映射 NDC [−1,1] 用于近远/视锥裁剪。`透视投影` 开关在**第一人称**下默认开（可切第一人称正交：同一 FOV 在 5m 参考深度的像素/米 = focal/5，避免切换时 5× 突变），**自由 Orbit** 仍保留原默认正交 + 同一开关切透视；两种模式各自记住开关。**Post 初始 = 原点第一人称**：`activatePostDevicePose` 用轨迹**最新有效姿态+重力**确定水平前向/竖直方向，相机放在**世界坐标原点 (0,0,0)**（不是末位姿/点云中心/包围盒中心），`pivotSource=0`、`cameraWorldPositionViewer=0`、`deviceCameraPose.position` 仍保留末位姿、`sceneBounds` 为原点周围整图、无参考环；`firstPersonAtOrigin=true`。**Live = 实时设备跟随第一人称**：`updateDevicePose` 把相机锚定到当前设备实际位置（`firstPersonFollowingDevice=true`，`cameraWorldPositionViewer=device pos`，pivot=device pos；标准范围下局部 ±15m 仅作参考环/自由观察边界）；首帧位姿≈原点，之后随设备移动/转动。旧 12 列/无姿态+重力/无侧车：不伪造位姿，保持原自由 Orbit 全局视角（“回到第一人称”不显示）。**手动自由观察**：单指拖动 → 退出第一人称进入原 Orbit（同朝向 Euler 交接、pivot=当前相机锚点、默认 3×、整图边界；不要求缩放无缝）；`回到第一人称`（key `viewer-return-first-person`，live 回调 `task.setFollowPose(true)`；post 省略回调直接 `controller.setFollowEnabled(true)`）→ live 回设备最新位置 first-person / post 回原点 first-person；`适配` 在第一人称回到锚点+默认缩放、保持第一人称；双指第一人称仅缩放；双击选支点只在自由 Orbit 可用。`updateLivePose` 仅旧数据 legacy；`resetDevicePose` 回看重载旧图清状态；post 手动时若有新姿态到达仍保持原点锚（只有 live position source 才设备跟随）。**验证**：post 原点第一人称视角真实截图见证据 01；焦点/拖动/回位 02–04；显示面板 05–06；live 全流程见证据 07+。
- **P2 距离颜色重设计（合并为主 `距离着色` 并设为默认）**：颜色模式回归 3 个：**`距离着色`（默认；动态相机距离）**、`高度着色`、`单色`；移除重复的 `相机距离` 芯片/枚举（旧保存值 `cameraDistance` 自动回落默认新距离模式；仍持久化用户选择的模式）。新渐变 5 段连续插值：近 **`#FFE600` 鲜亮黄** → 0.22 **`#4AEBFF` 亮青桥接**（避免黄→蓝直接 RGB 插值出现灰绿/暗黄）→ 0.50 **`#1E6BFF` 饱和蓝** → 0.78 `#66B0FF` → 远 **`#AFD6FF` 浅蓝**；alpha 恒 FF、无硬分界、无灰段（测试断言每个采样 max−min ≥60）；远点变浅但不白/不透明；最近点高饱和亮黄。**C = 真实相机世界位置**：原点第一人称 → (0,0,0)；live 跟随 → 当前设备位置；自由 Orbit → 真实 eye（pivot 沿视线后退 `max(3, 0.75×spread)`，**绝非 pivot**）；相机移动/设备移动/旋转时随实际位置重算。动态锚点仍为当前 active 点距离样本（≤4096 stride）的 **P10/P90** + EMA(0.22) 平滑（首帧 snap；退化跨度 ≥0.75m；near≥0.25m）；旋转（第一人称）只改朝向不改 C/目标距离（EMA 仍可向同一目标收敛，不引入新目标）；前后移动会改变 C→锚点/颜色及时响应。渲染层复用 `Int32List`（长度=active 点；distance 模式不再构建逐点 Point3D 色表；`DynamicPointCloud3D` 逐点读 buffer）；不删远点、不透明、不改源颜色；高度/单色原义不变（Focus 激活时才使用动态调制 buffer）。图例 `距离着色 · 近亮黄 → 蓝 → 远浅蓝`（近/远标签，无固定米数阈值）；`kDistanceLegendColors` = 5 段新色。**实测**：真实图 111,841 display/279,110 raw 点：P10≈2.57m、P50≈6.84m、P90≈15.81m（原点，单位 m）；free orbit 截图可见黄→青→蓝→浅蓝连续带（03）；默认打开即新渐变（01）。
- **P3 Focus Mode 优化**：默认半径 **0.6m → 1.2m**（`kViewerFocusDefaultRadiusMeters=1.2`；真实三维世界距离球，仍以拾取点为中心；`setFocusRadius` 0.1–10m 可调；UI 暂无滑杆）；**亮青高亮 `#45F2FF`** 直接使用（不再与底色混暖白变灰；高饱和/高亮、一眼可辨）；非聚焦点**保留原距离/高度/单色色相**，仅亮度 ×0.42 + 饱和度 ×0.92（仍可见、不灰化整体；distance 模式下非聚焦=原相机距离色降权重，聚焦=亮青优先）；全部点仍绘制（alpha FF；`renderedPointCount`/`displayPointCount`/`sourcePointCount` 不变；不参与选区/`_selectedIndices`；不改源点）；`focusAt` 仍复用 `_findNearestPoint`（第一人称透视投影下按可见投影拾取；视锥外/后方不可选）；轻点选择/重选、`清除` 保持模式、`退出` 关闭恢复原色；轻点路由/双击 pivot/相机拖动规则保留（Focus 下轻点不触发 host onTap；第一人称双击 pivot 关闭）。实测 02：真实 111,841 点图，1.2m 球 `已选中 1735 点`，亮青簇清晰、外围保留橄榄黄/深蓝距离色相（不是灰色），轨迹仍可见。
- **P4 彻底取消 Coverage Heatmap**：删除 `lib/viewer/coverage_analyzer.dart`、`coverage_overlay_painter.dart`、`coverage_palette.dart`、`test/coverage_analyzer_test.dart`；移除 controller 的累加器/结果/输入/节流/叠加层/`coverageEnabled` 等全部成员与 `loadSnapshot/clear/beginLivePreview/append` 钩子；移除 TaskController 的 `CoveragePose` 输入；移除 post `_loadTrajectory` 的 coverage 输入/重算；移除 `ViewerAnalysisBar` 的 `热力` 开关与图例/不可用卡；`HOT` 相关 key 全部消失；分析栏只保留 **`聚焦`** 与 **`回到第一人称`**。不删除点云/轨迹/原生重力姿态（第一人称仍需）；0.25 证据文档与历史说明保留并标注 Coverage 已在 0.26 取消。UI 断言无 `热力`/`viewer-coverage-*`/`%`/`覆盖`；`pcd_viewer`/live 测试扫描确认。
- **UI/交互**：保留原控制面板、退出全屏、四工具、双浮窗、三色芯片（`viewer-color-distance/height/flat`）、`透视投影` 开关、密度/轨迹/坐标轴/点大小等；分析条现在更小（仅 Focus + 条件性的 `回到第一人称`），live 全屏/窗口化与 post 共用；post 窗口 `compact` 仅影响内边距/字号；不再有 R 说明/热力图例；全屏 live SnackBar 顶部居中等 0.25 行为保留。
- **验证**：`flutter analyze` 无问题；`dart format --output=none --set-exit-if-changed lib test` → 83 文件 0 变更；`flutter test` **329 项全过**（`00:48 +329: All tests passed!`；较 0.25 净 −28 coverage + 16 新 first-person 等）。套件：first_person_camera 16、controller 29、widget 9、color pipeline 11、color preference 5、task 24、live 44、pcd_viewer 27、viewer_settings 13、license 7、trajectory 8、engine/其余保持通过。最终 clean APK 真实回放（`test_replay (7).zz`，0.75×，宿主空闲）：`L_20261225_115456_H`，**283,889 点 / 731 有效匹配 / 77.9 ms / 00:33**；轨迹 **227 行 / 207 tracked（91.2%）/ 207 行全部带重力**；最终 live 实测 Focus 1.2m `已选中 516 点`（截图 09–13）。一次早期回放因宿主同时跑测试仅 tracked 19 行/25,501 点，未采信并重跑。实测截图 01–13 见证据。
- **APK**：`releases/mobilescaner-0.26.0-debug.apk` **134,590,002 B**，SHA-256 `044DD9D1CBC5D34A9F35BFD4278A02E9426E5943193C0331B528F8E3D04B4552`（`SHA256SUMS.txt` 已追加；干净重打包 1m33s、无 zip 空洞；安装后 `versionName=0.26.0/versionCode=35`，已在本 APK 上完成最终回放/回看验证）。
- **限制**：仅 Android 模拟器实测（vivo 真机锁屏不可用；iOS/Web/桌面未运行）；第一人称依赖有效姿态+重力，旧 12 列/无侧车保持自由 Orbit（不假设 z-up）；live 首个有效位姿到达前短暂保持自由 Orbit；`Pose 相机` 近远/视口裁剪是标准投影（点在数据/列表中，但相机后方/超 near–far 不在画面中，不能被选中/Focus 拾取）；参考环在相机高度水平面；第一人称下轴标记位于相机原点被近裁剪（通常不可见）；FOV 65° 为本机截图调优初值（API 可配）；Focus 半径仅 API 可调；非聚焦 far 浅蓝降权后偏暗蓝灰（hue 保留）；无 golden/帧率曲线；Coverage 取消后无覆盖率/完成率/热力图任何入口（历史 0.25 证据除外）；Dart MCP/热重载未用。

### 0.25.0 更新（设备 IMU 位姿跟随相机 · 动态相机距离着色 · Focus Mode · Coverage Heatmap · 撤销局部裁剪）

> 历史记录：本版中的 **Coverage Heatmap 已在 0.26 彻底取消**（分析器/叠加层/UI/测试全部删除）；`相机距离` 独立模式已合并进重设计的默认 `距离着色`；Focus 0.6m/暖白高亮已改为 1.2m/亮青；第一人称改为原点初始 + 65° FOV 透视。以下 0.25 描述保留为当时发布记录，以 0.26 段为准。


按用户批准的 P0→P1→P2→P3→P4 增量实施；保留 `PointCloudViewerController` / `PointCloudScenePainter` / `DiTreDiController` / Canvas+Skia，无新依赖/无 GPU 框架；不改原始点云/加载/文件管理；旧 CSV/旧数据兼容。真实回放与截图见 [`docs/evidence/0.25/README.md`](docs/evidence/0.25/README.md)。

- **P0 撤销 0.24 局部球裁剪 + 轨迹截断**：删除 `_renderPointsForPaint`/`kViewerFollowMinRenderRadiusMeters` 与轨迹 `localPathCutoff`；`renderedPointCount == _activePoints.length`；`buildFigures()` 始终包含全部 active 点与完整轨迹。跟随/视野模式（1/5/10 m）只是缩放 + 重力水平参考环，**不删点/不过滤/不截断**；体素密度（默认超密 0.08 m）与手势 25k 临时 LOD 保留；`_sourcePoints` 不变。真实回放回看 `原始 272,580 · 显示 110,247`，跟随中 `renderedPointCount == displayPointCount`。
- **P0 Native 统一重力/姿态 + 设备位姿相机**：`SlamResult.gravityWorld`（向下 m/s²，与 position/orientation/PCD 同一世界系）与 `gravityValid`；逐引擎 fastlio2/fasterlio=`s.grav`、smallpointlio=`ekf.x.gravity`、twofast2lamaa=水平化世界 `(0,0,−9.81)`（仅实际水平化后 valid）；无效/未初始化=false，不虚构。telemetry 增 `orientation`、`gravityWorld`、`gravityValid`（旧键不变）；轨迹 CSV 尾部追加 `gx_mps2,gy_mps2,gz_mps2`（旧 12 列照读；旧行无重力→不启用位姿相机，回退 0.24 位置跟随）。新增 `ViewerPoseTracker`：`up=−normalize(gravity)`；`forward=水平投影(R(q)·bodyX)`；`right=forward×up`；**设备前向 +X、四元数 body→world 经真实 205 行 tracked 轨迹校准**（94 个位移窗口平均余弦 +0.624、91% 正对齐；逆约定 −0.529；+Y 0.102）；不把走动方向当主要前向。优先级：有效姿态+重力 → 暂缺时保持上一有效姿态/朝向（位置继续平滑）→ 无姿态且移动时用运动方向临时初始化 → 无有效数据回退 Orbit。位置/朝向 EMA 平滑（τ 0.09/0.12/0.35 s，大跳变 >3 m 吸附）；`devicePositionOffsetSource` 可配（默认 0，IMU 原点近似）。实时用当前位姿；**Post 用轨迹最后有效位姿**（`activatePostDevicePose`）；旧图保持全局 3×。`buildPoseCameraMatrix`：相机位置=位姿、基 [right,up,−forward]、默认正交/可选透视、**无近裁剪**；`PointCloudScenePainter` 加 `matrixOverrideBuilder` 与拾取/选区同矩阵。单指拖动 → 退出跟随并平滑交接 Orbit（`orbitEulerFromCameraPose` 同姿态/支点/局部尺度；含 ±X 水平朝向 gimbal 分支）→ `onFollowEnabledChanged(false)` 同步 `task.followPose=false`；双指原地缩放保持跟随；`setFollowEnabled(true)` / **`回到设备视角`** 回最新位姿；`resetDevicePose()` 清旧图位姿防泄漏。真实回放：拖动出现 `回到设备视角`、点按恢复设备视角；回看新图初始即设备视角。
- **P1 动态相机距离着色（独立模式）**：`ViewerColorMode.cameraDistance('相机距离')`，原 `距离着色/高度着色/单色` 原义与默认不变（默认仍 `距离着色`）。`CameraDistanceColors` 亮黄 `#FFE84D` → 蓝 `#2F7BFF` → 暗蓝 `#0B1F5C` 连续插值、alpha 恒 FF；`CameraDistanceColorMapper` 动态 **P10/P90** 锚点（首帧 snap、后续 EMA；退化跨度加宽）。`d=‖P−C‖`：跟随中 **C=设备相机真实位置**；自由观察 **C=Orbit 真实 eye**（`orbitEyePosition`：pivot 沿视线后退 `max(3, 0.75×spread)`，**不是 pivot**；随旋转/平移/适配/边界更新，`_camera` 监听器重算）。`DynamicPointCloud3D` 逐点绘制全部 active 点、颜色读复用 `Int32List`（无逐点临时对象）；不删远点、不透明、不改源颜色。用户主动切换才启用，`ViewerColorPreference` 保存 `viewer_color_mode`（SharedPreferences，best-effort），跨新建 controller/live→post 恢复；`恢复默认` 回距离着色并保存。实测 06（纯渐变）、09/10（与热力/Focus 叠加）。
- **P2 Focus Mode（独立于选区）**：`ViewerFocusManager`/`ViewerFocusState`，不复用/不改 `_selectedIndices`；复用 `_findNearestPoint` 拾取；世界空间球邻域，默认 **0.6 m**（`kViewerFocusDefaultRadiusMeters`；`setFocusRadius` 0.1–10 m 可调）。球内 `FocusColorModulator` 高亮（暖白混合提亮），球外降亮度/降饱和度但仍绘制（alpha FF）；**不隐藏/不过滤**，`renderedPointCount` 不变。轻点选择/再点重选、`clearFocus()` 保持模式可重选、`setFocusMode(false)` 退出恢复原色；Focus 下画布轻点只做 Focus 拾取（不触发 host `onTap` 关浮层、不注册双击 pivot → 轻点立即响应），退出后原轻点/双击/拖动/双指原样；双击 pivot/相机手势保持。可与相机距离、热力叠加；`clear`/`beginLivePreview` 重置。实测 05/11（真实图 0.6 m 球 153/46 点，高亮局部、其余去饱和变暗仍全图绘制）。
- **P3 Coverage Heatmap（v1 局部启发式证据评估，不是完成率）**：独立纯 Dart `coverage_analyzer.dart`（`CoverageClass { sufficient, weak, noEvidence, unknown }`、`CoverageConfig/CoveragePose/CoverageCell/CoverageResult`、`analyzeCoverage`、`CoverageAccumulator`）。输入=**全量原始点**（非体素显示子集）+ tracked 轨迹位置/时间 + 世界重力；无重力/轨迹不足→`available=false`+中文原因（旧图灰 `无法判断`，不虚构）。重力水平基、1 m 整列网格、基线=P10 高度、`R_eval`=点到最近轨迹水平距离 P95 clamp [3,25] m（真实 ≈7.02 m）；候选=占用格+8 邻域空格，**不枚举空旷外界**；pass 按时间间隔>3 s 切段。**viewer 默认 `sufficientPassCount: 1`**（真实连续单趟数据：默认 2→绿 0/黄 387/红 37/灰 249；校准 1→**绿 76/黄 311/红 37/灰 249**，673 候选；分析库默认仍为 2 保留重复经过语义）。绿=占用且点数≥120、passCount≥1、最近水平位姿≤0.6·R_eval、邻域中位点≥max(12,30)；黄=其他占用格；红=空格、邻域有占用且 passCount>0（有效评估范围内缺证据；不把范围外/空旷判红）；灰=空格、邻域有占用但 passCount=0，或整层不可用（未知≠未扫描）。**无完成率/百分比字段**。独立叠加层 `ViewerCoverageOverlayPainter`（点云之上、低 alpha 填充+描边、`IgnorePointer`；四角 `projectToScreen` 与点云/位姿相机同投影；不替换/过滤/改色点云）；`CoverageAccumulator` 增量（raw 点只入桶；live 0.7 s 节流；Post/测试 `refreshCoverageNow()`）；`clear`/回放重开重置、`loadSnapshot` 保留输入重算；旧 12 列/无重力灰图例。实测 10（最终）：`证据充分 76 / 覆盖不足 311 / 无有效点 37 / 无法判断 249`、`局部覆盖评估 · 非完成率`；限：2D 整列无目标模型/逐点观测次数/入射角/质量 → 非真实完成率、阈值保守初值、无整体%；**设备跟随水平视角下水平网格近似侧视成线**（12/13；拖到 Orbit/俯视查看最佳，不改变评估数据）；Native 逐观测统计留待后续。
- **P4 轻量分析工具栏 + 布局**：新增 `lib/ui/viewer_analysis_bar.dart`（`ViewerAnalysisBar`），live 全屏/窗口化 + post 共用，左下轻量白卡（maxWidth 430；窗口化 post `compact` 省略 R 说明、保留全部按钮/状态/四类计数/非完成率注记）；800×360@1.3× / 914×411 / 1280×720 无溢出、不遮四工具；浮窗打开时分析条与工具行一起让位，控制面板仍零数据；全屏 live SnackBar 改顶部居中避免盖住分析条。Keys：`viewer-analysis-bar`、`viewer-focus-toggle`、`viewer-focus-status`、`viewer-focus-clear`、`viewer-focus-exit`、`viewer-coverage-toggle`、`viewer-coverage-legend`、`viewer-coverage-unavailable`、`viewer-coverage-legend-sufficient|weak|noEvidence|unknown`、`viewer-coverage-note`、`viewer-coverage-radius`、`viewer-return-device-view`；新着色芯片 `viewer-color-cameraDistance` 由枚举自动生成（显示页未改）。保留退出全屏独立按钮、视野模式、显示/工具双浮窗、四工具、选区/双击 pivot、密度/投影/轨迹等。回看重载新↔旧侧车：新→位姿相机+热力可用；旧→`resetDevicePose()` 回全局 3× + 热力 `无法判断`（旧位姿不泄漏）。
- **验证/性能（实际）**：`flutter analyze` 无问题；`dart format --output=none --set-exit-if-changed lib test` → 85 文件 0 变更；`flutter test` **335 项全过**（00:46；新增 coverage 28 / pose 11 / color pipeline 8 / color preference 4；controller 29、widget 8、task 24、live 44、post 27、viewer_settings 12、license 7、trajectory 8、engine telemetry 等）。Native `:app:externalNativeBuildDebug` 成功（arm64-v8a + x86_64，2m35s）；`assembleDebug` 干净重打包（1m41s，无 zip 空洞）。真实回放（`test_replay.zz` 导入 `test_replay (7).zz`、0.75×；一次旧拷贝仅 15 tracked/匹配 0 未采信）：标定轮 224 行/205 tracked、**272,580 点 / 736 匹配 / 69.6 ms**；**最终干净 APK 轮** `L_20261225_074816_H`：227 行/**207 tracked（91.2%）/ 全部带重力**、**279,110 点 / 742 匹配 / 171.0 ms / 00:35**。分析 JIT 实测 272,580 点 + 205 poses：34–76 ms；最终 live 热力 `78/325/39/263`（R≈7.2 m）、Focus 295 点。仅 Android 模拟器实测（vivo 真机锁屏不可用）；iOS/Web/桌面未运行；无 golden/帧率曲线。
- **APK**：`releases/mobilescaner-0.25.0-debug.apk` 134,634,306 B，SHA-256 `2143C5FBDB6F48122D945363B2A62531F5DA9290DB52198B1B6036EA790CFBAA`（`SHA256SUMS.txt` 已追加；干净重打包后已安装并完成最终回放/回看验证）。

### 0.24.0 更新（正交投影默认 · 超密默认 · 视野模式 室内1m/标准5m/室外10m · 局部渲染边界 · 控制面板只留按钮 · 独立退出全屏）

> 历史记录：0.24 的「局部球裁剪 / 轨迹局部截断」已在 **0.25 撤销**（跟随只保留缩放/参考环，全部 active 点与完整轨迹始终绘制）；以下 0.24 描述保留为当时发布记录。

- **透视问题 → 默认正交投影，可选透视**：`PointCloudViewerController._perspective` 默认 `false`（正交）；场景 painter 每次绘制读取 `controller.perspective`（单例 painter 不重建）。`_buildProjectionMatrix` 与双击选点/选区投影使用同一投影；`显示设置 → 点云显示` 新增 **`透视投影`** 行（整行可点，key `viewer-toggle-perspective`；值 `正交`/`透视`、说明 `关：正交（边界更清晰）` / `开：透视（近大远小）`；默认关=正交）。`恢复默认` 回到正交 + 超密 + 距离着色/纯黑/轴/轨迹开/取消选区，相机/支点/视野模式保持。实时完整 `显示` 与回看 `显示` 都有；`工具` 不含。正交下平行边不汇聚、无近大远小；控制器测试验证仿射（中点=平均）而透视不满足，选点拾取同一投影。
- **默认密度开最高 → 超密 0.08m**：`kViewerDefaultDensity = ViewerDensity.ultra`、`ViewerSettings.defaults`、`恢复默认`、实时与回看默认都改为超密（原四档 稀疏0.40/标准0.25/密集0.15/超密0.08 不增删）。为让超密下 10Hz 预览更轻：颜色列表改为**只构建当前着色模式**（原先每次 append 构建 距离/高度/单色 三份；切着色时重建所选那份），全部着色测试通过。
- **视野模式（多种视角）**：新增 `ViewerFollowRange { 室内 1m, 标准 5m, 室外 10m }`。`视野模式` chips（keys `live-follow-range-indoor/standard/outdoor`，行 `live-follow-range-row`）在控制面板（采集中/终端）、窗口化 HUD、终端 dock 的 `跟随位姿` 行下方；仅实时建图/回放；仅跟随 ON 时显示。默认 **标准 5m**（延续 0.23 默认）；**模式跨新任务保留**（跟随 ON 仍每任务重置 ON）。`跟随位姿` 右侧值随模式显示 `室内 1m` / `标准 5m` / `室外 10m`，OFF 为 `全局`。`适配`/切模式回到默认相机并保持当前位姿为支点。**“1m/5m/10m”是参考环半径/名义近场范围**：3.0× 默认下屏幕短边可视半高约 2×range、半宽约 4.4×range（1m ≈ 4m 高 × 9m 宽；5m ≈ 20m × 44m；10m ≈ 40m × 89m），与 0.23 的 5m 视野比例一致；双指缩放可再改。
- **边界更明确：局部邻域渲染裁剪**：跟随时只绘制当前位姿周围 **`max(range, 3.5m)`** 球内的点（标准 5m → 5m；室外 10m → 10m；**室内 1m 保留 3.5m 局部上下文**——1m 窗口实际高约 4m，若严格按 1m 球裁剪终态只剩约 5 个点、几乎空白；改最小 3.5m 后 1m 环/缩放不变且终态与采集中的局部点云丰富，见 04/06/07）；轨迹只画局部段（1.15×range 内；最新位姿标记始终画）；参考环半径=range 且**修正了 0.23 参考环未加支点偏移的问题**（现在准确环绕当前位姿）；跟随时坐标轴长度=0.8×range。这样局部模式下远处/背后的多层表面不再透过近处点云叠加显示；“全局”（跟随 OFF）恢复绘制全部点。**只是渲染裁剪**：`displayPointCount`/源点仍全量（超密全保留）；`renderedPointCount`/`renderedPoints` 为实际绘制子集；选区/交互/密度逻辑不变；选中数可能包含绘制球外的已选点；后查看（无跟随）不裁剪。
- **控制面板只留控制按钮，不显示任何数据**：全屏 `控制` 面板（采集/停止中 + 终端）移除 回放文件名/进度/包数、注册点数/有效匹配/单帧耗时、用时/任务名、终端 建图完成/文件名/完整点云/备注/错误。保留：回放速度 chips（仅回放采集中）、`跟随位姿`+`视野模式`、主按钮 停止并保存 PCD/录包（启动/收尾时仅按钮文字显示进度）、`状态`/`显示`/`适配`；终端另有 再次建图/重试、查看地图/查看文件、切换模式。数据仍在 `状态` 浮层、右侧 `数据` 胶囊/栏、结果卡、窗口化 HUD/终端 dock（窗口化仅新增视野模式 chips）。面板更短：active/terminal 在 800×360 / 914×411 / 1280×720 直接可点，1.3× 800×360 仍可滚动。
- **退出全屏独立按钮**：新增独立白色胶囊 `退出全屏`（fullscreen_exit 图标 + 文字，key `live-exit-fullscreen`，唯一实例）。全屏无浮层时与 `控制` 并排左上；任何全屏浮层（控制/状态/显示/结果）期间仍然显示（控制卡片下移到 top 46，位于按钮下方不重叠；状态/显示/结果右停靠不遮挡）；录包全屏也保留（否则无法退出）。**不再出现在 `控制` 面板里**；窗口化无此键（原进入全屏控件不变）。
- **实测（最终 0.24 构建，2400×1080，0.75×，宿主机空闲）**：
  - 运行 3 `L_20261224_161825_H`（默认 标准5m/正交/超密/5m 局部球）：**tracked=true**，45,287/47,096=96.2%，IMU 4,551，dropped 1，processed 227，**275,838 点**，mapPoints 6,456，**722 匹配**，155.9ms，PCD 4,413,567 B（SHA `DBE779F0…10B255`），用时 00:33。01 采集中（控制+退出全屏+数据胶囊；局部云+环+金路径）；02 结果（独立退出全屏在结果打开时仍可见）；03 控制面板只有按钮（无任何数据）；04 切换 室内1m（环1m，3.5m 邻域点云铺满近景）；05 切换 室外10m（环10m，更广局部云+远处橙色簇）；08/09 显示设置（透视投影=关/正交、超密已选）；10 跟随→全局（chips 隐藏、环消失、整图+远处簇恢复，正交/超密）。
  - 运行 4 `L_20261224_161930_H`（终端选 室内1m → 再次建图；跟随 ON 重置、范围 indoor 保留）：**tracked=true**，45,826/47,096=97.3%，IMU 4,560，dropped 1，processed 227，**280,217 点**，6,440，**743 匹配**，49.6ms，PCD 4,483,631 B（POINTS 280,217，SHA `DD11FBED…DED83`）。06/07 采集中 室内1m：密集超密局部云铺满画面、1m 环/支点居中、局部金路径，视窗随位姿移动（06→07 变化）。
  - 迭代：第一版 1m 严格球裁剪时终态仅约 5 点（已改 3.5m 最小上下文并重测 04/06/07）；初始构建的两次运行也 tracked（95.9%、98.7%）。最终 APK 首次增量打包出现 18MB zip 空洞 → 删除 build/app/intermediates+outputs 重新打包（`fusion-build-0.24c.log`），134,323,522 B，无空洞。
- **测试/校验**：`flutter analyze` 无问题；`dart format` 72 文件 0 变更；`flutter test` **260 项全过**（acq 20 / live 38 / files+license 111 / engine 10 / task 23 / viewer+root 58）。新增：controller 投影（正交仿射/透视/拾取/恢复默认）、range+cull（室内/标准/室外 的 bounds、环半径、轴长、绘制子集、全局回退、范围保留）、task range 持久化；live +2（控制面板零数据 + 独立退出全屏、跟随范围 chips/持久化/适配）；viewer_settings +3 widget；pcd_viewer +1 页级投影；license/settings 版本 0.24.0 Build 33。
- **APK**：`releases/mobilescaner-0.24.0-debug.apk` 134,323,522 B，SHA-256 `66471521F70A6E432D88277A1A0F6A86718824B5B906B96863F687CE915FB6B9`（无 zip 空洞；`SHA256SUMS.txt` 追加；已安装验证）。
- **限制**：仅 Android 模拟器实测；vivo 真机本轮连接但锁屏（未解锁/未安装测试）。模拟器时序敏感、默认 0.75×、1× 未重测。“1m/5m/10m”=环半径/名义范围，实际窗口更大（≈2×/4.4×）；室内 1m 保留 3.5m 渲染上下文（1m 环是参考，环外 1–3.5m 点仍显示），若要字面 1m 可视范围需调 `sceneHalfExtent` 常量（未做，避免室内空白并保持 0.23 5m 取景比例）。最高密度=现有超密 0.08m（未新增原始全量档），1m 近景仍是点云点阵（可调点大小）；“透视”按透视投影+前后层叠加处理：默认正交+超密+局部裁剪；局部球内仍是半透明点云（非实体遮挡），全局模式仍可看到层叠。窗口化 HUD/dock 仍有数据（只按要求清空全屏 `控制` 面板）；结果卡/状态/数据栏不变。录包全屏保留独立退出按钮。跟随中轨迹只画 1.15×range 内；关坐标轴同时隐藏环/轴（裁剪仍在）；选中数可能含绘制球外点；`再次建图` 本次可用（未宣称修复 0.20 旧限制）；投影无并排截图（数值/UI 测试+显示面板截图）；无 golden/FPS 轨迹。

### 0.23.0 更新（实时建模跟随当前位姿：局部约5m 近场、随路径移动、5m 参考环、跟随/全局切换）

- **实时建模默认视角：跟随当前位姿 + 局部约 5m 近场**。用户要求把比例放大到约 5M、画面随移动路径变化，本质是方便操作人员判断**附近**建模质量。实现为：
  - 新增常量 `kViewerFollowRangeMeters = 5.0`、`kViewerFollowSceneHalfExtent = 5.0 × kViewerDefaultUserScale = 15.0`、`kViewerFollowRingSegments = 40`（后查看默认 3.0× 不变）。
  - **跟随开启且已收到跟踪位姿时**：pivot/焦点 = 最新跟踪位姿；场景用固定局部半范围 ±15m → 默认 3.0× 缩放下**短边可见半径 = 15 / 3.0 = 5.0m**（约 10m 高的局部窗口，2400×1080 下横向约 22m）。相比旧 3× 全局（短边半径约 13m）明显放大；局部窗口**不随累计地图变大而缩小**（远处 60m 的点仍在点云里，但不在 5m 窗口内）。
  - **随路径移动**：`TaskController._readTrajectory` 每次读到跟踪轨迹就把最新位姿喂给 `viewer.updateLivePose(...)`；位姿变化 → pivot/场景中心移到新位姿（云/轨迹按世界坐标保持不动，视窗随人平移）。首个位姿到达前（预热）保持原全局视图；首个位姿到达时切到局部 5m 跟随。
  - **5m 参考环**：跟随开启且 `坐标轴` 开启时，在当前位姿高度水平面画 40 段半透明青色参考环（`#6600E5FF`，半径 5m）；琥珀支点 + 亮金最新位姿标记位于环心；关跟随或关坐标轴即隐藏。它是尺度参考，不是裁剪边界（数据/选区/密度不变）。
  - **跟随/全局切换**：控制面板/窗口化 HUD/终端 dock 新增紧凑 `跟随位姿` 行（pin 图标 + `跟随位姿` + 右侧 `约5m`/`全局` + Switch；整行可点，key `live-follow-toggle`，行 key `live-follow-row`，语义 `跟随当前位姿（局部约5m）` / `切换为全局视角`）。仅实时建图/回放显示（保存录包与 idle 不显示、不在右栏/`数据` 胶囊里）。默认 **ON**，每个新任务（再次建图/重试/新回放）重置 ON。**OFF = 旧全局 3× 概览**（默认相机、pivot 归零、整图边界；非 fit-all，可双指缩放/适配）。终端态也可切全局以检查整张地图。实时建图页的 `显示` 面板不变；后查看页完全不变（从未开启 follow → 仍全局 3×、无参考环）。
  - **适配与生命周期**：`适配/resetView` 遵循当前模式（跟随 → 默认相机 + 最新位姿 + 局部 5m；全局 → 默认相机 + 原点 + 全局边界）。跟随中用户双指缩放/旋转/平移保留（位姿更新只移动 pivot，不重置相机）；开启跟随时重新应用默认相机一次，保证“约 5m”可预期。`beginLivePreview`（预览 session/revision 重置）与停止后的最终完整 PCD `loadSnapshot` 都保留当前位姿为中心与局部窗口；`clear()` 清掉保存的位姿。`旋转中心归零`/双击改 pivot 在跟随中会在下一个位姿被拉回；需自由检查可切 `全局`。
  - **不做自动朝向旋转**（避免眩晕）：视窗随路径平移，朝向/缩放由用户控制；如需“朝向跟随（heading-up）”可后续追加。
- **实测（0.23 最终构建，2400×1080，宿主机空闲，0.75× 默认）**：
  - 干净运行 `L_20261224_153335_H`：pointReceived 46,040/47,096=97.8% · IMU 4,560 · inputDropped 1 · processed 227 · **281,187 点** · mapPoints 6,450 · **750 匹配** · 83.5ms · **tracked=true** · PCD 4,499,151 B（POINTS 281187，SHA-256 `46FB0949…A922BB8C`）· 用时 00:32。
  - 截图：01 跟随早期（局部窗口 + 5m 青环 + 金路径 + 中心位姿，仅 `控制`+`数据`）；02 约 6s 后（视窗随路径移到后续云区，远端已滚出局部窗，环/位姿仍在中心）；04 结果（局部跟随视角 + 完整金路径环 + 281,187/750/83.5ms）；03 终端控制面板（`跟随位姿 · 约5m · ON`）；05 点 `跟随位姿` → `全局`（环消失、整图/远处橙色簇回到旧 3× 全局概览，开关变 `全局`）。从 01→02 可直观看到画面随移动变化；05 对比局部/全局。
  - 第一次尝试 `L_20261224_153216_H` 在回放中途连续截图+打开控制面板时丢包（43,601/47,096=92.6%，92,399 点，matches 0，tracked=false）；改为回放中只快速截两张、结束后再开面板重试即跟踪（97.8%）。模拟器时序敏感（0.20/0.21 已记录），默认仍 0.75×，1× 未重测。
- **测试/校验**：`flutter analyze` 无问题；`dart format` 72 文件 0 变更；`flutter test` **251 项全过**（acq 20 / live 36 / files+license 110 / engine 10 / task 22 / viewer+root 53）。新增：viewer controller +2（5m 半径/随位姿 pivot/相机保留/全局切换/参考环/预览重置/clear/轨迹保留）；task +1（默认跟随、预览+轨迹跟随、切换全局、最终 PCD 保留、新任务重置）；live +3（全屏跟随+轨迹、无轨迹 live、窗口化、归档无跟随行、布局 914×411/1280×720/800×360 1.3×）。
- **APK**：`releases/mobilescaner-0.23.0-debug.apk` 134,308,942 B，SHA-256 `D5FEC0EE…FFE11F1D`（无 zip 空洞；`SHA256SUMS.txt` 追加；已安装验证）。
- **限制**：仅 Android 模拟器实测（真机本轮未测）；模拟器回放中对中途交互敏感（一次失败见上）；跟随只用位置（不自动转向）；5m 是默认 3× 下的短边可见半径，双指缩放可改；全局为旧 3× 概览（非 fit-all）；最终结果/终端保持最后位姿的局部跟随（可切全局），后查看页仍默认全局 3×；跟随中双击/归零 pivot 会被下一位姿重设；`再次建图` 同进程二次回放限制仍在（仅 mock/UI 测试）；无逐帧率测量/golden；未推送前的 0.21/0.22 已在 GitHub（0.23 提交后推送）。

### 0.22.0 更新（右侧数据默认折叠 · PCD 查看器「显示 / 地图工具」双浮窗 · 选区/旋转中心/重新加载/数据概览）

- **全屏右侧建模数据可折叠，默认折叠**：`live_mapping_page.dart` 新增 `_infoExpanded`（默认 `false`，新任务进入 `starting`/回到 idle 时重置为折叠）。折叠态仅右上一个小白胶囊：柱状图图标 + `数据` + 下拉箭头（`live-info-collapsed` → `live-info-toggle`；right 10 / top 8，约 36 高），**不显示**任何状态/用时/任务/回放/指标文字，画布只剩左上 `控制` 与右上 `数据`。点 `数据` 展开原竖向信息栏 `live-right-info`（宽 168–190 贴右、内容顺序不变），顶部多一行 `收起`（`live-info-collapse` 包同一 `live-info-toggle`）。可在采集进行中、`控制` 面板打开时、终端态展开/收起；`状态`/`显示`/结果浮层照旧盖住右栏与胶囊，关闭后恢复之前展开状态；窗口化 HUD/终端 dock 不变。`live-replay-speed` 只在“已展开且正在采集”时出现。模拟器：03 采集中默认折叠（仅 `控制`+`数据`）→ 04 点开右栏（00:13 / 回放 19699 / 0.75× / 96,978 点 / 672 匹配 / 19.9ms / `收起`）；01/02 为终端折叠/展开（285,061 点 / 777 / 36.9ms）。
- **PCD 查看器：显示设置只留显示；新增独立 `地图工具` 浮窗**：
  - `显示`（`pcd-viewer-display`，`ViewerSettingsPanel(includeMapTools:false)`）：**只保留显示控制** — 点云显示（点大小/着色方式/背景/坐标轴/轨迹开关）+ 点云密度（稀疏/标准/密集/超密）+ 显示默认值 → `恢复默认`。不再有自由选区/旋转中心/数据概览/重新加载。实时建图页仍用完整面板（`includeMapTools:true` 默认，旧行为不变，live 代码零改动）。
  - 右下工具变 **4 个**：`适配` · **`工具`**（新，`pcd-viewer-map-tools`，蓝）· `显示`（蓝）· `全屏/退出全屏`；仍无 `分享`。点 `工具` 打开右侧停靠、非模态的独立浮窗 **`地图工具`**（`pcd-viewer-map-tools-panel` / `MapToolsPanel`，`OverlayPanel` 标题 `地图工具`，`pcd-viewer-overlay-panel`）；`工具` ↔ `显示` 互斥、同一时间一个；浮窗打开时四工具隐藏；点画布/X/返回/系统返回先关浮窗；返回链仍为 浮窗 → 退出全屏 → 页面（窗口/全屏都可用）。
  - **自由选区**：`viewer-selection-toggle`（开始选区/退出选区）、`viewer-selection-clear`（清除选区）、`viewer-selection-summary`（`已筛选：显示 N / M 点`）。按开始/退出选区后**浮窗自动收起**让出画布；单指画闭合圈即自动筛选（控制器原逻辑）；重开 `工具` 可看统计 / 清除选区 / 退出选区；清除后浮窗保持、恢复全量显示。
  - **旋转中心**：`viewer-pivot-current`（当前旋转中心，`-0.00` 归一 `0.00`）+ `viewer-reset-pivot`（旋转中心归零，Capture 同款）；双击选点仍可用。
  - **地图 → 重新加载**（`viewer-map-reload`，Capture 同款）：从磁盘重读 PCD + 侧车轨迹（已有数据时非破坏性：加载中旧点云仍显示、不闪 loading/error；保留相机/旋转中心/选区/全屏/浮窗；完成后文件大小、概览、轨迹、统计刷新，Toast `已重新加载`）；失败且已有旧数据时保留旧画面、Toast `重新加载失败`、按钮恢复；首次失败仍走 error/重试。
  - **数据概览**（`viewer-info-source/display/render/pivot`，key 不变）从 `显示` 移入 `工具`：原始点数 / 显示点数 / 渲染点数（交互降采样/已筛选 trailing）/ 旋转中心。页面顶部 `数据概览` 摘要卡不变。
  - **实测（0.22 最终构建，2400×1080，宿主机空闲）**：新地图 `L_20261224_150631_H.pcd`（284,871 点 / 742 匹配 / 89.8ms，`tracked=true`，点包 46,862/47,096=99.5%，PCD 4,558,095 B）→ 回看：四工具（05）；`工具` 面板（06：开始选区 / 当前旋转中心 (0,0,0) / 旋转中心归零 / 重新加载 / 数据概览）；`重新加载` → Toast `已重新加载`（07）；`开始选区` → 浮窗自动收起（08）→ 用触控事件画闭合圈 → `选区完成：显示 18804 / 20746 个点`（09）→ 重开工具显示 `已筛选：显示 18,804 / 20,746 点` + 清除选区（10）→ 清除恢复全量（11）；`显示` 仅显示项（12）；展开概览 `原始 284,871 · 显示 20,746 · 渲染 20,746 · 4.35 MB · BINARY · 距离着色 · 轨迹 208 点`（13）。另一干净回放 `L_20261224_150508_H`：285,061 点 / 777 匹配 / 36.9ms，点包 46,868=99.5%，tracked=true，用时 00:32（01/02）。PCD SHA-256 `3CD678B2…24F9`。
- **测试/校验**：`flutter analyze` 无问题；`dart format` 72 文件 0 变更；`flutter test` **245 项全过**（acq 20 / live 33 / files+license 110 / engine 10 / task 21 / viewer+root 51）；pcd_viewer 测试 17→22（显示仅显示项、工具浮窗、选区自动关浮窗/筛选/清除/退出、旋转中心归零、重新加载成功/失败/全屏/保留相机与 pivot、恢复默认、四工具 914×411 / 1280×720 / 800×360 1.3×、返回链、无分享）；live 33（默认折叠/展开/收起/控制旁/终端/再次建图重置/1.3×/AppShell）。APK `releases/mobilescaner-0.22.0-debug.apk` 134,300,202 B，SHA-256 `ECFAB205…99B13FB`（无 zip 空洞；`SHA256SUMS.txt` 已追加）。
- **GitHub**：0.21（`1d45a70`）已推送 `origin/main` 与 `origin/feature/live-capture-fusion`；本轮 0.22 提交后同样推送（未 force；`main` 快进）。
- **限制**：仅 Android 模拟器实测（真机本轮未测）；0.21 的模拟器时序敏感性/默认 0.75×/`再次建图` 同进程二次回放限制仍在；选区只是显示过滤（不删除/不导出/不裁剪点云，清除即恢复全量；模拟器用合成触控画圈验证，正常触摸由 widget 测试覆盖）；`开始/退出选区` 自动收起工具浮窗是设计选择；`重新加载` 非破坏性仅适用于已有数据（首次失败走原 error/重试；若重载失败且侧车缺失可能按现有 `_load` 逻辑清轨迹，仅常规失败路径有测试）；全屏重载与四工具布局由 widget 测试覆盖，模拟器在窗口模式验证；实时建图页仍保留旧的完整 `显示` 面板（选区/旋转中心/概览仍在其中），拆分仅作用于 PCD 回看页；未做 golden 像素回归。

### 0.21.0 更新（简洁建图首页 · 回放中调速度 · 文件全选 · Capture 图标 · 去 PCD 分享 · 密度控制/不丢旧点 · 轨迹可开关）

- **建图首页更简洁**：开始卡只剩 `待机/状态` → `实时建图 | 保存录包` → `开始建图/开始录包`；**移除 `导入测试` 按钮与 `回放速度` 行**。回放改由 **文件 → 录包卡片 → 弹层蓝色主操作 `回放测试`** 启动（仍走 AppShell → `task.startReplay`）。`导入测试` 也从终端控制面板/窗口化 dock 移除。`live-import-test`、`live-idle-speed-*`、`live-dock-speed-*` 不再存在。
- **回放速度只在播放中调**：`回放速度` 五档（0.5×/0.75×/1×/1.5×/2×，默认 0.75×）仅在回放**正在采集**时出现于全屏 `控制` 面板（`live-control-speed-*`）与窗口化 HUD（`live-hud-speed-*`）；右栏 `live-replay-speed` 也只在采集中显示。待机、收尾、结束后的终端面板/dock 均无速度行/读数；结束时仍沿用上次选择的 `task.replaySpeed` 供再次建图。
- **文件页多选 + 全选**：页头 `选择`（`files-select`）或长按卡片进入多选；卡片变圆形勾选框、隐藏 3 点菜单、点击切换；页头 `已选 N 个` + `完成`；选择条含 **`全选` / `取消全选`**（`files-select-all`，仅作用于当前筛选可见文件，其它筛选的选中保留）、`分享`（`files-batch-share`，一次 `Share.shareXFiles` 分享全部选中）、`删除`（`files-batch-delete`，确认 `删除 N 个文件？` → 逐个删除并容错 → `已删除 N 个` / `已删除 X 个，失败 Y 个`）。重扫会剔除已消失文件的选中；列表空自动退出。实测 24 个文件一键全选；批量分享/删除由 17 项文件页测试覆盖（未在模拟器真实删除）。
- **APP 图标/品牌改为 Capture 同款**：启动图标整组替换为 Capture 的蓝色雷达准星图标（`mipmap-*/ic_launcher.png`、`mipmap-anydpi-v26/ic_launcher.xml`、`drawable-*/ic_launcher_foreground.png`、`ic_launcher_background=#FFFFFF`）；应用内 `BrandMark`（启动页等）改用 `assets/branding/capture_logo.jpg`（= Capture `LoGo.jpg`）。系统 App info 截图已确认新图标（14）；应用名仍为 MobileScaner。
- **PCD 查看器去掉分享**：`pcd-viewer-share` 与分享逻辑移除；右下常驻工具改为 **3 个：适配 / 显示 / 全屏|退出全屏**（窗口/全屏一致，右对齐）。文件页的单文件分享与批量分享保留。
- **显示改为“点云密度”，不再按点数截断、不丢已建模型**：
  - 删除 `displayBudget / setDisplayBudget / kViewerDisplayBudget* / viewer-budget-* / kLivePreviewDisplayBudget(12k)`；`PcdFileParser` 不再做 maxPoints 步进抽样，**解析全部源点**。
  - 新增 `ViewerDensity`：**稀疏 0.40m · 标准 0.25m（默认）· 密集 0.15m · 超密 0.08m**（体素间距）；`ViewerSettings.density`、`setDisplayDensity`、显示设置 `点云密度` chips（`viewer-density-{sparse,standard,dense,ultra}`）。`显示点数` 仅作为统计文字保留，不再是设置项。
  - **体素采样**：保留**全部源点**（PCD 全量 / 预览累计收到的全部注册点 `_sourcePoints`）；显示集为“每个被占用的体素保留一个代表点”（按注册顺序保留第一个）。点数随扫描面积增长，**无总点数上限、不会为了容纳新点而减半/淘汰旧点**；已占体素里的新点不会替换旧代表点，只新增新体素的代表点；新区域持续加入。实测：旧 3 点 + 26,000 个新体素点 → 显示 26,003（超过旧 12,000 上限），旧 3 点仍在；在原点同体素再追加点不会替换旧代表点（源计数仍增加）。
  - 改密度时从保留的全量源点按新体素间距重采样（变密可恢复细节、变疏仍全区域覆盖），**不重新读 PCD、不重置相机/pivot/轨迹/选区**。模拟器后查看 283,385 源点：标准 → **20,707**；稀疏 → **9,443**；超密 → **112,186**；源点始终 283,385。测试：30k 点云 稀疏 156 / 标准 369 / 密集 952 / 超密 3,267；live 10,003 源点标准 2,307 / 超密 10,003 / 稀疏 903。
  - 仅手势拖动期间保留 Capture 的临时交互 LOD（>25,000 显示点临时步进采样，松手约 180ms 后恢复完整密度集）；源点/密度不变，不是模型优化或丢弃。
- **轨迹可选择性显示**：`ViewerSettings.showTrajectory`（默认 true）、`setShowTrajectory`、`trajectoryVisible`；显示设置 `点云显示` 新增 `轨迹` 开关（`viewer-toggle-trajectory`），实时与后查看共用。关闭后画布不画暖金折线/最新位姿标记（`buildFigures` 仅留点云+坐标轴+支点），但轨迹数据仍保留、`hasTrajectory` 为真、后查看概览仍显示 `轨迹: N 点`；再打开立即恢复，不重载 PCD。
- **实测（最终构建，2400×1080 模拟器，宿主机空闲）**：文件页 `选择 → 全选` 选中 24/24；`回放测试` 启动默认 0.75×；00:12 已 87,074 点 / 672 匹配 / 22.2ms；结束 `L_20261224_120344_H.pcd` **279,980 点 / 737 匹配 / 28.9 ms**（用时 00:33），`pointReceived 45,798/47,096=97.2%`、IMU 4,548、inputDropped 1、processed 227、tracked=true；预览 111 次读取 / 93 个非空增量块（2,320→8,192 点）、仅 2 次回退 `snapshotPcd`。另一干净运行 `L_20261224_115817_H`：283,385 点 / 742 / 26.3ms（46,456=98.6%，tracked=true），PCD 4,534,319 B / SHA-256 `A28BE876…B18105`；后查看 原始 283,385 · 显示 20,707 · 轨迹 208 点；稀疏 9,443 / 超密 112,186。中途 3 次 0.75× 运行在宿主机跑测试/构建或执行 `uiautomator dump` 时丢包导致引擎失步（见 verification，未隐瞒）；宿主空闲后两次干净运行均跟踪。
- **版本/校验**：`0.21.0+30`；`flutter analyze` 无问题；`flutter test` **240 项全过**（acq 20 / live 33 / files+license 105 / engine 10 / task 21 / viewer+root 51）；`dart format` 71 文件 0 变更；APK `releases/mobilescaner-0.21.0-debug.apk` 134,288,094 B，SHA-256 `352F5D05…EECEDE7`（无 zip 空洞）。
- **限制**：仅 Android 模拟器实测；模拟器对宿主机负载敏感，回放期间避免同时跑构建/测试/uiautomator；默认仍 0.75×（1× 在 0.20 的模拟器诊断丢 ~21% 包，0.21 未重测）；同进程「再次建图」二次回放限制仍未修复/未重测（仅 mock 测试）；实时密度选密集/超密时渲染开销更大（慢设备建议稀疏/标准）；轨迹仅叠加+应用私有侧车（0600），不进 PCD、不随分享导出；旧 PCD 无侧车无路径；批量删除/系统分享面板仅 widget 测试，未在模拟器真实执行；真机本轮未测；未推送 GitHub。

### 0.20.0 更新（回放速度可调 · 连续流畅出图 · 路径显示）

- **回放速度可调**：`0.5× / 0.75× / 1× / 1.5× / 2×` 五档，**默认 0.75×**（比 0.5× 快 50%，在本模拟器上可稳定跟踪）。空闲开始卡的 `回放速度` 行可在导入前选；回放中在 `控制` 面板（以及窗口化 HUD / 终端 dock）点选即可**实时变速，不重启回放**（原生 `LoopbackPcapReplay.setSpeed` 保留当前录制位置重排剩余时间线）；结束后的终端回放面板也可改速供本次/下一次使用；右信息栏实时显示当前倍速（`live-replay-speed`，如 `0.75×`）。非回放任务的活动/终端面板不显示速度行。
- **连续流畅出图（增量预览流）**：不再每 1.5 s 写完整 PCD 再解析整帧替换。`MappingBridge` 新增 `readPreviewChunk`：专用预览线程复用一块直接 `ByteBuffer`（8,192 点/块，128 KB），从原生 `PreviewFrame`（session / revision / begin / total）读取**新增**的已注册点；`MappingTaskController` 每 100 ms 拉取（一次最多排空 4 块），调用共享查看器新增的 `PointCloudViewerController.beginLivePreview()` / `appendLivePreviewPoints()` **增量追加**（16 字节/点：x,y,z,intensity）。超出实时显示预算 12,000 点时把旧点均匀减半、新点填满余量；相机/旋转中心/轨迹在追加间保持；session/revision 变化时清空并回到 3.0×。实时流正常时**跳过全量 `snapshotPcd`**（仅在预热/预览不可用/超过 2 s 没更新时回退快照）；停止后仍用最终完整 PCD 载入（25,000 显示预算）。实测本次运行 113 个非空增量块（2,321→277,171 点），整场仅 2 次预热回退快照。
- **路径/轨迹显示**：`TaskController` 每次预览/轮询读取原生轨迹 CSV（仅 `tracked==1` 的有限位姿），交给共享查看器 `setTrajectory()`，以**暖金折线（#FFFFB300）+ 亮金最新位姿标记（#FFFFE082）**叠加在点云上（同一 pivot 平移；位于坐标轴/支点下方）。路径独立于点云：最终 `loadSnapshot`、`适配`、旋转中心、着色/选区操作后仍保留；新任务/`clear()` 才清除。停止时把轨迹 CSV 作为侧车 `ZZ/L_..._H_trajectory.csv` 保存在 PCD 旁（应用内私有；文件/地图列表忽略 `.csv`）。**后查看**自动读取同目录侧车并绘制同一路径，`数据概览` 展开多一行 **`轨迹: N 点`**（key `pcd-viewer-fact-trajectory`）；无侧车的旧 PCD 行为不变（不显示路径/该行）。
- **保持 0.19 行为**：距离着色（默认，无图例）、右侧竖排信息栏、`控制` 左上 + 左停靠面板、空闲占位 `等待数据输入`、结果卡右停靠、PCD 后查看全屏 + 右下四工具、3.0× 默认缩放、无引擎选择。
- **实测（2400×1080 模拟器，最终构建）**：默认 0.75× 在 00:11 已连续累积到 80,435 点（616 匹配 / 62.8 ms）；00:15 点 `0.5×` 实时变速（右栏 `0.75× → 0.5×`，进度不中断），00:22 165,033 点；结束 `L_20261224_105227_H.pcd` **278,853 点 / 735 匹配 / 85.3 ms**（用时 00:40），`pointReceived 45,943/47,096 = 97.5%`、`imuReceived 4,553`、`tracked=true`、`inputDropped=1`、`processed=227`、`mapPoints=6,480`；PCD 4,461,807 B / `POINTS 278853` / SHA-256 `7BA6882C…106095`；侧车轨迹 **207 个跟踪位姿**，后查看概览显示 `轨迹: 207 点`。另一次 0.75× 默认运行：257,807 点 / 759 匹配 / 72.4 ms（pointReceived 42,683 = 90.6%，tracked=true）。
- **版本/校验**：`0.20.0+29`；`flutter analyze` 无问题；`flutter test` **231 项全过**（acq 20 / live 33 / files+license 97 / engine 10 / task 21 / viewer 50）；`dart format` 71 文件干净；APK `releases/mobilescaner-0.20.0-debug.apk` 133,652,960 B，SHA-256 `74B00D86…FEF64C`。
- **限制（详见 verification）**：仅模拟器实测；1.0× 在本模拟器丢包约 21% 触发 FAST-LIO2「时间戳或 IMU 中断」，故默认 0.75×（真机 1× 预期可用，未测）；同进程内「再次建图」第二次回放本轮模拟器未跟踪（totalPoints 0、saved=false，疑似原生二次初始化限制），强制停止重开应用后正常；轨迹侧车为应用私有文件（0600），其他应用/adb 不可读，分享仅 PCD；实时显示 12,000 点上限（停止后恢复 25,000）；模拟器送包率有波动（正式调优前一次 0.75× 运行 80.9% 丢包未跟踪，调优后两次 0.75× 新会话均跟踪）；未推送 GitHub。

### 0.19.0 更新（按用户澄清）

- **距离着色恢复，但不要图例提示框**：`ViewerColorMode` 重新为 `距离着色`（默认）/ `高度着色` / `单色`；彩虹距离着色（HSV 240°→0°）恢复；`显示设置` 三个着色选项齐全。但**建模画布与后查看都不再显示 `LegendCard`/色条/近远标签**（`legend_card.dart` 仍删除）；`距离着色` 只作为设置选项文字 & 后查看概览的着色事实出现。
- **建模信息改成竖着的一排，贴最右侧**：全屏时最右是一条窄的竖向白色信息卡（宽约 168–190 逻辑）：`回放建图中` → 用时 → 任务 `L_..._H` → 回放 `sent/total 包` + 细条 → 注册点数 → 有效匹配 → 单帧耗时（录包：点云包 / IMU 包 / 采集大小），每项一行纵向排列、数值右对齐；中间/左侧仍只有点云画布。
- **控制放到最左上角**：`控制` 胶囊位于左上角 (10, 8)；点开后是**左侧停靠**的悬浮白卡（回放进度、指标、停止并保存、状态/显示/适配/退出全屏；终端态含再次建图/查看地图/导入测试/切换模式）。因控制改到左侧，**打开控制面板时右侧信息卡仍保持可见**；状态/显示/结果浮层仍右侧停靠并覆盖信息卡，关闭后恢复。画布中间保持干净。
- **空闲/等待不再黑屏 → `等待数据输入`**：未建图且无点云时，建图页右侧不再渲染黑色查看器，而是浅色占位（雷达图标 + `等待数据输入`）；启动/采集等待首帧/回放开头/无点云的录包也显示该占位，首帧点云出现后切回查看器。`clearResult` 等保留旧点云时继续显示点云；旧 HUD「等待数据」chip 移除。
- **PCD 查看器支持全屏 + 右下常驻工具**：
  - 通过地图页打开后，右下角直接显示四个工具：**适配（白）/ 显示（蓝）/ 分享 / 全屏**，不需要先打开任何菜单；顶栏精简为返回 + 文件名。
  - 点 `全屏`：隐藏顶栏与 `数据概览`，黑画布铺满整屏；右下工具变为 适配 / 显示 / 分享 / **退出全屏**；`退出全屏` 或系统返回先退出全屏（再关显示面板、最后回地图）；进出全屏复用同一查看器/相机/选区/着色/3.0× 视角，不重新加载。
  - 窗口模式保持 顶栏 + 数据概览 + 画布 + 右下四工具；显示设置面板（右侧停靠）在窗口/全屏均可用；无图例；默认距离着色。
- 保持 0.17/0.18 其他行为：任务开始自动全屏、标签栏隐藏、`退出全屏/全屏`、文件页回放自动全屏、无引擎选择、默认 3.0× 缩放、结果卡右停靠、无说明文案。
- 版本 `0.19.0+28`；`flutter analyze` 无问题；`flutter test` **212 项全过**（acq 20 / live 28 / files+license 94 / engine 8 / task 18 / viewer 44）；`dart format` 69 文件干净。

### 0.18.0 更新（按用户反馈；其中「去掉距离着色」已被 0.19 澄清：保留着色、仅去提示框）

- **去掉距离着色**：`ViewerColorMode` 现在只有 **高度着色（默认）** 与 **单色**；删除 `ViewerColorMode.distance`、`viewerDistanceColor`、`kDistanceLegendColors`；显示设置里不再有「距离着色」选项；画布上不再出现任何图例/色条/近远标签（`LegendCard` 从实时页与后查看页移除，`legend_card.dart` 删除）。默认云按高度 teal→orange 着色，可在 显示设置 → 单色 切换为纯白。
- **建模信息全部放到最右侧**：全屏建图时，左侧/顶部/底部**完全清空**，只有右侧一列悬浮：白色信息卡（`live-right-info`：状态 pill、用时 + `L_..._H`、回放进度、注册点数/有效匹配/单帧耗时；录包为点云包/IMU 包/采集大小）+ 其下方最右侧的 **`控制`** 胶囊。中间只剩点云画布。
- **控制也靠最右**：`控制` 胶囊贴屏幕最右边缘（right=10，位于信息卡下方）；点开后的 `控制` / `状态` / `显示` 浮层仍是右侧白色停靠卡；点空白画布 / X / 返回关闭后回到右侧信息列。左侧/中央不再有任何常驻操作或文字。
- **结果卡改为右侧停靠**：`建图完成/录包已保存/任务失败` 卡不再是居中卡片，而是贴右的浮层白卡（宽 340–420 逻辑、内容自适应、可滚动），点云中心/左侧保持可见；成功/失败变体都右停靠；`再次建图 / 查看地图 / 重试 / 关闭` 等键不变。914×411 与 1280×720 下主操作无需滚动；800×360（1.3×）可在卡内滚动。
- 其余 0.17 行为保持：任务开始自动全屏、标签栏隐藏、`退出全屏`/`全屏`、文件页回放自动全屏、无引擎选择、默认缩放 3.0×、适配复位 3.0×。窗口化模式（退出全屏）仍是标签栏 + 左侧 HUD/终端 + 右侧查看器，同样不再显示图例。
- 版本 `0.18.0+27`；`flutter analyze` 无问题；`flutter test` 206 项全过；`dart format` 69 文件干净。

### 0.17.0 更新（按用户反馈）

- **建图默认全屏**：任务开始（实时/录包/导入回放）后自动进入全屏 —— 顶部标签栏、左侧面板、指标卡、停止按钮全部隐藏，黑色 `PointCloudViewer` 画布铺满 2400×1080（`AppShell._immersive`，`fullscreen` 模式）；建图完成后结果卡居中浮在整屏点云上，关掉结果卡即回到全屏结果云。
- **操作藏在悬浮窗**：全屏时只保留三个悬浮元素 —— 左上小状态条（状态 / 用时 / `L_..._H` / 回放进度）、右上 **`控制`** 胶囊、左下紧凑图例。点「控制」才弹出右侧悬浮白卡：指标（注册点数/有效匹配/单帧耗时）、回放进度、橙色 `停止并保存 PCD`、`状态` / `显示` / `适配` / `退出全屏`；结果关闭后同一悬浮窗提供 `再次建图` / `查看地图` / `导入测试` / `切换模式` / `状态` / `显示` / `适配` / `退出全屏`。状态/显示设置仍为右侧白色浮层；点空白画布/X/返回关闭。
- **退出/进入全屏**：悬浮控制里的 `退出全屏` 恢复顶部标签栏与侧边控制布局（HUD/终端坞带 `全屏` 按钮）；每个新任务开始都会自动回到全屏；空闲时仍显示标签栏 + 开始卡。
- **PCD 默认放大 3×**：共享查看器新增 `kViewerDefaultUserScale = 3.0`（首次加载、清空、`适配`/`resetView` 均用 3.0×，原为 1.0×）。之前 Capture 的 fit 把 40 m 外离群点也算进包围盒，导致室内密集区只占画面 ~12–15%；现在默认视角把主扫描细节放大显示（实时与后查看一致）。远处稀疏离群点可能落到画面外，可双指缩小查看；`适配` 回到 3.0× 默认。
- **去掉 SLAM 引擎选择**：删除引擎选择浮层（`engine_sheet.dart` / `EngineChooserPanel`），开始卡、HUD、终端坞不再显示引擎选择/引擎 chip；引擎仍在内部默认 `fastlio2`（`TaskController.selectEngine` 保留但 UI 不暴露）；状态浮窗保留只读的 `引擎` 信息行。开始卡精简为：待机/状态 · 实时建图｜保存录包 · 开始建图 · 导入测试。
- 版本 `0.17.0+26`；测试 207 项全过；`flutter analyze` 无问题；`dart format` 70 文件 0 改动。

### 0.16.0 更新（按用户反馈）

- **UI 风格改为借鉴 Capture**：白色卡片 + 浅灰蓝底 + 蓝主色 `#005B8F` / 青 `#00A3A3` / 激活标签浅蓝 `#DCEBFB`；**Capture 式顶部标签栏**（建图 / 文件 / 地图 / 设置）取代底部深色导航；绿色开始按钮、橙色停止、白底详情、蓝色浮动按钮；参考截图在 `docs/evidence/0.16/capture-reference/`。
- **横屏**：`main.dart` 锁定 `landscapeLeft/Right`，所有页面按 2400×1080（914×411 逻辑）与 800×360 重排；不再有竖屏布局。
- **去掉说明文案**：启动卡、缓冲区/naming/安全提示、设置页架构说明、结果脚注、查看器说明、文件页副标题、空态长句等全部移除，只保留标签、数值、按钮与简短错误/提示；界面保持整洁。
- **新增导入测试回放**（测试阶段用现有 `.zz/.pcap`）：
  - 建图页 `导入测试`：系统文件选择器选 `.zz` / `.pcap` → 复制进文件库 → **0.5× 回放** → 走完全相同的采集→SLAM→实时查看→自动停止并保存 `L_..._H.pcd`；
  - 文件页 `.zz` / `.pcap` 卡片 3 点菜单与录包弹层新增 `回放测试`（任务进行中会拒绝并提示）；
  - Java `LoopbackPcapReplay` 读取 classic PCAP，把原始 Mid-360 payload 回注 `127.0.0.1:56301/56401`；HUD 显示 `回放测试 · 文件`、`sent / total 包`、进度条，状态浮窗显示 `模式: 回放测试` / `回放文件`；支持 Capture 风格 `.pcap`（源端口 56300/56400）与本应用保存的 `.zz`（目的端口 56301/56401）。
- **PCD 后查看**改为 Capture 参考布局：白色顶栏（返回 / 文件名 / 适配·显示·分享）、白色 `数据概览`（`原始: N · 显示: M`，可展开渲染/大小/格式/旋转中心/颜色）、黑色画布、左下紧凑图例、右下浮动 `适配` / `显示` 胶囊；功能与共享查看器/设置面板完全保留。
- 文件页、地图库、设置、激活页改为浅色简洁版（Capture 激活页为参考：浅蓝灰底 + 蓝色钥匙 + `请输入注册码` + 大输入框 + 蓝色按钮，无说明段落）；注册码算法不变（测试码 `246-813-579-D58` 仍有效）。

## 1. 它现在能做什么

| 模块 | 0.16 实现 |
|---|---|
| **① 数据采集** | Capture 的 UDP 接收器移植到 `lib/acquisition`：独立 Isolate 监听 `56301/56401`，2 MB SO_RCVBUF、有界入站队列、点云/IMU 起始对齐（≤2 s）、80 ms 小顶堆重排、25 ms 排空、背压保护。**两种出口**：默认「实时建图」把原始 payload 经回环转发给算法；「保存录包」写 classic raw-IP PCAP（`.zz`）。 |
| **② 算法引擎** | PointTrail C++ SLAM（FAST-LIO2 / Faster-LIO / Point-LIO / VT-LIO）保留在 `native/`。新增 **external ingest** 模式：Java `LiveIngestReceiver` 收采集器回环包 → `NativeBridge.ingest` → 原生解码/20 ms 重排/ScanAssembler/SLAM；不回占雷达端口、不启 Livox SDK 网络栈。采集与算法**先启算法绑回环，再启采集**；停止时**先停采集并排空，再停算法并存 PCD**。 |
| **③ 实时显示** | 复用 Capture 的 PCD 查看器（`lib/viewer`，ditredi + 单实例 `PointCloudScenePainter`）。建图中约每 **1.5 s** 把当前完整已注册点云写入缓存快照 → 同一个 `PointCloudViewer` 显示；可调**显示点数疏密 2.5/5/10/20 万**（默认 2.5 万），距离/高度/单色着色、点大小、背景、坐标轴、旋转/缩放/双击旋转中心/自由选区/适配。最终 PCD 为完整点云，不受显示预算影响。 |
| **④ PCD 查看器** | **实时与后查看是同一个组件**：建图页背景、地图库点开 PCD 都使用 `PointCloudViewer` + 同一 `PointCloudViewerController`/设置面板/图例/解析器。后查看保留分享、文件名/点数/大小/格式信息、显示设置（含选区/密度/数据概览）。 |
| **⑤ 文件管理** | 文件 Tab：列出 `.zz/.pcap` 录包与 `.pcd` 地图，全部/录包/点云筛选、导入（file_picker，冲突自动改名）、分享（share_plus）、重命名（校验+保留扩展名）、删除确认；点 PCD 进入查看器。地图库 Tab：仅 PCD，显示 POINTS/大小/时间、分享/重命名/删除/打开。任务完成后自动刷新。 |
| **⑥ 任务状态** | `MappingTaskController`（App 级，跨 Tab 存活）：`idle → starting → capturing → stopping → completed / failed`。HUD 只显示主指标；**任务状态浮窗**默认收起、由「状态」按钮选择性打开，展示采集（包数/字节/速率/丢包）+ 算法（注册/地图点/匹配/耗时/processed/队列/inputDropped/invalid/tracked/stalled/静默）+ 查看（预算/显示点数/渲染点数/快照）+ 输出路径。失败可重试，已注册点云尽量部分保存；`.zz` 失败会删除不完整文件。 |
| **⑦ 注册码** | 完整保留 Capture 的离线注册码实现（`lib/license`）：同一 `_secretKey`、SHA-256 前 3 位校验、`license_key/activated_at/expires_at` SharedPreferences 键、永久授权、启动门 + 设置页注销。**无账号/登录/token/服务器地址/上传/下载**。 |
| **⑧ 已移除** | 登录/注册、用户设置里的服务器配置、Dio 流式上传、RealtimePcap 控制器、Web 上传测试页、云端处理后端、旧 PointTrail 回放/工程/质量/诊断/许可页面及对应桥与测试。依赖中不再有 `dio`、`flutter_secure_storage`、`url_launcher`、`provider`。 |

## 2. 文件名与目录（按用户要求）

- 命名：**`L_<采集开始本地时间 yyyyMMdd_HHmmss>_H`**。
  - 实时建图结果：`L_20261224_070556_H.pcd`（完整注册点云，`x y z intensity` binary PCD，由 native `savePcd` 写出）
  - 保存录包：`L_20261224_070414_H.zz`（classic PCAP，raw-IP linktype 101）
  - 内部缓存（不属于用户库）：`cacheDir/L_..._H.ptmap`（native 增量归档）、`..._trajectory.csv`、`live_view_snapshot.pcd`
- 输出目录：`<externalFilesDir>/ZZ` → Android 上 `/storage/emulated/0/Android/data/com.pointtrail.flutter/files/ZZ`。
- 显示抽样 ≠ 导出：预览按显示预算抽样（22.5 万源点 → 2.5 万显示点）；PCD 保存/导出是完整点数（例：显示 ~24k，最终 PCD 289,478 点）。

## 3. 架构一览

```
lib/
  main.dart                 注册码门控 → MobileScanerApp
  app/                      app.dart（启动门/依赖装配）、app_shell.dart（建图/文件/地图/设置 四 Tab）
  core/                     task_naming.dart（L_…_H）、formatters.dart
  acquisition/              ① UdpCaptureService（Isolate、缓冲/对齐/重排/双出口）+ PcapWriter + Livox 时间戳
  engine/                   ② MappingBridge（MethodChannel pointtrail/mapping）抽象/实现 + telemetry 模型
  task/                     ③ TaskPhase + MappingTaskController（生命周期、定时器、快照喂入、命名、失败恢复）
  viewer/                   ④ PcdFileParser + PointCloudViewer(Controller) + PointCloudScenePainter + 设置/图例
  files/                    ⑤ RecordedFile + FileManagerService
  license/                  ⑥ LicenseService（Capture 原实现）+ LicenseState
  ui/
    live/                   实时建图页（开始卡/HUD/控制条/任务状态浮窗/结果浮窗/引擎选择）
    files/                  文件管理页；library/ 地图库 + PCD 查看页；license/ 激活页 + 设置页
    viewer_settings_page.dart  查看器显示设置面板（实时 & 后查看共用）
    widgets/                legend_card / overlay_panel / panel_widgets / pt_buttons / brand_mark
  theme.dart                深色主题（PtColors）
android/app/src/main/java/com/pointtrail/android/
  MappingBridge.java        pointtrail/mapping 通道 + LiveIngestReceiver（回环 UDP → JNI）
  NativeBridge.java         JNI 声明（+ startIngest / ingest）
  MainActivity.kt           仅注册 MappingBridge + 保持屏幕常亮
  PointTrailApplication.java 精简 Application
native/                     runtime.{h,cpp}（startIngest/external_）、jni.cpp（startIngest/ingest）+ 既有 SLAM 内核
tools/                      replay_pcap_to_udp.py（主机经 adb/QEMU UDP 回放；会丢包，仅参考）
                            replay_pcap_to_udp.c（设备内回放，最终验证用；NDK 编译，见文件头注释）
```

数据流：

```
Mid-360 UDP 56301/56401
  → UdpCaptureService Isolate（Capture：缓冲/对齐/80ms 重排）
      ├─ 保存录包 → PcapWriter → ZZ/L_<ts>_H.zz
      └─ 实时建图（默认）→ 回环 UDP 56311/56411 → Java LiveIngestReceiver
             → NativeBridge.ingest → Runtime::ingest → SLAM pipeline → PreviewFrame
                  ├─ 1.5 s 快照 → cache/live_view_snapshot.pcd → PointCloudViewer（实时）
                  └─ 停止：stopMapping → NativeBridge.save → ZZ/L_<ts>_H.pcd → 同一 viewer / 地图库
```

更详细的生命周期、错误处理、数据可靠性、与 Capture 的模块对应关系见 **[`docs/FUSION_ARCHITECTURE.md`](docs/FUSION_ARCHITECTURE.md)**。

## 4. 构建与运行

前置：Flutter 3.35.6 / Dart 3.9.2；Android SDK 36、build-tools 35、JDK 21；NDK **27.0.12077973**；Gradle 8.12（wrapper 已提交）。原生内核由根 `CMakeLists.txt` 经 Gradle externalNativeBuild 构建（首次较慢；本机后续增量约 20–40 s）。

```powershell
cd G:\NewCapture\PointTrail-Flutter
flutter --no-version-check pub get --offline   # 首次新增插件在离线缓存缺失时可联网 pub get
flutter --no-version-check analyze
flutter --no-version-check test

cd android
.\gradlew.bat --offline :app:assembleDebug --console=plain
# 产物：build/app/outputs/flutter-apk/app-debug.apk
adb install -r ..\build\app\outputs\flutter-apk\app-debug.apk
```

- 首次进入需要**注册码**（沿用 Capture 的离线校验，12 位 `XXX-XXX-XXX-XXX`）。可用 Capture 的 `LicenseService.generateLicenseKey()` 生成；本轮模拟器测试用生成码 `246-813-579-D58`（仅测试记录，密钥算法与 Capture 相同，可在源码查看）。
- 真实雷达使用前提与 Capture 相同：Mid-360 已把点云/IMU 推到手机 `56301/56401`；本 app 监听任意本地地址，不再硬编码检查 `192.168.1.50`。
- 模拟器联调（无真实雷达）：
  ```powershell
  # 用 NDK x86_64 clang 编译 tools/replay_pcap_to_udp.c，push 到 /data/local/tmp/replay_udp
  adb shell /data/local/tmp/replay_udp /data/local/tmp/cap_short.pcap 0.5
  ```
  （`cap_short.pcap` 是 `TestData 14-08-29` 的副本；在 app 点开始后运行。主机端 `tools/replay_pcap_to_udp.py` + adb/QEMU UDP 转发在 1× 时丢包严重，仅作早期联调。）

## 5. 本版验证摘要（2026-12-24，AVD API 36.1 x86_64 SwiftShader，横屏 2400×1080）

> 0.19 完整记录：`docs/evidence/0.19/verification.txt`、`docs/evidence/0.19/README.md`（截图 01–06）；0.18 记录在 `docs/evidence/0.18/`；0.17 在 `docs/evidence/0.17/`；0.16 在 `docs/evidence/0.16/`；0.15 在 `docs/evidence/0.15/`。

- **静态/测试（最终 0.19.0+28）**：`flutter analyze` **No issues found**；`dart format` 69 文件干净；`flutter test` **212 passed**（acq 20 / live 28 / files+license 94 / engine 8 / task 18 / viewer 44）。
- **0.19 澄清项实测（最终 APK，2400×1080）**：
  - **空闲占位**：无数据时建图页右侧为浅色雷达图标 + `等待数据输入`（不再黑屏、不构建 PointCloudViewer）。
  - **全屏回放 `.zz`**（`导入测试` → `mid360_archive.zz` 副本）：`控制` 在左上角；最右窄竖排信息卡：`回放建图中` / 用时 00:13 / 任务 `L_20261224_100129_H` / 回放 13470/51666 包 + 条 / 注册点数 62,293 / 有效匹配 1,033 / 单帧耗时 39.5 ms（逐行竖向）；**距离彩虹着色恢复**；无图例/色条；中间纯画布。点 `控制` → 左侧停靠控制面板（29578/51666、155,114 · 557 · 45.6 ms、停止并保存 PCD、状态/显示/适配/退出全屏），右侧信息卡仍可见、画布可见、不重叠。
  - 回放 51,666/51,666 自动保存 `L_20261224_100129_H.pcd` **4,491,935 B**（`POINTS 280736`，SHA-256 `3d8588fc…f958cf34ae`）；tracked=true、invalid=0、inputDropped=1、processed=227、mapPoints 6,427、**280,736 点 / 737 匹配 / 156.6 ms**、用时 00:47；pointReceived 46,005（97.7%）+ IMU 4,560（99.8%）。结果卡右停靠（`04-…`）。
  - **PCD 后查看**（地图 → 最新 PCD）：窗口模式 顶栏 + 数据概览（原始 280,736 · 显示 23,395）+ 距离彩虹画布，右下直接显示 `适配 / 显示 / 分享 / 全屏`；点 `全屏` 后顶栏与概览隐藏、黑画布铺满 2400×1080，右下仍为 `适配 / 显示 / 分享 / 退出全屏`；系统返回先退出全屏回到窗口模式（仍停留查看器）；全程无图例；3.0× 默认缩放。
  - 测试：`test/files test/license` 94（pcd_viewer 13 含全屏/分享/系统返回链）；live 28（右上竖排信息几何、控制左上、左侧面板+右信息并存、占位生命周期、3 种着色、无图例）；viewer 44 恢复距离着色/图例模型测试。全套 212。

<details>
<summary>0.18 验证摘要（历史；距离着色已于 0.19 恢复）</summary>

- **静态/测试（0.18.0+27）**：`flutter analyze` **No issues found**；`dart format` 69 文件干净；`flutter test` **206 passed**（acq 20 / live 27 / files+license 90 / engine 8 / task 18 / viewer 43）。
- **0.18 去除距离着色 + 右侧信息/控制（最终 APK，2400×1080）**：
  - 全屏建图（`docs/evidence/0.18/02-fullscreen-right-info.png`）：左侧/中央**只有黑色画布与高度着色点云**（teal→orange；无距离彩虹、无图例、无左上角状态条）；最右侧一列：白色信息卡（`回放建图中 · 00:29 · L_20261224_092245_H`、`回放 31646/51666 包` + 进度条、166,596 点 / 568 匹配 / 22.1 ms）+ 其下方贴右的 `控制` 胶囊（right=10）。相比 0.17 对比图（`02b-…`）左上/左下已清空。
  - 回放 `.zz`：51,666/51,666，结束自动保存 `L_20261224_092245_H.pcd` **4,537,103 B**（`POINTS 283559`，SHA-256 `d9d85216…5aea3e9`）；tracked=true、invalid=0、inputDropped=1、processed=227、mapPoints 6,446、**283,559 点 / 752 匹配 / 93.7 ms**、用时 00:48；pointReceived 46,514（98.8%）+ IMU 4,560（99.8%）。
  - 结果卡**右停靠**（`03-result-right-docked.png`）：白卡贴右（约 870 实际像素宽），点云中心/左侧可见；`建图完成 / 用时 00:48 / 283,559 · 752 · 93.7 ms / 再次建图 + 查看地图`；无居中浮层。关闭后终端全屏仍只有右侧信息列 + `控制`（`04-…`）。
  - PCD 后查看（`05-…`）：**无图例**、高度着色、3.0× 默认放大；`显示设置`（`06-…`）着色方式只有 `高度着色` / `单色`，无 `距离着色` / 近远标签；`数据概览` 着色事实同步更新。
  - 测试层面另有右侧几何断言（全屏所有可见文字均在右侧 ≥68% 带内；信息卡宽 236–264；`控制` right=pageW−10；结果卡左缘 ≥50%、宽 ≤420.5 且非居中；914×411 / 1280×720 主操作免滚动；1.3× 无溢出）。
- **0.17 延续**（`docs/evidence/0.17/`）：默认全屏/悬浮控制/退出与重新全屏/文件页回放自动全屏；默认缩放 `kViewerDefaultUserScale=3.0`、适配复位；移除引擎选择 UI。
- **0.16 / 0.15 延续**（各自 evidence）：Capture 浅色横屏 UI；导入测试 `.pcap`/`.zz` 回放自动保存；注销→激活页→`246-813-579-D58`；实时建图 0.5×（289,478 点 / 740 匹配 / 58.5 ms）；保存录包 1.0× `.zz` 67,540,008 B / 51,666 记录；分享；失败重试；`.zz` 失败清理。
- 内存约 106–125 MB；无 OOM/ANR/崩溃；0.14 ditredi 泄漏修复有效。
- **最终 APK**：`releases/mobilescaner-0.18.0-debug.apk` — **133,619,488 B**，SHA-256 `97A4231B90267A98E57F5C8AF3D93DD1B0C495EB7198FFC678F3AA9D1C72E16E`，versionCode 27 / 0.18.0，label **MobileScaner**，arm64-v8a + x86_64。`releases/SHA256SUMS.txt` 已更新。

<details>
<summary>0.17 验证摘要（历史）</summary>

- **静态/测试（0.17.0+26）**：`flutter analyze` 无问题；`flutter test` **207 passed**（acq 20 / live 27 / files+license 90 / engine 8 / task 18 / viewer 44）。
- **全屏建图 + 悬浮控制（最终 APK，2400×1080）**：
  - 建图页 `导入测试` → 系统选择器选 `mid360_archive.zz` → 自动全屏：顶部标签/侧栏/指标/停止全部隐藏，黑色画布铺满 2400×1080，仅左上状态条（`回放建图中 · 00:20 · L_20261224_084905_H · 回放 21202/51666 包`）+ 右上 `控制` + 左下紧凑图例；云比 0.16 放大 3×，室内细节清楚可见。
  - 点 `控制` → 右侧悬浮控制卡：回放进度 33,978/51,666、177,159 点 / 556 匹配 / 25.1 ms、橙色 `停止并保存 PCD`、`状态/显示/适配/退出全屏`；画布仍可见/可点。结束时 51,666/51,666、自动保存 `L_20261224_084905_H.pcd`：**281,516 点 / 742 匹配 / 45.2 ms**、用时 00:48、tracked=true、invalid=0、inputDropped=1、processed=227、mapPoints 6,445、pointReceived 46,214（98.1%）+ IMU 4,560（99.8%）；PCD **4,504,415 B**（`POINTS 281516`，SHA-256 `4ecf5aeb…5dbcc7`）。
  - 结果卡居中浮在整屏点云上（`建图完成 / 用时 00:48 / 完整点云 281516 点 / 281,516 · 742 · 45.2 ms / 再次建图 + 查看地图`）；关掉结果卡即全屏结果云（整屏仅状态条 + `控制` + 图例）；点 `控制` 得终端悬浮卡（再次建图/查看地图/导入测试/切换模式/状态/显示/适配/退出全屏）；`退出全屏` 回到顶部标签 + 侧边终端坞（含 `全屏`）；再点 `全屏` 回到全屏；`查看地图` → 地图 Tab（标签可见）。
  - 文件页 `.zz` 卡片 3 点 → `回放测试` → 自动切到建图 Tab 并全屏回放（`L_20261224_085317_H · 00:08 · 回放 8048/51666 包`）——文件页回放入口与全屏联动实测通过。
- **PCD 默认放大 3×**：后查看 `L_20261224_084905_H.pcd`（281,516 点；显示预算 2.5 万 → 23,460）默认视角明显大于 0.16（对比 `08b-pcd-viewer-before-0.16-1x.png`）：主扫描区从画面 ~12–15% 放大到约 3 倍，细节清楚；`数据概览`/`适配`/`显示` 不变。`适配`/`resetView` 复位到 `kViewerDefaultUserScale=3.0`；实时查看器共用同一默认。
- **不再显示 SLAM 引擎选择**：开始卡、HUD、终端坞、全屏悬浮窗均无引擎 chip / 选择按钮 / `SLAM 引擎` 浮层（`engine_sheet.dart` 已删；`live-engine-*` 去除）；默认引擎仍为 `fastlio2`（最终遥测 `engineId=fastlio2`）；状态浮窗只读显示 `引擎 FAST-LIO2（fastlio2）`。
- **0.16 延续验证**（`docs/evidence/0.16/`）：Capture 浅色风格 + 横屏；导入测试 `.pcap`（52,178/52,178 → 4,602,975 B，47,072/47,608 点，IMU 100%）与 `.zz`；注销 → 激活页 → `246-813-579-D58` 重新激活；文件 `回放测试` 菜单；紧凑结果卡；1.3× 布局测试。
- **0.15 延续验证**（`docs/evidence/0.15/`）：实时建图 0.5× 设备内回放 289,478 点 / 740 匹配 / 58.5 ms（PCD 4,631,807 B）；保存录包 1.0× `.zz` 67,540,008 B / 51,666 记录，与统计一致；分享、失败重试、`.zz` 失败清理。
- 内存约 106–125 MB；无 OOM/ANR/崩溃；0.14 ditredi 泄漏修复有效。
- **最终 APK**：`releases/mobilescaner-0.17.0-debug.apk` — **133,622,628 B**，SHA-256 `4F195661A11EFBD7DF97E1F45B70A465AAA478C5DB9D459C7318958C5E30DAF3`，versionCode 26 / 0.17.0，label **MobileScaner**，arm64-v8a + x86_64。`releases/SHA256SUMS.txt` 已更新。

</details>
</details>

### 已知限制（如实）

1. **模拟器 1.0× 实时建图不可用**：完整 10 Hz 数据在 3 GB SwiftShader 模拟器上，Java/SLAM 处理跟不上（0.15 1.0×：接收点包 52.6%，未跟踪失败；0.5×：99.7%，289,478 点跟踪）。导入回放固定 **0.5×** 就是为了在模拟器/测试机上稳定走通全链路；真机 10 Hz 尚未测，必要时把回环 UDP 换成 TCP 流控/零拷贝 ingest。
2. 未实现前台 Service/锁屏后台保活；采集中保持屏幕常亮；切 Tab 不中断任务，系统杀进程则中断（缓存 `.ptmap` 未做自动恢复 UI）。
3. **默认 3.0× 视角**有意聚焦密集扫描区：稀疏远处离群点可能落在画面外，可双指缩小或继续缩放查看；`适配` 回到 3.0× 默认而不是全景 fit。如想更近，改 `kViewerDefaultUserScale` 即可。
3b. **距离着色保留（0.19 澄清）**：`距离着色`（默认，彩虹）/ `高度着色` / `单色` 三种；**图例/色条/近远提示框已移除**（建模时下方不再有任何距离提示框；后查看也无图例）；`距离着色` 只作为显示设置选项与概览着色事实出现。纯色观感可切 `单色`。
3c. **PCD 查看器全屏是应用内全屏**：隐藏顶栏/数据概览、黑画布铺满 Flutter 视图（系统状态栏/导航栏仍可能叠加，未调用 `SystemChrome` 全局隐藏系统栏）；右下工具在窗口/全屏均直接可见。窗口顶栏只保留返回+文件名。系统返回顺序：关显示面板 → 退出全屏 → 返回地图。
3d. **空闲/等待**：无点云时显示浅色 `等待数据输入` 占位（不构建查看器）；保留旧点云（clearResult/切换模式）时仍显示点云。全屏空画布同样显示该占位。
3e. **全屏布局**：`控制` 在左上角、其面板左停靠；建模信息为最右窄竖排卡（168–190 逻辑宽），打开控制面板时右卡仍可见；状态/显示/结果与右卡互斥。800×360 1.3× 下任务名可能省略、数值自动缩放。
4. 查看器显示设置不持久化；实时预览 1.5 s 快照，最终 PCD 完整。
5. 未在真实雷达/真机上重测；模拟器联调用真实录包 payload 回放（`tools/replay_pcap_to_udp.c` 设备内回放或应用内导入测试回放）。
6. **系统文件选择器（DocumentsUI）在模拟器上以竖屏打开**，选完返回应用横屏；这是系统外部界面，不受应用方向锁控制。系统选择器 + 导入 + 回放在设备上已手工跑通（`.pcap`/`.zz`）；分享已在 0.15 手工验证；重命名/删除由 widget 测试覆盖。
7. 回放测试为 **0.5×**（约 46 s 走完 22.85 s 录包）；不支持 pcapng / 非 Mid-360 端口数据；回放时状态面板 `模式` 显示 `回放测试`。
8. 引擎选择仅从 UI 移除；`TaskController.selectEngine` / 桥接口仍保留（未暴露），引擎固定在默认 `fastlio2`。
9. `退出全屏` 状态保存在 AppShell，下一任务开始会自动回到全屏；空闲时始终显示标签栏。
9b. 全屏时中央不放置任何文字或操作：`控制` 在左上角（面板左停靠），建模信息在最右竖排卡，结果卡右停靠；窗口化模式仍保留左侧 HUD/终端。800×360 且 1.3× 时结果卡占右侧较大区域并在卡内滚动。
10. 服务端/登录/用户系统已移除；注册码逻辑沿用 Capture（`_secretKey` 在源码中，后续可再改）；`native/` 里旧回放/SDK 代码仍在（未删），新流程只用 external ingest。

## 6. Git / 上传状态（重要）

- 本地分支：`feature/live-capture-fusion`；**未推送**。`origin/main` 仍为 0.14.0 初始导入 `0304622`（见 [`docs/REPOSITORY.md`](docs/REPOSITORY.md)）。
- 按用户要求：**任何推送都必须经用户明确同意**；本轮没有 `git push`、没有 Release、没有 CI/hook 自动上传。本地提交仅用于保存工作进度。
- 本分支未提交 `build/`、`releases/` 大 APK（`releases/mobilescaner-0.19.0-debug.apk` 在本地磁盘，被 `.gitignore` 忽略）、`docs/evidence/0.1*/*.zz`、`tools/replay_udp.exe`（x86_64 测试二进制）及 `G:\NewCapture` 下其它目录。
- 0.16、0.17、0.18、0.19 均仅本地提交，**没有 push**；提交信息见 `git log`（本地分支 `feature/live-capture-fusion`）。
