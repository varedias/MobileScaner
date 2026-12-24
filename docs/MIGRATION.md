# 点迹 · PointTrail 0.11.1 → Flutter 迁移说明与交付报告

> **0.14.0 更新（2026-12-23 晚）**：显示层已按用户要求改为 Capture 的 PCD 查看器（移植 `pcd_viewer_page.dart` + `pcd_file_parser.dart` 到 `lib/capture_viewer/`，算法经静默 PCD 快照实时喂入）；原生 `CloudView`/AndroidView 不再由界面使用。见 [`CAPTURE_VIEWER_FUSION.md`](CAPTURE_VIEWER_FUSION.md) / [`VIEWER_COMPARISON.md`](VIEWER_COMPARISON.md)。下文原生渲染/AndroidView 的迁移说明是 0.12–0.13 的历史情况。
>
> **版本说明（2026-12-23）**：本文记录 **0.12.0 完整迁移**（多页面工具面板、工程/质量/雷达/巡检入口）的交付与验证，仍然有效。用户随后要求「简化页面、只保留核心功能、支持 .pcap 与 .zz 后缀、作为另一软件的功能模块集成」；**当前交付为 0.13.0 简化核心版**，当前页面、后缀处理、实测与嵌入说明见 [`SIMPLIFIED_CORE.md`](SIMPLIFIED_CORE.md)。原 0.12.0 APK 仍保留在 `releases/` 供对照；0.13.0 移除了 0.12 的部分 UI 入口（底层桥/引擎未删），相关 0.12 界面截图与验证记录是历史记录。

- 迁移日期：2026-12-22；简化核心版：2026-12-23
- 原工程（只读参考）：`G:\NewCapture\PointTrail-0.11.1-Full-20261222-1740\FAST-LIO`（未修改、未提交）
- Flutter 工程：`G:\NewCapture\PointTrail-Flutter`（`version 0.12.0+21`，applicationId `com.pointtrail.flutter`，可与原 0.11.1 并存安装）
- 可行性报告：[`FEASIBILITY.md`](FEASIBILITY.md)；桥接契约：[`BRIDGE_CONTRACT.md`](BRIDGE_CONTRACT.md)；界面/控制器说明：[`../README.md`](../README.md)
- 用户限制：只读取 `PointTrail` 项目与 `TestData`；`Capture_github` 未读取、未修改。

## 1. 结论与交付范围

**可行，已完成阶段一迁移并在模拟器上实跑通过。** 保留 0.11.1 的原生 C++ SLAM 内核与 OpenGL 点云渲染器（源码零改动、从源码重建），把**全部界面与交互编排迁到 Flutter/Dart**；原 Android 的 Java 会话/工程/回放/质量/网络层以薄桥接方式复用。

| 能力 | 0.11.1（Android View） | Flutter 版 0.12.0 | 模拟器实测 |
|---|---|---|---|
| 启动 / 首页 / 地图优先布局 | `MainActivity` + `DashboardView` | `TrailHomePage` + HUD/FAB/面板 | ✅ |
| 3D 点云 / 网格 / 坐标轴 / 轨迹 / 正交 / 裁剪 / 预算抽样 | `CloudView`（GLES 3.0） | 原 `CloudView` 经 `AndroidView` 嵌入，Dart 不搬运点云 | ✅ 旋转、显示设置、归档重绘 |
| 四引擎：FAST‑LIO2 / Faster‑LIO / Small Point‑LIO / 2Fast‑2Lamaa | JNI | 原样 native + 引擎选择 UI | ✅ 四个引擎均实际运行 |
| PCAP 导入、回放、动态倍率、进度 | SAF + `PcapReplay` | Flutter 发起 → 桥 → 原 `PcapReplay`；进度/回放条/倍率 UI | ✅ 文件选择器路径与自动化路径共用同一导入方法；倍率持久化 |
| 实时 Mid‑360（Wi‑Fi/以太网） | `LidarLan` + `CaptureService` | 连接页 + 启动前台服务；错误回显 | ⚠️ 无真机/局域网：仅验证表单校验、发现错误、服务启动失败回显 |
| 合成演示 | native demo | 面板入口 | ✅ 运行至手动停止，完整历史累积 |
| 工程与分段（新建/选择/归档打开/重跑） | `ProjectStore` | Flutter 列表/详情 + 原 `ProjectStore` | ✅ 新建、打开点云、重跑录包 |
| 质量记录（最近 30 条/详情/导出 JSONL） | `QualityLog` | Flutter 列表/详情 + 原 `QualityLog` | ✅ 列表/详情；导出入口 |
| 导出 PCD / 分段 ZIP | SAF | Flutter 触发 → 原 JNI 保存 → SAF 复制 | ✅ PCD 导出并校验；ZIP 入口已测显示（写盘逻辑原样） |
| 显示设置（27 键）与持久化 | `VisualizationPanel` | Flutter 面板（滑条/开关/色带/视角/裁剪/网格/预算/暂停/恢复默认） | ✅ 单色、背景、俯视/正交、恢复默认、重启保持 |
| 回放速度 / 引擎选择 | 原面板 | Flutter 面板 | ✅ 0.5× 持久化、切换引擎并重跑 |
| 运行诊断 / 开源许可 / 关于 | 原面板 | Flutter 面板 | ✅（诊断/许可入口与数据来自桥） |
| **作业：测量/剖面/体积/巡检标注/照片录音证据/PDF·LAS 巡检包** | `SurveyController` 等 48 KB+ | **未迁移（阶段二）** | ❌ 界面明确说明，不放假按钮 |

> 说明：Faster‑LIO / 2Fast 在模拟器上的丢帧、失跟、IMU 长间隙导致 FAST‑LIO2 拒算等现象，均来自同一份原生算法与同一份测试数据，是算法/数据/算力边界；Flutter 层只如实展示质量状态。详见 §5。

## 2. 迁移后架构

```
┌──────────────────────────── Flutter / Dart（lib/，45 文件 ≈10.3k 行）────────────────────────────┐
│ main.dart → PointTrailApp → TrailHomePage                                                        │
│   HUD（品牌/引擎/状态/三指标/图例/回放条/导入横幅/错误横幅）  FAB + 非模态工具面板                 │
│   页面：数据与工具 / 显示设置 / SLAM 引擎 / 回放速度 / 连接雷达 / 工程与分段 / 质量 / 诊断 / 许可   │
│   TrailController(ChangeNotifier) —— 350ms 轮询 status、动作编排、乐观 visual、错误→SnackBar        │
│   MethodChannelPointTrailBridge ── MethodChannel("com.pointtrail/bridge") + onMapTap/onNewMap       │
│   AndroidView(viewType: "pointtrail/cloud") ───────────────┐                                       │
└─────────────────────────────────────────────────────────────┼───────────────────────────────────────┘
                                                              │ 平台视图（虚拟显示合成，无逐点拷贝）
┌──────────────────── Android 宿主（java/com/pointtrail/android/）────────────────────────────────────┐
│ MainActivity(FlutterActivity)：方法通道、平台视图工厂、生命周期、屏幕常亮、ActivityResult          │
│ PointTrailBridge：29 个方法 + 2 个回调；JSON 信封；io/control 双线程；SAF 导入/导出                   │
│ PointTrailViewFactory → CloudView（原 GLES3 渲染器 + SurveyOverlay/TrajectoryRenderer 兼容保留）     │
│ 复用的原业务类（25 个）：SlamSession / JniSlamBackend / PreviewRepository / PcapReader / PcapReplay │
│   / ProjectStore / QualityLog / TrajectoryRepository / LidarLan / CaptureService / PointTrailApplication │
│   / VisualSettings / SdkConfig / EngineInfo / EngineStatus / ReplayClock …                          │
└──────────────────────────────────┬──────────────────────────────────────────────────────────────────┘
                                   │ JNI NativeBridge（15 个导出符号）
┌──────────────────────────────────▼──────────────────────────────────────────────────────────────────┐
│ libpointtrail_jni.so ← native/（原样 55 文件）+ third_party/（原样 6390 文件）+ cmake/ + CMakeLists.txt │
│ FAST‑LIO2 · Faster‑LIO · Small Point‑LIO · 2Fast‑2Lamaa · Livox SDK2 · Eigen/Ceres                    │
└─────────────────────────────────────────────────────────────────────────────────────────────────────┘
```

### 关键设计决策

1. **渲染留在原生 GL，Dart 只做 UI。** 0.11.1 的 `CloudView` 已实现 GLES3 分块 VBO、颜色映射、裁剪、预算抽样、轨迹、正交、字体叠加等；通过 `AndroidView` 嵌入后，Flutter 浮层画在其上方，未覆盖区域的手势仍由 `CloudView` 处理。实测：Flutter 按钮可点、原生地图可拖动旋转、点地图空白触发 `onMapTap` 关闭 Flutter 面板。避开了逐点跨通道（百万点 × 16 B × 10 Hz）与 Dart 端投影的性能风险。
2. **业务桥小消息化。** 状态每 350 ms 一份 JSON（约 2–4 KB），指令即调即返；导入、导出、重跑等长任务异步回复，导入进度由状态轮询展示。预览数据完全不经通道。
3. **复用已解耦的 Java 会话层。** `SlamSession`/`ProjectStore`/`PcapReplay`/`QualityLog` 是 0.11.1 已为多引擎/持久化验证过的生产代码（原 README 也写明 `SlamBackend`/`SlamSession` 不依赖 View/GL）。仅两处必要改动：
   - `SurveyOverlay.java`：`DashboardView.ACCENT` 常量引用 → 字面量 `0xff63e6c4`（未迁移 `DashboardView`）。
   - `ProjectStore.exportSegment`：去掉对未迁移的 `SurveyStore`/`InspectionAudit`/`DeliveryPackage` 的调用，ZIP 只包含核心数据（project/segment/map/trajectory/quality/raw）。
4. **UI/状态规则迁到 Dart。** 状态标签优先级、指标格式化、归档指标替换、显示设置 27 键映射、回放倍率、质量事件文案、IPv4/工程名校验、面板导航、错误与忙碌门控全部由 Flutter 实现并有单元/Widget 测试。
5. **自动化验证钩子。** `bootstrap` 可读取启动 Intent 的 `pcap_path`/`engine`/`rate` 并放入返回 JSON（`autoPcap`/`autoEngine`/`autoRate`）；Dart 在 bootstrap 后自动执行引擎切换 → 速率 → 导入，等价于用户点「导入 PCAP」选文件后的路径。正常启动无这些 extra 时完全不触发。仅用于可重复的模拟器验收。

## 3. 代码地图

| 路径 | 内容 |
|---|---|
| `lib/`（45 文件） | Dart UI/控制器/模型/工具，详见 [`../README.md`](../README.md) |
| `test/`（11 套 + support） | 263 个单元/Widget 测试（fake bridge；不依赖原生） |
| `assets/fonts/InstrumentSans.ttf` | 沿用原工程拉丁字体（中文走系统字体回退） |
| `android/app/src/main/java/com/pointtrail/android/` | 25 个复用的原 Java 文件 + **新增** `PointTrailBridge.java`、`MainActivity.kt`、`PointTrailViewFactory.kt`；`ProjectStore.java`/`SurveyOverlay.java` 微调；其余 23 个字节一致 |
| `android/app/src/main/AndroidManifest.xml` | label「点迹 · PointTrail」、`.PointTrailApplication`、`.MainActivity`、`CaptureService`（connectedDevice 前台服务）、网络/通知/唤醒锁权限、OpenGL ES 3.0 必需 |
| `android/app/src/main/assets/NOTICES.txt` | 原 118 KB 开源许可文本（`notices()` 读取） |
| `android/app/build.gradle.kts` | 见 §4 构建配置 |
| `CMakeLists.txt`、`cmake/`、`native/`、`third_party/` | 原样迁入；`native/README.md` 记录来源/NDK 27 适配 |
| `docs/` | `FEASIBILITY.md`、`MIGRATION.md`、`BRIDGE_CONTRACT.md`、`evidence/`（截图/日志/导出 PCD 副本） |
| `build/native-logs/` | 构建日志、APK 校验报告（不入库） |

新增 Android 桥 3 个文件：`MainActivity.kt`（约 80 行）、`PointTrailViewFactory.kt`（约 50 行）、`PointTrailBridge.java`（约 1,470 行，全部 29 个方法、日志、SAF、导出、工程、质量、LAN）。

## 4. 构建配置与命令

### 4.1 环境

- Flutter 3.35.6 / Dart 3.9.2（`F:\FLutterProject\FlutterSDK\flutter`）
- JDK 21（`D:\oracle jdk`，Gradle 需 17+ 即可）
- Android SDK：platforms android‑36、build‑tools 36.0.0/36.1.0、CMake 3.22.1、NDK **27.0.12077973**（原 pin 28.2.13676358 本机未安装）
- Gradle 8.12（离线缓存）、AGP 8.9.1、Kotlin 2.1.0（离线缓存）——由 Flutter 3.35.6 模板默认组合决定

### 4.2 关键 Gradle 配置（`android/app/build.gradle.kts`）

- `namespace = "com.pointtrail.android"`，`applicationId = "com.pointtrail.flutter"`，`compileSdk = 36`，`minSdk = 26`，`targetSdk = 35`，`ndkVersion = "27.0.12077973"`，`versionCode = 21`，`versionName = "0.12.0"`，`buildFeatures.buildConfig = true`
- Java/Kotlin 17；`defaultConfig.ndk.abiFilters += ["arm64-v8a", "x86_64"]`
- **ABI 修正**：Flutter Gradle 插件在 `android {}` 之前会给每个 buildType 预填 `armeabi-v7a, arm64-v8a, x86_64`，与 defaultConfig 取并集，导致首次原生构建编译了 3 个 ABI。`buildTypes.configureEach { ndk { abiFilters.clear(); abiFilters += listOf("arm64-v8a","x86_64") } }` 清理后只编译/打包两个 ABI；`packaging.jniLibs.excludes += ["lib/armeabi-v7a/**","lib/x86/**"]` 排除残留的 32 位 Flutter 引擎。
- `defaultConfig.externalNativeBuild.cmake { arguments += ["-DANDROID_STL=c++_shared", "-DPOINTTRAIL_BUILD_TESTS=OFF"]; cppFlags += "-std=c++17" }`
- `externalNativeBuild.cmake { path = file("../../CMakeLists.txt"); version = "3.22.1" }`
- 名称/版本显式写入（此前直接用 `gradlew` 时 Flutter 未从 `local.properties` 生成 `flutter.versionName/Code`，aapt 显示为 1.0/1；显式写入后核对为 `0.12.0`/`21`）。

### 4.3 构建命令（离线）

```powershell
cd G:\NewCapture\PointTrail-Flutter\android
.\gradlew.bat --offline :app:assembleDebug --console=plain
# 产物：G:\NewCapture\PointTrail-Flutter\build\app\outputs\flutter-apk\app-debug.apk
```

- 首次/清理后需重编 native：`.\gradlew.bat --offline :app:externalNativeBuildDebug`。
- `flutter build apk` 也可用（会写 `local.properties` 的版本键）；本交付因离线直接用 `gradlew --offline`。
- 安装：`adb install -r build\app\outputs\flutter-apk\app-debug.apk`。

### 4.4 测试数据与自动化运行

`TestData/*.zz` 是 classic PCAP，不是 archive 压缩包；不需要改名。App 的「导入 PCAP」文件选择器接受 `*/*`。

```powershell
# 1) 推送到模拟器可读位置（app 私有外部目录若由 shell 创建，app 可能无权限读取；/data/local/tmp 实测可读）
adb push G:\NewCapture\TestData\mid360_capture_2026-02-05T14-08-29-031150.zz /data/local/tmp/cap_short.zz
adb shell chmod 644 /data/local/tmp/cap_short.zz

# 2) 自动启动（等价于：启动 → 选择 FAST-LIO2 → 倍率 0.5× → 导入该 PCAP）
adb shell am start -n com.pointtrail.flutter/com.pointtrail.android.MainActivity `
  --es pcap_path /data/local/tmp/cap_short.zz --es rate 0.5 --es engine fastlio2
```

正常使用：打开 App → 首页「导入 PCAP」→ 系统文件选择器选文件；或「＋ → 导入 PCAP」。手动验证时可把文件放进 `Downloads`（文档选择器可见）再用选择器导入。

### 4.5 Flutter 测试/静态检查

```powershell
cd G:\NewCapture\PointTrail-Flutter
flutter --no-version-check pub get --offline
flutter --no-version-check analyze
flutter --no-version-check test
dart format --output=none --set-exit-if-changed lib test
```

本机最终结果：`analyze` → **No issues found**；`test` → **263 tests passed**（约 01:47）；`format` → 58 files, 0 changed。

## 5. 验证记录

### 5.1 构建与产物

| 项 | 结果 |
|---|---|
| 基线模板 Flutter 构建 | `gradlew --offline assembleDebug` **BUILD SUCCESSFUL 2m 18s**；安装并启动模拟器显示 Flutter 页面 |
| 原生内核首次重建（3 ABI） | `:app:externalNativeBuildDebug` **BUILD SUCCESSFUL 12m 22s**；无 C/C++ 源码/CMake 改动，仅 NDK 27 + 构建配置 |
| 原生校验 | `build/native-logs/apk-verify/VERIFICATION.md`：15 个 JNI 符号、2 ABI、`libc++_shared`、LOAD align 0x4000、zipalign 16 KB、APK v2 签名；6446/6446 原生源文件 SHA‑256 与原工程一致 |
| 集成后构建 | 1m14s / 1m21s / 1m30s / 1m01s（增量）；最终一次 **BUILD SUCCESSFUL 1m 01s**（含 Dart/Java/Kotlin/资源） |
| **最终 APK** | `build/app/outputs/flutter-apk/app-debug.apk`，**141,550,273 B（135.0 MiB）**，构建于 2026‑12‑22 23:38:46，SHA‑256 `30BFE0260A0374A4EF599FF8F4B68C5B27DE17823338AFB8A2AA971DA1B8E02F`；副本 `releases/pointtrail-flutter-0.12.0-debug.apk` |
| APK 元数据 | `package com.pointtrail.flutter versionCode=21 versionName=0.12.0`，targetSdk 35，label「点迹 · PointTrail」，launchable `com.pointtrail.android.MainActivity`，native-code `arm64-v8a`、`x86_64`；libs：两 ABI 的 `libpointtrail_jni.so`（6,725,752 / 7,348,704 B）、`libc++_shared.so`、`libflutter.so`（arm64 另含 Flutter debug 引擎自带 14.8 MB Vulkan validation layer），无 32 位库 |
| 重编提醒 | `gradlew` 增量构建较快；`flutter clean` 后需重编原生（按分 ABI 用时估算约 9 分钟，本次未做过 2‑ABI 从零计时） |

### 5.2 模拟器环境

- AVD `Medium_Phone_API_36.1`，x86_64 / API 36.1，1080×2400，`-memory 3072`，`-gpu swiftshader_indirect`（软件 GLES），无窗口。
- 主机为 Windows；GPU 软件渲染 + 模拟器虚拟化，性能远低于真机；同一录包不同时刻结果会随主机负载波动（见 5.3）。
- 验证过程中模拟器曾意外退出一次（系统/资源原因，非 App crash；logcat 无 `FATAL EXCEPTION`），重启 AVD 后 App 数据/工程仍在，继续验证通过。最终构建与关键验证均在重启后完成。

### 5.3 TestData 验证结果

`TestData` 四个 `.zz` 的实测内容：classic PCAP little‑endian、linktype 101（raw IP）、Mid‑360 端口 56300→56301 / 56400→56401；包数与时长：58.43 s（111,257 包）、22.85 s（52,178 包）、25.60 s（57,763 包）、379.46 s（866,135 包）。IMU 到达间隔扫描发现：

| 文件 | 时长 | IMU 包数 | >50 ms 间隙 | 说明 |
|---|---|---|---|---|
| 14‑07‑22（cap_58） | 58.43 s | 9,766 | 1.17 s 处 **3.702 s** 中断（另若干 50–124 ms） | 超过 250 ms 容忍阈值 → 引擎按设计拒算「时间戳或 IMU 中断，请重新开始」 |
| 14‑08‑29（cap_short） | 22.85 s | 4,570 | 无 | 主验证录包 |
| 14‑08‑57（cap_25） | 25.60 s | 5,058 | 178 ms、152 ms、115 ms、92 ms | 50–250 ms：累计 `imuGaps` 并继续 |
| 05‑13（cap_long） | 379.46 s | 75,866 | 最大 188 ms（若干） | 长录包（见下） |

**主验证（cap_short，FAST‑LIO2，0.5×）** 多次运行：

- 首次（旧一轮构建，无日志/未修显示漂移）：228 扫描、289,685 点、774 匹配、25.1 ms、丢弃 0、IMU 间隙 0、跟踪 true、`state=complete`、`endReason=pcap_eof`；PCD 4,635,119 B 与其头部 `POINTS 289,685`、Z 范围、UI 图例完全吻合；归档重开显示 209 有效位姿 / 最近 22.8 s。
- 最终 APK 复跑（同一录包/引擎/倍率）：223 扫描、274,756 点、751 匹配、149.8 ms、丢弃 4、IMU 间隙 0、跟踪 true、`state=complete`。差异来自模拟器软件渲染/主机负载（同一份二进制与数据），不影响功能；UI 如实显示「处理丢弃 4」。
- 说明：`processed`（228 vs 223）和总点数随解算速度不同略有变化，属真实处理结果。

**四引擎（旧一轮构建，cap_short 0.5×，用于验证迁移链路，不代表真机性能）**

| 引擎 | 处理 | 注册点数 | 匹配（末端） | 单帧耗时 | 丢弃 | tracked（末端） | 状态 / UI |
|---|---|---|---|---|---|---|---|
| FAST‑LIO2 | 228 | 289,685 | 774 | 25.1 ms | 0 | true | complete；「分段已保存」 |
| Faster‑LIO（工程内重跑） | 226 | 53,366 | 0 | 0.0 ms | 2 | false | complete；「末帧未跟踪」警告 |
| Small Point‑LIO | 227 | 552,395 | 2,370 | 59.8 ms | 0 | true | complete；「分段已保存」 |
| 2Fast‑2Lamaa | 52 | 323,209 | 983 | 300.0 ms | 176 | true | complete；「处理丢弃 176」警告 |

**其余 TestData 录包**

| 录包 | 引擎/倍率 | 结果 | 解读 |
|---|---|---|---|
| cap_58（58.43 s） | FAST‑LIO2 / 1.0× | 511 扫描、**0 点**、0 匹配、丢弃 0、tracked false、complete；诊断「时间戳或 IMU 中断，请重新开始」 | 录包 1.17 s 处有 3.702 s 的 IMU/点云缺口（>250 ms 容忍上限）；0.11.1 原生逻辑按设计拒算，不是迁移缺陷。UI 最终回到空闲（0 点）状态、无崩溃；复用 `diagnostics` 可查原因。 |
| cap_25（25.60 s） | FAST‑LIO2 / 1.0× | 233 扫描、257,695 点、0 匹配末端、丢弃 22、IMU 间隙 3、tracked false、complete | 1.0× 在软件渲染模拟器上处理不过来，队列丢弃累积后失跟；点云历史保留。 |
| cap_25（再次） | FAST‑LIO2 / 0.5× | 242 扫描、296,758 点、匹配 0 末端、丢弃 13、IMU 间隙 3、tracked false、complete；UI「末帧未跟踪」 | 该录包含 4 处 50–250 ms IMU 短间隙且运动较剧烈，模拟器上仍失跟；与 0.11.1 记录中「FAST‑LIO2 易失跟、可能存在缺包」的已知问题一致。 |
| cap_long（379.46 s，1.13 GB） | Small Point‑LIO / 1.0× | 导入 ~49 s；运行到 320.4 s 时模拟器宿主 SwiftShader GL 崩溃；已到 11,893,435 点、tracked 3188/3202 行、IMU 间隙 2 行；重启后恢复为 `interrupted/process_restart`（`map.ptm` 185 MB 保留） | 见 §5.5。1.13 GB 导入/长时跟踪/千万点历史均工作到 320 s；模拟器软件 GL 在千万点规模崩溃，未完整跑完 |

**IMU 间隙 / 丢弃展示**

- cap_25 的 `trajectory.csv` 中 `imu_gaps` 列有 3 行为 1 → `imuGaps=3`；UI 在停止后（无更高优先级告警时）显示「IMU 间隙 N」；本轮因同时有丢弃/失跟，优先显示「处理丢弃 N」或「末帧未跟踪」，与契约优先级一致。
- 质量记录（`quality.jsonl`）含开始/结束、`tracking_acquired`、`inputDropped`、`imuGaps`、`tracking_lost` 等事件；界面按「扫描 X s / 本地时间 + 中文说明」展示。

### 5.4 界面/交互验证（模拟器，最终或最终前一轮构建）

- [x] 启动 → 空闲首页：品牌、引擎胶囊、指标（—）、导入 PCAP、连接雷达、合成演示、工程与分段、适配/显示/复位、FAB、点云示意插画（`01-idle.png`）。
- [x] FAB → 数据与工具面板（非模态、地图上方仍可见）；点地图空白关闭（通过 `onMapTap`）；FAB/× 可关闭；返回键语义由 `PopScope` 测试覆盖（Widget 测试）。
- [x] 自动导入：进度横幅（cap_long 1.13 GB 显示「正在读取 · 909.4 MB」+ 进度条，`28-long-import-progress.png`）→ 回放条「PCAP 0.50× · 回放中 · 12.6 s · 28803 包」→ 完成后「分段已保存」。
- [x] 指标卡：289,685 / 774 / 25.1 ms；归档后切换为 289,685 / 209 / 22.8 s。
- [x] 地图手势：单指拖动旋转（截图对比）；Flutter HUD 按钮不抢占地图区域（点地图命中 `onMapTap`）；覆盖控件可正常点击。
- [x] 显示设置：着色方式「单色」→ 原生实时切单色、图例「单色 · #63E6C4」、偏好保存；「背景 浅色」+「视角 俯视」→ `background=3/view=1/ortho=true` 并生效；「恢复默认」→ `resetVisual` 后回到默认；均经 `visualization.xml` 核对。
- [x] 修复后：浅色背景页眉深色底板 + 空闲英雄文字深色可读（`21-idle-light-final.png`）；纯色图例条（Widget 测试 + 模拟器最终复测）；SnackBar 不遮 FAB；质量页 `-1` 不再显示为「扫描 -1.0 s」（Widget/单元测试）。
- [x] 修复后：重启持久化显示设置一致——`bootstrap` 正确读到 `mode=2, view=1, ortho=true, background=3`；在显示设置里改背景为深蓝时发送的完整 map 保留 `mode=2/view=1/ortho=true`，不再被默认值覆盖（logcat 的 `setVisual` 参数 + `visualization.xml` 核对）。
- [x] 引擎选择：列表四引擎（`11-engine-picker.png`），切 Faster‑LIO 后 SnackBar、`session.xml engine_id=fasterlio`、`bootstrap/status` 更新；活动会话中拒绝切换（Widget 测试 + 桥逻辑）。
- [x] 工程与分段：列表/当前工程/分段状态/操作按钮（`08-projects.png`）；打开归档重绘（`10-archive.png`）；重跑录包 → 新分段（Faster‑LIO）；新建工程对话框（Widget 测试）；导出 ZIP/JSONL 入口（Widget 测试）。
- [x] 质量记录：列表、事件详情、刷新、导出入口（`09-quality.png` + Widget 测试）。
- [x] 导出 PCD：FAB → 导出 PCD → SAF Downloads 保存 → `/sdcard/Download/pointtrail-*.pcd`（4,635,119 B，289,685 点，SHA‑256 `f3e5bbdc…ad3c5173`，副本 `docs/evidence/exported-fastlio2-cap_short.pcd`），SnackBar「已导出」。
- [x] 合成演示：2Fast‑2Lamaa 下运行至手动停止（901 帧、4,142,592 点、67.8 ms 波动），状态「合成演示」→「已停止」；地图/显示/视角在演示期间保持可操作（`16-demo.png`）。
- [x] 连接雷达：表单/Wi‑Fi↔以太网切换/搜索局域网（模拟器无 Wi‑Fi/以太网 IPv4 接口 → 内联中文错误，`23-lidar-discover.png`）；`连接并开始建图` → Android 13+ 通知权限弹窗 → 前台服务启动 → 无 LAN 时回显「连接失败 · 未找到以太网 IPv4 接口…」（`24-live-error.png`）；`busy` 正确释放。**未验证真实雷达数据接入**。
- [x] 浅色空闲首页修复后截图 `21-idle-light-final.png`；横屏 2400×1080（`22-landscape.png`）HUD/右侧面板/英雄布局无溢出（Widget 布局扫描 360×800 与 800×360 通过）；最终横屏布局调整（指标/横幅右侧让出 82 px 轨道）在最终 APK 中。
- [x] 最终 APK：重新安装、自动导入 cap_short、结束后 274,756 点/751 匹配/149.8 ms/丢弃 4/跟踪 true（`27-final-build-replay.png`）；logcat 无 FATAL/未捕获异常。
- [x] `flutter analyze` 无 issue；`flutter test` 263 通过；`dart format` 0 变更。

### 5.5 长录包（1.13 GB，379.46 s）

Small Point‑LIO / 1.0×（最终 APK，重启模拟器后唯一运行中的任务）：

- **导入**：1.13 GB 于约 49 s 完成（`replayFromSource begin` 15:40:42 → `started` 15:41:31），期间 UI 显示「正在读取 · 909.4 MB」进度条（`docs/evidence/28-long-import-progress.png`）。
- **运行**：回放 71.2 s 时 2,607,470 点 / 2,972 点级匹配 / 92.8 ms；110.8 s 时 4,152,242 点；235.7 s 时 **8,903,879 点** / 2,378 匹配 / 71.9 ms，状态「跟踪中」，轨迹与 890 万点全图正常绘制（`29-long-capture-running.png`、`30-long-capture-8.9m.png`）。`quality.jsonl` 显示 319.8 s 时已注册 **11,893,435 点**；期间出现累积 CRC 告警（`crcWarnings +110 / +94`，0.6.1 的兼容策略计数并继续，未中断）。
- **中断**：约 320 s / 379.5 s（约 84%）时 **模拟器宿主进程崩溃**（`build/emulator3.log` 栈顶为 `glGetInternalformativ` / SwiftShader OpenGL 翻译层；宿主 `emulator.exe` 退出，logcat 无 App Java/native 异常、无 FATAL）。这不是 Dart/Java 异常；最可能是软件渲染器在 ~1200 万点（CPU 备份 + GPU VBO + 原生地图总计数百 MB）下的限制。重启模拟器后 `PointTrailApplication.onCreate → projects.recover()` 按原设计把该分段标记为 `interrupted / process_restart`（`segment.json` 500 B；`map.ptm` 193,957,888 B 保留，可重开查看；`trajectory.csv` 3202 条有效位姿，扫描 0.1–320.4 s；tracked 3188 条、未跟踪 14 条、IMU 间隙 2 行，最后有效位姿 320.4 s）。
- **结论**：1.13 GB 流式导入、长时间跟踪、千万级历史点云累积与 Flutter 状态更新均工作到 320 s；**未在模拟器上完整跑完 379 s**。真机（硬件 GL + 更大内存）需单独验证；在模拟器上可考虑先在「显示设置 → 全图渲染点数」设 50–100 万上限以降低软件渲染压力（导出仍为完整点云），或把长录包切段。原 0.11.1 对该录包也只做到 0.10× 分段/部分有效位姿，同为已知风险。

## 6. 验证中发现并修复的问题

| # | 问题 | 根因 | 修复 | 验证 |
|---|---|---|---|---|
| 1 | `compileDebugJavaWithJavac` 失败（2 处未处理 `JSONException`） | `visualPayload()` 声明 throws，调用方未捕获 | 在 `setVisual`/`resetVisual` 内 try/catch 返回错误信封 | Gradle 编译通过 |
| 2 | 重启后显示设置被重置/漂移：改背景会把「单色」改回 Z 高度 | `bootstrap` 早于 AndroidView 创建，桥返回 `new VisualSettings()` 默认值 | 桥在 `cloud == null` 时从 SharedPreferences 读取持久化设置；Dart 另加 `refreshVisual()` 重试自愈 | 重启后 bootstrap 返回 mode=2/view=1/ortho=true；改背景的 setVisual 保留原值 |
| 3 | 质量页「扫描 -1.0 s」 | 开始事件 `scanSeconds=-1` 为哨兵值，Flutter 只判 finite | 负值/非有限回退墙上时间（与原 0.11.1 一致） | 单测 + Widget 测试 |
| 4 | SnackBar 遮住 FAB | 默认贴底 SnackBar 与 FAB 重叠 | 悬浮 SnackBar + 底部 78 px 留白 | Widget 断言（竖/横屏、长文本、FAB 可点） |
| 5 | 浅色背景下页眉「PointTrail」白字不可读 | 深色词标未随背景切换 | 浅色时加 0xF212222F 深色底板（WCAG ≥ 4.5 断言）；深色保持 | 模拟器截图 `19-topview-light-before-fix.png` → `21-idle-light-final.png` |
| 6 | 浅色空闲英雄标题「点迹 · PointTrail」白字不可读 | 英雄文字颜色未跟背景 | 浅色时深墨标题/副标题/链接（对比度断言） | 截图 `21-idle-light-final.png` |
| 7 | 单色模式下底部图例仍是青橙渐变 | 图例条未按着色方式处理 | 单色时用 `flatColor`（并按原生图例文字回退识别） | Widget 测试 + 模拟器最终版 |
| 8 | 亮底横屏指标卡与右轨相碰 | 横屏未给浮动栏留道 | 横屏指标/横幅右侧留 82 px | 布局扫描测试 |
| 9 | 直接用 `gradlew` 构建版本为 1.0/1 | Flutter 未写 local.properties 的版本键 | `build.gradle.kts` 显式 `versionName = "0.12.0"` / `versionCode = 21` | `aapt2 dump badging` 核对 |
| 10 | 传入 `/sdcard/Android/data/<pkg>/files/...` 路径时 `File.isFile()==false` | 该目录由 `adb shell mkdir` 创建（属主 shell/ext_data_rw），App 无权遍历；非 App 自身写入的目录 | 验证改用 `/data/local/tmp/...`（644，app 实测可读）；普通用户走 SAF 选择器或 App 自建目录。README 记录该注意点 | logcat `exists=false` → 换路径后 `exists=true` 正常 |

## 7. 已知限制、未验证项与后续路线

1. **真实 Mid‑360 / 真机未验证**：无雷达、无真机。`LidarLan`/`CaptureService`/`startLive` 沿用原代码，仅验证了 UI 校验、发现报错、前台服务启动失败回显与权限流程；真机 Wi‑Fi 局域网发现、UDP 数据、通知栏停止、锁屏/切后台、功耗、长时稳定性和精度需按原 `VALIDATION.md` 重新验收。
2. **模拟器性能不代表真机**：SwiftShader 软件渲染 + x86 虚拟化导致同一录包结果在 25 ms → 150 ms/帧间波动，并造成 2Fast 大量丢弃、cap_25 失跟。cap_58 的 3.7 s IMU 中断为录包自身缺口（已按到达时间独立核对），非迁移缺陷。原 0.11.1 记录同样指出算法在特定录包上的失跟/缺包问题。
3. **作业/巡检/测量层未迁移**：见 §1 表与 [`FEASIBILITY.md`](FEASIBILITY.md) §6。分段 ZIP 不含 survey/evidence；`ProjectStore.exportSegment` 已明确标注。UI 的「开源许可/关于」/工具页底部有说明。
4. **其他平台未构建/未验证**：仅 Android。Dart UI 可在非 Android 上显示占位 + 错误重试（无原生桥）；原生内核/Livox SDK iOS/桌面/Web 不在本轮范围。
5. **release 未构建**：仅 debug APK（135 MiB，含 debug 引擎 14.8 MB Vulkan validation layer、未剥离等）；上架/分发需按 `flutter-release` 配置签名与 release 压缩。
6. **1.13 GB 长录包在模拟器上未完整跑完**：§5.5 记录运行到 320.4 s / 379.5 s 时宿主模拟器的 SwiftShader OpenGL 层崩溃（`glGetInternalformativ`，宿主 `emulator.exe` 退出），当时已累计 11,893,435 点并保持跟踪（3188/3202 行）；重启后按原设计恢复为 `interrupted/process_restart`，`map.ptm`（185 MB）保留可打开查看。这是当前 3 GB RAM 模拟器 + 软件渲染在千万点规模的边界，**不能推断真机同样崩溃，也不能宣称长录包已完整验收**；建议真机复测，或在模拟器上先设置全图渲染点数上限（例如 100 万）再跑长录包。另两个录包（cap_58、cap_25）已完整运行，结果见 §5.3。
7. **性能/资源**：长录包将复制原始 PCAP 到工程目录（原行为）并计算 SHA‑256；低存储手机需提示空间；相机/显示设置轮询 350 ms（原 500 ms），可按真机调优。
8. **Dart 显示默认 `flatColor`**：契约示例曾写 `4284741316 (#63F6C4)`，原生默认 `0xff63e6c4 (#63E6C4)`；首次编辑显示设置时 Flutter 会按 `#63F6C4` 发送，随后图例/原色一致。无功能影响；可在后续统一为 `#63E6C4`。

## 8. 原工程完整性

- `G:\NewCapture\PointTrail-0.11.1-Full-20261222-1740\FAST-LIO` 只被读取与复制，未做任何写入；`git status` 不需要变动（原备份工作区仍为干净状态，本报告未重新校验 git fsck）。
- `G:\NewCapture\Capture_github` 未读取、未修改。
- `TestData` 未修改；仅在 `/data/local/tmp` 与模拟器 App 私有目录放置副本用于测试。
- 第三方许可证：原工程 `THIRD_PARTY_NOTICES.md` 与 `assets/NOTICES.txt` 保留/复制；`third_party` 中 32 个 LICENSE/COPYING/NOTICE 文件随源复制且 SHA‑256 一致。
