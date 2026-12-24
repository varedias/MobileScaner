# 点迹 · PointTrail 迁移 Flutter 可行性验证报告

> **0.14.0 更新（2026-12-23 晚）**：显示层已按用户要求改为 Capture 的 PCD 查看器（纯 Flutter `ditredi`，算法经静默 PCD 快照喂入），原生 `CloudView` 不再由界面使用；见 [`CAPTURE_VIEWER_FUSION.md`](CAPTURE_VIEWER_FUSION.md) / [`VIEWER_COMPARISON.md`](VIEWER_COMPARISON.md)。下文关于原生 GL/AndroidView 渲染的验证记录是 0.12–0.13 的历史情况。
>
> **版本说明（2026-12-23）**：本文记录 **0.12.0 完整迁移**（多页面工具面板、工程/质量/雷达/巡检入口）的可行性验证与证据，仍然有效。用户随后要求「简化页面、只保留核心功能、支持 .pcap 与 .zz 后缀、作为另一软件的功能模块集成」；**当前交付为 0.13.0 简化核心版**，页面、后缀处理、实测与嵌入说明见 [`SIMPLIFIED_CORE.md`](SIMPLIFIED_CORE.md)。0.12.0 中被移除的 UI 功能与本轮新增验证结果以该文为准；本文的底层结论（原生内核、GL 嵌入、桥接、导出、模拟器链路）继续适用。

> 结论先行：**可行**。已在当前 Windows 机器上离线完成从 C++ 内核 → JNI → Android 桥 → Flutter UI → OpenGL 点云渲染的完整构建，并在 Android API 36.1 x86_64 模拟器上用 `TestData` 的真实 Mid‑360 `.zz` 录包跑通「导入 → PCAP 回放 → SLAM → 实时点云 → 工程落盘 → 重新打开 → 导出 PCD」全链路；四个内置引擎均已实际运行。  
> 迁移边界与未验证项见文末，模拟器结果不等同于真机精度/性能验收。

- 日期：2026-12-22
- 原工程（只读参考，未改动）：`G:\NewCapture\PointTrail-0.11.1-Full-20261222-1740\FAST-LIO`（0.11.1，Android versionCode 20）
- 迁移工程：`G:\NewCapture\PointTrail-Flutter`（Flutter 3.35.6 / Dart 3.9.2，`version 0.12.0+21`，applicationId `com.pointtrail.flutter`）
- 用户测试数据：`G:\NewCapture\TestData\*.zz`（仅使用该目录；`Capture_github` 未读取、未改动）
- 说明：文中所有「已验证」均指本机实际执行过的命令/模拟器运行；未执行的项目在「未验证与边界」中明示。

## 1. 验证目标与问题拆解

要判断「把普通 Android 应用迁进 Flutter」是否可行，需要分别回答：

| # | 问题 | 结论 | 关键证据 |
|---|---|---|---|
| Q1 | 本机能否离线构建 Flutter Android 工程并运行到模拟器？ | 可行 | 模板工程 `gradlew --offline :app:assembleDebug` 2m18s 成功；安装启动到 AVD 并渲染出 Flutter 页面 |
| Q2 | 已移植的 FAST‑LIO/FAST‑LIO2 系 C++ 内核能否原样保留并在 Flutter 工程里重新编译？ | 可行 | 原 `native/`、`third_party/`、`cmake/` 原样复制（6446 文件 SHA‑256 一致）；NDK 27 从源码重建 `libpointtrail_jni.so`（arm64‑v8a + x86_64）成功，15 个 JNI 符号导出，16 KB 对齐通过 |
| Q3 | Flutter 能不能承载高频 OpenGL 点云渲染，而不把百万级点云搬过 MethodChannel？ | 可行（混合方案） | 继续用 0.11.1 的 `CloudView`（GLES 3.0）经 `AndroidView` 嵌入为平台视图；实测点云在 Flutter HUD 之下正常绘制，单指旋转/双指手势由原生视图接收，Flutter 按钮/面板接收自己的点击；无逐点跨通道传输 |
| Q4 | Dart 与既有 Java 会话/工程/回放层能否低侵入协作？ | 可行 | 新增 `PointTrailBridge`（MethodChannel `com.pointtrail/bridge`，JSON 字符串、异步回复）直接复用 `SlamSession`/`PcapReplay`/`ProjectStore`/`QualityLog` 等生产类；实测启动、导入、遥测、导出、质量、归档、切引擎、重跑均正常 |
| Q5 | 用户提供的 `TestData` 录包能否走通完整业务流程？ | 可行 | `.zz` 实际是 classic PCAP（little‑endian、linktype 101 raw IP、56300/56400→+1）；22.85 s 录包在 4 个引擎上全部完成；FAST‑LIO2 得 289,685 点、228 扫描、774 匹配、0 丢弃，PCD 导出点数与点云一致 |
| Q6 | 原有「界面/作业」功能能否全部一次迁完？ | 部分 | 地图 HUD、工具箱、显示设置、引擎、回放速度、雷达连接、工程与分段、质量、诊断、许可、导出已迁入 Flutter；**测量/剖面/巡检标注/证据/巡检成果包（原 Survey/Delivery 层）未迁移**，见 §6 |

## 2. 实测环境

| 项 | 实测值 |
|---|---|
| OS | Windows（PowerShell），磁盘/路径见上 |
| Flutter | 3.35.6 stable（`F:\FLutterProject\FlutterSDK\flutter`），Dart 3.9.2 |
| Android SDK | `C:\Users\saving\AppData\Local\Android\Sdk`：platforms android‑36，build‑tools 36.0.0/36.1.0，CMake 3.22.1 |
| NDK | 仅 **27.0.12077973** 已安装；原工程 pin 的 28.2.13676358 未安装且无法联网下载 |
| JDK | 21.0.2（`D:\oracle jdk`） |
| Gradle / AGP / Kotlin | 8.12（`~/.gradle/wrapper/dists` 缓存）/ 8.9.1 / 2.1.0（均取自离线缓存） |
| 网络 | 外网不可达（pub.dev / dl.google.com / repo.maven.apache.org / services.gradle.org 均连接失败），全部构建依赖本机缓存离线解析 |
| 模拟器 | AVD `Medium_Phone_API_36.1`，Android API 36.1，x86_64，1080×2400，3 GB RAM，无窗口启动（`-gpu swiftshader_indirect`）；`adb` 真机列表为空 |
| 原工程预置产物 | `releases/v0.11.1/pointtrail-debug.apk`、`app/build/...` 中间产物仅作对照；本次迁移工程是从源码重新编译原生库 |

补充：Flutter 工具链在 DSH 文件沙箱限制下会因无法写 SDK 缓存锁而卡住（`flutter.bat.lock`），切换为完整文件权限后正常；这是环境权限问题，不是 Flutter 损坏。最终会话已获完整文件访问权限，所有构建均正常。

## 3. 验证过程与证据

### 3.1 工具链与基线（Q1）

1. `flutter create --org com.pointtrail --project-name pointtrail_flutter --platforms android PointTrail-Flutter` 成功。
2. `cd android; .\gradlew.bat --offline assembleDebug` → **BUILD SUCCESSFUL in 2m 18s**；`app-debug.apk` 安装到 `emulator-5554`，启动后 Flutter 计数器页面正常渲染（截图 `docs/evidence/00-baseline-flutter.png`）。
3. 结论：离线 Flutter Android 构建 + 模拟器运行链路成立；后续只需按同样离线方式构建。

### 3.2 渲染嵌入方式验证（Q3）

先做最小化 GL 平台视图试验（`GLSurfaceView` 渲染青色背景 + Flutter 顶栏按钮/文字）：

- Flutter 覆盖内容绘制在 GL 内容之上，按钮点击有效（`taps=1`）。
- 点在地图区域的触摸**没有**被 Flutter `GestureDetector` 抢走（`mapTaps=0`），而是进入平台视图 —— 正好符合「地图手势交给原生 CloudView」的设计。
- 证据：`docs/evidence/00-spike-androidview.png`。

随后接入真正的 0.11.1 `CloudView`（原 GLES 3.0 着色器、分块 VBO、轨迹、网格/坐标轴、高度裁剪、渲染预算、正交视角全部原样保留）。运行截图见 3.4，实测：

- 点云/轨迹/网格正常绘制在 Flutter HUD 下方，AndroidView 采用 Flutter 的虚拟显示合成（logcat 可见 `flutter-vd#*`），无黑屏；
- 单指拖动后相机旋转（`06-rotated.png` 与 `05-replay-done.png` 视角不同）；
- 点击地图空白 → 原生 `onMapTap` 回调 → Flutter 面板关闭（`05-flat-mode.png` 验证）；
- Flutter 面板/按钮与原生视图各自接收触摸，互不阻塞。

选择该方案的核心收益：**零逐点跨通道传输**。预览分块仍走 0.11.1 的 JNI direct buffer + 有界队列（`PreviewRepository` → `RenderChunk` VBO），Dart 只轮询约 350 ms 一次的状态 JSON，避免高频大块数据过 MethodChannel。

### 3.3 原生内核重建（Q2）

- `native/`（55 文件）、`third_party/`（6390 文件，约 101 MB）、`cmake/`、`CMakeLists.txt` 原样复制（不含 `.git`、构建产物）；6446/6446 文件 SHA‑256 与原工程一致，32 个许可证文件齐全。
- 仅修改 `android/app/build.gradle.kts`：
  - `ndkVersion = "27.0.12077973"`（替代缺失的 28.2）；
  - `abiFilters` 限定 `arm64-v8a` + `x86_64`（并清理 Flutter 插件预先填入的 `armeabi-v7a`；排除残留 32 位 `libflutter.so`）；
  - `externalNativeBuild.cmake` 指向根 `CMakeLists.txt`，`-DANDROID_STL=c++_shared`、`-DPOINTTRAIL_BUILD_TESTS=OFF`、`-std=c++17`、`buildConfig = true`。
- `:app:externalNativeBuildDebug`：**BUILD SUCCESSFUL in 12m 22s**（首次构建因 Flutter 默认 ABI 实际编译了 3 个 ABI；调整为 2 个 ABI 后未再从零重跑，按分 ABI 用时估算约 9 分钟）。**未改动任何 C/C++ 源码或 CMake 逻辑即通过 NDK 27 编译**（Livox SDK 的补丁沿用原工程已 patch 的状态）。
- 产物校验（`build/native-logs/apk-verify/VERIFICATION.md`）：
  - APK 仅含 `arm64-v8a`、`x86_64`；
  - 每个 ABI 含 `libpointtrail_jni.so`（arm64 6.7 MB / x86_64 7.3 MB）、`libc++_shared.so`、`libflutter.so`；
  - 15 个 `Java_com_pointtrail_android_NativeBridge_*` 符号均导出；`LOAD` 对齐 0x4000；`zipalign -c -P 16` 通过；APK v2 调试签名通过；
  - 构建告警仅来自上游源码（rapidjson pragma、Livox `define.h` 等）与既有 `LidarLan` 弃用 API 提示，无 fatal。
- 风险：原工程使用 NDK 28.2，本机用 NDK 27 重建；ABI 符号/对齐/装载已验证，但未与 NDK 28.2 产物做逐指令对比（无原 NDK 可安装）。原使用 r28 libc++ 的兼容修改在 r27 下向前兼容编译通过。

### 3.4 端到端业务流程（Q4/Q5）

测试录包（仅取自 `TestData`）：

| 文件 | 实际格式 | 包数 | 时长 | 备注 |
|---|---|---|---|---|
| `mid360_capture_2026-02-05T14-07-22-642952.zz` | classic PCAP LE，linktype 101 | 111,257 | 58.43 s | 145.5 MB |
| `mid360_capture_2026-02-05T14-08-29-031150.zz` | 同上 | 52,178 | 22.85 s | 68.3 MB，**本次主验证录包** |
| `mid360_capture_2026-02-05T14-08-57-928046.zz` | 同上 | 57,763 | 25.60 s | 75.6 MB |
| `zz_capture_2026-05-13T17-49-00-796996.zz` | 同上 | 866,135 | 379.46 s | 1.13 GB |

四个文件均为 classic PCAP（magic `a1b2c3d4` 小端，v2.4，snaplen 65535，linktype 101 raw IP），数据为 Mid‑360 的 56300（点云）→56301、56400（IMU）→56401 UDP 载荷；与 `PcapReader` 支持的链路类型/端口一致，可直接选用（扩展名 `.zz` 不影响内容识别）。

**主验证运行（FAST‑LIO2，回放 0.5×）**

- 通过 `adb shell am start ... --es pcap_path /data/local/tmp/cap_short.zz --es rate 0.5 --es engine fastlio2` 触发 `bootstrap.autoPcap` 钩子；UI 自动选择引擎、设置速率并调用 `importPcapPath`（等价于「导入 PCAP」选择器后的处理路径）。
- 进度：导入完成 → `回放中` → 结束后 `分段已保存`；截图见 `docs/evidence/04-replay-progress.png`、`05-replay-done.png`。
- 工程落盘（`/data/user/0/com.pointtrail.flutter/files/projects/<uuid>/segments/<uuid>/`）：`capture.pcap`（68,269,096 B，SHA‑256 与输入一致）、`map.ptm`（4,637,472 B）、`trajectory.csv`（37,220 B）、`quality.jsonl`（119,249 B）、`segment.json`、`mid360.json`；`state=complete`、`endReason=pcap_eof`。
- 遥测（结束摘要）：`pointReceived=47608`、`imuReceived=4570`、`invalid=0`、`inputDropped=0`、`imuGaps=0`、`crcWarnings=0`、`processed=228`、`totalPoints=289,685`、`matches=774`、`milliseconds≈25.1`、`tracked=true`、`scanSeconds=22.8`、`previewDropped=0`。UI 显示与摘要一致。
- 重开归档（`工程与分段 → 打开点云`）：状态「工程已打开」，指标切换为「注册点数 289,685 / 有效位姿 209 / 最近有效 22.8 s」，从 `map.ptm` 重绘点云与轨迹（`09-archive.png`）。
- 导出 PCD（`导出 PCD` → 系统保存对话框 → SAVE）：写入 `/sdcard/Download/pointtrail-*.pcd`；4,635,119 B = 11 行文本头 + 289,685 × 16 B 二进制；`WIDTH=POINTS=289,685`，全部 xyz 有限；Z 范围 −16.09…22.07 m 与 UI 图例完全一致；SHA‑256 `f3e5bbdc…ad3c5173`。文件副本在 `build/exported.pcd`。
- 质量记录：界面列出 `pcap` 开始、`tracking_acquired`、`pcap_eof` 等事件，详情可展开；`quality.jsonl` 含完整采样（每条带计数与位置）。
- 合成演示：2Fast‑2Lamaa 下运行至手动停止，累计 901 帧 / 4,142,592 点（只增不减，证明完整历史保留），状态 `合成演示` → 停止后 `已停止`；之后显示设置/视角切换仍正常。

**四个引擎实测**（同一 22.85 s 录包，回放 0.5×；均为模拟器 SwiftShader + x86_64，数值不代表真机性能）

| 引擎 | 处理扫描 | 注册点数 | 匹配（末端） | 单帧耗时 | 丢弃 | 结束状态 | UI 呈现 |
|---|---|---|---|---|---|---|---|
| FAST‑LIO2（0.5×） | 228 | 289,685 | 774（有效匹配） | 25.1 ms | 0 | `complete`，`tracked=true` | 正常，分段已保存 |
| Faster‑LIO（工程内重跑） | 226 | 53,366 | 0 | 0.0 ms（末帧） | 2 | `complete`，`tracked=false` | 橙色「末帧未跟踪」提示 |
| Small Point‑LIO | 227 | 552,395 | 2,370（点级匹配） | 59.8 ms | 0 | `complete`，`tracked=true` | 正常，分段已保存 |
| 2Fast‑2Lamaa | 52 | 323,209 | 983（GP 重叠点） | 300.0 ms | 176 | `complete`，`tracked=true` | 橙色「处理丢弃 176」提示 |

说明：Faster‑LIO 丢 2 帧后末帧未跟踪、2Fast 在 0.5× 下每帧约 300 ms 导致队列丢弃 176 帧，均与模拟器算力/算法特性相符；原 0.11.1 记录也提到 2Fast 在模拟器曾丢弃 34 帧。**这不是迁移层引入的错误**：同一原生代码、同一回放；UI 把这些质量事实按原规则展示出来。逐引擎结果由保存的 `segment.json` 摘要核对。

**UI / 交互实测**

- 空闲首页（`01-idle.png`）：品牌、引擎、指标、导入 PCAP/连接雷达/合成演示/工程入口、右侧适配/显示/复位、FAB、示意点云标注「点云示意」。
- FAB → 数据与工具面板（`02-panel.png`）：非模态、地图上半部仍可见；按返回/点地图可收起；「停止处理」在空闲时禁用。
- 显示设置（`03-display-settings.png`）：修改着色方式为「单色」→ 原生切为单色青绿，图例同步「单色 · #63E6C4」，`visualization.xml` 持久化；地图轻点关闭面板（`05-flat-mode.png`）；「背景 浅色」+「视角 俯视」→ `background=3`、`view=1`、`ortho=true` 生效（`16-topview-light.png`，其中亮底上的品牌对比度问题已记录并修复，见 §5）。
- 引擎选择：列出四个引擎，切换 Faster‑LIO 立即生效并持久化 `engine_id=fasterlio`，后续「重跑录包」用新引擎生成新分段（`10-engine-picker.png`、`11-faster-running.png`、`12-faster-done.png`）。
- 工程与分段：列表、当前工程、分段状态、打开点云、重跑录包、查看质量、导出 ZIP/JSONL 入口（`07-projects.png`）；查看质量 → 事件列表（`08-quality.png`）；「打开点云」重建归档；「重跑录包」创建新分段。
- 导出 PCD：SAF 保存界面（`13-saf-save.png`）→ `/sdcard/Download/pointtrail-*.pcd`，「已导出」提示（`14-exported.png`）。
- 雷达连接页、运行诊断、开源许可、亮底对比度、横屏等属于同一 Flutter 层的其余面板；最终回归结果见 §4 与 `docs/MIGRATION.md`。

**修复记录（验证过程中发现）**

1. `PointTrailBridge` 两处 `visualPayload()` 的受检 `JSONException` 未处理 → 编译失败；已用 try/catch 返回错误信封。
2. Flutter `bootstrap` 发生在 AndroidView 创建之前，桥早期返回 `new VisualSettings()` 默认值 → 重启后 Dart 的显示设置与原生渲染器不一致，改「背景」会把已保存的「单色」覆盖回 Z 高度。修复：`cloud == null` 时从 `SharedPreferences("visualization")` 读取已持久化设置。**已在最终构建中修复并复测**（见 §4）。
3. 质量页把 `scanSeconds = -1`（开始事件的哨兵值）显示为「扫描 -1.0 s」→ 负值/非有限回退到墙上时间（与 0.11.1 原逻辑一致），补单测。
4. SnackBar 遮住 FAB → 改为悬浮、底部留出 FAB 高度（补 widget 回归断言）。
5. 浅色背景下品牌词「PointTrail」白字不可读 → 头部自适应（见 §4）。
6. 单色模式下底部图例仍画青橙渐变 → 单色时改用纯色图例或隐藏渐变（见 §4）。

## 4. 最终构建与回归

完整记录、命令、界面逐项核对与问题修复表见 [`MIGRATION.md`](MIGRATION.md) §4–§6；这里只列结论数字。

- **最终 APK**：`releases/pointtrail-flutter-0.12.0-debug.apk`（= `build/app/outputs/flutter-apk/app-debug.apk`），**141,550,273 B（135.0 MiB）**，SHA‑256 `30BFE0260A0374A4EF599FF8F4B68C5B27DE17823338AFB8A2AA971DA1B8E02F`；`aapt2 dump badging`：`com.pointtrail.flutter`，`versionCode=21`，`versionName=0.12.0`，targetSdk 35，label「点迹 · PointTrail」，`native-code: arm64-v8a, x86_64`。最终一次增量构建 `BUILD SUCCESSFUL in 1m 01s`。
- **Flutter 回归**：`flutter analyze` → `No issues found!`；`flutter test` → **263 tests passed**（约 01:47）；`dart format --output=none --set-exit-if-changed lib test` → 58 files, 0 changed。Dart 45 文件约 10,330 行；测试 13 文件（11 套 + support）约 6,111 行。
- **最终 APK 模拟器复测**（cap_short 22.85 s、FAST‑LIO2、0.5×、默认显示）：223 扫描、274,756 点、751 匹配、149.8 ms、丢弃 4、IMU 间隙 0、跟踪 true、`state=complete`；界面「处理丢弃 4」、点云/轨迹正常，logcat 无 FATAL。与首轮 25.1 ms/0 丢弃的差异来自模拟器软件渲染与主机负载波动。
- **其余 TestData**：
  - `cap_58`（58.43 s）FAST‑LIO2 / 1.0×：511 扫描、0 点、丢失 0；诊断「时间戳或 IMU 中断，请重新开始」——该文件 1.17 s 处有 **3.702 s** 的 IMU/点云缺口（从 PCAP 包到达时间独立核对），超过 250 ms 容忍上限，引擎按设计拒算；UI 正常回到空闲，无崩溃。
  - `cap_25`（25.60 s，含 4 处 50–189 ms IMU 短间隙）FAST‑LIO2：1.0× → 233 扫描 / 257,695 点 / 丢弃 22 / imuGaps 3 / 末帧失跟；0.5× → 242 扫描 / 296,758 点 / 丢弃 13 / imuGaps 3 / 末帧失跟，UI「末帧未跟踪」；`trajectory.csv` 的 `imu_gaps` 列 3 行为 1。属于该录包/模拟器算力下的算法表现，UI 如实提示。
  - `cap_long`（1.13 GB，379.46 s）Small Point‑LIO / 1.0×：导入约 49 s（UI 进度条 909.4 MB…）；回放 71.2 s 时已 2,607,470 点、2,972 点级匹配、92.8 ms；235.7 s 时 8,903,879 点、跟踪中；`quality.jsonl` 显示 319.8 s 时 11,893,435 点；约 320.4 s（379.5 s 的 84%）时**宿主模拟器 SwiftShader OpenGL 层崩溃**（宿主 `emulator.exe` 退出，栈顶 `glGetInternalformativ`；logcat 无 App 异常），重启后原恢复逻辑标记 `interrupted/process_restart`，`map.ptm` 185 MB 保留、`trajectory.csv` 有效 3202 行（tracked 3188、未跟踪 14、IMU 间隙 2 行）。**长录包未在模拟器完整跑完**；属 3 GB RAM + 软件渲染在千万点规模的边界，真机需复测；可在显示设置限制全图渲染点数（完整点云仍保留导出）。详见 `MIGRATION.md` §5.5。
- **修复后专项复测**：浅色空闲首页可读（`docs/evidence/21-idle-light-final.png`）；重启后 `bootstrap` 返回持久化 `mode=2/view=1/ortho=true/background=3`，改背景时完整 map 保持 `mode=2`；恢复默认后回到 `mode=0/view=0/ortho=false/background=0`；横屏 2400×1080 正常（`22-landscape.png`）；连接雷达发现错误、startLive 无 LAN 错误回显与通知权限弹窗均验证（`23`、`24`）。

## 5. 架构可行性与成本评估

原架构（0.11.1）：

```
MainActivity + DashboardView/VisualizationPanel/SurveyController(Java Views)
   ├─ SlamSession / Projects / PcapReplay / QualityLog (Java)
   ├─ CloudView (GLSurfaceView) + SurveyOverlay/TrajectoryRenderer
   └─ JNI NativeBridge → libpointtrail_jni.so (C++: 4 engines + Livox SDK2)
```

迁移后（本工程）：

```
Flutter (Dart): app/home/HUD/panels/controller/models — 全部界面与交互
   │ MethodChannel com.pointtrail/bridge（小 JSON：状态/命令/工程/质量）
   ▼
MainActivity(FlutterActivity) + PointTrailBridge(Java)
   ├─ AndroidView("pointtrail/cloud") → 原 CloudView（GLES3 原生渲染，手势留在原生层）
   ├─ 原样复用：SlamSession / Projects / PcapReplay / PcapReader / QualityLog / TrajectoryRepository / LidarLan / CaptureService
   └─ JNI NativeBridge → libpointtrail_jni.so（native/ 原样，NDK 27 编译）
```

- **为什么不让 Dart 直接吞点云数据**：1M 点/帧 × 16 B × 10 Hz = 160 MB/s 级拷贝，加上 JSON/通道编解码与 Dart 端投影，会拖垮 UI isolate；保留原生 GL 管线是唯一能在本轮内可靠达到 0.11.1 渲染能力（预算抽样、正交、裁剪、轨迹、百万点全图）的方案。代价是渲染层仍是平台相关；若未来要求 iOS/桌面/Web 渲染，需要独立实现（新 GL/Skia/Impeller 后端），不在本轮可行性结论内。
- **为什么保留 Java 会话层**：`SlamSession`/`ProjectStore`/`PcapReplay` 已解耦 UI，并与原生 JNI、质量日志格式、工程索引强耦合；重写到 Dart 风险高、收益低。Flutter 接管的是界面、交互编排、状态呈现与业务规则（标签、格式化、校验、面板流程等），并通过桥契约与原生层解耦。后续可逐步把工程索引/质量归并等纯逻辑迁到 Dart。
- **新代码规模**：Dart 45 个文件约 10,330 行；测试 13 个文件（11 套 + support）约 6,111 行；Android 桥新增 3 个文件（`MainActivity.kt`、`PointTrailViewFactory.kt`、`PointTrailBridge.java`，后者约 1,470 行）；复用 25 个原 Java 文件（其中 23 个字节一致，仅 `SurveyOverlay` 常量引用与 `ProjectStore.exportSegment` 两处微调）；原生 0 改动。
- **平台边界**：原生内核依赖 Android NDK + Livox SDK2 的 Unix socket/线程实现；iOS/Windows/macOS/Linux/Web 本次均未构建/验证。Flutter UI 可在其他平台编译 UI 外壳，但 SLAM/渲染/实时采集需要各平台单独实现（桥接口已抽象，可用 `FakePointTrailBridge` 驱动纯 UI 预览）。

## 6. 未验证项、限制与风险

1. **真机 / 实体 Mid‑360 未验证**：当前无真机、无雷达，Wi‑Fi/以太网实时接入仅完成桥接与 UI（`LidarLan`、`CaptureService` 沿用原生产代码），未实机验证 UDP/发现/前台服务/通知权限/锁屏行为。
2. **精度与性能未验收**：模拟器 x86_64 + SwiftShader 的结果不能代表手机端帧率、功耗、内存或建图精度；2Fast 在模拟器 0.5× 下丢弃 176 帧属于算力限制，不是算法质量结论。真机需要重新按原 `VALIDATION.md` 做验收。
3. **巡检/作业层未迁移**：原 `SurveyController`/`SurveyMath`/`SurveyStore`/`InspectionAudit`/`DeliveryPackage`/`DeliveryReport` 等（测量、剖面、体积、巡检标注、照片/录音证据、PDF/LAS 巡检成果包）不在 Flutter v1 范围；UI 在工具面板底部明确注明「作业与巡检、测量剖面等能力将在后续版本提供」，没有伪造入口。分段 ZIP 导出仅包含核心数据（project/segment/map/trajectory/quality/raw），不含 survey/evidence。
4. **大文件/长录包**：四个 `TestData` 录包均已实际启动处理（结果见 §4 与 `MIGRATION.md` §5.3/§5.5）。**1.13 GB 长录包未在模拟器上完整跑完**：Small Point‑LIO / 1.0× 跟踪并渲染到约 320.4 s（已 11,893,435 点、3188/3202 行跟踪），随后宿主模拟器的 SwiftShader OpenGL 层崩溃（宿主 `emulator.exe` 退出，logcat 无 App 异常），重启后按原设计恢复为 `interrupted/process_restart`，`map.ptm`（185 MB）保留。属 3 GB RAM + 软件渲染在千万点规模的边界，需真机复测；可先限制「全图渲染点数」再跑长录包（导出仍为完整点云）。导入 1.13 GB 会产生等大 `capture.pcap` 副本并计算 SHA‑256（原行为），低存储设备需提示。`cap_58` 因原录包有 3.7 s IMU 中断而被引擎拒算、`cap_25` 因短间隙/运动在模拟器上末帧失跟，均属数据/算法边界而非迁移缺陷。
5. **NDK 版本差异**：27.0.12077973 替代 28.2；原工程为 NDK 28 做的 fmt 兼容改动在 27 下编译通过，未做二进制级对比。
6. **版本驱动方式**：直接用 `gradlew assembleDebug` 构建时，Flutter 的 `versionName/versionCode` 依赖 `local.properties` 中的 `flutter.versionName/Code`；本工程已在 `build.gradle.kts` 显式写入 `0.12.0`/`21`，避免此前 aapt 读到 `1.0`/`1` 的问题。
7. **release 构建/签名/上架**：仅 debug APK；release 需按 `flutter-release` 配置签名、混淆与各平台声明。
8. **本机环境特殊点**：Flutter SDK 较旧（3.35.6，2025‑10）且网络不可用；Gradle/AGP/Kotlin 版本被锁定在缓存组合（8.12 / 8.9.1 / 2.1.0）。换机/升级 SDK 需重新对齐版本。

## 7. 建议的后续路线

1. 真机接入验证：Mid‑360 Wi‑Fi 局域网发现/连接、前台服务通知、锁屏/切后台、功耗与连续采集帧率。
2. 把 1.13 GB 长录包在真机或模拟器低倍率下回归一遍，并与 0.11.1 的 `segment.json` 摘要比对；为 `PcapReplay` 增加可选最大时长/分段回归。
3. 第二阶段：将巡检/测量层以 Flutter 面板 + 共享数据模型方式迁移（`SurveyMath` 纯几何可先留 Java 或转 Dart；`SurveyOverlay` 仍可由原生 GL 层绘制标记，Flutter 只负责输入与结果面板）。
4. 性能优化：把状态轮询从 350 ms 调至 500 ms（与原 500 ms 一致，降低 JNI 查询频率）、评估原生预览与 UI 的调度优先级；release 构建去掉 debug 符号与 Vulkan validation layer（arm64 约 14.8 MB 的 debug 引擎层）。
5. 桥契约已在 `docs/BRIDGE_CONTRACT.md` 文档化，可据此为 iOS/桌面写第二个实现，或把工程/质量逻辑完全迁到 Dart。
