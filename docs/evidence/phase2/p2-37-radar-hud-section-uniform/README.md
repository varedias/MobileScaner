# v0.56 — 雷达候选随准星、测量 HUD 布局、可移动截面框、事后 PCD 均匀稀疏

> **历史说明**：其中“默认 150k”“锁定/精度位于雷达与中央之间”“工具与参数全部在悬浮窗”已在 v0.57 被取代；请以 [v0.57](p2-38-hud-tool-flow-uniform-sparse/README.md) 为准。

> 本轮针对用户测试反馈实现四项：① 雷达点布局随准星变化；② 解锁按钮放到雷达与中央 HUD 之间，旋转中心工具放到中央 HUD 与右上角之间；③ 截面框可自行移动并计算对应位置的面积；④ 事后 PCD 查看器更稀疏且空间均匀，而不是局部稀疏/局部密集。**未真机验证、未提交、未推送 GitHub。**

## 1. 雷达候选随准星

### 1.1 根因

测量雷达使用的候选列表在 AUTO/LOCKED 表面模式下取的是 `preview.surface.rawCandidates`：这是锁定/分组时的**静态表面快照**。准星移动后该列表不更新，所以雷达呈现的是一组固定点（远点还会被钳在圆周上），看起来不随准星变化；另外页面只在控制器 notify 时做尾部 90ms 防抖，相机手势连续变化时也要等松手才更新候选。

### 1.2 修复

- `SurfaceSnapState` 新增 `poolCandidates`，复制 latest `_lastPoolCandidates`（当前准星候选池），在 LOCKED/SWITCH/AUTO 各状态都更新；
- 页面 `_measureRadarView` 改为：
  - 表面模式使用当前 `poolCandidates`；
  - 将当前活动锚点按 `displayIndex` 合并进去（避免采样/空池时雷达没有活动点）；
  - raw fallback 仍使用原有排序候选列表；
- 雷达绘制仍按当前相机投影实时计算每个点相对准星的位置；准星候选池变化后点阵随之重新排布；
- 页面在 controller listener 之外新增 `camera.addListener(_onMeasureCameraChanged)`：测量选点工具期间用 **90ms 节流**（不是尾部 debounce）刷新候选，因此拖动手势进行中雷达也会更新；组件 dispose 移除监听。

### 1.3 验证与限制

- 回归测试：在 800×360 轨道视图下打开测量，平移相机 90px 后，`PcdMeasureOverlay.candidates` 从 `[144]` 变为当前准星池 `[148]`（不是旧的静态表面点）。
- 限制：候选刷新最多每 90ms 一次；雷达显示的是当前显示点池内投影点，远处/池外点不会凭空加入；采集/显示数据本身仍是全量。

## 2. 测量 HUD 布局

### 2.1 新位置

- 中央状态列被限制为 `maxWidth = min(260, max(160, screenWidth × 0.32))`，继续在屏幕顶部居中；
- 解锁/锁定按钮移出中央列，水平中心位于“雷达右缘（x=86）”与“中央状态列左缘”的中间，纵向在顶部；
- “旋转中心”工具移出中央列，水平中心位于“中央状态列右缘”与“右上角控件保留区左缘”的中间；可用宽度不足 110px 时自动使用 40×40 图标圆钮，否则使用“旋转中心/取消中心”紧凑 pill；
- 原右上角的测量窗口切换 pill 仍在原位置，中央列只保留状态 pill（AUTO 时精度按钮仍在列内）。

### 2.2 验证与限制

- 专用 widget 布局测试：在 800×360 下断言 unlock 中心 x 在雷达 x=86 与 `PcdMeasureStatusPill` 左缘之间，旋转中心中心 x 在状态 pill 右缘与 `measure-window-toggle` 左缘之间。
- 位置按屏幕宽度/中央列上限与右上角保留区估算；极窄屏幕上旋转中心自动退化为图标按钮。HUD 不改变相机、数据和测量状态。

## 3. 可移动截面框与对应面积

### 3.1 交互

- 当测量工具为“截面”时，页面计算全显示点云在 X/Y/Z 三轴上的包围范围；
- overlay 在当前截面位置绘制一个由 **4 个角点**构成的半透明截面框（`sectionFrameCorners`）和中心手柄；框的另外两轴范围取全显示点云边界，位置就是所选截面轴坐标 `_sectionPosition`；
- 截面设置卡新增 `measure-section-move`（“移动截面”/“退出移动”）：
  - 进入移动后出现全屏手势层 `measure-section-move-area`，位于点云之上、HUD 控件之下；
  - **拖动**：把拖拽的屏幕位移投影到截面轴在屏幕上的方向（用轴心两侧 ±0.1m 的投影向量），换算为米并更新位置，位置始终限制在点云轴向范围内；轴正好侧视/投影过短时用水平位移做保守回退；
  - **点击**：点击点云上的位置，取离该屏幕点最近的显示点，以该点的截面轴坐标移动截面；
  - 移动过程中实时重算截面预览；之后点击「计算」严格使用移动后的 `_sectionPosition` 记录截面结果，不是固定中点；
- 原位置 +/- 0.05m、轴切换、3/5/10cm 厚度和截面 hull 面积算法保持不变。进入其它工具/退出测量会清除移动模式。

### 3.2 验证与限制

- v0.36 大用例新增：截面框存在 4 角点；进入移动模式后沿投影轴方向拖动，位置读数从 X=1.00m 增大；随后计算生成新记录，结果 detail 不再为固定 X=1.000；
- 限制：截面仍是 **X/Y/Z 轴对齐薄片**，不是任意方向平面；框显示范围是点云在平面两轴的包围矩形，实际面积仍是薄片内点的凸包面积；移动模式会占用点云上的单指拖动，因此需先退出移动才能旋转相机；第一人称/飞行视角下不提供拖动，仍可用位置 +/- 按钮。

## 4. 事后 PCD 查看器均匀稀疏

### 4.1 原因

post 大图的静态/手势 LOD 使用 chunk 的哈希前缀配额（手势模式用到达顺序 Bresenham）。哈希/分块前缀会在小尺度上产生局部密疏波动；原默认流畅目标是 300k，用户仍看到一些区域偏密、一些偏疏。

### 4.2 实现

- `ChunkManager` 新增 `setHierarchicalSampling(enabled, displayPoints)`；`setPostViewMode(true)` 时启用，加载前设置，后续全量 build / density 重建 / 数据存在时切换都会生效。Live mapping 仍保持哈希顺序。
- 每个 2m chunk 计算 **八叉树广度优先/层级空间采样顺序**：
  - 第 0 层：在根单元选取离单元中心最近的显示点；
  - 每一层：每个非空子单元选一个离中心最近的未选点，再把剩余点按 X/Y/Z 中点分成 8 个子单元进入下一层；
  - 最多深度 14；点集退化/过密时在最大深度确定性地补余点；
  - 因此顺序前缀在每一级尽量覆盖所有占用子单元，**先铺满粗尺度，再逐级加密**；这种顺序同时用于静态 post 帧和交互帧的 chunk 配额前缀，原有哈希顺序仍留给 live。
- PCD 查看器 post 模式改用配额前缀（不再使用到达顺序 `uniformInteraction`）；`ChunkManager` 增加层级顺序单测：4×4×4 网格的 9 点前缀覆盖全部 8 个八分体；
- 默认「流畅」目标由 **300,000 下调为 150,000**（`PT_PROGRESSIVE_SMOOTH_LIMIT` 可调），配合层级稀疏让默认显示更稀、更均匀；完整模式仍可到全部显示点。测量/选区/picking/Focus/颜色仍读全量。

### 4.3 验证与限制

- `ChunkManager` 单测验证层级顺序前缀覆盖全部八分体、索引不重不漏；controller 单测验证 `setPostViewMode(true)` 开启层级、live 保持哈希；scheduler 既有配额/交互/稳定测试全部回归；
- 限制：层级只改变 **2m chunk 内的前缀顺序**；chunk 配额仍与实际显示点数成比例（同一密度设置下已由显示体素均化，因此视觉上均匀；若原始显示本身有不同密度体素，层级不会凭空消除结构）。构建层级顺序的耗时/内存未在 1GB 真机量化；完整模式仍会显示全部点。默认 150k 可用 dart-define 覆盖。

## 5. 验证

- 全量 `flutter test --no-pub`：**658 pass**；
- `test/picking`：**116 pass**；`test/files/pcd_measure_test.dart`：**27 pass**；`test/point_cloud_viewer_controller_test.dart`：**34 pass**；`test/viewer_chunk_manager_test.dart`：**11 pass**；`test/point_cloud_render_scheduler_test.dart`：**12 pass**；`test/files/pcd_viewer_page_test.dart`：**28 pass**；
- `flutter analyze --no-pub`：无问题；格式检查 **157 个 Dart 文件，0 处改动**；debug APK 构建成功。

## 6. 关键文件

- `lib/ui/library/pcd_measure_widgets.dart`：雷达候选/截面框/handle/移动按钮；
- `lib/ui/library/pcd_viewer_page.dart`：雷达当前池与相机节流、HUD 定位计算、截面移动状态/拖动/点击、HUD 布局；
- `lib/picking/surface_snap_service.dart`：`poolCandidates` 暴露；
- `lib/measure/g1_geometry.dart`：沿用截面面积算法（无固定位置假设）；
- `lib/viewer/chunk_manager.dart`、`lib/viewer/point_cloud_viewer.dart`、`lib/viewer/viewer_settings.dart`：post 层级采样、默认上限与 post 模式接线；
- 回归：`test/files/pcd_measure_test.dart`、`test/viewer_chunk_manager_test.dart`、`test/point_cloud_viewer_controller_test.dart`、`test/point_cloud_render_scheduler_test.dart`。
