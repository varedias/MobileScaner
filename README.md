# MobileScaner · PointTrail — Mid-360 实时采集建图（Capture 融合版）

> **0.16.0+25** · Flutter 3.35.6 / Dart 3.9.2 · Android（arm64-v8a / x86_64）· **横屏 · Capture 风格浅色 UI**
> Capture 的采集 / 文件管理 / PCD 查看器 / 注册码 + PointTrail 的 C++ SLAM 算法，融合为一个**无服务器、无登录**的实时建图应用。

一句话：**Mid-360 UDP 数据 → 采集层 → 实时 SLAM → 同一个 PCD 查看器实时显示 → 保存 `L_<采集开始时间>_H.pcd`**；也可切换「保存录包」只保存 `L_<采集开始时间>_H.zz`（classic PCAP）。测试阶段可 **导入 `.zz` / `.pcap` 回放建图**（`导入测试` / 文件卡片「回放测试」）。完整架构、数据流、生命周期与限制见 **[`docs/FUSION_ARCHITECTURE.md`](docs/FUSION_ARCHITECTURE.md)**；本版验证记录见 **[`docs/evidence/0.16/verification.txt`](docs/evidence/0.16/verification.txt)** 与 [`docs/evidence/0.16/README.md`](docs/evidence/0.16/README.md)（含 Capture 参考截图对照），0.15 记录保留在 `docs/evidence/0.15/`。

> 0.14 及更早版本（PCAP 回放 + PCD 查看器、选型对比）保留在历史文档：[`CAPTURE_VIEWER_FUSION.md`](docs/CAPTURE_VIEWER_FUSION.md)、[`VIEWER_COMPARISON.md`](docs/VIEWER_COMPARISON.md)、[`SIMPLIFIED_CORE.md`](docs/SIMPLIFIED_CORE.md)。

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

> 完整记录：`docs/evidence/0.16/verification.txt`、`docs/evidence/0.16/README.md`；截图 01–13 与 Capture 参考截图对照均在该目录。

- **静态/测试（最终 0.16.0+25）**：`flutter analyze` **No issues found**；`dart format` 70 文件 0 改动；`flutter test` **200 passed**（acq 20 / live 21 / files+license 89 / engine 8 / task 18 / viewer 44）。
- **导入测试回放（最终 APK，2400×1080）**：
  - 建图页 `导入测试` → 系统 DocumentsUI（模拟器上系统选择器自身为竖屏，选完回横屏）选 `mid360_archive.zz`（本应用保存的 `.zz`，51,666 条记录）→ 自动导入、0.5× 回放；`sent 51,666 / 51,666`；结束**自动停止并保存** `L_20261224_075105_H.pcd`：**284,915 点 / 748 匹配 / 46.7 ms**、用时 00:47、tracked=true、pointReceived 46,856（99.5%）+ IMU 4,560；PCD **4,558,799 B**（`POINTS 284915`，SHA-256 `779f2e…1744382`）；结果卡为居中紧凑白卡（3 指标一行，`再次建图` + `查看地图` 无需滚动，截图 03），状态浮窗显示 `模式 回放测试` / `回放文件`（04）。
  - 另一次最终构建回放（`mid360_archive (2).zz`）：51,666/51,666，PCD 4,535,983 B / 283,489 点 / 756 匹配 / 72.8 ms，tracked=true。
  - `mid360_sample.pcap`（Capture 风格 PCAP，源端口 56300/56400）经选择器导入并回放 52,178/52,178 → 自动保存 `L_20261224_074628_H.pcd` 4,602,975 B（47,072/47,608 点=98.9%，IMU 4,570=100%，tracked=true）。
  - 文件页 `.zz` 卡片 3 点菜单 → `回放测试` 同样跑通（51,666/51,666 → 自动保存 PCD，266,281 点 / 719 匹配 / 127.6 ms，tracked=true）。
- **UI（Capture 风格横屏，最终 APK 截图 01–13）**：顶部四 Tab、首页左控制卡+右黑画布、实时回放 HUD（进度条/3 指标/绿-橙按钮）、紧凑结果卡、任务状态浮窗、PCD 后查看（Header + `数据概览` + 黑画布 + 浮动适配/显示）、浅色显示设置浮层、文件页（`回放测试` 仅 `.zz/.pcap`）、地图库、设置（注册码/关于两卡、无架构说明）、激活页（浅蓝灰底+蓝钥匙+大输入框）均实测；**注销注册码 → 激活页 → 重新输入 `246-813-579-D58` → 激活并回到应用** 实测通过，库文件保留。
- **0.15 延续验证**（同一采集/算法链路，见 `docs/evidence/0.15/`）：实时建图 0.5× 设备内回放 289,478 点 / 740 匹配 / 58.5 ms（PCD 4,631,807 B）；保存录包 1.0× `.zz` 67,540,008 B / 51,666 记录，与统计一致；分享调起 Android Sharesheet；无数据失败→重试；`.zz` 失败清理不完整文件。
- 内存：最终运行约 106–125 MB（`Unknown`），无 OOM/ANR/崩溃；0.14 ditredi 泄漏修复有效。
- **最终 APK**：`releases/mobilescaner-0.16.0-debug.apk` — **152,043,041 B**，SHA-256 `283A7C024E17ADDE7D4EC83134243D66D26EA2DE9D3DAB5DE0562DF860A32110`，versionCode 25 / 0.16.0，label **MobileScaner**，arm64-v8a + x86_64。`releases/SHA256SUMS.txt` 已更新。

### 已知限制（如实）

1. **模拟器 1.0× 实时建图不可用**：完整 10 Hz 数据在 3 GB SwiftShader 模拟器上，Java/SLAM 处理跟不上（0.15 1.0×：接收点包 52.6%，未跟踪失败；0.5×：99.7%，289,478 点跟踪）。导入回放固定 **0.5×** 就是为了在模拟器/测试机上稳定走通全链路；真机 10 Hz 尚未测，必要时把回环 UDP 换成 TCP 流控/零拷贝 ingest。
2. 未实现前台 Service/锁屏后台保活；采集中保持屏幕常亮；切 Tab 不中断任务，系统杀进程则中断（缓存 `.ptmap` 未做自动恢复 UI）。
3. 查看器显示设置不持久化；实时预览 1.5 s 快照，最终 PCD 完整。
4. 未在真实雷达/真机上重测；模拟器联调用真实录包 payload 回放（`tools/replay_pcap_to_udp.c` 设备内回放或应用内导入测试回放）。
5. **系统文件选择器（DocumentsUI）在模拟器上以竖屏打开**，选完返回应用横屏；这是系统外部界面，不受应用方向锁控制。系统选择器 + 导入 + 回放在设备上已手工跑通（`.pcap`/`.zz`）；分享已在 0.15 手工验证；重命名/删除由 widget 测试覆盖。
6. 回放测试为 **0.5×**（约 46 s 走完 22.85 s 录包）；不支持 pcapng / 非 Mid-360 端口数据（提示无有效数据）；回放时状态面板 `模式` 显示 `回放测试`。
7. 服务端/登录/用户系统已移除；注册码逻辑沿用 Capture（`_secretKey` 在源码中，后续可再改）。
8. `native/` 里旧回放/SDK 代码仍在（未删），新流程只用 external ingest；旧 0.14 独立回放 UI 已移除，由本轮「导入测试」回放取代。

## 6. Git / 上传状态（重要）

- 本地分支：`feature/live-capture-fusion`；**未推送**。`origin/main` 仍为 0.14.0 初始导入 `0304622`（见 [`docs/REPOSITORY.md`](docs/REPOSITORY.md)）。
- 按用户要求：**任何推送都必须经用户明确同意**；本轮没有 `git push`、没有 Release、没有 CI/hook 自动上传。本地提交仅用于保存工作进度。
- 本分支未提交 `build/`、`releases/` 大 APK（`releases/mobilescaner-0.16.0-debug.apk` 在本地磁盘，被 `.gitignore` 忽略）、`docs/evidence/0.1*/*.zz`、`tools/replay_udp.exe`（x86_64 测试二进制）及 `G:\NewCapture` 下其它目录。
- 本轮（0.16）同样仅本地提交，**没有 push**；提交信息见 `git log`（本地分支 `feature/live-capture-fusion`）。
