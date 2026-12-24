> **0.15.0 状态（2026-12-24）**：Capture 采集 + PointTrail SLAM 的实时融合版已在本地分支 `feature/live-capture-fusion` 完成（实时建图→共享 PCD 查看器→`L_<时间戳>_H.pcd`，或保存 `.zz`；四 Tab + 文件管理 + 注册码）。当前架构、实测与限制以 **[`FUSION_ARCHITECTURE.md`](FUSION_ARCHITECTURE.md)** 与 `README.md` 为准；本文是 0.14 及更早的历史记录。**0.15 未推送**（推送须用户同意），`origin/main` 仍为 0.14 初始导入。

# 0.14.0 · Capture PCD 查看器融合（算法 → 显示）

> 本版回应用户第 3 轮要求：读取 `G:\NewCapture\Capture_github`，比较「Capture 的 PCD 查看器」与 PointTrail 当前原生 `CloudView`，**改用 Capture 的 PCD 查看器**，并先把 SLAM 算法与这块显示融合起来；**暂不**把全部功能搬进 Capture。
>
> 选型分析见 [`VIEWER_COMPARISON.md`](VIEWER_COMPARISON.md)。本文件记录实现、实测与交付。
>
> 版本：**0.14.0+23**（Android debug APK） · 日期：2026-12-23 · 上一版：0.13.0+22（简化核心页、PCAP/ZZ 导入）

## 1. 一句话结论

**采用 Capture 主应用里的 PCD 查看器**（`Capture_github\WithoutRealtime\Mid360_Pcap_Capture\lib\pages\pcd_viewer_page.dart` + `lib\services\pcd_file_parser.dart`，`ditredi` 渲染）作为 0.14 的显示层；把它的渲染、距离着色、色带、双击旋转中心、闭环选区、数据概览移植进 PointTrail-Flutter，去掉原来的 AndroidView/原生 `CloudView` 主显示。算法保持原样（C++ SLAM/JNI），通过新增的**静默 PCD 快照**把已注册点云交给 Capture 的解析器/查看器显示：回放中约每 **2 s** 刷新一次，默认显示 **2.5 万**抽样点（可选 2.5/5/10/20 万），**导出 PCD 仍是完整点云**。

在模拟器上跑通：`.pcap` 0.5× FAST‑LIO2 → 289,685 点 / 774 匹配 / 38.5 ms / tracked / 0 dropped；Capture 查看器实时、距离着色、高度/单色/背景/坐标轴、选区 1,902/24,141、清除选区、旋转、适配、导出 289,685 点全部实测通过；内存稳定在 PSS ~275–286 MB（修复前因 ditredi 泄漏涨到 PSS 1.75 GB 并 OOM，详见 §6）。

## 2. 读取了 Capture 的什么

只读检查（未修改 `Capture_github/**`）：

- `Capture_github\WithoutRealtime\Mid360_Pcap_Capture\lib\pages\pcd_viewer_page.dart`（1,117 行）— **Capture 主应用集成的 PCD 查看器**（`PcdViewerPage`；PCD 中心点击文件后进入）。
- `...\lib\services\pcd_file_parser.dart`（477 行）— ASCII/binary PCD 解析（x y z + rgb/rgba，`maxPoints` 均匀抽样）。
- `...\lib\pages\pcd_center_page.dart`、`main.dart`、`pubspec.yaml`、`pubspec.lock` — 确认入口、依赖（`ditredi ^1.0.3` → 锁 1.0.4、`vector_math ^2.2.0`）。
- `...\PCD_viewer\PointCloudDataViewer_flutter-main\`（旧独立示例）— 仅作对照：早期 ditredi 示例（网格、点大小、背景取色、多 PCD 播放、自定义 painter），Capture 主应用未引用它，故不采用整套旧框架；其「单实例 painter」思路与本次内存修复一致。
- `...\downloads\*.pcd` — 确认 Capture 产出的 PCD 也是 `x y z intensity` binary，与我们的 `savePcd` 同构。

## 3. 为什么改用 Capture 的查看器（对比摘要）

| | **Capture PCD 查看器（0.14 采用）** | 原原生 CloudView（0.13 使用） |
|---|---|---|
| 技术 | 纯 Flutter/Dart + `ditredi` 1.0.4（Canvas `drawVertices`，CPU 投影） | Android GLES3 `GLSurfaceView` + JNI + AndroidView |
| 与 Capture 融合 | 同一套 Dart 查看器/依赖/数据格式，后续可原样并入 | 需把原生视图、GL、JNI 再嵌进 Capture；与 Capture 的 Flutter PCD 查看器是两套体系 |
| 数据输入 | 静态 PCD 文件；本版用「算法 → 周期 PCD 快照」近似实时 | 原生 `PreviewFrame` 逐帧增量 |
| 规模实测 | 本次 2.5 万显示点（Capture 原默认上限 20 万、交互 5 万；纯 CPU 绘制，开销高） | 29 万点流畅；890 万点可显示；模拟器 1,189 万点触发 SwiftShader 宿主崩溃 |
| 显示能力 | 距离着色 + 色带（默认）、高度/单色（本版扩展）、点大小、背景、坐标轴、闭环选区、旋转中心、数据概览 | 27 键原生显示设置、轨迹、高度裁剪、正交、反射强度着色、5M 预算等 |
| 用户意愿 | **明确要求使用** | — |
| 结论 | **作为 0.14 主显示** | 代码/桥保留但 UI 不再使用；后续可作可选高精度视图 |

完整对比、Capture 源码要点与旧查看器差异见 [`VIEWER_COMPARISON.md`](VIEWER_COMPARISON.md)。

## 4. 融合架构（算法 → Capture 查看器）

```
.pcap/.zz → PcapReplay → 原生 SLAM 引擎（FAST-LIO2 等，未改动）
   → PreviewFrame：完整已注册点云（x,y,z,intensity）
        │
        │ 每 ~2 s（回放中）/ 回放结束补最终快照
        ▼
TrailHomePage 快照 feeder
   ├─ controller.captureViewerSnapshot(cacheDir/pointtrail_viewer_snapshot.pcd)
   │      → bridge.snapshotPcd(path) → SlamSession.save(path)（原生线程安全地写不可变预览快照）
   │      → 返回 {ok, path, bytes}；静默：不碰 busy/status/messages/lastActionError，不走 SAF
   └─ viewer.loadSnapshot(path)
          → Capture 的 PcdFileParser（按显示预算 maxPoints 均匀抽样）
          → Point3D（PCD 坐标 (x,y,z) → 查看器 (x,z,-y)）
          → CaptureScenePainter（单实例；ditredi 投影/轴/点，drawVertices）
          → 距离/高度/单色着色 → HUD 图例 + 数据概览 + 选区/旋转中心
```

要点：

- **不改原生 SLAM/JNI**：`snapshotPcd` 直接调用已有 `SlamSession.save` → `PreviewFrame::savePcd`（对 `shared_ptr<const PreviewFrame>` 写 PCD，回放中调用安全）。回放中每 ~2 s 一次（`kViewerSnapshotInterval = 2000 ms`）；回放结束补一次最终快照，之后停止；新地图/引擎切换/清空会清查看器；快照失败静默重试。
- **PCD 快照**是我们导出的标准格式：`FIELDS x y z intensity / SIZE 4 4 4 4 / TYPE F F F F / DATA binary`；Capture 的解析器可直接读（本次 PCD 快照与导出 PCD 同源）。
- **显示抽样 ≠ 导出**：查看器只取 `maxPoints`（默认 25,000）均匀抽样；导出仍调用原 `savePcd`，写完整点云。本次实测：显示 24,141 点，导出 PCD 289,685 点（4,635,119 B）。
- **采样/节奏**集中在 `lib/capture_viewer/viewer_settings.dart`：`kViewerDefaultDisplayBudget=25000`、`kViewerDisplayBudgetOptions=[25000,50000,100000,200000]`、`kViewerInteractionPointLimit=25000`、`kViewerSnapshotInterval=2000ms`、`kViewerPickPointBudget=120000`、`kViewerPickRadius=30`、默认点宽 1.2（Capture 原值）。
- **桥新增**：`snapshotPcd`（`{path}` → `{ok,path,bytes}`，静默、无 busy/SAF）与 `bootstrap.cacheDir/filesDir`。见 [`BRIDGE_CONTRACT.md`](BRIDGE_CONTRACT.md) 顶部 0.14.0 变更。
- **控制器新增**：`TrailController.cacheDir`（来自 bootstrap）、`TrailController.captureViewerSnapshot(path)`（静默、失败返回 false、不发消息/不置 lastActionError/busy）。

## 5. 代码与界面改动

### 5.1 新文件（`lib/capture_viewer/`）

| 文件 | 来源 / 作用 |
|---|---|
| `pcd_file_parser.dart` | 移植 Capture `lib/services/pcd_file_parser.dart`：ASCII/binary、x/y/z(+rgb/rgba)、`maxPoints` 抽样；供快照解析 |
| `capture_pcd_viewer.dart` | 移植并改造 Capture `pcd_viewer_page.dart` 的核心：`CapturePcdViewerController` + `CapturePcdViewer` 嵌入组件；去掉 Scaffold/AppBar/全屏 FAB；保留轴换算、距离着色、手势、双击旋转中心、闭环选区、渲染计数、状态流；新增高度/单色着色、背景、坐标轴开关、点宽、显示预算、`loadSnapshot/clear/resetView/resetPivot/toggleSelectionMode/clearSelection`、`sceneRepaint`、`messages`、测试 hooks |
| `capture_scene_painter.dart` | **内存修复关键**：把 ditredi 1.0.4 `CanvasModelPainter` 的投影/绘制逻辑改成单实例 `CaptureScenePainter`（`CustomPainter` + `PaintViewPort`）；由 `CapturePcdViewer` State 持有一个实例，`super(repaint: Listenable.merge([sceneRepaint, camera]))`，无手动 `addListener`；复用顶点/颜色/z 缓冲，只在顶点数变化时重分配；只实现本查看器用到的 flat（`supportZIndex:false`）路径 |
| `viewer_settings.dart` | `ViewerSettings`（点宽/着色/背景/坐标轴/预算）、枚举、色带常量、距离/高度/单色换算、图例片段生成、上述调参常量 |

### 5.2 宿主与 UI

- `lib/ui/trail_home_page.dart`：地图层由 `PointTrailMapView(AndroidView)` 换成全屏 `CapturePcdViewer`；新增快照 feeder（2 s 定时 + 状态驱动；回放结束最终快照；`onNewMap`/无点/切换引擎时清空；`onTap` 关闭浮层）；右栏 **适配**（`resetView` + 旋转中心归零）+ **显示**（新显示设置）；保留 HUD 指标、空闲导入卡、状态/错误 SnackBar、底栏（速度、导入/更换、停止、导出 PCD）、引擎选择、`PopScope`、autoPcap。
- `lib/ui/viewer_settings_page.dart`（替代原 `display_settings_page.dart`，后者删除）：非模态显示设置浮层：
  - 点大小 1.0–5.0（默认 1.2）
  - 着色方式：距离着色（Capture 默认，蓝→青→绿→黄→红）/ 高度着色（Z，青→橙）/ 单色（#FFFFFF）
  - 背景：纯黑（Capture 默认）/ 深蓝
  - 坐标轴开关（X 红/Y 绿/Z 蓝 + 琥珀旋转中心）
  - 显示点数：2.5 万（默认）/ 5 万 / 10 万 / 20 万
  - 自由选区：开始/退出选区、清除选区、已筛选提示；说明
  - 旋转中心归零、恢复默认
  - 数据概览：原始点数 / 显示点数 / 渲染点数 / 旋转中心；「由 Capture PCD 查看器渲染 · 显示为抽样，导出 PCD 仍为完整点云」「快照格式 binary · 无轨迹叠加」
- `lib/ui/widgets/hud.dart`、`idle_import_card.dart`：图例改为查看器驱动（距离/高度/单色片段）；移除旧的原生 `VisualSettings` 图例与浅色背景自适应（Capture 查看器画布默认纯黑，背景选项均深色）。
- 旧 `point_trail_map_view.dart`、`display_settings_page.dart` 已从 UI 移除（Android 侧 `CloudView`/`PointTrailViewFactory` 代码与桥方法保留，但 UI 不再创建/调用 `visual/setVisual/resetVisual/fit/focusMainCloud/setPreviewPaused`）。
- 原 0.13 的简化保持：单页、无工程/质量/诊断/许可等页面；PCAP/ZZ 后缀校验、引擎、速度、导出、autoPcap 均沿用。

### 5.3 桥 / 模型 / 版本

- `android/.../PointTrailBridge.java`：`bootstrap` 增加 `cacheDir`、`filesDir`；新增 `snapshotPcd`（io 线程直接 `SlamSession.save`，返回 `{ok,path,bytes}`，失败只返回 `{ok:false,error}`）。
- `lib/services/point_trail_bridge.dart`：`snapshotPcd`；`lib/models/bootstrap.dart`：`cacheDir/filesDir`；`lib/state/trail_controller.dart`：`cacheDir`、`captureViewerSnapshot`。
- `pubspec.yaml`：`version: 0.14.0+23`；新增 `ditredi: ^1.0.3`（离线缓存解析 1.0.4）+ `vector_math: ^2.2.0`（仅这两个包）。
- `android/app/build.gradle.kts`：versionCode 23 / versionName 0.14.0。

## 6. 关键故障与修复：ditredi 泄漏 → OOM（必须记录）

第一次 0.14 构建在模拟器上跑通实时显示，但几分钟内 `Unknown` 内存涨到 **1.37 GB**（PSS 1.75 GB，Native Heap 仅 50 MB），lowmemorykiller 连杀系统/桌面进程，切到「自由选区」时 Flutter 红屏 **Out of Memory** + **ANR**（证据：`docs/evidence/0.14/diagnostics-OOM-before-painter-fix.png`、`diagnostics-systemui-anr-before-fix.png`、`memory.txt`）。

根因（读 ditredi 1.0.4 源码确认）：`DiTreDi` 是 StatelessWidget，每次 build 都 new `CanvasModelPainter`；其构造器除了 `super(repaint: controller)` 还**手动 `controller.addListener(...)` 且从不移除**。宿主每次重建（状态轮询约 350 ms、快照、浮层、选区、手势）都生成新 painter，旧 painter 与其 ~4 MB 顶点/颜色缓冲被相机控制器永久持有。Capture 自己每个文件只建一次 `DiTreDi` 所以无感；我们的实时宿主不能这样用。

修复：不再用 stock `DiTreDi`；`CapturePcdViewer` State 持有一个 `CaptureScenePainter`（无手动 listener，RenderCustomPaint 管理合并 repaint），缓冲复用；`sceneRepaint` 只在场景数据/设置/选区/交互状态变化时触发；相机手势由 camera 自身 repaint；选区绘制只重绘小 overlay；宿主轮询重建不再触碰 painter。回归钩子：`captureScenePainterCreations`（测试断言一次构建只 1 个 painter）、`debugListenerCount`、`paintCount`。

修复后实测：回放中 PSS ~285 MB / Unknown ~111 MB；回放结束 ~276 MB / ~106 MB；选区、设置、导出后仍在 ~108–113 MB 波动，无 OOM/ANR/杀进程；详见 `docs/evidence/0.14/memory.txt`。

同时调参：显示预算默认 5 万→**2.5 万**、交互降采样 5 万→2.5 万、快照 1.5 s→**2 s**；轴长改为 `clamp(span*0.16, 1.5, 14)` 且轴/琥珀点最后绘制（否则 40 m 点云上轴只有几像素、看不清）——这是与 Capture 原公式的**有意偏差**，其余（轴颜色、距离 HSV 240→0、色带、选区几何、点宽默认 1.2、黑底）保持 Capture 逻辑。

## 7. 实测记录（Android 模拟器）

环境：AVD `Medium_Phone_API_36.1`（x86_64 / API 36.1 / 1080×2400 / 3 GB / SwiftShader 软件 GL / Impeller OpenGLES）；debug APK 0.14.0+23；素材 `/data/local/tmp/cap_short.pcap`（22.85 s，68.3 MB）；`adb shell am start ... --es pcap_path … --es rate 0.5 --es engine fastlio2`。

### 7.1 静态验证（最终构建）

- `flutter analyze`：见 §8（最终结果）。
- `dart format --set-exit-if-changed lib test`：见 §8。
- `flutter test`：见 §8。

### 7.2 算法 + 查看器（`.pcap` 0.5× FAST‑LIO2）

- 自动导入、回放；HUD 实时更新；**查看器实时刷新**（`snapshotPcd` 日志：14:44:10.6 → 14:44:54.6 共 23 次，约每 2 s；开头 2 条为 replay 日志，末尾 1 条为导出；快照在回放结束后停止，另有最终快照）。
- 终态（`segment.json`）：`state=complete, endReason=pcap_eof, processed=228, totalPoints=289685, matches=774, milliseconds=38.54, inputDropped=0, tracked=true, previewDropped=0`；HUD 显示 `289,685 / 774 / 38.5 ms`、状态「分段已保存」；无警告。
- 查看器终态：距离着色蓝→红点云、坐标轴（红/绿/蓝）与琥珀旋转中心可见、图例「距离着色 · 0.82 ~ 40.68 m」+ 渐变条；数据概览 原始点数 289,685 / 显示 24,141（25,000 上限均匀抽样：stride ceil(289685/25000)=12）。
- 截图：`docs/evidence/0.14/01-idle-capture-viewer.png`、`02-live-distance-62k.png`（回放中 62,823 点）、`03-complete-distance-289k.png`、`04-display-settings.png`。
- **最终 APK（发布包）复跑**：同一 0.14.0+23 安装包再次 autoPcap `.pcap` 0.5× FAST‑LIO2 → 284,800 点 / 752 匹配 / 45.6 ms / 228 scans / 0 dropped / tracked / `pcap_eof`（`segment-final-apk.json`）；`snapshotPcd` 每 ~2 s 一直持续到回放结束并补最终快照；内存 `Unknown` 回放中 128 MB → 回放结束 111 MB → 双击+适配后 108 MB（`memory.txt`）；截图 `16-final-apk-smoke.png`。与上一轮 289,685/774/38.5 的差异来自模拟器调度（帧/耗时随主机负载波动，0 dropped；两次均 tracked、complete）。

### 7.3 查看器功能

| 功能 | 操作 / 结果 | 证据 |
|---|---|---|
| 距离着色（默认） | 默认即 Capture 距离色 + 图例，蓝/青/绿/黄/红分布 | 02、03 |
| 高度着色 | 显示设置切「高度着色」→ 云变青→橙、图例「Z 高度 · … m」渐变条 | `05-height-coloring.png` |
| 单色 + 深蓝背景 + 关闭坐标轴 | 切单色/深蓝/关轴 → 白色点云、深蓝底、无轴；图例「单色 · #FFFFFF」实心白条 | `06-flat-deepblue-noaxes.png` |
| 恢复默认 | 切回距离/纯黑/开轴 → 与默认一致 | `07-distance-restored.png` |
| 单指旋转 | 地图区拖动 → 点云/轴旋转（同 painter 重绘；测试覆盖 180 ms 交互恢复） | `11-rotate-gesture.png` |
| 适配（重置相机 + 旋转中心） | 点右栏「适配」→ 回到初始视角/枢轴原点 | `12-fit-reset-view.png` |
| 点击地图关闭浮层 | 打开显示设置 → 点地图空白 → 浮层关闭（不误触） | 操作实测（emulator） |
| 双指平移/缩放 | 手势逻辑移植并由 widget 测试覆盖（`two-finger gesture pans and zooms`）；adb CLI 无法可靠模拟双指，**模拟器未手工验证双指** | 测试；真机/手工待验 |
| 双击设旋转中心 | **最终 APK 实测**：云完成后连续两次 `adb shell input tap 580 1230`（两次独立 adb 调用，宿主间隔 221 ms）→ uiautomator 抓到 SnackBar「旋转中心: (-5.41, 0.31, -3.67)」，点云围绕新枢轴重新居中/缩放；随后「适配」恢复。一次 shell 内连跑两条 `input tap` 间隔太长（>300 ms）不算双击。`onDoubleTapDown → pickPivotAt` 逻辑另有 controller/widget 测试 | `14-doubletap-pivot.png`、`doubletap-pivot.txt`、`15-pivot-reset-fit.png` |
| 自由选区 | 开启选区 → 单指画闭环（adb `input motionevent DOWN/MOVE…/UP`）→ SnackBar「选区完成：显示 1902 / 24141 个点」，仅显示选区点；数据概览 显示 24,141 / 渲染 1,902 | `08-selection-mode-armed.png`、`09-selection-result-1902.png` |
| 清除选区 | 显示设置 → 清除选区 → SnackBar「已取消选中，恢复全量显示」，全部点恢复 | `10-selection-cleared.png` |
| 导出 PCD | 停止后「导出 PCD」→ SAF 保存 → `/sdcard/Download/pointtrail-1798037464940.pcd`：**4,635,119 B**，header `POINTS 289685`，payload 4,634,960 B = 289,685×16，SHA‑256 `F3E5BBDCB6859F59CF99B90895D3083563F43D36D3414103BAB0539FAD3C5173`；证明显式「显示抽样 24,141，不改变导出完整 289,685」 | `13-export-full-pcd.png`、`exported-289685-points.pcd` |
| 内存 | 修复后 PSS ~275–286 MB / Unknown 101–113 MB 稳定；修复前 Unknown 1.37 GB → OOM | `memory.txt`、诊断图 |

### 7.4 兼容/回归

- `.pcap` 导入 + autoPcap + 导出：本轮重跑通过（见上）。
- 引擎、速度、停止、更换录包：沿用 0.13，本轮 UI 未改（底部 dock、引擎浮层）；未逐项重测（测试覆盖）；对 `.pcap` 的 0.5× 回放与停止/完成流程已走过。
- `.zz`：后缀校验/桥逻辑本轮未改；**未在 0.14 构建重跑 `.zz`**（0.13 已通过；建议下轮/真机补测）。
- 横竖屏/窄屏/大字体：`layout_sweep_test` 等测试覆盖（见 §8）；本轮模拟器截图均为竖屏；横屏未重拍。
- 未做：真机、真实雷达、长录包（1.13 GB）、`.pcap` 1.0×。

## 8. 构建、测试与交付物

- 版本：0.14.0+23；`pubspec.yaml` 依赖 `ditredi ^1.0.3`（锁 1.0.4）、`vector_math ^2.2.0`；离线 `flutter pub get --offline` 成功。
- 构建：`cd android; .\gradlew.bat --offline :app:assembleDebug --console=plain` → BUILD SUCCESSFUL；APK 安装到模拟器。
- 静态：`flutter analyze` → **No issues found**；`dart format --set-exit-if-changed lib test` → **55 files, 0 changed**。
- 测试：`flutter test` → **260 tests, All tests passed!**（约 30 s；13 个测试文件；新增 `pcd_file_parser_test`、`viewer_settings_test`、`capture_viewer_controller_test`、`capture_viewer_widget_test`；重写/精简原 widget/smoke/layout/hud 等；删除旧原生显示设置测试；桥/控制器新增 `snapshotPcd`/`cacheDir`/静默快照测试）。
- 源码规模：lib 38 个 Dart 文件 / ≈9,260 行；`lib/capture_viewer/**` 4 文件 ≈78 KB。
- 证据：`docs/evidence/0.14/`（16 张截图 + 2 张修复前诊断图 + 导出 PCD + `segment.json` / `segment-final-apk.json` + `snapshotPcd-calls.log` + `memory.txt` + `doubletap-pivot.txt`）。
- 发布：`releases/pointtrail-flutter-0.14.0-debug.apk` — **141,649,231 B**，SHA‑256 `226FBBE57AABEEE37F1418BF1B5553617CFF17234B3BEAB3BBC227B9CB6573D3`（与 `build/app/outputs/flutter-apk/app-debug.apk` 同哈希；`aapt2`: versionCode 23 / versionName 0.14.0 / targetSdk 35 / arm64-v8a + x86_64）。`releases/SHA256SUMS.txt` 已更新。
- 另：`README.md` 已由 UI 实现者重写为 0.14 说明（含 §3 快照 feeder、§4 移植与内存、§5 显示设置、§7 测试清单）；`docs/SIMPLIFIED_CORE.md`、`docs/FEASIBILITY.md`、`docs/MIGRATION.md` 顶部已加 0.14 更新指引；`docs/BRIDGE_CONTRACT.md` 已加 `snapshotPcd` / `cacheDir` / `filesDir`。

### 复现（模拟器）

```powershell
# 1) 启动模拟器（后台）
& $env:LOCALAPPDATA\Android\Sdk\emulator\emulator.exe -avd Medium_Phone_API_36.1 -no-snapshot -no-boot-anim -no-audio -no-window -gpu swiftshader_indirect -memory 3072
# 2) 构建 / 安装
cd G:\NewCapture\PointTrail-Flutter\android; .\gradlew.bat --offline :app:assembleDebug --console=plain
adb install -r ..\build\app\outputs\flutter-apk\app-debug.apk
# 3) 自动导入 + 0.5× FAST-LIO2
adb shell am force-stop com.pointtrail.flutter
adb shell am start -n com.pointtrail.flutter/com.pointtrail.android.MainActivity --es pcap_path /data/local/tmp/cap_short.pcap --es rate 0.5 --es engine fastlio2
adb logcat -s PointTrailBridge:V   # 可看到 snapshotPcd 每 ~2 s 一次
# 4) 内存
adb shell dumpsys meminfo com.pointtrail.flutter | Select-String 'Unknown|TOTAL|Native Heap'
```

## 9. 限制与未做（诚实说明）

1. **不是把查看器/算法搬进 Capture**：本轮在 PointTrail-Flutter 内完成「算法 → Capture 查看器」融合；Capture 工程未改。后续并入路线见 §10。
2. **秒级快照，非逐帧**：2 s 一次 PCD 快照 + 解析，回放中显示会比真实点云滞后约 0–2 s；回放结束有最终快照。不是 Capture 原生的实时流。
3. **显示抽样**：默认 2.5 万点（Capture 原默认 20 万、交互 5 万；CPU 绘制在 SwiftShader 上太重）；`原始点数` 与导出才是全量。20 万档未在模拟器测过帧率；低端机建议 2.5 万或更低（常量可调）。
4. **无轨迹叠加**：Capture 查看器不画运动轨迹；原 CloudView 的轨迹/正交/裁剪/反射强度着色/多色带/网格/点形等 27 键功能不再出现在 UI（原生代码保留，未删）。数据概览中明确「无轨迹叠加」。
5. **双击选旋转中心 / 双指缩放**：双击已在最终 APK 上手工实测（见 §7.3；SnackBar「旋转中心: (-5.41, 0.31, -3.67)」+ 视角重居中 + 适配复位）；双指缩放/平移只有 widget 测试（adb CLI 无法可靠模拟双指），真机/手工待验。单指旋转、选区和 `input motionevent` 画框均实测。
6. **PCAP/ZZ**：本轮只重跑 `.pcap`；`.zz` 未在 0.14 重跑（0.13 已通过、逻辑未改）。长录包/真机/真实雷达未测。
7. **显示设置不持久化**：0.14 查看器设置（点大小/着色/背景/轴/预算）为内存态，重启回默认；原 27 键原生设置持久化不再适用。
8. **旧 `CloudView`**：仍编译在 APK 内但本版 UI 不创建；`status.map` 图例/计数不再由原生云提供。桥里 visual/fit 等方法保留但新 UI 不调用。

## 10. 下一步：真正并入 Capture 的建议

1. 把 `lib/capture_viewer/**` + `lib/ui/viewer_settings_page.dart` 复制进 Capture；Capture 已有 `PcdCenterPage`/`PcdViewerPage`（文件查看），可在其「算法处理」完成后：
   - **文件路线（最小改动）**：复用本版 `snapshotPcd` 思路，让算法后端每 N 秒把当前地图写成缓存 PCD，Capture 的 `PcdViewerPage` 用同样 `loadSnapshot` 定时刷新；正式结果仍写 PCD 供 PCD 中心查看。
   - **内存路线（更实时）**：在 Capture 内用 `compute`/Isolate 把算法回传的二进制点快照直接构造 `List<Point3D>` 交给同一个 `CapturePcdViewerController`，省掉写文件+再解析（本版为了最大复用 Capture 的 `PcdFileParser` 走 PCD 文件；隔离解析也能避免阻塞 UI）。
2. 若要保留大规模/逐帧体验：把原 `CloudView` 作为可选「高精度实时视图」，Capture 查看器作为默认/结果视图；或把 `CaptureScenePainter` 换成 GPU（Impeller `drawVertices` 批量绘制/纹理点精灵），这是后续性能话题。
3. 真机实测 2.5 万/5 万/10 万点帧率，再决定默认预算与快照间隔；补 `.zz`、横屏、双击/双指、长录包回归。
4. Capture 的 PCD 查看器本身还有「全屏」入口（Capture 页内 AppBar）；本次嵌入宿主已有全屏地图，未保留单独全屏按钮。
