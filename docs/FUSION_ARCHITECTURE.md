# MobileScaner 融合架构（Capture 采集/文件/PCD/注册码 + PointTrail SLAM）

- 版本：**0.15.0+24**（`feature/live-capture-fusion` 分支；本轮**不推送** GitHub，推送须用户明确同意）
- 日期：2026-12-24
- 起点：0.14.0 的「实时建图渲染」仍是用 PCD 快照回放历史录包；本轮把 **Capture 的 UDP 采集**、**PointTrail 的 C++ SLAM**、**两者共用的 PCD 查看器**真正串成一条实时链路，并按用户给出的 6 个模块重组整个 Flutter 应用。
- 原 Capture 应用（`G:\NewCapture\Capture_github\WithoutRealtime\Mid360_Pcap_Capture`）保持只读；0.15 是融合后的新实现，留在 `G:\NewCapture\PointTrail-Flutter`（即 MobileScaner 仓库的工作区）。

## 1. 架构总览

```
┌────────────────────── ① 数据采集 (lib/acquisition) ──────────────────────┐
│ Mid-360 ──UDP 56301/56401──► UdpCaptureService (独立 Isolate，Capture 原实现)  │
│   绑定 2 MB SO_RCVBUF · ingestQueue 上限 · 点云/IMU 起始对齐 · 80 ms 小顶堆重排   │
│   · 25 ms 排空 · 8 MB 硬落盘/背压 · 每 500 ms 统计                                     │
│        │ 保存录包 (.zz)                     │ 实时建图（默认）                       │
│        ▼                                    ▼                                       │
│   PcapWriter → L_..._H.zz        loopback UDP 56311/56411（原始 Livox payload）     │
└──────────────────────────────────────────────────────────────────────────────────────┘
                                                      │
┌────────────────────── ② 算法引擎 (lib/engine + native + Android MappingBridge) ─────┐
│ Java LiveIngestReceiver（两条回环 socket → NativeBridge.ingest(0, payload, n, imu)） │
│ → native Runtime::startIngest（external ingest：不启 Livox SDK 网络栈、不抢雷达端口） │
│ → decodePacket → 20 ms/256 包重排 → ScanAssembler → SlamPipeline → 4 个引擎之一        │
│ → PreviewFrame（完整已注册点云）+ 轨迹 + telemetry（NativeBridge.telemetry）           │
└──────────────────────────────────────────────────────────────────────────────────────┘
                                                      │
┌────────────────────── ③ 任务状态 (lib/task) ─────────────────────────────────────────┐
│ MappingTaskController（App 级，跨 Tab 存活）                                           │
│  phase: idle → starting → capturing → stopping → completed | failed                   │
│  先启引擎(绑回环) → 再启采集；停止时：停采集(落盘/发完) → 250 ms 沉降 → 停引擎并存 PCD  │
│  400 ms 遥测轮询 · 1.5 s 静默快照 → 查看器 · 1 s 计时 · 失败重试/部分保存/文件版本号    │
│  命名：L_<采集开始 yyyyMMdd_HHmmss>_H  →  L_..._H.pcd / L_..._H.zz                   │
│  状态浮窗（可选）：采集速率/包数/丢包 + 引擎遥测 + 查看器点数 + 输出路径                  │
└──────────────────────────────────────────────────────────────────────────────────────┘
                                                      │ 静默 PCD 快照 / 最终 PCD
                                                      ▼
┌────────────────────── ④ PCD 查看器 (lib/viewer，唯一实现) ───────────────────────────┐
│ PointCloudViewer + PointCloudViewerController + PointCloudScenePainter（ditredi 投影） │
│ 实时建图页与「地图库 → PCD 查看」用同一个组件/控制器/设置/图例；                       │
│ 距离/高度/单色 · 点大小 · 背景 · 坐标轴 · 显示点数疏密 2.5/5/10/20 万 · 闭环选区 ·      │
│ 双击旋转中心 · 单指旋转/双指缩放平移 · 适配 · 数据概览。显示抽样，导出 PCD 完整。         │
└──────────────────────────────────────────────────────────────────────────────────────┘
                 │                                            │
      ┌──────────▼───────────┐                   ┌────────────▼─────────────┐
      │ ⑤ 文件管理 (lib/files) │                   │ ⑥ 注册码 (lib/license)     │
      │ 文件页：.zz/.pcd 导入、  │                   │ 沿用 Capture 离线算法/密钥/  │
      │ 分享、重命名、删除、筛选  │                   │ SharedPreferences 键；启动门 + │
      │ 地图库：PCD 列表/查看     │                   │ 设置页注销。无登录/无服务器。   │
      └───────────────────────┘                   └────────────────────────────┘
```

## 2. 目录结构（按模块，读代码从入口往下）

```
lib/
  main.dart                 启动：系统栏 → 注册码 → MobileScanerApp
  app/
    app.dart                MaterialApp、注册码门控（无登录/无服务器）、装配生产依赖
    app_shell.dart          四 Tab（建图 / 文件 / 地图 / 设置）+ 底部导航
  core/
    task_naming.dart        L_<时间戳>_H 命名、.zz/.pcd/缓存文件名
    formatters.dart         字节/速率/时长/坐标等纯格式化
  acquisition/              ① 采集：Capture 的 UDP 接收 + 双出口
    capture_acquisition.dart  接口/模式/统计/端口常量
    udp_capture_service.dart  Isolate 接收器（缓冲、对齐、重排、停止刷新、两路 sink）
    pcap_writer.dart / pcap_record_codec.dart / livox_*timestamp*.dart
  engine/                   ② 算法适配层（对 Flutter 只有 5 个命令）
    engine_models.dart      EngineInfo / MappingTelemetry / MappingBootstrap / …
    mapping_bridge.dart     MethodChannel('pointtrail/mapping') 抽象与实现
  task/                     ③ 任务状态机
    task_phase.dart         TaskPhase
    mapping_task_controller.dart 生命周期、模式、定时器、快照喂入、命名、错误/结果
  viewer/                   ④ 共用的 PCD 查看器（移植自 Capture，0.14 起持续演进）
    pcd_file_parser.dart    Capture ASCII/binary PCD 解析
    point_cloud_viewer.dart PointCloudViewerController + PointCloudViewer + 选区画笔
    scene_painter.dart      单实例 Canvas 画笔（修复 stock ditredi 泄漏，见 0.14 文档）
    viewer_settings.dart    设置/调参常量/着色/图例
  files/                    ⑤ 本地文件域
    recorded_file.dart      RecordedFile / RecordedFileKind / 文件名辅助
    file_manager_service.dart 列举/导入/删除/重命名/读 PCD 头
  license/                  ⑥ 注册码（Capture 原实现）
    license_service.dart    SHA-256 校验、激活、注销（同 Capture 密钥/键名/算法）
    license_state.dart      LicenseState + 格式化/脱敏辅助
  ui/
    live/                   实时建图页：开始卡、HUD、控制条、任务状态浮窗、结果浮窗、引擎选择
    files/                  文件管理页（全部/录包/点云、导入、分享、重命名、删除）
    library/                地图库（PCD 列表）与 PCD 查看页（同一 viewer + 设置面板）
    license/                注册码激活页 + 设置/关于页
    viewer_settings_page.dart  查看器显示设置面板（实时 & 查看共用）
    widgets/                legend_card / overlay_panel / panel_widgets / pt_buttons / brand_mark
  theme.dart                深色 PointTrail 主题
android/app/src/main/java/com/pointtrail/android/
  MappingBridge.java        MethodChannel 实现 + LiveIngestReceiver（回环 UDP → JNI）
  NativeBridge.java         JNI 声明（+ startIngest / ingest）
  MainActivity.kt           只注册 MappingBridge，保持屏幕常亮
  PointTrailApplication.java 精简为空 Application（不启动旧工程/上传/预览仓库）
native/
  runtime.{h,cpp}           + startIngest（外部数据源模式，不初始化 Livox SDK、不占雷达端口）
  jni.cpp                   + startIngest / ingest(byte[] payload)
  …（其余 SLAM/回放/录制代码保留）
tools/
  replay_pcap_to_udp.py     模拟器联调：把 .pcap/.zz 的原始 UDP payload 按原时序回放到 adb forward 的 56301/56401
```

旧的 0.13/0.14 回放/导入/工程/质量/服务端页面与桥（`lib/state`、`lib/services/point_trail_bridge.dart`、`lib/models`、`lib/ui/trail_home_page.dart` 等）已从工作区删除；0.14 的代码仍在 git 提交 `0304622` 与 `feature` 分支历史中可查。

## 3. 一次任务的完整时序

### 3.1 实时建图（默认）

1. 用户在「建图」页点「开始建图」。`MappingTaskController.startTask()`：
   - 记录 `startedAt`，生成 `baseName = L_<yyyyMMdd_HHmmss>_H`；清空查看器/旧遥测。
   - `engine.startMapping(engine, archivePath=cache/<base>.ptmap, trajectoryPath=cache/<base>_trajectory.csv, pointPort=56311, imuPort=56411)`：
     Android `MappingBridge` 先绑定 `127.0.0.1:56311/56411`，再 `NativeBridge.startIngest(...)` 启动 C++ pipeline（外源模式，不初始化 Livox SDK），返回后才启动采集。
   - `acquisition.start(CaptureStartConfig(mode: liveMapping, 监听 56301/56401, 转发 56311/56411))`：Isolate 绑定雷达端口成功才返回（失败抛可读错误 → 任务失败并清理）。
   - `phase = capturing`；启动轮询/快照/计时定时器。
2. 采集 Isolate：每个雷达 UDP 原始 payload → ingestQueue（有界）→ 起始对齐 → 80 ms 重排窗口 → `RawDatagramSocket.send` 到回环对应端口。**不写 .zz**。
3. Java `LiveIngestReceiver` 两个高优先级线程把 payload 交由 `NativeBridge.ingest(0, bytes, n, imu)`；native `Runtime::ingest` → `decodePacket`（CRC/格式/类型检查）→ 20 ms/256 包重排 → `ScanAssembler`（0.1 s 帧）→ pipeline 引擎线程 → 注册点云累积 `PreviewFrame`。
4. 每 400 ms 轮询 `bridge.status()` → `MappingTelemetry`（registered points / matches / ms / processed / queue / drops / stalled / position …）。`CaptureStats` 约每 500 ms 更新；`captureSpeedBytesPerSec` 为 4 s 滑窗。HUD 实时刷新。
5. 每 1.5 s（`snapshotInterval`）：若已有数据 → `bridge.snapshotPcd(cache/live_view_snapshot.pcd)`（native 对当前已注册云写 PCD，不打断任务）→ **同一个** `task.viewer.loadSnapshot(path)`（`PointCloudViewerController`，默认 2.5 万抽样）。失败静默、下一拍重试；旧画面保留。用户可在「显示」里改疏密（2.5/5/10/20 万）等。
6. 停止：`stopTask()` → `phase = stopping`：
   - 先 `acquisition.stop()`：等 Isolate 排空入站队列、强制 flush 重排堆（把最后数据发到回环）、关闭 socket、返回最终统计；
   - 等待 `settleDelay` 250 ms 让回环接收线程 / native 重排窗口吃掉尾包；
   - `bridge.stopMapping(pcdPath = <输出目录>/<base>.pcd)`：停回环接收 → `Runtime::stop()`（flush pending、处理队列、关 pipeline/轨迹）→ `NativeBridge.save(pcd)` 写 **最终完整 PCD** → 返回 `{saved, bytes, telemetry}`；
   - 成功则 `viewer.loadSnapshot(pcdPath)`（最终地图；仍按显示预算抽样，导出 = 该完整 PCD）；记录 `outputPath`、`filesRevision++`、`endedAt`；`phase = completed`；SnackBar「建图完成：L_..._H.pcd」。
   - 无有效点云：`saved=false` → `phase = failed`，错误「建图结束，但未生成 PCD（可能未收到有效的雷达数据）」；不产生空 PCD。
   - 采集致命错误/停止异常：`finishActiveTask(failure: …)` 仍尝试保存已注册的部分点云；失败状态 + `resultNote`「失败前已保存：…」。
7. 新任务：从 `completed/failed` 可直接再按开始；`startTask()` 清空查看器并重新生成时间戳名。仍可在停止后继续用「适配/显示」查看最终云；地图库也已出现该 PCD。

### 3.2 保存录包（`.zz`）

- `mode = saveArchive`（开始卡切换；运行中不可切换）。`startTask()` 不启动 SLAM/回环，只启动采集的 `saveArchive` 模式：`PcapWriter` 生成 raw-IP classic PCAP 记录（Livox 时间戳、原始 src/dst IP/端口）→ 有界重排堆 → 文件 sink（`<输出目录>/L_<启动时间>_H.zz`）。停止时 Isolate 强制排空并 flush/close；控制器检查文件 > 24 B 才标记完成，否则失败。SnackBar「录包已保存：…」。
- 命名：录包 `L_<yyyyMMdd_HHmmss>_H.zz`；实时建图 `L_<yyyyMMdd_HHmmss>_H.pcd`（同一任务基准名）。时间取 **按下开始时的本地时间**（秒精度）。
- 输出目录：`<externalFilesDir>/ZZ`（Android：`/storage/emulated/0/Android/data/com.pointtrail.flutter/files/ZZ`；外部不可用时退 filesDir/ZZ）。缓存：`cacheDir/<base>.ptmap`（native 内部增量归档）、`cacheDir/<base>_trajectory.csv`、`cacheDir/live_view_snapshot.pcd`。`.ptmap`/trajectory 是内部缓存，不属于用户库。

### 3.3 采集生命周期

- `MappingTaskController` 位于 App 根（`MobileScanerApp` 持有），切换 Tab/重建实时页不会 dispose 或中断任务；`IndexedStack` 保留实时页状态。定时器、订阅都在控制器内统一创建/销毁。
- 采集资源全在 `UdpCaptureService` 的独立 Isolate 中：socket、接收缓冲、队列、文件 sink；`stop()` 等 Isolate 确认收尾才返回；`dispose()` 幂等。`MappingTaskController.dispose()` 会取消定时器、停止采集/引擎、关闭流。
- 应用回到前台会保持/继续；`MainActivity` 加 `FLAG_KEEP_SCREEN_ON` 采集中不息屏。**未实现前台 Service/锁屏后台常驻**（若系统杀进程则任务中断；`cache/<base>.ptmap` 为后续恢复留了入口，但本轮未做自动恢复 UI）。

## 4. 数据可靠性与丢包

- **采集侧**（Capture 原实现保留）：每个雷达端口独立 socket、SO_RCVBUF（配置 2 MB，最低 512 KB）；接收回调只入队，25 ms 定时器批量排空；`ingestQueue` 有 4 MB 压力阈值 / 16 MB 硬上限，压力时批量放大并强制排空；80 ms 重排窗口（小顶堆，点云/IMU 跨端口乱序纠正）；`pendingBytes` 1 MB 写阈值 / 8 MB 硬上限强制落盘（归档）；起始对齐：等待点云与 IMU 两路首包，从较晚者开始，最多等 2 s；原始点云包 56301 / IMU 56401。
- **转发侧**：采集 Isolate 在重排后把原始 payload 发到本机回环；`CaptureStats.droppedPackets` 只统计真实 sink 失败（send 抛错/短写、归档写失败），对齐前丢弃的 pre-roll 不算丢包；UDP 回环本身可能丢（系统缓冲不足）；`metrics` 面板如实显示。
- **算法侧**：`Runtime::ingest` 校验 SDK2 包头/长度/点类型/CRC（IMU 兼容策略可观测 `crcWarnings`）；回环接收两条线程（最高优先级）；20 ms/256 包 app 层重排；`pending_`；`ScanAssembler` 0.1 s 帧；pipeline `scans_` 有界 3 帧（满则丢最旧 → `inputDropped`）、`imus_` 有界 2000（满丢最旧）；遥测暴露 `inputDropped`、`invalid`、`outOfOrder`、`reordered`、`queuedScans`、`previewDropped`、`crcWarnings`、`imuGaps`、静默毫秒。**允许少量丢包**：丢包不会让任务崩溃，只在遥测/状态浮窗中体现；严重异常（如 3 s 无数据）只显示等待/停滞提示，由用户决定停止。
- 仿真/联调：`tools/replay_pcap_to_udp.py` 把录包原始 UDP payload 经 `adb forward` 回放到手机 56301/56401（可调速/限时），验证整条「采集→算法→查看器→PCD」链路。

## 5. PCD 查看器：实时与后续查看是同一个

- 唯一实现：`PointCloudViewer`（`lib/viewer/point_cloud_viewer.dart`）。实时建图页把 `task.viewer` 作为全屏背景；地图库打开 PCD 时 `PcdViewerPage` 新建一个 `PointCloudViewerController`，使用**同一个** `PointCloudViewer`、同一设置面板 `ViewerSettingsPanel`、同一图例 `viewerLegendFor`/`LegendCard`、同一 `PcdFileParser` 与 `PointCloudScenePainter`。
- 功能（0.14 移植自 Capture 并保留）：单指旋转、双指平移/缩放、双击选旋转中心、闭环自由选区、距离着色 + 色带、高度/单色（本版扩展）、点大小、背景、坐标轴、显示点数疏密、旋转中心归零、恢复默认、数据概览（原始/显示/渲染/选区/旋转中心）、适配。
- 实时显示 = 约 1.5 s 一次的「当前完整已注册点云」PCD 快照，按当前显示预算均匀抽样；**最终 PCD = 停止时 native 导出的完整云**，不被显示预算截断。实时页与查看页都可调疏密；设置不持久化（重启回默认 1.2 / 距离 / 纯黑 / 轴开 / 2.5 万）。
- 0.14 的内存修复保留：`PointCloudScenePainter` 单实例（State 持有）+ 复用顶点缓冲，避免 stock `DiTreDi` 在实时宿主下泄漏（详见 `CAPTURE_VIEWER_FUSION.md` §6）。

## 6. 任务状态与 UI（实时渲染优先）

- 主界面（建图 Tab）始终以查看器画布为主：空闲时显示简洁开始卡（模式选择 + 开始按钮 + 引擎），采集中只叠加顶部状态/指标、底部停止条、可选图例与右侧两键（适配/显示）；任务状态信息**默认收起**，由顶部「状态」按钮打开非模态浮窗（`OverlayPanel`，可滚动、点地图关闭、系统返回关闭）。
- 浮窗包含：阶段/状态/耗时/任务名/输出路径；采集（点云包、IMU 包、字节、速率、droppedPackets）；算法（注册点数、地图点、有效匹配、单帧耗时、processed、queued、inputDropped、invalid/outOfOrder、tracked/stalled、点云/IMU 静默 ms）；查看（显示预算/显示点数、最近快照时间与点数）。没有数据时显示「等待雷达数据…」。
- 阶段（`TaskPhase`）：`idle / starting / capturing / stopping / completed / failed`；`statusLabel` 在实时建图/录包时分别显示「实时建图中 / 录包中」，完成显示「建图完成 / 录包已保存」。运行中禁用模式/引擎切换、禁用重复开始；停止中显示「正在收尾并保存…」。
- 结果：完成后显示可关闭的结果卡（文件名、点数、匹配、耗时、查看地图/查看文件/再次建图）；失败显示错误及（若有）部分保存提示。SnackBar 用于开始/完成/失败/校验错误。
- 视觉：深色 PointTrail 主题（`PtColors`、Instrument Sans）；手机竖屏为主，兼容横屏/窄屏/1.3× 字号。

## 7. 文件管理 & 注册码（从 Capture 保留）

- **文件管理**：`FileManagerService` 直接操作输出目录（`ZZ`）；文件页列出 `.zz/.pcap`（录包）与 `.pcd`（点云）并支持 全部/录包/点云 筛选、`file_picker` 导入（复制进库、冲突自动加序号）、`share_plus` 分享、重命名（保留扩展名、非法字符/冲突校验）、删除确认；点 PCD 直接打开查看器。地图库（地图 Tab）只列 PCD，显示点数（读 PCD 头 `POINTS`）、大小/时间，支持打开/分享/重命名/删除；任务完成写入后通过 `filesRevision` 自动刷新。
- **注册码**：`lib/license/license_service.dart` 完整保留 Capture 的离线实现：12 位 key（9 位数据 + SHA-256(data+`YourSecretKey2026`) 前 3 位大写校验码）、`XXX-XXX-XXX-XXX` 展示、SharedPreferences 键 `license_key/activated_at/expires_at`、永久授权；激活页（粘贴/清除/输入格式化/校验/错误提示）作为启动门；设置页显示激活状态/脱敏 key/激活时间，可确认后注销（回到激活门）。**没有用户登录、token、服务器地址、上传、轮询下载**。
- 移除的 Capture 模块：登录/注册/用户设置中的服务器地址、AuthService/AuthController、Dio/流式上传、RealtimePcapController/Service、Web 上传测试页、云端处理后端调用。`pubspec` 不再包含 `dio`、`flutter_secure_storage`、`url_launcher`、`provider`。`Mid360_BackEnd` 与旧 Capture 源码仍在 `Capture_github` 只读处，不在本 app 依赖中。

## 8. 原生改动（本轮）

- `native/include/runtime.h`：`startIngest(map, trajectory)`、`external_` 原子标志。
- `native/src/runtime.cpp`：`startIngest()` 启动 `SlamPipeline` + 空录制器，**不**调用 `LivoxLidarSdkInit`；`ingest(0, payload, n, imu)` 走原有 `decodePacket`/20 ms 重排/accept 路径；`stop()` 清 `external_` 并等待 pipeline 收尾；`status()/telemetryJson()` 的 stalled 判断把外源模式算作在线。`start/startProject`（旧 SDK/Livox 实时路径）保留未删。
- `native/src/jni.cpp`：`NativeBridge.startIngest` / `NativeBridge.ingest(handle, byte[] payload, len, imu)`。
- `android/.../MappingBridge.java`：新通道 `pointtrail/mapping`（bootstrap/selectEngine/startMapping/stopMapping/status/snapshotPcd），单线程串行；`LiveIngestReceiver` 两回环 socket 线程；`stopMapping` 先停接收再 `NativeBridge.stop()` 再 `save(pcd)` 并返回最终 telemetry。
- `MainActivity.kt`/`PointTrailApplication.java` 精简；旧 `PointTrailBridge`/`CloudView`/工程/质量/预览/上传 Java 类已删除。`NativeBridge` 保留旧 JNI 声明（start/startProject 等未用），本版不调用。
- 版本：`pubspec.yaml` 0.15.0+24；Gradle versionName 0.15.0 / versionCode 24。

## 9. 与 0.14 的对比

| 能力 | 0.14.0 | 0.15.0（本轮） |
|---|---|---|
| 算法输入 | 录包回放（PcapReplay → 本机 UDP → SDK） | **Capture UDP 实时采集 → 回环 ingest → SLAM**（默认）；另保留 `.zz` 保存 |
| 页面 | 单页回放核心 | 四 Tab：建图 / 文件 / 地图 / 设置（注册码门） |
| 数据输出 | PCD（回放结果） | `L_<启动时间>_H.pcd`（建图）/ `L_<启动时间>_H.zz`（录包） |
| PCD 查看器 | 实时快照 + 设置 | 同一查看器用于实时与地图库后查看 |
| 文件/注册码 | 无 | 文件管理（导入/分享/重命名/删除/筛选）+ Capture 注册码 |
| 服务器/登录 | 无 | 无（Capture 相关部分未迁入） |
| 任务状态 | 回放 HUD | 六态任务状态机 + 可选浮窗 + 结果卡/重试/部分保存 |

## 10. 验证结果（2026-12-24，AVD API 36.1 x86_64 SwiftShader）

完整记录与截图索引：`docs/evidence/0.15/verification.txt`、`docs/evidence/0.15/README.md`。

- **静态/测试**：`flutter analyze` → No issues found；`dart format` 69 files, 0 changed；`flutter test` → **191 tests, All tests passed**（acquisition 20、live 21、files+license 87、engine 6、task 13、viewer 44）。
- **最终 APK**：`releases/mobilescaner-0.15.0-debug.apk` — 152,025,605 B，SHA-256 `4B1AE07031BA150E4C7E026182728528E5EECFC0BF296EAF0EF40F9465F39FE4`，versionCode 24 / 0.15.0，label MobileScaner，arm64-v8a + x86_64。
- **实时建图（最终代码，0.5× 设备内回放 22.85 s 真实录包）**：采集/接收 47,480/47,608 点包（99.7%）、IMU 4,570/4,570（100%）；native `invalid=0, outOfOrder=0, inputDropped=0, processed=228, tracked=true, totalPoints=289,478, matches=740, milliseconds=58.5`；最终 PCD 4,631,807 B（`POINTS 289478`，SHA-256 `7D665EED…7D084A`）；HUD 实时显示 287,729 点 / 722 / 46.2 ms；查看器实时云、图例 0.82–42.46 m、适配/显示设置/状态浮窗/结果卡全部实测；`Unknown` 内存约 125 MB，无 OOM/ANR。另一次 0.5×（host QEMU 回放）得到 267,176 点 / 768 / 159.6 ms、PCD 4,274,975 B（截图 03–10）。
- **保存录包（1.0× 设备内回放）**：47,096 点包（98.9%）+ 4,570 IMU；`.zz` **67,540,008 B / 51,666 条记录**，文件大小与统计逐字节吻合（24 + Σ(16+28+payload)），尾部 0 字节；SHA-256 `c85e2142…DA06A11`。修复过程：① IOSink 周期 flush 并发 add → `StreamSink is bound to a stream`（移除周期 flush / 后续改 `_ArchiveSink`）→ ② 仅最终 flush 的 IOSink 仍有 ~14 MB 尾部截断 → 改为 `RandomAccessFile` + 1 MB 缓冲 + 单泵异步写；现在 `stop()` 返回时文件完整。
- **设备内回放工具**：`tools/replay_pcap_to_udp.c`（NDK x86_64 编译；`adb shell /data/local/tmp/replay_udp /data/local/tmp/cap_short.pcap 0.5`）。主机 `tools/replay_pcap_to_udp.py` 经 QEMU UDP 重定向，1× 大量丢包，仅早期联调用。
- **真机/全速限制（重要）**：模拟器上 **1.0× 实时建图不可用**——Java 接收仅 25,039/47,608 点包（52.6%），FAST-LIO2 184 扫描未跟踪、0 点、失败；0.5× 时接收 99.7% 并正常跟踪。原因：SwiftShader/3 GB 模拟器上 SLAM 46–196 ms/scan + 同机 JNI/UDP 接收竞争；**不代表真机能力**。真机 10 Hz 待测；如真机也紧张，下一步把回环 UDP 换 TCP 流控 / 直连零拷贝 ingest（或原生 SDK 路径复核）。
- **其余实测**：注册码门（真实输入 `246-813-579-D58` → 已激活持久化，设置页显示脱敏 key/永久有效）；地图库与 PCD 后查看（267,176 点、4.08 MB、BINARY，同一个 `PointCloudViewer` + 设置面板 + 密度 5 万切换）；文件管理列表/筛选；`share_plus` 调起 Android Sharesheet（`Sharing 1 file L_..._H.pcd`）；无雷达失败 → 重试；`.zz` 失败清理不完整文件（task 测试 + 修复后实测 1.0× 成功）。
- **未手工验证**：真机/真实雷达；前台 Service/锁屏后台；file_picker 真实系统选择器导入（widget 测试注入 picker 覆盖导入逻辑）；重命名/删除在设备上的实际点击（widget 测试覆盖）；双击选旋转中心与双指手势在最终页上的手工操作（0.14/组件测试覆盖，逻辑未改）；横屏真机（1.3× widget 测试覆盖 800×360）。
- 其余限制同 §1–§9：查看器设置不持久化、任务中断不自动恢复 `.ptmap`、无轨迹叠加、实时查看 1.5 s 快照、旧回放 UI 已移除、Capture 的 IP 自动配置未迁入（雷达需按 Capture 方式推流到手机 56301/56401）。
- **Git**：`feature/live-capture-fusion` 本地分支，仅本地提交；**没有推送**（用户明确要求推送须经其同意）；`origin/main` 仍是 0.14.0 初始导入 `0304622`。

---

## 11. 0.16.0：Capture 风格横屏 UI、去说明文案、导入测试回放（2026-12-24）

依据用户反馈完成，证据见 `docs/evidence/0.16/`（含 Capture release 参考截图 `capture-reference/`）。

### 11.1 UI
- **浅色 Capture 风格**：`lib/theme.dart` 把 `PtColors` 令牌整体映射为 Capture 调色板（背景 `#F3F6FA`/白卡、主色 `#005B8F`、青 `#00A3A3`、激活标签 `#DCEBFB`、绿色开始 `#16A34A`、橙色停止、边框 `#E5E7EB`）；原有 token/类名/构造参数/keys 保持兼容。
- **横屏锁定**：`main.dart` `SystemChrome.setPreferredOrientations([landscapeLeft, landscapeRight])` + 浅色 edge-to-edge 系统栏；`app.dart` 仅浅色主题。
- **顶部 Tab**：`app_shell.dart` 用 Capture 式白色圆角顶部标签栏（建图/文件/地图/设置；激活项浅蓝底+粗蓝字）替换底部深色导航；`IndexedStack` 保留任务跨 Tab 存活。
- **去说明文案**：首页、HUD、结果、状态/引擎面板、显示设置、文件/地图/设置/激活页的说明段落/脚注/提示长句全部删除；只保留标签、数值、按钮与简短错误/Toast。结果面板改为居中紧凑白卡（文件名 + 用时、3 指标一行、主/次按钮一行，无滚动；失败时错误条 + 重试/关闭）。
- **PCD 查看器**：参考 Capture 的白色 Header + `数据概览` 卡（`原始: N · 显示: M`，可展开渲染/大小/格式/旋转中心/颜色）+ 黑画布 + 浮动 `适配/显示`；共享 `PointCloudViewer`、`ViewerSettingsPanel`、图例、选区、旋转中心、分享等功能全部保留。实时与后查看仍是同一个查看器。
- 页面测试改为横屏 `800×360`（≈2400×1080/3）与 `1280×720`/`914×411`，1.3× 无溢出。

### 11.2 导入测试回放（测试阶段）
```
导入测试（建图页） / 回放测试（文件页 .zz/.pcap）
  → 系统文件选择器 / 已有库文件
  → （选择器路径）复制进 ZZ 文件库（FileManagerService.importFiles，重名自动 (2)）
  → TaskController.startReplay(path, speed=0.5)
      ├─ bridge.startMapping（external ingest，回环 56311/56411）
      ├─ acquisition.start(liveMapping)（监听 56301/56401）
      ├─ bridge.startReplay(path, 0.5)
      │     └─ Java LoopbackPcapReplay + PcapReader：读 classic PCAP，0.5× 节奏
      │        把原始 Mid-360 payload 发到 127.0.0.1:56301/56401
      └─ 采集→SLAM→快照/查看器→（EOF 自动）finishActiveTask → stopMapping → 保存 L_<开始时间>_H.pcd
```
- **PCAP 支持**：classic PCAP（little/big endian、micro/nano；raw-IP 101、Ethernet/VLAN 等由 `PcapReader` 处理）；传感器包识别：目的端口 `56301/56401`（本应用存档）或源端口 `56300/56400` 且 payload≥36（Capture 风格，映射到源端口+1）；目标固定为回环 `127.0.0.1` 的 56301/56401。其它 UDP 忽略；无传感器包/不可解析 → `回放失败：…`。
- **进度/自动停止**：`MappingStatus.replay`（`ReplayStatus`: running/finished/error/sent/total/pointSent/imuSent/speed）由 `status` 轮询（400 ms）；`finished` → 控制器自动 `finishActiveTask()` 保存 PCD；`error` → 失败并保留已有点云；用户提前停止 → `cancelReplay` → 正常收尾。
- **速度**：默认 0.5×（`replaySpeed`，参数可注入）；模拟器 1.0× 实时建图不稳定的问题不影响 0.5× 全链路；真机可再调。
- **UI 反馈**：HUD `live-replay-block`（`回放测试 · 文件`、`sent / total 包`、进度条、`回放建图中`），状态面板 `模式=回放测试` + `回放文件`；失败重试/`再次建图` 调 `task.retryReplay()` 重放同一文件；任务其他行为（实时查看、PCD 保存、文件库刷新）与实时建图一致。
- **API**：`MappingBridge.startReplay/cancelReplay`、`MappingStatus.replay`；`MappingTaskController.startReplay/retryReplay/importAndStartReplay/isReplay/replayFileName/replayPath/lastReplayPath/replayStatus`；`FileManagerPage(onReplayFile:)` 由 `AppShell` 注入（任务进行中拒绝并 SnackBar `任务进行中，请先停止`）。
- **文件**：新增 `android/.../LoopbackPcapReplay.java`，恢复 `PcapReader.java`（来自 0.14 初始提交，去掉 BOM）；`MappingBridge.java` 增 startReplay/cancelReplay/replay 状态（control 线程串行）；`MappingBridge` 的 `stopMapping`/`dispose` 也会先停回放。Dart 侧无新增依赖。

### 11.3 0.16 实测（最终 APK `releases/mobilescaner-0.16.0-debug.apk`，2400×1080）
- 最终 APK：152,043,041 B，SHA-256 `283A7C02…E3600`（完整值见 evidence）；`flutter analyze` clean；`flutter test` **200 passed**。
- 选择器导入 `mid360_archive.zz` → 51,666/51,666 发送 → 自动保存 `L_20261224_075105_H.pcd` 4,558,799 B（284,915 点 / 748 匹配 / 46.7 ms，99.5% 点包，tracked=true）；第二次 283,489 点 / 756 / 72.8 ms。
- 选择器导入 `mid360_sample.pcap` → 52,178/52,178 → 自动保存 `L_20261224_074628_H.pcd` 4,602,975 B（47,072/47,608 点，IMU 100%，tracked=true）。
- 文件菜单 `回放测试`（`.zz`）→ 266,281 点 / 719 匹配 / 127.6 ms，tracked=true，自动保存 PCD。
- 注销 → 激活页（Capture 风格）→ 输入 `246-813-579-D58` → 重新进入；库保留。
- 系统文件选择器在模拟器上为外部竖屏界面，选完回应用横屏；这是 Android DocumentsUI 自身行为。
- 仍待真机验证 10 Hz 实时建图与长时运行；其余限制见 README §5 与 evidence/0.16/verification.txt。

---

## 12. 0.17.0：默认全屏建图、悬浮控制、PCD 默认放大 3×、移除引擎选择（2026-12-24）

证据：`docs/evidence/0.17/`。版本 `0.17.0+26`。

### 12.1 全屏建图 + 悬浮控制
- **AppShell**：`_immersive` 默认 `true`，监听任务 phase；`_index==0 && _immersive && phase != idle` 时隐藏顶部标签栏并取消外层 SafeArea，让黑色 `PointCloudViewer` 真正铺满 2400×1080。任何任务开始（实时/录包/导入回放/文件页回放）自动 `_immersive=true`；`退出全屏` 设为 false → 回到标签栏 + 窗口化布局；空闲时不隐藏标签栏。`查看地图/查看文件` 切换 Tab（那里显示标签栏），返回建图仍按 `_immersive` 决定全屏或窗口化。
- **LiveMappingPage**：新增 `fullscreen` / `onEnterFullscreen` / `onExitFullscreen`。
  - 全屏非空闲只保留悬浮 chrome：左上 `live-fs-chip`（状态 pill + 用时 + `L_..._H` + 回放 `· 回放 sent/total 包`）、右上 `控制`（`live-control-button`）、左下紧凑 `LegendCard`。不再常驻指标/停止/适配/显示/引擎/左侧面板。
  - `_LiveOverlay.control` → 右侧悬浮白卡（`live-overlay-control`，宽 clamp 320–380，内容自适应，800×360 可滚动）：**active** = 回放块 + 3 指标 + 用时/任务名 + `停止并保存 PCD`/`停止并保存录包` + `状态/显示/适配/退出全屏`；**terminal** = 结果文件/点数/3 指标 + `再次建图|重试`、`查看地图|查看文件`、`导入测试`、`切换模式` + 同 4 个动作。`状态`/`显示` 打开既有右侧面板；点空白画布 / X / 返回关闭；结果卡自动打开时关闭控制面板。
  - 结果卡仍是居中紧凑白卡，浮在整屏画布上；关闭后进入全屏终端视图（仅悬浮 chrome）。
  - 窗口化（`退出全屏` 或 idle）：标签栏 + 左侧开始卡/HUD/终端坞 + 右侧查看器卡片；HUD/终端坞新增 `全屏`（`live-enter-fullscreen`）。
  - 删除 `engine_sheet.dart`（`EngineChooserPanel`）与 `_LiveOverlay.engine`；开始卡/HUD/终端坞/悬浮控制均不再显示引擎选择或引擎 chip；`EngineChipButton`/`LiveModeBadge` 移除。`TaskController.selectEngine()` 与桥保留但 UI 不可达，默认 `fastlio2`；状态面板保留只读 `引擎` 行。
- 相关文件：`lib/app/app_shell.dart`、`lib/ui/live/{live_mapping_page,live_hud,live_controls,live_start_card,live_widgets,live_control_panel(new)}.dart`、`test/live_mapping_page_test.dart`（27 tests，含 AppShell 全屏/标签栏切换用例）。

### 12.2 PCD 默认放大 3×
- `lib/viewer/point_cloud_viewer.dart`：导出 `kViewerDefaultUserScale = 3.0`；`DiTreDiController` 初始 `userScale`、`_applyDefaultCamera()`（首次加载 / `clear` / `resetView`/适配）使用该值。根因：旧 fit 以离群点包围盒（本例 ~40 m）铺满视口，主扫描区只占 ~12–15%。3× 后主区域细节清晰；离群点可能出画，可双指缩小（min 0.05）；适配回到 3.0×。实时查看器与后查看共用，无需分别改动。
- 测试：`test/point_cloud_viewer_controller_test.dart`、`test/point_cloud_viewer_widget_test.dart`（lead 改）、`test/files/pcd_viewer_page_test.dart`（pages-dev 改，新增默认 3.0×/适配回 3.0× 用例）；`test/license/settings_page_test.dart` 版本常量更新为 0.17.0/26。
- 不改变：旋转/平移/双击 pivot/选区/显示预算/图例/数据概览；相机复位语义（角度、translation、pivot）不变，仅默认 userScale 由 1.0 → 3.0。

### 12.3 0.17 实测要点（最终 APK，2400×1080）
- 全屏回放 `.zz`（51,666/51,666）：281,516 点 / 742 匹配 / 45.2 ms / 用时 00:48 / tracked=true / invalid=0 / inputDropped=1 / processed=227；PCD 4,504,415 B，SHA-256 `4ecf5aeb…5dbcc7`；pointReceived 46,214（98.1%）+ IMU 4,560（99.8%）。
- 全屏/控制/结果/终端/退出全屏/重新全屏/查看地图/文件页回放自动全屏均实测；PCD 后查看云明显放大（对比 0.16 截图）；开始卡与全屏界面均无引擎选择。
- 测试 207 全过；analyze/format 干净；APK `releases/mobilescaner-0.17.0-debug.apk`（133,622,628 B，SHA-256 `4F1956…DAF3`）。
- 限制：回放仍 0.5×；真机 10Hz 未测；默认 3.0× 不显示全部离群点；退出全屏状态保存在 AppShell 并在下一次任务开始时重置为全屏。

---

## 13. 0.18.0：去掉距离着色/图例，信息与控制靠最右，结果卡右停靠（2026-12-24）

证据：`docs/evidence/0.18/`。版本 `0.18.0+27`。

### 13.1 去掉距离着色
- `viewer_settings.dart`：`ViewerColorMode` 仅 `height('高度着色')`（默认）+ `flat('单色')`；删除 `distance`、`viewerDistanceColor`、`kDistanceLegendColors`；`viewerLegendFor` 仅 height/flat；`ViewerSettings.defaults.colorMode = height`。
- `point_cloud_viewer.dart`：删除 `_distancePoints` 与距离色生成/选择；默认按高度 teal→orange；保留 `_minDistance/_maxDistance` 只读 getter 供诊断。
- UI：`LegendCard` 从 `live_mapping_page.dart`（全屏 + 窗口化）与 `pcd_viewer_page.dart`（后查看）移除；`lib/ui/widgets/legend_card.dart` 删除；显示设置着色 chips 只剩 `viewer-color-height`（默认）/`viewer-color-flat`；后查看 `数据概览` 的着色事实显示 `高度着色`/`单色`；无 `距离着色`/近远标签/色条。
- 测试：lead 改 `viewer_settings_test`（默认 height、无 distance 枚举、legend height/flat）、`point_cloud_viewer_controller_test`（颜色/图例/恢复默认）、`point_cloud_viewer_widget_test`（遍历 2 个模式）；ui-dev 改 live 测试；pages-dev 改 post viewer/library/file-manager 测试（图例不存在断言、就绪选择器换 `pcd-viewer-overview`）。

### 13.2 全屏右侧单列信息 + 控制；中央/左侧纯画布
- `live_mapping_page.dart` 全屏（非空闲、无浮层）仅保留右侧一列：
  * `live-right-info`（白卡，right:10/top:8，宽 clamp 236–264）：状态 pill + 用时 + `L_..._H` + 回放进度（`live-fs-replay`，`回放 sent/total 包` + 细进度条）+ 3 指标（`live-metrics-card` / `live-metric-a/b/c`；录包为点云包/IMU 包/采集大小）。
  * `live-control-button`（`控制` 胶囊）right=pageW−10，位于信息卡下方。
  * 删除 `live-fs-chip`（左上状态条）与所有 `LegendCard`（含窗口化）；无 rail/左侧面板/引擎。
- 浮层：`控制` / `状态` / `显示` 依旧右侧停靠白卡；打开时隐藏右侧信息列；点画布/X/返回关闭后恢复。结果卡（成功/失败）从居中改为 **右侧停靠**（`Positioned(right:10, top:10)`，宽 clamp 340–420，内容自适应、可滚动），云中心/左侧保持可见；内容与 keys 不变。全屏常规开始 toast 抑制；其他 SnackBar 贴左下未覆盖区域。
- 窗口化/空闲：标签栏 + 左侧开始卡/HUD/终端 + 右侧查看器 + `全屏`；无图例。AppShell 的全屏逻辑（`_immersive`、自动全屏、退出/进入）不变。
- 测试：live 27 tests 新增右侧几何断言（全屏所有可见 Text 在右侧 ≥68% 带内；`live-right-info` 贴右；`控制` right=pageW−10；无 `legend-card`/`legend-text`/`距离`；结果卡 left≥50%、宽≤420.5、非居中、914×411/1280×720 主操作免滚动；800×360 1.3× 无溢出）。`test/files test/license` 90 绿；viewer 43；全套 206。

### 13.3 0.18 实测（最终 APK，2400×1080）
- 全屏回放 `.zz` 51,666/51,666：`L_20261224_092245_H.pcd` 4,537,103 B（283,559 点，SHA-256 `d9d85216…5aea3e9`）；pointReceived 46,514（98.8%）+ IMU 4,560（99.8%）；tracked=true、invalid=0、inputDropped=1、processed=227、mapPoints=6,446、matches=752、93.7 ms；用时 00:48。
- 实拍确认：全屏左侧/中央只有高度着色点云；右侧信息卡（状态/00:29/任务/回放 31646/51666/166,596·568·22.1ms）+ 右下 `控制`；无图例、无距离色；结果卡右停靠（283,559 / 752 / 93.7 ms），点云中心可见；关闭后终端只余右侧信息列 + `控制`；后查看无图例、高度着色、3.0×；显示设置只有 高度着色/单色。
- APK `releases/mobilescaner-0.18.0-debug.apk`：133,619,488 B，SHA-256 `97A4231B…C72E16E`；`flutter analyze` 无问题；`flutter test` 206 全过。
- 限制：距离着色已移除——默认高度着色，纯色观感可切 `单色`；3.0× 默认视角仍可能使远处离群点出画；回放固定 0.5×；真机 10Hz 未测；系统选择器外部竖屏；结果卡右停靠在 800×360/1.3× 时占右侧较大区域并需卡内滚动。

---

## 14. 0.19.0：恢复距离着色（无图例）、右侧竖排建模信息、控制左上、空闲「等待数据输入」、PCD 查看器全屏 + 右下工具（2026-12-24）

证据：`docs/evidence/0.19/`。版本 `0.19.0+28`。

- **距离着色恢复**：`lib/viewer/viewer_settings.dart` 与 `point_cloud_viewer.dart` 从 0.17 基线恢复（`git show 50b0534:...`）：`ViewerColorMode` = `distance`（默认）/ `height` / `flat`，HSV 距离着色、`viewerDistanceColor`、`kDistanceLegendColors`、`_distancePoints` 回归；`kViewerDefaultUserScale=3.0` 不变。**图例/色条/近远提示框继续移除**：`legend_card.dart` 保持删除，live（全屏/窗口化）与 post viewer 都不渲染图例；`距离着色` 只出现在显示设置 chip 与后查看概览事实中。显示设置 3 个着色 chip。
- **右侧竖排信息栏**：`live_mapping_page.dart` 的 `_RightInfoRail`（`live-right-info`，right:10/top:8，宽 clamp 168–190）：状态 pill → 用时 → 任务 `L_..._H` → 回放 `sent/total 包` + 细条 → 注册点数 → 有效匹配 → 单帧耗时（录包：点云包/IMU 包/采集大小），逐项竖向、值右对齐；全屏所有可见文字都在右栏或左上 `控制` 内，中央/左侧纯画布。
- **控制左上 + 左停靠面板**：`live-control-button` 位于 (10, 8)；`live-overlay-control` 左停靠（left:10/top:10，宽 clamp 320–380，内容自适应/可滚动）；**打开时右信息栏仍可见**（面板右缘 < 栏左缘 − 40；中央画布在中间）。面板指标用 `control-metrics-card/control-metric-a/b/c`（避免与右栏 `live-metrics-card/live-metric-a/b/c` 重复 key）；其余 actions/stop/replay keys 不变。状态/显示/结果仍右停靠并覆盖右栏；关闭恢复。窗口化不变。
- **空闲占位 `等待数据输入`**：新 `LiveEmptyCanvas`（`live-empty-placeholder`，key `live-waiting-radar`）：浅色底 + 雷达图标 + 单行 `等待数据输入`；idle 无数据时不构建 `PointCloudViewer`；starting/首帧前/回放开头/无云录包显示占位；首帧出现后切查看器；保留旧点云（clearResult/切换模式）时显示点云。旧 `等待数据` HUD chip 删除（`LiveWaitingChip` 移除）。
- **PCD 后查看全屏 + 右下常驻工具**（`pcd_viewer_page.dart`）：
  * 右下工具簇直接显示：`pcd-viewer-fit`（适配，白）、`pcd-viewer-display`（显示，蓝）、`pcd-viewer-share`（分享）、`pcd-viewer-fullscreen`（全屏/退出全屏）；`Wrap` 右对齐防溢出；窗口/全屏都在右下；面板打开时让位；无数据时隐藏。顶栏精简为 back + title（`pcd-viewer-fit-top`/`display-top` 移除）。
  * `_isFullscreen`：顶栏/概览用 `Offstage` 隐藏，关闭 SafeArea、黑底、画布铺满；同一 viewer State/painter 复用（相机/3.0×/pivot/选区/颜色不丢，不重载）；显示面板在右侧停靠可用；系统返回链：面板 → 退出全屏 → 页面；`PopScope` 同步。加载/错误/空/重试、外部 controller、share 保留。
  * 默认距离着色（彩虹、无图例）；概览着色事实 `距离着色`；三着色选项。
- **测试**：lead 恢复 viewer 测试（viewer_settings 9、controller、widget → viewer 44）；ui-dev live 28；pages-dev files+license 94（pcd_viewer 13 含 fullscreen/painter identity/no reload/back chain/share mock/1.3×）；全套 **212**；analyze clean；format 69 files clean。
- **实测（最终 APK，2400×1080）**：空闲浅色占位 `等待数据输入`；`导入测试` `.zz` → 全屏：控制左上、右竖排信息（回放建图中 / 用时 00:13 / 任务 / 回放 13470→51666 / 62,293 · 1,033 · 39.5 ms）、彩虹距离着色、无图例；`控制` → 左停靠面板同时右栏可见；自动保存 `L_20261224_100129_H.pcd` 4,491,935 B（POINTS 280736，SHA-256 `3d8588fc…f34ae`）；tracked=true、invalid=0、inputDropped=1、processed=227、mapPoints=6,427、280,736 点 / 737 匹配 / 156.6 ms；pointReceived 46,005（97.7%）+ IMU 4,560；结果右停靠。地图 → PCD 查看器：窗口右下 `适配/显示/分享/全屏`；点全屏后顶栏/概览隐藏、黑画布全屏、右下 `适配/显示/分享/退出全屏`；系统返回先退全屏回窗口（仍停留查看器）。
- **APK**：`releases/mobilescaner-0.19.0-debug.apk` — 133,628,452 B，SHA-256 `E8ADB3BACEB7ACC9067D4F1F77AAD07D92DF1B861A1D7326BCE87160BA933004`。
- **限制**：回放 0.5×；真机 10Hz 未测；系统 DocumentsUI 选择器竖屏；PCD 全屏为应用内全屏（不隐藏 Android 系统栏）；后查看无图例；右栏 168–190 逻辑宽，800×360 1.3× 时任务名省略/数值缩放；默认 3.0× 可能使远离群点出画；引擎选择仍仅在 UI 移除。

---

## 15. 0.20.0：回放速度可调（默认 0.75×、播放中可改）· 增量预览流连续出图 · 路径/轨迹显示（2026-12-24）

证据：`docs/evidence/0.20/`。版本 `0.20.0+29`（release APK 133,652,960 B，SHA-256 `74B00D86…FEF64C`）。用户反馈：回放太慢、数据一帧一帧不流畅、希望恢复最初算法里的路径显示。

### 15.1 连续出图：从「1.5 s 全量 PCD 快照」到「10 Hz 增量预览流」

- **旧链路**（0.19 及以前）：`MappingTaskController._snapshotOnce`（每 1.5 s）→ `MappingBridge.snapshotPcd(_cacheSnapshotPath)` → 原生 `Runtime::savePcd` 写完整 PCD（最大 4.5 MB）→ `PointCloudViewerController.loadSnapshot` 重新解析/采样整帧替换。数据虽持续到达，但画面只在快照到达时整帧跳变，且每次全量写盘+解析占用 CPU/IO。
- **新链路**：
  * 原生已有 `SlamPipeline::preview()` 返回 `shared_ptr<const PreviewFrame>`（`session/sequence/revision/pointCount/chunks`；`archivePath` + 块偏移；`PreviewFrame::copy(Vertex*, offset, capacity)` 按需从归档文件/内存块拷贝；最多 100 ms 更新一次、仅在有新点/替换时更新）。JNI `readPreviewChunk(ByteBuffer, session, revision, offset)` 返回 `{session, sequence, n, revision, begin, total}`；session/revision 不匹配时 `begin=0` 从头开始，否则从 `offset` 续读。
  * `MappingBridge.readPreviewChunk(session, revision, offset, maxPoints)`（新 MethodChannel 方法，`previewExec` 独立单线程）：直接 `ByteBuffer` 复用（初始 8,192×16 = 128 KB；按需扩容后用 `slice()` 限定容量），JNI 拷贝后把 `n*16` 字节复制到 `byte[]`，以**原始 Map**（非 JSON/base64）回传主线程：`{session, sequence, count, revision, begin, total, points}`；错误走既有 `{ok:false}` JSON / PlatformException → Dart `MappingBridgeException`。预览调用不写 `Log.i`，避免 10 Hz 刷日志。
  * Dart `MappingBridge.readPreviewChunk` → `PreviewChunk.fromMap`（`lib/engine/engine_models.dart`）。
  * `MappingTaskController`：`previewInterval=100 ms`（可用构造参数改）；每个 `_previewOnce` 最多 4 轮 `readPreviewChunk(maxPoints: 8192)` 排空积压；`_previewInFlight` 防重入；`_taskSeq` 代际校验丢弃旧任务回调；`session/revision` 变化且已有数据时 `viewer.beginLivePreview()`，随后 `appendLivePreviewPoints(chunk.bytes, totalPoints: chunk.total)`；`_previewOffset = begin + count`；更新 `_lastPreviewAt/_lastSnapshotAt/_lastSnapshotPoints`；连续 3 次异常则 `_previewDisabled`，回退旧快照链路。
  * `PointCloudViewerController`：新增 `beginLivePreview()`（清云/结果、相机回 3.0×、pivot 归零、清选区；**不清轨迹**）、`appendLivePreviewPoints(Uint8List, totalPoints)`（小端 float32 x,y,z → `_toViewerAxes(x,z,-y)` → Point3D；按当前着色模式重建三套颜色列表与 bounds；`_livePreview=true`，`sourcePointCount` 用累计原生总数）。实时显示预算 `kLivePreviewDisplayBudget = 12,000`：旧显示点每次减半直至新块可容纳，新块按余量均匀抽样填满；相机、pivot 保持。若回退快照已载入点云，下一次预览块到来则保留现有云并切回 `_livePreview=true`（不清相机）。
  * **回退**：`_snapshotOnce` 在 `_previewPoints > 0` 且距 `_lastPreviewAt < 2 s` 时直接返回（不写全量 PCD）；预览无数据/超时/不可用则照常全量快照。停止时仍 `stopMapping → viewer.loadSnapshot(final PCD)`（完整 25,000 显示预算）作为最终结果。旧 widget 测试的 fake `readPreviewChunk` 返回空块 → 继续走快照路径。
- 实测（`L_20261224_105227_H`）：整场 141 次预览读取、**113 个非空块**（n=2321/4520/3051/…/8192），累计 2,321→9,892→…→277,171；全程仅 2 次 `snapshotPcd`（预热回退），实时期间无周期全量快照。00:11 已 80,435 点、00:15 111,639 点、00:18 140,885 点、00:22 165,033 点，最终 278,853 点。

### 15.2 回放速度：五档 + 播放中实时改速

- `LoopbackPcapReplay`：`speed` 改为 `volatile`；新增 `synchronized setSpeed(next)`——以当前时刻重设 pacing 锚点（`anchorOffsetNs += (now-anchorWallNs)*oldSpeed; anchorWallNs=now; speed=next`）；play 循环 `target = anchorWallNs + (offsetNs-anchorOffsetNs)/speed`（整段加锁读取锚点）。不重启、不回退，只重排剩余时间线；`speed()` 返回当前值，status replay 的 `speed` 随之更新。
- `MappingBridge.setReplaySpeed({speed})`（control 线程；0.1–8 校验；无 replay 对象时报错）→ `LoopbackPcapReplay.setSpeed`；返回 `{ok, speed, running}`。
- `MappingTaskController`：`replaySpeed` 默认 **0.75**（原固定 0.5）；`replaySpeedOptions = [0.5, 0.75, 1.0, 1.5, 2.0]`；`setReplaySpeed(v)`：空闲/终端只记住（下一次 `startReplay`/`retryReplay`/再次建图用）；`isActive && isReplay` 时 await `bridge.setReplaySpeed(v)` 并重建 `ReplayStatus.speed`；失败 `_emit('调整回放速度失败')`。`startReplay` 传 `_replaySpeed`；`_replayStatus` 初始 `ReplayStatus(speed: _replaySpeed)`。`_previewOnce/_pollOnce` 的遥测/回放状态更新不受影响；live 测试为此加入真实 IO 等待 `_settleIo`。
- UI（`live/live_widgets.dart` 等）：`replaySpeedLabel`（0.5× / 0.75× / 1× / 1.5× / 2×）与 `ReplaySpeedRow`（label `回放速度` + 5 chips，FittedBox 防溢出）。位置：空闲开始卡（开始/导入之间；live/archive 都有，enabled 非 importing 且非 active）、活动回放控制面板（回放块之后）、终端回放面板（session 行之后）、窗口化 HUD（回放块后）、窗口化终端 dock（已用时后）；非回放 live/archive 面板/HUD/dock 不显示。右侧 rail 回放块：细进度条 + 当前倍速 `live-replay-speed`。Keys：`live-idle-speed-{0.5,0.75,1.0,1.5,2.0}`、`live-control-speed-*`、`live-hud-speed-*`、`live-dock-speed-*`（`_replaySpeedKey`：整数一位小数，分数去尾零 → 0.75 的 key 是 `-0.75` 而非 `-0.8`）、`live-replay-speed`。空闲/终端改速只更新状态，不调用 bridge；活动回放才调 `setReplaySpeed`。
- 实测（同一次 0.75×→0.5× 运行）：`replay started speed=0.75` → 10:52:44.464 `call setReplaySpeed` → 屏幕 05/06：chip 0.5× 高亮、rail `0.5×`、进度继续到 51666/51666；结束 `tracked=true`、278,853 点、97.5% 点包、inputDropped=1、`用时 00:40`。0.75× 新会话另一次（`L_20261224_105006_H`）tracked=true、257,807 点、759 匹配、72.4 ms、90.6% 点包。
- **默认 0.75× 的原因**：模拟器上 1.0× 一次诊断（`L_20261224_103948_H`）只收到 37,209/47,096（79.0%），FAST-LIO2 报「已停止 · 时间戳或 IMU 中断」→ `tracked=false`、totalPoints=12,331、PCD 仅 197 KB；0.75× 在调优后两次新会话均跟踪（90.6% / 97.5%）。1×/1.5×/2× 仍一键可选（真机预期可用，未测）。模拟器送包率有波动：调优前一次 0.75× 新会话 80.9% 未跟踪。

### 15.3 路径/轨迹

- 数据源：原生 `SlamPipeline` 已在每个 processed scan 写 `trajectory.csv`（`scan_s,tracked,x_m,y_m,z_m,qx,qy,qz,qw,imu_gaps,matches,processing_ms`，flush）。`lib/viewer/trajectory.dart`：`TrajectoryCsv.parse/readFile` 仅保留 `tracked==1` 且 x/y/z 有限的行（跳过表头/未跟踪/坏行/未写完行；读文件 best-effort，缺失→空）；`trajectorySidecarPathForPcd` 把 `ZZ/x.pcd` → `ZZ/x_trajectory.csv`。
- `MappingTaskController`：`_readTrajectory(seq, {force})` 在每次 `_previewOnce`、`_pollOnce` 及结束时读取 `_cacheTrajectoryPath`（原生写到 cache）；有变化且 ≥2 点→`viewer.setTrajectory(points)`；`_trajectoryReading` 防重入；`_finalizeTrajectory` 在 stopMapping 后（轨迹文件已关闭）再读一次并复制到 `ZZ/<base>_trajectory.csv`（best-effort，PCD 本身已保存）。`_trajectoryPointCount` 供状态/测试。
- 渲染：`PointCloudViewerController.setTrajectory(List<vm.Vector3> world)` 转 viewer 轴存 `_trajectory`（独立字段；`clear()` 清，`beginLivePreview()`/`loadSnapshot()`/`resetView()` 保留）；`buildFigures()` 在云 Group3D 之后、坐标轴之前加入 N−1 条 `Line3D`（`#FFFFB300`，宽 2.6）与最新位姿 `Point3D`（`#FFFFE082`，宽 5.0），全部经同一 `-pivot` 平移；`hasTrajectory/trajectoryPointCount/trajectoryViewer` getter。无路径时 figures 与原 5 项一致（旧测试不变）。
- 后查看：`PcdViewerPage._load` 在 PCD 载入后 `await TrajectoryCsv.readFile(trajectorySidecarPathForPcd(filePath))`；`_viewer.hasData && length>=2` → `setTrajectory`，否则 `clearTrajectory`（重试/重新加载同样更新；带 `_loadSeq` 防旧请求覆盖）；`数据概览` 展开时新增 `轨迹` 事实（key `pcd-viewer-fact-trajectory`，`N 点`），无侧车/仅 1 点不显示也不绘图。全屏/适配/显示切换/选区/分享不影响轨迹；不重新加载 PCD。
- 实测：侧车 `L_20261224_105227_H_trajectory.csv` 存在（207 个 tracked 位姿）；实时、结果、后查看截图均可见暖金路径（本次录制运动范围小，路径为 pivot 附近的小环）；后查看概览 `轨迹: 207 点`。侧车为应用私有 0600 文件（其他应用/adb shell 不可读；仅本应用后查看使用；分享仍只发 PCD），旧 PCD 无侧车即无路径。
- 测试：`viewer_trajectory_test.dart` 4（仅 tracked、坏行/未完成行、读文件、侧车路径）；controller +2（live 预览追加/预算/相机保持；轨迹世界→viewer、图元、适配/重载保留/清除/clear）；task +3（实时变速与记忆、预览追加与跳过快照/相机保持/revision 重置、轨迹 CSV 叠加与侧车复制）；engine +2（原始 Map 预览解码、错误映射）；live +5；pages +3。

### 15.4 测试、APK 与已知限制

- `flutter analyze`：No issues found；`dart format --output=none --set-exit-if-changed lib test` 0 changed；`flutter test` **231 全过**（acq 20 / live 33 / files+license 97 / engine 10 / task 21 / viewer 50）。
- **APK**：`releases/mobilescaner-0.20.0-debug.apk` 133,652,960 B，SHA-256 `74B00D862368C7A548EF238D4595C74569B34A1813169B9F9DDAAC8E7DFEF64C`；`SHA256SUMS.txt` 已追加。清空 `intermediates/apk/debug` 重打包后从 152 MB 恢复 133.65 MB（zip 打包空洞 18.4 MB；源码未变）。
- **限制**：
  * 仅 Android 模拟器实测（x86_64 / SwiftShader）；真机、其他平台未运行。模拟器 1.0× 丢包 → 引擎时间戳/IMU 中断；默认 0.75×（调优后 2/2 新会话跟踪；调优前一次 80.9% 丢包未跟踪）；更高倍速对设备 CPU/送包要求更高。
  * 同进程「再次建图」第二次回放在本轮一次模拟器实测中失败（session 3：processed 222、totalPoints 0、saved=false、tracked=false；预览块全程 total=0，疑似 FAST-LIO2 二次初始化限制）；强制停止应用重开后新会话正常。未在 0.20 修复；UI 重试/再次建图路径仅有 widget 测试。首次运行后的「再次建图」请在真机复测。
  * 实时预览 12,000 点上限（均匀抽样，最新点保留）；最终 PCD 载入恢复 25,000。10 Hz 为原生预览更新上限；首帧出现需 FAST-LIO2 约 3–4 s 初始化（占位 `等待数据输入` 期间）。
  * 轨迹仅为叠加显示，不写入 PCD、不随分享导出；侧车 0600 私有；录制运动幅度小时路径视觉上很短。
  * 未推送 GitHub（远端不可达；用户未授权 push）。

---

## 16. 0.21.0：简洁建图首页 · 回放中变速 · 文件全选 · Capture 图标 · PCD 去分享 · 体素密度（全量保留、不丢旧点）· 轨迹可开关（2026-12-24）

证据：`docs/evidence/0.21/`。版本 `0.21.0+30`（APK 134,288,094 B，SHA-256 `352F5D05…EECEDE7`；`flutter test` 240 全过；`flutter analyze` clean）。用户要求：回放速度不要放建图首页、导入测试移出建图、页面简洁；文件系统全选；APP logo 换成 Capture 同款；PCD 查看器去分享；显示改“点云密度”并由用户选，不按点数截断、不在播放/建模时优化掉先前模型（关键是通过累计点云观察扫描完整性）；轨迹可选择性显示。

### 16.1 建图首页与回放入口

- `LiveStartCard`：待机/状态 → 实时建图|保存录包 → 开始建图/开始录包。删除 `导入测试`（含 live 页 `_importTest`、`pickReplayFiles`、`importing`、`file_picker` 引用）和空闲 `回放速度` 行；`live_mapping_page.dart` 不再有导入逻辑。回放唯一入口：文件 tab → 录包卡片（3 点菜单/弹层）→ **`回放测试`** → AppShell `_onReplayFile` → `task.startReplay(path)`。`MappingTaskController.importAndStartReplay` 保留但 UI 不再调用（测试仍覆盖）。
- 速度 UI：`ReplaySpeedRow` 仅在 `task.isReplay && phase == capturing` 渲染于全屏 `控制` 面板（`live-control-speed-{0.5,0.75,1.0,1.5,2.0}`）和窗口化 `LiveHud`（`live-hud-speed-*`）；rail `live-replay-speed` 仅 capturing 显示。终端/空闲/非回放：无 chips、无读数、无 `live-import-test`；终端面板/dock 无导入、无速度（`live-dock-speed-*`、`live-idle-speed-*` 删除）。`再次建图/重试` 沿用 `task.replaySpeed`；`setReplaySpeed` 在活动回放时仍调 `bridge.setReplaySpeed`（0.20 的原生锚点重排不变；0.21 未改 Java 回放变速实现）。
- 实测：idle 仅三块（01）；文件弹层 `回放测试` 为主操作（02c）；活动回放控制面板 5 chips（11）；终端无导入/速度（12/13）。

### 16.2 文件页多选 / 全选

- `FileManagerPage`：`_selecting/_selectedPaths/_batchBusy`；`选择`（`files-select`）或长按卡片进入；卡片 `RecordedFileCard(selectionMode, selected, onLongPress)` 显示圆形勾选（`file-check-<name>`）、隐藏 3 点；页头摘要 `已选 N 个` + `完成`（`files-select-done`）；选择条 `files-selection-bar`：`files-selection-count`、`files-select-all`（`全选`/`取消全选`，只对当前筛选可见文件；其它筛选选中保留）、`files-batch-share`、`files-batch-delete`。批量分享：一次 `Share.shareXFiles`（可注入 `shareFiles` 供测试）；批量删除：确认 `删除 N 个文件？`（`files-batch-delete-dialog/-cancel/-confirm`）→ 逐个 `deleteFile`、部分失败继续 → toast `已删除 N 个` / `已删除 X 个，失败 Y 个`。重扫剔除消失路径；空列表自动退出；批量中禁用；既有单文件操作不变。测试 `file_manager_page_test` 17 项（filter-aware 全选、批量分享顺序、删除确认/取消/容错、清理、1.3×）。
- 实测：24 文件 → `全选` → 已选 24 个、取消全选、分享/删除可用（02/02b）。

### 16.3 图标与 PCD 查看器

- 启动图标：复制 Capture 的 `mipmap-*/ic_launcher.png`、`mipmap-anydpi-v26/ic_launcher.xml`、`drawable-*/ic_launcher_foreground.png`，加 `values/colors.xml` 的 `ic_launcher_background=#FFFFFF`；`BrandMark` 改渲染 `assets/branding/capture_logo.jpg`（Capture `LoGo.jpg`，pubspec assets 声明）。App info 截图确认（14）；应用名仍 MobileScaner。
- `PcdViewerPage`：移除 `分享` 按钮、`_share`、share_plus 引用；右下三工具 `适配 / 显示 / 全屏|退出全屏`（`pcd-viewer-fit/display/fullscreen`）；文件页分享保留。`pcd_viewer_page_test` 17 项。

### 16.4 点云密度（体素）取代点数预算：全量源点 + 空间采样 + 不淘汰旧点

- **删除点数预算概念**：`ViewerSettings.displayBudget`、`kViewerDefaultDisplayBudget`、`kViewerDisplayBudgetOptions`、`snapViewerDisplayBudget`、`viewerBudgetLabel`、`setDisplayBudget`、设置 `viewer-budget-*`、实时 `kLivePreviewDisplayBudget` 全部移除。`PcdFileParser.parse` 不再接受 maxPoints，也不做步进抽样：ASCII/binary 均解析全部有效点（`PcdParseResult.points` 全量；`sourcePointCount` 仍为原始计数）。`显示点数` 仅作为显示统计存在。
- **密度模型**：`enum ViewerDensity { sparse('稀疏',0.40), standard('标准',0.25), dense('密集',0.15), ultra('超密',0.08) }`（`voxelMeters`，`chipLabel` 如 `标准 0.25m`）；`ViewerSettings.density` 默认 standard；`setDisplayDensity(d)`。设置面板 `点云密度` 四 chips：`viewer-density-{sparse,standard,dense,ultra}`；`restoreDefaults` 重置为标准并重建（不重载 PCD）；状态面板 `live-status-density`。
- **数据结构**（`PointCloudViewerController`）：
  * `_sourcePoints: List<Point3D>` — 世界/PCD 坐标的**全部**源点：`loadSnapshot` 时 = 解析出的全部点；live 时 = 累计收到的全部注册点（每次 append 都追加，从不淘汰）。`_previewSourceCount = max(totalPoints, _sourcePoints.length)`。
  * `_activeVoxelKeys: Set<int>` — 当前显示集占用的体素 key（`(ix<<42)|(iy<<21)|iz`，21 bit/轴，±2 km@1mm）。`_displayPoints` = 每占用体素按注册顺序保留的第一个代表点（转为 viewer 轴）。`_rebuildDensityView()` 遍历全部 `_sourcePoints` 以当前 `density.voxelMeters` 重建；`_rebuildColorLists/_rebuildSceneBounds/_refreshActive` 照旧。
  * **live append**（`appendLivePreviewPoints`）：解析每个 16B 点（有限性检查）→ `_sourcePoints.add(...)` → 若 `_activeVoxelKeys.add(_voxelKey(...))` 则把该点加入显示集并重建颜色/边界/渲染集。已占体素的新点只入 `_sourcePoints`，**不替换旧代表点、不删除任何旧显示点**；无总点数上限，显示点数随新区域（新体素）增长。新区域持续加入 ⇒ 大范围扫描不会因固定点数预算而只显示局部/逐步稀疏化旧区。
  * **density 变更**（`setDisplayDensity`）：清 `_activeVoxelKeys` → 从全部 `_sourcePoints` 按新间距重采样（sparse 合并旧体素；ultra 恢复细节，因为原始点均在）→ 重算颜色/边界/选区（有 polygon 则 `_reapplySelectionWithPredictedScale`）→ 刷新；**不读文件、不重置相机/pivot/轨迹**。`restoreDefaults` 同样从源点重建。
  * `loadSnapshot` 仍重置 firstLoad 的相机/选区；`beginLivePreview` 清空 `_sourcePoints/_activeVoxelKeys/_displayPoints`（新 session/revision）；`clear()` 清全部；回退快照后若预览恢复：保留快照全部源点，转为 `_livePreview=true`、`_previewSourceCount=_sourcePoints.length`、按当前密度重建显示，再增量追加（`_result` 置空）。
  * 交互临时 LOD 未变：`_currentRenderPoints` 在 `_isInteracting && length > kViewerInteractionPointLimit (25,000)` 时临时步进抽样，松手 180ms 后恢复完整显示集；`_sourcePoints` 与密度不变。
- **测试**（controller/parser）：30,000 点 largeCloud（x 0.1–10.1m, z ±1m）：显示 稀疏 156 / 标准 369 / 密集 952 / 超密 3,267；源 30,000 不变；密度切换 parser.calls 仍 1、相机/旋转中心不变。live：旧 3 点 + 26,000 新体素点 → 显示 26,003（>旧 12,000 上限），旧 3 点在渲染集；同体素追加不增显示、源计数 26,004；10,003 源点（3 旧 + 100×100 12cm 网格）→ 标准 2,307 / 超密 10,003 / 稀疏 903 / 标准 2,307，旧点始终在。parser：ASCII/binary 全量、无步进。PCD 页：40 点密集云密度排序 `dSparse < dStandard < dDense < dUltra ≤ 40`、源点 40 不变、loadSnapshot 仍 1 次、相机/pivot/轨迹保留。
- **实测（后查看 `L_20261224_115817_H.pcd` 283,385 源点）**：标准 0.25m → 显示 20,707（05）；稀疏 0.40m → 9,443（09）；超密 0.08m → 112,186（08）；源点与概览“原始”始终 283,385；轨迹 208 点在各密度保留。live 默认标准：00:12 源 87,074（03）→ 结束 279,980（clean run）。

### 16.5 轨迹显示开关

- `ViewerSettings.showTrajectory`（默认 true）；`copyWith/equality/toString` 更新；`PointCloudViewerController.setShowTrajectory(bool)`、`trajectoryVisible => showTrajectory && _trajectory.length >= 2`（`hasTrajectory` 仍只表示数据存在）；`buildFigures()` 仅在 `showTrajectory` 时加暖金线/最新位姿标记。显示设置 `点云显示`：`viewer-toggle-trajectory`（`轨迹` SwitchRow，位于坐标轴后，07）。数据/侧车/后查看加载逻辑不变（0.20）；隐藏不清数据、不重载，再开即恢复；概览 `轨迹: N 点` 保留（10：隐藏后画布无金线，概览仍 208 点）。live 测试验证开关；pages 测试验证隐藏/恢复与不重载。

### 16.6 回放实测（0.75× 默认，51,666 条 .zz）与模拟器敏感性

- **干净运行 A** `L_20261224_120344_H`（03/04，宿主机空闲）：pointReceived 45,798/47,096=97.2% · IMU 4,548 · inputDropped 1 · processed 227 · **totalPoints 279,980** · mapPoints 6,494 · matches 737 · 28.9ms · **tracked=true** · PCD 4,479,839 B；预览 111 次读取 / 93 个非空块（2,320→8,192）/ 仅 2 次 `snapshotPcd` 回退。
- **干净运行 B** `L_20261224_115817_H`（05–10 的地图）：pointReceived 46,456=98.6% · 4,560 IMU · dropped 1 · processed 227 · 283,385 点 · mapPoints 6,439 · 742 匹配 · 26.3ms · tracked=true · PCD 4,534,319 B（`POINTS 283385`，SHA-256 `A28BE876…B18105`）。
- **失败记录（诚实）**：0.75× 另有 3 次在宿主机同时跑代理测试/构建或执行 `uiautomator dump` 时丢包→FAST-LIO2 失步：`L_20261224_115501_H`（26,475 点，44,362 包，tracked=false）、`L_20261224_115626_H`（00:14 仍 98,635 点/706 匹配，后失步，115,192 点，44,487 包，tracked=false）、`L_20261224_120112_H`（活动面板截图 11 的运行；uiautomator dump 期间失步，94,761 点，45,633 包；00:10 时 65,318 点/1,009 匹配/166.7ms）。失败时默认体素显示仅 4.7k–10k 点（少于旧 12k 上限），说明主因是模拟器时序/宿主机负载，而非渲染量；宿主空闲后 A/B 均跟踪（97.2%/98.6%）。默认仍 0.75×；1× 在 0.20 诊断丢 ~21% 包，本轮未重测；真机本轮未测。
- **变速**：0.21 仅将速度控件改为“仅回放采集中”；`setReplaySpeed`/原生锚点重排沿用 0.20（0.20 实测 0.75→0.5：97.5% 包、tracked=true、278,853 点）；0.21 live 测试 33 项覆盖 chips/bridge/rail；活动面板截图 11。本轮未再跑一次干净的 0.21 实时变速回放。

### 16.7 测试、APK、限制

- `dart format` 71 文件 0 变更；`flutter analyze` clean；`flutter test` **240 全过**（acq 20 / live 33 / files+license 105 / engine 10 / task 21 / viewer+root 51）。
- `releases/mobilescaner-0.21.0-debug.apk`：134,288,094 B，SHA-256 `352F5D05D0262032AFC5B899D4D81DE2C0DBC2E9547EF90B1650D3332EECEDE7`（clean 重打包无 zip 空洞；`SHA256SUMS.txt` 追加）；APK 已安装启动。
- 限制：仅 Android 模拟器；模拟器对宿主机负载/`uiautomator dump` 敏感（回放期间避免）；`再次建图` 同进程二次回放限制未修复未重测；实时密集/超密未做帧时间测量（慢设备选稀疏/标准）；轨迹叠加/私有侧车不进 PCD 不导出，旧 PCD 无路径；批量删除/系统分享面板仅 widget 测试；真机本轮未测；0.21 交付时未推送 GitHub（0.22 轮已获授权并补推，见 §17）。

---

## 17. 0.22.0：全屏右侧建模数据可折叠（默认折叠）· PCD 查看器「显示设置 / 地图工具」双浮窗（选区、旋转中心、重新加载、数据概览）（2026-12-24）

证据：`docs/evidence/0.22/`。版本 `0.22.0+31`（APK 134,300,202 B，SHA-256 `ECFAB205…99B13FB`；`flutter test` 245 全过；`flutter analyze` clean）。本轮用户授权推送 GitHub：0.21.0（`1d45a70`）已推送 `origin/main`（快进 0304622→1d45a70）与 `origin/feature/live-capture-fusion`；0.22.0 提交后同样推送。

### 17.1 全屏右侧建模数据可折叠，默认折叠

- `live_mapping_page.dart`：`_LiveMappingPageState` 新增 `bool _infoExpanded = false`；`_buildRightInfoCorner(pageWidth)`：折叠 → `_InfoCollapsedPill`（`live-info-collapsed` 包 `_InfoToggleButton` key `live-info-toggle`：bar-chart 图标 + `数据` + chevron-down，right 10 / top 8，高 36；无任何数据文字）；展开 → `_RightInfoRail(task, onToggle)`（原 `live-right-info`：状态 pill → 用时 → 任务 → 回放进度（仅展开且采集中才含 `live-replay-speed`）→ divider → 指标/录包统计；顶部新增 `收起` 行（`live-info-collapse` 包同一个 `live-info-toggle`，chevron-up + `收起`））。
- 状态：fresh page 默认折叠；`_onTaskChanged` 在 `phase == starting`（idle→starting、再次建图/重试/replay restart）与 `idle` 时重置 `_infoExpanded=false`；active/stopping/terminal 与跨浮层、跨 Tab、窗口化往返保持用户展开状态。右侧停靠浮层（状态/显示/结果）打开时仍隐藏右栏与胶囊（原逻辑），关闭后恢复。窗口化 HUD/终端 dock、idle 不变。
- 与 `控制` 面板共存：左上 `控制` 不变；`控制` 打开时折叠胶囊/展开栏仍在右侧，可随时切换；展开栏不再与左面板重叠（几何测试沿用）。800×360@1.3× / 914×411 / 1280×720 无溢出。
- 测试（live 33）：默认折叠（无 rail/readout keys、仅 pill、几何）；展开/收起；控制面板打开时两向切换；结果/状态/显示浮层关闭后保持原展开状态；再次建图重置折叠；archive/replay/terminal；1.3× 与 AppShell 全屏往返。
- 实测：03 采集中默认折叠（`控制` + `数据` 胶囊，画布洁净）；04 展开（00:13 / 回放 19699/51666 / 0.75× / 96,978 点 / 672 匹配 / 19.9ms / `收起`）；01/02 终端折叠/展开（285,061 点 / 777 / 36.9ms / 用时 00:32）。

### 17.2 PCD 回看页：显示设置只做显示；地图操作独立 `地图工具` 浮窗

- **`ViewerSettingsPanel`**（`viewer_settings_page.dart`）：新增 `includeMapTools = true` 参数；`_InfoRow` 公开为 `ViewerInfoRow`。`includeMapTools:false`（回看页 `显示`）只渲染 点云显示（点大小/着色/背景/坐标轴/轨迹）+ 点云密度 + 显示默认值（`恢复默认`，`viewer-reset-defaults`）；`includeMapTools:true`（默认，实时建图页 `显示`）保持旧完整面板（显示 + 密度 + 自由选区 + 视角与默认值〔旋转中心归零/恢复默认〕+ 数据概览）。实时页代码零改动、live 33 测试通过。
- **`MapToolsPanel`**（新 `lib/ui/map_tools_panel.dart`，`map-tools-scroll`）：`PanelScrollBody` 内：
  * 自由选区：`viewer-selection-toggle`（开始选区/退出选区）、`viewer-selection-clear`（清除选区，仅 hasSelection）、`viewer-selection-summary`（`已筛选：显示 N / M 点`）。宿主 `onRequestClose`：进入/退出选区后自动收起浮窗让出画布；画闭合圈自动筛选并退出选区模式（controller 原逻辑）；清除选区保持浮窗。
  * 旋转中心：`viewer-pivot-current`（当前旋转中心，数值显示 `-0.00`→`0.00`）+ `viewer-reset-pivot`（旋转中心归零）；双击选点仍由控制器处理。
  * 地图：`viewer-map-reload`（重新加载 / 重新加载中…，加载中禁用并显示 `正在重新加载…` 进度行）。
  * 数据概览：`viewer-info-source` / `viewer-info-display` / `viewer-info-render`（交互降采样 / 已筛选 trailing）/ `viewer-info-pivot`（keys 同旧，从显示移来）。
- **`PcdViewerPage`**：`_ViewerPanel { display, mapTools }` + `_panel`（null=关闭）；`_openPanel/_closePanel/_toggleDisplay/_toggleMapTools`；`OverlayPanel` 标题：`显示设置` 或 `地图工具`；内层 `ViewerSettingsPanel(key: pcd-viewer-display-panel, includeMapTools:false)` / `MapToolsPanel(key: pcd-viewer-map-tools-panel)`；同一时间一个面板；打开时工具簇隐藏；`PopScope`/`_handleBack`：当前浮窗 → 退出全屏 → 页面。
  * 工具簇 4 个：`pcd-viewer-fit`（适配）· `pcd-viewer-map-tools`（**工具**，蓝，`Icons.handyman_rounded`）· `pcd-viewer-display`（显示，蓝）· `pcd-viewer-fullscreen`（全屏/退出全屏）；`pcd-viewer-share` 仍不存在。
  * `_reloadMap`（`viewer-map-reload`）：调用 `_load()` 重读 PCD + 侧车。已有数据时 `_loadCompleted` 不降为 loading、旧云保留；控制器 `loadSnapshot` 非 firstLoad 保留相机/pivot、对活动选区重新投影（`_reapplySelectionWithPredictedScale`）；轨迹侧车重读；成功 toast `已重新加载`，失败且已有旧数据 toast `重新加载失败`（不切 error 占位）、按钮恢复；`_readFileSize` 更新大小。首次失败仍 error/retry。
- 测试（`pcd_viewer_page_test` 17→22）：显示仅显示项（8 个地图操作 keys 全不在显示）；工具按钮/面板/右侧停靠/互斥/返回；选区全流程（面板自动收起→画圈→筛选→重开摘要→清除→重开退出）；旋转中心归零；数据概览；重新加载成功（4→9 点、侧车 4→5，统计/轨迹/大小更新、相机/pivot/浮窗保持、2 次加载）与失败保留旧云；全屏重载保持全屏/浮窗；恢复默认；四工具 914×411 / 1280×720+1.3× / 800×360+1.3×；无分享。`test/files test/license` 110；全套 245。
- 实测（窗口模式，`L_20261224_150631_H.pcd`）：四工具 05；`工具` 面板 06；重新加载 07（Toast `已重新加载`）；开始选区→面板收起 08；合成触控 `input motionevent DOWN/MOVE/UP` 画圈→`选区完成：显示 18804 / 20746 个点` 09；重开工具摘要+清除 10；清除恢复 11；显示窗口只显示项 12；概览 原始 284,871 · 显示 20,746 · 轨迹 208 点 13。

### 17.3 回放实测、APK、限制

- 0.75× 默认、51,666 条 `.zz`、宿主机空闲，两次 fresh-start 均 `tracked=true`：
  * `L_20261224_150508_H`：pointReceived 46,868/47,096=99.5% · IMU 4,560 · inputDropped 1 · processed 227 · **285,061 点** · mapPoints 6,461 · **777 匹配** · 36.9ms · PCD 4,561,135 B（01/02）。
  * `L_20261224_150631_H`：46,862=99.5% · 4,560 IMU · dropped 1 · processed 227 · **284,871 点** · mapPoints 6,460 · **742 匹配** · 89.8ms · PCD 4,558,095 B（4.35MB，`POINTS 284871`，SHA-256 `3CD678B2D8B6114AFEA0474EA989956AC2C57D695E62079CFE0CDA6E866F24F9`）；后查看 原始 284,871 · 显示 20,746 · 轨迹 208 点（05–13）。
- 校验：`dart format --output=none --set-exit-if-changed lib test` 72 文件 0；`flutter analyze` clean；`flutter test` 245 全过（acq 20 / live 33 / files+license 110 / engine 10 / task 21 / viewer+root 51）。
- APK：`releases/mobilescaner-0.22.0-debug.apk` 134,300,202 B，SHA-256 `ECFAB205FD8369980F2141B826D2F880B1460DAB906A08626E52CF98C99B13FB`（无 zip 空洞；`SHA256SUMS.txt` 追加；已安装验证）。
- 限制：仅 Android 模拟器；真机未测；0.21 的模拟器时序敏感（宿主机负载/uiautomator dump）、默认 0.75×、1× 未重测、同进程再次建图限制仍在；选区是显示过滤（不删除/不导出/不裁剪；清除恢复全量），模拟器用合成触控画圈验证、正常触摸由 widget 测试覆盖；选区开关自动收起工具浮窗为设计选择；重新加载失败且侧车同时缺失的极端组合可能按现有 `_load` 清轨迹（常规失败保留旧云已测）；全屏重载/四工具布局由 widget 测试覆盖，模拟器为窗口模式；实时页仍保留旧的完整 `显示` 面板（含选区/旋转中心/概览）；轨迹/密度/文件全选/图标/速度行为沿用 0.21；无 golden 像素回归。

---

## 18. 0.23.0：实时建模「跟随当前位姿」视角——局部约 5 m 近场窗口随路径移动、5 m 参考环、跟随/全局切换（2026-12-24）

证据：`docs/evidence/0.23/`。版本 `0.23.0+32`（APK 134,308,942 B，SHA-256 `D5FEC0EE…FFE11F1D`；`flutter test` 251 全过；`flutter analyze` clean）。用户目标：把实时建模比例放大到约 5M、画面随移动路径变化，方便操作人员判断**附近**建模质量；鼓励加入更符合操作的方案。GitHub：0.21（1d45a70）、0.22（01501ad）已推送；0.23 提交后同样推送 `origin/main` 与 `feature/live-capture-fusion`。

### 18.1 方案与语义

- **“约 5M”落实为局部 ≈5 m 近场半径**（默认 3.0× 缩放下短边可见半径 5.0m，≈10m 高的局部窗口；2400×1080 横向约 22m）。旧 3× 全局视图短边半径约 13m；新默认显著放大到人周围约 5m，正对“看附近建模质量”。（若用户本意是 5× 放大：跟随中双指缩放可改可见半径；常量 `kViewerFollowRangeMeters=5.0` / `kViewerFollowSceneHalfExtent=15.0` 是唯一调参点。）
- **默认跟随**：实时建图/回放（liveMapping）默认 ON，每个新任务重置 ON；后查看页不变（从不启用 follow → 全局 3×、无参考环）。首个跟踪位姿到达前（预热）保持原全局视图；首个位姿到达时切到局部 5m 跟随（重设默认相机一次）。
- **随路径移动**：pivot/焦点 = 最新跟踪位姿；位姿每次变化 pivot/场景中心移动；云/轨迹保持世界坐标不动 → 局部窗口内看到的云随人移动（01→02 可见窗口滚到后续云区）。窗口大小固定，不随累计地图变大而缩小。**不做自动朝向旋转**（避免眩晕）；旋转/缩放由用户控制并在位姿更新间保留。
- **5m 参考环**：跟随 + `坐标轴` 开启时，在位姿高度水平面画 40 段半透明青色环（#6600E5FF，半径 5m），琥珀支点 + 亮金最新位姿标记在环心；是尺度参考，不是裁剪边界；关坐标轴/关跟随隐藏。
- **跟随 ↔ 全局**：`跟随位姿` 行（pin 图标 + 标签 + `约5m`/`全局` + Switch；整行 key `live-follow-toggle`，行 key `live-follow-row`；语义 `跟随当前位姿（局部约5m）` / `切换为全局视角`）。位置：全屏 `控制` 面板 active（session 行后、`live-stop` 前）& terminal（session 行后、再次建图前）；窗口化 HUD；窗口化终端 dock。仅 liveMapping（实时/回放）显示；保存录包与 idle、右栏/`数据` 胶囊不显示。ON = 默认相机 + 最新位姿 + 局部 5m；OFF = 默认相机 + pivot 原点 + 整图全局边界（旧 3× 概览，非 fit-all，可再双指缩放/适配）。终端态也可切全局检查整图再决定再次建图；偏好保留到下一次任务开始重置 ON。

### 18.2 控制器/任务接线（lead）

- `point_cloud_viewer.dart`：
  * 常量：`kViewerFollowRangeMeters=5.0`、`kViewerFollowSceneHalfExtent=kViewerFollowRangeMeters*kViewerDefaultUserScale`（15.0）、`kViewerFollowRingSegments=40`；`kViewerDefaultUserScale` 仍 3.0（后查看不变）。
  * 字段：`_followEnabled`（默认 false，后查看安全）、`_followSource`（最新位姿，世界/PCD 坐标）。getter：`followEnabled`、`followActive = enabled && source != null`、`followPoseSource`、`followRangeMeters`。
  * `setFollowEnabled(bool)`：变更时取消交互计时；重设默认相机；ON 且有位姿 → pivot=`_toViewerAxes(_followSource)`；否则 pivot=零；`_rebuildSceneBounds`；刷新渲染/通知。ON 无位姿：保持全局直到 `updateLivePose`。
  * `updateLivePose(sourcePose)`：有限性校验；相同位姿直接返回；存 pose（即使 follow OFF，之后 ON 可立即追上）；若 follow ON：首个位姿重设默认相机；pivot=pos in viewer axes；`_rebuildSceneBounds`（固定局部 ±15）；`_refreshActive`；通知。不重置相机（保留旋转/缩放/平移）。
  * `_rebuildSceneBounds`：`_followActive` → `Aabb3(-15..15)` 固定局部（即使 display 空/地图很大）；否则原逻辑（相对 pivot 的 max abs）。
  * `resetView`（适配）：默认相机；followActive → pivot 最新位姿 + 局部；否则原点 + 全局。
  * `clear`：`_followSource=null`（`_followEnabled` 由宿主下次任务设置）；`beginLivePreview`：pivot 若 followActive 则最新位姿；`loadSnapshot` firstLoad/empty 分支的 pivot 在 followActive 时取最新位姿（最终完整 PCD 仍以最后位姿为中心局部显示）；后续 load 保留 pivot。
  * `buildFigures`：followActive && showAxes → 40 段 `Line3D` 青色环（半径 5m，y=0 的相对位姿高度水平面；x/z 为 viewer 水平面），置于点云组之后、轨迹/坐标轴之前；之后原有轨迹线/最新位姿标记/3 轴/支点不变。
  * 选区/密度/轨迹/`_sourcePoints` 机制完全不变；follow 不影响裁剪或数据；仅改变 pivot/场景尺度/显示中心与参考环。
- `mapping_task_controller.dart`：`_followPose=true` 默认；`followPose` getter；`setFollowPose(bool)` → `_viewer.setFollowEnabled` + notify；`startTask` 重置 `_followPose=true`，`_viewer.clear()` 后 `setFollowEnabled(true)`；`_readTrajectory` 解析到跟踪位姿后（非空）先 `_viewer.updateLivePose(points.last)`，再按点数变化 `setTrajectory`。`clearResult` 不改偏好；下一次 start 重置 ON。
- 实测（0.75× 默认，干净运行 `L_20261224_153335_H`）：pointReceived 46,040/47,096=97.8% · IMU 4,560 · dropped 1 · processed 227 · **281,187 点** · mapPoints 6,450 · **750 匹配** · 83.5ms · **tracked=true** · PCD 4,499,151 B（POINTS 281187，SHA-256 `46FB0949D61D012821CD36F423EED9ECD594C082DDB9A0479D519708A922BB8C`）· 用时 00:32。
  * 01 跟随早期：局部窗口内致密点云 + 青环 + 金路径 + 中心位姿，仅控制/数据胶囊；02 约 6s 后：窗口随路径滚到后续云区，远端已出局部窗，环/位姿仍居中。
  * 04 结果：最终位姿局部视图 + 完整金路径环 + 281,187/750/83.5ms；03 终端控制面板：跟随位姿·约5m·ON + 局部云；05 点开关 → 全局：环消失、整图（含远处橙色簇）回到旧 3× 概览，开关显示全局。
  * 首次尝试 `L_20261224_153216_H` 在回放中连续截图+打开控制时丢包（43,601=92.6%，92,399 点，matches 0，tracked=false）；回放中只快速截两张、结束后再开面板的干净重试即跟踪（97.8%）。AVD 时序敏感，默认仍 0.75×；1× 未重测；同进程再次建图限制仍在。

### 18.3 测试、APK、限制

- 测试 **251 全过**：acq 20 / live 36（+3：跟随+轨迹、无轨迹 live、窗口化/归档无行/布局） / files+license 110 / engine 10 / task 22（+1 跟随生命周期） / viewer+root 53（+2：跟随 5m 数学/pivot/相机保留/全局切换/环/预览重置/轨迹保留）。`dart format` 72 文件 0 变更；`flutter analyze` clean。
- APK：`releases/mobilescaner-0.23.0-debug.apk` 134,308,942 B，SHA-256 `D5FEC0EE1D7C22E120C4E264F16B9FC995B47427CE558581C00E79EDFFE11F1D`（无 zip 空洞；`SHA256SUMS.txt` 追加；已安装验证）。
- 限制：仅 Android 模拟器；真机未测；AVD 回放中对中途交互敏感（一次失败见上）；跟随仅用位置（不自动朝向旋转）；5m 为默认 3× 下短边可见半径，双指缩放可改；全局=旧 3× 概览非 fit-all；最终结果/终端保持最后位姿局部跟随（终端可切全局），后查看仍默认全局 3×；跟随中双击/归零 pivot 会被下一位姿重设；`再次建图` 同进程二次回放限制仍在（仅 mock/UI 测试）；无逐帧率测量/golden；0.21/0.22 的右侧数据折叠、显示/工具双浮窗、密度/轨迹/全选/图标/回放中变速行为保持。

---

## 19. 0.24.0：正交投影默认（可选透视）· 超密默认 · 视野模式 室内1m/标准5m/室外10m · 局部邻域渲染边界 · 控制面板只留按钮 · 独立退出全屏（2026-12-24/25）

证据：`docs/evidence/0.24/`。版本 `0.24.0+33`（APK 134,323,522 B，SHA-256 `66471521…15FB6B9`；`flutter test` 260 全过；`flutter analyze` clean）。GitHub：0.21/0.22/0.23 已推送；0.24 提交后同样推送 `origin/main` 与 `feature/live-capture-fusion`。用户反馈：PCD“透视”/边界不明确（怀疑密度）→ 默认密度最高、边界更明确；视角多种模式（室内~1m、室外~10m）；控制界面不显示任何数据、只留控制按钮；退出全屏单独按钮。

### 19.1 投影：正交默认 + 可选透视

- `point_cloud_viewer.dart`：`bool _perspective=false`；`perspective` getter；`setPerspective(bool)` 仅 `_safeNotify(scene:true)`。`_buildProjectionMatrix` 用 `_perspective`（旧版读 `_viewerConfig.perspective`，DiTreDiConfig 默认 true → 透视）；`_viewerConfig` 显式 `perspective:false`。双击拾取/选区投影复用同一矩阵。
- `scene_painter.dart`：`PointCloudScenePainter` 可选 `perspectiveBuilder`（State 传 `() => controller.perspective`），paint 时 `if (_usePerspective()) _matrix.setEntry(3,2,-0.001)`；单例 painter 不重建。
- UI（`viewer_settings_page.dart`，pages-dev）：`点云显示` 末尾 `透视投影` 行：`viewer-toggle-perspective`（整行 InkWell）、`viewer-perspective-value`（`正交`/`透视`）、`viewer-perspective-caption`（`关：正交（边界更清晰）`/`开：透视（近大远小）`）、装饰 Switch（IgnorePointer）+ Semantics toggled；完整实时面板与回看显示面板都有，工具浮窗无。`restoreDefaults` → `_perspective=false` + 超密 + 距离/纯黑/轴/轨迹开 + 选区关；相机/pivot/follow range 不动。
- 测试：控制器投影（正交仿射：中点=两端平均；透视破坏仿射且近远点屏幕差 >0.5px；切回；投影拾取；恢复默认回正交）；viewer_settings +3 widget（默认关/正交、整行点一次、装饰 Switch 只切一次、跨密度/着色/背景保持、恢复默认、1.3×、两种布局）；pcd_viewer 页级 +1。无并排透视截图（数值/UI 测试+09 截图）。

### 19.2 默认密度最高（超密 0.08m）+ 着色列表按需构建

- `viewer_settings.dart`：`kViewerDefaultDensity = ViewerDensity.ultra`（0.24 起）；`ViewerSettings.defaults` 用该默认；四档不变。实时与回看共用默认 → 都超密。
- `_rebuildColorLists()`：只生成当前 `colorMode` 的那一份（distance/height/flat），其余清空；`setColorMode` 先重建新模式的列表再刷新。原先每次预览 append 重建三份（超密点数约 0.25m 标准的 3× → 对象分配/GC 压力 3×）；切色/图例/密度/恢复默认测试全通过。
- 测试更新：viewer_settings（默认 ultra、chipLabel、恢复）、controller 密度（30k largeCloud：默认 3267；标准 369/稀疏 156/密集 952/回超密 3267；预览网格 超密 10003→标准 2307→稀疏 903→超密 10003；新点 0.10 在 0.08 为新体素 26004，降到标准并入旧体素 26003，回超密 26004）、task 默认 ultra、live 默认 ultra/status `超密 0.08m`/密度循环、pages 默认 ultra/密度循环/恢复默认。

### 19.3 视野模式 室内 1m / 标准 5m / 室外 10m

- `enum ViewerFollowRange { indoor('室内',1.0), standard('标准',5.0), outdoor('室外',10.0) }`（label/meters/chipLabel/sceneHalfExtent = meters×3.0 → 3/15/30m）；`kViewerFollowMinRenderRadiusMeters=3.5`。默认 `standard`（保留 0.23 默认）；`_followRange`、`followRange`、`followRangeMeters`、`setFollowRange`（active 时：默认相机 + 最新位姿 pivot + 重建 bounds；非 active 存选择）；`setFollowEnabled(true)` 用当前 range。参考环半径 = range 且**围绕 pivot**（修正 0.23 未加 center 的 bug：`center.x + cos·r, center.y, center.z + sin·r`）；跟随时轴长 = 0.8×range（1m→0.8m；5m→4m；10m→8m；屏幕约 432px 恒定）。
- `MappingTaskController`：`_followRange` 默认 `ViewerFollowRange.standard`；`followRange`/`setFollowRange`；**新任务不重置范围**（持久），startTask 重新 `viewer.setFollowRange(_followRange)`；跟随 ON 仍每任务重置 true。`_readTrajectory` 仍喂最新位姿。
- UI（ui-dev）：`FollowRangeRow`（`视野模式` + chips `室内 1m`/`标准 5m`/`室外 10m`；keys `live-follow-range-indoor/standard/outdoor`、row `live-follow-range-row`；整 chip 可点、selected accent、Semantics）；`FollowControls` = FollowPoseRow + 仅 followPose ON 时显示 FollowRangeRow；FollowPoseRow 右侧显示范围标签（OFF `全局`）。位置：全屏控制 active & terminal、窗口化 HUD、终端 dock；仅 liveMapping；archive/idle 无。
- 尺度：range 是参考环半径/名义近场；3.0× 默认下屏幕短边可视半高≈2×range、半宽≈4.4×range（1m→约4m高×9m宽；5m→20×44m；10m→40×89m）——5m 与 0.23 已认可的取景一致，1m 为其 1/5、10m 为其 2×；双指缩放可再改，适配/切模式回默认。
- 测试：controller（标准 ±15/环5/轴4/绘制8；室内 ±3/环1/轴0.8/绘制6；室外 ±30/环10/轴8/绘制12；环半径按 pivot 验证；关轴隐藏环/轴但裁剪仍在；全局绘制12；范围在 OFF 时保存，ON 恢复；active 切范围保位姿）；task（范围改变 bounds、再次建图 follow ON 重置而范围 outdoor 保留）；live 38（chips 默认/切换/选中/隐藏恢复/终端/再次建图保留/窗口化；1.3×/914×411 等）。

### 19.4 边界清晰：局部邻域渲染裁剪

- `_renderPointsForPaint()`：followActive 时过滤 `_activePoints` 到距 pivot ≤ `max(range, 3.5m)`（`_renderPointsForPaint` 缓存 key = active 列表 identity + pivot xyz + range；range 字段缓存）。标准 5m 球=5m；室外 10m 球=10m；**室内 1m 球=3.5m**。原因：3.0× 下屏幕短边半高≈2×range，1m 窗口实际约 4m 高；严格 1m 球裁剪时终态仅 ~5 个超密点、采集中也近空（首版截图）→ 加最小 3.5m 局部上下文，1m 环/缩放不变，终态与采集中点云铺满近景（04/06/07）。把“局部模式”的远处/背后多层表面裁掉，减少“透过近层看到很多面”的叠加；正交+超密+环使边界更清晰。
- `buildFigures` 用裁剪后的 `renderPoints`；`renderedPointCount`/`renderedPoints` 反映实际绘制子集；`displayPointCount`/源点仍全量。轨迹跟随时只画至少一端在 1.15×range 内的线段（最新位姿标记仍画）；全局画完整轨迹。全局（follow OFF）绘制全部 active 点、无环、pivot 原点、整图 bounds。
- 交互/选区/密度机制不变：`_currentRenderPoints`/interaction downsample/selection 在裁剪之前；选区绕 pivot 使用 range 的局部 bounds；selectedCount 可能包含绘制球外已选点（未改语义）。后查看 follow 未启用 → 不裁剪、全量。
- 测试：controller 跟随测试（标准 8/12、室内 6/12 且在 3.5m 内、室外 12/12；display/source 仍 12；全局 12；showAxes 关闭隐藏环/轴但裁剪仍 6；环/轴半径；trajectory 仍保留）；既有 ring 图数/预览测试通过。

### 19.5 控制面板只留按钮（零数据）

- `live_control_panel.dart` 重写：Active（starting/capturing/stopping）保留 回放速度 chips（仅回放采集中）、FollowControls（live）、`live-stop`（禁用+按钮文字进度）、ControlActions（状态/显示/适配）；移除了回放块（文件名/进度条/包数）、指标卡（注册点数/有效匹配/单帧耗时）、用时/任务行。Terminal 保留 FollowControls（live）、再次建图/再次录包/重试（`live-again`→`live-dock-again`）、查看地图/查看文件（`live-view-map`→`live-dock-open`）、切换模式（`live-switch-mode`→`live-dock-change-mode`）、状态/显示/适配；移除 建图完成/文件名/完整点云数/指标/用时/备注/错误。别名 keys 保留；面板无 `live-metric-*`/`live-fs-*`/`live-replay-speed` 数据。
- 数据仍在 状态 浮层、右 `数据` 胶囊/栏、结果卡、窗口化 HUD/dock（窗口化只加 FollowControls）。面板更短：active 800×360 / 914×411 / 1280×720 与 terminal 直接可点，1.3× 800×360 可滚。
- 测试（live 38）：控制面板内数据 keys/文案全无；控制按钮可点；914×411/1280×720/1.3×；archive/live/replay；数据可由 rail/状态/result/dock 读取；跟随+轨迹 fixture 的遥测定时改用有界 settle 循环。

### 19.6 独立退出全屏按钮

- `live_mapping_page.dart`：`_ExitFullscreenButton`（白胶囊 fullscreen_exit + `退出全屏`，key `live-exit-fullscreen` 唯一实例，top 8 left 10 高 32）；全屏 chrome 中位于 `控制` 旁；全屏所有浮层分支均显示（控制打开时控制卡 `top:46` 在其下；状态/显示/结果右停靠；录包全屏也保留；结果打开仍可退出）；不在任何面板内部；窗口化无（既有进入全屏不变）；idle 无。旧控制面板里的退出按钮移除；回调仍在（控制/结果打开时先关浮层再退出）。
- 测试：控制关闭/打开、状态/显示/结果打开、录包全屏均在且仅一个；面板内 findNothing；点击回调；窗口化/idle 无；914×411/1280×720/800×360@1.3× 无重叠。模拟器 01/02/03/04/05/10 可见。

### 19.7 实测、APK、限制

- 最终构建（0.75×，宿主机空闲）：
  * run3 默认 标准5m/正交/超密/5m 球：45,287/47,096=96.2% · IMU 4,551 · dropped 1 · processed 227 · **275,838 点** · mapPoints 6,456 · **722 匹配** · 155.9ms · **tracked=true** · PCD 4,413,567 B（POINTS 275,838，SHA `DBE779F05045F0CA4065B5528C2E03B221720DB5253D904299546DCD4110B255`）· 用时 00:33（01–05、08–10；01 采集 9s；02 结果；03 控制；04 室内1m；05 室外10m；08/09 显示；10 全局）。
  * run4 再次建图（终端选 室内1m）：45,826/47,096=97.3% · IMU 4,560 · dropped 1 · processed 227 · **280,217 点** · 6,440 · **743 匹配** · 49.6ms · **tracked=true** · PCD 4,483,631 B（POINTS 280,217，SHA `DD11FBEDFC5E863A12871D06AAACB40107D2EBEB62BE42A5B2E1140AFDFDED83`）· 06/07 采集中 室内1m 局部云铺满、视窗随位姿移动。
  * 迭代：初版 1m 严格 1m 球 → 终态约 5 点，改 3.5m 最小上下文并重测 04/06/07；初始构建两次运行 tracked（95.9% 278,528/752/52.8ms；98.7% 283,862/722/129.7ms）；最终 APK 首次增量打包有 18MB zip 空洞 → 清 build/app/intermediates+outputs 重新打包（`fusion-build-0.24c.log`）134,323,522 B 无空洞。
- 测试 **260**：acq 20 / live 38 / files+license 111 / engine 10 / task 23 / viewer+root 58；`dart format --output=none` 72 文件 0；`flutter analyze` clean。
- APK：`releases/mobilescaner-0.24.0-debug.apk` 134,323,522 B，SHA-256 `66471521F70A6E432D88277A1A0F6A86718824B5B906B96863F687CE915FB6B9`（`SHA256SUMS.txt` 追加；已安装验证）。
- 限制：仅 Android 模拟器；vivo 真机连接但锁屏未测；0.75× 默认、1× 未重测。“1m/5m/10m”为环半径/名义范围（实际窗口≈2×半高/4.4×半宽）；室内 1m 渲染 3.5m 上下文（1m 环是参考，1–3.5m 点仍显示），字面 1m 可视需调 sceneHalfExtent；最高密度=现有超密 0.08m（无原始全量档），1m 近景仍是点云点阵；正交/超密/局部裁剪解决投影与远层叠加，球内仍半透明点云，全局仍可见层叠；窗口化 HUD/dock 仍有数据；录包全屏也有独立退出；跟随轨迹 1.15×range 截断；关坐标轴隐藏环/轴但裁剪仍在；选中数可能含球外点；`再次建图` 本次可用（未宣称修复旧限制）；无 golden/FPS/并排透视截图；0.21–0.23 其他行为保留。

> **0.25 说明**：上面 0.24 的「局部球裁剪 / 轨迹局部截断 / 渲染上下文 3.5m」**已在 0.25 撤销**（见 §20）；0.24 段落保留为历史记录。

## 20. 0.25.0：设备 IMU 位姿跟随相机 / 动态相机距离着色 / Focus Mode / Coverage Heatmap（2026-12-25）

> 证据与实测截图：`docs/evidence/0.25/README.md`、`verification.txt`。四项功能按 P0→P1→P2→P3→P4 增量落地；未引入新依赖、未改 Canvas/Skia 渲染框架、未改原始点云/加载/文件管理。

### 20.1 数据层：重力与姿态（native → telemetry/CSV → Dart）
- `native/include/slam_engine.h`：`SlamResult.gravityWorld`（向下 m/s²，与 position/orientation/PCD/preview 同一世界系）、`gravityValid`。
- 各引擎：fastlio2/fasterlio `s.grav`；smallpointlio `estimator.kf.x.gravity`（仅 initialized 后）；twofast2lamaa 水平化世界 `(0,0,−9.81)`（`worldLeveled` 仅初始化实际成功水平化后）。失败/初始化早期/无有效重力 → false，不伪造。
- `Runtime::telemetryJson` 增 `"orientation":[qx,qy,qz,qw]`、`"gravityWorld":[gx,gy,gz]`、`"gravityValid":bool`；旧键不变，无效值安全默认（identity/zeros/false）。`native/src/slam_pipeline.cpp` 轨迹 CSV 末尾追加 `gx_mps2,gy_mps2,gz_mps2`（前 12 列完全不变；无效写 0,0,0；旧文件照读）。详见 `native/README.md`、`docs/BRIDGE_CONTRACT.md` 0.25 节。
- Dart：`MappingTelemetry.orientation/gravityWorld/gravityValid` + `hasPoseAttitudeAndGravity`（`lib/engine/engine_models.dart`，旧 telemetry 缺键→空/false）；`TrajectoryPose` + `TrajectoryCsv.parsePoses/readPosesFile/lastDevicePose`（`lib/viewer/trajectory.dart`）：旧 12 列已有 qx..qw 仍解析姿态；重力列缺失/NaN/零向量→`gravityWorld=null`、`hasDevicePose=false`；四元数归一化，零/NaN 四元数→null；旧 `parse/readFile` 保持。

### 20.2 位姿相机（`viewer_pose.dart` / 控制器 / painter）
- `sourceToViewer=(x,z,−y)`、`viewerToSource`（既有轴映射）；`ViewerDevicePose{position, orientation?, gravityWorld?, timestamp, tracked}`（世界/PCD 系）→ `ViewerCameraPose{position, forward, up, right}`（viewer 系）。
- `ViewerPoseTracker`：`up=−normalize(g)`；`R(q)·kDeviceForwardBodyAxis(+X)` 投影到重力水平面为 forward；right=forward×up。主路径需要重力+有效姿态；次路径：缺姿态但重力+上一有效→保持上一朝向（位置仍平滑）；无姿态/历史且重力有效+位移≥0.03 m 且速度≥0.15 m/s→运动方向临时初始化；无重力→无 pose（返回 null）。平滑：位置 τ=0.09 s、heading τ=0.12 s、gravity τ=0.35 s；跳变 >3 m 吸附；时间倒退/非有限/非 tracked 安全处理；`devicePositionOffsetSource` 可配（默认 0）；`orbitEulerFromCameraPose`（含 gimbal）用于交接。真实数据校准：+X、q 为 body→world（94 窗口均值 +0.624/91% 正对齐；逆 −0.529；+Y 0.102）。
- `PointCloudViewerController`：`updateDevicePose`（实时：follow ON 时更新位姿 pivot/朝向/平滑；OFF 时保留最新位姿供返回）、`activatePostDevicePose`（回看 snap 最后有效位姿+重力→进入设备视角；旧图返回 false 保持全局）、`resetDevicePose`（回看重载旧图/无位姿时清 pose/follow/回全局）、`updateLivePose` 仅传统位置跟随（pose 相机激活时不得覆盖）、`setFollowEnabled(true/false)`（ON 回最新位姿设备相机；OFF 回全局 3×；legacy 分支保持旧语义）、手势退出 `_exitPoseFollowForGesture`（单指拖动：先 `orbitEulerFromCameraPose` 交接同视角/支点/尺度，再按拖动旋转；回调 `onFollowEnabledChanged(false)` → TaskController `followPose=false`；双指保持位姿只缩放；Focus/选区手势优先）；`onFollowEnabledChanged`。
- 相机矩阵 `buildPoseCameraMatrix`：`T(translation)·S(scale,−scale,−scale)·P?(pseudo-perspective)·Basis(right,up,−forward)`；pivot 已在图元中平移（`-pivot`）、拾取同减 pivot；`_buildProjectionMatrix` 优先该矩阵；`PointCloudScenePainter.matrixOverrideBuilder` 使单例 painter 无需重建；正交默认、可选透视；**无近裁剪**（全部点参与，后方点正交镜像可见）。参考环：pose 模式用 pose.right/forward 在重力水平面；legacy 仍 viewer XZ。
- P0 裁剪撤销：删除 `_renderPointsForPaint`/`kViewerFollowMinRenderRadiusMeters`/轨迹 `localPathCutoff`；`renderedPointCount = _activePoints.length`、`renderedPoints` 全量 active；`buildFigures` 第一个图元= `Group3D(_activePoints)`（静态着色）或 `DynamicPointCloud3D`（动态着色），完整 `_trajectory`；跟随范围仍 `sceneHalfExtent=range×3.0` 只缩放；`_sourcePoints`/体素密度（超密 0.08 m）/手势 25k LOD 保持。真实回放 272,580 原始 → 110,247 显示（超密），跟随中 rendered==display。
- TaskController：`_readTrajectory` 改 `readPosesFile` → positions 仍 `setTrajectory`；最新 `updateLivePose` + 若 `hasDevicePose` → `updateDevicePose`；构造绑定 `onFollowEnabledChanged` 同步 `_followPose`/notify；旧 12 列行为不变（无姿态相机→legacy 位置跟随）。Post `PcdViewerPage` 改读 poses → `setTrajectory` + `activatePostDevicePose` + coverage 输入；重载无位姿新图→`resetDevicePose()`。

### 20.3 动态颜色（`viewer_color_pipeline.dart`、`dynamic_cloud_figure.dart`、`viewer_color_preference.dart`）
- `ViewerColorMode.cameraDistance('相机距离')`（独立、默认仍 distance）；图例说明 `相机距离 · 近亮黄 → 蓝 → 远暗蓝`，无固定米数。
- `CameraDistanceColors.at(t)`：near `#FFE84D`、mid `#2F7BFF`、far `#0B1F5C`；分段线性、clamp、NaN 安全、alpha FF。`CameraDistanceColorMapper`：样本排序 P10/P90 → near=max(minNear 0.25, P10), far≥near+minSpan 0.75；首帧 snap，后续 EMA(0.22)；`colorFor(d)`、`tFor(d)`；空样本保留旧锚点/无锚点安全默认。
- 控制器 C：`cameraWorldPositionViewer` = pose 模式 `devicePoseCamera.position`；自由 Orbit 用 `ViewerPoseTracker.orbitEyePosition(pivot, camera Euler, max(3, 0.75×sceneBounds spread))`（真实 eye，非 pivot；同样用于 explorer/回看）；`_onCameraChanged`（`_camera.addListener`，dispose 移除）重算动态颜色；pose 更新也调用 `_refreshDynamicColors`。`_refreshDynamicColors`：当 `cameraDistance || focus.enabled`；复用 `Int32List`（长度=active 点数；重建仅在长度变）；样本 stride ≤4096 计算 anchor；每 active 点求 d/颜色；Focus 调制叠加；静态模式回原 `Group3D`（buffer null）；`_refreshActive` 末尾同步 focus recount + 动态颜色。`DynamicPointCloud3D implements Model3D<DynamicPointCloud3D>`：同 ditredi Point3DPainter 的 6 顶点/点、`colorProvider` 读 buffer（失效回退 width/默认色）、`getBounds/toPoints/toLines/clone`；只用于动态模式。
- 持久化：`ViewerColorPreference`（SharedPreferences `viewer_color_mode`；load/save catch 全部异常）；controller 构造异步加载，仅当当前为默认 distance 且用户未切换时应用；`setColorMode` 标记用户选择并保存；`restoreDefaults` 重置 distance+保存；显式构造 settings 不被保存值覆盖。切换 `相机距离` 才保存，不改变默认/既有模式。

### 20.4 Focus Mode（`focus_manager.dart`、`viewer_color_pipeline.dart`）
- `ViewerFocusState{enabled, centerViewer?, radiusMeters=0.6, selectedCount, hasSelection, contains}`；`contains` 世界空间平方距离 ≤ r²；`ViewerFocusManager{state, enabled, hasSelection, setEnabled(off 清 center), setRadius(clamp 0.1–10), select(center, activePositions)（开+置中+recount）, recount, clear（保留 enabled/center 清）, reset}`；独立于 `_selectedIndices`。
- controller：`focusState/focusModeEnabled/focusHasSelection`、`setFocusMode`、`focusAt(Offset)`（`_findNearestPoint`→命中设中心+`_activePositions` recount；未命中 emit 提示且不改状态）、`clearFocus`、`setFocusRadius`；`_refreshActive` 数据/过滤/LOD 变化后 recount；`clear/beginLivePreview` reset。渲染：`FocusColorModulator.apply(argb,{focused})`：球内混暖白+提亮；球外降亮度 0.46/饱和度 0.55；alpha 恒 FF；与相机距离叠加（base=动态距离色，否则静态 active 点色）。
- 手势（`PointCloudViewer` GestureDetector）：`onTapUp`：Focus 开→`focusAt(localPosition)`，否则原 `widget.onTap`（host 关闭浮层）；`onDoubleTapDown` 在 host onTap/Focus/选区/pose 相机时禁用（无延迟）；退出 Focus 后恢复。`onScale*` 原相机手势保留；Focus 不拦拖动/双指；轻点不触发选区/不建多边形。实测 05/11。

### 20.5 Coverage Heatmap（`coverage_analyzer.dart`、`coverage_overlay_painter.dart`、`coverage_palette.dart`）
- 独立纯 Dart 分析器 + 测试（cov-dev 28 项）；API/规则/阈值/限制见 `lib/viewer/coverage_analyzer.dart` 头部文档与 `docs/evidence/0.25/README.md` §4。无完成率/百分比字段。
- 控制器：`_coverage=CoverageAccumulator`、`_coverageResult`、`_coverageEnabled`、`_coveragePoses`、`_gravityViewer`、`_coverageConfig=CoverageConfig(sufficientPassCount:1)`（真实回放校准：默认 2→绿 0；1→绿 76，见证据）、`_coverageBinnedPointCount`、`_coveragePointsValid`、`_coverageGravityApplied`、`_lastCoverageAt`；`updateCoverageInputs(poses, gravityViewer)`、`setCoverageEnabled`、`setCoverageConfig`、`refreshCoverageNow`（强制）、`_maybeRefreshCoverage`（0.7 s 节流）、`_syncCoverageAccumulator`（仅**全量 `_sourcePoints`** 增量入桶；重力/配置变化或 load/clear 时 reset 重新入桶；poses 每次 set）；`loadSnapshot` 保留输入重置桶并（若启用）强制重算；`clear/beginLivePreview` 重置输入+结果；`appendLivePreviewPoints` 末尾节流刷新；`dispose` 无需额外。
- TaskController `_readTrajectory`：`CoveragePose(position: sourceToViewer(p.position), time: p.time)` 全部 poses；最新非空 `gravityWorld` → `sourceToViewer(g)`；无重力→null；`updateCoverageInputs`。Post `_loadTrajectory` 同规则（旧 12 列→null 仍传 poses → `available=false`+原因）；开启热力时 `updateCoverageInputs` 后 `refreshCoverageNow()` 避免 0.7 s 旧结果；关闭清结果。
- 叠加层：`ViewerCoverageOverlayPainter(controller, repaint: merge(controller, sceneRepaint, camera))`；`paint`：仅 enabled+result.available；每 cell 四角 center±axisU·half±axisV·half → `projectToScreen`；`CoveragePalette.solidArgb` + fill alpha 0.20 / stroke 0.72（含 alpha 构造）；无 `%`；`IgnorePointer(CustomPaint key capture-coverage-overlay)` 仅在 enabled 时插入 `PointCloudViewer` Stack（场景 CustomPaint 之后、选区预览之前）；不改点云/相机/数据。`CoveragePalette` 提供四态 ARGB/中文标签/含义（UI 图例共用）。
- 分析性能（真实 272,580 点 + 205 poses JIT）：34–76 ms；分析器 100k/300 poses 测试 46–149 ms；`maxCells` 12000 未触发（673）。屏幕叠加层渲染按 cells（673）O(n)。

### 20.6 UI 分析条与页面接线
- `lib/ui/viewer_analysis_bar.dart`：`ViewerAnalysisBar(controller, onReturnToDeviceView?, compact=false)`；`ListenableBuilder(controller)`；左卡片（Focus 开关+状态/清除/退出；Coverage 开关+四态图例/`无法判断：原因`/`局部覆盖评估 · 非完成率`/R 说明（完整版）；`回到设备视角` 条件显示）；键与文案见 `docs/evidence/0.25/README.md` §4；Wrap+maxWidth 420/430 防溢出。
- Live：全屏左下（`left/right 10, bottom 8`，隐藏于任何全屏浮层）；窗口化 viewer card 左下（`left 8, bottom 8, right 172` 给工具 rail；`compact` 由宿主决定? live 用默认完整版，页面约束 maxWidth 420）；仅 liveMapping；`onReturnToDeviceView: () => task.setFollowPose(true)`；全屏无浮层 SnackBar 改顶部居中（避免覆盖/吞点击分析条）；窗口化 SnackBar 不变。
- Post：`_buildAnalysisBar` 置于 canvas Stack 内 `Positioned(left:12+insets.left, right:12+insets.right, bottom:60+insets.bottom)` → `Align(bottomLeft)` → `ConstrainedBox(maxWidth 430)` → `ViewerAnalysisBar(compact: !_isFullscreen)`（窗口模式紧凑，全屏完整）；仅在 `hasData && _panel == null` 显示（与工具一起让位）；`onReturnToDeviceView` 省略→controller 默认恢复；回看工具行/面板/重载等不变。
- 显示设置：枚举自动新增第 4 芯片 `相机距离`；`viewer_settings_page.dart` 无改动；默认/恢复默认=距离着色。窗口化/全屏/post 芯片一致。

### 20.7 验证、限制（详见证据）
- 测试 **335 全过**（最终 00:46）；analyze clean；format 85 文件 0 变更；native 两 ABI 构建成功；最终 APK 干净重打包（1m41s，无 zip 空洞；134,634,306 B）。真实回放两轮：标定轮 205 tracked / 全部带重力 / 272,580 点 / 736 匹配 / 69.6 ms；**最终干净 APK 轮 207 tracked / 全部带重力 / 279,110 点 / 742 匹配 / 171.0 ms**；最终 live 热力 78/325/39/263（R≈7.2 m）、Focus 295 点；截图 00–13b（`docs/evidence/0.25/`）。
- 限制：仅 Android 模拟器；真机 vivo 锁屏未测；iOS/Web/桌面未运行；设备前向 +X 是针对本 Mid-360/IMU 安装方向实测校准（可配 `forwardAxisBody`），无 UI 配置入口/偏移校准入口；pose 相机无近裁剪（后方点正交镜像参与）；热力在设备水平视角侧视成线（Orbit 俯视最佳）；cov v1 非真实完成率、无目标模型/逐点观测/入射角、阈值需再校准；回看窗口 compact 隐藏 R 说明；Focus 半径仅 API（初始 0.6 m），未加 UI 半径控件；无 golden/帧率曲线；Dart MCP/热重载未使用（Flutter CLI 构建与测试）。旧 0.24 裁剪/截断为历史行为，0.25 已撤销。

## 21. 0.26.0：第一人称原点/FOV 相机 · 距离渐变重设计 · Focus 1.2m 亮青 · 取消 Coverage（2026-12-25）

> 证据：`docs/evidence/0.26/README.md`、`verification.txt`；提交/APK 哈希见最终交付报告与 `releases/SHA256SUMS.txt`。

- **P1 第一人称相机**：新增 `lib/viewer/first_person_camera.dart`（`ViewerFirstPersonConfig` FOV 默认 65° 垂直 / near 0.08 / far 300 / userScale 0.5–12；`FirstPersonCameraProjection`：focal=(H/2)/tan(vFOV/2)×(userScale/3)；透视 x=f·right·q/d、y=−f·up·q/d、z→NDC[−1,1]；可选正交 first-person 像素/米=focal/5）。`PointCloudScenePainter` 新增 `depthClipBuilder`（第一人称 z∈[−1,1]）；`matrixOverrideBuilder` 改接 `controller.buildFirstPersonCameraMatrix()`。`perspective` getter 按当前模式：第一人称默认 `_firstPersonPerspective=true`，自由 Orbit 默认 `_perspective=false`；`setPerspective` 切当前模式；`restoreDefaults` 回各自默认。`poseCameraActive` 仍是“有有效位姿的第一人称”；新增 `firstPersonAtOrigin` / `firstPersonFollowingDevice` / `firstPersonCameraPose` / `firstPersonFovDegrees` / `setFirstPersonFov` / `setFirstPersonConfig`。**Post 初始=原点第一人称**：`activatePostDevicePose` snap 最新姿态+重力作朝向，相机在 (0,0,0)，`_followSource=null` → followActive false → 无环、`sceneBounds` 整图；`deviceCameraPose` 保留设备位置；`keepOriginAnchor = hadDevicePose && !hadFollowSource` 防 post host 轮询在 follow OFF 时把原点锚改成设备锚。**Live=设备跟随第一人称**：`updateDevicePose` 设 `_followSource` → C/pivot=当前设备位置；±15 仅参考环/局部边界；FOV 投影不受 `_camera.scale`/sceneBounds 影响。**手动**：单指拖动 `_exitPoseFollowForGesture` → `_handoffPoseToOrbit`（Euler=pose 姿态；pivot=当前锚点 origin/device；global bounds；userScale 3；translation 0；`_followEnabled=false`；回调 `onFollowEnabledChanged(false)`）；`回到第一人称`=`setFollowEnabled(true)`（live→device 最新位置；post→origin）；`适配`（resetView）第一人称→锚点+3×保持第一人称，Orbit 维持旧行为；`resetDevicePose` 清状态回 Orbit；`updateLivePose` 仅旧数据 legacy；`pickPivotAt` 第一人称 no-op（widget 双击禁用）。近远/视口裁剪为投影裁剪，不删数据/列表；`projectToScreen`/拾取在 first-person 按相机深度 near/far 返回 null，painter 按 NDC z 裁剪。旧 12 列/无重力不激活（保持 Orbit）。
- **P2 距离颜色**：`ViewerColorMode` 合并为 `distance`（默认动态相机距离）/`height`/`flat`；删除 `cameraDistance`。`CameraDistanceColors` 5 段：`#FFE600`→`#4AEBFF`(0.22)→`#1E6BFF`(0.50)→`#66B0FF`(0.78)→`#AFD6FF`；alpha FF；`kDistanceLegendColors = CameraDistanceColors.legendArgb`；`viewerLegendFor(distance)` 文本 `距离着色 · 近亮黄 → 蓝 → 远浅蓝`；`kCameraDistanceLegendColors` 兼容别名同值。`_usesDynamicColors = focus.enabled || colorMode==distance`；`_rebuildColorLists` distance 不建静态色表；`_basePoints[distance]=_displayPoints`；`_refreshDynamicColors`：C=`cameraWorldPositionViewer`（pose: origin/device；Orbit: real eye）；采样≤4096 P10/P90 + EMA(0.22)（退化跨度、min near 保留）；逐点写复用 `Int32List`；Focus 调制；`_onCameraChanged` 在动态模式刷新；`DynamicPointCloud3D` 读取 buffer；`viewerDistanceColor`/旧彩虹 `kDistanceLegendColors` 仅保留旧函数但不再用于 distance 模式；`ViewerColorPreference` 旧 `cameraDistance` 读取不到→默认 distance；其它模式照旧持久化。真实 279k 图原点 P10/P50/P90=2.57/6.84/15.81m。
- **P3 Focus**：`kViewerFocusDefaultRadiusMeters=1.2`；`FocusColorModulator.highlightArgb=0xFF45F2FF`（focused 直接返回该亮青）；非聚焦=保留 hue：亮度×0.42、饱和度×0.92（lum-blend），alpha FF；不删点/不筛/不改 active 计数/不改 `_selectedIndices`；`focusAt` 仍 `_findNearestPoint`（透视投影可见点）；`clearFocus` 保持模式；`setFocusMode(false)` 恢复；`setFocusRadius` 0.1–10m clamp。
- **P4 Coverage 彻底移除**：删除 analyzer/overlay/palette/test；controller/task/post/live/analysis-bar 全部引用/字段/UI/测试移除；`viewer-coverage-*`/`热力`/`%` 不再存在；原轨迹/点云/原生重力姿态保留；0.25 证据/文档标注历史。`ViewerAnalysisBar` 仅 `聚焦`（+清除/退出/状态）与 `回到第一人称`（key `viewer-return-first-person`，条件 `hasDevicePose && !poseCameraActive`，回调 `onReturnToFirstPerson`）；live 全屏/窗口化 + post 共用；post 窗口 `compact` 仅内边距/字号。
- **验证**：analyze clean；format 83 文件 0 变更；**329 测试全过**；APK 134,590,002 B SHA `044DD9…4552`（clean rebuild 1m33s，无 zip 空洞）；模拟器最终 clean APK：post 279,110 点原点第一人称/1.2m Focus 1735 点/拖动→Orbit→回到第一人称/透视↔正交；旧图 280,217 点 Orbit fallback；live 回放 207 tracked / 283,889 点 / 731 匹配 / 77.9 ms / 00:33，Focus 516 点；性能 JIT（111,841 active 点）pose 颜色≈37ms、Focus toggle≈15ms、focusAt≈55ms（桌面 JIT，非真机）。真机 vivo 仍锁屏；限制见证据 §7（第一人称标准视锥裁剪、非无缝 scale handoff、FOV/半径仅 API 可调等）。
