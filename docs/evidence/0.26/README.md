# v0.26.0+35 验证证据 — 第一人称原点相机 + FOV 65° · 亮黄→青→蓝→浅蓝距离渐变 · Focus 1.2m 亮青高亮 · 彻底取消 Coverage

> 提交：`feature/live-capture-fusion` / `main` 的 v0.26.0+35 提交（父提交为 0.25.0+34；提交哈希见 `git log -1` 与最终交付报告）。
> APK：`releases/mobilescaner-0.26.0-debug.apk`，**134,590,002 B**，SHA-256 `044DD9D1CBC5D34A9F35BFD4278A02E9426E5943193C0331B528F8E3D04B4552`（干净重打包；zip `testzip()` = None，压缩条目和 134,415,055，开销 174,947 B 为正常对齐；已安装：设备上报 `versionName=0.26.0 / versionCode=35`）。
> 运行：仅 **Android 模拟器 `Medium_Phone_API_36.1`（x86_64, 2400×1080 横屏）** 实测；vivo 真机仍锁屏未测；iOS/Web/桌面/HarmonyOS 未运行。原生代码本轮未改（沿用 0.25 的重力/姿态输出；打包的 arm64/x86_64 `.so` 均含 `gravityWorld`/`gravityValid`/`gx_mps2` 字符串）。

## 1. 最终干净 APK 实测（全部截图来自最终 clean 构建）

### 1.1 回看新图（279,110 点真实地图 `L_20261225_074816_H.pcd`，15 列侧车）

- 打开：**世界原点 (0,0,0) 第一人称**，朝向取轨迹**最新有效姿态+重力**（水平前向/竖直= −gravity），整图 279,110 原始→111,841 显示（超密 0.08m）；**不再**停在末位姿、不再用斜俯视 Orbit。截图 `01`（下方全是前方点云；这是从坐标轴原点沿设备最后朝向看的真实第一人称视角；无参考环/轴标记在相机原点被近裁剪）。
- Focus 1.2m：点云中部轻点 → `聚焦中 · 1.2m · 已选中 1735 点 · 轻点画布重新选择`；球内**亮青 `#45F2FF`** 一眼可辨；球外保留距离色相（近黄→橄榄暗黄、远浅蓝→暗蓝灰）只降亮度/轻微降饱和；点云仍全绘制，无覆盖/热力。截图 `02`。
- 单指拖动 → 退出第一人称进入**自由 Orbit**（pivot=世界原点、同朝向 Euler 交接、默认 3×、整图边界；`回到第一人称` 出现）；Orbit 中距离渐变清晰可见：近黄 → 青 → 饱和蓝 → 浅蓝/浅灰蓝（真实 eye 作为 C；不是 pivot）。截图 `03`。
- 点 `回到第一人称` → 回原点第一人称，按钮消失。截图 `04`。
- 显示设置：3 个着色芯片 `距离着色`（默认选中）/`高度着色`/`单色`，**无 `相机距离`**；`透视投影` 在第一人称默认 `透视`（截图 `05`/`06`）；关掉 → 第一人称正交（同一 FOV 在 5m 参考深度的比例 focal/5，不突变 5×；截图 `07`）；再开恢复透视。
- 回看旧图 `L_20261224_161930_H.pcd`（旧 12 列无重力侧车，280,217 点）：保持原自由 Orbit 全局视角（`poseCameraActive=false`，无第一人称、无 `回到第一人称`、无覆盖/热力），新距离渐变照常按真实 Orbit eye 计算。截图 `08`。

### 1.2 最终 clean APK 实时回放（`test_replay (7).zz`，0.75×，宿主机空闲）

- 结果：`L_20261225_115456_H`，**283,889 点 / 731 有效匹配 / 77.9 ms / 00:33**（截图 `09`）。
- 轨迹：**227 数据行 / 207 tracked（91.2%）/ 207 行全部带非零重力**；tracked 时间 2.1–22.7 s；末位姿 source `(-1.668, 2.987, -0.265)`。随附 `L_20261225_115456_H.pcd`（4,542,383 B）与 `L_20261225_115456_H_trajectory.csv`（48,927 B）。
- 关结果后：**实时设备跟随第一人称**——相机位于设备末实际位置，看向设备前向；全程设备位置/姿态驱动。截图 `10`：前景近点亮黄/青，中距饱和蓝，远墙浅蓝（远簇很密时视觉上偏亮，但实测每点颜色为 `#AFD6FF`，非白/不透明）。
- Focus 1.2m live：轻点中部 → `已选中 516 点`，亮青簇 + 其余按距离色相降权。截图 `11`。
- 手动拖动 → 自由 Orbit（pivot=设备当前锚点、默认 3×、整图边界）；`回到第一人称` 出现；截图 `12`（左远墙浅蓝、中近黄/蓝渐变）；点它 → 回设备跟随第一人称（截图 `13`）。
- 回放第一次（19:32，宿主机同时有多个测试进程）曾因模拟器时序只 tracked 19 行/25,501 点（0 匹配）——**未采信**；空闲后重跑得到上述 207 tracked 干净结果。与 0.25 一样回放对模拟器时序敏感。

### 1.3 从 0.25 真实数据得到的相机/颜色参数

- 真实轨迹 `L_20261225_074816_H`（0.25 轮，207 tracked，含重力；`docs/evidence/0.25/`）用于校准/核对：相机前向轴 +X、body→world 四元数（0.25 已校准：94 位移窗口中 +X 平均余弦 0.624、91% 正对齐）；重力非 z-up（约 `(3.9,1.0,-8.93)`）。
- 原点看向设备最新前向（≈+Y）时，在 **vFOV 65°** 下约有 **~35% 场景采样点位于视锥内**（v60 时 29%；初始姿态 +X 仅 8%，因此原点初始朝向采用**最新有效姿态**而非首次，观感与“设备当前正前方”一致）。
- 原点处 active 点距离分布：**P10=2.57 m、P50=6.84 m、P90=15.81 m、P95=21.89 m**（279,110 原始/111,841 显示）；P10/P90 作为动态锚点 → 原点前向 1–3m 点多落在黄→青；远墙/远簇蓝→浅蓝（截图 `10` 中远墙/远端浅蓝）。

## 2. 第一人称相机设计（P1）

| 项 | 0.26 实现 | 实测/证据 |
| --- | --- | --- |
| 相机位置（初始） | **世界坐标原点 (0,0,0)**（source 原点=viewer 原点） | `01`；controller 测试 `cameraWorldPositionViewer == 0`、`pivotSource==0`、`firstPersonAtOrigin` |
| 相机位置（实时） | 当前设备实际位置（设备位姿平滑后）；`deviceCameraPositionSource` 可配偏移（默认 0） | `10`；`firstPersonFollowingDevice`、`cameraWorldPositionViewer=device pos` |
| 朝向 | 轨迹最新有效 **姿态四元数+重力**：`up=−normalize(gravityViewer)`，`forward=水平投影(R(q)·+X)`，`right=forward×up` | 真实回放 `10`/`11`；`viewer_pose_test` + `first_person_camera_test` |
| 视角模式 | **第一人称透视 + 垂直 FOV 65°**（16:9≈96°水平；20:9≈109.5°水平）；near 0.08m / far 300m；`setFirstPersonFov` 35°–85°；`ViewerFirstPersonConfig` 可配 near/far/缩放限 | `01`/`10`；`first_person_camera_test` 16 项；屏幕显示比例按 viewport 宽高比（focal 由高度与 vFOV 定） |
| 缩放 | 双指缩放 0.5–12×（相对 base userScale 3.0；focal ×(userScale/3)）；`适配` 回默认 3× 与当前锚点 | controller/widget tests；`01`→`02` 未变焦 |
| 投影矩阵 | `FirstPersonCameraProjection.buildMatrix`：x=f·right·q/d，y=−f·up·q/d；z→NDC[−1,1] 用于 near/far；`PointCloudScenePainter` `depthClipBuilder` 使用该 z；拾取/选区用同一矩阵并按相机深度 near/far 精确裁剪 | `first_person_camera_test`（focal 423.815@1200×540、投影 (3,1,10)→(727.11,227.65)、behind/near/far clip）、controller 投影/拾取测试 |
| 正交选项 | 第一人称 `透视投影` 关 → 正交 first-person：像素/米 = focal / `kViewerFirstPersonOrthoReferenceDepthMeters(5.0)`，Z 线性 NDC；自由 Orbit 仍用原 ortho/perspective 矩阵（默认 ortho） | `07`；`first_person_camera_test` 的 f/5 断言 |
| 可见性 | 标准透视视锥/视口 + near/far 裁剪；**不删数据/不过滤/不隐藏**：`_sourcePoints`、`_displayPoints`、`_activePoints`、`renderedPointCount`、颜色缓冲仍含全部 active 点；点云顶点全部生成（裁剪点零面积退化）；`axes` 在相机原点被近裁剪（第一人称不可见） | controller/widget 测试：`renderedPointCount==displayPointCount`、cloud 顶点数不因裁剪变化；shell 无“局部/距离裁剪” |
| 原 Orbit/手动 | 单指拖动 → 自由 Orbit（pivot=当前锚点 origin/device、同朝向 Euler、默认 3×、整图边界；不要求缩放无缝）；`回到第一人称`（live→设备最新位置/ post→原点）；`适配` 第一人称→锚点+3×；`setFollowEnabled(false)`→全局自由 Orbit；`setFollowEnabled(true)`→按锚点回第一人称；`resetDevicePose` 清状态 | `03`→`04`、`12`→`13`；controller/task/post/live 测试；旧 12 列图仅 Orbit（`08`） |
| 原点锚不泄漏 | post 走 origin（`_followSource=null`）；即使 follow OFF 时再有姿态到达（host 轮询），仍保持原点锚（`keepOriginAnchor = hadDevicePose && !hadFollowSource`）；只有 live position source 才设备跟随 | 新增 controller 回归测试（post host streaming） |

## 3. 距离颜色设计（P2）

- **模式**：`ViewerColorMode` 3 个：`distance`（默认；重设计为动态相机距离着色）、`height`、`flat`；移除 `相机距离` 重复模式与芯片；旧保存值 `cameraDistance` 被忽略 → 回落默认 `distance`；用户选择的模式仍持久化（`viewer_color_mode`）。高度/单色原义不变；距离模式不再构建逐点 Point3D 颜色表（用复用 ARGB 缓冲）；Focus 激活时 height/flat 也走动态缓冲。
- **渐变**（`CameraDistanceColors.at`，连续 5 段线性 RGB，alpha 恒 FF）：

| t | ARGB | 说明 |
| --- | --- | --- |
| 0.00 | `#FFE600` | 近：鲜亮高饱和黄（不是暗黄/灰黄） |
| 0.22 | `#4AEBFF` | 亮青桥接（黄→蓝经青色保持鲜明，无灰绿/泥色段） |
| 0.50 | `#1E6BFF` | 中：饱和蓝 |
| 0.78 | `#66B0FF` | 转浅蓝 |
| 1.00 | `#AFD6FF` | 远：浅蓝（非白、非透明；与底色清晰可辨） |

  连续性：200 采样邻点每通道变化 ≤4；每采样 `max−min ≥ 60`（无灰）；alpha 全 FF；极远/NaN 安全 clamp。测试 `viewer_color_pipeline_test` 11 项 + `first_person_camera_test`。
- **真实相机位置 C**：`cameraWorldPositionViewer` = 原点第一人称 → `(0,0,0)`；live 设备跟随 → 平滑后的设备位置；自由 Orbit → `orbitEyePosition(pivot, Euler, max(3, 0.75×spread))`（真实 rig eye，绝非 pivot）。设备转动/第一人称姿态变化不改 C；移动改 C。测试：rotation-only 保持 C 与目标距离；移动后前后角色反转/颜色更新。
- **动态范围**：每帧从 active 点距离样本（≤4096 stride）计算 P10/P90；near=max(0.25, P10)，far≥near+0.75m；EMA 0.22、首帧 snap；相机停止后继续向同一目标收敛（所以吸附/跳变后能稳定下来）；移动相机及时响应；不因旋转改变目标距离（EMA 仅继续向同一目标收敛，无新目标）。真实原点分布 P10=2.57/P90=15.81m（见 §1.3）。
- **性能**：`_refreshDynamicColors` 在 CPU 准备层一次性遍历 active 点写 `Int32List`；无逐点对象；`DynamicPointCloud3D` 复用顶点/颜色缓冲；真实 279k 图 JIT 实测见 §6。
- 图例：`viewerLegendFor(distance)` = `距离着色 · 近亮黄 → 蓝 → 远浅蓝`，colors=`kDistanceLegendColors`（5 段），低/高标签 `近`/`远`（无固定米数阈值）。

## 4. Focus Mode 优化（P3）

- 默认半径 **`1.2 m`**（`kViewerFocusDefaultRadiusMeters=1.2`；`ViewerFocusState.radiusMeters` 默认 1.2；`setFocusRadius` 0.1–10m 可调；UI 文案自动 `1.2m`）；世界空间真实三维距离球（不是屏幕像素半径），中心=拾取点。
- 颜色：**聚焦点 = 亮青 `#45F2FF`（高饱和/高亮，直接高亮）**；非聚焦点保留底层颜色（距离相机渐变/高度/单色），亮度 ×0.42、饱和度 ×0.92（保留色相；alpha FF；总亮度显著低于聚焦青）。“全部变灰”不再存在：截图中远处仍暗蓝/暗青、近处暗黄/橄榄，中部亮青簇最醒目（`02`/`11`）。
- 完整性：`focusAt` 只记录中心 + recount + 重写颜色缓冲；不修改 active/rendered/display/source 计数，不读写 `_selectedIndices`/多边形选区；所有点仍绘制（alpha FF）。
- 交互：轻点选择/重选、`清除`（保持模式可重选）、`退出`（恢复原色）；Focus 下轻点画布不触发 host `onTap`、不注册双击 pivot；退出后原行为恢复；第一人称下双击 pivot 关闭；手动拖动/双指缩放仍可用（拖动进入自由 Orbit）；Focus 可与距离渐变叠加；`clear`/`beginLivePreview` 重置。
- 实测选中数：post 原点 1.2m 球 `1735 点`（`02`）；live 设备跟随中 1.2m 球 `516 点`（`11`）；widget 控制器测试另验证 1.2m、亮青精确值、暗化公式、重选/半径/清除/退出、静态高度模式叠加、不筛点。

## 5. 彻底取消 Coverage Heatmap（P4）

- **删除**：`lib/viewer/coverage_analyzer.dart`、`coverage_overlay_painter.dart`、`coverage_palette.dart`、`test/coverage_analyzer_test.dart`。
- **移除接线**：`PointCloudViewerController` 的 `_coverage*` 字段/累加器/结果/`setCoverageEnabled`/`updateCoverageInputs`/`refreshCoverageNow`/`setCoverageConfig`/覆盖 overlay 层/`loadSnapshot`·`clear`·`beginLivePreview`·`appendLivePreviewPoints` 钩子；`MappingTaskController` 的 `CoveragePose` 输入与 import；`PcdViewerPage._loadTrajectory` 的 coverage 输入/重算/import；`ViewerAnalysisBar` 的 `热力` 开关、图例卡、不可用提示、`R≈` 说明；相关 key 全部消失。
- **不存在**：任何 `Coverage*` 类/字段/文件，`viewer-coverage-*` key，`热力`/`覆盖`/`无法判断`/`%` 文案（live/post 测试做全树扫描）；分析栏只有 `聚焦`、`清除`、`退出`、`回到第一人称`。
- 保留：原始点云、轨迹、体素密度、原生重力/姿态/15 列 CSV（第一人称仍用）；0.25 证据/文档保留并标注为历史（Coverage 已于 0.26 取消）。

## 6. 验证与性能

- `flutter --no-version-check analyze` → **No issues found**（最终）。
- `dart format --output=none --set-exit-if-changed lib test` → **83 files (0 changed)**。
- `flutter --no-version-check test --reporter compact` → **329 项全过**（`00:48 +329: All tests passed!`；日志 `build/full-test-026c.log`）。0.25 为 335 项，本轮删除 28 项 coverage、新增 16 项 first-person camera、重写/扩展 controller 29、widget 9、color pipeline 11、color preference 5、task 24、live 44、pcd_viewer 27、viewer_settings 13、license 7 等。
- Native：本轮未改 native；最终 clean `assembleDebug`（删 `build/app/intermediates`+`outputs` 后）→ BUILD SUCCESSFUL **1m33s**（`build/apk-build-0.26-clean.log`）；144 tasks、43 executed；APK 134,590,002 B、SHA `044DD9…4552`；zip 校验见顶部；安装后 `versionName=0.26.0/versionCode=35`；打包 `.so` 含重力/姿态字符串。
- 模拟器：最终 clean APK 完成 post（279,110 点，截图 01–07）、旧图（280,217 点，08）、live 回放（207 tracked/283,889 点/731 匹配/77.9ms/00:33，09–13）；一次早期回放因宿主负载仅 19 tracked 未采信。
- **性能探针**（Windows JIT、桌面测试运行器；真实 279,110 原始/111,841 显示 active 点；非真机/非 profile）：
  - `PcdFileParser.parse` 115 ms；`loadSnapshot` 159 ms（含体素显示集、初始缓冲）。
  - 动态颜色重算（一次 pose 更新/111,841 点 + 4096 采样 + P10/P90 + EMA + 写缓冲）：**≈37 ms**；Focus 开/关（每次 toggle 重建缓冲）：**≈15 ms/次**（探针 `setFocusMode` 两次/迭代平均 30.5 ms）；`focusAt`（拾取+recount+缓冲）：**≈55 ms/次**（1.2m 选中 1003 点）；切到高度静态色 ≈15.8 ms、切到单色 ≈6.1 ms；改点宽（同宽 no-op）0 ms。均只在交互/pose 更新时执行，不在每帧 paint 中计算；颜色/顶点缓冲复用。模拟器端未采集 FPS/帧耗时；回放画面更新正常（见 10–13 截图）。
- 旧数据兼容：旧 12 列/无重力/no-sidecar → `activatePostDevicePose` 返回 false，保持自由 Orbit 全局（`08`），无 `回到第一人称`；旧 live 位置跟随 legacy 不变；新 15 列 → 原点/设备第一人称。旧 `相机距离` 偏好 → 默认新距离模式；高度/单色/原始点云/加载/文件管理不变。

## 7. 已知限制 / 未做

- 仅 Android 模拟器实测；vivo 真机仍锁屏；iOS/Web/桌面/HarmonyOS 未运行。
- 第一人称需要有效姿态+重力：无重力/旧侧车/纯 PCD 不伪造姿态，保持自由 Orbit；live 首个有效位姿到达前短暂 Orbit；回放对模拟器时序敏感（一次失败重跑 OK）。
- 第一人称是标准透视视锥（near 0.08/far 300 + 视口）：相机后方/超 near–far 的点不在画面中且不可拾取/Focus；但**数据、显示集、渲染列表、颜色缓冲完整**，不是按距离/效果过滤；`renderedPointCount==displayPointCount` 仍成立；顶点全量生成（裁剪点退化）。相机原点处的轴标记被近裁剪不可见（第一人称通常无轴；Orbit 可见）。
- 第一人称单指拖动退出到自由 Orbit 使用默认 3× 整图边界（与 FOV 透视的非线性缩放不一一对应，切换时有 framing/缩放变化；朝向保持）；非无缝 scale handoff。
- FOV 65° 垂直为本机截图调优初值（20:9 横向约 109.5°；边缘点会拉伸但无硬畸变；可 `setFirstPersonFov` 35°–85°）；未加 UI FOV 调节；`kViewerFirstPersonOrthoReferenceDepthMeters=5` 仅用于可选正交第一人称 framing。
- Focus：半径仅 API 可调（默认 1.2m，无 UI 滑杆）；非聚焦浅蓝/高度色降权后较暗（色相保留）；焦点高亮为固定亮青（不保留底色细节）；无平滑过渡动画。
- 颜色：远浅蓝 `#AFD6FF` 在极密远簇叠加时肉眼偏亮（单点色仍浅蓝、非白/全 FF）；动态锚点为全 active 点分布 P10/P90（不按可见视锥裁剪，旋转不改目标）；EMA 在动作停止后继续少量收敛（无新目标）；无 HDR/色调映射；图例只在设置/README 说明，画布上不再显示旧 distance 图例（0.24 起本来也不显示）。
- 取消 Coverage 后不提供任何覆盖率/完成率替代品；0.25 覆盖评估代码/测试/UI 已删除，历史证据保留。
- 无 golden/帧率曲线；Dart MCP/热重载未用（Flutter CLI 构建/测试）；性能数字为 JIT 桌面不代表手机上界。
