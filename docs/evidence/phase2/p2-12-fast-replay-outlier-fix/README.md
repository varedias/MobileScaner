# v0.29-fix — 快速出 PCD 的 8× 导致离散错误点：回退到安全 2× + 停止前排空尾部

> 用户 23:22 反馈：PCD 建模整体正确但出现一些离散的点，肯定是错误的；之前算法不会出现，优化后出现。经确认：
> **来源 = 快速出 PCD（文件页一键 8× 极速出图）**；**只在重新打开保存的 PCD 时看到**（fast 模式没有实时建模画面，用户只看保存结果）。
> 结论：不是测量/选点/实时显示层问题；根因在 **8× 快速回放** 这条新建模输入路径。

## 根因分析（为什么只影响快速出 PCD、且是保存后的 PCD）

1. **普通实时建图 / 普通回放（0.5–2×）没有改动算法输入**：P2.1–P2.7 的优化都只作用于显示/预览/渲染（preview 读取、颜色、选点、暖金轨迹、稳定提交、fade）；原生 `startMapping → SLAM → stopMapping` 的输入仍是正常实时/≤2× 回放数据。因此普通实时建模不应产生真实离群点。
2. **快速出 PCD 此前用了原生上限 8×**（`fastReplaySpeed = 8.0`），这是新的、未经真机验证的输入速率。用工作区 `TestData` 的真实录包测算：
   - `mid360_capture_...zz` 145.5 MB / 58.4 s → 2.46 MB/s；68.3 MB / 22.9 s → 2.95 MB/s；75.6 MB / 25.6 s → 2.92 MB/s；
   - `zz_capture_...zz` **1133 MB / 866,135 包 / 379.5 s → 2.95 MB/s、≈2,282 包/s**；
   - 8× 时 ≈ **23.6 MB/s、≈18,260 包/s**（0.75× 的 10.7 倍、原回放 UI 最高 2× 的 4 倍）。
   这个速率要穿过：`LoopbackPcapReplay → 雷达 loopback UDP → Dart 采集 isolate（80ms min-heap 重排、绑定 4096/批、逐包阻塞 send、512KB 接收缓冲）→ 4 个 loopback socket（Dart send / 原生 4MB 接收缓冲）→ LiveIngestReceiver（逐包 NativeBridge.ingest）→ SLAM`。整条链路按实时/≤2× 设计，8× 下任一环节的排队/GC/调度抖动都会让 **UDP 丢包、点云与 IMU 速率/顺序错配**；而 `CaptureStats.droppedPackets` 只统计 Dart send 失败，**内核 UDP 丢包不可见**，所以结果“看起来成功、整体正确、但夹少量错误扫描/位姿 → 离散错误点”。
3. **停止时机也存在尾包问题**：`replay.finished` 仅表示 PCAP 线程已把最后一个包交给雷达 loopback；此时 Dart 重排堆 / 转发 socket / 原生 ingest 仍可能有尾部数据。旧 fast 代码在 `finished` 后立即 `cancelReplay + acquisition.stop() + settleDelay(250ms) + stopMapping`；8× 下尾部积压远大于 250ms，`LiveIngestReceiver.close()` 直接把 `running=false` 并关闭 socket、丢弃尚未 ingest 的数据，点云/IMU 尾部截断或错配 → 末尾扫描落点错误/离散。在 2× 下也增加了排空等待，消除该类风险。
4. 用户观察与上述吻合：**只有快速出 PCD（8×）出现；保存后的 PCD 里存在；普通实时建图/显示层不涉及。** 不是 P2.7 稳定选点/fade、不是测量/选点（v0.30 只读 PCD/显示/叠加，不改 PCD 保存）。

## 修复（v0.29-fix）

1. **禁用 8×，快速模式回到安全档 2×**：`MappingTaskController.fastReplaySpeed = 2.0`（原回放 UI 早已提供的最高档，`replaySpeedOptions` 到 2.0；8× 是 v0.29 新增且未真机验证的上限，已证实出问题）。fast 仍保留全部优势：不启动 preview/snapshot/UI tick/轨迹轮询、不加载 live viewer、独立进度屏、直接打开 PCD。数据速率降到 ≈5.9 MB/s、≈4,565 包/s（不足 8× 的 1/4），回到采集/回放链路设计范围。
2. **停止前排空尾部（fast-only）**：`_pollOnce` 看到 `replay.finished` 后不再立即 finish；改为继续 100ms 轮询，等原生 **telemetry.totalPoints 与 processed 连续 2 次不变且至少 3 次轮询（≈300ms）**，或 5s 上限，才 `finishActiveTask()`。这样在 `cancelReplay/acquisition.stop/stopMapping` 前让重排堆/loopback/native ingest 的尾部扫描+IMU 处理完，避免尾包错配产生的离散点；超时上限保证不挂死。
   - 注意：本等待基于原生遥测稳定，不是固定长 sleep；正常实时/普通回放不受影响。
3. 文案/进度：`_FastPcdScreen` 进度显示 `2× 快速 · mm:ss`（不再写 8× 极速）；`fastReplaySpeed` 注释记录真机反馈与 2× 原因；README/MD/证据同步更正。
4. 未改 native 上限（仍 8）；未新增自适应背压/丢包重试；如果 2× 仍出现离散点，下一步应是：暴露原生 ingest 计数做丢包检测 → 自动降速/重试，或 1×；当前证据强烈指向 8×，先回到原已验证档位并加排空。

## 改动文件

| 文件 | 改动 |
|---|---|
| `lib/task/mapping_task_controller.dart` | `fastReplaySpeed 8.0 → 2.0` + 注释真机根因；新增 `_fastDrainTicks/_fastDrainStable/_fastDrainLastTotal/_fastDrainLastProcessed`；`_pollOnce` fast finished 分支排空等待（连续 2 次稳定 + ≥3 polls ≈300ms，5s cap）后才 finish；start/clear 重置；注释 |
| `lib/app/app_shell.dart` | 进度文案 `8× 极速` → `2× 快速`；相关注释（2× 安全档） |
| `lib/ui/files/file_manager_page.dart` | 注释「极速」→「快速/2×」 |
| `test/task/mapping_task_controller_test.dart` | fast 期望 8×→2×；新增排空断言：`finished` 后 telemetry 仍在增长时保持 capturing、stopCount 0；尾部变化重置稳定窗口，稳定后才 completed；超时逻辑由实现保证 |
| `test/live_mapping_page_test.dart` | fast AppShell 流程期望速度 2.0 / `2× 快速`；终态 `_drive` 轮数放宽到 100 以覆盖排空（≈300ms）+settle；流程其余不变 |
| `docs/evidence/phase2/p2-10-fast-pcd/README.md` | 加上「v0.29-fix 更正」说明（8× 原记录被本文件取代） |
| `README.md` / `docs/evidence/phase2/README.md` / `MD/PCD优化说明.md` | 当前状态改为 2× 安全档 + 排空；记录 8× 根因 |
| `docs/evidence/phase2/p2-12-fast-replay-outlier-fix/` | 本 README + `p32_ctrl_fast.log`、`p32_appshell_fast.log`、最终全量/format/analyze 日志 |

## 验证

- `flutter analyze --no-pub`：No issues found。
- `dart format --output=none --set-exit-if-changed lib test tool/phase1_bench tool/phase2_bench`：**116 files 0 changed**。
- `flutter test --no-pub`：**405 tests all pass**（数量不变；更新后的 fast controller 2 项 + AppShell 3 项通过；新增排空断言）。
- 未跑真机：**需要用户用同一份录包重新执行「快速出 PCD」确认离散点消失**。若 2× 仍有个别离散点，请把 ZZ 文件名/时长、是否普通回放 2× 也有问题反馈；下一步做丢包检测/自动降速或退回 1×。
- 说明：8× 已禁用；若仍想更快，需要做回放背压/自适应（根据 ingest 队列/丢弃计数调速）+ 真机逐档验证，不建议直接开放更高速度。

## 为什么普通实时建图不受这个修复影响

实时建图仍按真实时间采集（~3MB/s），不经过 `LoopbackPcapReplay` 8×；没有 `fastPcd` 标志 → 不进入排空分支，行为不变。P2.7 显示层（稳定选点/fade）只影响显示，不影响保存；测量/选点只读 PCD；故它们与本问题无关。
