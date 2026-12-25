# PointTrail Flutter ↔ Android bridge contract (v1)

> **0.14.0 变更（Capture PCD 查看器融合）**：界面显示改用 Capture 的 ditredi PCD 查看器；算法每次更新时通过新方法 **`snapshotPcd`** 把当前已注册点云写成 PCD 快照到 app 私有缓存目录，由 Capture 的 `PcdFileParser` 解析后交给查看器渲染。`snapshotPcd` 参数为 `Map {path}`（或路径字符串），返回 `{ok, path, bytes}`；**不触碰 busy/status/messages/lastActionError**，不走 SAF、不触发导出提示；可与正在运行的回放并存（原生对不可变预览快照写 PCD）。`bootstrap` 新增 `cacheDir`、`filesDir` 两个应用私有目录字符串。当前 UI 不再使用 `visual`/`setVisual`/`resetVisual`/`fit`/`focusMainCloud`/`setPreviewPaused` 与原生 `CloudView`（这些方法/原生视图保留但界面无入口）；`status.hasPoints` 仍由 `telemetry.totalPoints` 决定。
>
> **0.13.0 变更（文件后缀）**：`pickPcap` 与 `importPcapPath` 同时接受 **`.pcap` 与 `.zz`** 后缀（大小写不敏感；`.zz` 是改名的 classic PCAP，内容仍由 `PcapReader` 魔数校验）。后缀不受支持时返回
> `{"ok":false,"error":"仅支持 .pcap 或 .zz 后缀的录包文件（.zz 为 PCAP 格式）"}`，不开始导入；无后缀/名称缺失时不按后缀拒绝，交由内容校验。
> 文件选择器仍用 `*/*`（Android 对 `.zz` 没有可靠 MIME 类型，过滤会漏文件）；导入进度首条为「正在打开录包…」，失败文案为「录包回放失败：…」。
> 0.13.0 的简化 UI 只使用本契约的子集（`bootstrap`、`status`、`selectEngine`、`pickPcap`、`importPcapPath`、`stop`、`setReplayRate`、`visual`/`setVisual`/`resetVisual`、`fit`、`focusMainCloud`、`exportPcd`/`savePcd`、`onMapTap`、`onNewMap`）；其余方法（工程/质量/雷达/许可）保留在桥中供后续嵌入使用，界面不再暴露。

Channel: `com.pointtrail/bridge` (MethodChannel, StandardMethodCodec).
Every Dart → Android method returns a **JSON string** shaped as
`{"ok": true, ...}` or `{"ok": false, "error": "<中文消息>"}`; the caller must
decode it and handle `ok == false` without throwing.
Android → Dart callback: `onMapTap` (no arguments), fired when the map is
tapped on an empty area (used to close the Flutter tool panel).
Platform view: `AndroidView(viewType: 'pointtrail/cloud')` fills the stack and
handles its own one-finger rotate / two-finger pan+zoom / tap gestures.
Android → Dart notifications (set a MethodCallHandler on the same channel):
`onMapTap` (empty-area tap → close panel) and `onNewMap` (a new
replay/demo/archive has been started → close panel, reset UI state).

Argument shapes (exact): single-value methods take a primitive
(`selectEngine`: String, `setReplayRate`: num, `setPreviewPaused`: bool,
`savePcd`/`newProject`/`selectProject`: String, `setVisual`: `Map<String,dynamic>`).
Multi-value methods take a `Map`: `importPcapPath` {`path`, optional `name`},
`openSegment`/`rerunSegment`/`quality`/`exportSegment`/`exportQuality`
{`projectId`, `segmentId`}, `discover` {`wifi`, `host`}, `startLive`
{`wifi`, `host`, `lidar`}.

## Methods

| Method | Arguments | Result extras |
|---|---|---|
| `bootstrap` | — | `engines`, `engineId`, `visual`, `prefs`, `app` |
| `status` | — | status snapshot (see below) |
| `selectEngine` | `id` string | `engineId` |
| `startDemo` | — | — (async; resolves when start finished) |
| `pickPcap` | — | opens SAF picker (`*/*`), accepts `.pcap`/`.zz` by suffix, then imports and resolves when started/rejected; `cancelled: true` if picker cancelled; unsupported suffix → `ok:false` + error |
| `importPcapPath` | `path` string, optional `name` string | for automation / direct file import; same as pickPcap |
| `stop` | — | — |
| `setReplayRate` | `rate` number (0.10–10.00) | `rate` |
| `visual` | — | `visual` map |
| `setVisual` | `visual` map (all keys below) | `visual` map (validated) |
| `resetVisual` | — | `visual` map |
| `fit` | — | — |
| `focusMainCloud` | — | — |
| `resetCamera` | — | — |
| `setPreviewPaused` | `paused` bool | `paused` |
| `exportPcd` | — | opens SAF create-document; `cancelled: true` if cancelled |
| `savePcd` | `path` string | automation: export directly to a writable path (goes through the normal export checks/busy state) |
| `snapshotPcd` | `path` string (or `{path}`) | **0.14.0** silent live-viewer snapshot: writes current registered cloud PCD to app-private `path`; returns `{ok, path, bytes}`; no busy/status/messages changes; no SAF |
| `projects` | — | `selectedProjectId`, `projects` (see below) |
| `newProject` | `name` string | `projectId` |
| `selectProject` | `projectId` string | — |
| `openSegment` | `projectId`, `segmentId` | — (requires no active session) |
| `rerunSegment` | `projectId`, `segmentId` | — (starts a new replay segment from the saved raw PCAP) |
| `quality` | `projectId`, `segmentId` | `events` list |
| `exportSegment` | `projectId`, `segmentId` | opens SAF create-document for a ZIP |
| `exportQuality` | `projectId`, `segmentId` | opens SAF create-document for JSONL |
| `discover` | `wifi` bool, `host` string (may be empty) | `host` (phone IPv4), `peers` list |
| `startLive` | `wifi` bool, `host` string, `lidar` string | — (starts foreground service; connection errors surface via later `status.error`) |
| `notices` | — | `text` |

### `bootstrap`

```json
{
  "ok": true,
  "engines": [{"id":"fastlio2","name":"FAST-LIO2","description":"…","matchLabel":"有效匹配"}],
  "engineId": "fastlio2",
  "visual": { …VisualSettings map… },
  "prefs": {"replayRate": 0.25, "lidar": "192.168.1.100", "wifi": true},
  "app": {"name": "点迹 · PointTrail", "version": "0.14.0", "platform": "android", "build": 23},
  "cacheDir": "/data/user/0/com.pointtrail.flutter/cache",
  "filesDir": "/data/user/0/com.pointtrail.flutter/files"
}
```

### `status`

```json
{
  "ok": true,
  "engineId": "fastlio2", "engineName": "FAST-LIO2", "matchLabel": "有效匹配",
  "active": false, "busy": false, "hasPoints": true, "archive": false,
  "sourceKind": "pcap", "sourceName": "recording.zz",
  "error": "", "importProgress": null,
  "telemetry": {
    "running": true, "tracked": true, "stalled": false,
    "error": "", "diagnostics": "…多行运行诊断…",
    "totalPoints": 1541504, "mapPoints": 12345, "matches": 155,
    "milliseconds": 18.2, "processed": 155, "imuGaps": 9,
    "crcWarnings": 0, "previewDropped": 0, "session": 3,
    "data": { "raw native telemetry JSON, including scanSeconds, position, tracked, processed, inputDropped, imuGaps, …": true }
  },
  "replay": null,
  "segment": null,
  "metrics": { "same as telemetry.data for live/demo; for archives it is the saved summary telemetry (may be {})": true },
  "trajectory": {"available": true, "count": 155, "lastTime": 18.2, "status": "轨迹 155 个位姿 · 已记录路程 42.10 m"},
  "map": {"legend": "Z 高度 · -4.46 ~ 37.91 m · 已载入 1,541,504 / 1,541,504 点", "loaded": 1541504, "rendered": 1541504, "total": 1541504, "paused": false, "softwareRenderer": true},
  "prefs": {"replayRate": 0.25, "lidar": "192.168.1.100", "wifi": true},
  "selectedProjectId": "uuid-or-null", "selectedProjectName": "工程 …"
}
```

`metrics` is the object to use for the status label and quality captions
(`status.metrics ?? status.telemetry.data`). For archive sessions it carries
the saved summary telemetry exactly like the original Android UI; for
live/demo/PCAP it is the native telemetry (`status.telemetry.data`).

`replay`, when non-null:

```json
{"rate": 0.25, "finished": false, "failed": false, "elapsedSeconds": 3.2, "summary": "PCAP 0.25× · 回放中 · 3.2 s · 412 包"}
```

`segment`, when non-null (current session segment, including archive):

```json
{"projectId": "…", "projectName": "…", "segmentId": "…", "source": "…", "kind": "pcap", "engine": "fastlio2", "state": "complete", "created": 1770000000000, "hasMap": true, "hasRaw": true, "hasQuality": true, "canOpen": false, "canRerun": false}
```

For an archive session the original UI replaces "有效匹配/单帧耗时" with
"有效位姿/最近有效" using `trajectory.count` and `trajectory.lastTime`.
`status.telemetry.data` carries the raw native telemetry: `scanSeconds`,
`position`, `tracked`, `processed`, `inputDropped`, `imuGaps`,
`recordingFailed`, `pointReceived`, `imuReceived`, …. For the status label
use `status.metrics ?? status.telemetry.data` (archives substitute the saved
summary telemetry, as the original UI does):

- `importProgress != null` → "正在导入"
- `error` non-empty or `telemetry.error` non-empty or replay failed → "处理失败" (warn)
- `active && telemetry.stalled` → "数据中断" (warn)
- `hasPoints && telemetry.data.tracked == false && processed > 0` → `active ? "暂未跟踪" : "末帧未跟踪"` (warn)
- `telemetry.data.inputDropped > 0` → "处理丢弃 N" (warn)
- `!active && imuGaps > 0` → "IMU 间隙 N" (warn)
- `!active && segment.state in (failed, interrupted)` → "分段失败/分段中断" (warn)
- `!active && archive` → "工程已打开"
- `!active && hasPoints` → `segment == null ? "已停止" : "分段已保存"`
- `active && telemetry.tracked` → demo ? "合成演示" : "跟踪中"
- `active` → "初始化中"
- otherwise → engine name

### `visual` (VisualSettings map)

All keys are camelCase and must round-trip unchanged:

```json
{
  "visible": true, "grid": true, "axes": true, "legend": true,
  "autoRange": true, "invert": false, "clip": false, "orthographic": false,
  "trajectory": true, "trajectoryMarkers": true,
  "trajectoryColor": 4294953822, "trajectoryWidth": 3.0,
  "mode": 0, "palette": 0, "shape": 0, "background": 0, "view": 0,
  "budget": 0, "flatColor": 4284741316, "pointSize": 3.0, "alpha": 1.0,
  "min": -2.0, "max": 6.0, "clipMin": -2.0, "clipMax": 6.0,
  "gridStep": 1.0, "gridZ": 0.0
}
```

Enums: `mode` 0 Z高度 / 1 反射强度 / 2 单色 / 3 X坐标 / 4 Y坐标;
`palette` 0 青橙 / 1 彩虹 / 2 灰度; `shape` 0 圆点 / 1 方点;
`background` 0 深蓝 / 1 深灰 / 2 纯黑 / 3 浅色; `view` 0 自由 / 1 俯视 /
2 正视 / 3 侧视; `budget` ∈ {25000, 50000, 100000, 500000, 1000000,
2000000, 5000000, 0} (0 = 全部点).

### `projects`

```json
{
  "ok": true,
  "selectedProjectId": "uuid-or-null",
  "projects": [
    {"id": "uuid", "name": "工程 …", "created": 1770000000000,
     "segments": [
       {"id": "uuid", "projectId": "uuid", "projectName": "工程 …",
        "source": "recording.zz", "kind": "pcap", "engine": "fastlio2",
        "state": "complete", "created": 1770000000000,
        "hasMap": true, "hasRaw": true, "hasQuality": true, "current": false}
     ]}
  ]
}
```

### `quality`

```json
{"ok": true, "events": [
  {"type": "event", "reason": "imuGaps +1 · tracking_lost", "wallTimeMs": 1770000000000,
   "telemetry": {"scanSeconds": 18.2, "tracked": false, "position": [1,2,3], "…": "…"}}
]}
```

`events` returns up to the latest 30 non-sample events (plus the latest sample
if it is the newest row), newest first — same as `QualityLog.recent(file, 30)`.

### `discover`

```json
{"ok": true, "host": "192.168.1.23", "peers": ["192.168.1.100"]}
```

On failure `{"ok": false, "error": "未找到已连接的 Wi‑Fi IPv4 接口，请检查系统网络设置"}`.
An empty `peers` list is still `ok: true` (show "未发现 Mid-360 · 手机 IP <host> · 可手动输入雷达 IP").

### Live capture

`startLive` validates the IPv4 addresses synchronously (returns `ok:false` on
invalid input), starts `CaptureService` (foreground service) and resolves
`{ok:true}` immediately; `status.active/error` reflect the connection result.
`stop` also stops the foreground service. Live capture requires Wi‑Fi or
Ethernet LAN and a real Mid-360; on the emulator only PCAP/demo paths are
verifiable.

## Flutter-side expectations

- Android only for `AndroidView` and MethodChannel; on non-Android / tests use
  an injectable fake `PointTrailBridge` and a placeholder map builder.
- State: a `ChangeNotifier` controller polling `status` (~350–500 ms) plus
  one-shot calls. No third-party packages needed (offline environment).
- UI language: Simplified Chinese. Match the PointTrail dark map-first style:
  background `#060B12`, surfaces `#0E1B26` / `#12222F`, border `#1E3442`,
  accent `#63E6C4`, text `#E8F0F5`, muted `#8CA0AE`, warning `#F5A65B`.
- The Flutter UI must never cover the whole map with a modal barrier; the
  tool panel is an in-stack overlay so the uncovered map stays interactive,
  and a map tap (native callback `onMapTap`) closes the panel.

## 0.25.0 — 重力/姿态输出（向后兼容）

> 实现：`native/include/slam_engine.h`、`native/src/{engine,smallpoint_engine,twofast_engine,runtime,slam_pipeline}.cpp`、`native/README.md`。现有键/字段/顺序全部保留；旧客户端忽略新键即可。

### Native telemetry（`Runtime::telemetryJson`）

在 `"position":[x,y,z]` 之后新增（其余键/类型/精度行为不变）：

```json
"orientation": [qx, qy, qz, qw],
"gravityWorld": [gx, gy, gz],
"gravityValid": true
```

- 四元数 **body→world**（Hamilton；`q·body`），归一化/有限；仅在 tracked 有效结果上为真实姿态；无结果/无效时 `orientation=[0,0,0,1]`（identity）。
- `gravityWorld`：世界系重力加速度（m/s²，**向下**；与 `position`、`orientation`、PCD/preview 点同一世界系；**不转 viewer 轴**）；模长约 9.81（随各引擎估计可能略偏差）。无效时 `[0,0,0]`。
- `gravityValid`：仅当结果来自真实估计/已水平化世界且重力有限时为 `true`；**未初始化/失败/无效时为 false（绝不伪造）**。下游须先看 `gravityValid` 再看向量（不要用零向量/单位假设）。历史 telemetry 没有这三个键：Dart `MappingTelemetry` 缺省 `orientation=[]`、`gravityWorld=[]`、`gravityValid=false`、`hasPoseAttitudeAndGravity=false`。
- 逐引擎：fastlio2/fasterlio → `state_ikfom.grav`（world，向下）；smallpointlio → `ekf.x.gravity`（world，向下；仅 initialized 后）；twofast2lamaa → 世界水平化到 +Z 后常量 `(0,0,−9.81)`（仅实际 `FromTwoVectors` 水平化后 valid）。bootstrap/first-map/匹配不足/动态起播保持等结果：只要读到了滤波器状态就给对应重力；早于任何状态的返回 invalid。

### 轨迹 CSV（`native/src/slam_pipeline.cpp`）

- 表头（前 12 列顺序/值不变，末尾追加 3 列）：

```
scan_s,tracked,x_m,y_m,z_m,qx,qy,qz,qw,imu_gaps,matches,processing_ms,gx_mps2,gy_mps2,gz_mps2
```

- 每行末尾写 `gx_mps2,gy_mps2,gz_mps2`（世界系向下 m/s²；`gravityValid=false` 时写 `0,0,0`；数值有限性检查包含 valid 重力）。旧 12 列 CSV 不受影响、仍可读：Dart `TrajectoryCsv.parsePoses` 对旧文件解析原有 position/qx..qw，`gravityWorld=null`、`hasDevicePose=false` → 不启用设备位姿相机（保留 0.24 位置跟随/自由 Orbit）；旧 `parse/readFile` API 行为不变。
- Dart 侧字段：`TrajectoryPose{time, position, orientation?, gravityWorld?, hasOrientation, hasGravity, hasDevicePose}`（`hasDevicePose = tracked && valid orientation && 非零有效 gravity`）；`TrajectoryCsv.parsePoses/readPosesFile/lastDevicePose`（`lib/viewer/trajectory.dart`）；viewer 侧世界→viewer 轴转换 `sourceToViewer=(x,z,−y)`，重力→`up=−normalize(sourceToViewer(g))`，不假设 z-up。

### 兼容/测试
- `test/engine/mapping_bridge_test.dart`（0.25 telemetry 解析+旧缺键默认）、`test/viewer_trajectory_test.dart`（旧 12 列/新 15 列/坏行/读文件）、`test/viewer_pose_test.dart`（重力/四元数/滑动窗口/偏移/Tilted up）、`test/task/mapping_task_controller_test.dart`（旧 CSV legacy、新 CSV→位姿相机+coverage 输入）、`test/files/pcd_viewer_page_test.dart`（新旧侧车回看/重载旧图防泄漏）。
- 真实回放 205 tracked 行全部带重力；首行重力 `(3.877,1.463,−8.891)`（非 z-up）。原生构建：`:app:externalNativeBuildDebug --offline` 成功（arm64-v8a + x86_64）；日志 `build/native-build-0.25.log`。详见 `docs/evidence/0.25/`。

## 0.26.0 — 第一人称相机 / 距离渐变 / Focus 1.2m；Coverage 取消

- Native 契约（重力/姿态/15 列 CSV）**不变**（0.25 节继续有效）。0.26 只改 Dart/UI：
  * 第一人称：原点初始（post）或设备实际位置（live）为相机 C；朝向=`R(q)·+X` 水平投影，up=−gravity；FOV 65° 垂直（near 0.08/far 300；可配）；默认透视，可选正交 first-person；自由 Orbit 保留原 0.24 投影开关与默认正交。`activatePostDevicePose` 现在把相机放在世界原点（`deviceCameraPose.position` 仍是末位姿）；`firstPersonAtOrigin/firstPersonFollowingDevice` 区分两种状态。
  * 距离着色：`ViewerColorMode.distance` 成为动态相机距离渐变（#FFE600→#4AEBFF→#1E6BFF→#66B0FF→#AFD6FF，P10/P90+EMA，C=真实相机位置）；`ViewerColorMode.cameraDistance`/`相机距离` 取消；旧偏好值回落 distance；height/flat 不变。
  * Focus：默认 1.2 m，亮青 `#45F2FF` 高亮；非聚焦保留色相仅降权（×0.42 亮度、×0.92 饱和）；不筛点。
  * **Coverage 取消**：0.25 的 coverage 输入（`updateCoverageInputs`、`CoveragePose`、`coverageEnabled` 等）与所有 `viewer-coverage-*`/`热力` UI 已不存在；原生重力/姿态仍用于第一人称，不用于覆盖率。Native telemetry/CSV 不得再被解读为有覆盖评估接口。
- 真实回放/证据：`docs/evidence/0.26/`；APK `releases/mobilescaner-0.26.0-debug.apk` SHA-256 `044DD9D1CBC5D34A9F35BFD4278A02E9426E5943193C0331B528F8E3D04B4552`。
