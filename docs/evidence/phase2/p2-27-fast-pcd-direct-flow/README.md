# v0.46 — 快速出图数据丢失：根因定位 + 原生直连 + 扫描队列闭环背压（最快且完整）

> 用户反馈（2026-12-28 23:30）：加速建图时数据会丢失；快速出图想要“最快的速度 + 最完整的图”。v0.45 的 4× 只是把固定倍率从 2× 改成 4×，仍是开环 UDP 回放，未解决吞吐匹配问题。

## 1. 数据丢失的根因（代码级）

旧快速路径（v0.29–v0.45）：`PCAP 文件 → Java LoopbackPcapReplay（按固定 speed× 墙钟节拍发 UDP）→ Dart 采集 isolate 雷达 socket（2MB 接收缓冲）→ 80ms reorder + 25ms drain → 转发 UDP → Java LiveIngestReceiver（4MB socket，阻塞 receive→NativeBridge.ingest）→ native Runtime → SlamPipeline`。

固定倍率 = **开环发送**，发送端从不看下游是否跟得上；链路每一级都有有限缓冲，任何一级满就静默丢：

1. **Native SLAM 扫描队列溢出（核心）**：`native/src/slam_pipeline.cpp` `submit(Scan)`：`if(scans_.size()>=3){scans_.pop_front();++dropped_;}` —— 扫描队列只有 **3** 个；`stats.inputDropped` 就是被丢掉的最旧扫描数。回放倍率超过 SLAM 实际处理能力时，scans 到达快于 `processLoop` 处理 → 持续丢扫描 → 地图少点/稀疏。丢扫描/缺 IMU 还会让点云位姿配准变差，出现“少量离群/错位点”（v0.29 的 8× 真机现象）。
2. **UDP socket 缓冲静默丢包**：PCAP→Dart（2MB）、Dart→Java（4MB）都是 UDP；内核接收缓冲满时直接丢 datagram，发送 `send` 仍返回成功。Dart 的 `droppedPackets` 只统计“短写重试耗尽”（`udp_capture_service.dart`），**内核丢包不会计入**；所以界面/统计看起来“sent=total 全部完成”，但 native 实际收到的点云包更少（`pointReceived`/`pointAccepted` 与回放 sent 对不上）。4×（≈9k 包/s）已可能超过该链路/引擎余量；2×（≈4.6k/s）是之前真机验证过的保守档。
3. **固定时间 pacing 与处理能力不匹配**：`LoopbackPcapReplay.play` 用 `targetNs = anchorWall + offset/speed` 的墙钟节拍，无 ack/队列反馈；4×/8× 只是让爆发更猛，不会让 SLAM 更快。
4. **尾巴**：仅靠 300ms/5s telemetry 稳定检测停止；在丢包/积压时不够稳（现保留但配合直连队列排空）。

**结论**：不是 PCAP 文件少数据（`.zz` 里是完整的），而是回放/建图链路在高速时**静默丢包 + 丢扫描**。靠“试一个更小的固定倍率（2×/4×）”只能碰运气，不能同时最大化速度与完整性。

## 2. 解决思路：不再“盲速”，改为原生直连 + 消费端背压

### 2.1 快速模式改走原生直连（v0.46）
- `MappingTaskController.startTask` 的 fast 分支 → `_bridge.startReplay(path, speed: fastReplaySpeed, direct: true)`；普通回放仍 `direct: false`（原 UDP 闭环 0.5–2×，行为不变）。
- `MappingBridge.startReplay` 读取 `direct`，构造 `LoopbackPcapReplay(..., direct)`；`replayJson`/日志增加 `direct`、`queuedScans`、`observedScanDrops`。
- `LoopbackPcapReplay.playDirect()`：按 PCAP 顺序读取传感器 payload，**直接调用 `NativeBridge.ingest(0, payload, len, imu)`**（与 Java LiveIngestReceiver 相同的 native entry），跳过 Dart 采集 isolate、80ms reorder、Dart→Java UDP、Java 接收线程——少 3 个缓冲/丢包点；JNI ingest 同步把包交到 native，PCAP 已按时间有序（native 仍有 20ms reorder）。
- 快速模式不再用墙钟倍率 pacing；`fastReplaySpeed` = **8.0** 仅作 bridge 请求/上报值（兼容旧参数/上限校验），实际速率由下一节背压决定，不设硬上限（可低于或高于 8×）。普通回放速度选项/默认 0.75× 不变。

### 2.2 闭环扫描队列背压（最快且完整的关键）
- `ReplayFlowPolicy`（纯 Java，Android-free，可单测/仿真）：
  * `SAMPLE_EVERY_PACKETS = 32`：直连 feeder 每 32 个传感器包采样一次 `NativeBridge.telemetry()`（远小于一次扫描 ~数百包，采样间隔内不可能新完成多次扫描）；
  * `MAX_QUEUED_SCANS = 1`：`shouldPause(queuedScans) = queuedScans >= 1`；
  * `WAIT_POLL_NANOS = 2ms`；`TAIL_DRAIN_TIMEOUT_MS = 8s`；`STALL_TIMEOUT_MS = 20s`；`NATIVE_SCAN_QUEUE_CAPACITY = 3`。
- `playDirect()` 每 32 包调用 `observeFlow(sampleNativeFlow())`（解析 `queuedScans/inputDropped/processed`）；若 `queuedScans >= 1`，**暂停 ingest**，每 2ms 轮询 telemetry，直到队列空（或 20s 停滞 → `error=算法处理停滞，已停止回放`）。
- 因为**唯一 feeder 就是回放线程**，暂停时不会再注入新扫描：native 3 槽队列最多 1 个等待扫描，**不可能溢出**；同时 SLAM 永远有下一扫描可做（不饿死）→ 吞吐 = SLAM 实际处理速度（最快可完整完成）。每扫描内部连续喂入，采样间隔内最多 32 包（~0.15 扫描），不会在两次采样间越过容量。
- 尾部：主循环结束后等待 `queuedScans==0` 连续 2 次采样（最多 8s）再把 `finished=true`；Dart 原有 fast drain（telemetry 稳定 ≥300ms/5s cap）继续生效；`NativeBridge.stop()` 会 `releasePending(true)` 并 `pipeline_.stop()`（drain_ 处理队列中扫描）后保存 PCD，尾扫描不丢。
- 输入完整性诊断：`inputDropped` 增量记录到 `observedScanDrops` 并 `Log.w`；`replay closed ... direct=true queuedScans=... observedScanDrops=...`。若真机出现 >0 说明背压仍不足/引擎异常，可按日志定位；正常应恒 0。`ReplayStatus` 仍读取原有字段（sent/total/finished/error/speed）；fast UI 不显示速度。

### 2.3 为什么这是“最快 + 最完整”
- 不能既要求超过 SLAM 处理能力、又要求不丢数据——数据必须由 SLAM 处理完才能成为地图点；超过处理能力的部分只能丢/排队无限涨内存。
- 直连 + 队列背压把回放速率**自适应到 SLAM 真实吞吐**：容量多大就跑多快；避免盲速过高导致的丢包/丢扫描，也避免盲目保守 2× 浪费算力。实际速度取决于设备/引擎/场景（可能≈2×，也可能更高）；它不会再“因为回放太快丢数据”。
- 要想绝对更快，只能提升 SLAM/引擎处理速度（或减少输入点数/分辨率/IMU频率）——这是算力上限，不是回放链路能绕过的；当前方案保证不再因链路/队列溢出而丢。

## 3. 验证

### 3.1 Java 仿真（`tool/phase2_bench/ReplayFlowPolicyTest.java`，JDK 实跑）
模型：200 扫描（20 s @10 Hz）、每次扫描 240 包、SLAM 处理 45ms/scan（≈2.22× 实时）、扫描队列容量 3（与 `SlamPipeline::submit` 一致）。
结果（`logs/flow-sim.log`）：
- `open-loop-8x`: wall 2635ms（7.59×），processed **53/200**，droppedScans **147**，complete=false；
- `queue-paced-direct`: wall 9284ms（**2.15×** ≈ SLAM 上限 2.22×），processed **200/200**，droppedScans **0**，complete=true。
- 结论：盲速 8× 在这台“较慢 SLAM”模型下丢 147 个扫描；队列背压直连完整且用满 SLAM 吞吐（2.15×），不是盲目降到 2× 固定档。仿真非真机，仅验证背压策略/完整性逻辑。
- `ReplayFlowPolicy` 策略断言（queue=0 允许、queue≥1 暂停、tail 连续 2 次空队列才结束）通过。
- 另用最小 Android/org.json stubs 对 `LoopbackPcapReplay.java` + `ReplayFlowPolicy.java` + 真实 `PcapReader.java` 执行 `javac` 编译检查通过（`javac_exit=0`）；完整 Android APK/native JNI 未构建（本机未做）。

### 3.2 Flutter 测试
- `mapping_task_controller_test`：**26 项全过**，新增/更新快速用例断言 `fastReplaySpeed=8.0`、`lastReplaySpeed=8.0`、**`lastReplayDirect=true`**；普通回放断言 `lastReplayDirect=false`、速度保持 0.5–2×/用户选择。
- `live_mapping_page_test` 快速出图组 **3 项全过**：启动请求 **8.0 + direct=true**、极简屏/计时 00:05→00:08、取消/失败重试；进度/总包/UI 行为不变。
- `mapping_bridge_test` **11 项全过**：`startReplay` 默认 `direct:false`、显式 direct:true 与 speed 8.0 原样传给 native channel。
- 全量 `flutter test --no-pub`：**598 tests all pass**；`flutter analyze --no-pub` clean；`dart format` 148 files 0 changed。

## 4. 未验证 / 限制（如实）

- **未构建完整 Android APK、未真机验证**：Java 修改只做了最小 stub `javac` 编译检查 + 纯 Java 仿真/Flutter 接线测试；`Direct` 模式依赖 `NativeBridge.ingest(0,...)`（与 LiveIngestReceiver 相同入口，已由现有代码使用）与 `NativeBridge.telemetry()` 字段（queuedScans/inputDropped/processed，现有 native 已输出）。真机需验证：`PcapReplay` 日志 `direct replay finished ... observedScanDrops=0`、native telemetry `inputDropped` 不增长、保存 PCD 与 `.zz` 对比完整。
- **直连绕过 Dart 80ms reorder**：依赖“归档 PCAP 已时间有序”（Dart 写 .zz 时按 80ms 窗口有序写；Capture 生成的 .pcap 也按时间顺序）；native 仍有 20ms reorder。若极乱序的外部 PCAP 超出 native 窗口可能丢/乱序；普通回放仍走原 UDP+80ms 路径。
- **4× 不再保证**：实际速度 = SLAM 处理速度，可能低于 4×；这是“完整”的代价与物理上限。若需更快，需提升引擎/减少输入，不是回放层能解决。`fastReplaySpeed=8.0` 只是上报/请求值，直连模式不按它限速。
- 直连模式仍启动 Dart acquisition（空闲监听）与 native receiver（空闲线程）；无数据写入 cache archive（快速模式原本就跳过）；`_fastDrainTicks` 的 300ms/5s 逻辑保持，直连尾部先等队列空再交给 native stop flush pending；极端引擎停顿/错误由 20s stall guard 报错终止（UI 失败页可重试/返回）。
- 仿真参数/模型是说明性，不代表真机性能；未做真机吞吐/完整度实测数据（本环境无法跑 Android）。
- v0.45 的其余结论不变：极简快速屏（正在建图/请耐心等待/计时/取消）、特征按钮已移除、计时修复（250ms ticker + 同相位重建）、全量 598。

## 5. 关键文件

- `android/app/src/main/java/com/pointtrail/android/LoopbackPcapReplay.java`（direct 模式、背压、tail、日志/诊断）
- `android/app/src/main/java/com/pointtrail/android/ReplayFlowPolicy.java`（纯策略常量/判定）
- `android/app/src/main/java/com/pointtrail/android/MappingBridge.java`（direct 参数、构造、replayJson/日志）
- `lib/engine/mapping_bridge.dart`、`lib/task/mapping_task_controller.dart`、`test/support/fake_mapping_bridge.dart`（接线/8× 上限上报/direct 标记）
- `tool/phase2_bench/ReplayFlowPolicyTest.java`（仿真）
- 测试：`test/task/mapping_task_controller_test.dart`、`test/live_mapping_page_test.dart`、`test/engine/mapping_bridge_test.dart`
