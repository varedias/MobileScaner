# v0.25.0+34 验证证据 — 设备 IMU 位姿跟随相机 / 动态相机距离着色 / Focus Mode / Coverage Heatmap

> 提交：`feature/live-capture-fusion` 的 v0.25.0+34 提交（父提交 `95e486f` = v0.24.0+33；提交哈希见 `git log -1` 与最终交付报告；本文档随后未再改代码）。APK `releases/mobilescaner-0.25.0-debug.apk` 134,634,306 B，SHA-256 `2143C5FBDB6F48122D945363B2A62531F5DA9290DB52198B1B6036EA790CFBAA`（`releases/` 按既有惯例不入库；哈希见 `releases/SHA256SUMS.txt` 与 `verification.txt`）。

> 真机状态：vivo `10AD6A05GG0013P` 仍锁屏，不可用。以下**全部为 Android 模拟器 `Medium_Phone_API_36.1`（x86_64, 2400×1080 横屏）实测**或单元/Widget 测试；未在真机/其他平台实测。原生 `externalNativeBuildDebug` 同时构建 arm64-v8a 与 x86_64（见 `verification.txt`）。
> 运行环境：`test_replay.zz`（67.5 MB，经 文件→导入 得到 `test_replay (7).zz`）→ 回放测试，默认 0.75×；回放期间只做 `run-as` 读取缓存轨迹与结束后的截图，无 uiautomator dump 干扰。

## 1. 真实回放结果

**最终干净重打包 APK（`releases/mobilescaner-0.25.0-debug.apk`，134,634,306 B，SHA-256 `2143C5FB…0CFBAA`）上的最终回放** `L_20261225_074816_H`（截图 `00`、`01`、`04b`、`05b`、`13b`）：

- `test_replay.zz` 导入的 `test_replay (7).zz`，回放测试 0.75×，51666/51666 包、约 35 s；结果卡：**279,110 点**、**有效匹配 742**、**单帧耗时 171.0 ms**（本轮宿主同时有测试/文档操作，单帧耗时较前次高；用时 00:35，截图 `00`）。
- 原生 telemetry：`pointReceived=45870, imuReceived=4550, pointAccepted=45870, imuAccepted=4550, invalid=0, imuDuplicateTimestamps=0, pointDuplicatePackets=0, outOfOrder=0`；保存 PCD `4,465,919 B`。
- 轨迹侧车（15 列）：`scan_s,tracked,x_m,y_m,z_m,qx,qy,qz,qw,imu_gaps,matches,processing_ms,gx_mps2,gy_mps2,gz_mps2`；**227 数据行 / 207 tracked（91.2%）/ 207 行均带非零重力**；tracked 时间 2.1–22.7 s，位置范围 x∈[-1.65,0.47] y∈[-4.65,2.99] z∈[-0.51,0.015] m。
  - 随附：`L_20261225_074816_H_trajectory.csv`（原始 48,856 B 缓存轨迹）、`L_20261225_074816_H.pcd`（4,465,919 B 完整云）。
  - 首条 tracked 行：`2.1,1,0.02245,0.00081,-0.00444,…`，`gravityWorld=(3.9040,0.9352,−8.9499)`；末条 tracked 行：`22.7,1,-1.6542,2.9920,-0.2643,…`，`gravityWorld=(3.9140,1.0990,−8.9269)` → 向下、非 z-up；末位姿 + 重力有效 → Post 以该位姿作为设备相机初始视角（截图 09/10）。
  - 最终 live 实测（`04b`）：`证据充分 78 / 覆盖不足 325 / 无有效点 39 / 无法判断 263`，`R≈7.2m · 1.0m 网格`；`05b` Focus 已选中 295 点。
- 初次成功回放（15:36，最终校准前构建，用来做前向轴/覆盖率标定）：`L_20261225_073625_H`；`272,580 点 / 736 匹配 / 69.6 ms / 00:32`；224 行 / **205 tracked（91.5%）/ 205 行带重力**；位置 x∈[-1.73,0.55] y∈[-4.60,2.98] z∈[-0.54,−0.004] m。首条 tracked 行 `2.0,…,gravityWorld=(3.8773,1.4633,−8.8905)`（非 z-up）。截图 `04`（校准前 0 绿）来自该次；`09–12` 回看与 `06–08` 来自该次图/构建（回看校验用同名侧车，见 §3）。校准分析数据（§2/§4）基于该 205 tracked 轨迹（两轮为同一录包 0.75× 重放，点数略有差异属模拟器时序正常波动）。
- 回放第一次误用了旧的 `test_replay (6).zz`（上一轮拷贝，有效匹配 0、仅 15 行 tracked）；**未采信该次结果**，改为从 Downloads 导入原始 `test_replay.zz` 后重跑，得到上述 205 tracked 的干净结果。

## 2. 设备前向轴 / 四元数约定实测校准

`kDeviceForwardBodyAxis = +X`、四元数为 Hamilton **body→world**（`R(q)·body`）；相机位置 = 位姿位置（`devicePositionOffsetSource` 默认 0，可配置），`up = −normalize(gravityViewer)`，`forward = horizontalProject(R(q)·X)`，`right = forward × up`。

用上述真实轨迹的 94 个“约 0.6 s 位移窗口”（位移 > 0.08 m）统计“候选前向 · 移动方向”余弦：

| 四元数约定 | 候选轴 | 平均余弦 | 正对齐窗口比例 |
| --- | --- | --- | --- |
| body→world（采用） | **+X** | **+0.624** | **91%** |
| body→world | +Z | +0.609 | 89% |
| body→world | +Y | +0.102 | 65% |
| world→body（逆） | +X | −0.529 | — |
| world→body（逆） | −X | +0.529 | — |

- +X 最优；+Z 接近是因为起始重力估计含约 25° 倾斜，使投影后的 +X 与 +Z 在水平面仅相差约 23°；物理上 Mid-360/IMU 载体平放时 +Z 近竖直、+Y 非行走方向。随时间观察：t7 yaw≈−73° → 前向≈+viewer Z，位移 +Z；t13 yaw≈+34°→前向≈+Y/+viewer(−Z)，处于返程；方向随转向一致变化。
- 结论文档化于 `lib/viewer/viewer_pose.dart`：**有效姿态+重力优先**；不把走动方向当主要正前方；姿态/重力暂缺时保持上一帧有效位姿与朝向，位置平滑跟随；仅在无姿态且移动时用运动方向临时初始化；无有效数据回退自由 Orbit，不虚构重力。走动方向仅用于校准/临时初始化。

## 3. 模拟器实测（截图）

| 截图 | 内容 / 验证点 |
| --- | --- |
| `00-final-clean-replay-result.png` | **最终干净 APK** 的 live 回放结果：`L_20261225_074816_H.pcd`、279,110 点、742 有效匹配、171.0 ms、00:35；背景可见相机距离着色（黄/蓝）与设备位姿相机（`相机距离` 偏好自上次用户选择持久化）。 |
| `01-live-pose-follow.png` | **最终干净 APK** 回放结束后的实时全屏：设备位姿相机（pivot = 末位姿 viewer 位置；从设备视角看；全部 active 点与整条金色轨迹参与，无局部球裁剪/截断）；左下轻量分析条 `聚焦` `热力`；跟随 ON 时不显示 `回到设备视角`；当前为持久化的 `相机距离` 着色（亮黄近 → 蓝/暗蓝远，真实位姿 C）。 |
| `04b-final-live-heatmap-orbit.png` | **最终干净 APK** live：拖动到 Orbit 后开启热力；`证据充分 78 / 覆盖不足 325 / 无有效点 39 / 无法判断 263`，`R≈7.2m · 1.0m 网格`，`局部覆盖评估 · 非完成率`；无 `%`；橙绿黄红灰网格与点云/轨迹对齐；`回到设备视角` 出现（手动拖动已退出跟随）；相机距离颜色随 Orbit eye 更新。 |
| `05b-final-live-focus-heatmap.png` | **最终干净 APK** live：Focus（`已选中 295 点`）+ 热力 + 相机距离 + Orbit：球内高亮、球外降亮降饱和但全部仍绘制；状态/清除/退出/回到设备视角齐全。 |
| `13b-final-live-heatmap-pose-edge-on.png` | **最终干净 APK** live：设备位姿视角下开启热力（未拖动）——水平网格在水平正交视线下退化近似细线；真实三维对齐的已知呈现限制，拖到 Orbit 即见网格（`04b`）。 |
| `02-live-drag-return-button.png` | 单指拖动 → 立即退出设备跟随并平滑交接 Orbit（同姿态/支点/局部尺度），出现 `回到设备视角`；`跟随位姿` 状态为 `全局`（窗口化截图 `07`：`跟随位姿 全局`）；点云未被过滤或重建。 |
| `03-live-returned-device-view.png` | 点 `回到设备视角` → 回到同一设备相机（默认 3.0×、translation 0、位姿 pivot、局部 ±15 m 画面范围），按钮消失。 |
| `04-live-heatmap-pass2-calibration.png` | **校准前**（分析库默认 `sufficientPassCount=2`，15:36 构建）：真实连续单趟记录 `证据充分 0 / 覆盖不足 387 / 无有效点 37 / 无法判断 249`，`R≈7.0m·1.0m 网格`；说明连续走一趟=1 个全局 pass，绿色不可达 → viewer 默认改用 `sufficientPassCount: 1`（分析库默认仍保留 2 供调用方选择）。校准后最终 live 为 `04b`（78/325/39/263）。 |
| `05-live-focus-heatmap.png` | Focus Mode + 热力 + 相机距离 + Orbit：`聚焦中 · 0.6m · 已选中 153 点 · 轻点画布重新选择`；球内高亮、球外降亮度/饱和度但仍绘制（点云变暗/去饱和而非消失）；`清除`/`退出` 可用；热力网格与点云同投影对齐；`回到设备视角` 可用。 |
| `06-live-camera-distance.png` | 仅 `相机距离` 动态着色（热力/Focus 关）：亮黄（近）→ 蓝 → 暗蓝（远）连续渐变，全部点不透明；颜色由**真实相机位置**计算（此处为 Orbit rig eye，**不是 pivot**；截图可见沿视线深度的连续色带）。 |
| `07-live-windowed-analysis-bar.png` | 窗口化实时 + Focus 展开 + 热力图例：分析条在查看器左下、工具行上方，不遮 `适配/显示`，无溢出；显示面板可切换 `相机距离`。 |
| `08-display-camera-distance-chip.png` | `显示设置 → 着色方式` 四芯片：`距离着色`（默认）`高度着色` `单色` **`相机距离`**（用户主动切换才生效；已持久化，重启/新建 viewer 后仍选中）。 |
| `09-post-pose-initial-camera-distance.png` | 回看新图 `L_20261225_073625_H.pcd`：自动采用轨迹最后有效位姿 + 重力 → 设备位姿相机初始视角（`跟随位姿` ON）；`相机距离` 模式偏好跨页持久化；`聚焦/热力` 分析条；仍是原四工具（适配/工具/显示/全屏）。 |
| `10-post-heatmap-orbit-final.png` | **最终构建** 回看：拖到 Orbit 后热力网格俯视可见；`证据充分 76 / 覆盖不足 311 / 无有效点 37 / 无法判断 249`，`局部覆盖评估 · 非完成率`；无百分比；网格与点云/轨迹同投影对齐；`回到设备视角` 可用；相机距离颜色仍随真实观察点更新。 |
| `11-post-focus-final.png` | 最终构建回看：Focus 轻点（`已选中 46 点`）→ 高亮局部簇、其余变暗去饱和；点云绘图计数/图例不受影响；与热力、相机距离同时叠加正常。 |
| `12-post-returned-pose-focus.png` | 返回设备视角后：设备位姿相机恢复、`回到设备视角` 消失；此时水平热力网格近似**侧视成一条线**（物理对齐正确：水平面在水平视线正交投影下退化为线）— 这是 v1 的已知呈现限制：**在设备跟随/水平视角下热力网格几乎不可见，请拖动至 Orbit/俯视查看；或切到室外/室内再适配**。不改变点云与评估结果。 |
| `13-post-heatmap-pose-edge-on.png` | 同上：设备位姿视角（未拖动）开启热力的原始截图，网格聚成底部细线；说明叠加层是真实三维对齐而非屏幕贴图。 |

> 截图 01–08 取自最终 APK（15:32 构建，Dart 逻辑与最终一致；唯一差异是 04 中标注的 `sufficientPassCount` 校准在最终构建生效）。09–13 取自**最终校准后构建**。最终打包 APK 与 SHA-256 见 `verification.txt` 与 `releases/SHA256SUMS.txt`。

## 4. 四项功能验收对照

### P0 设备 IMU 位姿跟随相机（撤销 0.24 裁剪 + Native 重力/姿态）
- **撤销局部球裁剪**：`PointCloudViewerController._renderPointsForPaint` 与 `kViewerFollowMinRenderRadiusMeters` 已删除；`renderedPointCount == _activePoints.length`；`buildFigures()` 用一个 `Group3D(_activePoints)`（或动态着色图元）；完整 `_trajectory` 始终绘制（无 `localPathCutoff`）。跟随/视野模式只影响缩放/参考环，不删点。体素密度（默认超密 0.08 m）与手势 25k 临时交互 LOD 保留；`_sourcePoints` 不变。实测回看 `原始 272,580 · 显示 110,247`；跟随模式 `renderedPointCount == displayPointCount`（controller/task 测试断言）。
- **Native 统一重力**：`SlamResult.gravityWorld`（向下 m/s²，与 position/orientation/PCD 同一世界系）+ `gravityValid`；逐引擎：fastlio2/fasterlio 取 `s.grav`，smallpointlio 取 `ekf.x.gravity`，twofast2lamaa 水平化世界用 `(0,0,−9.81)`（仅实际水平化后 valid）；未初始化/无效=false 不伪造。telemetry 增 `orientation`、`gravityWorld`、`gravityValid`（旧字段不变）；轨迹 CSV 末尾追加 `gx_mps2,gy_mps2,gz_mps2`（旧 12 列保持可读；旧行无重力→不启用位姿相机，回退 0.24 位置跟随/自由视角）。本机真实回放全部 tracked 行带重力（见 §1）。
- **相机姿态**：`ViewerPoseTracker`（`lib/viewer/viewer_pose.dart`）解析四元数/重力 → up/horizontal forward/right；主路径姿态+重力；无重力但有历史→保持上一有效 up/朝向；无姿态+有重力→运动方向临时初始化；无历史/无重力→null→Orbit 回退；设备前向 +X 经真实轨迹校准（§2）。位置/朝向 EMA 平滑（位置 τ=0.09 s，heading τ=0.12 s，gravity τ=0.35 s；大跳变 >3 m 吸附）；可配置 `devicePositionOffsetSource`。时间戳/有限性校验；非 tracked 保持。
- **相机**：pos 模式 `buildPoseCameraMatrix()`（T·S·P?·Basis；正交默认、可选透视；无近裁剪——后方点也继续绘制）；`_buildProjectionMatrix` 与 `PointCloudScenePainter` 的 `matrixOverrideBuilder` 共用同一矩阵；拾取/选区投影同源。pivot = 位姿位置；场景局部 ±15 m（标准 5 m·3.0×）仅缩放/环；参考环在重力水平面（pose right/forward），legacy 用 viewer XZ。**保留 Orbit**；手势：单指拖动 → 交接 Orbit（`orbitEulerFromCameraPose` 保持视角/支点/尺度，含 ±X 水平朝向 gimbal 分支）并回调 `onFollowEnabledChanged(false)` → live `task.followPose=false`；双指原地缩放保持跟随；双击设支点在跟随中禁用；`setFollowEnabled(true)`/`回到设备视角` 回最新位姿；`resetDevicePose()` 供回看重载旧图时清旧位姿。**Post** 用轨迹最后有效位姿（`activatePostDevicePose`）初始进入设备视角；旧 12 列/无侧车保持原全局 3×。
- 实测：真实回放 01→02 拖动出现 `回到设备视角`；03 恢复设备视角；09 回看初始设备视角；10 拖动→`回到设备视角`；12 恢复。
- 兼容：旧 12 列 fixture 的单测全部保留并按无位姿回退断言；旧地图（无重力）回看为全局 3×、无 `回到设备视角`。

### P1 动态相机距离着色
- 新独立 `ViewerColorMode.cameraDistance('相机距离')`；旧 `距离着色/高度着色/单色` 原义与默认不变（`ViewerSettings.defaults` 仍距离着色）。
- `CameraDistanceColors` 亮黄 `#FFE84D` → 蓝 `#2F7BFF` → 暗蓝 `#0B1F5C` 分段线性、连续、alpha 恒 FF；`CameraDistanceColorMapper` 以当前样本距离的 P10/P90 动态锚点，EMA 平滑、退化跨度加宽；每帧按 `d=‖P−C‖` 在渲染层计算；**C = 设备相机位置**（pose 模式，真实位姿位置）或 **Orbit 真实 eye**（`orbitEyePosition(pivot, euler, max(3,0.75×spread))`，不是 pivot；随旋转/平移/适配/边界更新）；`_camera` 监听器在自由相机变化时重算。
- `DynamicPointCloud3D implements Model3D` 逐点绘制全部 active 点，颜色读取复用的 `Int32List`（长度=active 点；不新建逐点 Point3D/临时对象）；不删远点、不透明、不改源颜色、不改 `_sourcePoints`。动态模式仅在 `相机距离` 或 Focus 激活时使用；静态模式仍走原 `Group3D` 路径。
- 用户切换 `相机距离` 才生效；`ViewerColorPreference` 保存 `viewer_color_mode`（SharedPreferences，失败静默），新 controller/跨 live-post 恢复（实测 08→09：窗口化切换后进入回看仍为相机距离）；`恢复默认` 回距离着色并保存。首帧锚点 snap、后续 EMA；无锚点时使用安全默认。
- 实测 06（纯相机距离）、09/10（回看与热力/Focus 叠加）、05（Focus 调制后仍保持 alpha FF）。

### P2 Focus Mode
- 独立 `ViewerFocusManager`/`ViewerFocusState`（`lib/viewer/focus_manager.dart`、`viewer_color_pipeline.dart`）；**不读写** `_selectedIndices`/多边形选区（测试断言 `hasSelection=false, selectedCount=0`）。
- 世界空间球邻域：中心=拾取到的**点位置**，半径默认 **0.6 m**（`kViewerFocusDefaultRadiusMeters`），`setFocusRadius` 可调（0.1–10 m，clamp；UI 初始 0.6）。复用 `_findNearestPoint` CPU 拾取（同一投影；pose 相机也正确）；未命中提示且不改状态。
- 视觉：球内 `FocusColorModulator` 高亮（混入暖白 + 提升亮度），球外降亮度/降饱和度；**所有点继续绘制**（alpha 仍 FF，仅颜色调制；`renderedPointCount`/`displayPointCount` 不变）；不改源颜色/位置。
- 生命周期：`setFocusMode(true)` 进入但未选时不改颜色；轻点选择/再点重选；`clearFocus()` 清中心保持模式可重选；`setFocusMode(false)` 退出并清高亮恢复原色；相机手势（拖动/双指/双击 pivot）仍可用；Focus 下轻点画布只做 Focus 拾取，不触发原 host `onTap`（关闭浮层用 X/返回；双击 pivot 暂时不注册，避免等待）；退出 Focus 后原轻点/双击行为恢复。Focus 与热力/相机距离可叠加；`clear`/`beginLivePreview` 清 Focus。
- 实测 05、11（真实 272,580 点图上球内 153/46 点高亮，其余变暗去饱和、全图仍可见）。

### P3 Coverage Heatmap（v1 局部启发式证据评估）
- 独立纯 Dart `lib/viewer/coverage_analyzer.dart`：`CoverageClass { sufficient, weak, noEvidence, unknown }`；`CoverageConfig`、`CoveragePose`、`CoverageCell`、`CoverageResult`、`analyzeCoverage`、`CoverageAccumulator`；无 Flutter/IO 依赖。分析库默认 `sufficientPassCount=2`（需重复经过证据）；**viewer 默认校准为 `CoverageConfig(sufficientPassCount: 1)`**（真实连续单趟数据：2→绿 0；1→绿 76，见 §3/04→10）。
- 输入：**全量原始点**（`_sourcePoints`，非体素显示子集；回看 `totalPointCount=272,580`，而显示 110,247）+ tracked 轨迹位置/时间 + 世界重力（viewer 轴；无重力→`available=false` + 原因，不虚构）；增量累加（`CoverageAccumulator`：点只增量入桶、poses/重力更新、缓存/版本），live 0.7 s 节流；Post/测试可 `refreshCoverageNow()` 强制同步重算。
- 规则：`up=−normalize(g)`、水平基（axisU/axisV）；1 m 网格（按整列聚合所有高度）；`baselineHeight`=高度 P10（网格位于基线水平面）；`R_eval`=点到最近轨迹水平距离 P95，clamp [3,25] m（真实回放 ≈7.0 m）；pass 按时间间隔 >3 s 切段（默认；viewer pass=1 校准）；候选=有占用的格 + 8 邻域空格（**不枚举空旷外界**）。
  - 绿 sufficient：占用且点数≥120、passCount≥1（viewer 校准）、最近水平位姿距离≤0.6·R_eval（≈4.2 m）、占用 8 邻域中位点数≥max(12, 120×0.25=30)；
  - 黄 weak：其他占用格（稀疏/单点簇/远/孤立/邻域支持不足）；
  - 红 noEvidence：空格、8 邻域有占用 **且** `passCount>0`（已确认有效评估范围内缺有效证据；不把范围外/空旷判红）；
  - 灰 unknown：空格、邻域有占用但 `passCount==0`（轨迹未覆盖/无法判断；未知≠未扫描），或缺少重力/轨迹（整层 unavailable → 灰 + 原因）。
  - `unknown`/`noEvidence` 仅从占用格邻域派生；范围外不产生红/灰；不提供整体完成率/百分比字段（全项目 0 个 `%` 文案；UI 注记 `局部覆盖评估 · 非完成率`）。
- 叠加层：`ViewerCoverageOverlayPainter`（独立 `CustomPaint` 层，位于点云之上、低 alpha 填充+描边，`IgnorePointer`；只在 `coverageEnabled` 时存在），四角 `projectToScreen` 与点云/位姿相机同投影；不替换/过滤/改色原始点云；可开关；窗口化/全屏/回看同一分析条；`clear`/回放重开重置，`loadSnapshot` 保留输入重算；旧 12 列/无重力 → 灰 `无法判断：<原因>`。
- 实测 10（272,580 点回看图）：`证据充分 76 / 覆盖不足 311 / 无有效点 37 / 无法判断 249`（673 候选，R≈7.02 m，baseline −8.01 m along up；`truncated=false`）；04 为校准前 `0/387/37/249`；**最终干净 APK live 实测（279,110 点，`04b`）**：`证据充分 78 / 覆盖不足 325 / 无有效点 39 / 无法判断 263`（705 候选，R≈7.2 m，1.0 m 网格；705 候选远小于 12000 上限）。
- 诚实限制（v1）：2D 整列聚合无法区分墙面背面/上下层；无目标模型、每点观测次数/位姿、入射角、法线、逐点质量与可靠目标范围 → **不是真实完成率**；pass 只按时间切段（连续走一趟=1 pass，故 viewer 采用单趟即可“充分”的保守密度/距离/邻域证据）；`R_eval` 与近距门控为水平格中心↔位姿；邻域支持为中位数，相邻密集格可相互支持；`maxCells` 截断时计数按全候选、`cells` 为优先子集（真实 673 << 12000 未截断）；默认阈值是保守初值，需真实数据继续校准；**设备跟随水平视角下水平网格近似侧视成线**（12/13；拖到 Orbit/俯视查看，不改变评估数据）。Native 逐观测统计/更丰富证据留待后续。

### 轻量分析工具栏（不重做 UI）
- `lib/ui/viewer_analysis_bar.dart`：`ViewerAnalysisBar(controller, onReturnToDeviceView?, compact=false)`；白底轻量卡片 + Wrap，最大宽 430/420，800×360@1.3× / 914×411 / 1280×720 无溢出；live 全屏/窗口化 + post 共用（live `liveMapping` 才显示；post 有数据且浮窗关闭时显示；archive/idle 不显示；浮窗打开时与工具行一起让位；窗口化 post `compact` 省略 R 说明但保留全部按钮/状态/四类计数/非完成率注记）。全屏 live 轻量 SnackBar 改为顶部居中，避免覆盖左下分析条；窗口化 SnackBar 不变。
- Keys：`viewer-analysis-bar`、`viewer-focus-toggle`、`viewer-focus-status`、`viewer-focus-clear`、`viewer-focus-exit`、`viewer-coverage-toggle`、`viewer-coverage-legend`、`viewer-coverage-unavailable`、`viewer-coverage-legend-sufficient|weak|noEvidence|unknown`、`viewer-coverage-note`、`viewer-coverage-radius`（仅完整版；compact 无）、`viewer-return-device-view`。颜色芯片 `viewer-color-cameraDistance` 由原枚举自动生成（`lib/ui/viewer_settings_page.dart` 未改）。
- `回到设备视角` 显示条件：`controller.hasDevicePose && !controller.followEnabled`；live 回调 `task.setFollowPose(true)` → `viewer.setFollowEnabled(true)`；post 省略回调 → controller 直接恢复；实测 02→03、10→12。
- 保留：控制面板仍零数据、退出全屏独立按钮、窗口化 HUD、显示设置/工具双浮窗、四工具、选区/双击 pivot、密度/投影/轨迹/点大小/背景等原设置；旧 CSV 流程不变。

## 5. 验证命令（实际运行）

- `flutter --no-version-check analyze` → **No issues found**（最终）。
- `dart format lib test` → 85 files（14 changed，格式仅；随后修 1 处 `if` 花括号 lint，analyze clean）。
- `flutter --no-version-check test --reporter compact` → **335 项全过**（`00:48 +335: All tests passed!`；最终代码/格式后再跑一次见 verification）。
- 关键套件：`coverage_analyzer_test` 28；`viewer_pose_test` 11；`viewer_color_pipeline_test` 8；`viewer_color_preference_test` 4；`point_cloud_viewer_controller_test` 29；`point_cloud_viewer_widget_test` 8；`viewer_trajectory_test` 8；`engine/mapping_bridge_test`（含 0.25 telemetry 解析）；`task/mapping_task_controller_test` 24；`live_mapping_page_test` 44；`files/pcd_viewer_page_test` 27；`viewer_settings_test` 12；`license/settings_page_test` 7；其余既有测试全部保持通过。
- Native：`:app:externalNativeBuildDebug --offline` → BUILD SUCCESSFUL 2m35s（arm64-v8a + x86_64；日志 `build/native-build-0.25.log`，见 `verification.txt`）；`:app:assembleDebug --offline` 最终干净重打包（`build/apk-build-0.25-clean.log`）。
- 设备/模拟器：仅 Android 模拟器实测（2 次干净回放：标定用 205 tracked + 最终干净 APK 207 tracked；另 1 次旧拷贝失败未采信）；真机 vivo 不可用（锁屏）；iOS/Web/桌面未运行。
- 最终复跑（干净 APK 安装后）：`flutter test` **335 全过**（`00:46 +335`）；`flutter analyze` **No issues found**；`dart format --output=none --set-exit-if-changed lib test` → `85 files (0 changed)`；`docs/evidence/0.25/verification.txt` §7 记录最终回放与 APK 哈希。

## 6. 修改文件 / 接口速查

**新增（lead）**：`lib/viewer/viewer_pose.dart`、`viewer_color_pipeline.dart`、`viewer_color_preference.dart`、`dynamic_cloud_figure.dart`、`focus_manager.dart`、`coverage_overlay_painter.dart`、`coverage_palette.dart`；`test/viewer_pose_test.dart`、`viewer_color_pipeline_test.dart`、`viewer_color_preference_test.dart`。
**新增（cov-dev）**：`lib/viewer/coverage_analyzer.dart`、`test/coverage_analyzer_test.dart`。
**新增（ui-dev）**：`lib/ui/viewer_analysis_bar.dart`。
**修改（lead）**：`lib/viewer/point_cloud_viewer.dart`（P0 裁剪撤销；pose 相机/手势交接/resetDevicePose/activatePostDevicePose；动态颜色缓冲/Orbit eye/持久化；Focus 状态与拾取；Coverage 累加/节流/叠加层接入；`onFollowEnabledChanged`）；`lib/viewer/scene_painter.dart`（`matrixOverrideBuilder`）；`lib/viewer/trajectory.dart`（`TrajectoryPose`/`parsePoses`/`readPosesFile`/`lastDevicePose`）；`lib/viewer/viewer_settings.dart`（`cameraDistance`、legend）；`lib/engine/engine_models.dart`（telemetry orientation/gravity）；`lib/task/mapping_task_controller.dart`（full pose → viewer/coverage；手势退出同步 followPose）；`native/**`（build-dev：SlamResult gravity、各引擎、telemetry、CSV、README）。
**修改（ui-dev/pages-dev）**：`lib/ui/live/live_mapping_page.dart`、`lib/ui/library/pcd_viewer_page.dart`、`test/live_mapping_page_test.dart`、`test/files/pcd_viewer_page_test.dart`、`test/viewer_settings_test.dart`、`test/license/settings_page_test.dart`、版本常量。
**版本**：`pubspec.yaml` 0.25.0+34；`android/app/build.gradle.kts` versionName 0.25.0/versionCode 34；`lib/engine/engine_models.dart` 默认 version；`lib/task/mapping_task_controller.dart` `_version/_build`；`test/support/fake_mapping_bridge.dart`。
**接口**（完整文档见源码 dartdoc）：`ViewerDevicePose`/`ViewerCameraPose`/`ViewerPoseTracker`/`orbitEulerFromCameraPose`/`sourceToViewer`/`viewerToSource`；`CameraDistanceColors`/`CameraDistanceColorMapper`/`FocusColorModulator`；`ViewerFocusManager`/`ViewerFocusState`；`CoverageClass`/`CoverageConfig`/`CoveragePose`/`CoverageCell`/`CoverageResult`/`analyzeCoverage`/`CoverageAccumulator`；`ViewerCoverageOverlayPainter`/`CoveragePalette`；`ViewerAnalysisBar`；controller 新成员：`updateDevicePose`、`activatePostDevicePose`、`resetDevicePose`、`onFollowEnabledChanged`、`poseCameraActive`、`hasDevicePose`、`deviceCameraPose`、`cameraWorldPositionViewer/Source`、`buildPoseCameraMatrix`、`setFocusMode`、`focusAt`、`clearFocus`、`setFocusRadius`、`setCoverageEnabled`、`refreshCoverageNow`、`updateCoverageInputs`、`setCoverageConfig`、`coverageEnabled/coverageResult`、`setDevicePositionOffsetSource`；`ViewerColorPreference`。

## 7. 已知限制 / 未做
- 仅 Android 模拟器；真机未测；iOS/Web/桌面/HarmonyOS 未运行。
- 回放对模拟器时序敏感（本轮一次失败为旧拷贝/环境因素，导入原始录包后稳定；回放中避免 uiautomator/频繁截图）。
- 设备前向 +X 依据真实轨迹运动方向与 Mid-360 IMU 物理约定校准（+X 最优/91% 正对齐）；并非所有设备通用——若换安装方向/其他 IMU，可调整 `ViewerPoseTrackerConfig.forwardAxisBody`；未做 UI 配置入口（代码可配）。
- 位姿位置偏差：`devicePositionOffsetSource` 默认 0（IMU 原点近似），暂无 UI 校准入口。
- Pose 相机无近裁剪（按要求不裁点）：正后方点会以正交镜像继续参与投影（默认正交；可选透视仍不做深度裁剪/排序，可能与前方点叠绘）。
- 热力在设备水平视角近似侧视成线（12/13），Orbit 俯视查看最佳；v1 无真实完成率/百分比、无目标模型/逐点观测次数/入射角；阈值需按真实场景再校准；viewer 默认 pass=1 为连续单趟场景校准，分析库默认 2 保留更严格重复经过语义。
- 回看窗口 `compact` 不显示 `R≈…·…m 网格` 说明（全屏/post 全屏显示）；四类计数/非完成率注记/全部按钮始终保留。
- Focus 半径可通过 `setFocusRadius` 调整（初始 0.6 m），本轮未新增 UI 半径滑杆/chips。
- 无 golden 像素回归；性能以单元（分析 JIT 34–76 ms/真实 272,580 点；全量绘制与动态颜色为 O(active)）与回放体感/日志为准，未采集帧率曲线；未运行 Dart MCP / 热重载（工具环境未用）。
- 历史 0.24 的“局部球裁剪/轨迹截断”为历史行为，0.25 已撤销；README 0.24 段落保留为历史记录，以 0.25 段为准。

> **0.26 说明**：本证据为 0.25 历史记录。Coverage Heatmap/分析器/叠加层/UI 已在 v0.26 **彻底取消**；`相机距离` 独立模式合并入重设计的默认 `距离着色`；Focus 默认 1.2m/亮青；第一人称改为原点初始 + FOV 65° 透视 + 实时设备跟随。请以 `docs/evidence/0.26/` 为准。
