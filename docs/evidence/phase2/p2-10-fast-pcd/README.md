# v0.29 — 「快速出 PCD」：已录 .zz / .pcap 一键极速出图，不显示建模过程，直接打开结果

> 用户 22:14：希望添加一个模式「直接通过算法以最快速度得到 PCD 结果，不显示建模的过程，不要出现建模过程，直接得到结果」。经确认选择 **A：对已录的 .zz / .pcap 文件一键极速出图——后台最高速跑算法，不进入建模界面，完成后直接打开 PCD/结果**。
> 数据来源：`文件` tab 的录包（`.zz` / `.pcap`），入口在录包卡片三点菜单与底部信息弹层（「回放测试」旁新增「快速出 PCD」）。原有「实时建图」「保存录包」「回放测试」不变。

> **v0.29-fix 更正（用户 23:22 真机反馈）**：原 **8×** 快速回放产生了**保存后 PCD 中的离散错误点**（整体地图正确）。根因：8× ≈23.6MB/s / ≈18k 包/s 超出实时回放链路安全容量 → UDP 丢包/点云-IMU 错配；且 `replay.finished` 后立即停止会在尾部积压未处理时截断/错配。修复：`fastReplaySpeed` **8× → 2×**（回退到原回放 UI 已验证最高档），并在 fast 停止前**等待原生遥测稳定排空尾部（约 300ms，5s 上限）**。本文件中的 8× 数值/描述为 v0.29 初始记录，已被 [p2-12-fast-replay-outlier-fix](../p2-12-fast-replay-outlier-fix/README.md) 与当前代码（2× + drain）取代；仅保留历史审计价值。

## 行为（最终）

1. **入口**：文件 → 任一 `.zz`/`.pcap` 录包 → 三点菜单「快速出 PCD」或点卡片 → 底部弹层「快速出 PCD」（⚡）。点云 `.pcd` 卡片不出现该操作；未注入回调（如嵌入/测试）时隐藏。
2. **后台最快算法**：
   - `MappingTaskController.startFastPcd(path)` = `startReplay(path, fast: true)`；仍走**同一套** native `startMapping` → 回放注入雷达 loopback → SLAM → `stopMapping(pcdPath)` → 保存 PCD + 轨迹 sidecar，**不绕过算法、不另写简化建图**。
   - 回放速度使用原生上限 **8×**（`MappingTaskController.fastReplaySpeed = 8.0`；native `startReplay` 只接受 `speed <= 8`，`LoopbackPcapReplay` 按 8× 时间轴发点）。不改 native 上限（>8 易丢包/算法追不上；需真机验证后再评估）。
   - 快模式定时器：**仅** 100ms 一次 `status` 轮询；**不启动** 10Hz UI tick、preview（`readPreviewChunk`）、snapshot（`snapshotPcd`）与轨迹轮询；`finishActiveTask` 里 **跳过** `_viewer.loadSnapshot(saved)`（由结果查看器自己加载）。算法独占 CPU，界面零建模渲染。
   - 用户原本的回放速度选择 `replaySpeed` 不被篡改；fast 用 effective 8×；`clearResult`/下一次普通回放仍用用户设置（默认 0.75×）。普通「回放测试」保持原实时流程。
   - `retryReplay()` 记住上次是否为 fast（失败页「重试」仍是 8× fast）。
3. **不出现建模过程**：
   - AppShell 在 `task.isFastPcdMode && phase != idle` 时**整壳替换**为 `_FastPcdScreen`（独立浅色卡片进度屏）：不构建 tabs、`LiveMappingPage`、`PointCloudViewer`、HUD、info rail、显示/停止/聚焦等任何建模 chrome。
   - 进度屏内容：图标 + 「正在快速生成 PCD」+ 文件名 + 进度条（sent/total，无总数时不定进度）+ 「已处理 N / M 包」+「8× 极速 · mm:ss」+ 说明「后台直接运行 SLAM 算法，不显示实时点云与建模界面。完成后自动打开生成的 PCD 结果。」+「取消」。
   - 取消：`stopTask()`（正常停止/保存当前已注册点云，不自动打开；回文件页）；失败：错误卡片「快速出 PCD 失败」+ 原因 + 「重试」/「返回文件」；不显示建模页或结果查看器。
   - 系统返回键在进度屏被 `PopScope(canPop:false)` 拦住，只能用取消/重试/返回文件。
4. **直接得到结果**：
   - 回放结束 → 自动 `finishActiveTask()` → 保存 PCD → AppShell 检测到 terminal 成功且 PCD 存在 → **直接 push `PcdViewerPage(filePath: pcdPath, fileName: baseName.pcd)`**（共享 PCD 查看器：加载、Focus、显示、适配、全屏等原能力）；没有 live 结果 overlay、没有「建图完成」卡片。
   - 从 PCD 查看器返回 → `task.clearResult()` → 回到 **文件** tab（复用的文件列表自动刷新，新 PCD 出现在「点云」中；新录包仍在）。任务 idle、fast 标记清除。
   - 失败（无有效点云等）→ 进度屏错误态，不打开查看器；「返回文件」清任务回文件页。
5. **窗口/全屏/实时 UI**：普通实时建图、保存录包、回放测试完全不受影响（387 项原测试 + 新增 6 项 = 393 全过）。

## 改动文件

| 文件 | 改动 |
|---|---|
| `lib/task/mapping_task_controller.dart` | `fastReplaySpeed=8.0`；`_pendingFastPcd/_fastPcd/_lastReplayFast`；`startReplay(path, {fast})`、`startFastPcd`；fast 定时器仅 100ms poll；fast 跳过 preview/snapshot/tick/轨迹读取/最终 viewer load；fast 状态文案（快速出图中 / PCD 已生成）；失败自动重试保持 fast；`clearResult` 重置 fast；普通 replay 速度/流程不变 |
| `lib/app/app_shell.dart` | `onFastPcdFile` 入口；`_FastPcdScreen`（独立进度/错误/完成界面，无建模 chrome）；fast 状态机：不自动切建图/不全屏；terminal 成功自动 push `PcdViewerPage`；取消/重试/返回文件；返回后回文件 tab；`_FastDoneRow`；`dart:io`/formatters/PcdViewerPage 引入 |
| `lib/ui/files/recorded_file_card.dart` | `RecordedFileAction.fastPcd`；`showFastPcd`；录包菜单「⚡ 快速出 PCD」key `file-action-fastpcd-<name>` |
| `lib/ui/files/file_manager_page.dart` | `FastPcdFileCallback`/`onFastPcdFile`；`_canFastPcd`；菜单/信息弹层入口 `archive-sheet-fastpcd`；异常短提示「快速出 PCD 启动失败」 |
| `lib/ui/library/pcd_library_page.dart` | 新 enum 分支无操作（点云库不出现该动作） |
| `test/task/mapping_task_controller_test.dart` | +2：fast 8× 无 preview/snapshot/viewer、自动保存、速度不污染普通回放；fast 失败重试保持 fast |
| `test/files/file_manager_page_test.dart` | +1：快速出 PCD 菜单/弹层仅录包出现、回调、点云无、异常提示 |
| `test/live_mapping_page_test.dart` | +3（AppShell shell）：文件入口 → 进度屏（无 tabs/live/viewer/HUD/停止/聚焦）→ 8× → 自动结束 → 直接 PcdViewerPage → 返回文件 tab；取消；失败/返回文件 |

## 验证（本轮）

- `flutter analyze --no-pub`：No issues found。
- `dart format --output=none --set-exit-if-changed lib test tool/phase1_bench tool/phase2_bench`：**111 files 0 changed**（无新增 Dart 文件；仅改既有文件）。
- `flutter test --no-pub`：**393 tests all pass**（387 原有 + 6 新增：controller 2、file action 1、AppShell flow 3）。
  - 新增测试单独：`logs/controller-fast.log`（2）、`logs/file-action-fast.log`（1）、`logs/appshell-fast-flow.log`（3）、`logs/appshell-fast-rerun.log`（3，清理 tick 后重跑）。
  - 全量：`logs/full-test-393.log`；format：`logs/format-check.log`。
- **未跑真机/真实 PCAP**：8× 是 native 已接受上限；未验证具体设备上 SLAM 在 8× 时是否丢包/掉点/地图质量。需真机用真实 `.zz/.pcap` 验收；若 8× 质量不理想，可改为 4×/6× 或做自适应降速/队列背压（当前未做）。
- 未跑 Android 原生构建/真机（沿用之前「不再真机测试」要求）；无 UI 截图（widget 测试验证 key/文本/布局/无建模控件/直接导航）。

## 已知限制 / 审计点

- 只支持 `.zz` / `.pcap` 录包；实时采集没有「快于真实时间」的直出（此前确认范围 A 不含实时静默模式）。
- 8× 上限固定；未做「无节流/尽可能快」或按处理能力自适应。
- 取消 = 正常停止并保存当前已注册部分 PCD（原停止语义），只是**不自动打开**；若希望取消不产生 PCD，需要另做「停止并丢弃/删除部分文件」。
- 进度只显示已发送包/总包（native replay sent/total）+ 已耗时；不是 SLAM 处理完成百分比（算法没有逐帧进度）；「已处理 N / M 包」实为已注入回放包数（界面文案可再精确为「已回放/已发送」）。
- 快速模式下若 native 返回 `saved=false`（无有效点）→ 失败页，不打开查看器；错误信息来自 controller（如「回放结束，但未生成 PCD…」）。
- 测试用 fake bridge；真实 PCAP → SLAM → `PcdViewerPage` 链路的 8× 质量与耗时需真机确认。
