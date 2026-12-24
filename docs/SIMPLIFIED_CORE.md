# 点迹 · PointTrail 0.13.0 简化核心版 —— 页面简化、PCAP/ZZ 支持与嵌入说明

> **0.15.0 状态（2026-12-24）**：Capture 采集 + PointTrail SLAM 的实时融合版已在本地分支 `feature/live-capture-fusion` 完成（实时建图→共享 PCD 查看器→`L_<时间戳>_H.pcd`，或保存 `.zz`；四 Tab + 文件管理 + 注册码）。当前架构、实测与限制以 **[`FUSION_ARCHITECTURE.md`](FUSION_ARCHITECTURE.md)** 与 `README.md` 为准；本文是 0.14 及更早的历史记录。**0.15 未推送**（推送须用户同意），`origin/main` 仍为 0.14 初始导入。



> **0.14.0 更新（2026-12-23 晚）**：用户要求读取 `Capture_github` 并改用其中的 **PCD 查看器**；0.14.0 已把显示层从原生 `CloudView` 换成移植自 Capture 的纯 Flutter `ditredi` PCD 查看器，算法通过静默 PCD 快照实时喂给查看器，并新增适配查看器的显示设置（点大小/距离·高度·单色/背景/坐标轴/显示点数/选区/旋转中心/数据概览）。**当前版本以 [`CAPTURE_VIEWER_FUSION.md`](CAPTURE_VIEWER_FUSION.md) 为准**（选型对比见 [`VIEWER_COMPARISON.md`](VIEWER_COMPARISON.md)）；本文的 0.13 页面简化、PCAP/ZZ、嵌入与原生内核说明仍然有效，但「显示设置 27 键 / 原生地图 / 原生图例」等显示相关描述已被 0.14 取代（原生 `CloudView` 与桥方法仍保留在代码中，UI 不再使用）。

- 日期：2026-12-23
- 当前交付：Flutter 工程 `G:\NewCapture\PointTrail-Flutter`，**0.13.0+22**（applicationId `com.pointtrail.flutter`）
- 最终 APK：[`releases/pointtrail-flutter-0.13.0-debug.apk`](../releases/pointtrail-flutter-0.13.0-debug.apk)（`build/app/outputs/flutter-apk/app-debug.apk` 同哈希）
  - 141,396,492 B（134.84 MiB），SHA‑256 `7BF4B1BA5A5D17E147237968B74298EEAE73DEC8714292B8ADDFEFFE7148A1E8`
  - `aapt2 dump badging`：`versionCode=22`、`versionName=0.13.0`、targetSdk 35、label「点迹 · PointTrail」、`native-code: arm64-v8a, x86_64`
- 用户本轮要求：① 简化页面；② 输入文件以后缀 `.zz` 或 `.pcap` 提供（`.zz` 就是改了后缀的 PCAP）；③ 算法之后要集成进另一个软件、作为其一个功能模块，因此只保留核心功能，显示设置可保留。
- 历史文档：[`FEASIBILITY.md`](FEASIBILITY.md) / [`MIGRATION.md`](MIGRATION.md) 记录 0.12.0 完整迁移（多页面）的可行性与验证；底层内核/桥/渲染/导出的结论继续有效，但 **UI 范围以本文为准**。0.12.0 APK 仍在 `releases/` 供对照。

## 1. 简化后的页面（当前界面）

页面变为**单页 + 两个按需浮层**，无 FAB、无工具宫格、无多级页面、无插画：

| 区域 | 内容 |
|---|---|
| 全屏地图 | 不变的 AndroidView 原生 GL 点云（单指旋转、双指平移/缩放、轻点空白由原生回调）；Flutter 仅覆盖自己的控件区 |
| 顶部 HUD | 品牌标 + 小号 **PointTrail**；右上角紧凑状态徽标（不可点）；引擎 chip（右上，窄屏为第二行右侧 + 小字「SLAM 引擎」；宽屏同一行）；三列指标卡：注册点数 / 引擎匹配指标（有效匹配·点级匹配·GP 重叠点）/ 单帧耗时；导入进度横幅、纯文本错误横幅 |
| 空闲态 | 若无点云、无会话：居中简洁导入卡 —— 「选择录包开始建图」/「支持 .pcap 与 .zz 后缀 · Mid‑360 点云 + IMU」/ 主按钮「选择 PCAP / ZZ 文件」/ 提示「可在右上角切换 SLAM 引擎」。无示意插画、无合成演示、无连接雷达、无工程入口；浅色背景自动切浅卡片 + 深色文字 |
| 底部 dock（始终可见） | 回放速度滑条 0.10–10.00×、步进 0.05（拖动只预览，松手提交并持久化；显示当前倍率）；操作按钮：**导入录包 / 更换录包**（`pickPcap`；活动/忙碌/导入中禁用）、**停止**（仅活动会话显示，可随时停止）、**导出 PCD**（有点云且非忙碌时可用） |
| 活动/停止后 | dock 上方显示回放摘要条（如 `PCAP 0.50× · 回放中 · 12.6 s · 28803 包`）与图例卡（色带/当前色阶；单色时用纯色条）；停止后保留点云、图例与导出入口 |
| 右侧浮动栏 | 只有 **适配**（点按 `fit`；长按 `focusMainCloud`）与 **显示**（显示设置）；竖屏纵向胶囊，横屏横向胶囊 |
| 浮层 1：显示设置 | 完整保留原来的 27 键显示设置：点云可见/点形/点大小/不透明度/着色方式/色带/反转色带/自动色阶/高度裁剪范围/图例/背景（深蓝、深灰、纯黑、浅色）/视角（自由、俯视、正视、侧视，自动切换正交）/网格与间距/Z/坐标轴/运动轨迹/轨迹标记/全图渲染点数/暂停预览/恢复默认。非模态页内浮层（无 ModalBarrier），竖屏底部最高 66%，横屏右侧 300–380 宽；返回箭头、X、点地图空白、系统返回均可关闭；未遮挡地图仍可交互 |
| 浮层 2：SLAM 引擎 | 4 个引擎（FAST‑LIO2 / Faster‑LIO / Small Point‑LIO / 2Fast‑2Lamaa）及说明、「当前」标记；空闲选择 → 切换 + SnackBar + 自动关闭 + 页眉同步；活动会话中点选 → 提示「请先停止当前会话再切换引擎」，不切换、不关闭浮层 |
| 提示 | SnackBar 在无浮层时浮在底部 dock 上方（不遮滑条/按钮）；导入失败/后缀不支持/导出结果等以 SnackBar 提示；启动页/启动失败重试保留 |

**从界面移除的功能（底层桥与控制器方法保留，界面无入口）**：

- 合成演示、连接 Mid‑360 实时采集/搜索雷达、工程与分段（新建/选择/打开归档/重跑）、质量记录、运行诊断、开源许可/关于、导出分段 ZIP、导出质量 JSONL、单独的回放速度页、FAB/数据与工具面板、复位按钮、示意插画。
- 作业/巡检/测量剖面在 0.12.0 即未迁移，本次仍不包含。
- 控制器与桥仍保留 `startDemo`/`startLive`/`discover`/`projects`/`quality`/`openSegment`/`rerunSegment`/`exportSegment`/`exportQuality`/`notices` 等方法（契约未变，见 [`BRIDGE_CONTRACT.md`](BRIDGE_CONTRACT.md)），便于后续嵌入时复用；当前 UI 只调用：`bootstrap`、`status`、`selectEngine`、`pickPcap`、`importPcapPath`（autoPcap）、`stop`、`setReplayRate`、`visual`/`setVisual`/`resetVisual`、`setPreviewPaused`、`fit`、`focusMainCloud`、`exportPcd`、`onMapTap`、`onNewMap`。

代码体量：`lib/` 37 个 Dart 文件约 7,525 行（0.12 为 45 个约 10,330 行）；`test/` 约 5,447 行。已删除 `lib/ui/panel/**` 旧面板、`idle_hero.dart`、`point_cloud_art.dart`、`util/diagnostics.dart`、`util/quality_captions.dart`；新增 `idle_import_card.dart`、`bottom_dock.dart`、`speed_control.dart`、`engine_chooser.dart`、`overlay_panel.dart`、`map_backdrop.dart`、`display_settings_page.dart`。

## 2. `.pcap` 与 `.zz` 后缀支持

规则（Android 桥 `PointTrailBridge.java` 为唯一校验源）：

1. **接受的录包后缀**：`.pcap`、`.zz`，大小写不敏感（`.PCAP`、`.ZZ` 也通过）。`.zz` 不是压缩包、不需要改名或解压；它和 `.pcap` 一样按 classic PCAP 解析，文件内容仍由原 `PcapReader` 校验 PCAP magic/链路类型/UDP 端口。
2. **文件选择器**：`ACTION_OPEN_DOCUMENT` 仍用 `*/*` 不过滤。原因：Android 对 `.zz` 没有可靠 MIME 类型，很多提供方把 `.pcap` 也报成 `application/octet-stream`，强过滤会漏文件。用户可在系统文件选择器看到并选择 `.pcap` 与 `.zz`；选中后由桥校验后缀。
3. **`pickPcap`（选择器路径）**：读取 `OpenableColumns.DISPLAY_NAME`（回退 URI 最后一段），后缀不受支持 → 不开始导入，返回 `{"ok":false,"error":"仅支持 .pcap 或 .zz 后缀的录包文件（.zz 为 PCAP 格式）"}`，界面显示 SnackBar，不改变现有地图/状态；取消选择不报错。
4. **`importPcapPath` / `autoPcap`**：同样校验显示名；不接受的后缀（如 `.txt`）同样报错。无后缀/无法取名时不由后缀拒绝，交给内容校验。
5. **内容错误**：扩展名通过但不是 classic PCAP（如 pcapng 或损坏文件）→ `PcapReader` 报「仅支持 classic PCAP；pcapng 请先转换」等，经 `录包回放失败：…` 的 SnackBar 提示。
6. 进度/错误文案改为通用「正在打开录包…」「录包回放失败：…」；存储/导出仍写 `capture.pcap`、PCD 等不变。

Dart 侧不做后缀过滤，原样传递路径/文件名；原生错误文本进入 `BridgeException → controller.lastActionError + SnackBar`，不写入 `status.error`、不崩溃。UI 空闲卡、按钮、README 文案均为 `PCAP / ZZ`。

## 3. 本轮实测（2026‑12‑23，模拟器）

环境：AVD `Medium_Phone_API_36.1`，x86_64 / API 36.1，1080×2400，`-memory 3072`，SwiftShader 软件 GL；`TestData` 仍为经典 PCAP 内容。测试文件：`/data/local/tmp/cap_short.zz`、`cap_short.pcap`、`cap_upper.PCAP`、`bad.txt`；`/sdcard/Download/cap_pick.zz`、`cap_pick.pcap`、`cap_pick.txt`。

### 3.1 构建与测试

| 项 | 结果 |
|---|---|
| `flutter analyze` | **No issues found!**（本机复核） |
| `flutter test` | **233 tests passed**（约 36 s 本机复核；日志 `docs/evidence/0.13/logs/final-test.log`） |
| `dart format --output=none --set-exit-if-changed lib test` | 48 files，0 changed |
| Gradle 离线构建 | 0.13 首次集成 `BUILD SUCCESSFUL 1m39s`；最终增量 **35 s**；`assemble-0.13-final.log` |
| 最终 APK | 141,396,492 B，`versionCode=22` / `versionName=0.13.0`，SHA‑256 `7BF4B1…48A1E8`；`aapt2` 确认 label/launchable-activity/native-code 与 0.12 一致；`native/`/`third_party/` 未改动（沿用 0.12 已校验的 NDK 27 重建原生库） |

### 3.2 后缀与文件选择器

| 场景 | 实际结果 |
|---|---|
| 自动导入 `cap_short.pcap`（FAST‑LIO2，0.5×，**最终 APK**） | 接受；`source=cap_short.pcap`；`state=complete`、`endReason=pcap_eof`；**228 扫描、286,279 点、772 匹配、153.5 ms、丢弃 0、IMU 间隙 0、tracked=true**；`appVersion=0.13.0`；地图/图例/导出可用（`05-final-build-replay.png`） |
| 自动导入 `cap_short.zz`（FAST‑LIO2，1.0×，**最终 APK**） | 接受；`source=cap_short.zz`；`complete`；217 扫描、243,191 点、丢弃 11、tracked=false（1.0× 超过模拟器处理速度，属算法/算力表现）；`06-final-build-zz.png` |
| 自动导入 `cap_short.zz`（0.5×，0.13 中间构建） | 接受；`source=cap_short.zz`；`complete`；226 扫描、203,365 点、丢弃 2、末帧未跟踪；随后用该结果导出 PCD 验证（见 3.3） |
| 自动导入 `cap_short.pcap`（0.5×，0.13 中间构建） | 接受；`complete`；227 扫描、277,738 点、756 匹配、194.1 ms、丢弃 1、tracked=true |
| 真实文件选择器选 `cap_pick.zz`（DocumentsUI） | `call pickPcap` → `replayFromSource begin name=cap_pick.zz`；创建新工程/分段并回放；`complete`（Faster‑LIO 3.8× 下 20,570 点、丢弃 4） |
| 真实文件选择器选 `cap_pick.pcap` | `call pickPcap` → `replayFromSource begin name=cap_pick.pcap`；`complete`（Faster‑LIO 3.8× 下 25,114 点、丢弃 7） |
| 真实文件选择器选 `cap_pick.txt` | 桥记录 `rejected unsupported recording suffix: cap_pick.txt`，无导入；SnackBar「仅支持 .pcap 或 .zz 后缀的录包文件（.zz 为 PCAP 格式）」；原地图保留、无崩溃（`14-bad-suffix-picker.png`） |
| 自动导入 `/data/local/tmp/bad.txt` | 同样拒绝并 SnackBar；`state`/工程未变；无 `replayFromSource` 调用（`13-bad-suffix-auto.png`） |
| 大小写 | 代码对 `.pcap`/`.zz` 使用 `toLowerCase(Locale.ROOT)` 判断；`.PCAP` 文件已准备，但本轮未单独跑完（后缀判断逻辑同 `.pcap`；Dart 单元测试覆盖 `.PCAP` 参数透传） |

补充：`.zz`/`.pcap` 选择器路径共用 `startReplayFromUri` 与 `replayFromSource`；自动路径 `importPcapPath` 直接走同一 `replayFromSource`。`.zz` 不复制/不改名，直接按原文件名作为 `source` 存入分段元数据。

### 3.3 简化 UI 交互验证（模拟器）

- **空闲/导入卡**：默认深色与持久化浅色两种背景；浅色下卡片、标题、说明、按钮对比正常（`01`、`02`、`18`）。页眉/引擎芯片最终版位于右上，与提示「可在右上角切换 SLAM 引擎」一致。
- **文件选择器**：从空闲卡主按钮与 dock「更换录包/导入录包」均可打开系统 DocumentsUI；`cap_pick.zz`、`cap_pick.pcap` 与 `.txt` 均可见（`12-picker-files.png`）；选择 `.zz`/`.pcap` 后开始导入，`.txt` 被拒并提示（`14`）。
- **导入进度**：长文件（1.13 GB，0.12 验证时）显示进度条与「正在读取 · MB」；本轮 68 MB 导入很快，日志显示 `replayFromSource begin → started`。
- **回放与指标**：运行中「跟踪中」、点数/匹配/帧耗时实时更新，回放条显示倍率/进度/包数；结束后「分段已保存」；如遇丢帧显示「处理丢弃 N」、失跟显示「末帧未跟踪」。`05-final-build-replay.png`、`03-active-pcap.png`。
- **速度滑条**：回放中从 0.50× 拖到 **3.80×**；logcat `call setReplayRate args=3.8`；回放条立即变为「PCAP 3.80× · 回放中」，值标签 3.80×；`shared_prefs/pointtrail_flutter.xml` 持久化 `replay_rate=3.8`；后续启动默认 3.80×（`10-speed-changed-3.8x.png`）。**停止**按钮调用 `stop`，回放终止、保留点云（`evidence-013-stopped.png` 仅构建目录，未纳入精选）。
- **引擎选择**：点右上引擎 chip → 浮层列出四引擎（`07-engine-chooser.png`）；空闲选 Faster‑LIO → `selectEngine args=fasterlio`、`session.xml engine_id=fasterlio`、chip/指标标签更新（「有效匹配」）；点地图空白关闭浮层；重开时当前项标记正确；活动会话中拒绝切换由 Widget 测试覆盖（当前轮模拟器未在回放中切引擎，避免打扰回放）。
- **显示设置**：点右栏「显示」→ 完整设置浮层（`08-display-settings.png`）；选「单色」→ `setVisual` 完整 27 键 map（`mode=2`、其余键保留），原生点云切青绿单色，图例变纯色「单色 · #63E6C4」（`09-flat-mode.png`）；点地图空白关闭浮层；背景「浅色」→ `background=3` 持久化，重启后仍为浅色空闲卡（`18`）；「恢复默认」→ `resetVisual` 后 `mode=0/view=0/ortho=false/background=0`；`setVisual` 不再重置已保存的 `mode/view/ortho`（0.12 修复保持有效）。
- **横屏**：旋转到 2400×1080，HUD/右侧横向浮动栏/底部 dock/图例布局正常、无溢出（`17-landscape.png`）；Widget 布局扫描覆盖 360×800 与 800×360（含 1.3× 字号与浮层）。
- **导出 PCD（简化 dock）**：点「导出 PCD」→ SAF 保存对话框 → SAVE → `/sdcard/Download/pointtrail-*.pcd`；导出 203,365 点文件 3,253,999 B，文件头 `POINTS/WIDTH 203365`、payload 203,365×16 B 完全一致，Z 范围 −12.10…22.02 m 与界面图例一致；SHA‑256 `08efab4109317dd0f939fff91b47003f8b5d3ebf6c7a338bfc50705f657c96d2`。副本：`docs/evidence/0.13/exported-203365-points.pcd`。
- **无异常**：本轮最终 APK 运行 `adb logcat` 无 `FATAL EXCEPTION`/`AndroidRuntime` 崩溃。

### 3.4 证据

- 截图与导出副本：[`docs/evidence/0.13/`](evidence/0.13/)（18 张：最终空闲/活动、引擎、显示设置、单色、速度变化、选择器、后缀拒绝、SAF、横屏、浅色等）
- 日志：[`docs/evidence/0.13/logs/`](evidence/0.13/logs/)：`final-build.log`、`final-test.log`、`final-build-smoke-logcat.txt`、`emulator-suffix-and-picker-logcat.txt`、`segments-0.13.json`（0.13 全部 7 个分段的来源/引擎/结果摘要）
- 前端测试：`flutter test` 233 项（见 `README.md` 的新测试构成）。

## 4. 嵌入到另一个软件：当前可复用的边界

本轮把界面收成了「一个核心页面」，但**它仍是一个独立 Flutter App**；要真正作为另一软件的一个功能集成，可按下面层次复用（没有在本轮的目标宿主机上实测，需按宿主架构选型）：

### 4.1 可独立复用的部分

1. **原生算法层**：`libpointtrail_jni.so` + `NativeBridge`（15 个 JNI 函数）+ `SlamSession`/`PcapReplay`/`ProjectStore`/`QualityLog` 等 Java 类。与 UI 无关；宿主的 Android 端可直接把这些类放进去，在自有 UI 中调用 `SlamSession`（或像本工程一样经 MethodChannel 暴露）。
2. **Flutter 核心页面**：`PointTrailApp` → `TrailHomePage(controller: TrailController(...))`，依赖可注入（`bridge`、`controller`、`mapBuilder`）。宿主若是 Flutter 应用，可把该页面作为一个路由/嵌入式 Widget；`TrailController` 只依赖 `PointTrailBridge` 抽象，测试/预览可注入 Fake。
3. **桥契约**：[`BRIDGE_CONTRACT.md`](BRIDGE_CONTRACT.md)。原生端 `PointTrailBridge` 与 Dart 端 `MethodChannelPointTrailBridge` 用 JSON 信封通信；Dart 不依赖任何第三方运行时包。宿主可只实现/暴露核心子集（见 §1 列表）。
4. **宿主触发入口**：`importPcapPath({'path': ..., 'name': ...})` 可直接让核心页加载某个录包（不弹选择器）；启动 Intent 的 `pcap_path`/`engine`/`rate` 也可在页面启动时自动执行（自动化验证使用；宿主可改造成自己的参数）。`savePcd(path)` 可指定导出路径而不弹 SAF。

### 4.2 需要处理的宿主耦合（尚未做）

- **Android Application**：当前 `PointTrailApplication` 同时承担 `SlamSession` 创建、`ProjectStore`、`LidarLan`、定时 `tick` 与 `CaptureService` 宿主。作为独立 App 时由 Manifest 指定；嵌入宿主的 Android 应用时，需要把这套初始化移到宿主 `Application`/自有 Service（或让宿主 Application 继承/组合它），否则 `MainActivity` 的 `application as PointTrailApplication` 不成立。
- **Flutter 宿主方式**：可选 add-to-app（Flutter module / `FlutterActivity` / `FlutterFragment`）或由宿主 Flutter 直接挂载本页面。当前工程按独立 App 构建；改成 module 需要调整 Gradle 结构与 Flutter 入口。纯原生 Android 宿主若不想嵌 Flutter，也可只用 §4.1.1 的算法/Session 层并复用原 Java `CloudView` 作为地图视图，只把 Flutter 当作可选 UI。
- **文件选择器/权限/通知**：`pickPcap`/`exportPcd` 用当前 Activity 的 `startActivityForResult`；`CaptureService` 只在 0.12 的实时采集入口使用，本简化 UI 已不调用。嵌入后若宿主已有文件选择/导出机制，建议由宿主传入路径调用 `importPcapPath`/`savePcd`，避免重复的 ActivityResult 管线。
- **样式与品牌**：`theme.dart`/`brand_mark.dart` 使用 PointTrail 深色与薄荷色；宿主可在 `PointTrailApp` 外层包自己的主题（当前 `MaterialApp` 在 `PointTrailApp` 内部创建，若需宿主主题可把 `MaterialApp` 提到宿主并只嵌 `TrailHomePage`）。
- **未验证**：add-to-app/FlutterFragment 集成、宿主应用内运行、多实例/多入口、进程重建、横竖屏之外的大屏断点（>800 宽）未在本轮验证；仅验证了独立 APK。

## 5. 本轮未做 / 已知限制

1. **未重新跑真机 / 真实 Mid‑360 / 1.13 GB 长录包**：本轮集中在简化 UI 与后缀支持；0.12 的模拟器结果（含长录包在 ~320 s 因 SwiftShader 崩溃、`cap_58` 3.7 s IMU 中断、`cap_25` 短间隙失跟）仍然成立。简化 UI 不再暴露实时采集，但桥里 `startLive` 等保留。
2. **模拟器性能波动**：同一 `.pcap` 0.5× 下 0.13 不同轮次出现 153.5 ms/0 丢弃、194.1 ms/1 丢弃；`.zz` 1.0× 出现 11 丢弃/失跟，0.5× 出现 2 丢弃/失跟；均是软件渲染/主机负载造成的算法表现，不是后缀或 UI 错误。展示逻辑按原规则如实提示。
3. **后缀校验的边界**：文件名无后缀或 SAF 无法取得显示名时不做后缀拒绝，交给内容校验；非 classic PCAP（如 pcapng）仍会被 `PcapReader` 拒绝。`EXTRA_MIME_TYPES` 未使用（原因见 §2）。`.PCAP` 大写仅由代码逻辑与 Dart 测试覆盖，未在模拟器单独跑完整回放。
4. **SnackBar 与右侧浮动栏**：无浮层时 SnackBar 已保证不遮底部 dock/滑条/按钮；在部分状态（如停止后图例+长浮动栏）短时（3 s）会与右侧「显示」按钮下部重叠。属瞬态提示的轻微视觉重叠，不影响操作；后续可给 SnackBar 增加右侧留白或上移。
5. **作业/巡检/测量** 仍未迁移；**工程/质量/实时采集** 从 UI 移除（底层保留）。`README.md` 的测试/结构以 0.13 为准；`FEASIBILITY.md`/`MIGRATION.md` 为 0.12 历史记录。
6. **release / 其他平台 / 真机** 未构建或未验证，同 0.12 说明。

## 6. 快速验证命令

```powershell
cd G:\NewCapture\PointTrail-Flutter
flutter --no-version-check analyze
flutter --no-version-check test
cd android; .\gradlew.bat --offline :app:assembleDebug --console=plain
adb install -r ..\build\app\outputs\flutter-apk\app-debug.apk

# 录包后缀：.pcap / .zz 均可（示例为 .pcap；换成 .zz 同样通过）
adb push G:\NewCapture\TestData\mid360_capture_2026-02-05T14-08-29-031150.zz /data/local/tmp/cap_short.pcap
adb shell chmod 644 /data/local/tmp/cap_short.pcap
adb shell am start -n com.pointtrail.flutter/com.pointtrail.android.MainActivity `
  --es pcap_path /data/local/tmp/cap_short.pcap --es rate 0.5 --es engine fastlio2
```

正常使用：打开 App → 空闲卡「选择 PCAP / ZZ 文件」或底部「导入录包」→ 系统文件选择器选 `.pcap`/`.zz`；右下角「显示」调显示设置；右上引擎 chip 切算法；dock 调倍率/停止/导出 PCD；右上「适配」/长按聚焦点云。
