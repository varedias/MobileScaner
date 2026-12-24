> **0.15.0 状态（2026-12-24）**：Capture 采集 + PointTrail SLAM 的实时融合版已在本地分支 `feature/live-capture-fusion` 完成（实时建图→共享 PCD 查看器→`L_<时间戳>_H.pcd`，或保存 `.zz`；四 Tab + 文件管理 + 注册码）。当前架构、实测与限制以 **[`FUSION_ARCHITECTURE.md`](FUSION_ARCHITECTURE.md)** 与 `README.md` 为准；本文是 0.14 及更早的历史记录。**0.15 未推送**（推送须用户同意），`origin/main` 仍为 0.14 初始导入。

# 点云查看器选型：Capture 的 PCD 查看器 vs PointTrail 原生 CloudView

- 日期：2026-12-23
- 结论：**采用 Capture 的 PCD 查看器作为「算法融合显示」的渲染层**（用户选择），把它移植进 PointTrail-Flutter 作为 0.14.0 的显示组件；算法（C++ SLAM/JNI）继续保留在原生层，通过 **PCD 快照** 把已注册点云交给 Capture 的 `PcdFileParser` → `ditredi` 查看器实时显示。
- 本文依据：实际读取 `G:\NewCapture\Capture_github\WithoutRealtime\Mid360_Pcap_Capture`（Capture 主应用，含 `lib/pages/pcd_viewer_page.dart`、`lib/services/pcd_file_parser.dart`）与其内置旧版 `PCD_viewer\PointCloudDataViewer_flutter-main`，以及本工程 0.11–0.13 的 `CloudView.java` 与模拟器实测记录。

## 1. Capture 里有两个「PCD 查看器」，以哪个为准

| | **Capture 主应用集成版**（采用） | 旧独立示例 `PCD_viewer/PointCloudDataViewer_flutter-main` |
|---|---|---|
| 位置 | `WithoutRealtime/Mid360_Pcap_Capture/lib/pages/pcd_viewer_page.dart`（1117 行）+ `lib/services/pcd_file_parser.dart`（477 行） | `PCD_viewer/PointCloudDataViewer_flutter-main`（SDK `<3.0.0` 的早期示例，含自定义 `ditredi_` 副本） |
| 与 Capture 关系 | 就是 Capture 应用里「PCD 中心 → 点击 PCD 文件」打开的查看器，用于查看算法后端产出的 PCD | 独立旧项目；Capture 主应用**未引用**它（主应用用 pub 的 `ditredi: ^1.0.3`，锁到 1.0.4） |
| 功能 | 3D 旋转/平移/缩放、距离着色（蓝→红）+ 色带、双击选旋转中心、单指画闭环选区筛选、数据概览、全屏、重新加载、颜色图例 | 早期示例版：网格/坐标轴、点大小 1–5、背景取色、PCD 列表播放（≈30fps）、自定义 painter 修内存泄漏（仅 ASCII） |
| 依赖 | `ditredi` 1.0.4 + `vector_math` 2.2.0 + Flutter Canvas | 同左 + sidebarx/tab_container/flutter_colorpicker/permission_handler 等一堆 UI 包 |
| 取舍 | **采用**：这是用户「capture 里面的 PCD 查看器」，功能更贴合 Capture、依赖更少、后续真正融合时可原样搬回 Capture | 只作旁证/参考（例如点大小、背景等可配置项可借鉴），不采用其整套旧框架 |

Capture 主应用中该查看器的实际实现要点（读取源码确认）：

- 渲染：`DiTreDi(figures: …, bounds: _sceneBounds, controller: _controller, config: DiTreDiConfig(defaultPointWidth: 1.2, supportZIndex: false, defaultColorPoints: Colors.white))`；底层 `ditredi` 用 `Canvas.drawVertices(VertexMode.triangles)`，每个点画成 2 个三角形（`Point3DPainter`），CPU 端做 `perspectiveTransform`。
- 数据：`PcdViewerPage` 只接 `filePath`/`fileName` → `PcdFileParser.parse(filePath, pointWidth: 1.2)`（`maxPoints` 默认 **200,000**）；支持 `DATA ascii` / `DATA binary`，自动识别 `x y z`、`rgb`/`rgba`；视图轴换算 `(x, z, -y)`；`ditredi` 参数 `perspective` 默认 false（可配置）。
- 交互：单指旋转、双指平移+缩放（`onScaleStart/Update/End`）；交互期间用 `_interactionPointLimit = 50,000` 降采样、松手 180 ms 后恢复全量；双击在 `_pickPointBudget = 120,000` 采样点中找 30 px 内最近点作旋转中心。
- 着色：`_useDistanceColor` 默认 **true**；按点到原点距离 `position.length` 映射 HSV 色相 240→0（蓝→青→绿→黄→红），并画「近 x m → 远 y m」图例；关闭时用 PCD 自带颜色（我们的 PCD 无 RGB → 白色）。
- 选区：单指画多边形，自动闭合 → 用屏幕投影判断点是否在多边形内，仅显示选中点；可取消恢复全量。
- 布局/外观：黑色画布（`Colors.black`）、红绿蓝坐标轴 + 琥珀色旋转中心点、顶部「数据概览」ExpansionTile（原始/显示/渲染点数、含颜色、旋转中心、距离着色开关、色带）、全屏按钮、AppBar。
- 不支持/没有：实时流输入（只读文件一次，需「重新加载」）、高度/反射强度着色、颜色色带选择、高度裁剪、正交视角、网格、轨迹线、MB 级点云的分块/GPU 上传——它是「查看一个 PCD 文件」的纯 Flutter 查看器。

## 2. 当前 PointTrail 项目的查看器（0.11–0.13 使用）

- 实现：`android/.../CloudView.java`（~300 行）+ `RenderChunk.java`、`TrajectoryRenderer`、`SurveyOverlay`、`PreviewRepository`、`PreviewSource`；`CloudView` 是 GLES 3.0 `GLSurfaceView`，经 `AndroidView("pointtrail/cloud")` 嵌进 Flutter。
- 数据：native `PreviewFrame` 完整历史 → JNI 分块 65,536 点/DirectBuffer → `RenderChunk` VBO；Flutter 只轮询状态 JSON，不逐点搬运。轨迹由 `TrajectoryRepository` 读 `trajectory.csv`/遥测。
- 功能（27 键显示设置）：点形圆/方、点大小 1–12 px、不透明度、着色 Z 高度/反射强度/单色/X/Y、色带青橙/彩虹/灰度、反转色带、自动色阶、高度裁剪 + 范围、图例、背景（深蓝/深灰/纯黑/浅色）、视角自由/俯视/正视/侧视（后三自动正交）、网格 + 间距/Z、坐标轴、运动轨迹 + 起终点标记、全图渲染点数 2.5 万–500 万或全部、暂停预览、恢复默认。
- 性能实测（同机 API 36.1 x86_64 模拟器 SwiftShader）：FAST‑LIO2 0.5× 的 22.85 s 录包，28.9 万点：主线程 25–194 ms/帧（随主机负载波动），渲染正常；1.13 GB 长录包 Small Point‑LIO 1.0× 跑到 8.9M 点仍能显示，约 319.8 s 时 11.89M 点时**宿主模拟器的 SwiftShader GL 崩溃**（宿主 emulator 退出，App 无异常）；约 320 s 的轨迹保留、重启后恢复为 interrupted。
- 优点：真硬件 GL 加速；支持百万–千万级注册点历史；实时增量逐帧显示、轨迹、裁剪、预算、正交、多种着色；这是为「边建图边看全图」打造的。
- 短板：**只支持 Android**（JNI/OpenGL/AndroidView），与 Capture 的纯 Flutter/跨平台 UI 体系不兼容；无法在 Capture 现有查看器/页面里直接复用；改 UI 或做数据检查要在两套技术栈间来回；把算法融进 Capture 时还得把整套原生 GL 视图和平台视图嵌进去。

## 3. 对比结论（为什么改用 Capture 的查看器）

| 维度 | Capture 的 PCD 查看器（采用） | 当前 CloudView（不再作为主显示） |
|---|---|---|
| 与 Capture 融合 | **纯 Flutter/Dart，可直接搬进 Capture**；后续融合时同一套查看器/交互/数据格式 | Android 原生 View + JNI，嵌入 Capture 需平台视图与额外的 native 适配 |
| 用户偏好 | 用户明确要求使用它 | — |
| 跨平台/可维护性 | Dart + ditredi，所有平台同一渲染路径；无原生渲染依赖 | 仅 Android；GLES/平台视图维护成本高 |
| 数据形态 | PCD 文件（与 Capture 的 PCD 工作流一致）；我们导出/快照 PCD 即可 | 原生内存里的实时预览帧 |
| 实时性 | 通过周期 PCD 快照近似实时（秒级；需重新解析）；非逐帧增量 | 原生逐帧预览（10 Hz 级） |
| 点云规模 | 实测目标 5 万–20 万显示点（Capture 原默认上限 20 万、交互 5 万）；CPU `drawVertices`，大点云开销高 | 已验证 29 万点流畅、890 万点仍显示；硬件 GL |
| 显示功能 | 距离着色 + 色带、点大小、选区、旋转中心、坐标轴（本次按 Capture 能力保留/扩展少量设置） | 27 项显示设置、轨迹、裁剪、正交、预算等 |
| 依赖 | `ditredi` + `vector_math`（仅 Dart 包） | Android GLES + AndroidView + native 崩溃风险（模拟器千万点） |
| 模拟器/真机风险 | 软件 Canvas 投影 + 每点 6 顶点，帧率低于 GL；需限制显示点数/刷新频率 | SwiftShader 千万点崩溃；真机待测 |

**决定**：按用户要求，显示层改为 Capture 的 PCD 查看器（移植其核心代码与交互），放弃把原生 `CloudView` 作为主显示；原生 `CloudView`/27 键原生显示设置保留在代码中（桥仍在）但 0.14 UI 不再使用。为了在融合期同时保留实时感与性能，采用「**算法已注册点云 → PCD 快照 → Capture 查看器**」的数据通路：

```
Pcap/.zz → 原生 SLAM（不改）→ PreviewFrame 完整已注册点云
   │  controller.captureViewerSnapshot(path) → bridge.snapshotPcd(path)
   ▼  （~1.5 s 一次；原生对不可变预览快照写 PCD；不碰 busy/SAF）
app cache/pointtrail_viewer_snapshot.pcd（x y z intensity, binary）
   │  Capture 的 PcdFileParser（移植；按显示预算均匀抽样）
   ▼
Capture PcdViewerPage 组件（ditredi Canvas：3D 旋转/缩放/平移、距离着色、选区、旋转中心）
   │  HUD/图例/显示设置（适配为 Capture 查看器项）
   ▼
Flutter 页面（点迹简化核心页）
```

- 好处：不改原生 SLAM/JNI；直接用 Capture 的解析器与查看器；PCD 快照就是 Capture 既有工作流里的标准产物（Capture 上传/下载/查看的都是 PCD）；显示点数与快照频率可调，避免 CPU 查看器被百万点拖垮；导出仍走原生完整 PCD，显示抽样不影响数据。
- 代价/限制（如实说明）：显示变为秒级快照而非逐帧；默认只显示抽样点（原始点数仍显示在 HUD/数据概览，完整点云在导出 PCD 中）；距离着色默认（Capture 风格），高度/单色为本次补充；轨迹、高度裁剪、正交视角、反射强度着色等原 CloudView 专有能力不再在 UI 提供；软件 Canvas 在低端机/模拟器上帧率有限。

## 4. 本次移植范围（0.14.0）

- 从 Capture 复制并适配：`pcd_file_parser.dart`（ASCII/binary xyz/rgb 解析）、`pcd_viewer_page.dart` 的核心（ditredi 渲染、轴换算、距离着色与图例、手势、双击旋转中心、闭环选区、数据概览）。
- 改造为嵌入式组件：去掉 Scaffold/AppBar/全屏 FAB；暴露控制器供宿主 `loadSnapshot/clear/resetView/resetPivot/toggleSelectionMode/clearSelection` 及设置（点大小、着色模式 距离/高度/单色、背景 纯黑/深蓝、坐标轴、显示点数预算 2.5万/5万/10万/20万）；保留 Capture 的默认（黑色背景、距离着色、点宽 1.2、交互降采样 5 万、默认显示预算 5 万用于实时融合）。
- 宿主新显示设置浮层 + 图例：替代原 27 键原生设置（原设置对应 CloudView，已不适用）；保留 Capture 的距离着色/色带/选区/旋转中心/数据概览，并补充高度/单色/背景/点大小/预算。
- 数据通路：桥新增 `snapshotPcd`（静默、无 busy/SAF），bootstrap 新增 `cacheDir`/`filesDir`；controller 新增 `captureViewerSnapshot`；页面定时/状态驱动快照并刷新查看器。
- 保留：PCAP/ZZ 导入、引擎选择、回放速度、停止、导出 PCD、HUD 指标、空闲导入卡、状态/错误提示、横竖屏、autoPcap 自动化。

## 5. 未做 / 后续融合建议

1. 本轮只在 PointTrail-Flutter 内完成「算法 → Capture 查看器」融合演示；**尚未把代码/页面搬进 Capture 工程**（用户明确暂不做全部融合）。后续融合路径：
   - 把 `lib/capture_viewer/**`（或等价目录）、`snapshotPcd` 数据适配、显示设置浮层复制进 Capture；
   - Capture 已有 `PcdCenterPage`/`PcdViewerPage` 可按文件查看 PCD；算法融合时可让 Capture 的「算法处理」把每个快照写成缓存 PCD（或直接构造 `List<Point3D>` 传给查看器，省掉文件与再解析），复用同一 `ditredi` 查看器；
   - 若要更实时/更大点云，再把原生 `CloudView` 作为可选高精度视图或把 `ditredi` 换成 GPU 绘制；这是后续性能话题。
2. 性能/真机待测：模拟器上 Capture 查看器的可接受点数、帧率、快照间隔需实测调参；真机/实体雷达/长录包本轮未重跑。
3. Capture 旧独立 `PCD_viewer` 的网格、背景取色、多文件播放等未并入（主应用里没有这些功能）；如后续需要可作为显示设置扩展。
