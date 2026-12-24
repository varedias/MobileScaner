# 点迹 · PointTrail — Flutter 客户端（0.14 核心页 · Capture PCD 查看器融合版）

> 版本 **0.14.0+23** · Flutter 3.35.6 / Dart 3.9.2 · Android 原生 SLAM 内核 + **Capture 的 PCD 查看器（Flutter / ditredi）**

0.14.0 把点云显示从「自研 Android GLES `CloudView`」切换为 **Capture 软件自带的 PCD 查看器**（移植自 `Capture_github/WithoutRealtime/Mid360_Pcap_Capture/lib/pages/pcd_viewer_page.dart` + `lib/services/pcd_file_parser.dart`），并把 SLAM 算法的实时输出**喂给**这个纯 Flutter 查看器：

```
SLAM 算法（FAST-LIO2 / Point-LIO / VT-LIO / LIO-SAM / LIO-RAF）
   │  当前已配准点云（原生内存）
   ▼
原生 snapshotPcd(path)               ← 静默写 PCD 到 app cache（每 2 s，回放结束时补一帧）
   ▼  cacheDir/pointtrail_viewer_snapshot.pcd
Capture PcdFileParser（ASCII / binary x y z [+rgb/rgba]，maxPoints 抽样）
   ▼
CapturePcdViewerController  ──►  CaptureScenePainter（自有单实例 CustomPainter，ditredi 模型 + 投影 + drawVertices）
   ▼
全屏查看器：距离/高度/单色着色、坐标轴 + 琥珀旋转中心、单指旋转、双指平移缩放、双击拾取旋转中心、自由多边形选区
```

页面本身仍是 0.13 的「核心功能页」：顶部精简 HUD（品牌 + 状态徽标 + 引擎 chip + 三列指标），空闲时一张 PCAP/ZZ 导入卡，底部 dock（回放倍率滑条 + 导入/更换录包 / 停止 / 导出 PCD），右侧两键浮动栏（适配 / 显示），两个非模态浮层（**显示设置** = 新的查看器设置、**SLAM 引擎**）。输入仍同时支持 **`.pcap` 与 `.zz`**。导出 PCD 仍是原生完整点云；查看器只显示抽样快照。

```powershell
cd G:\NewCapture\PointTrail-Flutter
flutter --no-version-check pub get --offline
flutter --no-version-check analyze
flutter --no-version-check test
```

---

## 1. 本版变化（0.13.0+22 → 0.14.0+23）

**删掉 / 不再使用**

- `AndroidView('pointtrail/cloud')` 与 `PointTrailMapView`、`MapBackdrop`、GLES CloudView 的整条显示路径（页面不再依赖原生视图，也不再创建 `AndroidView`）。
- 旧的原生 27 键 `VisualSettings` 显示设置页（`display_settings_page.dart`）、`util/color_ramps.dart`，以及依赖原生 `status.map.legend` / `visual` 的图例逻辑和浅色背景适配（查看器背景只有纯黑 / 深蓝两种深色）。
- 旧「适配」语义 `fit()/focusMainCloud()/resetCamera()` 与长按聚焦（UI 不再调用）；`resetCamera` 等控制器方法仍在（供嵌入方/旧测试使用）。
- 旧 `widget_display_settings_test.dart`、旧 HUD/浅色/纯色图例相关 UI 断言（由新的查看器 / 设置浮层测试替代）。
- `util/legend.dart` 仅保留 `sessionStripText`；`util/diagnostics.dart`、`util/quality_captions.dart` 已在 0.13 删除。

**新增 / 变化**

- `lib/capture_viewer/`：`pcd_file_parser.dart`（Capture 解析器移植）、`viewer_settings.dart`（设置 + 调参常量 + 着色/图例）、`capture_scene_painter.dart`（自有单实例画笔，替代 stock `DiTreDi`，见 §4）、`capture_pcd_viewer.dart`（`CapturePcdViewerController` + `CapturePcdViewer` + 选区预览画笔）。
- **实时快照喂给**：页面内 2000 ms 定时器在回放进行中调用 `controller.captureViewerSnapshot(cacheDir/pointtrail_viewer_snapshot.pcd)` → `viewer.loadSnapshot(path)`；回放结束/停止后补一帧最终快照；无点 / 导入重置 / 切换引擎 / `onNewMap` 时清空查看器；失败静默重试；过期结果丢弃（详见 §3）。
- 新「显示设置」浮层（`lib/ui/viewer_settings_page.dart`）：点大小 1.0–5.0（默认 1.2）、着色方式（距离着色=Capture 默认 / 高度着色 / 单色）、背景（纯黑=Capture 默认 / 深蓝）、坐标轴开关、显示点数 2.5万/5万/10万/20万（默认 **2.5万**）、自由选区（开始选区/退出选区、清除选区）、旋转中心归零、恢复默认、数据概览（原始 / 显示 / 渲染点数、旋转中心、筛选状态）。
- 性能与内存（重要）：**不再使用 stock `DiTreDi`**，改为 `CapturePcdViewer` State 持有的一支 `CaptureScenePainter`；修复了实时刷新场景下的 OOM（详见 §4）。
- 调参（集中 `viewer_settings.dart`）：默认显示预算 50000 → **25000**；快照间隔 1500 → **2000 ms**；交互降采样上限 50000 → **25000**；坐标轴加长并绘制在点云之上（原先 4 m 上限 + 先画被云遮住，几乎不可见）。
- `pubspec.yaml`：`version: 0.14.0+23`；新增依赖 **`ditredi: ^1.0.3`（离线解析为 1.0.4）**、**`vector_math: ^2.2.0`**；其余仍只有 Flutter SDK + `flutter_lints`；`InstrumentSans.ttf` 保留。
- 仍需且保留：`autoPcap` 自动化钩子、`.pcap`/`.zz` 后缀处理（§2）、引擎选择/拒绝、速度滑条、停止/导出 PCD、SnackBar 浮在 dock 上方、启动/重试、生命周期、无障碍语义。

---

## 2. 输入格式：`.pcap` 与 `.zz`（未变）

- `.zz` 是**改了后缀的 classic PCAP**（不是压缩包；无需改名/解压）；`.pcap` 与 `.zz` 走同一条导入/解析路径，内容由原生 `PcapReader` 校验；当前仍把 `.zz` 当 classic PCAP 内容处理。
- 文件选择器（原生）：`ACTION_OPEN_DOCUMENT` + `*/*` 不过滤（`.zz` 无可靠 MIME；`.pcap` 常被报成 octet-stream），选中后原生校验后缀（大小写不敏感）；其他后缀返回错误 → Flutter 以 SnackBar 显示（例如「仅支持 .pcap 或 .zz 后缀的录包文件（.zz 为 PCAP 格式）」，以原生最终文案为准）；取消静默。
- `importPcapPath` / `autoPcap` 同样接受两种后缀；Dart 不做后缀过滤、原样透传；错误经 `BridgeException → lastActionError + messages → SnackBar`，不写 `status.error`、不弹 busy/导出流程。
- 界面文案：空闲卡「支持 .pcap 与 .zz 后缀 · Mid‑360 点云 + IMU」、主按钮「选择 PCAP / ZZ 文件」、dock「导入录包 / 更换录包」。`autoPcap` 示例：

```powershell
adb shell am start -n com.pointtrail.flutter/com.pointtrail.android.MainActivity `
  --es pcap_path /data/local/tmp/cap_short.zz --es rate 0.5 --es engine fastlio2
# .pcap 路径同样可用；需先 adb push 并 chmod 644
```

- 测试：bridge 透传 `.zz` / `.pcap` / `.PCAP`；controller 接受两种并展示原生后缀错误；widget 测试断言 PCAP/ZZ 文案与非法后缀 SnackBar。文件选择器/原生校验由 lead 在模拟器验证。

---

## 3. 算法 → 查看器：实时快照数据通路

**原生侧（lead 实现，本包不改 `android/`）**：`snapshotPcd(path)` 在桥的 io 线程把当前已配准点云写成 PCD（不触碰 busy / 导出 / SnackBar / status）；`bootstrap.cacheDir` / `filesDir` 与 `controller.cacheDir` 已提供；`onNewMap` 仍触发；`onMapTap` 不再触发（没有原生视图）；`status.map` 的 legend/counts 为空/零，`status.hasPoints` 仍有效。

**页面侧（`lib/ui/trail_home_page.dart`）**：`TrailHomePage` 创建或注入 `CapturePcdViewerController`，并用 `Timer.periodic(snapshotInterval)`（默认 `kViewerSnapshotInterval = 2000 ms`，`Duration.zero` 可关闭）驱动 `_onSnapshotTick()`：

| 状态 | 行为 |
|---|---|
| `status.active && hasPoints && !isBusy` | 每个 tick 依序 `await controller.captureViewerSnapshot(path)` →（成功且 epoch 未变）`await viewer.loadSnapshot(path)`。写入或解析失败：静默跳过，下一个 tick 重试；不弹 SnackBar、不置 `lastActionError`、不影响 busy/导出。 |
| `active` 且 `isBusy` | 跳过本 tick（下个 tick 再试）。 |
| `active` 的**新会话**（inactive → active） | 若查看器还有上一会话的数据先 `clear()`；新云的第一帧走 `loadSnapshot` 的「首次加载」→ 相机恢复 Capture 默认、pivot 归零、选区清空。 |
| `active → inactive` 且 `hasPoints`（回放结束 / 停止） | **补一帧最终快照**（`_finalSnapshotPending`）；失败则下个 tick 重试；成功后不再快照。 |
| 无点（空闲 / 导入重置 / 切换引擎后原生清空） | `viewer.clear()` 并重置 feeder 状态（清 epoch 使在途结果作废）；不弹任何提示。 |
| 有点但查看器为空（如启动时已有保存点云、停止早于首个 tick、之前快照失败） | 取一帧快照加载；之后（非活动）不再重复。 |
| `onNewMap` | 清空查看器 + 关闭浮层 + epoch++（在途快照结果被丢弃）；下一 tick 若仍有点/活动会重新取快照。 |
| 切换引擎成功（仅空闲允许） | `_onEngineChosen` 清空旧云并 epoch++；下一 tick 重新取快照。 |

- **快照路径**：`controller.cacheDir`（`bootstrap.cacheDir`）非空 → `<cacheDir>/pointtrail_viewer_snapshot.pcd`；为空 → `<Directory.systemTemp.path>/pointtrail_viewer_snapshot.pcd`。固定文件名，每次覆盖。
- **并发/过期保护**：`_snapshotInFlight` 防重入；`_cloudEpoch` 在 `onNewMap` / 清空 / 引擎切换时自增，快照返回后若 epoch 已变则不解析、不加载；`CapturePcdViewerController.loadSnapshot` 另有 `_loadSeq`，`clear()` / 更新的加载会让旧解析结果失效（`loadSnapshot` 返回 false，不报错、不覆盖新数据）。
- **静默语义**：`TrailController.captureViewerSnapshot(path)` 返回 `Future<bool>`，不经过 busy/错误流/导出；写入/解析失败只被 feeder 忽略并在下个 tick 重试。
- **快照内容 = 当前显示预算下的抽样**；`显示点数` 为抽样后数量（默认 2.5 万），`原始点数` 为原生写出的完整点数（模拟器最终实测 289,685 → 24,141 显示，stride 12）；导出 PCD 仍走原生 `exportPcd()`，始终是完整点云。
- 采样与解析在主 isolate（Capture 原实现）；`loadSnapshot` 期间保留旧云直到解析成功（不会闪空）；解析成功才一次性替换。

**模拟器实测（lead，0.14.0+23，最终修复后的构建）**：FAST-LIO2 `.pcap` 0.5× 回放期间约每 2 s 一次 `snapshotPcd`（23 次）、回放结束后停止并保留最终云（最终 289,685 点 / 774 匹配 / 38.5 ms / tracked / 0 dropped）；查看器距离着色、图例「距离着色 · 0.82 ~ 40.68 m」、高度着色「Z 高度 · -15.96 ~ 19.29 m」、单色 + 深蓝 + 关轴、坐标轴 + 琥珀旋转中心、单指旋转、适配复位、自由选区（「选区完成：显示 1902 / 24141 个点」→ 清除选区「已取消选中，恢复全量显示」）、导出 289,685 点完整 PCD 均实测正常；内存修复后 PSS ~275–286 MB、Unknown ~101–113 MB（修复前 Unknown 1.37 GB + OOM/ANR）。

---

## 4. 查看器移植与内存修复

### 4.1 从 Capture 移植了什么（`lib/capture_viewer/`）

- `pcd_file_parser.dart`：Capture 的 `PcdFileParser` 原样移植（注释标明来源）：ASCII / binary、`FIELDS/SIZE/TYPE/COUNT/POINTS/WIDTH/HEIGHT`、`x y z` + 可选 `rgb`/`rgba` 打包色、`maxPoints` 步长抽样（`ceil(source/maxPoints)`）、`sourcePointCount` 语义、`DATA binary_compressed` 不支持、错误文案（`PCD 文件不存在` / 为空 / 缺字段 / 缺 x y z / 暂不支持 DATA …`）。
- `capture_pcd_viewer.dart`（`CapturePcdViewerController` + `CapturePcdViewer`）：
  - Viewer 轴转换 `(x, z, -y)`（PCD z 竖直 → 视图 y 竖直，修正倒置）。
  - Capture 相机：`DiTreDiController(rotationX: -8, rotationY: 180, rotationZ: 0, minUserScale: 0.05, maxUserScale: 260)`、`modelScale/viewScale/userScale` 机制、投影矩阵（perspective `-0.001`）与屏幕投影/最近点拾取公式。
  - 三个轴（红 X / 绿 Y / 蓝 Z）+ 琥珀色旋转中心点；`showAxes` 关掉时 4 个都隐藏。
  - 距离着色：HSV 240°→0°（蓝→青→绿→黄→红）；距离图例色 `[蓝, 青, 绿, 黄, 红]` + `近 x m` / `远 x m`。
  - 高度着色：teal→orange（`#1FC7D9 → #FFA63B`）；单色：白 `#FFFFFF`。
  - 手势：单指旋转（`180/min(w,h)` 度/像素）；双指平移 + 缩放（`userScale = start*scale`、`translation += focal delta`）；双击拾取最近点作旋转中心（30 px 半径、最多采样 120k 点）；选区模式单指画闭环（橙色半透明预览 `ViewerSelectionOverlayPainter`、自动闭合、点在多边形内判定、`<3` 点/范围过小提示）。
  - 交互降采样：手势期间最多画 `kViewerInteractionPointLimit` 点，180 ms 后恢复完整显示集。
- `viewer_settings.dart`：`ViewerSettings{pointWidth, colorMode(distance/height/flat), background(black/deepBlue), showAxes, displayBudget}`、`kViewer*` 调参常量、`viewerDistanceColor` / `viewerHeightColor`、`viewerLegendFor(...)`（文案 + 渐变 + 近/远标签）、预算格式化（`2.5万` 等）、快照路径文件名常量。全部集中在此，便于模拟器上继续调参。
- `capture_scene_painter.dart`：**自有单实例画笔**（见 4.2）。

### 4.2 为什么不用 stock `DiTreDi` + 怎么修（关键）

- 现象（lead 模拟器）：回放结束后内存 Unknown 涨到 1.37 GB，PSS 1.75 GB → Flutter OOM 红屏 + ANR；Native Heap 仅 ~50 MB。
- 根因：ditredi 1.0.4 的 `DiTreDi`（StatelessWidget）每次 `build()` 都 `new CanvasModelPainter(...)`，而该 painter 构造函数里 `_controller.addListener(() { _isDirty = true; })`，**从不 remove**。实时页面每次状态轮询（350 ms）、快照加载、选区/设置变化都会重建 → 每个新 painter（47k 点约数 MB typed buffers）永久挂在相机 controller 上。Capture 原始用法每个文件只 build 一次，所以没暴露。
- 修复：
  - `CapturePcdViewer` 改为 Stateful，`initState` 创建**唯一** `CaptureScenePainter`（`debugScenePainterCreations` 应恒为 1），`CustomPaint(painter: _painter)` 包在 `RepaintBoundary` 里；宿主如何重建都不会新建 painter。
  - `CaptureScenePainter extends CustomPainter implements PaintViewPort`，移植 `CanvasModelPainter` 的投影矩阵、`figure.paint(...)` 循环与 `drawVertices(VertexMode.triangles, …, BlendMode.dst)` 平铺绘制路径（我们配置 `supportZIndex:false`，与 Capture 相同，不实现 z-index 排序路径）。**没有手动 `addListener`**：`super(repaint: Listenable.merge([controller.sceneRepaint, controller.camera]))`，由 `RenderCustomPaint` 在 attach/detach 时管理；卸载后监听器归零。
  - 缓冲区（`_vertices` `Float32List(vertexCount*2)`、`_colors` `Int32List`、`_zIndices` `Float32List(vertexCount/3)`）存在 painter 上跨 paint 复用；仅当顶点数变化（新快照/选区/交互降采样）才重新分配。`paint()` 才调用 `controller.buildFigures()`，并动态读 `sceneBounds` / `camera` 当前值，同时按 ditredi 规则更新 `modelScale = 1/maxSpread`、`viewScale = min(w,h)/2`（供拾取/选区投影使用）。
  - `controller.sceneRepaint`（独立 `ChangeNotifier`）只在影响场景的变化时触发：快照加载/清空、点大小、着色、坐标轴、拾取/归零 pivot、选区筛选应用/清除/重投影、交互降采样进入/退出。**框选路径移动**（`_startSelection/_updateSelection`）与**相机手势**不触发它：相机走自身 `Listenable` 重绘；框选时只有橙色预览画笔重绘，不再每移动一像素重画整片点云。
  - `CapturePcdViewer` 不再在 build 中构造 figures；build 仅做 `updateViewerSize`、选区预览与轻量状态判断。
  - 回归观测口：`captureScenePainterCreations`（顶层计数）、`CaptureScenePainter.paintCount/lastVertexCount`、`controller.debugListenerCount`（重写 add/removeListener 计数）。测试断言：大量轮询/快照/浮层/选区/设置切换后 painter 仍只有 1 个、listener 数不增长、卸载后归零。
- 调参（`viewer_settings.dart`，实测后最终值）：
  - `kViewerDefaultDisplayBudget = 25000`（默认 2.5万；选项仍 2.5万/5万/10万/20万）
  - `kViewerSnapshotInterval = Duration(milliseconds: 2000)`
  - `kViewerInteractionPointLimit = 25000`
  - `kViewerDefaultPointWidth = 1.2`（范围 1.0–5.0，步进 0.1）
  - `kViewerPickPointBudget = 120000`、`kViewerPickRadius = 30`
  - 实测内存：修复后 PSS ~275–286 MB、Unknown ~101–111 MB，无 OOM/ANR；选区流程内存稳定（lead 模拟器）。

### 4.3 与 Capture 原实现的**有意差异**（移植时请知悉）

1. **stock `DiTreDi` → 自有 `CaptureScenePainter`**：渲染数学/绘制顺序/颜色一致；目的与收益见 4.2。`DiTreDiController` / `DiTreDiConfig` / `Model3D` / `Point3D` / `Line3D` / `Group3D` / `TransformModifier3D` / `PaintViewPort` 仍来自 ditredi，只有 widget/painter 外壳自持。
2. **坐标轴可见性**：Capture `_axisLength = clamp(span*0.08, 0.5, 4.0)` 且先画轴后被云遮住；改为 `clamp(span*0.16, 1.5, 14.0)`，并把坐标轴 + 琥珀 pivot 放到 figure 列表最后（在云之上绘制）。`showAxes=false` 隐藏全部 4 个。
3. **实时刷新保留选区**：Capture 重新加载会清空选区；这里 live 更新保留相机/pivot，并把已应用的**选区多边形**针对新快照重新投影（`_reapplySelectionWithPredictedScale` 预测 `modelScale` 同步重算，失败则由 viewer post-frame `reapplySelectionIfNeeded` 重试），所以选区筛选在实时刷新后仍生效；`clear()`/新会话/`onNewMap` 才清空。
4. **旋转中心提示用 PCD 源坐标**：pivot 内部仍为 viewer 轴（`(x, z, -y)`），但 SnackBar 与数据概览显示回转后的源坐标 `(x, -z, y)`；原点为 `(0,0,0)`。双击未命中提示「未命中点，请双击更靠近点云区域的位置」同 Capture。
5. **选区/相机性能**：框选路径更新不重绘点云（见 4.2）；`setPointWidth` 松手才重建点宽（滑条本地预览），避免每个拖动帧重建 20 万点。
6. **颜色模式**：Capture 只有「距离着色 开/关（否则原色）」。本版按需求提供 距离着色（默认，Capture 的 HSV 距离色）/ 高度着色（teal→orange，Z 取 PCD 竖直轴即 viewer y）/ 单色（白）。解析器仍解析 PCD 的 `rgb/rgba`（`hasColorSource`），但当前没有「原始 RGB」显示模式；`dataType`、`含 RGB` 在数据概览中展示。
7. **无轨迹叠加 / 无截图/全屏 AppBar/FAB**：Capture 页面自带 Scaffold/AppBar/全屏 FAB/信息 ExpansionTile；本版移除 chrome，改为可嵌入的全屏 widget + 宿主 HUD/浮层；信息在「显示设置 → 数据概览」。不绘制轨迹（详见限制）。
8. **默认显示预算 2.5万**（Capture 解析默认 20万/页面未显式设上限）；大预算仍可在设置里选到 20万。
9. **选区筛选时**：`显示点数` 保持抽样总数，`渲染点数` = 当前实际渲染（选区子集 / 交互降采样后的数量）；数据概览另有「已筛选」徽标与「已筛选：显示 N / M 点」提示。
10. **首次加载** 相机复位为 Capture 初始（-8°, 180°, 0, 平移 0, userScale 1）；**适配**（右栏）会重置相机 + pivot 原点并静默（不弹 SnackBar），`旋转中心归零` 单独在设置里并提示；`恢复默认` 只重置查看器设置（1.2 / 距离 / 纯黑 / 坐标轴开 / 2.5万 / 选区关）并保持相机，预算变化时重载当前快照。

### 4.4 查看器 API（`CapturePcdViewerController`）

- 数据：`Future<bool> loadSnapshot(String path)`（首次加载复位相机/pivot/选区；后续保留；返回 false 时保留旧数据并设置 `lastError`）、`clear()`。
- 设置：`setPointWidth(double)`、`setColorMode(ViewerColorMode)`、`setBackground(ViewerBackground)`、`setShowAxes(bool)`、`Future<bool> setDisplayBudget(int)`（重载当前快照）、`Future<void> restoreDefaults()`。
- 视图/选区：`resetView()`（相机默认 + pivot 原点，静默）、`resetPivot()`、`toggleSelectionMode()`、`clearSelection()`、`reapplySelectionIfNeeded()`。
- 手势路由（viewer 调用）：`updateViewerSize(Size)`、`onScaleStart/Update/End`、`pickPivotAt(Offset local)`、`projectToScreen(vm.Vector3 viewerPoint)`。
- 只读：`settings`、`camera`、`viewerConfig`、`sceneBounds`、`hasData`、`sourcePointCount`、`displayPointCount`、`renderedPointCount`、`renderedPoints`、`selectedCount`、`hasSelection`、`isInteracting`、`selectionModeEnabled`、`isSelectingRegion`、`selectionPathPoints`、`isLoading`、`lastError`、`hasColorSource`、`dataType`、`minDistance/maxDistance`、`zMin/zMax`、`pivotViewer`、`pivotSource`、`legend`（`ViewerLegend?`）、`sceneRepaint`、`messages`、`debugMessages`（同步测试钩子）、`debugListenerCount`。
- `CapturePcdViewer({controller, onTap})`：不透明背景（`settings.background.color`）+ `CaptureScenePainter` + 选区预览；`onTap` 仅由宿主在浮层打开时传入（点地图空白关闭浮层，且此时禁用双击拾取以避免 Flutter double-tap 超时延迟关闭）；选区模式期间也禁用双击。`onDoubleTapDown` 调 `pickPivotAt`。

---

## 5. 简化后的界面（0.14）

整体结构同 0.13：`Stack`（底层全屏 `CapturePcdViewer`；安全区内 HUD / 地图区 / 底部区域；浮层打开时 HUD、dock、rail、空闲卡隐藏，浮层在页面内叠加，无路由/无模态遮罩/无 BottomSheet）。

- **HUD**：品牌标 + 「PointTrail」；状态徽标（不可点，`describeStatus`，无质量/诊断跳转）；引擎 chip 在手机端第二行右侧（左侧小字「SLAM 引擎」）/ 宽屏同一行；三列指标卡（注册点数 / 引擎匹配指标 / 单帧耗时；归档数据仍显示 有效位姿 / 最近有效 / 工程已打开）；导入进度 / 纯文本错误横幅（最多 3 行，无诊断按钮）。HUD 不再做浅色底板（查看器背景恒为深色）。
- **空闲**：居中导入卡（无插画/演示/雷达/工程）：标题「选择录包开始建图」、说明「支持 .pcap 与 .zz 后缀 · Mid‑360 点云 + IMU」、主按钮「选择 PCAP / ZZ 文件」→ `pickPcap()`、提示「可在右上角切换 SLAM 引擎」；横屏为紧凑横排版。空闲时查看器背景为纯黑（或用户所选的深蓝）。
- **底部 dock**（始终可见，深色玻璃，slim）：
  - 倍率：图标 + 「回放速度」+ Slider 0.10–10.00（步进 0.05）+ 当前值（如 `0.25×`）；拖动仅本地预览，松手 `setReplayRate`；值跟随 `controller.replayRate`（与 status prefs / replay 同步）；失败回退 + SnackBar。无快捷档。
  - 动作：「导入录包 / 更换录包」→ `pickPcap`（`!busy && !active && 不在导入中`；`sourceLoaded = active || hasPoints || sourceKind/sourceName 非空` 时显示「更换录包」）、「停止」→ `stop`（仅 active 时渲染，活动即始终可点）、「导出 PCD」→ `exportPcd`（`hasPoints && !busy`）。
  - 竖屏：速度行 + 一行三键（dense，Wrap 防溢出）；横屏：`[速度 …][按钮]` 单行。
- **活动**：dock 上方 `SessionStrip`（原生回放摘要 / 已处理帧）+ **查看器驱动的 `LegendCard`**（`legend.text`、`colors`、可选 `近/远` 标签；距离模式显示 Capture 的蓝→…→红渐变 + 近/远 m；高度模式 Z 高度 + teal→orange；单色 `单色 · #FFFFFF`）。`showLegend`/旧 native legend 已移除。
- **右侧浮动栏**：仅「适配」→ `viewer.resetView()`（相机复位 + pivot 原点；静默）与「显示」→ 显示设置浮层；竖屏纵向胶囊，横屏横向胶囊；无「复位」、无 FAB、无长按。
- **显示设置浮层**（`OverlayPanel` + `ViewerSettingsPanel`，标题「显示设置」，`overlay-back` / `overlay-close` / `overlay-panel` / `overlay-title`；滚动容器 `viewer-settings-scroll`）：
  - 点云显示：点大小滑条 `viewer-point-width-slider`（1.0–5.0，步进 0.1，松手生效，值标签 `1.2 px`）；着色方式 chips `viewer-color-distance/height/flat`（距离着色 / 高度着色 / 单色）；背景 chips `viewer-bg-black/deepBlue`（纯黑 / 深蓝，带色点）；坐标轴开关 `viewer-toggle-axes`。
  - 显示点数：chips `viewer-budget-25000/50000/100000/200000`（2.5万 / 5万 / 10万 / 20万），切换即重载当前快照（保留相机/pivot/选区）并更新计数。
  - 自由选区：按钮 `viewer-selection-toggle`（开始选区 / 退出选区；无点禁用）、`viewer-selection-clear`（仅 `hasSelection` 时出现）；`viewer-selection-summary` 显示「已筛选：显示 N / M 点」。
  - 视角与默认值：`viewer-reset-pivot`（旋转中心归零，SnackBar 提示）、`viewer-reset-defaults`（恢复默认）。
  - 数据概览：`viewer-info-source` / `viewer-info-display` / `viewer-info-render` / `viewer-info-pivot`（千分位；pivot 为源坐标 `(x, y, z)`；渲染行带「交互降采样 / 已筛选」小徽标）；`正在更新点云…` 当 `isLoading`；「由 Capture PCD 查看器渲染 · 显示为抽样，导出 PCD 仍为完整点云」；快照格式/是否含 RGB/「无轨迹叠加」。
  - 几何：竖屏底部卡片（左右 10、底 12、`maxHeight = min(66%h, max(240, h−24))`）；横屏右侧贴边（上下 8、右 10、宽 `clamp(47%w, 300, 380)`）。
- **SLAM 引擎浮层**：与 0.13 相同（4 引擎、当前徽标/对勾、空闲选择成功 → SnackBar + 自动关闭 + 页眉/指标更新；当前项重点击只关闭；活动会话拒绝并保留浮层；空列表提示）；版本/引擎列表来自原生 bootstrap。切换引擎成功（仅空闲）会清空查看器旧云，下一 tick 重新取快照。
- **浮层关闭**：返回箭头、关闭 X、点击未被遮挡的地图（viewer `onTap`）、`onNewMap`、系统返回（`PopScope` 仅在浮层打开时拦截）；引擎 chip 在 chooser 已打开时再点即关闭。
- **SnackBar**：无浮层时 `margin.bottom = 12 + 实测底部区域(摘要/图例 + dock) 高度 + 8`（位于 dock 上方；竖/横屏测试断言 clearance > 8 且 dock 仍可点）；浮层打开时底边距 20。注意：SnackBar 显示期间可能短暂盖住右侧浮动栏（3 s 自动消失）——测试中先等其消失再点 rail。
- **启动 / 错误 / 生命周期**：启动深色 splash 卡；bootstrap 失败重试卡（重试成功 → 空闲导入卡）；`resumed` 恢复轮询 / 暂停停止轮询；无原生服务的非 Android 平台只有启动/错误卡（不再有伪造的地图占位背景；`capture-viewer` 仅在 bootstrap 成功后出现）。
- **已移除旧标签/旧 Key**：`合成演示`、`连接雷达`、`工程与分段`、`质量记录`、`运行诊断`、`开源许可`、`数据与工具`、`停止处理`、`复位`、`map-fab` 等；旧原生设置键（`toggle-visible`、`toggle-invert`、`mode-1/2`、`palette-*`、`background-3`、`view-*`、`clip-apply`、`grid-z-apply` …）、`fake-map`、`tool-panel`、`AndroidView` 均不再存在（`expectNoRemovedLabels()` / `expectNoOldViewerKeys()`）。

**Key 速查**：`capture-viewer`、`capture-viewer-canvas`、`capture-scene`、`capture-viewer-selection-path`、`engine-chip`、`status-badge`、`metrics-card`、`error-banner`、`import-banner`、`idle-import-card`、`idle-pick`、`bottom-dock`、`dock-speed-slider`、`dock-speed-value`、`dock-pick`、`dock-stop`、`dock-export`、`rail-fit`、`rail-display`、`legend-card`、`legend-text`、`legend-gradient`、`legend-near-label`、`legend-far-label`、`session-strip`、`overlay-panel`、`overlay-title`、`overlay-back`、`overlay-close`、`engine-option-<id>`、`viewer-*`（见上）。

---

## 6. 代码结构

```
lib/
  main.dart / app.dart            PointTrailApp({bridge, controller, viewerController, pollInterval, snapshotInterval})
  theme.dart                      PtColors / PtRadii / PtText / buildPointTrailTheme（查看器为纯 Flutter 深色画布）
  capture_viewer/
    pcd_file_parser.dart          Capture PCD 解析器（原样移植 + 来源注释）
    viewer_settings.dart          ViewerSettings / enums / 调参常量 / 颜色与图例 / budget 格式化
    capture_scene_painter.dart    自有单实例 CustomPainter（ditredi CanvasModelPainter 投影+平铺绘制移植，buffer 复用）
    capture_pcd_viewer.dart       CapturePcdViewerController（加载/清空/相机/手势/选区/pivot/设置/消息）+ CapturePcdViewer(Stateful) + ViewerSelectionOverlayPainter
  models/                         与 0.13 相同（status / telemetry_data / status_label / engine / prefs / replay / segment / project / quality / discover / bootstrap(cacheDir, filesDir) / visual_settings …；VisualSettings 仍保留给桥/旧控制器 API）
  services/point_trail_bridge.dart  MethodChannel 桥（新增 snapshotPcd；契约见 docs/BRIDGE_CONTRACT.md）
  state/trail_controller.dart     轮询/动作/错误流/autoPcap/visual 自愈 + captureViewerSnapshot(path) 静默快照 + cacheDir
  util/                           formatters、validators、metrics、legend（仅 sessionStripText）
  ui/
    trail_home_page.dart          核心页：CapturePcdViewer + HUD + 空闲卡 + dock + rail + 两浮层 + 快照 feeder + SnackBar + splash/error
    viewer_settings_page.dart     新「显示设置」浮层内容（ViewerSettingsPanel）
    widgets/                      hud（HudHeader/EngineChip/StatusBadge/MetricsCard/ErrorBanner/ImportBanner/SideRail/LegendCard/SessionStrip）、idle_import_card、bottom_dock、speed_control、engine_chooser、overlay_panel、panel_widgets（PanelScrollBody/PanelSection/PanelNote/PtChoiceChip/PtSegmented/SwitchRow/SliderRow/PtTextField/PaletteSwatch）、pt_buttons、brand_mark
assets/fonts/InstrumentSans.ttf    拉丁字体；中文走系统回退（Noto Sans SC 等）
test/                            13 个测试套件 + support/（fake bridge / fake PCD parser / harness / ui_helpers）
```

- 已删除：`lib/ui/display_settings_page.dart`、`lib/ui/point_trail_map_view.dart`、`lib/ui/widgets/map_backdrop.dart`、`lib/util/color_ramps.dart`、`lib/util/legend.dart` 的旧图例函数；旧 `widget_display_settings_test.dart`；`test/widget_panels_test.dart`、`widget_projects_quality_test.dart`（0.13 已删）。
- 嵌入：`PointTrailApp()` 默认自建原生桥 + `TrailController` + 查看器（真实 `PcdFileParser`）；也可注入 `controller` / `viewerController`（及 `snapshotInterval`）；`TrailHomePage(controller, viewerController?, snapshotInterval)` 可单独嵌入已有 `MaterialApp`（需 `buildPointTrailTheme()`）。控制器中 0.13 保留的工程/质量/雷达等 API 仍在（UI 无入口）；旧的 `visual/setVisual/fit/focusMainCloud/resetCamera/setPreviewPaused` 等不再被新 UI 调用。

---

## 7. 验证

最终结果（Windows，Flutter 3.35.6 / Dart 3.9.2；最后一次代码/测试修改后运行）：

```powershell
flutter --no-version-check pub get --offline   # OK；新增 ditredi 1.0.4、vector_math 2.2.0（仅这两个第三方依赖）
dart format --output=none --set-exit-if-changed lib test   # 55 files, 0 changed
flutter --no-version-check analyze             # No issues found!
flutter --no-version-check test                # 260 tests, All tests passed! (~26 s)
```

**测试构成（`test/`）**

- `pcd_file_parser_test.dart` — 真实文件（临时目录）解析：ASCII x y z intensity、POINTS/WIDTH、WIDTH×HEIGHT、maxPoints 步长、空行/畸形行/CRLF、rgb 整数与浮点位、rgba alpha、binary F 行、binary 抽样、binary rgb、声明的 POINTS 超过字节数、缺文件/空文件/缺 DATA/缺 FIELDS/缺 xyz/不支持 DATA。
- `viewer_settings_test.dart` — 默认值（1.2 / 距离 / 纯黑 / 轴开 / 2.5万 / 2000 ms / 25k 交互上限）、copyWith & 0.1 步进/预算吸附、枚举标签、距离 HSV 240→0、高度 teal→orange、三种图例文案/渐变/近远标签/相等性。
- `capture_viewer_controller_test.dart` — 空状态与 Capture 相机默认；首次加载（默认 2.5万、计数/统计/图例、axes+pivot+cloud figures、轴色/琥珀 pivot、距离色、轴转换）；live 保留相机 / clear 后首次复位；clear 使在途加载失效；解析失败保留旧数据 + lastError；空路径/空快照；点大小就地重建（不重解析、不动相机）；三种着色/图例；背景/坐标轴；显示预算（吸附、重载、保留相机、失败保留旧数据、加载前设定）；restoreDefaults（默认、选区关、宽度、相机保留、2.5万重载、消息）；resetView 静默/resetPivot 消息；选区模式开关/清除的消息与状态。
- `capture_viewer_widget_test.dart`（7）— 单实例 `CaptureScenePainter` 渲染（背景、顶点数 12×6+轴/琥珀 24、axes 开关、高度/单色/点宽、颜色与控制器一致）；单指拖动 → 相机变化 + 同一 painter 直接重绘（paintCount 增加）+ 180 ms 后退出交互；双指平移/缩放；pivot 拾取（`pickPivotAt` 投影坐标 → viewer/source 坐标、消息、resetPivot、未命中提示、resetView）；自由选区（单指画框 → 过滤、橙色预览、消息、清除恢复、live 快照保留筛选并重投影）；`onTap`；**内存回归**（40 轮设置/选区/pivot/视图重建后 painter 仍 1、listener 数不变、paintCount 增长；卸载后 listener 归零）。
- `widget_viewer_settings_test.dart`（6）— 新「显示设置」：非模态、点地图空白/返回/系统返回/onNewMap 关闭、旧键不存在；点大小滑条（拖动生效、0.1 步进、就地重建、无重解析）、高度/深蓝/关轴、关闭后 HUD 图例/背景/顶点数、重开持久化、切单色；预算 2.5万默认（30k 源 → 15k 显示）、切 5万/10万/20万（重载、计数、相机保留、选中态）；选区控件（开始选区消息、标签切换、画框后重开显示清除/摘要/渲染点数、清除恢复）；旋转中心归零、恢复默认（设置全默认、2.5万重载、相机保留、SnackBar、HUD 图例恢复）；横屏右侧贴边 + 左侧点地图关闭。
- `widget_test.dart`（27）— 空闲 dock（导入/禁用导出/无停止）、导入进度横幅与禁用、轮询错误横幅恢复、非法后缀 SnackBar 在 dock 上方；活动 dock（更换禁用、导出/停止成功 + SnackBar 上方 + dock 仍可点、导出失败、停止后状态切换）、横屏 SnackBar；引擎 chooser（空闲选择/关闭/页眉/重选当前不调用；活动拒绝并保持；返回/点地图/系统返回/onNewMap 清查看器）；速度滑条（预览→松手提交；1.50× 跟随 status；失败回退）；适配 = viewer.resetView（相机+pivot、静默、不调用旧 fit/focus/resetCamera、无「复位」）；**feeder**：写入失败静默重试、解析失败静默重试、cacheDir 为空回退 systemTemp、onNewMap 后在途过期结果丢弃+下 tick 重载、无点清空并停止快照 → 新会话恢复、切换引擎清空旧云 + 下 tick 重载、浮层打开时继续快照且数据概览更新；bootstrap 失败重试、autoPcap `.zz` 顺序 / `.pcap` 失败 SnackBar、生命周期暂停恢复；整页内存回归（多轮轮询/快照/浮层/选区/设置后 painter 仍 1、viewer listener 数不变）。
- `app_smoke_test.dart`（8）— 空闲页全部关键元素与无旧标签/旧 key、`capture-viewer`/`capture-scene`（非 AndroidView/fake-map）；主按钮 pickPcap/取消静默；非法后缀 SnackBar；引擎浮层；新显示设置（新控件、旧键不存在、滚动到数据概览、返回关闭）；**活动回放端到端**：2 s 后首次 `snapshotPcd('/fake/cache/pointtrail_viewer_snapshot.pcd')` → 解析（maxPoints 25000, pointWidth 1.2）→ 查看器 12 点 → HUD 图例 `距离着色 · 1.41 ~ 12.82 m` + 近/远标签 + 渐变色 + 摘要 + 指标；第二 tick 同路径；停止后恰好一帧最终快照后不再快照；点存在但查看器空时一次性快照；默认节奏 2000 ms。
- `layout_sweep_test.dart`（10）— 360×800 与 800×360 ×（空闲 + 两浮层；活动+图例+摘要+两浮层；长错误横幅+图例；1.3× 字号空闲+两浮层；1.3× 字号活动+两浮层），滚动到底/回顶，无溢出，旧标签/旧 key 不存在，painter 只 1 个。
- `hud_format_test.dart`（25）— 数值/倍率/时间格式、指标卡（实时/归档/空闲/自定义 matchLabel）、session strip、IPv4/标签等；旧 native legend/flatColor 用例随旧图例移除。
- `visual_settings_test.dart`（16）— 旧 27 键模型默认/往返/copyWith/标签；颜色渐变用例随 `util/color_ramps.dart` 移除。
- `status_label_test.dart`、`bridge_test.dart`、`controller_test.dart` — 状态标签全优先级；桥方法/参数（含 `snapshotPcd`、`bootstrap.cacheDir/filesDir`）；控制器（含 `captureViewerSnapshot` 静默行为、cacheDir、autoPcap、visual 自愈等）。后两者 + `test/support/fake_point_trail_bridge.dart` 由 lead 同步更新并跑通。
- `support/`：`fake_point_trail_bridge.dart`（+ `snapshotPcd`、`onSnapshot`、`defaultBootstrap(cacheDir/filesDir)`）、`fake_pcd_parser.dart`（内存视图，镜像步长抽样；widget 测试不碰真实文件/异步 IO）、`test_harness.dart`（真实 app + 注入 controller/viewer/parser，`snapshotInterval` 可调，清理所有定时器）、`ui_helpers.dart`（key/SnackBar clearance/图例渐变/画框选区/旧标签与旧 key 断言）。

**模拟器验证（lead，0.14.0+23 模拟器 API 36.1 x86_64）**：页面启动；`.pcap` 0.5× FAST-LIO2 回放期间每 ~2 s `snapshotPcd`、查看器实时渲染（距离着色、图例、摘要、指标）；回放结束停止快照并保留最终云；显示浮层全部控件、高度着色、单色 + 深蓝 + 关轴、恢复默认；坐标轴 + 琥珀 pivot 可见；单指旋转；适配复位；选区开始/画框/结果（1902/24141）/清除；导出 289,685 点完整 PCD；内存修复后 PSS ~275–286 MB、Unknown ~101–113 MB、选区期间 ~108 MB、无 lowmemorykiller/OOM/ANR。真实 `snapshotPcd` 写文件已由该次 `.pcap` 回放（23 次调用）实证；`.zz` 输入与 SAF 文件选择器在 0.13 实测通过，本轮只改了显示/快照路径、**未在 0.14 重跑 `.zz` 与选择器**（桥/控制器/后缀逻辑未改）。

**未验证 / 说明**

- 本包 260 项均为 Dart 单元/Widget 测试（Fake bridge + 内存 `FakePcdParser` + 真实 `CapturePcdViewer`/painter 渲染小点云；无真实 PCD 大文件/真实原生视图）。真实 `.pcap/.zz` 选择器、原生 `snapshotPcd` 写文件、真实 25k+ 点性能、双指手势、**双击拾取 pivot 的真实手势**（Flutter 测试中真实 double-tap 识别器曾导致测试死锁；已改为：widget 测试直接调用 `pickPivotAt(投影坐标)` 验证几何/消息/复位，`onDoubleTapDown → pickPivotAt` 为一行接线，lead 模拟器可复核双击）——以模拟器实测为准。
- 模拟器为 SwiftShader 软件渲染；真机 GPU 性能未测。默认 2.5万 点是基于实测内存/响应选择的；如真机可承受可调回 5万（`kViewerDefaultDisplayBudget` / `ViewerSettings.defaults`）。
- **无轨迹/位姿叠加**：查看器只显示算法当前配准点云快照；不画轨迹、不回放分段、不显示 IMU/位姿。要轨迹叠加需额外数据通路（原生轨迹 → Flutter），不在本版范围。
- 多帧实时刷新是「整帧替换」而非增量合并：每个快照是原生 `snapshotPcd` 写出的当前完整配准云；解析/加载期间保留上一帧。没有点云累积去重/历史融合。
- 查看器快照为**抽样显示**（默认最多 25k/50k/100k/200k）；导出 PCD 仍完整；快照文件固定覆盖写 `pointtrail_viewer_snapshot.pcd`，不保留历史。
- 颜色仅 距离 / 高度 / 单色 三种；PCD 自带 RGB 被解析但不提供原色显示；高度轴为 PCD z（源）即 viewer y，Z 范围取当前显示集的极值。
- 选区基于屏幕空间多边形，在实时刷新时按当前投影重投影；若刷新间相机旋转较大，重投影结果会随新视角变化（Capture 行为是重载即清空选区；本版为保留筛选而采用重投影）。清除后恢复全量显示。
- 旧原生 `VisualSettings` 的 27 键设置、浅色背景、native legend、`fit/focusMainCloud/resetCamera` 不再有 UI；相应模型/控制器方法仍在但新 UI 不调用。`docs/` 其余文档由 lead 维护（0.14 README/代码为准）。
- 文本缩放验证 1.3×；基准 360×800 / 800×360；pad/平板/横屏大屏未另测。
- 非 Android 平台：仅有启动/错误卡（无原生服务/快照），不会显示伪造点云或占位地图；`capture-viewer` 仅在 bootstrap 成功后渲染（空黑画布直到首个快照）。
- `captureScenePainterCreations` / `paintCount` / `debugListenerCount` / `debugMessages` 为测试/诊断用公开钩子，不影响生产路径。
