# v0.48 — PCD 漂浮远点修复：公共传感器域回波过滤

> 用户反馈：快速出 PCD 的整体地图正确，但最终 PCD 在事后查看器里有大量“漂浮点”，原始数据不应有这种点。
> 结论：**不是快速模式丢包，也不是单帧位姿跳变；是原始 LiDAR 中已存在的远距离/孤立回波被原样送入 SLAM 并写入最终 PCD。**

## 1. 根因证据

### 1.1 快速链路没有再丢数据

1.06 GB 长录包（`zz_capture_2026-05-13T17-49-00-796996.zz`，379.46 s）的 v0.46.1 快速直连真机记录：

- 866,135 / 866,135 个传感器包送入原生（790,269 点云包 + 75,866 IMU 包）；
- `invalid=0`、`inputDropped=0`、`queuedScans=0`、`processed=3794`；
- 最终 PCD 10,758,005 点，加载成功。

日志：[device-big-run.log](../p2-27-fast-pcd-direct-flow/logs/device-big-run.log)。

### 1.2 原始数据中的远点与最终地图中的远点几乎一一对应

直接解析同一录包的 75,865,824 个原始回波（按传感器帧坐标计算距离）：

| 原始点距离 | 点数 |
|---|---:|
| > 40 m | 209,320 |
| > 70 m | 7,071 |
| 最远 | 99.99 m |

旧版 0.11.1（不是本次快速直连）对同一录包的完整主机离线回放，最终地图 10,758,023 点，其中：

- 距当时传感器 > 40 m：203,081 点；
- > 70 m：7,009 点；
- 世界 Z > 10 m：10,544 点，分散在 1,801 个帧（多数每帧仅 1 个）。

旧 FAST-LIO2 轨迹 3,794 行、3,782 个 tracked；除 199.1 s 唯一一次 IMU 短缺口跳过帧外，相邻有效帧最大位移约 0.16 m，没有位姿跳变。高 Z 点不是集中在几个坏帧里，而是逐帧零星远回波。当前快速结果与旧离线结果仅差 18 个点，末端位置约差 6 cm —— 快速路径忠实复现了原算法的映射行为。

### 1.3 代码从未过滤这些点

- [packet.cpp](../../../../native/src/packet.cpp) 的点云解码只过滤非有限值/标签与 **距离 < 0.5 m** 的回波；没有最大距离、无回波/低质量或孤立点过滤。
- FAST-LIO 的 `process()` 将每帧去畸变后的全部点按当前位姿写入 `world`，预览/最终 PCD 只是历史追加；没有 map-level 离群清理。
- PCD 查看器按全部源点解析、体素显示，25k/300k 仅是渲染预算，不会创造这些点。

## 2. 修复（公共上游，一次覆盖实时/普通回放/快速 PCD）

新增 `native/include/point_filter.h`、`native/src/point_filter.cpp`，并在 **所有引擎共用的 `SlamPipeline::submit(Scan)`** 中执行（在去畸变、配准、地图插入、最终 PCD 保存之前）：

1. **≤ 40 m**：保持原样（原有 <0.5 m 的解码过滤仍保留）。
2. **> 40 m 且 ≤ 70 m**：只有同帧传感器坐标系内 1.0 m 半径里至少有 **3 个其它点**支持才保留；否则作为孤立远回波删除。
3. **> 70 m**：直接删除。
4. 非有限坐标点删除并计数；保留点的顺序、强度、逐点时间偏移不变。
5. 阈值集中在 `PointFilterConfig`，默认值 `reliable=40 m / maximum=70 m / supportRadius=1 m / minSupportNeighbors=3`。

同一套过滤同时作用于实时建模、普通回放（UDP）和快速直连回放；**不依赖查看器**。原始 `.zz`/`.pcap` 由 `PcapRecorder` 在解码之前保存/读取，不被修改。最终 PCD 在通过过滤的扫描上重新生成；实时预览与事后查看自然得到同一份干净数据。实时/事后查看器的渲染分离、显示密度、渐进预算、选点/测量代码均未改动。

### 2.1 可观测性

`PipelineStats` / `Runtime::telemetryJson()` 新增：

```json
{"overRangePoints":0,"unsupportedFarPoints":0,"invalidInputPoints":0,"filteredPoints":0}
```

- `overRangePoints`：>70 m 删除的点；
- `unsupportedFarPoints`：40–70 m 内近邻不足删除的点；
- `invalidInputPoints`：非有限点；
- `filteredPoints`：以上合计（Dart `MappingTelemetry.filteredPoints` 由三项求和）；
- 原生状态诊断增加 `回波过滤 N 点（...）`，实时任务状态面板（可选打开）增加 `回波过滤` 行。

## 3. 验证

- 原生纯过滤回归（无 SLAM 依赖）：`tool/phase2_bench/point_filter_test.cpp`，**8/8** 通过；
  - 编译：`g++ -std=c++17 -O2 -Wall -Wextra -Wpedantic -I native/include -I third_party/eigen_headers tool/phase2_bench/point_filter_test.cpp native/src/point_filter.cpp -o build/point_filter_test.exe`
  - 覆盖：≤40m不动、>70m硬删、4点远簇保留、3点远簇拒绝、超量程点不能当支持、70m边界、非有限、关闭过滤、顺序/强度/时间偏移、null/空点云。
- `dart format` 已执行；`flutter analyze --no-pub` 通过。
- Flutter 定向测试：`test/engine/mapping_bridge_test.dart` + `test/live_mapping_page_test.dart` 共 45 项通过（含新增遥测字段解析、状态面板“回波过滤”行）。
- `flutter test --no-pub`：**617 tests all passed**。
- Android native debug：`:app:externalNativeBuildDebug` arm64-v8a / x86_64 构建成功。

## 4. 已知限制与待办

- 这是传感器域启发式过滤，不承诺恢复所有真实远目标：>70 m 一律删除；40–70 m 的稀疏真实结构如果同帧 1m 内不足 3 个邻点也会被删除；≤40 m 不做孤立过滤（保持既有行为）。
- 阈值集中可改（`PointFilterConfig`），暂未加 UI 设置；若现场需要区分室内/室外远距离目标，可后续加场景/有效距离选项。
- 既有已经生成的 PCD 不会自动回改；需要用原始 `.zz` 重新走普通/快速建模生成新 PCD。
- 未进行真机回归：建议用户在目标设备用原 1.06 GB 录包重跑快速出 PCD，确认漂浮远点减少、主体结构不变，并检查 `filteredPoints`/`overRangePoints` 统计与实时/事后一致。
