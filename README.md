# MobileScaner · PointTrail

> 面向 **Mid-360** 的手持实时建图与点云查看软件：一台 Android 手机完成 **实时建图 / 保存录包 / 回放建图 / 地图查看 / 点云查看**。
> 当前版本：**0.26.0+35** · Android（arm64-v8a / x86_64）· 横屏 · 离线注册码，无账号、无服务器。

![实时建图 · 设备跟随第一人称](docs/evidence/0.26/10-live-first-person-follow.png)

| 回看 · 原点第一人称 | Focus 1.2 m · 亮青高亮 |
| --- | --- |
| ![](docs/evidence/0.26/01-post-origin-first-person.png) | ![](docs/evidence/0.26/11-live-focus-1.2m-cyan.png) |
| **自由 Orbit · 距离渐变** | **旧地图兼容 · 自由 Orbit** |
| ![](docs/evidence/0.26/03-post-free-orbit-return-first-person.png) | ![](docs/evidence/0.26/08-old-map-free-orbit-fallback.png) |

---

## 一、这个软件可以做什么

| 功能 | 说明 |
| --- | --- |
| **实时建图** | 接收 Mid-360 点云/IMU → 实时 SLAM → 实时点云与轨迹；停止后保存完整 PCD。 |
| **保存录包** | 只保存原始雷达/IMU 数据为 `.zz` 录包（不建图），之后可回放。 |
| **回放测试** | 选择 `.zz` / `.pcap` 录包，在本机重新跑一遍建图，保存 PCD；回放中可调速度。 |
| **地图库** | 管理已保存的 PCD 地图；点开即进入 PCD 查看器。 |
| **文件管理** | 管理录包与点云：导入、分享、重命名、删除、多选批量操作。 |
| **PCD 查看器** | 实时与回看共用同一个查看器：第一人称/自由 Orbit、距离着色、高度/单色、Focus 模式、点云密度、透视/正交、自由选区、数据概览。 |
| **设置** | 查看/注销注册码与软件信息。 |

---

## 二、安装与第一次启动

1. 安装 Android 安装包（横屏、Android 8.0+；支持 arm64-v8a 与 x86_64 模拟器）。
   - 仓库不提交 APK；调试安装包可向项目维护者获取，或按文末「开发者构建」自行构建。
2. 首次启动进入**注册码激活页**：输入 12 位离线注册码（格式 `XXX-XXX-XXX-XXX`）→ `激活并进入`。
   - 软件无需登录、无需联网；注册码可在「设置」中查看状态或注销。
3. 进入后顶部四个 Tab：**建图 / 文件 / 地图 / 设置**。

**使用真实雷达**：按原有采集配置，让 Mid-360 把点云/IMU 推到手机 UDP `56301/56401`；软件监听本地端口，不要求雷达地址固定为某个 IP。

**没有真实雷达时**：用录包「回放测试」即可体验完整建图与查看流程（见下文）。

---

## 三、使用指南

### 1. 建图（实时建图 / 保存录包）

进入 **建图** Tab（默认页）：

1. 在左侧开始卡选择模式：**实时建图**（默认）或 **保存录包**；可先点 `状态` 查看设备/任务信息。
2. 点绿色主按钮 **`开始建图`**（保存录包模式下为 **`开始录包`**）。
3. 任务开始后自动进入全屏建图界面：
   - 左上角：`控制`（打开控制面板）、`退出全屏`（回标签栏与侧栏，不打断任务）；
   - 右上角：`数据`（展开/收起建模数据）；
   - 左下角：`聚焦`（Focus 模式，见下文）；
   - 回放时控制面板内提供 **回放速度**：`0.5× / 0.75× / 1× / 1.5× / 2×`（默认 **0.75×**，播放中可随时切换）。
4. 控制面板里可操作：
   - **`跟随位姿`**：默认开启，相机处于**第一人称实时跟随**——位置跟当前设备实际位置，朝向跟设备姿态与重力（见「PCD 查看器」）；
   - **视野模式**：`室内 1m / 标准 5m / 室外 10m`（仅影响参考环/自由观察范围，不删点、不过滤）；
   - **`停止并保存 PCD`**（保存录包时为 **`停止并保存录包`**）：结束任务并保存结果；
   - `状态`、`显示`、`适配`。
5. 点击停止后弹出**结果卡**：显示 `注册点数 / 有效匹配 / 单帧耗时`（保存录包时为点云包/IMU 包/采集大小）。
   - 实时建图 / 回放：`查看地图` 打开刚保存的 PCD；`再次建图` 重新开始；`关闭` 结果卡；
   - 保存录包：`查看文件` 打开刚保存的 `.zz`。
   - 关闭结果卡后，控制面板仍可 `再次建图/再次录包`、`查看地图/查看文件`、`切换模式`、`状态`、`显示`、`适配`。

> 建图过程中可随时 `退出全屏` 返回四 Tab 界面；任务在后台继续，切换 Tab 不会打断任务。

### 2. 回放测试（用录包重建地图）

1. 进入 **文件** Tab，点筛选 **录包**；
2. 在 `test_replay.zz` 等录包卡片右侧 `⋮` 菜单（或直接点卡片打开底部信息层）选择 **`回放测试`**；
3. 自动跳到 **建图** 全屏并开始回放；流程、第一人称跟随、Focus、显示设置与实时建图相同；
4. 回放结束自动保存 PCD，并弹出结果卡，可 `查看地图`；也可在控制面板里中途停止并保存当前已注册点云。

> 默认 0.75× 是为了兼顾模拟器回放的时序稳定；真机可尝试 1×（未在真机验证）。录包会按设定速度从文件重放，不占用真实雷达。

### 3. 文件

**文件** Tab 管理 `.zz` 录包与 `.pcd` 地图：

- 顶部筛选：`全部 / 录包 / 点云`；右上角：`导入`（系统文件选择器多选）、刷新；
- **点 PCD 卡片** → 打开 PCD 查看器；
- **点录包卡片** → 底部信息层：`分享 / 回放测试 / 重命名 / 删除`；卡片 `⋮` 菜单同样提供这些操作；
- **多选**：点 `选择` 或长按任意卡片；可 `全选/取消全选`（仅作用于当前筛选）、`分享`（一次分享全部选中文件）、`删除`（确认后删除）；`完成` 退出多选；
- `分享` 通过系统分享面板导出文件；删除前会确认，删除不可恢复；导入重名文件会自动改名，不覆盖已有文件。

### 4. 地图库

**地图** Tab 只列出 PCD 结果（带 `POINTS`、大小、时间）：

- 点卡片打开 PCD 查看器；`⋮` 菜单可 `分享 / 重命名 / 删除`；
- 右上角刷新列表；
- 从建图结果卡的 `查看地图` 会直接进入地图库。

### 5. PCD 查看器

实时建图画面与地图回看使用同一套查看器；回看时进入页面顶部显示文件名与可折叠的 **数据概览**（原始/显示点数）。

**右下角四个工具**

| 按钮 | 作用 |
| --- | --- |
| **适配** | 回到默认缩放与视图中心（第一人称下回到当前相机锚点并保持第一人称；自由 Orbit 下重置全局取景）。 |
| **工具** | `自由选区`（开始/退出选区、清除选区；画闭合圈筛选显示点，仅影响显示，不改原始 PCD）；`旋转中心`（显示当前旋转中心 / 旋转中心归零）；`重新加载`（从磁盘重新读取 PCD 与轨迹）；`数据概览`（原始/显示/提交点数与旋转中心）。 |
| **显示** | 点大小；着色方式；背景（纯黑/深蓝）；坐标轴；轨迹；透视投影；点云密度；恢复默认。 |
| **全屏** | 隐藏顶栏与概览、画布铺满；再次点 `退出全屏` 或按系统返回先退出全屏。 |

**手势**

- **单指拖动**：旋转视角。在第一人称下会退出跟随、进入自由 Orbit（保持当前朝向），此时出现 **`回到第一人称`** 按钮；在自由 Orbit 下围绕旋转中心旋转。
- **双指捏合**：缩放（第一人称 0.5×–12×；自由 Orbit 同样支持双指缩放与平移）。
- **双击画布**：在自由 Orbit 下选择新的旋转中心（第一人称下不响应双击选支点）。
- **轻点画布**：开启 Focus 模式后选择 Focus 中心（此时不会触发其他画布点按行为）。
- 第一人称下点击 **`回到第一人称`**：实时/回放回到设备当前位置跟随；回看新图回到世界原点第一人称。

**着色方式（默认 `距离着色`）**

- **`距离着色`**：按 **真实相机位置** 到点的三维距离连续渐变——近 **亮黄** → 青 → 中距 **饱和蓝** → 远 **浅蓝**；动态 P10/P90 距离锚点 + 平滑，移动相机时颜色平滑过渡，旋转相机不改变距离关系；不隐藏远点、不透明、不灰化。
- **`高度着色`**：按高度着色（原义保留）。
- **`单色`**：单一颜色显示（原义保留）。

**Focus 模式（默认半径 1.2 m）**

1. 点左下 `聚焦` 开启；
2. 轻点画布选择关注点 → 以该点为球心、**1.2 m 真实三维半径**内的点用**亮青**高亮；球外保留原有距离/高度/单色色相，仅降低视觉权重（仍可见、不灰化）；
3. 状态条显示 `聚焦中 · 1.2m · 已选中 N 点 · 轻点画布重新选择`；
4. `清除` 清除高亮但保留 Focus 模式；`退出` 关闭 Focus；再次轻点画布可重新选择；
5. Focus 只改颜色与权重，**不删点、不筛点、不影响选区数据**；可与距离/高度/单色任意组合。

**第一人称与视角**

- **新录制的地图（带重力/姿态轨迹）**：
  - 打开即 **世界原点 (0,0,0) 第一人称**，朝向取轨迹最新有效姿态（设备正前方、重力水平化），垂直 FOV **65°**（20:9 屏幕水平约 109.5°）；不再停在末位姿、不是俯视 Orbit；
  - 实时建图/回放时是 **设备跟随第一人称**：相机位置 = 当前设备实际位置，姿态 = 当前设备姿态；
  - 单指拖动进入自由 Orbit，`回到第一人称` 返回；`适配` 回锚点与默认缩放。
- **旧地图 / 无姿态数据**：不伪造姿态，保持自由 Orbit 全局视图（没有 `回到第一人称`）。
- **透视投影**：第一人称默认 `透视`；可在 `显示` 中切 `正交`（同 FOV 参考取景，避免突变）；自由 Orbit 保留原默认 `正交`，也可切透视；两种模式分别记住开关。
- **点云密度**：`稀疏 0.40m / 标准 0.25m / 密集 0.15m / 超密 0.08m`（默认超密）。体素密度只影响**显示**，不影响保存/原始点数；拖动等手势时临时 LOD（约 2.5 万点）保证流畅，松手恢复。

### 6. 设置

- **注册码**：查看状态、脱敏注册码、激活时间/有效期；`注销注册码`（确认后回到激活页）。
- **关于**：应用名、版本/Build、存储目录。
- 首次启动的激活页也可粘贴注册码（自动补全连字符并大写）。

---

## 四、文件输出与位置

| 文件 | 内容 |
| --- | --- |
| `L_<开始时间 yyyyMMdd_HHmmss>_H.pcd` | 实时建图/回放保存的**完整已注册点云**，二进制 PCD（`x y z intensity`），点数不受显示密度/预算影响。 |
| `L_<开始时间>_H.zz` | 保存录包：原始雷达/IMU 的 classic PCAP 录包（可 `回放测试`）。 |
| `L_<开始时间>_H_trajectory.csv` | 轨迹/姿态侧车（与 PCD **同目录**，由程序自动写出/复制；15 列，含位置、四元数、重力），用于回看时恢复朝向、第一人称与重力参考。 |

- PCD、录包与轨迹侧车输出目录：`/storage/emulated/0/Android/data/com.pointrail.flutter/files/ZZ`（不同设备可能显示为 `Android/data/com.pointrail.flutter/files/ZZ` 或等价路径）。
- 轨迹侧车随地图一起用于回看；旧版 12 列轨迹（无重力）仍可回看，走自由 Orbit。缺少侧车时只显示自由 Orbit，不伪造姿态。
- `分享` 主要针对单个 PCD/录包文件本身；如需保留第一人称回看能力，请同时保留同名的 `_trajectory.csv`。
- 导出文件：在 **文件** 或 **地图** 卡片的 `分享` 中通过系统分享/保存到其他应用。

---

## 五、算法与工程改进

本项目在 **PointTrail 原生 C++ 紧耦合激光-惯性 SLAM 核心** 上持续做实时化、一致性与可视化算法改进；以下是本版的改进内容与效果。

### 1. 实时紧耦合建图链路（采集 → 算法 → 完整点云）

- **外部数据注入模式**：原生算法不启动雷达网络栈、不抢占雷达 UDP 端口；由采集层接收 Mid-360 数据后，经**本地回环**注入原生管线。采集、算法、查看三层解耦，同一套算法同时服务实时建图、录包回放和离线回放。
- **抖动与乱序处理**：采集侧独立 Isolate + 2 MB socket 缓冲、有界队列、点云/IMU 起始对齐（≤2 s）、**80 ms 小顶堆重排**、排空/背压保护；原生侧包解码、格式/CRC/类型校验、**20 ms / 256 包重排**、0.1 s 帧组装。启动顺序为「先算法绑回环 → 再采集」；停止顺序为「停采集并排空 → 250 ms 沉降 → 停算法并保存最终 PCD」。
- **失败保护**：无有效点云时不生成空 PCD；采集中途失败尽量保存已注册的部分点云并明确提示；录包失败不留下不完整 `.zz`；回放结束自动落盘。
- **效果**：真实录包回放 0.75× 得到 **283,889 点 / 731 有效匹配 / 77.9 ms 单帧耗时 / 00:33**；轨迹 **227 行中 207 tracked（91.2%）**。

### 2. 重力/姿态一致性与第一人称观测

- **统一世界系观测**：原生核心统一输出 `gravityWorld`（向下加速度，m/s²，与位置/点云同一世界系）、`gravityValid` 与 body→world 姿态四元数；**不假设 z-up**，各估计核心的重力/姿态统一到同一接口与 15 列轨迹侧车；旧 12 列轨迹缺重力时安全回退到自由 Orbit，不伪造姿态。
- **第一人称投影**：`up = −normalize(gravity)`；`forward = 水平化(R(q)·设备前向)`；`right = forward × up`。垂直 **FOV 65°** 的透视投影，focal = `(视口高度/2)/tan(vFOV/2) × (缩放/3)`，near 0.08 m / far 300 m；双指缩放 0.5×–12×。原点初始第一人称（Post）相机固定在世界原点，仅朝向随最新姿态更新；实时/回放（Live）相机位置跟设备实际位置。可选正交第一人称以 5 m 参考深度保持同取景（像素/米 = focal/5）。
- **效果**：真实 279,110 点地图打开即原点第一人称；live 跟随设备实际移动；轨迹 207/207 tracked 行带有效重力，可稳定用于朝向与显示。

### 3. 实时增量预览与点云完整性

- **10 Hz 增量预览**：用增量预览流替代早期 1.5 s 的全量 PCD 快照；预览缓冲复用、显示点列表原地 `addAll`（不整表复制）、Chunk 局部追加、相机/旋转中心不被重置；默认距离着色 **冻结锚点**，只为新增显示索引写颜色（旧点逐位不变）；颜色缓冲几何扩容；live 追加期间不重建全量颜色表/全量 `_activePoints`，一次 notify；真实 279k 8k/tick 基准 avg 11.5 ms（P1-6 基线 37.2 ms），合成 1M avg 11.6 ms（基线 114.5 ms）（JIT/headless，非 FPS；见 Phase 1 证据）。
- **完整性与显示隔离**：所有源点保留，体素密度（稀疏/标准/密集/超密）只决定**显示点集**；不设点数上限、不淘汰旧点；最终 PCD 始终保存全部已注册点（实测 283,889 点）；实时轨迹/完整轨迹可开关；第一人称投影仅做标准 near/far/视口裁剪，数据、显示集、base 点列表与全 display 颜色缓冲保持完整；**Chunk/AABB 剔除只减少"提交/绘制"的点，不删数据或显示点**。`原始/显示/提交/可见 Chunk 点/点级可见` 指标分开统计（定义见 Phase 1 证据 §3），不再使用含糊的"渲染点数"。
- **自由选区不影响数据**：闭合多边形只筛选当前显示集（开始选区/退出选区/清除选区），不改原始 PCD、不写入文件；Focus 与选区互相独立。
- **效果**：实时画面持续出图、回看地图点数完整；超密显示 279,110 原始 → 111,841 显示，最终保存仍为全量点云。

### 4. 距离着色与 Focus 的显示算法

- **真实相机距离 + 动态范围**：`C` 取实际相机世界位置（原点第一人称 = (0,0,0)；设备跟随 = 设备位置；自由 Orbit = 真实 eye，而非旋转中心 pivot）；锚点只从 **完整 display 集**采样（≤4096 步长，与可见 Chunk/选区/手势 LOD 无关）取 **P10/P90**，EMA（0.22）；首帧/重进模式/数据/密度/颜色模式切换时快照；跨度不足或靠近时自动保底，避免退化。**锚点一致性（Phase 1）**：live 追加默认冻结锚点、新点用当前有效锚点着色；相机位置 C 改变 → 显式全局失效 + 一次全 display 重着色（不只更新新增/可见点）；第一人称原地旋转、Chunk 可见性/视口变化、选区、手势 LOD 不改锚点/颜色；自由 Orbit 旋转会移动真实 eye C，按相机位置变化处理；Focus 只重着色不改锚点。
- **连续 5 段渐变**：`#FFE600`（近亮黄）→ `#4AEBFF`（亮青桥接）→ `#1E6BFF`（中距饱和蓝）→ `#66B0FF` → `#AFD6FF`（远浅蓝）；RGB 连续插值、alpha 恒 0xFF、无硬分界/灰段；远点变浅但仍清晰可辨，不白/不透明。
- **CPU 缓冲复用**：距离色不构造逐点 `Point3D` 色表，统一写入复用 `Int32List`（全 display 索引，几何扩容）；`ChunkedPointCloud3D`/`DynamicPointCloud3D` 复用 painter 的顶点/颜色/z typed buffer；**仍单次 `drawVertices`**，不按 Chunk 多次 draw；颜色/投影只在相机、姿态、Focus、数据或增量新点变化时计算，不在每帧 paint 里重算。
- **Focus 1.2 m**：三维世界距离球（默认 1.2 m，可配 0.1–10 m）；球内直接**亮青 `#45F2FF`** 高亮；球外保留底层色相，仅亮度 ×0.42、饱和度 ×0.92；不删点、不筛点、不改选区、不计入提交/可见点数；Focus 计数始终对完整 display 集（live 追加增量更新）；支持重选、清除、退出。
- **效果**：真实 279k 图（111,841 显示点）原点距离分布 P10/P50/P90 = 2.57/6.84/15.81 m，截图可见黄→青→蓝→浅蓝连续渐变；Focus 1.2 m 选中 1735 点（live 516 点），亮青簇与外围距离色相同时清晰；Phase 1 的 JIT/headless 基准、校准与限制见 [docs/evidence/phase1/README.md](docs/evidence/phase1/README.md)。

### 5. Phase 1 渲染调度 / 分块 / 增量一致性（P1-1…P1-9）

- **Chunk 剔除**：`ChunkManager` 固定 2 m 空间网格（P1-8 校准默认；real 583 chunks avg 191.8/P95 811/max 2,738；synth 1M 1,048 chunks avg 486.2/P95 969/max 1,448）；`ViewerFrustum` + `VisibilityManager` 做保守 AABB/frustum 剔除（Orbit 正交无 near、Orbit 透视跨 w=0 保留、第一人称 6 平面 near/far）；第一人称+live AABB 点剔除均值 real 57.2% / synth 78.2%；Orbit 全局取景按设计 ~0%。
- **渲染调度与单次绘制**：`PointCloudRenderScheduler` 产出复用 plan（可见 chunks、`visibleChunkPointCount`、`submittedPointCount`、手势 stride、选区 mask）；`ChunkedPointCloud3D` 只遍历可见 chunk∩选区∩stride 的索引，写现有 typed buffer；painter 单次 `drawVertices`、typed buffer 复用保持不变；全可见时与旧 `DynamicPointCloud3D` 顶点/颜色逐字节一致。
- **指标语义**：`visibleChunkPointCount`（AABB 层）、`submittedPointCount`（图元提交：可见 chunk∩选区∩手势 LOD，不含 overlay）、`visiblePointCount`（最近一次 chunked paint 中通过点级 `isVectorVisible` 的云点数，**不代表屏幕可辨认像素数**）、`displayPointCount`、`sourcePointCount`、`selectedCount`、Focus 计数严格分开；`renderedPointCount/renderedPoints` 已移除，UI 改称 **提交点数**。（Phase 2 / P2-2 起 `submittedPointCount` 再受 25k render-only 预算限制；P2-3 起 live 颜色按 200ms 节拍合并；见 §6。）
- **正确性优先**：零 false-negative 剔除测试（真实 painter 作 oracle）；数据/显示/base/颜色缓冲完整；选区和 Focus 对全 display 解耦；live 旧色不变、相机 C 变化才全量刷新；`_activePoints`/选区/手势旧语义保留；回退路径在无 chunks/零视口时走旧全量图元且 `visiblePointCount=null`。
- **性能（JIT/headless，非设备 FPS）**：plan 更新 real avg 0.012 ms / synth 0.026 ms（目标 ≤2/≤5 ms）；live 8k/tick real avg 37.18→11.48 ms、synth 114.47→11.60 ms（P1-6→P1-7；3.24×/9.87×）；无 chunks 重建/无全量颜色刷新/无锚点更新；详见 [docs/evidence/phase1/p1-8.md](docs/evidence/phase1/p1-8.md) 与 [Phase 1 总证据](docs/evidence/phase1/README.md)。5M+ 未测。

### 6. Phase 2 — 实时建模动态显示专项（P2-0…P2-6）

> 用户 19:17 指示：停止真机测试，重点从独立 PCD 查看器转向**实时建模过程中的动态显示（live mapping display）**，先推 GitHub 再继续。P2-2 起只用自动化测试 + headless live/pick 基准验证，未再跑手机；手机数据仅 P2-0/P2-1 基线。总证据：[docs/evidence/phase2/README.md](docs/evidence/phase2/README.md)。

- **P2-0 手机 Profile 基线**（vivo V2301A，Android 16，1200×540 视口，120Hz mode；opt-in `PT_PERF_PROBE`）：真实 279k load 215ms、Orbit 拖动 build p50 15.75/p95 53.42ms、`colors_refresh` 110 次×11ms（100 次全量）、paint max 56ms；Focus tap 55ms（pick 41ms）；selection 18ms；超密切换 172ms；合成 1M load 958ms、full paint 349ms/3.06M vertices、Orbit build p90 497ms、颜色 29 次×30–60ms。**plan 更新 0.05–0.11ms 不是瓶颈；瓶颈是 Orbit 每帧全量颜色、全量恢复 paint、live pose 全量拷贝/颜色、picking、live raw 分配。**
- **P2-1 交互颜色延迟**（`b804612`）：Orbit 拖动中冻结锚点/旧颜色缓冲，显式 `debugColorsGloballyInvalid`；手势结束 180ms 后一次 EMA 锚点 + 全 display pass。手机 A/B：real 全量颜色 100→4（4 个 adb swipe=4 手势），Frame total avg 42.93→23.35ms；synth 17→4、total 227.52→103.84ms。
- **P2-2 Render-only 点预算/LOD**（`2ca8fbd`）：统一 25k 预算（`kViewerStaticRenderPointLimit`/`kViewerInteractionPointLimit`，`--dart-define` 可调）覆盖静止 + 交互 + live follow；`submittedStride=ceil(candidates/budget)`；UI `画质降采样` / `交互降采样` / `已筛选 · 画质降采样`。**只减少提交/顶点**：source/display/base/全 display 颜色缓冲/picking/选区/Focus/锚点完全不变；单次 draw/typed buffer 保留。indexed quads 已证伪（`Vertices.raw` 索引 Uint16 最大 65,536，不能单 draw 覆盖 67 万/306 万顶点），未实施。Headless live：synth paint avg 127.14→21.21ms、submitted 206–235k→~24k；real 前两 tick 33.6k→16.8k。
- **P2-3 Live 动态显示管线**（`4012655`）：device-follow C 移动按 **200ms 节拍**合并锚点/full 颜色（`kViewerLiveColorRefreshIntervalMs`，`PT_LIVE_COLOR_INTERVAL_MS` 可调）；延迟中显式 invalid/pending、旧缓冲保持；延迟期 append 只写新索引（冻结锚点+当前 C），旧索引逐位不变；timer/同 C settle 一次 full display pass；同 C EMA 沉降也合并 full pass。`updateDevicePose` chunk 路径跳过 `_activePoints` 全拷贝/Focus 全量 recount；`_previewOnce` 同 tick 多块 preview 合并一次 append；trajectory CSV stat 未变则跳过；15 列 pose 直接走 `updateDevicePose`；append 热循环 Float32List 直读/无 per-point 闭包/内联色算。Headless live：synth tick avg 231.38→45.80ms、pose 86.97→10.37ms、fullColorΔ 8→2；real tick avg 41.87→28.08ms、pose 21.66→5.31ms、fullColorΔ 8→2。
- **P2-4 拾取/选区加速**（`69901c4`）：零分配投影（scratch Vector3 + 缓存 pose/near/far/半视口）+ 原始 double even-odd 多边形；与旧实现 oracle 逐位一致。Headless 同进程 A/B：real pick 6.188→2.040ms（3.03×）、selection 5.333→2.259ms（2.36×）；synth 1M pick 15.943→7.530ms（2.12×）、selection 31.076→25.715ms（1.21×，179k 选中）。
- **P2-5 Live 源点紧凑 typed 存储**（`d819195`）：live raw 不再每点分配 `Point3D+Vector3`，改用 growable `Float32List`（snapshot 源仍 `_sourcePoints`；密度切换按注册顺序合并重采样，逐点 parity 测试）；NaN/Inf 仍跳过、不淘汰点。Headless：synth append 16.73→11.93ms；RSS real 230→209MB、synth 494→401MB；real append 10.52ms 持平（不称改善）；synth tick avg 噪声内不称改善。
- **P2-6 最终验证**：`flutter test --no-pub` **391 项全过**；`flutter analyze --no-pub` clean；`dart format --output=none --set-exit-if-changed lib test tool/phase1_bench tool/phase2_bench` **108 files 0 changed**；证据 `docs/evidence/phase2/`。已推 GitHub `main` + `feature/live-capture-fusion`（P2-1 后及最终收尾）。**未采真机 FPS/FrameTiming 新数据；5M+ 未测；未进入下一阶段。**

### 6.1 Phase 2.7 — 实时显示稳定性（用户反馈“点云一直跳动的出现”：P0→P1→P2；P3 待定）+ v0.27–v0.46 显示界面整理 / 快速出 PCD / 选点测量 / 事后查看分离 / 均匀稀疏 / 紧凑测量 HUD / 细化选区 / 漫游视野与灵敏度 / G1 几何·面积·体积·截面 / 主屏+俯侧小屏选点/特征候选 / picking 数据层 / 深度分层与局部聚类 / Auto Surface Snap 自动推荐+表面切换 / 表面锁定状态机（AUTO·LOCKED·SWITCH） / 锁定表面局部平面几何吸附+原始点回退 / 新旧选点统一集成+状态一致性+大点云性能

- **P0 诊断**（`faebcdc`）：`live_stability_bench.dart` 比较连续 tick 的实际提交集（可见前沿追加 8k raw/tick + follow 移动 +0.5m/tick；`combined` vs `pose_only`）。基线 **仍为候选的旧提交留存仅 real 0.644 / synth 0.314**（pose_only 0.837 / 0.337）→ 证明主因是移动相机下全局 ordinal stride 重排 + 硬 chunk 剔除，append 叠加（新点仅 50%/10% 立刻显示），不是单纯点太多/帧率。证据：[p2-7-p0](docs/evidence/phase2/p2-7-p0/README.md)。
- **P1 稳定世界单元选点**：chunk 内按稳定 hash `samplingOrder` 取前缀（`displayIndices` 到达顺序保留，全可见 fast path 与 Phase 1 逐字节一致）；scheduler 输出显式 `submittedDisplayIndices`；**sticky 每 chunk 配额** + base 1 + **frontier 份额 10%**（`PT_LIVE_FRONTIER_PERMILLE` 可调）+ 有效 stride（`ceil(candidates/submitted)`，不再整数 stride 悬崖）；超预算先裁 held、再裁非 frontier 最大配额/ frontier 尾部；live-follow **culling hold 3 帧**（约 300ms；静态 hold=0 保持 Phase 1 精确剔除）。结果（同一 bench）：**候选旧点留存 real combined 0.644→0.956、pose_only 0.837→1.000；synth combined 0.314→0.941、pose_only 0.337→1.000**；旧点掉 real 71,222→18,159 / synth 129,319→15,114；Jaccard real .403→.786 / synth .252→.861；新点立刻显示 50→61% / 10→42%（其余保留、渐进出现）。预算连续填满 25k。证据：[p2-7-p1](docs/evidence/phase2/p2-7-p1/README.md)。
- **P2 live 视觉平滑**（仅 `_livePreview`；静态浏览无变化）：alpha 探针确认 `drawVertices(BlendMode.dst)` 逐顶点 alpha 生效；新点**首次显示**淡入 220ms；被移出提交集的旧点 180ms **淡出 overlay**（同一次单次 draw，≤4096，显式 `transitionPointCount`，不占 25k 预算、不计 visible/选区/Focus）；距离颜色在全量 pass 间 prev→current **180ms 整数权重插值**（base 仍是新色，t=0 显示旧色保持连续）；**防抖 settle repaint**（240ms；只要数据 tick 仍在 ~10Hz 到达就不追加帧率，仅暂停后补一次收尾）。测试新增 3 项；全量 **400 pass**；analyze clean；format 112 files 0 changed。证据：[p2-7-p2](docs/evidence/phase2/p2-7-p2/README.md)。
- **成本（headless，非设备 FPS）**：P1 稳定化 real tick avg 22.50→26.68ms / synth 47.83→47.97ms；P1+P2 最终 real **32.82ms**、synth **51.84ms**（paint real 16.14 / synth 24.75ms；P1 11.03 / 19.81）→ P2 约 +5ms synth paint 换平滑；没有持续额外绘制帧率（settle 防抖）；相比 P2-1 基线仍显著低（41.87 / 231.38）。
- **限制/待定**：未在手机重测（用户要求；需用户真机体感验收）；P2.7 是 headless JIT，噪声大；淡出 overlay 为显式 transition（active submitted 仍 ≤25k）；frontier 10% 是“旧云稳定 vs 新点即时”的取舍；**P3 相机 pose 插值/移动时更高重绘率未做**（视用户体感与性能评估再决定）；5M+ 未测。
- **v0.29 快速出 PCD（本次，按用户 22:14 需求，已确认方案 A）**：文件页录包（`.zz` / `.pcap`）新增 **「快速出 PCD」**（三点菜单 + 信息弹层，⚡；点云无此操作）。后台走**同一套 SLAM**、回放速度使用 **安全档 2×**（`MappingTaskController.fastReplaySpeed`；**v0.29-fix：8× 经用户真机反馈产生保存后 PCD 离散错误点，已禁用**，并增加停止前尾部排空 ≈300ms），快模式只保留 100ms status 轮询：**不启动 UI tick / preview / snapshot / 轨迹轮询、不加载 live viewer**；AppShell 用独立 `_FastPcdScreen` 进度屏**整壳替代** tabs/建图页/HUD/点云画布，不出现任何建模过程；回放结束自动停止保存 PCD → **直接打开 `PcdViewerPage`** 结果；返回后回文件页（新 PCD 在点云列表）。支持取消（停止保存当前部分、不自动打开、回文件页）与失败重试/返回文件；普通实时建图/保存录包/回放测试及用户回放速度不受影响。测试 +6（controller 2、文件入口 1、AppShell flow 3）→ **393 tests all pass**、analyze clean、format 111 files 0 changed；证据：[p2-10-fast-pcd](docs/evidence/phase2/p2-10-fast-pcd/README.md)。限制：8× 未真机/真实 PCAP 验证，若掉点可降速/自适应；取消会按原停止语义保留部分 PCD。
- **v0.29-fix 快速出 PCD 离散点修复（用户 23:22 真机反馈）**：快速出 PCD 保存的 PCD 整体正确但夹少量离散错误点（只在重新打开保存 PCD 看到；仅 8× 快速模式出现）。根因：8× ≈ **23.6MB/s、≈18,260 包/s**（实测 TestData 379.5s/1.13GB 录包 2.95MB/s、2,282 包/s），远超实时回放链路安全容量 → 雷达 loopback/UDP/Dart 重排转发/native ingest 丢包或点云-IMU 错配；且 `replay.finished` 仅代表发送完毕，旧逻辑立即停止会截断/错配尾部积压。修复：**`fastReplaySpeed` 8→2×**（回到原回放 UI 最高档；仍跳过 preview/snapshot/UI tick/live viewer，保留进度屏与直达结果）＋**停止前排空**（继续 100ms 轮询，等原生 `totalPoints/processed` 连续 2 次不变且至少 3 次轮询≈300ms，或 5s 上限，再 `finishActiveTask`；避免尾包错配）。新增 controller 排空断言；更新 fast 测试期望；全量 **405 tests all pass**、analyze clean、format 116 files；证据：[p2-12-fast-replay-outlier-fix](docs/evidence/phase2/p2-12-fast-replay-outlier-fix/README.md)。**未真机复测**：请用同一录包再跑「快速出 PCD」确认离散点消失；若 2× 仍有问题，下一步做丢包检测/自动降速或退回 1×。普通实时建图/普通回放/测量/选点不受影响。
- **v0.59 漫游自由旋转无角度上限**：移除 `freeFlyLookBy` 的俯仰 `±85°` 限制；姿态从受球面奇点影响的 yaw/pitch 数值改为权威 `forward/up` 方向向量。每次拖动分别绕世界 up 旋转 yaw（可无限累积）、绕局部 right 旋转 pitch（可越过 ±90°/180° 进入倒置姿态），再用 Rodrigues 公式更新并正交归一化；进入漫游时保存 `_flyEntryForward/_flyEntryUp`，复位仍精确恢复进入姿态。`freeFlyYawDegrees/freeFlyPitchDegrees` 仍由 forward 反算供诊断/旧选点夹具使用。新增漫游回归：从 entry 俯仰 200°、断言 forward.y/up.y 与 Rodrigues 期望一致，再反向 -200° 回到 entry。全量 **665 pass**、picking **116**、measure **29**、controller **34**、chunk manager **14**、scheduler **14**、page **28**，analyze clean、format 157、本地 debug APK 构建成功。**未真机**；证据 [p2-40-free-fly-rotation](docs/evidence/phase2/p2-40-free-fly-rotation/README.md)。
- **v0.58 密度上限均匀抽稀＋稀疏块完整保留＋截面按钮改记录**：① 修正 v0.57 仍有局部缺失的根因——调度器虽按空间顺序取前缀，但剩余预算仍按原始候选点数比例分配，密集块与稀疏块继续保留原始密度差。Post 层级路径改为**统一密度上限水填充**：在当前可见 chunk 上二分找最大上限 `T` 使 `Σmin(count_i,T)≤预算`；`count_i≤T` 的稀疏块全部保留，`count_i>T` 的密集块降到同一上限，取整剩余的少量点数逐块 +1 给密集块（差 ≤1）；块内仍取 v0.57 的空间层级前缀，因此抽稀均匀。候选不超预算仍全量提交；live mapping 保持旧哈希/比例配额；完整模式、数据与量测全量不变。新增稀疏 3 点 + 两个密集 100 点、预算 53 → 稀疏 3 点全保留且两个密集块各 25 点的调度器回归。② 截面预览已实时得到结果，右下角 FAB 由「计算」改为「记录」（bookmark_add 图标，语义「记录截面结果」），点击直接保存当前 `_sectionPreview`，不再重扫/重算；体积仍显示「计算」。已断言截面显示「记录」、切到体积显示「计算」。全量 **665 pass**、picking **116**、`pcd_measure_test.dart` **29**、controller **34**、chunk manager **14**、scheduler **14**、page **28**，analyze clean、format 157、本地 debug APK 构建成功。**未真机、未提交/未推送 GitHub**；证据 [p2-39-density-cap-section-record](docs/evidence/phase2/p2-39-density-cap-section-record/README.md)。
- **v0.57 非完整显示不再缺块＋先选工具再显示操作＋锁定/精度最左**：① 修复事后非完整显示的局部缺块：层级采样在每个层内按位反转顺序扫描，并对八分体采用互补角顺序，部分层前缀在粗八分体与三个轴上下半区之间轮转；调度器在 post 层级模式下为每个可见非空 chunk 预留 **9 点**覆盖基数（根+八个八分体），再按比例加密。默认「流畅」上限恢复 **300,000**（v0.56 曾降到 150k，现由均匀稀疏而非降低预算控制密度；`PT_PROGRESSIVE_SMOOTH_LIMIT` 可调），完整模式仍全量；数据/量测/picking/Focus 始终全量。② 锁定/解锁与精度移到最左侧竖栏（雷达下方、x≈10），精度仅 AUTO 显示，切换工具/吸附也在该栏；中央状态列限宽，旋转中心仍在状态列与右上角之间，非选点工具隐藏雷达。③ 测量流程改为：点「测量」先显示长度/角度/面积/体积/截面五个工具选择，未选前不显示 overlay、FAB、锁定/精度、窗口、选区等；选中后只显示该工具操作；「切换工具」可重开选择器，未选关闭退出测量，已选关闭返回原工具并保留草稿。④ 截面参数拆为左下“轴/厚度/移动”与“位置/点数/±”两张独立卡片，计算在右下 FAB；体积拆为“方法/范围/基准”与“网格/顶部/三点基准”两张卡片，三点选点阶段自动右移避开左侧工具栏；悬浮窗只保留环绕/漫游、结果、撤销/清空/退出与记录。新增/更新回归：分块层级空间顺序（14）、调度器每块覆盖基数（13）、测量页先选工具/截面分散控件/无遮挡及旧流程适配（29）；全量 **664 pass**、picking **116**、controller **34**、page **28**、analyze clean、format 157、本地 debug APK 构建成功。**未真机、未提交/未推送 GitHub**；证据 [p2-38-hud-tool-flow-uniform-sparse](docs/evidence/phase2/p2-38-hud-tool-flow-uniform-sparse/README.md)。
- **v0.56 雷达随准星＋HUD 重新布局＋可移动截面框＋事后 PCD 均匀稀疏**：① 雷达改用 `SurfaceSnapState.poolCandidates`（当前准星候选池，合并活动锚点），并在测量选点时按 90ms 节流监听相机变化，使拖动手势过程中点阵也跟随准星，不再停留在锁定时的静态表面快照。② 测量 HUD 中央状态列限制宽度；锁定/解锁按钮移到雷达右缘与中央列之间的中点，旋转中心工具移到中央列与右上角控件之间的中点（窄屏自动用图标按钮）。③ 截面增加全显示点云范围的可视矩形框；`measure-section-move` 进入后，全屏手势层支持沿截面轴方向拖动、或点击点云定位，实时移动 X/Y/Z 截面位置并按新位置计算面积，原 +/-/厚度/凸包面积保留。④ 事后 PCD 查看器改为每 2m chunk 的八叉树层级采样顺序，chunk 配额前缀先铺满粗尺度再逐级加密；静态和动画帧都按空间均匀稀疏；默认「流畅」上限由 300k 降到 **150k** 点，完整模式仍可全量。新增 4 项回归（雷达跟随、HUD 几何、截面移动+计算、层级采样/默认分布）；全量 **658 pass**、picking **116**、`pcd_measure_test.dart` **27**、controller **34**、chunk manager **11**、scheduler **12**、page **28**，analyze clean、format 157、本地 debug APK 构建成功。**未真机、未提交/未推送 GitHub**；证据 [p2-37-radar-hud-section-uniform](docs/evidence/phase2/p2-37-radar-hud-section-uniform/README.md)。
- **v0.55 准星射线修正＋点选旋转中心**：修复自由环绕平移后选点射线仍指向旧旋转中心/坐标轴原点的问题。`PointCloudViewerController.cameraRayThroughScreen` 通过当前实际投影矩阵求逆（含平移/透视），把屏幕中心反投影成真实准星射线；`SurfaceSnapService` 的选点、锁定邻域、分组深度轴和微小运动缓存统一使用该射线。新增点选旋转中心模式：地图工具 `viewer-pick-pivot` 与测量 HUD `measure-pick-pivot` 进入后，下一次点击画布会消费该手势并选取最近的显示点作为旋转中心；第一人称/飞行和选区绘制中不开放，原双击设中心/归零仍保留。新增 4 项回归（正交+透视平移准星射线、锁定区域平移后选点、单击设中心、测量 HUD 入口）；全量 **654 pass**、picking **116**、`pcd_measure_test.dart` **25**、controller **33**、widget **10**，analyze clean、format 157、本地 debug APK 构建成功。**未真机、未提交/未推送 GitHub**；证据 [p2-36-crosshair-ray-pivot-pick](docs/evidence/phase2/p2-36-crosshair-ray-pivot-pick/README.md)。
- **v0.54 多平面切换＋锁定后局部真实点吸附＋实时建模慢启动渲染**：针对真机反馈修复三处。① 测量分组新增按法向拆分（`PlanarPatchSplitter`，仅测量路径启用）：墙面/地面在拐角相邻时也能形成 `表面 1/2`、`表面 2/2` 可切换候选；每组需 ≥12 点且占原簇 ≥12%，法向差 ≥18°，平行层不拆，避免小凸起/薄层误拆。锁定拟合还会按当前手动选中的表面做参考平面过滤，保证手动选的较小墙面不会被更大的邻面抢占。② 锁定后选点不再只看 16px 候选池：围绕“当前射线与锁定平面的交点”查询局部完整显示点（半径至少 2×区域格，并按区域格放宽世界近距门），仍严格按连通区域成员过滤并吸附真实点；候选池为空时也能选到区域远端成员。③ 实时建模启用慢启动提交预算：起始 1200 点，smoothstep 逐步增长到 25k 稳态，默认 6 秒、100ms tick；只限制渲染提交，source/display/测量/颜色仍全量，新提交点沿用 220ms 淡入；`MappingTaskController` 开启，静态事后查看不受影响。新增/更新 10 项回归；全量 **650 pass**、picking **115**、`pcd_measure_test.dart` **24**、controller **32**，analyze clean、format 157、本地 debug APK 构建成功。**未真机、未提交/未推送 GitHub**；证据 [p2-35-plane-switch-picking-live-ramp](docs/evidence/phase2/p2-35-plane-switch-picking-live-ramp/README.md)。
- **v0.53 连通平面区域约束拟合＋区域重拟合＋连续平面网格**：在稳健拟合之后，从锁定种子出发、在所选精度带宽内按 `max(显示体素, 分组点距)×1.25` 的二维占用格做 8 邻域连通生长，只保留种子连通分量；再用连通成员迭代重拟合平面，保存成员遮罩、成员数/格数、面积估计、RMS 等统计。锁定后查看器只高亮该连通区域（其他点降亮度），并把区域成员的占用格生成 `Mesh3D` 连续平面覆盖层（仅占用格、不填凸包/大孔洞；≤6000 格、正反双面≤24000 三角；格长自适应粗化）。选点只接受该区域成员；HUD 增加“连续区域 N点/M格；显示点集变化时旧锁失效”。新增 6 项纯算法测试 + 1 项查看器网格/双面/失效测试，更新 service/widget 断言；全量 **640 pass**、picking 109、analyze clean、本地 debug APK 构建成功。**本轮未做 1 GB 手机实时性能优化、逐面深度排序/严格遮挡、任意曲面重建；未真机，未提交/未推送 GitHub**；证据 [p2-34-connected-planar-region](docs/evidence/phase2/p2-34-connected-planar-region/README.md)。
- **v0.52 先选平面再选点＋平面隔离＋移除俯视/侧视辅助视图**：按用户要求把流程拆成两阶段。AUTO 阶段长度/角度/面积工具不再允许直接选点（按钮禁用/拦截并提示“先锁定选定平面，再在平面内选点”），主画面不画吸附圈；“锁定/切换”只拟合与保存平面约束，不再要求当前射线命中平面或先通过几何吸附。锁定后查看器按所选精度带宽（高±3cm/中±5cm/低±8cm）高亮该平面带内全部 display 点、其余点降亮度保留（Focus 同款调制；解锁/重载/密度切换清除）；选点阶段取当前准星候选池，过滤锁定平面带后选择**离射线最近的真实点**（新 `planeMemberSnap`/`rawPoint`，世界近距门 max(.15m, spacing×2.5)），不再做平面投影或旧 raw 回退；找不到则提示“准星附近没有选定平面上的点”。删除测量页俯/侧小视图组件与接线（`pcd_pick_aux_views.dart` 删除）。体积高度场三点基准保留原直接选点。新增 2 项回归；全量 **633 pass**、picking 109、analyze clean、format 152、debug APK 构建成功。**未真机、用户自行测试，本轮未提交/未推送 GitHub**；证据 [p2-33-plane-first-two-stage](docs/evidence/phase2/p2-33-plane-first-two-stage/README.md)。
- **v0.51 测量 HUD 强制精度按钮（高/中/低）**：用户要求提供切换精度的按钮，并确认采用“强制精度”方案。测量 HUD 锁定按钮右侧新增 `精度：高/中/低` pill（key `measure-fit-precision`，默认高），点击按 高→中→低→高 循环；仅在 AUTO 表面模式显示，锁定/切换时隐藏（解锁后可换档）。强制按所选档完整运行 RANSAC/PCA（3cm/60%/RMS3、5cm/55%/RMS4、8cm/55%/RMS5），不自动升/降档：7cm 厚地面默认高档会锁定失败并显示该档诊断，手动切到低档后成功，HUD 标注 `拟合质量：低`。新增 `RobustPlaneFit.fitForQuality`；服务层自动最高档 `fitGraded` 保留，但页面默认设置 `forcedQuality=高`。强制档仍按档放宽锁定后的局部几何吸附残差门。新增 1 项强制档单测并更新 v0.50 widget 用例；全量 **631 pass**、picking 108、analyze clean、format 153、debug APK 构建成功。**未真机、用户自行测试，本轮未提交/未推送 GitHub**；证据 [p2-32-forced-fit-precision](docs/evidence/phase2/p2-32-forced-fit-precision/README.md)。
- **v0.50 平面拟合质量分级（高/中/低，测试用）**：用户要求先做分级以便自行测试地面锁定。`RobustPlaneFit.fitGraded()` 用最紧的 3 cm 核心定位平面，再按 ±3/5/8 cm 带宽、60%/55%/55% 内点比例、3/4/5 cm RMS 上限依次判定高/中/低；RANSAC/PCA 几何不因档位重拟合。锁定约束保存质量档与统计，HUD 持续显示“拟合质量：中（5cm内 66%，RMS 2.5 cm，…）”；成功后局部几何吸附的 RMS 上限按档取 max(3.5cm, 带宽)、最大点残差取 max(8.5cm, 带宽×1.5)，防止低档锁定立刻被旧 3.5 cm 门退回原始点。生产锁定/切换改用分级结果，失败信息列出各档比例/RMS。1 GB 地面近似统计：0.32 m 球高档累计通过 32.3%、中 69.8%、低 88.0%；0.50 m 半径为 16.8%/49.2%/71.1%。50/50 或 54/46 且相隔 16 cm 的双层、随机、共线仍在所有档位拒绝；旧 5/9 主导层目标按分级会以中档锁定，相关切换失败夹具改为 8/8。新增 6 项测试；全量 **630 pass**、picking 107、analyze clean、format 153、debug APK 构建成功（见 `build/app/outputs/flutter-apk/app-debug.apk`）。**未真机、用户自行测试，本轮未提交/未推送 GitHub**；证据 [p2-31-plane-fit-grading](docs/evidence/phase2/p2-31-plane-fit-grading/README.md)。
- **v0.49 稳健平面锁定（密集点云拟合修复）**：定位旧锁定路径把点集限制在 16 px / 512 候选、分组无平面法向约束、普通全量 PCA RMS ≤ .04 m 且局部最大残差被单点一票否决，导致密集/边缘数据仍拟合失败。新增 `RobustPlaneFit`（确定性 RANSAC 768 次、内点阈值 .03 m、内点比例 ≥60%、种子门 .12 m、内点 PCA 精修、覆盖格/面内展布门）；`localPickCandidatesAroundSource` 从完整 display 点集按 `.25–.50 m` 局部球重取点（仍尊重选区/密度，不使用渲染 LOD）；生产 `lockSurface`/切换改用 `tryFromSurfaceRobust`，锁定快照仅保存内点，原组 id 单列关联；旧 `tryFromSurface` 保留兼容底层测试。失败信息含具体原因/数值。新增稳健拟合 6 项 + 完整局部查询 1 项测试；局部小凸起不再导致原始点回退。全量 **624 pass**、picking 102、analyze clean、format 153、本地 debug APK 构建成功。**未真机复测，本轮未推送 GitHub**；证据 `p2-30-robust-plane-fit/`。
- **v0.48 PCD 漂浮远点修复（传感器域公共回波过滤）**：确认不是快速模式丢包或位姿跳变，而是原始 LiDAR 的远距离/孤立回波（同一 1.06 GB 录包原始 >40 m 209,320 点、>70 m 7,071 点、最远 99.99 m）被原样送入 SLAM 并写入 PCD；旧版非快速完整地图已有相同远点，当前快速结果与旧离线地图仅差 18 点。新增 `PointFilterConfig` / `filterScanPoints`，在所有引擎共用的 `SlamPipeline::submit(Scan)` 中、配准之前过滤：≤40 m 保持；40–70 m 需同帧 1 m 内至少 3 个其它支持点；>70 m 删除；保留点序/强度/时间偏移；原始 `.zz` 不改写，实时/普通回放/快速 PCD 共用，实时与事后查看器代码不改。新增遥测 `overRangePoints/unsupportedFarPoints/invalidInputPoints/filteredPoints` 与状态面板“回波过滤”。原生过滤回归 8/8、Flutter 全量 617 pass、analyze clean、Android native debug 双 ABI 构建通过；证据 `p2-29-range-filter/`。**未真机复测**；旧 PCD 需用原始录包重生成；阈值集中在 `PointFilterConfig`，暂未加 UI 设置。
- **v0.47 大 PCD 事后查看：渐进显示（方案一）**：审计旧策略=手势 25k → 松手 180ms 后一次性 3.74M 显示点单帧提交（约 2,240 万顶点/帧；历史基线 279k 点 38–56ms、1M 点 312–510ms → 3.74M 数百 ms~秒级），另 `_currentRenderPoints().toList()` 全量拷贝。实现：新增纯策略 `ProgressiveRevealRamp`（`lib/viewer/progressive_reveal.dart`）：松手从 25k 逐级 ×1.7（60ms 档）加密；默认「流畅」目标=min(display, **300,000**，`PT_PROGRESSIVE_SMOOTH_LIMIT` 可调），以 `FrameTiming.build+raster` 闭环反馈（软 24ms/硬 42ms；硬慢立即回退到最后快速档并停住，软慢连续 2 tick 回退），无样本先等 2 tick 防盲涨；用户可选「完整」=继续渐进到全部 display 点（慢帧 ×1.25 但不回退，最后仍可能卡）；重定目标/新手势/数据/密度/恢复默认全部清理/重置。控制器：post-view `staticPointLimit` 取当前 ramp 预算（P2.7 sticky 配额前缀，只加不洗牌；全量走原快路径）；手势开始取消 ramp、结束 180ms 后启动；每档只 `_updateRenderPlan + notify`（不跑 `_refreshActive`/颜色 pass）；post chunk 路径手势开始/结束跳过 3.74M `_activePoints` 全量拷贝；`kDebugMode` 输出 `[viewer-reveal]`。UI：显示设置→**静置显示** 流畅（默认）/完整 + note（仅回看）；概览 LOD 时追加 `· 渲染: X`，展开新增 `模式: 流畅/完整`；小图/全量文案不变；测量/选区/picking/Focus/display 均全量。测试：新增 17 纯策略 + 1 controller（29,791 点云注入 cap=26,000：初始停上限→手势 25k→松手 25k 起渐进→完整从当前预算到全量→回流畅瞬回上限；数据仍全量）+1 page（面板默认/切换/恢复默认）；全量 **617 pass**、analyze clean、format 150；本地 `flutter build apk --debug` exit 0。**本轮按用户要求未操作真机**：FrameTiming 阈值/默认 300k 的体感待真机日志 `[viewer-reveal]` 验证调参；未做分层缓存/首屏渐进/逐点 alpha；证据 `p2-28-progressive-pcd-reveal/`。
- **v0.46.1 快速出图真机调试（已实测修复）**：直连首版在真机暂停所有包 → IMU 饥饿死锁（`sent=160/39170`、`queuedScans=1` 20s、`inputDropped=0`）。修复：暂停期间继续 ingest IMU（排队扫描需要尾部 IMU 才能处理），点云包按序暂存（上限 512）待队列空补发，尾部先补发再等队列；stall 依据 ingest 进展。真机 V2301A 实测：48.9MB 录包 39,170/39,170 包 1.79s、PCD 74,950 点；**1.06GB 原问题样本 866,135/866,135 包 224.4s、`inputDropped=0`/`observedScanDrops=0`/`invalid=0`/`outOfOrder=0`、3,794 scans 全处理、PCD 10,758,005 点/172MB 并加载成功**（debug APK；大录包有效约 1.69× = 引擎算力上限；release 未测）。证据 `p2-27-fast-pcd-direct-flow/` §6 + logs/screenshots。
- **v0.46 快速出图数据完整性修复：根因 + 原生直连 + 扫描队列闭环背压**：根因=固定 4×/8× 开环回放（PCAP→Dart UDP 采集→80ms reorder→UDP→Java receiver→native）无消费端反馈；native `SlamPipeline::submit` 扫描队列仅 3 个、超速即 `inputDropped` 丢最旧扫描；UDP 内核丢包不计入 Dart `droppedPackets`，故“sent 100%”仍可能少点/离群；固定倍率只是盲速。修复：fast 模式 `startReplay(..., direct:true)` → Java 直接 `NativeBridge.ingest(0,payload,len,imu)`（跳过 UDP/Dart/Java 接收链）；新增 `ReplayFlowPolicy` + `playDirect()`：每 32 个传感器包采样 native telemetry，`queuedScans>=1` 即暂停 ingest，2ms 轮询待队列空再继续（唯一 feeder，3 槽队列永不溢出）；尾部等队列空（最多 8s，20s 停滞报错），`NativeBridge.stop` 刷 pending/drain pipeline；实际速度=SLAM 真实处理吞吐（最快且完整），不再盲速；`fastReplaySpeed=8.0` 仅上报/请求值（直连不限速），普通回放 0.5–2× UDP 路径不变。验证：JDK 纯 Java 仿真（200 扫描、SLAM≈2.22×、队列 3）：开环 8× 仅 53/200、丢 147 扫描；队列背压直连 200/200、0 丢、2.15×；Java stub 编译通过；Flutter 598 pass（mapping task 26、fast UI 3、bridge 11，含 direct 参数/8.0 断言）；analyze clean、format 148；证据：[p2-27-fast-pcd-direct-flow](docs/evidence/phase2/p2-27-fast-pcd-direct-flow/README.md)。**未真机/未完整 APK 构建**；直连依赖 PCAP 有序（native 仍 20ms reorder）；实际速度可能低于 4×（受 SLAM 算力上限）；要更快只能提升引擎/降低输入密度。
- **v0.45 体验优化：测量「特征」按钮移除 + 快速出 PCD 4×/计时修复/极简进度屏**：① 测量 HUD 的 `measure-feature`（特征/回准星）按钮及 P2 特征选点模式从页面移除；`_pickMode` 不再有 feature；`pick_features.dart` 与 aux 可选 features API 保留但未接线；OBB 体积与其它测量工具未动；`pcd_measure_test` 删除 2 个特征模式测试、新增特征按钮缺席测试（21 项）。② `MappingTaskController.fastReplaySpeed` 2.0→**4.0**（bridge startReplay/replayStatus/retry 均 4×；普通回放 0.5–2× 不变；4× 未真机验证，8× 历史丢包警告保留）。③ 修复快速出图计时卡在 ~2s：根因=快速模式只启 pollTimer 无 tickTimer，且 AppShell `_onTaskChanged` 同相位 early-return 不重建，`_FastPcdScreen` Stateless 无自计时；修复=`_FastPcdScreen` 改 Stateful + 250ms ticker 刷 `已用时 mm:ss`，`_onTaskChanged` 在快速模式 capturing/stopping 同相位也 setState 更新进度。④ 快速屏极简化：仅图标 + `正在建图` + `请耐心等待…` + 进度条 + `已用时` + `取消`（失败保留错误/重试/返回，完成瞬间 `正在打开结果…`）；移除文件名、已处理包数、速度 chip、解释段、`处理完成…` 长文案。测试：`live_mapping_page_test` 快速组验证 4×、极简 UI、计时 +5s→00:05、+3s→00:08；team 全量 **598 pass**（599 -2 特征测试 +1 缺席测试）；analyze clean、format 148；证据：[p2-26-measure-hud-fast-pcd-polish](docs/evidence/phase2/p2-26-measure-hud-fast-pcd-polish/README.md)。首次全量遇 `udp_capture_service_test` 时序波动（6000/5991）单独重跑及全量重跑均通过；非本次代码路径。未真机验证 4×/快速屏。
- **v0.44 选点第六阶段：新旧选点系统完整集成与回归**：页面所有测量入口统一到 `SurfaceSnapService`：`_refreshMeasureCandidates` 单次 service 调用（一次 `collectPickCandidatesAt` 全 display 扫描：同 pool 既分组又生成 legacy raw fallback 候选，移除页面 `pickCandidatesAt` 第二遍扫描）；raw 候选列表/选中/`换一个`由 service 拥有（`rawCandidates/rawCandidateIndex/selectNextRawCandidate`，同视图按 displayIndex 保留、消失重置、显著相机移动重置到新准星最近候选）；`_confirmMeasurePoint` 对所有普通状态 `force:true` fresh 后仅用 service 结果（preview→锁定几何/回退；`isRawFallbackMode`→选中 raw；失败 hint/`无候选点`；不再有 raw 分支），并加 `revision` 版本守卫（fresh≤prior → `选点结果已过期，请重试`）；`_onMeasureTapAt` 始终等于 `选点`（删除 28px tap 原始点捷径）；`_pickMode` 明确优先级 feature > surfacePreview > surfaceUnavailable > rawFallback > none；修复锁定态下 P2 特征模式 aux/overlay 取到表面预览的泄漏（`_uiPreview`），特征确认不被几何吸附覆盖、锁定保留；数据重载 `_invalidateMeasurePicksForReload` 清 service/feature/raw 镜像/草稿/提示；新增 `_ViewSignature` tiny-motion 预览缓存（眼<0.5mm、视角<0.09°、参数/数据/选区不变直接返回，revision 不变；confirm/lock force 绕过）。性能（桌面测试 VM，合成 121k 源点/117,579 display）：全量强制刷新中位 11.40ms（max 81ms），同视图缓存 2.92µs，confirm force 中位 12.22ms，相机移动 cache miss 中位 9.80ms，LOCKED 几何刷新中位 11.65ms（planeSnap）；未真机。测试 +8（service 集成 3 + widget 4 + perf 1）→ **599 pass**；picking 95、measure 22、analyze clean、format 148；证据：[p2-25-pick-system-integration-regression](docs/evidence/phase2/p2-25-pick-system-integration-regression/README.md)。旧直接 `pickCandidatesAt` 生产入口已移除，仅留低层兼容/测试 API；精度遗留同 v0.43；未真机/性能基准仅桌面；轨道 pan 反投影未补。
- **v0.43 选点第五阶段：表面约束下的局部平面几何吸附 + 原始点回退**：新增 `surface_geometry_snap.dart`（`SurfaceGeometrySnapper`）：对 LOCKED 目标表面，以锁定约束为粗模型，按成员间距自适应取准星附近局部支持点（≥4，1.5×扩选一次）；PCA 最小二乘局部平面（法线/中心/RMS/max residual）；质量门=支持数、残差、面内分布/凸包面积（退化/共线）、射线-平面夹角 `sin≥.18`、局部凸包内+边界净距 `.008m`、最近支持点≤`.30m`；`confidence` 为 7 因子（support .22/residual .18/distribution .15/density .15/boundary .12/incidence .10/proximity .08），不只看残差；`fittingError`=RMS、`supportPointCount`=局部分支持数。`GeometricPickResult` 新增 `surfaceId`（LOCKED/SWITCH 为世界几何稳定 lock key）、`snapType`（`planeSnap`/`lockedRawFallback`/…）、`fittingError`、`supportPointCount`。几何失败（支持不足/退化/残差/近并行/出凸包/近边/过远）→ 仅回退**当前锁定表面**原始点（距射线≤.12m）；回退成功 `snapType=lockedRawFallback`、HUD note `原始点回退：<原因>`、confirm 用该原始点；原始点也不可靠 → preview/snapResult=null、显式原因、选点禁用、仍 LOCKED、不切面。AUTO 仍是表面 anchor。精度实测（合成 48 配置×12 + 2 个真实 PCD 各 14 锚点×3 视角）：无噪声平面≈0；随噪声/稀点/浅视角增大；实际样本几何中位 1.4–9.0 mm vs 原始最近点 4.8–9.0 mm，浅视角几何可劣于原始点，**不承诺固定毫米精度**。测试 +12（几何 9 + 精度 2 + widget 1）→ **591 pass**；picking 91、measure 18、analyze clean、format 146；证据：[p2-24-surface-geometry-snap](docs/evidence/phase2/p2-24-surface-geometry-snap/README.md)（含 accuracy-report）。未真机/性能基准；仅局部平面（无曲面/角点/圆柱）；实际精度为 0.6m 大邻域参考平面自参照非外部真值；默认阈值/权重启发式；轨道 pan 射线未反投影；P2 特征与 AUTO 无可靠表面旧 raw 回退仍为显式例外。
- **v0.42 选点第四阶段：Auto Surface Snap 表面锁定状态机（AUTO / LOCKED / SWITCH，已接入 UI）**：新增 `SurfaceSnapService`（包装既有 `SurfacePickService` 的 AUTO 推荐/人工目标）与 `SurfaceLockConstraint`/`CameraRay`（`surface_lock.dart`）。AUTO 同 v0.41；`锁定`（`measure-lock`）将当前目标面拟合为源坐标局部平面 + 成员源点 + 面内 patch 半径的世界约束并把锁定 ID 改为几何派生稳定 key（非动态 id/下标）；LOCKED 不自动跳转，每次用当前相机射线（眼点+视线）与原平面/patch 求交（`planeProjection`），跨新前表面/相机/飞行/切模式保持；出 patch/平行/后方→仍锁定但 preview=null、原因 note、`选点` 灰禁；`解锁` 清 manual/约束回 AUTO。LOCKED 下 prev/next→SWITCH：旧约束/预览立即清空；成功→LOCKED(新面，label/预览立即变)；失败（目标拟合不足/不可用）→保持 SWITCH、preview/snapResult=null（绝不保留旧坐标）、原因提示、可解锁/重试/再切。成员重叠≥50% 关联 label/切换目标；`选点` 表面管理态只走 fresh preview（无 raw 绕过），`_onMeasureTapAt` 在表面/特征模式=同 `选点`；P2 特征与 AUTO 无可靠表面的旧稀疏 raw 回退保留（显式例外）；边界：进入/退出/切工具/改选区/重载失效，飞行/相机/清草稿/撤销/删记录/特征保留。测试 +15（service 12 + widget 3）→ **579 pass**；analyze clean；format 143；证据：[p2-23-surface-lock-state-machine](docs/evidence/phase2/p2-23-surface-lock-state-machine/README.md)。未真机/性能重测；局部平面非曲面拟合；轨道 pan 射线未做屏幕反投影补偿；快速点击仅在旧 raw 回退保留原始捷径。
- **v0.41 选点第三阶段：Auto Surface Snap 自动推荐 + 人工表面切换（已接入 UI；未正式锁定）**：新增 `SurfacePickService`（`surface_pick_service.dart`）统一提供表面顺序/自动推荐/人工切换/状态；有效性=支持阈值 max(6,5%)+连续性≥.5+聚类质量≥.30+可用拟合质量；综合评分 depth .40/support .20/continuity .15/cluster .15/fit .10（fit 不可用归一化），frontness=1−(d−min)/max(span,spacing,.01)；auto 最高分；`SurfacePickState` 区分 auto/manual/isLocked(false)/active、非简单深度排序（同深度按支持/质量）。HUD `表面 i/N`/`表面 i/N · 手动`；`measure-surface-prev/next`（仅>1 表面），manual 时 `measure-surface-auto`；主屏青色表面成员点+标签+雷达表面成员；俯/侧小屏当前面成员青环、其它面 snap 橙环；`选点` 用服务 fresh snapResult.position（无 model→surfacePoint=anchor，附 PlaneModel→planeProjection）；无可靠→`无可靠表面` note+旧原始点回退；P2 特征优先；动态候选按 displayIndex 重叠保留 manual、消失/无效/单面清 manual。测试 +16 → **564 pass**、analyze clean、format 140；证据：[p2-22-auto-surface-snap](docs/evidence/phase2/p2-22-auto-surface-snap/README.md)。未实现正式锁定/平面拟合；快速点击仍原始点；未真机/性能重测；倾斜重叠双面不保证分离；教程未做。
- **v0.40 选点第二阶段：深度分层 + 局部空间聚类（服务 + collector 池；未接入 UI/确认）**：`collectPickCandidatesAt` 与旧 `pickCandidatesAt` 共用 `_collectPickScratch`（全量 display、`_selectedMask`、pose/first-person 裁剪、投影/源坐标）；默认 cap 512（硬4096）、scan budget 500k 确定性 stride、不预截断 12；`pickCandidatesAt` 旧排序/半径/cap24 不变。`CameraDepthAxis` + 控制器 `cameraForwardSource`/`cameraForwardViewer`（源米制相机深度；不用 NDC `depth`）。`SurfaceGroupingService`（`maxInputCandidates=1024`）：spacing=3D NN 中位、noise=局部深度平面残差中位、gapT=max(2×spacing,3×noise,0.01×|medianDepth|,0.01m)、clusterR=max(2.4×spacing,2.4×noise,0.03m)；稳定 ID `surface-l{层+1}-g{组+1}`；`SurfaceCandidate` 增 `representativeDepthMeters`/`geometricQuality`（`SurfaceQuality`，planeResidual=null，confidence=score）；`DepthLayer`/`SurfaceGroupingStats`（checks/elapsed）；`CrosshairSurfaceGrouper` 门面。场景：单面 1/1；前后两面 2/2；三面 3/3；斜平面 1/1（跨0.378m）；同深度分离 1层/2组；稀疏斜 1/1；噪声 1/1（noise .0216 vs 0；score .823 vs .888）；噪声两面 2/2；空/无效 0/0；确定性/打乱一致。性能（standalone VM debug）：1600 display→512 候选 ≈4ms；1200→1024 ≈88ms；1500→1024 ≈36–93ms（checks≈1.22M）；全量并行峰值≈333ms。测试 +32 → **548 pass**、analyze clean、format 138；证据：[p2-21-pick-depth-clustering](docs/evidence/phase2/p2-21-pick-depth-clustering/README.md)。未接入页面/确认/HUD、无表面锁定 UI、无平面拟合；倾斜且深度重叠双面不保证分离；未真机/未 1M 全量扫描；教程未做。
- **v0.39 选点第一阶段：picking 数据层（纯新增，未接入）**：`lib/picking/` 新增 `SurfaceModel`/`PlaneModel`、`SurfaceCandidate`（现有 `ViewerPickCandidate` 的表面候选组）、`GeometricPickResult`（rawPoint 兼容包装 / computed 结果）、barrel；33 项单测；现有运行时代码零修改、无运行时引用；全量 516 pass、format 129；详见 [PCD选点逻辑说明](MD/PCD选点逻辑说明.md) §18。
- **v0.38 选点 UI 重做：主 3D 不变 + 两个局部俯视/侧视小屏；特征候选并入主界面（用户 19:47 反馈全屏三视图不符预期）**：① 移除 v0.37 全屏 `PcdThreeViewPicker`、三视图入口/面板按钮/返回分支；恢复主 3D 查看器全部 HUD/交互不变。② 新增 `PcdPickAuxViews`（`pcd_pick_aux_views.dart`，`IgnorePointer` 只读）：**底部中央两个小屏**——`俯视`（e1–e2）与`侧视`（e1–up），以当前候选为中心 **±0.8m 局部窗口**；白点=局部点云、氰环=当前候选、橙环=其它候选、琥珀菱形=P2 特征（激活特征青大菱形）；候选为空自动隐藏，候选刷新/换一个/特征切换实时跟随；主屏手势不受影响。③ P2 特征保留并并入：`buildPickFeatures`（最高/最低/OBB8角点/2D凸包顶点，≤48）；HUD 左下 **`特征`** 胶囊（`measure-feature`，仅点选工具；飞行在复位上方）→ 默认最高；`换一个` 循环 `最高→最低→OBB1..8→轮廓…`；再点变 `回准星` 清除；`选点` 确认特征源坐标（OBB 角为合成精确角）；特征/撤销/清空/换工具/选区变化会清掉特征选择。④ `完成`（面积）移左列（环绕 bottom52 / 飞行 bottom94）给底部小屏让位。测试：辅助小屏（0.15m 点簇多候选；主屏/HUD 仍在、无全屏 picker；center=当前候选、otherCandidates=len-1；换一个跟随；确认进草稿）；特征（最高→最低→回准星→OBB1 center=measureObbVolume.corners[0]→确认角点→3D 完成长度）。全量 **483 tests all pass**（首次全量一个无关 live color cadence 计时 flaky：单跑 3/3 过、重跑全量过）、analyze clean、format **121 files**（删三视图 picker，增 aux/pick_features）；证据：[p2-20-main-aux-pick-views](docs/evidence/phase2/p2-20-main-aux-pick-views/README.md)。未真机/未性能基准；小屏固定 ±0.8m 不可缩放；未做轮廓角点/3D自动拐角；记录仅内存；教程未做。
- **v0.37 选点体验 P1+P2：三视图选点模式 + 特征候选（用户 18:37 提痛点，审计后推进 P1/P2）**：① **三视图选点**（新 `PcdThreeViewPicker`，独立全页覆盖，仅点选工具）：重力对齐 `e1/e2/up` 三视图 **俯视 (u,v) / 正视 (u,h) / 侧视 (v,h)**；轻量 2D 投影（不建 3 个 viewer controller）；参考点按 stride 抽样显示、命中/候选扫描完整范围（当前选区或全部 display 源坐标）；每视图独立拖动平移+双指缩放（以焦点，0.25×–40×）；点击=候选（22px，≤12）→ 三视图同步高亮同一点 → 可点其他视图的候选互证切换 / `换一个` / `确认` 进入原草稿管线；长度/角度/三点基准完成自动关，面积留在模式内选点后 `返回` 用 `完成`；`返回`/系统返回只退模式不丢已选；入口浮动 `measure-three-view`（左下，飞行为复位上方）+ 小窗 `measure-three-view-window`。② **P2 特征候选**（人工确认，不自动吸附）：最高/最低（沿 up 实际点）、OBB 8 角点（合成精确角，OBB 有效时）、每视图 2D 凸包顶点（≤12k 抽样、每视图≤8、实际点）；琥珀菱形三视图同步显示；`特征` 循环或点菱形选中，`three-view-coords` 显示源 X/Y/Z；上限 48。**未做**：2D 轮廓角点实验、3D 拐角自动吸附（P3）。测试：P1 俯视重合 A/B 消歧（俯视偏移点→候选1/2→正视点 B→确认→换 3D 选 C→1.118m 非 1.000m）；P2 8 角盒 最高→最低→OBB1 坐标与 `measureObbVolume.corners[0]` 一致→确认 OBB 角点→3D 完成；全量 **483 tests all pass**、analyze clean、format **120 files**；证据：[p2-19-three-view-picking](docs/evidence/phase2/p2-19-three-view-picking/README.md)。未真机/未 500k–1M 打开耗时基准；三视图仅点选工具、无 3D 小预览；特征非自动拐角识别；记录仍仅内存；教程未做。
- **v0.36 G1 测量五项：角度 / 面积 / OBB·AABB 体积 / 高度场体积 / 截面（用户 2026-12-27 17:55 审计通过）**：新增 `lib/measure/g1_geometry.dart`（纯 Dart，71 项真值单测）与 `measurement_models.dart`；测量小窗加 5 工具 chips；**角度** 3 点→夹角+补角；**面积** ≥3 点+`完成`→3D/水平投影/周长/平面度（非平面标记，自交拒绝）；**OBB 默认**：选区/全部完整 display 源坐标→2D 凸包+最小外接矩形+1%–99% 高度分位→长宽高/体积/底面积/yaw/AABB 对照/线框；**高度场**：水平（自动 5% 低分位可 ±5cm/回自动）或**三点基准**，网格 5/8/10/15cm（默认 **8cm**）、顶部 90%/最高/中位，输出上方/下方/净方量、投影/覆盖/最大平均高；覆盖 <60% 短提示 `采样不足`，无效三点回退水平并 detail 警告；**截面** X/Y/Z、位置中点起 ±5cm、厚 3/5/10cm、实时预览切片点+凸包，凸包面积/宽高/周长；选区作为体积范围（`measurementSourcePoints(selectedOnly)`，全 display 不用 25k LOD）；**仅内存记录**（不写 sidecar/不导出）；完整结果方法标签/详情、记录/撤销/清空沿用；`完成` 底部中央、体积/截面 `计算` FAB 与选点 FAB 互斥。全量 **481 tests all pass**（408 + 71 geometry + 2 widget）、analyze clean、format **119 files**；证据：[p2-18-g1-angle-area-volume-section](docs/evidence/phase2/p2-18-g1-angle-area-volume-section/README.md)。未真机/未性能基准（同步计算）；截面位置无滑杆；折线/周长、持久化/导出、房间/墙面/凸包/体素/多法对照等未做；教程未做。
- **v0.35 选区「继续选」= 在第一次选区内进一步筛选（交集缩小）+ 漫游灵敏度下调 + 0.5× 标签修复（用户 2026-12-27 16:56）**：① 选区语义修正：v0.34 的并集式继续选在“圈内再选”时结果仍等于第一次选区（看起来没变化），且绘制时临时显示全量；v0.35 改为**交集/缩小**——`继续选` 时**保留第一次选区可见**继续画闭合圈，完成后 `selected = 旧选区 ∩ 新圈`，只显示交集；新圈未圈中已选点 → 保留原选区并短提示 `未选中新点`；取消追加保留原选区；`清除`/退出清空；重载/密度重投影按多边形交集；测试覆盖 A/B 选区 → 继续选窄圈后只剩 A（count 2→1、B 排除、A 可选）→ 空交集保留 A → 清除/取消/退出。② 漫游灵敏度：默认 **2×≈4.0m/s → 1×≈2.0m/s**；预设 **0.5×/1×/2×/4×**（最高 4×≈8m/s，原 8×≈16m/s）；按住周期 55→**45ms**、基准步长 0.11→**0.09m**（默认单次点按 0.22→0.09m，更细腻）；精调 0.15×（默认≈0.3m/s）；拖动转向 0.16→**0.12°/px**；修复 `0.5×` 显示成 `1×`（速度标签小数格式化）；FOV 可调不变。全量 **408 tests all pass**、analyze clean、format 116 files；证据：[p2-17-refine-selection-fly-sensitivity](docs/evidence/phase2/p2-17-refine-selection-fly-sensitivity/README.md)。未真机验证新手感；继续选当前只做缩小/交集，不加选；教程未做。
- **v0.34 测量选区可多次叠加 + 去掉「近看 1m」+ 选区按钮右中 + 漫游视野可调（用户 2026-12-27 15:41）**：① **多区域叠加选区**：控制器改为多 polygon 并集（`_selectionPolygons` + `_selectedIndices`）；已有选区时右侧 `继续选` → `startSelectionMode(additive:true)`：保留原选区/计数，绘制期间**暂时显示全量云**便于选圈外点，闭合后新区域与原选区**并集**（密度切换/重载按多边形列表求并集重投影）；`取消`追加绘制**保留原选区**；`清除`才清空全部；退出测量清理。② **移除「近看 1m」**（按用户反馈）：删除 `measure-jump` 按钮、`_jumpNearCrosshair`、`freeFlyJumpNearSources` 及对应测试；飞行 `复位` 移左下（雷达下/D-pad 左）。③ **选区按钮移到右侧中部**：`measure-region` 竖排 `选区/继续选` + 条件出现 `清除`（`measure-region-clear`）；窗口开时让位；不挡选点 FAB/换一个（800×360 canvas 237 高布局通过）。④ **漫游视野可调**：状态胶囊下出现 `视野 65°` + `−/+`（`measure-fov-dec/inc`，5° 步进，controller 35°–85°）；默认进入漫游 65°，切回环绕/退出恢复进入前 FOV；仅漫游显示。测试：选区用例重写覆盖叠加/继续选显示全量/清除/取消保留；近看测试删除；飞行测试加 FOV 65→70→75→65 与切环绕恢复；全量 **408 tests all pass**、analyze clean、format 116 files 0 changed；证据：[p2-16-multi-region-fov](docs/evidence/phase2/p2-16-multi-region-fov/README.md)。未真机；选区仍为屏幕空间闭合多边形；教程未做。
- **v0.33 事后默认无轨迹 + 测量自由选区 + 近看 1m 跳转（用户 2026-12-27 15:26）**：① 事后 PCD 查看器**默认不绘制轨迹**（`PcdViewerPage.initState` → `setShowTrajectory(false)`；概览「轨迹 N 点」事实默认也不出现；侧车仍加载、第一人称姿态数据保留；`显示 → 轨迹` 可随时打开/关闭；`恢复默认` 在事后仍保持关闭；重载保持关闭，手动开启后重载跟随新轨迹；live 默认不变）。② 测量模式 **自由选区**：左下 `选区` 胶囊（`measure-region`）→ 进入原有自由绘制（HUD/十字隐藏，只留 `绘制选区/取消`）→ 画闭合圈 → 选区筛选生效，按钮变 `清除选区`、短提示 `已选 N 点`；`pickCandidatesAt` 尊重选区 mask：圈外准星 `未对准` 不能选点，区内可正常磁吸/换一个/两点长度；清除恢复全量；取消/退出清理选区；测量中选区/旋转中心不弹长 SnackBar。③ **近看 1m**（`measure-jump`，右下选点 FAB 上方；环绕/漫游均可用）：取准星当前候选点集合 `(x,z,-y)` 均值中心，调用新 `freeFlyJumpNearSources` 从当前观察侧进入/更新漫游第一人称，相机放在约 **1.0m** 外并正对集合中心（pitch 限 ±85°、软夹边界）；自动收窗/切飞控；飞行中可再跳；`复位` 回跳转位；退出测量仍还原原 Orbit 视角；`endFreeFly` 原相机保存不变。PCD 27 项轨迹测试更新；新增 2 项测量测试（选区、近看 1m）→ **409 tests all pass**、analyze clean、format 116 files 0 changed；证据：[p2-15-measure-region-jump-trajectory-default](docs/evidence/phase2/p2-15-measure-region-jump-trajectory-default/README.md)。未真机验证；1m 为候选集合中心距离；选区为屏幕空间闭合多边形；教程未做。
- **v0.32 事后查看均匀稀疏 + 测量 UI 紧凑重做 + 漫游速度可调（用户 2026-12-27 15:03）**：① 事后交互（拖动/缩放时）的 25k 降采样由 P2.7 hash 配额改为 **Bresenham 均匀等间距**（候选顺序；恰好 25,000 点，不再随机散点；静态仍全量、松手恢复全量、live 不变）；scheduler 新增 `uniformInteraction` 开关 + 单测。② 测量不再默认展开大侧栏：进入测量后只保留左上角**雷达/放大镜**（移到左上）、顶部小状态胶囊（`第 1 点 · 候选 1/2`，短提示）、右上结果/窗口胶囊（有结果直接显示 `长度 1 · 5.000 m`）、右下独立 68px **选点 FAB**（多候选时左侧出现「换一个」）；测量面板改为**默认隐藏的小悬浮卡片**（≤270×232，右上；点右上胶囊打开，× 收起；切换环绕/漫游自动收起），只留长度/吸附/相机/结果详情/撤销/清空/退出/记录，移除全部说明段落、脚注及角度/面积/体积/截面占位。③ 漫游**速度可调**：默认 **2×≈4.0m/s**（原 1.64m/s），点速度按钮循环 `2×→4×→8×→1×`（基准 2.0m/s）；精调 0.15×；D-pad 移到雷达右侧（left:100）避免重叠，复位胶囊在选点上方，窗口打开时隐藏。测试：测量 6 项重写/更新（含 1.3× 布局、速度档/长按/精调/复位）、scheduler +1、事后查看增强 → **407 tests all pass**；analyze clean；format 116 files 0 changed；证据：[p2-14-uniform-thinning-compact-measure](docs/evidence/phase2/p2-14-uniform-thinning-compact-measure/README.md)。未真机；均匀为候选顺序等间距（非屏幕 tile）；教程模式未做。
- **v0.31 实时建模查看器 vs 事后结果查看器分离（用户 23:47）**：① 实时建模查看器只保留 Focus/显示/状态等实时功能，**不显示测量/漫游等事后功能**（测量只在 `PcdViewerPage`；新增 live 断言 `pcd-viewer-measure`/`pcd-measure-*` findsNothing）；实时渲染继续用原 25k 稳定选点/动态颜色/fade。② 事后 `PcdViewerPage` 新增 **`postViewMode`**：**静态展示完整可见 display 数据**（不再 25k LOD；29,791 点测试中静态提交全部 26,381 可见点）、**仅手势移动时**用 25k 交互 LOD，松手恢复全量；**颜色冻结**（相机距离色以首次/切模式参考相机冻结，Orbit/缩放/平移/手势恢复不再变色；Focus/模式切换仍有效）；高度/单色不变；live 动态颜色不变。③ **去除「适配」**：PCD 查看器右下工具由 4→3（工具/显示/全屏，`pcd-viewer-fit` 移除）；实时建模窗口模式右侧 rail 只保留「显示」（`live-rail-fit` 移除）；`resetView` 仅保留程序化 API；测试改为直接调 controller.resetView。新增 1 项 post-view 测试 → **406 tests all pass**、analyze clean、format 116 files 0 changed；PCD 27 + live 34 + measure 6 全过；证据：[p2-13-post-view-separation](docs/evidence/phase2/p2-13-post-view-separation/README.md)。未真机测全量静态性能（111k/509k/1M）；如真机静止全量过重可后续加开关/上限。
- **v0.30 选点 + 两点长度 + 测量浮窗（本次，按用户 22:48/授权实现；P0+P1 一次交付）**：PCD 查看器左下新增独立 **「测量」** 入口（不破坏右下四工具簇）。**P0 环绕准星**：画布中心准星 + 全 display 磁吸候选（`pickCandidatesAt`，不走 120k 采样 budget / 不受 25k LOD/Focus/选区影响）、候选圆环/连线、放大镜（3.2×，真实候选放大）、`候选 1/N` + **换一个** 循环、无候选明确提示（不静默取远点）、吸附档位 8/16/26px、`选点` 时全 display 精确重算、撤销/清空/删除、Orbit 下保留轻点选点。**P1 漫游飞行**（《我的世界》式）：6DoF 自由相机（`beginFreeFly/endFreeFly` 完整保存恢复原 Orbit/第一人称状态）、左下 D-pad 前后左右（按住连续/单击小步）+ ▲升/▼降 + **精调**（0.015m 步长）+ **复位视角**、全画布拖动转向（0.16°/px，pitch±85°）、软边界=点云 AABB+1.5m、面板「环绕准星/漫游飞行」切换。**两点长度**：`lib/measure/measure_geometry.dart` 纯几何；长度=3D 直线距离，同时给水平/带符号高差/坡度%；`upSource` 优先轨迹重力→源 +Z；浮窗显示 `长度 N · 5.000 m` + 详情 + 记录列表（`measure-record-*`）+ 长度预览；**其他工具（角度/面积/体积/截面）为禁用占位，后续添加**；测量时不显示 Focus/原工具簇（进入时关 Focus/清选区），返回优先退出测量；记录仅本次会话（未做 sidecar/导出）。测试 +12（geometry 5、候选 API 2、widget 5：完整 5.000/2.236 测量、无候选、多候选换一个、800×360@1.3、漫游飞行）→ **405 tests all pass**；analyze clean、format **116 files** 0 changed；原 PCD 查看器 27 项回归全过；既有测试 0 改动。证据：[p2-11-measure-crosshair](docs/evidence/phase2/p2-11-measure-crosshair/README.md)。未跑真机（触控/眩晕/真实点云体感待用户确认）；限制见证据 README。
- **v0.27 显示界面整理（本次，按用户 21:40 反馈）**：① **蓝线去掉**：根因是第一人称跟随参考环（`0x6600E5FF` 40 段圆环，相机在其平面内→横贯画面中央的蓝线），已从 `buildFigures` 移除（轴线/轨迹/跟随窗口不变）；② **全屏「控制」→「显示」直接替代**（用户选方案 A）：左上角 `显示` 点击直接打开显示设置；原控制面板/overlay 删除；**停止** 保留为独立琥珀色悬浮按钮（key `live-stop`）；全屏不再有跟随位姿/状态/适配/回放速度（窗口模式保留）；退出全屏仍独立，回到第一人称仍保留；③ **「视野模式」1m/5m/10m 选项删除**：`FollowRangeRow`/chips/跟随时 `标准 5m` 移除，窗口跟随行只显示 `跟随中`/`全局`，内部固定 standard 5m；④ **实时建模「聚焦」保留（v0.28 用户更正）**：v0.27 曾误删 live Focus；v0.28 已恢复 `ViewerAnalysisBar` 对 live/PCD 均显示 聚焦/清除/退出/状态（`showFocus` 参数移除），跟随态左下显示「聚焦」，手动 Orbit 后显示「聚焦」+「回到第一人称」，返回跟随后「回到第一人称」消失、聚焦保留。⑤ **全屏停止并保存放回右下角（v0.28 用户更正）**：独立 `live-stop` 悬浮在右下角（`right:10/bottom:10`；info rail 展开时移到其左侧，聚焦 bar 预留避让），左上角仅「显示」+「退出全屏」；窗口模式 HUD 停止位置不变（左侧 HUD 底部）。新增 `MD/PCD优化说明.md`（PCD 优化汇总）。测试：旧控制/全屏速度/全屏跟随/range 用例替换为 v0.27 用例；live Focus 组改为 v0.28 恢复用例（全屏聚焦+回到第一人称/窗口聚焦）；停止位置断言右下/不重叠；**387 tests all pass**（旧废弃 UI 用例移除；live Focus 恢复用例替换原删除用例；PCD/非 live 覆盖保留）、analyze clean、format **111 files 0 changed**。证据：[p2-8-ui](docs/evidence/phase2/p2-8-ui/README.md)、[p2-9-ui-correction](docs/evidence/phase2/p2-9-ui-correction/README.md)；需用户真机确认蓝线消失/显示直达/聚焦恢复/停止在右下可用。

### 7. 回放与兼容性

- 回放速度 `0.5×–2×` 默认 0.75×，播放中可调；回放结束自动保存 PCD 并进入结果卡；
- 旧 12 列轨迹/旧地图无姿态：安全回退自由 Orbit，新距离渐变仍按真实 Orbit eye 计算；旧版保存的 `相机距离` 设置自动回落默认 `距离着色`；
- 旧版 12 列轨迹与新版 15 列轨迹均可回看；`高度着色`、`单色`、点大小、背景、坐标轴、轨迹、密度、自由选区、旋转中心、重新加载等原有能力保留。

---

## 六、验证摘要

- **自动化（v0.30 最终）**：`flutter analyze --no-pub` 无问题；`dart format --output=none --set-exit-if-changed lib test tool/phase1_bench tool/phase2_bench` **116 files 0 changed**（新增 5 个 Dart 文件）；`flutter test --no-pub` **408 项全过**（409 − 近看 1m 1 项；PCD 查看器 27、live 34、measure 7 全过）（Phase 0.5/1 + Phase 2 + P2.7 + v0.27：P2.7 稳定 world-cell 配额/前沿/hysteresis 6 项 + live visual smoothing 3 项；v0.27 全屏显示直开/独立停止/布局、窗口跟随、range 移除、live Focus 移除 + 回到第一人称；PCD Focus 及既有相机/颜色/选区/控制器/组件/任务回放/页面测试保留。旧的全屏控制面板/视野模式/live Focus 等已废弃 UI 用例随功能移除）。Phase 1 历史快照为 378 项；证据：[docs/evidence/phase1/README.md](docs/evidence/phase1/README.md)、[p1-8.md](docs/evidence/phase1/p1-8.md)、[docs/evidence/phase2/README.md](docs/evidence/phase2/README.md)。
- **Phase 1 基准（真实 279k + 合成 1M；Windows host，Dart JIT/flutter_tester，非设备 FPS）**：Chunk 默认 fixed 2 m（real 583 / synth 1,048 chunks，avg 191.8/486.2，P95 811/969，max 2,738/1,448）；plan avg 0.012/0.026 ms（目标 ≤2/≤5 ms）；live 8k/tick avg 37.18→11.48 ms（real，3.24×）、114.47→11.60 ms（synth，9.87×）；新路径 0 chunk 重建 / 0 全量颜色刷新 / 0 锚点更新 / 8,000 增量写/ tick；旧颜色逐位不变。5M+ 未测。
- **Phase 2 实时建模动态显示 headless 基准**（Windows Dart JIT/flutter_tester，**非设备 FPS**；模拟 10Hz tick：append 8k + follow pose +0.5m + 轨迹 pose + 整场景 paint；8 ticks；P2-1 基线→P2-5）：真实 279k tick avg **41.87→22.50ms**、pose avg 21.66→**4.19ms**、paint avg 8.70→**7.73ms**、append 10.5ms 持平、fullColorΔ 8→**1**、RSS 235→209MB；合成 1M tick avg **231.38→47.83ms**（P2-2 时 117.43、P2-3 45.80）、paint avg **127.14→22.71ms**、append 16.73→**11.93ms**、pose 86.97→13.14ms（P2-3 10.37，噪声）、fullColorΔ 8→**2**、RSS 523→401MB。P2-2 起未再跑手机/模拟器；headless 单次噪声大，不作设备保证。
- **P2-0/P2-1 手机 Profile 基线（vivo V2301A，Android 16，1200×540，120Hz mode；仅此阶段跑过真机）**：真实 279k load 215ms、Orbit 拖动 build p50 15.75/p95 53.42ms、colors_refresh 110 次×11ms、paint max 56ms、Focus tap 55ms（pick 41ms）、selection 18ms、超密密度切换 172ms；合成 1M load 958ms、full paint 349ms、Orbit build p90 497ms。P2-1 后手机 A/B：real total avg 42.93→23.35ms、synth 227.52→103.84ms（颜色全量 100→4 / 17→4）。P2-2…P2-5 未在手机重测（用户要求）；**无新设备 FPS/FrameTiming 采信**；证据：[docs/evidence/phase2/p2-0/baseline.md](docs/evidence/phase2/p2-0/baseline.md)、[p2-1/README.md](docs/evidence/phase2/p2-1/README.md)。
- **Phase 1 模拟器回归（历史；Android 模拟器 Medium_Phone_API_36.1 x86_64，debug APK，Phase 1 代码）**：真实 279k 原点第一人称（原始 279,110 / 显示 111,841 / 当时提交 65,947；P2-2 起 25k LOD 下提交会≤25k）/ Focus 1577 点高亮 / Orbit / 选区 / 密度 / 全屏 / 旧图 fallback / live 回放完成（283,744 点）。**Phase 2 未重跑模拟器**；当时未采 FrameTiming/设备 FPS；详见 [p1-9/emulator-regression.md](docs/evidence/phase1/p1-9/emulator-regression.md)。
- **0.26 基线真机/模拟器实测**（Phase 1 之前；Android 模拟器 API 36.1 x86_64，2400×1080 横屏；真机 vivo 仍锁屏未测）：
  - 回看 `L_20261225_074816_H.pcd`：279,110 原始 / 111,841 显示；原点第一人称；Focus 1.2 m 选中 1735 点；拖动 → 自由 Orbit → `回到第一人称` → 原点；透视/正交切换；旧地图 `L_20261224_161930_H.pcd`（280,217 点）正常回退自由 Orbit。
  - 回放 `test_replay (7).zz`（0.75×）：283,889 点 / 731 有效匹配 / 77.9 ms / 00:33；227 行轨迹 / 207 tracked / 207 行带重力；live Focus 1.2 m 选中 516 点。
  - 一次早期回放因宿主同时运行测试仅 tracked 19 行（25,501 点），已剔除并重跑；回放对模拟器时序敏感。
- **完整证据与截图**：[docs/evidence/0.26/README.md](docs/evidence/0.26/README.md)、[verification.txt](docs/evidence/0.26/verification.txt)（0.26 基线截图/真实回放 PCD/轨迹/测试与性能记录/APK 校验值）；Phase 1 证据见 [docs/evidence/phase1/README.md](docs/evidence/phase1/README.md)。

### 已知限制（如实）

- 仅 Android 模拟器实测（Phase 1 历史）；Phase 2 的 P2-0/P2-1 在 vivo V2301A 真机 Profile 上采集过基线，用户随后要求停止真机测试，P2-2…P2-5 **未在手机/模拟器重跑**；iOS / Web / 桌面 / 鸿蒙未运行；5M+ 未测。
- Phase 1：固定网格不二次分裂超满单元；auto-cbrt 仅显式 opt-in；height/flat live 追加仍全量重建静态色表（默认 distance 路径才增量优化）；free-orbit live 追加冻结取景 bounds（首批框住；新远点可能视口外但数据/显示完整）；JIT/headless 计时存在 host 波动与偶发尖峰，**不等同设备 FPS**；未采 FrameTiming。
- 第一人称依赖有效姿态与重力：旧图/无侧车/无重力保持自由 Orbit；live 在首个有效位姿到达前短暂为自由 Orbit。
- 第一人称按标准透视视锥（near 0.08 m / far 300 m / 视口）裁剪相机后方、过近、过远或屏外点；AABB Chunk 剔除只减少提交/绘制——数据/显示集/base 点/全 display 颜色缓冲仍完整，提交且通过点级裁剪的点才计入 `visiblePointCount`；相机原点处的坐标轴被近裁剪（第一人称通常无轴，Orbit 可见）。
- 第一人称单指拖动转自由 Orbit 时，使用当前锚点与默认 3× 取景（保持朝向；非 scale 无缝衔接）；`适配` 可恢复取景。
- FOV 默认 65° 垂直（API 可配 35°–85°，无 UI）；Focus 半径默认 1.2 m（API 可调 0.1–10 m，无 UI 滑杆）；Focus 高亮为固定亮青，无动画过渡；远浅蓝在非常密的远点簇叠加时肉眼偏亮（单点仍为浅蓝、不透明）。
- 回放默认 0.75× 为模拟器时序稳妥值；真机 1× 未验证；一次模拟器回放出现过跟踪丢失，重跑恢复。
- Phase 2 live 动态显示采用 **200ms 颜色/锚点节拍**：移动中距离色沿用上一有效 C（显式 invalid/pending），随后 timer/同 C settle 一次全量收敛；不是每 pose 即时距离色。全量颜色 pass 在 synth 1M 仍 ~40–50ms/次（每节拍一次）；paint LOD 下 real ~7.7 / synth ~22.7ms（headless 录制）；均未上 GPU/后台 isolate。
- Phase 2 未做：静态 height/flat 色表去对象、`setPointWidth` O(1)、体素化/Chunk 构建后台 isolate（初始 load 仍重）、trajectory CSV 增量 tail 读（只做 stat 跳过）、live legacy 12 列节流、选区 `Uint32List`/预筛、5M+；headless 单次 8 tick JIT 噪声大，不作为设备 FPS。
- **Phase 2.7**：未真机/模拟器复测；稳定选点的 frontier 10% 是取舍（旧云留存 vs 新点即时，`PT_LIVE_FRONTIER_PERMILLE` 可调）；combined 仍有上一批 frontier/大配额 chunk 尾部被裁（候选旧留存 real .956 / synth .941），靠 P2 淡出；淡出 overlay 不占 25k 预算但占用同次 draw 顶点（显式 `transitionPointCount` ≤4096）；P2 只 live distance 生效，静态/legacy/fallback 无过渡；**P3 相机位姿插值与更高移动重绘率未做**（待体感/性能评估）；headless paint +~5ms（synth）换平滑，真机功耗/帧时未知。
- **v0.46 快速出图完整性**：已改原生直连 + 扫描队列闭环背压（最快且完整，不再固定 4× 盲速）；播放实际速度=SLAM 吞吐（8.0 仅上报值）；未真机/未完整构建；直连绕过 Dart reorder（依赖 PCAP 有序/native 20ms）；普通回放不变。
- **v0.45 体验优化**：特征按钮/特征模式已移除（模块保留未接线）；快速出图 4×（未真机验证，8× 历史丢包记录保留）；快速屏计时改 Stateful 250ms ticker + 同相位重建，已修复 ~2s 卡住；快速屏仅保留正在建图/耐心等待/进度/计时/取消 + 必要失败重试；全量 598；UDP 存档测试偶发时序波动已记录。
- **v0.44 统一集成**：所有测量入口（准星/快速点击/确认/候选/表面/特征）统一 service；页面零 `pickCandidatesAt`；版本守卫+旧预览新鲜度；特征优先修复；大点云单次扫描+缓存；旧直接 raw API 仅测试/兼容保留，生产可移除；未真机性能（桌面 VM 11–12ms 中位）；精度问题同 v0.43。
- **v0.43 几何吸附**：LOCKED 局部平面几何吸附 + 置信度/拟合误差/支持点数 + 回退锁定面原始点/明确失败；实测精度随密度/噪声/视角变化，实际样本约 1–9mm 中位但浅视角可更差，无固定毫米承诺；仅平面模型；实际样本为参考平面自参照；未真机/性能基准；轨道 pan 反投影未补。
- **v0.42 表面锁定**：已实现 AUTO/LOCKED/SWITCH、世界约束/稳定身份、锁定 UI、无预览禁选+原因、快速点击同选点、锁定边界；**未真机/性能重测**；局部平面非通用曲面拟合；**轨道平移 pan 的准星射线未做反投影补偿**；P2 特征确认与 AUTO 无可靠表面旧稀疏 raw 回退为显式保留例外；无正式 RANSAC/曲面模型。
- **v0.41 Auto Surface Snap**：已接入自动推荐/prev-next/自动回退/表面预览；**未实现正式锁定**（isLocked=false）；无平面拟合；无可靠→显式提示+原始点回退；未真机/未重测分组耗时；快速点击仍原始点；倾斜重叠双面不保证分离。
- **v0.40 深度分层/局部聚类**：服务/collector 已实现但**未接入页面/确认/HUD**；无平面拟合/表面锁定；cap 512/1024、scan budget 500k；未真机/未 1M 全量基准；倾斜且深度重叠双面不保证分离。
- **v0.38 主屏+俯侧小屏**：全屏三视图已移除；两个局部小屏 ±0.8m（只读、无缩放/平移）；P2 特征胶囊并入主 HUD（最高/最低/OBB角/2D凸包，非自动拐角）；未真机/未测大点云局部扫描耗时；记录仅内存；教程未做。
- **v0.37 三视图选点/特征**：未真机；三视图仅点选工具/无 3D 预览；OBB 角点为包围盒角、2D 凸包为抽样外轮廓；未做轮廓角点/3D 自动拐角（P2 实验/P3）；记录仅内存；教程未做。
- **v0.36 G1 测量**：五项已实现但仅内存记录/无导出；未真机、未测 112k/1M 手机耗时（同步计算）；默认高度场 8cm/90%/覆盖 60%；OBB 默认；截面位置 ±5cm 无滑杆；高度场三点无效回退水平；折线/周长、平面吸附、房间/墙体/报告未做；教程未做。
- **v0.35 选区细化/灵敏度**：继续选=交集缩小（不支持加选）；默认漫游 2.0m/s、步进 0.09m/45ms、转向 0.12°/px，真机手感待确认；未真机；教程未做。
- **v0.34 多区域选区/视野**：未真机测多次选区手势/大点云耗时/FOV 观感；选区仍为屏幕空间闭合多边形；继续选时重新显示全量；近看 1m 已移除；轨迹默认隐藏仍生效；教程未做。
- **v0.33 选区/近看/轨迹默认**：未真机测选区手势与大点云耗时；1m 为候选集合中心距离（边界软夹可能略小）；选区沿用屏幕空间闭合多边形；轨迹默认隐藏但数据仍在（显示→轨迹开）；live 默认不变；教程未做。
- **v0.32 测量 UI / 均匀稀疏**：说明文字已精简但非教程模式；小悬浮窗/选点 FAB/雷达左上/速度档的**真机手势与观感未测**；均匀采样为候选顺序等间距（可后续升级屏幕空间 tile）；live 交互仍用原 hash；未改 native/数据格式。
- **v0.31 查看器分离**：post 静态全量（不关视锥剔除；屏外点转动即现）；未真机验证 509k/1M 静态全量帧时/内存；颜色冻结锚定首次/切模式相机（改默认颜色模式未做）；`resetView` API 保留、仅移除适配 UI；live 25k/动态颜色/fade 未变。
- **v0.30 选点/测量**：只实现两点长度（其他工具禁用占位）；记录仅当前页面会话（未持久化/导出）；测量模式进入时关闭 Focus 高亮/清选区，退出不自动恢复；未做平面/边缘/角点吸附、端点拖动、桌面 WASD；漫游只触屏 D-pad + 拖动；放大镜只显示半径内候选；候选查询 90ms 防抖（选点强制精确重算），1M 级性能未基准；未真机验证触控/眩晕/真实点云体感；快速点选已实现但未单独 widget 测试。
- **v0.45 快速出 PCD 更新**：曾按用户要求升至 4×（原 2×）但仍是开环盲速，**v0.46 已改为原生直连 + 扫描队列闭环背压**（实际速度=SLAM 吞吐；不再保证固定 4×/8×；8× 曾真机丢包）；4×/直连均未在本机真机验证，请以设备日志 `observedScanDrops=0` 与 PCD 完整度为准；快速屏极简（正在建图/请耐心等待/计时/取消）。
- **v0.29 快速出 PCD**：只支持 `.zz`/`.pcap` 录包（实时采集无“快于真实时间”的直出）；**v0.29-fix：8× 在真机出现保存 PCD 离散错误点 → 已改安全档 2×（≈5.9MB/s/4.6k包/s）+ 停止前等待原生遥测稳定排空（≈300ms，5s 上限）**；2× 仍需用户用同一录包复测确认；如需更快须做背压/自适应+真机逐档验证；取消按正常停止语义保留已注册部分 PCD（只是不自动打开）；进度为回放已发送包数而非 SLAM 逐帧进度；未跑原生构建/真机。
- **v0.27/v0.28 UI**：全屏不再有跟随位姿/状态/适配/回放速度入口（窗口模式保留）；**实时建模保留/恢复 Focus**（v0.28 更正，PCD 同样保留）；视野模式固定内部 5m（`setFollowRange` API 保留但无 UI）；全屏停止并保存悬浮在右下角（窗口模式仍在左侧 HUD 底部）；蓝线跟随环已删；未跑真机/截图，需用户体感确认；live 页面旧 UI 用例大量替换，测试总数 400→387（旧废弃用例移除）。

---

## 七、开发者构建

前置：Flutter 3.35.6 / Dart 3.9.2；Android SDK 36、build-tools 35、JDK 21、NDK 27.0.12077973；Gradle 8.12（wrapper 已提交）；原生 C++ SLAM 核心通过 Gradle externalNativeBuild 构建（首次较慢，后续增量较快）。

```powershell
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
# 产物：build/app/outputs/flutter-apk/app-debug.apk

# 或使用 Gradle 直接构建：
cd android
./gradlew assembleDebug --console=plain
```

- 应用包名：`com.pointrail.flutter`；原生桥/算法在 `native/`、`third_party/`、`cmake/`、根 `CMakeLists.txt`；Dart 入口在 `lib/`；测试在 `test/`。
- 当前版本的验证记录、真实回放数据与截图见 [`docs/evidence/0.26/`](docs/evidence/0.26/README.md)；更早的设计与验证记录保留在 `docs/` 其他目录中。
