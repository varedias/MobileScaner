# PCD 选点逻辑说明（当前实现）

> 适用版本：本地 **v0.38** 选点行为 + **v0.39 第一阶段 picking 数据模型**（§18）+ **v0.40 第二阶段深度分层/局部聚类服务与 collector**（§19）；后两者均未接入页面/确认/HUD，v0.38 选点行为不变。
> 范围：**PCD 事后查看器 → 测量模式** 里所有“从点云选一个点”的逻辑。  
> 不包含：live 采集页（没有测量选点）、G1 各几何算法的数学细节（见 [PCD 测量与数据利用功能方案](../MD/PCD测量与数据利用功能方案（审计稿）.md) 与 `lib/measure/g1_geometry.dart`）、选区绘制内部实现（见点云查看器选区部分）。
>
> 文中路径相对仓库根 `PointTrail-Flutter/`。行号为当前工作树参考值，改代码后请以函数名为准。

---

## 0. 一句话总览

选点只有一条主干：**主 3D 画面中心的十字准星（或环绕模式的快速点击）→ `PointCloudViewerController.pickCandidatesAt` 在全量 display 点中按屏幕距离/深度取候选（≤12）→ 状态胶囊显示 `候选 i/N` → 用户看主屏雷达 + 两个局部俯/侧小屏（±0.8m）判断 → `换一个` 切候选、`选点` 用最新候选确认 → 坐标进入当前工具的草稿（长度/角度/面积/三点基准）**。

在此之上有两层辅助：

1. **P2 特征候选**（最高/最低、OBB 8 角点、2D 凸包顶点）：按 `特征` 进入，人工确认，不自动吸附；
2. **两个局部俯/侧小屏**：只读显示当前候选 ±0.8m 的局部俯视/侧视，主 3D 画面与所有手势/HUD 保持不变。

v0.37 的**全屏三视图模式已经移除**（`PcdThreeViewPicker` 删除）；当前没有 `三视图` 入口、没有整屏覆盖选点。

---

## 1. 术语与坐标

| 名词 | 含义 |
|---|---|
| **display 点** | 控制器 `_displayPoints`：完整显示点集（体素化/均匀稀疏之后的全量显示集），不是渲染时的 25k LOD / submitted 预算，也不是 120k 最近点采样的 `_findNearestPoint` 路径 |
| **源坐标 / source** | 用户世界坐标（米）；候选、草稿、测量、辅助小屏统一用源坐标；候选由 `viewerToSource(display 点)` 得到 |
| **viewer 坐标** | 渲染内部坐标（`PointCloudViewer` 的相机/显示坐标）；仅 `pickCandidatesAt` 投影时用，输出已转源坐标 |
| **候选 candidate** | 当前准星（或点击位置）附近、通过 `pickCandidatesAt` 得到的 `ViewerPickCandidate` 列表元素；带 `displayIndex/sourcePosition/screenPosition/screenDistance/depth` |
| **活动候选** | `_measureCandidates[_measureCandidateIndex]`；雷达/主屏磁吸环/辅助小屏中心都以它为准 |
| **特征 feature** | P2 的 `PickFeature`：最高、最低、OBB 1..8、俯视/正视/侧视轮廓；实际点或合成 OBB 角点 |
| **特征选择** | `_featurePick != null` 的状态：用单元素合成候选替代准星候选；`选点` 直接用特征坐标；`回准星` 恢复普通候选 |
| **范围 range** | 辅助小屏与特征生成用的点集 = 当前选区点（`hasSelection`）否则全部 display 点；**候选/快速点击**则由 `_selectedMask` 直接过滤 display 点（有选区只在选区内找） |
| **吸附半径** | `_measureSnapRadius`：8 / 16 / 26 px，默认 **16**；小窗 `吸附 16px` 可循环 |
| **上方向 up** | `controller.upSource`：重力轨迹优先，回退 +Z；辅助小屏轴、特征 OBB、G1 高度都用它 |

`ViewerPickCandidate`（`lib/viewer/point_cloud_viewer.dart:4168`）字段：

```dart
class ViewerPickCandidate {
  final int displayIndex;          // 在 _displayPoints 的下标；合成特征为 -1
  final vm.Vector3 sourcePosition; // 源世界坐标（米）
  final Offset screenPosition;     // 生成时的屏幕坐标（辅助参考/回退）
  final double screenDistance;     // 与查询中心的屏幕像素距离
  final double depth;              // 投影深度；同一内圈里越小越近（优先可见表面）
}
```

---

## 2. 源码地图

| 文件 | 关键位置 | 职责 |
|---|---|---|
| `lib/viewer/point_cloud_viewer.dart` | `pickCandidatesAt`（约 L3974）、`ViewerPickCandidate`（L4168）、`measurementSourcePoints`（L751）、`_selectedMask` | 全量 display 候选搜索与排序；选区内过滤；选区 mask；范围点源坐标导出 |
| `lib/ui/library/pcd_viewer_page.dart` | 状态字段（L135–182）、`_onViewerChanged`（L231）、`_refreshMeasureCandidates`（L253）、`_enterMeasureMode`（L272）、`_measurePickerActive`（L351）、`_measureStepLabel` / `_measureCandidateLabel`（L360/380）、`_cycleMeasureCandidate`（L387）、`_cycleMeasureSnap`（L400）、`_addMeasurePoint`（L422）、`_confirmMeasurePoint`（L853）、`_onMeasureTapAt`（L893）、`_undoMeasure` / `_clearMeasure`（L909/923）、`_resetFeatureState` / `_getAuxRange` / `_ensurePickFeatures` / `_applyFeaturePick` / `_toggleFeaturePick` / `_cycleFeaturePick`（L1054–1140）、`_measureRegionAction` / `_clearMeasureRegion` / `_cancelMeasureRegionSelection`（L1146–1190）、`_onMeasureCameraMode`（L943） | 测量模式状态机、候选刷新、选点/换一个/特征/选区接线、HUD 与辅助小屏数据 |
| `lib/ui/library/pcd_measure_widgets.dart` | `PcdMeasureOverlay`（L22）、`_MeasureOverlayPainter`（磁吸环/十字/雷达 L478–605）、`PcdMeasureStatusPill`（L1331 起）、`PcdMeasureCycleButton`（L1541） | 主屏覆盖绘制（候选环、十字、雷达、草稿、记录、截面预览）；状态胶囊/换一个按钮 |
| `lib/ui/library/pcd_pick_aux_views.dart` | `PcdPickAuxViews`（L71） | 底部中央俯视/侧视两个只读局部小屏；`ThreeViewTransform` 为同文件保留的工具类（当前小屏不依赖它） |
| `lib/measure/pick_features.dart` | `buildPickFeatures`（L26） | P2 特征候选生成（极值 / OBB 角 / 2D 凸包） |
| `lib/measure/measurement_models.dart` | `MeasureTool` / `MeasureRecord` | 工具类型与内存记录 |
| `lib/measure/g1_geometry.dart` | `measureObbVolume` 等 | OBB 角点来源（特征 OBB 用） |

---

## 3. 整体数据流

```text
[PointCloudViewer 主 3D 画面]
   │  相机/数据通知 → _onViewerChanged() → Timer 90ms → _refreshMeasureCandidates()
   │  环绕模式点击画布 → onTapPosition → _onMeasureTapAt(local)
   │  十字准星 = controller.viewerSize.center
   ▼
pickCandidatesAt(center, radius: 8/16/26(默认16), maxCandidates: 12)
   │  · 全量 _displayPoints（非 LOD）
   │  · 有选区：跳过 _selectedMask==0
   │  · 共享投影：跳过相机后/近远裁剪外点
   │  · 取屏幕距离 ≤ radius 的点
   │  · 内圈(≤min(6, 0.4r)) 先按深度升序；外圈按屏幕距离升序→深度
   │  · 截断到 12
   ▼
_measureCandidates / _measureCandidateIndex
   ├─ 状态胶囊：`候选 i/N` / `未对准`（或特征激活时 `特征 · 最高`）
   ├─ 主屏 overlay：当前候选磁吸环 + 连到准星的线；雷达显示所有候选（×3.2 放大）
   ├─ 底部中央小屏 PcdPickAuxViews：当前候选 ±0.8m 俯视/侧视；其它候选橙环
   ├─ 换一个：循环 _measureCandidateIndex（或循环特征）
   └─ 选点 FAB：_confirmMeasurePoint()
         ├─ 有 _featurePick → 直接 _addMeasurePoint(feature.source)
         └─ 否则重新 pickCandidatesAt(中心, 当前半径, 12)（不信旧预览）
               空 → 提示「无候选点」；否则按当前 index（越界回 0）取 fresh[i]
               → _addMeasurePoint(source, candidates: fresh, candidateIndex: i)
                     → 草稿/自动完成/记录
```

点选工具最终把源坐标写入 `_measureDraft`（`_addMeasurePoint`）；辅助小屏与特征只影响“选哪个点”，不改测量算法。

---

## 4. 进入/退出测量与选点范围

### 4.1 进入测量 `_enterMeasureMode()`（L272）
- 需要 `hasData && !_measuring`。
- 关闭 Focus：`if (_viewer.focusModeEnabled) _viewer.setFocusMode(false)`。
- 清掉已有选区 / 退出选区绘制：`clearSelection()`（若 `hasSelection`、`selectionModeEnabled`、`isSelectingRegion`）。
- 重置：工具=长度；体积=OBB；高度场=水平/自动/8cm/90%；截面 X/5cm；清草稿、清候选与 index、清特征与辅助缓存；窗口关闭、飞行关闭、`_measureFly=false`。
- `_scheduleMeasureCandidates(immediate: true)` 立即在准星刷新候选（长度模式、无选区）。

### 4.2 退出测量 `_exitMeasureMode()`（L308）
- 取消计时器、停飞行长按、清选区/退出选区、恢复飞行前 FOV、退出 freeFly；
- 清草稿/候选/index/特征/辅助缓存/预览；`_measuring=false`；记录仍留内存（v0.36 口径）。
- 页面销毁时 `dispose` 取消 `_measurePickTimer` 等。

### 4.3 选点范围：完整 display，不是渲染 LOD
- `pickCandidatesAt` 遍历 `_displayPoints` 全量，**不使用** 25k 提交预算、Focus、渲染采样；进入测量时 Focus 已关。
- `measurementSourcePoints({selectedOnly})` 也基于 `_displayPoints` 全量 → `viewerToSource`；辅助小屏/特征/体积/高度场/截面都用它或选区 mask 的全量子集，不用 25k LOD。
- **选区存在时**：`pickCandidatesAt` 仅考虑 `_selectedMask[i] != 0` 的点；辅助小屏与特征生成用 `selectedOnly: true` 的范围快照；无选区则全部 display。

### 4.4 选区（`选区` / `继续选` / `清除`）
- 测量 HUD **右侧中部**：`measure-region`（`选区`，有选区时 `继续选`）+ 有选区时的 `measure-region-clear`（`清除`）；小窗打开或正在画选区时隐藏该组。
- `_measureRegionAction()`：
  - 若特征激活先 `_resetFeatureState()`；
  - 取消候选计时器、停飞行长按；`startSelectionMode(refine: _viewer.hasSelection)`；
  - 清空候选/index、关小窗、清 hint。
  - 首次 `选区` = 画一个屏幕多边形过滤；已有选区时 `继续选` = 在旧选区内继续画新多边形，**交集缩小**（v0.35 语义，旧选区保持可见）；`清除` 恢复全量。
- 绘制期间 `_measureSelecting=true`：主屏十字/雷达/雷达层不参与（overlay `showPicker` 仍传 `_measurePickerActive`，但候选空；HUD 选区组/FAB 等按 `!_measureSelecting` 隐藏/让位）；`onTapPosition` 也不接快速选点，避免与画选区冲突。
- 选区完成/取消/清除后：由控制器通知触发 `_onViewerChanged → 90ms` 刷新（`_clearMeasureRegion`/`_cancelMeasureRegionSelection` 还显式 `_scheduleMeasureCandidates(immediate: true)`）；`_measureRegionAction`/`_clearMeasureRegion`/`_cancelMeasureRegionSelection` 都会先清特征。
- 选点提示（`_onViewerMessage`）：`选区完成`/`闭环选区内没有点` → `已选 N 点`；`选区内没有新点` → `未选中新点`；`绘制点过少`/`范围过小` → `选区太小`；其他带“选区/选中/旋转中心”的消息不弹 SnackBar。
- 选区状态变化时 `_getAuxRange()` 的 key（`hasSelection|selectedCount|displayPointCount`）变化 → 重新取范围快照并清特征缓存；`_pickFeatures` 随之失效。

---

## 5. 候选生成算法：`pickCandidatesAt`

位置：`lib/viewer/point_cloud_viewer.dart:3974`。纯查询，不改控制器状态/选区/相机。

### 5.1 输入与前置
```dart
List<ViewerPickCandidate> pickCandidatesAt(
  Offset center, {
  double radius = 16.0,
  int maxCandidates = 12,
})
```
- 无 display 点、`_viewerSize` 宽高 ≤ 0、投影矩阵为空 → 返回空列表。
- `radius`：有限值则 clamp 到 `[1, 200]`，否则 16；`r2=radius²`。
- `maxCandidates`：clamp 到 `[1, 24]`，默认 12。
- `inner = min(6.0, r * 0.4)`。
- 共享投影 `_projectToScreenFast`：
  - 普通环绕/后视：`_buildProjectionMatrix()` 投影；
  - 第一人称/飞行 `poseActive`：按 `firstPersonCameraPose.forward` 与 near/far 裁剪；相机后/近远裁剪外的点跳过。
- 有选区：`mask = _selectedMask`，`if (mask != null && mask[i] == 0) continue`；无选区不过滤。
- **不检查** Focus 模式、渲染 LOD、提交预算、`_findNearestPoint` 的 120k 采样。

### 5.2 收集
对每个 display 点 `i`：
1. 投影到屏幕得到 `(_projScreenX, _projScreenY)` 与 `depth = _projDepth`（失败跳过）；
2. `dx,dy` 到 `center`；`d2 = dx²+dy²`；
3. `d2` 非有限或 `> r²` 跳过；
4. 加入 scratch：`displayIndex=i`、屏幕坐标、`screenDistance=sqrt(d2)`、`depth`、`inner = d2 <= inner²`、`viewerPosition`。

因此半径是**屏幕像素圆**（不是世界距离）；候选数量完全取决于屏幕投影密度/遮挡/吸附半径。

### 5.3 排序（关键）
```dart
out.sort((a, b) {
  if (a.inner != b.inner) return a.inner ? -1 : 1; // 内圈全部优先
  if (a.inner) {                                    // 内圈：先深度近，再屏幕距离
    final d = a.depth.compareTo(b.depth);
    if (d != 0) return d;
    return a.screenDistance.compareTo(b.screenDistance);
  }
  final sd = a.screenDistance.compareTo(b.screenDistance); // 外圈：先屏幕距离近
  if (sd != 0) return sd;
  return a.depth.compareTo(b.depth);                       // 同距再深度近
});
```
- **内圈**（离准星 ≤ `min(6, 0.4r)` px）：优先“近的可见表面”——先比深度升序（数值小=近），再比屏幕距离。  
  例：r=16 时内圈=6px；一个在 1px 但更远的点，会排在一个在 5px 但更近的点之后（同为内圈）。
- **外圈**：先比屏幕距离，再比深度。
- 两种圈层的相对顺序：内圈全部在外圈之前。
- 同分时没有额外稳定键（依赖 Dart `List.sort` 的实现稳定性）；实际排序键为 `(inner, depth/screenDistance, …)`。
- 返回前截断 `min(cap, out.length)`。

### 5.4 调用参数（当前）
| 调用 | center | radius | maxCandidates | 说明 |
|---|---|---|---|---|
| 准星刷新 `_refreshMeasureCandidates` | `viewerSize.center(Offset.zero)` | `_measureSnapRadius`（8/16/26，默认 16） | 12 | 相机/数据通知后 90ms；选区、工具、吸附近动作立即 |
| `_confirmMeasurePoint`（非特征） | 同上 | 同上 | 12 | **确认时重算**，不用旧列表；以当前 `_measureCandidateIndex` 取 fresh[i]（越界回 0） |
| `_onMeasureTapAt` 快速点击 | 点击的 `localPosition` | 28.0 | 1 | 仅环绕模式；取排序后第一个（内圈优先深度→屏幕距离），直接加点；不显示候选切换 |
| 特征 OBB 角点来源 | — | — | — | `buildPickFeatures` 内 `measureObbVolume`；不走 `pickCandidatesAt` |

### 5.5 候选 index 的保留
- 刷新到新列表时：`if (_measureCandidateIndex >= list.length) _measureCandidateIndex = 0;`，**否则保留原 index**。  
  含义：切到 `候选 2/N` 后转动相机，如果新列表仍 ≥2 个候选，仍停留在 2 号（即使点已经不同）；候选数变少则回 0。
- 明确重置为 0 的时机：进入测量、切换工具、点 `选区` 动作、`清除`/`取消选区`、`回准星`、特征应用、以及 `_addMeasurePoint` 传入 `candidates` 时按传入 `candidateIndex`。
- 快速点击不传 `candidates`，但随后立即刷新；候选 index 可能保持旧值并按新列表截断/保留。

---

## 6. 候选刷新生命周期

### 6.1 定时器
- `_onViewerChanged()`（L231）：监听控制器通知（相机/数据/投影等）；测量中则取消旧 timer，设 **90ms** timer → `_refreshMeasureCandidates()`。用于相机移动停下后再做全量投影，不阻塞手势。
- `_scheduleMeasureCandidates({immediate=false})`：取消旧 timer，`immediate ? Duration.zero : 90ms` → `_refreshMeasureCandidates()`。
- `_refreshMeasureCandidates()`：
  - `if (!mounted || !_measuring) return;`
  - **`if (_featurePick != null) return;`**（特征激活时不被准星候选覆盖；主屏环/小屏由源坐标实时投影/居中）
  - 取 `viewerSize`；空返回；
  - 调 `pickCandidatesAt(center, radius: _measureSnapRadius, maxCandidates: 12)`；
  - `setState` 写 `_measureCandidates`，并保留/修正 index（5.5）。

### 6.2 触发时机一览
| 动作 | 候选刷新 |
|---|---|
| 进入测量 | `immediate` |
| 相机移动/缩放/旋转/飞行/数据通知 | 90ms 防抖 |
| 切换工具 `_setMeasureTool` | 清空候选 + `immediate`（除非切到截面，只准备预览） |
| 吸附近循环 `_cycleMeasureSnap` | 改半径 + `immediate` |
| 选区动作开始 | 清候选；绘制期间不刷新 |
| 选区完成/取消/清除 | 控制器通知 → 90ms；清除/取消另有 `immediate` |
| 环绕快速点击成功 | 加点后 `immediate` |
| `选点`（非特征） | 当场 fresh 查询；`_addMeasurePoint` 把它写回候选；完成时 `immediate`，未完成不额外定时 |
| 特征激活 / `换一个`（特征） | 不查准星；`_applyFeaturePick` 直接设单元素合成候选 |
| `回准星` | 清特征 + 清候选 + `immediate` |
| `撤销` / `清空` / `删除记录` | 清特征 + `immediate` |
| 进入/退出飞行 `_onMeasureCameraMode` | 置空候选 + `immediate`（见 §14 的特征边界） |
| 退出测量/销毁 | 取消 timer；`mounted`/`_measuring` 守卫 |

### 6.3 防抖与确认的语义
- 画面上的候选/小屏/磁吸环可能比相机**晚 ≤90ms**；快速连拖时旧候选会短暂存在，停下后才更新。
- `选点` 不信旧预览：非特征时永远重新 `pickCandidatesAt`（同一半径/中心/上限），用 fresh 列表 + 当前 index；所以按下时以最新投影为准，且可能因点数变化导致同 index 对应不同点。
- 无候选时不会“勉强选最近点”：`fresh.isEmpty` → hint `无候选点`，不产生草稿点。
- 特征激活时确认不重算，直接使用 `_featurePick.source`（可能是合成的 OBB 角点）。

---

## 7. 主屏与 HUD 交互

### 7.1 覆盖层与雷达（`PcdMeasureOverlay`）
- `PcdMeasureOverlay` 是 `IgnorePointer`，只画不拦截手势；`AnimatedBuilder` 监听 `controller / camera / sceneRepaint`，每次重绘用 `controller.projectSourceToScreen(source)` 实时投影候选/草稿/记录（所以候选环的位置随相机更新，尽管候选列表本身 90ms 才刷新）。
- `showPicker = _measurePickerActive`：**只有点选类工具**画十字/雷达/磁吸/候选；OBB、高度场（水平基准）、截面不画。
- 十字准星在画布中心：gap 5、arm 13；有候选时青色 `kMeasureAccent`，无候选时环绕=浅灰、飞行=白，带黑色描边；中心点。
- 当前候选磁吸环（L480–511）：位于候选源坐标的实时投影 `cp`；若与准星距离 >2.2px 画连线到中心；同心圆：r9.5 淡青填充、r9.5 1.6px 描边、r5 2px 青色环。
- 雷达（L560–605）：固定左上角，圆心 `(r+10, r+10)`，`r=38`，深色底+描边+十字网格；把每个候选的屏幕偏移相对准星中心 **×3.2** 画点，超出圆内 `r-5` 则压回边缘；活动候选大点（5px 青色）+ 外环（7.5px），其它候选 3.2px 白点。雷达只显示**当前候选列表**（≤12 个），不含全部特征/全量点。
- 主屏**不**绘制全部特征菱形；特征标记在辅助小屏里显示；特征激活时主屏只把该特征作为唯一候选（磁吸环落在特征投影处）。

### 7.2 HUD 按钮与位置（800×360 窗口参考）
| 控件 | key | 位置 | 显示条件/行为 |
|---|---|---|---|
| 选点 FAB | `measure-confirm` | 右下（`right:12,bottom:10`） | 点选工具；调用 `_confirmMeasurePoint`；`选点` 标签 |
| 换一个 | `measure-cycle` | 右下 FAB 左侧（`right:90,bottom:22`） | `_measurePickerActive && (候选数>1 或 特征激活)`；普通→循环候选；特征→循环特征 |
| 特征 / 回准星 | `measure-feature` | 左下（环绕 bottom:10；飞行 bottom:52） | 点选工具且小窗关闭；`_featurePick==null` 显示 `特征`，激活显示 `回准星` |
| 完成（面积） | `measure-finish` | 左下（环绕 bottom:52；飞行 bottom:94） | 仅面积草稿 ≥3 点；把底部中央让给辅助小屏 |
| 选区 / 继续选 | `measure-region` | 右侧中部 | 小窗关闭且未在画选区 |
| 清除选区 | `measure-region-clear` | 右侧中部、选区下方 | 有选区且小窗关闭/未画选区 |
| 选区绘制中的取消 | `measure-selection-cancel`（顶部「绘制选区」条） | 顶部中央（画选区时） | 取消本次绘制，保留已有选区 |
| 状态胶囊 | `measure-step` / `measure-candidate` (+ `measure-hint` 在下方) | 顶部中央 | 步骤/候选标签/短提示；`candidateText` 为空时不显示分隔与候选 |
| 吸附 | `measure-snap` | 小悬浮窗内（点选工具） | 显示 `吸附 16px`；点击 8→16→26→8 并立即刷新 |
| 辅助小屏 | `pick-aux-views`（含 `pick-aux-top` / `pick-aux-side`） | 底部中央（D-pad 右侧、FAB 左侧） | 点选工具且候选非空；只读；见 §11 |
| 小窗开关 / 关闭 | `measure-window-toggle` / `measure-window-close` | 右上结果胶囊 / 窗头 | 打开时隐藏候选胶囊与特征/选区组（候选/小屏仍按条件显示） |

> 说明：小窗打开时 `measure-feature` 隐藏，但特征状态可保留；`measure-cycle`、`measure-confirm`、辅助小屏仍可显示。v0.38 起没有 `measure-three-view` / `measure-three-view-window` / 全屏 picker。

### 7.3 选点确认流程（`选点` FAB）
1. `_measurePickerActive` 必须为真（见 §8.1）；否则 `_confirmMeasurePoint` 直接 return。
2. **特征分支**：`_featurePick != null` → `_addMeasurePoint(feature.source)`；成功后 `_resetFeatureState()`（清特征、特征列表、cursor）；`_scheduleMeasureCandidates(immediate: true)`；返回。即使重复点被拒也清特征并刷新。
3. **普通分支**：取 `viewerSize`；空 → `画布未就绪`；重跑 `pickCandidatesAt(center, currentRadius, 12)`；空 → 清候选/index + hint `无候选点`；否则 `i = index.clamp(0, fresh.length-1)`，`_addMeasurePoint(fresh[i].sourcePosition, candidates: fresh, candidateIndex: i)`。
4. `_addMeasurePoint` 内：重复检测 → 加点 → 按工具自动完成/等完成 → 必要时立即刷新（见 §8）。

### 7.4 环绕快速点击（orbit tap-to-pick）
- `PointCloudViewer(onTapPosition: ...)` 只在 `_measuring && !_measureFly && !_measureSelecting` 时接 `_onMeasureTapAt`；其它时候恢复普通查看器点击（如关面板）。
- `_onMeasureTapAt(local)`：
  - `_measurePickerActive` 必须为真；飞行模式不接（look 层 `measure-look-area` 覆盖主屏，飞行用准星+`选点`；点击用于转头）。
  - 若特征激活：先 `_resetFeatureState()`（见 §14 空白点击边界）。
  - `pickCandidatesAt(local, radius: 28.0, maxCandidates: 1)`；空 → hint `此处无点`；有 → `_addMeasurePoint(hits.first.sourcePosition)`；随后 `_scheduleMeasureCandidates(immediate: true)`。
  - 快速点击不选候选列表/不弹雷达；直接取这 28px 内排序第一的点；周围多点时仍受内圈深度优先影响。
- 画选区时 `onTapPosition` 为 null（正在画多边形），不触发快速选点。

### 7.5 飞行（漫游）
- 进入飞行：`beginFreeFly`、FOV 保存并设 65°；`_measureFly=true`、清候选/index、`_scheduleMeasureCandidates(immediate:true)`；HUD 换 D-pad/复位/FOV/速度；look 层在 overlay 之下、HUD 之上；点击画布用于转头，不触发 `_onMeasureTapAt`。
- 飞行选点只走 **准星 + `选点`**（及 `换一个` / `特征`）。
- FOV 35–85°，速度 0.5/1/2/4×（默认 1×≈2.0m/s），reset 只复位视角/位置并立即刷新候选；相机变化照常 90ms 防抖。
- 退出飞行：恢复 FOV、endFreeFly、清候选/index、immediate 刷新（特征边界见 §14）。

### 7.6 撤销 / 清空 / 删除记录
- `_undoMeasure`：`_resetFeatureState()`；草稿非空→删最后一点，否则删最后一条记录；`immediate` 刷新候选。
- `_clearMeasure`：`_resetFeatureState()`；清草稿+记录；`immediate` 刷新。
- `_deleteMeasureRecord`：`_resetFeatureState()` + 删除指定记录；不额外刷新（候选保持；特征清除后 `measure-candidate` 可能仍显示旧候选直到下次刷新——见 §14）。
- 退出/重进测量会清空草稿，但**记录仍在内存**（v0.36）。

---

## 8. 点选工具、草稿与完成规则

### 8.1 哪些工具会选点（`_measurePickerActive`，L351）
```dart
_activeTool == MeasureTool.length ||
_activeTool == MeasureTool.angle ||
_activeTool == MeasureTool.area ||
(_activeTool == MeasureTool.volume &&
 _volumeMethod == VolumeMethod.heightfield &&
 _heightBaseMode == HeightBaseMode.threePoint &&
 _measureDraft.length < 3)
```
- 长度、角度、面积：始终点选。
- 体积→高度场→三点基准：前 3 个基准点由选点获得；选满 3 个后 `_measurePickerActive=false`（十字/雷达/小屏/特征/选点 FAB/换一个均不再显示），改由 `计算` 执行。
- OBB、高度场水平基准、截面：不选点（无 `measure-confirm`、无小屏/特征；这些工具的按钮在各自面板/计算 FAB）。
- 切换工具 `_setMeasureTool`：草稿清空、清候选/index/次要预览、重算/清特征与辅助缓存、`_scheduleMeasureCandidates(immediate:true)`（切到截面时只准备截面预览）；`_activeTool` 相同则无操作。

### 8.2 步骤标签（`_measureStepLabel`）
| 工具 | 文案 |
|---|---|
| 长度 | `第 1 点`（草稿空）/ `第 2 点` |
| 角度 | `角度 1/3`、`角度 2/3`、`角度 3/3`（选完第 3 点自动完成并清草稿，回 `角度 1/3`） |
| 面积 | `面积 1`、`面积 2`…（≥3 点可 `完成`；完成后回 `面积 1`） |
| 体积 三点基准 | `基准 1/3`、`基准 2/3`、`基准 3/3`（选满 3 个基准后停在校准，不再选点；`计算` 可用） |
| 体积 OBB | `OBB`（无选点） |
| 体积 高度场水平 | `高度场`（无选点） |
| 截面 | `截面 X/Y/Z`（无选点） |

候选标签（`_measureCandidateLabel`）：特征激活 → `特征 · ${label}`；候选空 → `未对准`；否则 `候选 ${i+1}/${N}`。

### 8.3 `_addMeasurePoint`（L422）：重复、完成、记录
对传入源坐标 `source`：
1. **重复检测**（阈值 1e-6 m）：
   - 长度：仅与 `草稿.first` 比较（第 2 点不能与第 1 点重合）；重合 → hint `两点重合`，返回 false；
   - 其它工具：与草稿中任一点比较；重合 → hint `点重合`，返回 false。
2. **写入草稿**：`_measureDraft.add(source.copy)`；若传入 `candidates`（来自 `选点` 的 fresh 列表）则同时覆盖 `_measureCandidates/_measureCandidateIndex`。
3. **按工具完成**：
   - **长度**：草稿长度到 2 → `measurePointPair` → 追加 `长度 N` 记录 → 清草稿 → `completed=true`。第 1 点只入草稿。
   - **角度**：草稿到 3 → `measureAngle`（第 2 点为顶点）；非退化 → 追加 `角度 N` 记录并 `completedAngle=true`；无论是否退化都清草稿、`completed=true`；退化时若没有记录则 hint `角度无效`。
   - **面积**：草稿 ≥3 仍只收集，**不自动完成**；`完成` FAB（`_finishAreaMeasurement`）才计算/记录/清草稿。
   - **体积三点基准**：草稿到 3 → `completed=true`（仅表示基准点选完；不计算、不记录）；之后 `_measurePickerActive=false`，`计算` 才执行。
   - OBB/水平高度场/截面/其它工具不会走选点入口（`_measurePickerActive` 门控）。
4. **返回 `completed`**（是否结束本轮点选）。`completed` 时 `_scheduleMeasureCandidates(immediate:true)`；未完成时保留候选（普通选点用 fresh 写回；快速点击随后外部 immediate 刷新）。
5. 记录 id 全局递增；名称按工具分别计数（`长度 1`、`角度 1`、`面积 1`、`体积 1`、`截面 1`…）；**仅内存**。

### 8.4 源坐标进入记录
- 长度：`measurePointPair`（3D 距离、水平/高差等 detail；见 `measure_geometry.dart`）。
- 角度：`measureAngle(a, vertex, c)`；面积：`measurePolygonArea(draft)`；高度场三点基准：`draft` 三点作为 `threePointBase` 传给 `measureHeightfieldVolume`；OBB/高度场水平/截面范围 = `_volumeRangePoints()`/`measurementSourcePoints`（选区否则全部 display），不依赖选点草稿。
- 具体数值口径/公式/警告见 G1 文档与 `g1_geometry.dart`，本文件不重复。

---

## 9. 提示与常见反馈（选点相关）

| 触发 | hint / 行为 |
|---|---|
| 进入测量后准星附近无点 | 候选空 → `未对准`；`选点` → `无候选点`；不产生点 |
| 环绕快速点空白 | `此处无点` |
| 长度第 2 点与第 1 点重合 | `两点重合`，不加点 |
| 角度/面积/三点基准重复草稿点 | `点重合`，不加点 |
| 角度退化（第 2 点与相邻点重合/光线过短） | `角度无效`（且不加角度记录），草稿仍清空 |
| 面积自交 | `选区自交`（在 `_finishAreaMeasurement`；不记录） |
| 面积非平面 | 记录后 hint `非平面，面积为近似` |
| 选区完成 | `已选 N 点`；继续选无新点 `未选中新点`；过小 `选区太小` |
| 特征列表为空 | `无特征点` |
| 无点云/画布未就绪 | `无点` / `画布未就绪` |

全局 `_measureHint` 显示在状态胶囊下方（`measure-hint`），下次成功动作/切换通常清空；`_showMeasureHint` 只 `setState(_measureHint=text)`。

---

## 10. P2 特征候选（`buildPickFeatures`）

### 10.1 生成（`lib/measure/pick_features.dart:26`）
输入：`points`（**完整范围**源坐标：当前选区否则全部 display，经 `_getAuxRange()`），`up = _viewer.upSource`。
- 归一化 up（无效/零向量回退 +Z）；`e1` = +X 投影到水平面（退化依次回退 +Y、+Z 再归一化）；`e2 = up × e1`。
- `h(p)=p·up`。按顺序加入，`maxFeatures=48` 截断：
  1. **最高**：`h` 最大的 display 点（实际点；取最先遇到的索引）；
  2. **最低**：`h` 最小的 display 点（若与最高同索引则不加）；
  3. **OBB 1..8**：`measureObbVolume(points, up: u)` 非空时，`obb.corners[0..7]`（合成精确角点；顺序 bottom 4 + top 4）；`isObb=true`；不参与后续 0.01m 去重；
  4. **俯视 / 正视 / 侧视 轮廓**：对点云按 `stride=max(1, n~/12000)` 抽样（≤12001 个）；每视图 2D 凸包（Andrew）：
     - 俯视 `(u,v)`；正视 `(u,h)`；侧视 `(v,h)`；
     - 每视图从凸包均匀取最多 `min(8, hull.length)` 个顶点（`idx = hull[(k*hull.length/take).floor()]`），映射回抽样点 → 原范围实际点；
     - 与已加入特征（含最高/最低/OBB）按源坐标 **0.01m 网格** round 去重；重复跳过；
  5. 返回不可变 `List<PickFeature>`。
- `PickFeature{source, label, isObb}`；label：`最高`、`最低`、`OBB 1`…`OBB 8`、`俯视轮廓`/`正视轮廓`/`侧视轮廓`。
- 名称注意：辅助小屏的“侧视”画的是 **e1–up (u,h)**，而特征列表里 `(u,h)` 命名为 **正视轮廓**、`(v,h)` 命名为 **侧视轮廓**（三视图命名按 `俯视/正视/侧视`）；二者“侧视”不是同一个投影平面。实际以坐标轴写进 UI 说明为准。
- 前端不自动应用特征；只作为可选候选。

### 10.2 加载与缓存
- `_ensurePickFeatures()`：`_pickRangeKey = '${hasSelection}|${selectedCount}|${displayPointCount}'`；相同 key 且 `_pickFeatures` 非空 → 复用；否则 `buildPickFeatures(_getAuxRange(), up)` 并记 key。
- 首次点 `特征` 才惰性计算（同步，UI isolate）；含 `measureObbVolume`（凸包/排序）与抽样凸包，范围大时首次可能耗几十~数百 ms（未真机/大点云基准）。
- `_getAuxRange()` 在 key 变化时重取范围快照并清 `_pickFeatures/_pickFeaturesKey`；`_resetFeatureState()` 也清空特征列表、key、cursor、`_featurePick`。
- `_getAuxRange()` 的缓存 key 不含 up/数据修订；点云重载/相机变化不会触发（范围 key 不变时复用快照）；重进/换工具会清 `_auxRange*`。

### 10.3 特征选择状态机
```text
_featurePick == null
   │ 点 measure-feature（特征）
   ▼
_ensurePickFeatures(); 空 → hint 无特征点
   │ _featureCursor=0 → _applyFeaturePick(0) → 最高
   ▼
_featurePick = 最高
   · _measureCandidates = [合成候选{displayIndex:-1, sourcePosition:最高}]
   · _measureCandidateIndex=0
   · 状态胶囊：`特征 · 最高`；主屏磁吸环落在特征投影
   · 小屏中心=特征；小屏内局部 ±0.8m 的所有特征画菱形（当前特征青色大菱形）
   · measure-cycle 可见（条件含 _featurePick != null）：循环 _featureCursor+1 → 最低 → OBB1..8 → 轮廓…（wrap）
   · 相机移动/90ms 刷新被 _refreshMeasureCandidates 早退跳过（特征保持）
   │ 点 measure-feature（此时显示 回准星）→ _resetFeatureState() + 清候选/index + immediate 刷新
   ▼
_featurePick == null（普通准星候选，小屏中心=当前候选）
```
- `_applyFeaturePick(i)`：设置 `_featureCursor=i`、`_featurePick=f`、`_measureCandidates=[合成 ViewerPickCandidate]`、index=0、清 hint。不查准星、不触发 `pickCandidatesAt`。
- `_toggleFeaturePick()`：特征激活→清特征+候选/index+hint → immediate 刷新；未激活→`_ensurePickFeatures()`；空提示 `无特征点`；否则 `_applyFeaturePick(0)`（最高）。
- `_cycleFeaturePick()`：`_featureCursor = (_featureCursor + 1) % features.length` → `_applyFeaturePick`。
- `_cycleMeasureCandidate()`：`_featurePick != null` → `_cycleFeaturePick()`；否则循环普通候选 index。
- `_confirmMeasurePoint()`：`_featurePick != null` → 直接用 `feature.source`（见 §7.3）；随后 `_resetFeatureState()`；`immediate` 刷新准星候选。
- 特征激活时 `_refreshMeasureCandidates()` **直接 return**：相机移动不会用准星候选覆盖合成候选；主屏磁吸环每帧按源坐标投影跟随，辅助小屏中心跟随特征；`_measureCandidateIndex` 保持 0。
- 合成候选的 `screenPosition=Offset.zero`、`screenDistance=0`、`depth=0`、`displayIndex=-1` 仅占位；overlay/小屏都用 `sourcePosition` 实时投影，不依赖这些占位值。

### 10.4 特征选择被清除的时机（当前）
| 时机 | 位置 | 结果 |
|---|---|---|
| 再次点 `measure-feature`（回准星） | `_toggleFeaturePick` | 清特征+候选→立即准星刷新 |
| `选点` 确认特征 | `_confirmMeasurePoint` | 用特征坐标入草稿→清特征→立即刷新 |
| 环绕快速点击 | `_onMeasureTapAt` | 先清特征，再按点击选点（见 §14 空白点击边界） |
| 撤销 / 清空 / 删除记录 | `_undoMeasure`/`_clearMeasure`/`_deleteMeasureRecord` | 清特征（后两者不立即刷新见 §14） |
| 切换工具 | `_setMeasureTool` | 清特征+候选→immediate |
| 点 `选区`/`清除选区`/取消选区 | `_measureRegionAction`/`_clearMeasureRegion`/`_cancelMeasureRegionSelection` | 清特征 |
| 范围 key 变化（选区变化） | `_getAuxRange` | 清特征列表/缓存；若 `_featurePick` 未清则见 §14 风险 |
| 进入/退出测量、退出页面 | `_enterMeasureMode`/`_exitMeasureMode` | 清特征+缓存 |
| 切换体积方法 / 基准模式 / 进出飞行 | `_setVolumeMethod`/`_setHeightBaseMode`/`_onMeasureCameraMode` | **未调用 `_resetFeatureState`**，见 §14 |

### 10.5 OBB 角点是合成点
- `OBB 1..8` 是 `measureObbVolume` 的最外接盒角点，**不一定在原始点云里**；确认后会作为精确源坐标进入草稿（例如作为长度端点/角度点/面积顶点/三点基准点），后续测量完全按该坐标计算。UI 上通过 `特征 · OBB n`/小屏青色菱形表明是特征选择，不是普通点云点。
- 只有 OBB 有效（2D 凸包可形成矩形/存在最小外接矩形）时才有 OBB 特征；退化点云可能没有。
- 2D 凸包顶点是抽样后的实际点，不保证包含所有极端/内凹角；最多每视图 8 个、总 48 个。

---

## 11. 辅助小屏：`PcdPickAuxViews`

位置：`lib/ui/library/pcd_pick_aux_views.dart:71`；页面在 HUD 内以底部中央 `Center` 放置（`Positioned(left:0,right:0,bottom:10)`）。

### 11.1 显示条件与布局
- 条件：`_measurePickerActive && _measureCandidates.isNotEmpty`（点选工具且有候选/特征）。
- 位置：底部中央；800×360 窗口模式下两屏各固定 **104×84**、间距 6（总宽 214，居中 x≈293–507，y≈143–227）：
  - D-pad 在飞行时占 left:100..≈288，小屏从 ≈293 起，留 ~5px；
  - 选点 FAB 在右（≈720 起）、换一个在 ≈666–710；
  - 主准星中心在画布中心（x=400,y≈118），小屏在其下方，不遮准星；
  - 雷达在左上、选区在右中、窗口在右上，不重叠。
- 只读：整个 widget 包 `IgnorePointer`，不接收点击/拖动，主屏手势照常穿透到查看器/HUD。
- 候选为空（未对准）→ 小屏隐藏（HUD 短提示/主屏十字显示未对准）；特征激活时始终有合成候选，故小屏显示。

### 11.2 数据与坐标
- `points`：`_getAuxRange()`（当前选区否则全部 display 的源坐标快照，缓存）。
- `center`：当前候选 `_measureCandidates[activeIdx].sourcePosition`（普通=点云实际点；特征=特征源坐标，可为合成 OBB 角）。
- `otherCandidates`：当前候选列表中除 active 外的所有候选源坐标（特征激活时为空）。
- `features`：`_pickFeatures`（只有点过 `特征`/特征激活后才非空；未加载时为空 → 小屏不画特征菱形）。
- `activeFeature`：`_featurePick`（高亮当前特征；其它特征仍画琥珀菱形）。
- `halfExtent = 0.8`（米，固定；页面传入）。
- 基：up 归一化（无效回退 +Z）；`e1` = +X 投影到水平面（退化→+Y→+Z）；`e2 = up×e1`；`u=p·e1`、`v=p·e2`、`h=p·up`；`uc,vc,hc` = center 的对应分量。
- **俯视**：横轴 u、纵轴 v；局部点条件 `|u-uc|≤0.8 && |v-vc|≤0.8`；屏幕 y 向上为正（大 v 在上）。
- **侧视**：横轴 u、纵轴 h；局部点条件 `|u-uc|≤0.8 && |h-hc|≤0.8`；屏幕 y 向上为正（大 h 在上）。
  - 注意：当前侧视是 **e1–up**（不是 e2–up）；与特征 `正视轮廓` 同平面。
- 每屏映射：`scale = min((w-8)/(2×0.8), (h-8)/(2×0.8))`；`screen = (w/2 + dx×scale, h/2 − dy×scale)`；即 center 永远在屏幕中心（画淡十字线）。
- 扫描：`_rebuild()` 遍历全部 `points`，分别收集俯视/侧视局部点；其它候选偏移；特征偏移（只画在 ±0.8m 窗口内的，窗口外不画，但 `换一个` 仍可切到并居中）。

### 11.3 绘制（只读）
- 面板：深色半透明底 `0xF2101A2B`、圆角 9、边框白 16%；左上角小标签 `俯视` / `侧视`。
- 局部点：白色 α0.62、1.6px 圆点，`drawPoints`。
- 其它候选：橙色环（半径 5 底 + 3.8 描边）——用于在局部俯/侧视里对比“其它候选在哪”。
- 当前候选：屏幕中心固定画氰色环（r7 淡填充、r6 2px 环、r2.2 实心点）。
- 特征：琥珀菱形（半径 4.2）；当前 `activeFeature` 青色大菱形（6.0；按 label 相等匹配；`最高/最低/OBB n` 唯一，但同一视图的多个轮廓顶点共享 `俯视轮廓` 等 label → 激活轮廓特征时同视图轮廓菱形会一起变青，属当前小瑕疵）；在窗口外跳过。
- 面板尺寸固定 104×84；小屏不可缩放/平移/点选。
- 缓存：`didUpdateWidget` 比较 key（points 身份、center 坐标、halfExtent、otherCandidates 身份、features 身份）；变化才 `_rebuild()` 重新扫描范围点；否则复用上次局部点集（painter 每帧只重画缓存）。

---

## 12. 主屏/小屏/特征三者关系

| 状态 | `_measureCandidates` | 主屏 overlay | 小屏中心 | 小屏特征菱形 | `measure-feature` 标签 | `measure-cycle` |
|---|---|---|---|---|---|---|
| 普通、有候选 | `pickCandidatesAt` 列表（≤12） | 当前候选环+雷达全部候选 | 当前候选 | `_pickFeatures` 当前值（点过特征后非空，否则空） | `特征` | 候选>1 时显示，循环候选 |
| 普通、无候选 | 空 | 十字（无色/灰/白），无环/雷达 | 小屏隐藏 | — | `特征`（仍可点，进入特征） | 隐藏 |
| 特征激活 | 单元素合成候选（`特征 · label`） | 环落在特征投影；无雷达（只有 1 个候选） | 特征源坐标 | 显示（`_pickFeatures` 已加载）；当前特征青色大菱形 | `回准星` | 显示，循环特征 |
| 选区绘制中 | 空 | `showPicker` 但无候选（选区层另行绘制） | 小屏隐藏 | — | 隐藏（HUD 隐藏组） | 隐藏 |
| 非点选工具 | 空 | 无十字/环/雷达 | 隐藏 | — | 隐藏（`_measurePickerActive=false`） | 隐藏 |

- 特征激活时 `_refreshMeasureCandidates()` 早退；相机/数据通知只触发 90ms 定时器后空转，不会改 `_measureCandidates`。
- `_featurePick` 与 `_pickFeatures` 独立：`回准星` 清两者；`特征` 重新加载列表（若缓存 key 未变则复用）。
- `选点` 是唯一把当前候选/特征写入草稿的入口（环绕快速点击是“点击位置直接取第一候选”的另一入口）。

---

## 13. 状态字段速查（`pcd_viewer_page.dart`）

| 字段 | 初始/含义 |
|---|---|
| `_measuring` | 是否在 PCD 测量模式 |
| `_measureSelecting`（getter） | `_measuring && (selectionModeEnabled || isSelectingRegion)`；选区绘制中 |
| `_measurePickerActive`（getter） | 当前工具是否需要选点（§8.1） |
| `_measureSnapRadius` | `16`；8/16/26 循环 |
| `_measureCandidates` | `List<ViewerPickCandidate>`；当前候选（可能为空/单元素合成特征） |
| `_measureCandidateIndex` | 当前活动候选下标；普通刷新保留（越界回 0） |
| `_measureDraft` | 源坐标草稿；长度/角度/面积/三点基准 |
| `_measureRecords` | 内存记录（不持久化） |
| `_measureHint` | 状态胶囊下方短提示 |
| `_measurePickTimer` | 90ms 防抖 / immediate 刷新定时器 |
| `_measureFly` | 漫游模式（选点只走准星+选点） |
| `_featurePick` | 当前特征选择（null=普通候选） |
| `_pickFeatures` / `_pickFeaturesKey` | 特征列表缓存 / 范围 key |
| `_featureCursor` | 特征循环游标（-1=未进入） |
| `_auxRangePoints` / `_auxRangeKey` | 辅助小屏/特征的范围快照与 key（`hasSelection|selectedCount|displayPointCount`） |
| `_measureWindowOpen` | 小悬浮窗打开；影响 `measure-feature`/选区组/小窗显示 |
| `_activeTool` | `length/angle/area/volume/section` |
| `_volumeMethod` / `_heightBaseMode` | OBB/高度场；水平/三点基准（决定三点基准是否选点） |

---

## 14. 当前边界、已发现风险与限制

### 14.1 特征选择与模式切换的状态边界（代码审查发现，建议后续修复）
以下路径会改变“是否可选点/候选列表”，但**没有**调用 `_resetFeatureState()`；可能与 `_featurePick` 组合出短暂不一致：

1. **切换体积方法** `_setVolumeMethod`（L574）：
   - 三点基准下选中特征（`_featurePick=最高`，候选=合成单元素）→ 切到 `OBB`：清空草稿与候选，但 `_featurePick` 残留；此时非点选工具，小屏/特征胶囊隐藏。
   - 再切回 `高度场`（基准仍为三点）：`_measurePickerActive=true`，但 `_measureCandidates` 为空且 `_refreshMeasureCandidates()` 因 `_featurePick != null` 早退 → 准星无候选、小屏隐藏，状态却显示 `特征 · 最高`；可按 `回准星` 或 `换一个` 恢复。
2. **切换高度场基准** `_setHeightBaseMode`（L587）：三点↔水平切换不清特征；三点→水平→三点 时特征仍激活（候选合成保留，小屏显示特征），属“意外继承”。
3. **进出飞行** `_onMeasureCameraMode`（L943）：进入/退出飞行都会 `_measureCandidates = []`、立即刷新；但 `_featurePick != null` 时刷新早退 → 合成候选丢失；小屏隐藏、状态仍 `特征 · xx`；可按 `换一个`/`回准星` 恢复。
4. **环绕快速点击空白** `_onMeasureTapAt`（L893）：先 `_resetFeatureState()`，若 `hits.isEmpty()` 直接 hint `此处无点` return；没有清 `_measureCandidates` 也没有刷新 → 残留合成候选/小屏（显示 `候选 1/1`），直到下一次相机/工具/选点刷新。  
   - 建议统一：凡进入/离开选点工具或清候选的地方都 `_resetFeatureState()` 并在清完后 `immediate` 刷新；或 `_resetFeatureState` 始终伴随清合成候选。
5. `_deleteMeasureRecord` 清特征后不刷新候选；状态可能短时仍显示旧候选列表（无大碍，下次刷新恢复）。
6. `_finishAreaMeasurement` 不清特征：面积 `完成` 后若特征仍激活，会继续保留特征选择（小屏/胶囊仍显示 `回准星`）。

> 这些是当前代码事实，不影响主流程（特征→选点/换一个/回准星正常）；修复时建议补对应 widget 用例。

### 14.2 选点本身的固有限制
- **单视角透视歧义仍在**：候选来自屏幕投影，`inner` 内“深度近优先”只保证优先可见表面，同一像素附近多个点仍可能不是用户想要的那个；辅助小屏 ±0.8m + 其它候选橙环 + 雷达用于人工判断，但没有真正的遮挡/法线/角点识别。
- **候选 ≤12、吸附半径 8/16/26**：密集区域可能截断；远距离/稀疏点需在面板里加吸附半径或飞近；没有“点云距离吸附”，只有屏幕像素半径。
- **90ms 防抖**：相机停下后候选/小屏才更新；拖动中旧候选可能可被 `选点` 按下（`选点` 会 fresh 重算，故以按下时为准）。
- **index 保留语义**：刷新保留 index（越界回 0）可能让“候选 2/N”在移动后对应另一个点；特征/切换工具/选区会重置。
- **同分无稳定排序键**：`List.sort` 未 tie-break index；极端同距/同深时顺序依赖实现。
- **小屏固定 ±0.8m、只读、无缩放/平移/屏内点选**：局部窗口外点不可见；特征标记只显示窗口内的特征；点很稀疏时小屏可能点少；切候选靠 `换一个`/`特征`。
- **小屏“侧视”是 e1–up**，与特征命名 `正视轮廓` 同平面；`侧视轮廓` 是另一个平面（v,h）——命名需注意（§10.1）。
- **特征不是自动拐角识别**：最高/最低为全局极值；OBB 角是包围盒合成角（非盒体可能不在表面）；2D 凸包只覆盖外轮廓、且抽样/每视图最多 8、总上限 48；内凹角/斜角不一定有标记；没有轮廓角点检测/P3。
- **性能**：`pickCandidatesAt` 每次扫描全量 display（11 万级通常可接受，1M 未测）；90ms 防抖降低频率；`_ensurePickFeatures` 首次同步执行 OBB（凸包排序）+ 抽样凸包；辅助小屏每次候选变化扫描全范围建局部点集（O(n)）；大点云/低端机可能卡顿，未真机基准；无 isolate。
- **记录仅内存**：选点产生的测量记录不写 sidecar/不导出；离开 PCD 页丢失（同 v0.36）。
- **未真机手势验证**：主屏环绕拖动/双指、飞行 look/D-pad、小屏位置仅在 800×360 widget 测试及 1.3× 既有布局下验证；真机手感/遮挡/性能未测。

### 14.3 已移除/不再存在
- v0.37 全屏 `PcdThreeViewPicker`（`lib/ui/library/pcd_three_view_picker.dart` 已删）、`measure-three-view` / `measure-three-view-window`、`_threeViewOpen/_threeViewPoints/_threeViewToken`、`_openThreeView/_closeThreeView/_onThreeViewConfirm`、小窗 `onThreeView` 按钮、全屏返回分支均已移除。
- 旧的“近看 1m” `freeFlyJumpNearSources` 已在 v0.34 前移除，不属于当前选点。
- 实时（live）查看器没有测量选点；只有 PCD 事后查看器。

---

## 15. 测试覆盖

| 文件 | 与选点相关的覆盖 |
|---|---|
| `test/measure/viewer_measure_candidates_test.dart` | `pickCandidatesAt`：半径内全 display 点/源坐标/displayIndex 唯一；半径 clamp、cap、无候选、无采样 stride（全 display 都参与）、`sourcePosition` 与投影一致；**未直接断言内圈深度/外圈距离排序**（该规则目前靠实现与本说明，建议后续补单测） |
| `test/files/pcd_measure_test.dart`（测量 widget 共 11 项） | 无候选：准星空白 `未对准`/选点不产生点/提示；多候选：候选 1/N、换一个 2/N、选点采用切换后的候选、吸附 8/16/26；v0.38 辅助小屏：主屏/HUD 仍在、无全屏 picker、`pick-aux-views`/top/side、center=当前候选、otherCandidates=len-1、换一个跟随、确认进草稿；v0.38 特征：最高→换一个→最低→回准星→OBB1（center=OBB corners[0]）→确认→普通 3D 完成长度；G1 角度/面积/OBB/高度场三点/选区范围/截面等共用选点流程 |
| `test/measure/g1_geometry_test.dart` | 特征 OBB 角点/几何口径的底层真值（71 项） |

v0.38 最近一次验证（本地）：`flutter test --no-pub` → **483 tests all pass**；`flutter analyze --no-pub` → No issues；`dart format` → 121 files 0 changed。  
证据：[p2-20-main-aux-pick-views](../docs/evidence/phase2/p2-20-main-aux-pick-views/README.md)、[p2-19-three-view-picking](../docs/evidence/phase2/p2-19-three-view-picking/README.md)（历史）。

---

## 16. 版本演进（与选点相关）

| 版本 | 选点相关变化 |
|---|---|
| v0.30 | 测量模式引入：全量 display `pickCandidatesAt`、准星磁吸环、左上雷达、候选循环、`选点` FAB、环绕快速点击、飞行 look + 准星选点、吸附 8/16/26 |
| v0.32 | 紧凑测量 HUD / 小悬浮窗；选点相关按钮位置/状态胶囊整理 |
| v0.33 | 自由选区过滤候选与快速点击（`_selectedMask`）；选区提示短 hint；`继续选` 前置 |
| v0.34 | 选区可多次叠加/移除近看 1m/飞行视野可调 |
| v0.35 | `继续选` 改为交集缩小；漫游灵敏度/速度/复位调整 |
| v0.36 | G1 五项；`measurementSourcePoints(selectedOnly)` 全 display 源坐标 API（选区范围）；`选点` FAB 支持高度场三点基准；候选/记录复用 |
| v0.37 | 全屏三视图 `PcdThreeViewPicker` + 特征候选（最高/最低/OBB角/2D凸包）；**已被 v0.38 取代** |
| v0.38 | **移除全屏三视图**；主 3D 不变 + 底部中央两个局部俯/侧小屏（±0.8m，只读）；特征候选并入主 HUD `特征`/`回准星` 胶囊 + `换一个` 循环；`完成` 移左列；当前实现 |

---

## 17. 后续改动检查清单（建议）

- 改候选算法/排序：同时更新 `viewer_measure_candidates_test.dart` 的排序/内圈/cap 断言与 widget 测试（多候选换一个/小屏中心）。
- 改特征生成：确认 `buildPickFeatures` 的顺序/上限/去重、OBB 合成角语义、辅助小屏特征可见窗口、`_ensurePickFeatures` 缓存 key。
- 改工具/模式切换：按 §14.1 先清理 `_featurePick` 与候选再切换；补对应 widget 用例（三点基准特征→OBB→高度场；飞行切换；空白快速点击）。
- 改选区：保持“候选/快速点击受 `_selectedMask` 限制，范围=选区否则全部 display”；范围 key 变化使辅助小屏/特征缓存失效。
- 改小屏：保持 `IgnorePointer`、不遮主准星/雷达/选区/FAB/D-pad；窗口模式 800×360 + 1.3× 不溢出。
- 任何选点变更都先过：`dart format` → `flutter analyze --no-pub` → 相关测试 → 全量 `flutter test --no-pub` → 更新本文件与证据。


---

## 18. v0.39 第一阶段：新选点数据结构（仅新增，未接入运行路径）

> 目标：建立“原始点候选 → 表面候选组 → 最终几何选点结果”的数据结构，但**完全不改变现有选点行为**。
> 状态：`lib/picking/` 为纯新增层；`point_cloud_viewer.dart`、`pcd_viewer_page.dart`、`pick_features.dart`、测量/几何/辅助小屏、现有测试**均未修改**；运行时目前没有任何文件 import `lib/picking/`。候选排序、吸附半径、90ms 防抖、候选数量、确认行为、测量流程保持 v0.38 原样。

### 18.1 三层模型关系

```text
[原始点候选] ViewerPickCandidate（现有，保留不动；含 displayIndex/sourcePosition/screenPosition/screenDistance/depth）
      │  members（成员，按原顺序；非空）
      ▼
[表面候选组] SurfaceCandidate（新增）
      · id / kind / rawCandidates / model? / label? / confidence?
      · 派生：centroid / boundsMin / boundsMax / radiusMeters / normal? / planeModel?
      · 只分组，不拟合、不排序、不决定最终位置
      │  被 GeometricPickResult 引用（surfaceCandidates，主组在前）
      ▼
[最终几何选点结果] GeometricPickResult（新增）
      · position（源坐标米）/ kind / anchorRawCandidate? / surfaceCandidates / model? / residualMeters? / confidence? / label?
      · rawPoint 工厂：position == rawCandidate.sourcePosition，直接表达现有“选原始点”行为
      · computed 工厂：承载未来表面点/平面投影/边线点/角点等计算结果（本阶段不计算）
      └─ referencedRawCandidates：anchor 在前 + 各组成员，实际点按 displayIndex 去重

几何模型：SurfaceModel（接口：normal / signedDistanceTo / project）
         └─ PlaneModel（实现；显式 pointOnPlane + normal，法向归一化；仅解析距离/投影，无拟合）
```

- **原始点候选**：仍是现有 `ViewerPickCandidate`，不复制、不改字段。
- **表面候选组**：`SurfaceCandidate.rawCandidates` 直接引用现有 `ViewerPickCandidate` 对象（保持 identity/顺序）；可携带 `SurfaceKind`（`unknown/plane/edge/corner`）与可选 `SurfaceModel`（阶段 1 默认 `null`，不自动推断）。
- **最终结果**：`GeometricPickResult.position` 才是未来送入测量草稿的源坐标；`rawPoint` 与 `computed` 两条构造路径区分“直接原始点”与“几何计算点”。
- **依赖方向**：`lib/picking/*` → 现有 `ViewerPickCandidate`（`import ... show ViewerPickCandidate`）；现有 viewer/page 不依赖 `lib/picking/`。无循环依赖。

### 18.2 新增文件与 API

| 文件 | 内容 |
|---|---|
| `lib/picking/surface_model.dart` | `abstract interface class SurfaceModel`（`normal`、`signedDistanceTo`、`project`）；`PlaneModel implements SurfaceModel`：`PlaneModel({pointOnPlane, normal})` 归一化法向、校验有限/非零（`length² < 1e-24` 拒绝）；`offset`、`signedDistanceTo`、`project`；输入/输出向量防御性拷贝。**无拟合/聚类** |
| `lib/picking/surface_candidate.dart` | `enum SurfaceKind { unknown, plane, edge, corner }` + 中文 `label`；`SurfaceCandidate`：`id`（去空格非空）、`kind`（默认 unknown）、`rawCandidates`（非空、只读拷贝、源坐标有限校验）、`model?`、`label?`、`confidence?`（可选，有限且 0–1）；派生 `memberCount/displayIndices/sourcePoints/centroid/boundsMin/boundsMax/radiusMeters/planeModel/normal/displayLabel` |
| `lib/picking/geometric_pick_result.dart` | `enum GeometricPickKind { rawPoint, surfacePoint, planeProjection, edgePoint, cornerPoint, custom }` + 中文 `label`；`GeometricPickResult.rawPoint(raw, {label, confidence})`；`GeometricPickResult.computed({position, kind, surfaceCandidates?, anchorRawCandidate?, model?, residualMeters?, confidence?, label?})`；字段 `position`（防御性拷贝）、`kind`、`anchorRawCandidate?`、`surfaceCandidates`（只读）、`model?`、`residualMeters?`（有限且 ≥0）、`confidence?`、`label?`；派生 `isRawPoint/isComputed/primarySurface/referencedRawCandidates/displayLabel` |
| `lib/picking/picking.dart` | barrel export（3 个模型文件）；文件头注明阶段 1 未接入、raw point 仍是现有 `ViewerPickCandidate` |
| `test/picking/picking_test_helpers.dart` | `rawCandidate(...)` 测试工厂：构造现有 `ViewerPickCandidate` |
| `test/picking/surface_model_test.dart` | 8 项：法向归一化/offset、有符号距离、正交投影/幂等、斜平面、输入/输出防御性拷贝、非法法向/点 |
| `test/picking/surface_candidate_test.dart` | 12 项：成员/顺序/identity、centroid/bounds/radius、单成员、sourcePoints 拷贝、显式 PlaneModel 与通用 SurfaceModel、输入列表只读、空组/id/非有限源/confidence 校验、kind 标签 |
| `test/picking/geometric_pick_result_test.dart` | 13 项：rawPoint 语义与字段不变、复制/校验；surfacePoint/planeProjection/cornerPoint/edgePoint/custom；多表面 primary 顺序；referencedRawCandidates 去重与 anchor 优先；列表/position 只读；rawPoint 禁用 computed；position/residual/confidence 校验；kind 标签 |

### 18.3 当前约束/未做（明确边界）

- **未接入**：`_confirmMeasurePoint` 仍直接用 `fresh[i].sourcePosition`；`_addMeasurePoint`、`_measureCandidates`、`_featurePick`、P2 `PickFeature` 均保持原类型/原逻辑；未新增分组/表面识别/平面拟合/排序/置信度计算。
- **SurfaceCandidate 不是 P2 `PickFeature`**：`PickFeature` 是现有 UI 特征选择（最高/最低/OBB角/2D凸包）；`SurfaceCandidate` 是未来按局部表面聚合的原始点候选组；两者本阶段无转换/依赖。
- `SurfaceCandidate.kind` 默认 `unknown`；即使传入 `model: PlaneModel` 也不会自动改 kind，由调用方显式设置；阶段 1 不自动建立组。
- `GeometricPickResult.rawPoint` 不携带表面组/模型/残差（保持“直接原始点”语义）；`computed` 禁止 `kind == rawPoint`（必须走 `rawPoint` 工厂）；`computed` 不强制 `planeProjection` 必须带 `PlaneModel`（留给后续阶段约定）。
- `referencedRawCandidates`：anchor 在前；实际点（`displayIndex >= 0`）按 displayIndex 去重；合成原始点（`displayIndex < 0`，如特征合成候选若未来包装）保留不去重。
- `ViewerPickCandidate.sourcePosition` 是向量引用（现有类型约定只读）；`SurfaceCandidate` 不深拷贝 raw 候选对象，但内部派生 `sourcePoints/centroid/bounds` 使用拷贝/新向量；调用方不应改写 raw 的 `sourcePosition`。
- 仍无真机/性能基准；本阶段为纯数据模型，不涉及运行性能。

### 18.4 本阶段验证（本地）

- `dart format lib/picking test/picking` → 8 files（0 changed）；全仓 `dart format --output=none --set-exit-if-changed lib test tool/...` → 129 files 0 changed。
- `flutter analyze --no-pub` → No issues found。
- 新增 `test/picking` → **33 tests all pass**；既有选点/测量 widget（`viewer_measure_candidates_test.dart` + `pcd_measure_test.dart`）→ 13 tests all pass；全量 `flutter test --no-pub` → **516 tests all pass**（483 + 33）。
- `git diff --stat`：无已跟踪文件改动；仅新增 `lib/picking/`、`test/picking/` 及本说明更新。


---

## 19. v0.40 第二阶段：深度分层 + 局部空间聚类（服务 + collector；未接入 UI/确认）

> 目标：把准星附近离散候选划分成多个独立 `SurfaceCandidate`；不破坏原选点流程、不改 `_confirmMeasurePoint`、不做表面锁定 UI。
> 现状：新增 `collectPickCandidatesAt`、`CameraDepthAxis`、`SurfaceGroupingService`、`CrosshairSurfaceGrouper` 及质量/结果模型；`pcd_viewer_page.dart` 仍走 v0.38 `pickCandidatesAt` + 12 候选 + `_confirmMeasurePoint`（未改）。详见证据 [p2-21-pick-depth-clustering](../docs/evidence/phase2/p2-21-pick-depth-clustering/README.md)。

### 19.1 候选收集（`point_cloud_viewer.dart`）

- `pickCandidatesAt` 与 `collectPickCandidatesAt` 共用 `_collectPickScratch`：全量 display 扫描（非 LOD）、`_selectedMask`、pose/first-person near..far 裁剪、投影、`viewerToSource`；`pickCandidatesAt` 排序（内圈深度优先/外圈距离优先）、半径 clamp 1–200、cap clamp 1–24 **不变**。
- `collectPickCandidatesAt(center,{radius=16,maxCandidates=512,maxScanPoints=500000})`：cap 512（硬4096）；扫描预算超出时 `stride=ceil(n/budget)` 确定性采样 display 下标（不改 display）；排序 screenDistance→legacyDepth→displayIndex；**不经过 12 预截断**；保留 `ViewerPickCandidate` 全字段与源坐标。cap/预算测试：25 选点保留；1600→512；scan budget 7 → 仅 stride 下标。
- 相机深度：控制器新增 `cameraForwardViewer/cameraForwardSource`；`CameraDepthAxis(originSource: cameraWorldPositionSource, forwardSource: cameraForwardSource)`；`depthOf(p)=forward·(p−origin)`（源米制；first-person/freefly 实际 eye+forward，orbit 同 `cameraWorldPositionViewer` 的 orbit eye+forward）。**`ViewerPickCandidate.depth` 是 NDC/legacy depth，未用作米制阈值**。

### 19.2 服务算法（`lib/picking/surface_grouping_service.dart`）

1. 过滤非有限源；确定性截断至 `maxInputCandidates=1024`（screenDistance→depth→displayIndex；`cappedCandidateCount`）。
2. 自适应：`spacing`=3D 最近邻中位（`minSpacingMeters=0.005`）；`noise`=每点+8 近邻局部拟合 `z≈ax+by+c` 残差 RMS 的中位（对斜面鲁棒）。
3. 深度分层：按相机深度排序，`gap > gapThreshold` 切层；`gapThreshold=max(2×spacing,3×noise,0.01×|medianDepth|,0.01m)`；连续斜面深度无大空档→不拆；前后明显空档→拆层。
4. 层内 3D 连通分量：`clusterRadius=max(2.4×spacing,2.4×noise,0.03m)`；同深度空间分离→不同组。
5. 输出：ID `surface-l{层+1}-g{组+1}`（层 front→back；组按质心 x→y→z→min displayIndex；成员按 displayIndex）；`kind=unknown`、`model=null`；`representativeDepthMeters`=成员相机深度中位；`geometricQuality=SurfaceQuality{score,rms/max spread,depthThickness,planeResidual=null}`，`confidence=score`；`DepthLayer`/`SurfaceGroupingStats`（checks/elapsed）；`CrosshairSurfaceGrouper` = collector→axis→service 门面。

### 19.3 场景结果（实测）

| 场景 | 层/组 | 关键数值 |
|---|---|---|
| 单平面 6×6 z=2 | 1/1 | support 36；score .888；gapT .120；noise 0 |
| 前后两平面 2.0/2.4 | 2/2 | 25/25；深度 2.00/2.40 |
| 噪声前后两平面（σ.02） | 2/2 | 2.01/2.41；noise .0174；gapT .1208 |
| 三平面 2.0/2.35/2.8 | 3/3 | 16/16/16 |
| 倾斜面（0.8x+0.25y，49 点） | 1/1 | 深度跨 1.811–2.189（.378m）不拆 |
| 同深度分离（x=±0.5） | 1层/2组 | −.50/+.50；16/16；clusterR .144 |
| 稀疏倾斜（6 点） | 1/1 | 深度跨 1.790–2.210；spacing .357；gapT .714 |
| 噪声平面（σ.025） | 1/1 | noise .0216 vs clean 0；score .823 vs .888 |
| 空 / 3 无效候选 | 0/0 | stats 全 0 / invalid 3 |

### 19.4 性能（Windows VM debug test standalone；全量并行时较高）

- collector：1600 display→512 候选 ≈**4ms**（2.9–4.0ms 观察；全量并行峰值 ≈6.4ms）；小池 25 候选 ≪1ms。
- 服务：1200→1024（capped 176，3/3）≈**83–88ms**；1500→1024（capped 476，3/3，checks≈1.22M）≈**36–93ms**；全量并行时峰值 ≈333ms / ≈215ms。小场景 ≈0.2–10ms（含预热）。
- 预算：collector cap 512、scan budget 500k、service cap 1024；O(n²) 邻域/聚类在 n≤1024 内；未真机/未 1M 全量扫描基准。

### 19.5 测试与限制

- 新增 32 项：service 13、result 5、quality 2、candidate +2、collector/facade 10；全量 **548 pass**；analyze clean；format 138。
- 未接入页面/确认/HUD；无表面锁定 UI；无平面拟合/RANSAC（kind=unknown、planeResidual=null）。
- 1D 深度空档对“倾斜且深度范围重叠的两平行面”不保证分开；孤立噪点可成低质量小组；collector cap 优先近 screenDistance，极大候选时可能优先前层；scan budget 可能漏稀疏点；未真机。


---

## 20. v0.41 第三阶段：Auto Surface Snap 自动推荐 + 人工表面切换

> 状态：已接入 PCD 查看器测量选点（点选类工具）；**未实现正式锁定**（`SurfacePickState.isLocked` 恒为 `false`）；未改测量草稿结构/工具业务；P2 特征、原始 `ViewerPickCandidate`、旧原始点回退保留。证据：[p2-22-auto-surface-snap](../docs/evidence/phase2/p2-22-auto-surface-snap/README.md)。

### 20.1 交互状态（统一由 `SurfacePickService` 提供）

| 字段/概念 | 含义 |
|---|---|
| `autoRecommendedSurfaceId` | 当前自动推荐（每次候选更新重算；与人工选择独立保留） |
| `manualSelectedSurfaceId` | 当前人工切换选择（null=未人工切；`next/prev/selectSurface` 设置；`clearManualSelection`/`自动` 清空） |
| `isLocked` | 当前是否锁定表面 —— 阶段 3 **恒 false**（字段/状态已预留，无锁定 UI/方法） |
| `activeSurfaceId` | `manual ?? auto`；实际预览/确认所用的表面 |
| `origin` | `none` / `auto` / `manual` |
| `activeIndex` / `validSurfaceCount` / `canSwitch` | HUD `表面 activeIndex+1/N`；`canSwitch = valid>1`（单面不显示切换器；≤1 有效清 manual） |
| `activeOption.snapResult` | 选点服务的最终候选：`GeometricPickResult`（无 model→surfacePoint=该面 anchor 原始点；附 PlaneModel/SurfaceModel→投影，PlaneModel=planeProjection，residual=anchor→投影距离） |
| `SurfacePickEvaluation` | 每组：depth/support/continuity/clusterQuality/fitQuality?/frontness?/score?/rejectionReasons |

- **有效性（噪点/弱组过滤）**：support ≥ max(6, ceil(5%×分析候选))；continuity ≥ .5（组内成员在 phase-2 clusterRadius 内邻居数 cap4/4 的均值）；clusterQuality ≥ .30；若有 planeResidualMeters → fitQuality=clamp(1−residual/.05) ≥ .2。不满足者仅留在 `evaluations`（带原因），不进入 `options`，不会被自动推荐。
- **自动推荐**：`frontness=1−(d−minValidDepth)/max(depthSpan, spacing, .01)`；`supportScore=clamp(support/(3×minSupport),0,1)`；`score=Σ(factor×weight)/Σ可用weight`（depth .40/support .20/continuity .15/cluster .15/fit .10，fit 不可用不计）；auto=最高分，tie-break frontness→support→近 depth→id。→ 默认倾向最前有效面，但同深度/接近深度时支持、连续性、质量可决定（不是单纯按代表性深度排序）。
- **表面顺序**：`options` 仅有效面，按 representativeDepth 升序（同深度 score↓/support↓/id↑）；UI 仅读此顺序，不自行排序。
- **人工切换**：`selectNextSurface` / `selectPreviousSurface`（循环）；`selectSurface(id)`；`clearManualSelection`（HUD `自动`）。切换只更新 service state；页面 setState 后主屏/雷达/俯侧小屏即时刷新，不重算分组。
- **动态候选组**：自动每次重算（前表面消失→后移；仅噪点/空→auto=null/options 空，不随意选）；人工按**成员 displayIndex 重叠**跟随（新有效组保留旧手动成员 ≥50% → 跟到新 ID/新序号，即使层/ID 重排；旧面消失、变无效或 valid≤1 → 清 manual 回 auto/ none）。
- **确认语义**：`选点` 顺序：特征选择（旧）→ 表面模式（fresh `updateFromController` 后取 `snapResult.position` → 原 `_addMeasurePoint` 草稿/重复/完成/记录逻辑）→ 无可靠表面回退旧 fresh 原始点候选。锚点 = 当前表面成员中 screenDistance 最小（再 legacy depth/displayIndex）。
- **回退**：无可靠表面但有原始候选 → HUD 仍 `候选 i/N` + 持久 note `无可靠表面`；旧 `换一个`、辅助小屏、`选点` raw 保留；不冒充表面。空候选→`未对准`。表面模式 HUD：`表面 i/N`（auto）/`表面 i/N · 手动`（manual）；切换器仅 valid>1；manual 时 `自动`。
- **UI**：主屏 overlay 青色表面成员点（≤160 采样）+ snap 环/`表面 i/N` 标签 + 雷达表面成员（≤56+anchor 强制包含）；俯/侧小屏当前成员青环、其它有效面 snap 橙环；十字/雷达/小屏/特征胶囊/选区/选点 FAB 全部保留；P2 特征激活优先，表面切换器隐藏；回准星恢复表面模式。快速点击仍旧 raw 快捷点（非表面）。
- **测试**：`surface_pick_service_test.dart` 13 项 + `pcd_measure_test.dart` v0.41 3 项（含 1.3× 双面切换、确认跟随表面 0.600m、单面无切换、无可靠提示+raw 回退）；全量 **564 pass**、analyze clean、format 140。限制：未锁定/无平面拟合/分组在刷新时同步运行（未真机性能重测）/倾斜且深度重叠双面不保证分离。


---

## 21. v0.42 第四阶段：Auto Surface Snap 表面锁定状态机（AUTO / LOCKED / SWITCH）

> 证据：[p2-23-surface-lock-state-machine](../docs/evidence/phase2/p2-23-surface-lock-state-machine/README.md)。未重写测量草稿/工具业务；P2 特征与 AUTO 无可靠表面的旧稀疏原始点回退保留（显式例外）。

### 21.1 状态机

| 状态 | 行为 |
|---|---|
| `auto` | 同 v0.41：自动推荐（manual 可覆盖）/prev-next/自动 pill；`锁定` → `locked`（当前目标拟合约束+当前射线命中校验；失败保持 AUTO+提示） |
| `locked` | 保存 `SurfaceLockConstraint`（源坐标成员快照 + displayIndex 关联 token + 局部最小二乘平面 + 质心/面内 patch 半径/RMS + 几何派生稳定 `lockedSurfaceId`）；**不自动跳转**；准星/相机/飞行/切相机模式后使用新 `CameraRay` 与原平面求交（`planeProjection`）；离开 patch/平行/在后方 → 仍 LOCKED、preview=null、原因 note、选点禁用；`解锁` → AUTO（清 manual、约束、切目标） |
| `switching` | 用户从 LOCKED 选其他有效 SurfaceCandidate：**立即清旧约束/旧预览**；用目标表面快照重建约束+当前射线求交；成功 → `locked(new)`（label/预览立即变）；失败 → 保持 `switching`、`preview`/`snapResult`/`anchorRawCandidate`=null、原因 note、选点禁用（绝不保留旧坐标作为新结果）；可重试（刷新/切其他目标）或解锁回 AUTO；旧目标不在当前 options 时仍保留目标表面快照重试 |

- 切换目标集 = 当前有效 options 中与锁定/切换目标**成员 displayIndex 重叠 <50%** 的其它面；单面锁定无切换器。
- 稳定关联：动态 id/层可能复用/重排；label 与切换目标按成员重叠匹配；锁定身份为世界几何 key（`lock-质心_法线_patch半径` 舍入），不保存屏幕坐标、不把候选数组下标/动态 id 当唯一身份。
- 约束几何：PCA/Jacobi 最小二乘平面；RMS 阈值 `fitResidualToleranceMeters*(1-minFitQuality)`（默认 .04 m）；射线 `t>0` 且交点面内距质心 ≤ `patchRadius*1.15 + .02 m`；anchor=距交点最近的锁定成员源点；residual=anchor→交点距离；`model=plane`、`confidence=目标 score`。局部平面假设（非曲面/RANSAC；粗糙/曲面目标可能锁定或切换失败并提示）。
- 射线：`cameraWorldPositionSource` + `cameraForwardSource`（第一人称/飞行=眼点+视线；轨道=相机位置+视线穿 pivot；**轨道 pan 平移未做屏幕反投影补偿**，为已知限制）。

### 21.2 确认 / 快速点击

- `_confirmMeasurePoint`：特征优先（P2 原样）→ 表面管理态（`mode != auto || hasReliableSurface`）fresh `updateFromController` 后仅取 `preview.result`（AUTO=当前自动/人工表面 anchor；LOCKED=锁定平面∩当前射线；SWITCH 成功=新面最新交点；失败=null）；无预览→hint+不添点，**不回退 raw** → 原 `_addMeasurePoint`（草稿/重复/记录/工具逻辑不变）。仅 AUTO 且**无可靠表面**保留旧 fresh raw 回退（显式 `无可靠表面`，不存在表面约束可绕过）。
- `_onMeasureTapAt`：feature 或表面管理态 → 直接 `_confirmMeasurePoint()`（与十字准星选点同路径/结果；锁定后画布有更近 raw 前点也不绕过）；仅 AUTO 无可靠表面且无特征保留旧 28px raw 捷径。
- `PcdMeasureConfirmFab.enabled`：表面管理态无 reliable preview → false（灰、onTap null）；原因显示在 `measure-surface-note`。

### 21.3 UI

- `measure-lock`：AUTO 可靠表面=`锁定`；LOCKED/SWITCH=`解锁`；特征/raw 回退隐藏。
- `measure-candidate`：`已锁定 · 表面 i/N` / `切换失败 · 表面 j/N` / 成功后 `已锁定 · 表面 j/N`；AUTO 同 v0.41；单面 `已锁定 · 表面 1/1` 无 prev/next/auto。
- note 原因：`准星已移出锁定表面范围` / `准星射线与锁定表面平行` / `准星未指向前方锁定表面` / `表面拟合质量不足，无法锁定` / `目标表面拟合质量不足，无法锁定` / `目标表面不在当前候选范围内`。
- 有预览：主屏成员青点/雷达/标签；aux center=preview.result.position、当前成员青环、其他有效面橙环（排除当前预览面）；无预览：无表面 overlay/环/标签、aux 隐藏，仅保留十字。
- AUTO `自动` pill 仅 manual 覆盖；LOCKED/SWITCH 无 auto pill（用解锁回 AUTO）。

### 21.4 边界

- **释放/失效**：进入/退出测量；切换测量工具；修改/清除/取消选区；切换体积方法/高度基准；PCD 重载（`_load` 起始 reset；`invalidateLock(reason)` 单测 → AUTO+reason）。
- **保留**：相机模式切换、进入/退出飞行、飞行移动/转向、轨道旋转；清除草稿、撤销、删除记录；切换特征点/回准星（service 保留，特征临时覆盖预览/确认；回准星后刷新恢复）；窗口/布局/漫游灵敏度等。
- 锁定表面不在当前 options：**不算失效**（世界约束仍在，label 保留最后值，按射线求交；离开 patch 只令 preview=null 不解除锁定）；数据/选区/工具/退出才失效。

### 21.5 测试

- `test/picking/surface_snap_service_test.dart` 12 项：约束几何/射线；跨准星、相机移动；新前候选不跳（label 表面 2/3、稳定 ID、可切换 2）；有效切换/单面/解锁；manual 后表面锁定→解锁回自动；出 patch 无预览+原因；粗糙目标切换失败→SWITCH 无 preview/snap/old 坐标；invalidate/reset。
- `test/files/pcd_measure_test.dart` +3（共 17）：锁定后表面→快速点击画布→第 2 点；解锁自动前→0.600 m（不绕过锁定）；粗糙目标切换失败→`切换失败 · 表面 2/2`+原因、选点禁用、aux 隐藏、解锁恢复；有效后表面切换 label/aux 更新；单面锁定扩展。
- 全量 **579 pass**、picking **80**、measure **17**、analyze clean、format 143。


---

## 22. v0.43 第五阶段：表面约束下的局部平面几何吸附 + 原始点回退

> 证据：[p2-24-surface-geometry-snap](../docs/evidence/phase2/p2-24-surface-geometry-snap/README.md)；精度：[accuracy-report](../docs/evidence/phase2/p2-24-surface-geometry-snap/accuracy-report.md)。仅用于 **LOCKED/SWITCH 锁定表面**；AUTO 仍为表面 anchor；不重写测量业务层；不承诺固定毫米精度。

### 22.1 局部拟合与质量门（`surface_geometry_snap.dart`）

1. 以锁定约束的粗平面/patch/质心为参考；根据锁定表面成员最近邻中位间距 `memberSpacingMeters`，局部半径 `clamp(max(.16, 1.8×spacing), .16, .75)`；取成员中到粗命中**面内距离**≤半径者为局部支持点；不足 `minSupportPoints=4` 时半径×1.5 重选一次，仍不足 → `insufficientLocalSupport`。
2. 局部 PCA 平面（协方差+Jacobi，最小特征向量=法线）：得到质心/平面中心、单位法线、`fittingError`=RMS、max residual、supportPointCount。
3. 质量门（默认）：`rms≤.035 m` 且 `maxResidual≤.085 m`（噪声/曲面/边缘）；面内二维 std ≥.015 m 且凸包面积 ≥.003 m²（共线/过窄退化）；射线-平面 `|dir·normal| ≥ .18`（≈10.4°，近并行）；对**局部平面**求交（t>0）；交点须在局部支持点凸包内且边界净距 ≥.008 m（边缘/外推保护）；交点距最近支持点 ≤.30 m（防稀疏凸包内大空洞外推）。
4. 置信度（7 因子，非仅残差）：`confidence = .22·support + .18·residual + .15·distribution + .15·density + .12·boundary + .10·incidence + .08·proximity`；support 按 `(count-4+1)/(16-4+1)`，residual=`1-rms/.035`，distribution=`sqrt(hullArea)/.32`，density=`1-meanNN/.25`（下限 .05），boundary=`edgeClearance/.05`，incidence=`(sin-.18)/(.82)`，proximity=`1-nearest/.30`。置信度用于报告/诊断（并通过单测验证各因子）；当前不参与硬门控/自动回退决策。
5. 结果：`GeometricPickResult.computed(position=局部平面∩射线, kind=planeProjection, snapType=planeSnap, surfaceId=稳定 lock key, model=局部 PlaneModel, fittingError=RMS, supportPointCount, confidence=多因子 total, residualMeters=anchor→交点距离)`；anchor=距交点最近的锁定成员源点。

### 22.2 GeometricPickResult（v0.43 字段）

- `position` 最终源坐标；`surfaceId`（LOCKED/SWITCH=`lock-…` 世界几何稳定身份；AUTO=当前 option id）；`snapType`：`planeSnap` / `lockedRawFallback` / `surfacePoint`（AUTO）/ `planeProjection`（phase4 兼容）/ `rawPoint`；`confidence`；`fittingError`（RMS，几何；回退/AUTO null）；`supportPointCount`（局部支持数；回退=1；AUTO null）；原 `kind/model/residualMeters/anchorRawCandidate` 保留。

### 22.3 回退（只在当前锁定表面，不切面）

- 触发：局部支持不足、退化/共线、残差过大（曲面/边缘/噪声）、夹角过小/平行、在后方、出锁定 patch/局部凸包/近边、距支持点过远、无射线等。
- **原始点回退**：从当前锁定约束的原始成员（`constraint.surface.rawCandidates`）中取距射线最近、在射线前方的点；仅当射线距离 ≤ `.12 m` 时可靠 → `GeometricPickResult.rawPoint(... snapType=lockedRawFallback, surfaceId=lockKey, surfaceCandidates=[locked surface], supportPointCount=1, confidence=.2+.6×(.12-dist)/.12)`；结果 position=该原始点源坐标；`SurfaceSnapState.isRawFallback=true`，`snapNotice='原始点回退：<几何失败原因>'`；HUD note 显示（UI 测试）；`选点` 用该原始点；不自动切换表面。
- **明确失败**：无原始点或最近距离 > .12 m → `preview=null`、`snapResult=null`、`anchorRawCandidate=null`；`previewIssue`：出支持范围/近边/过远→`outsideLockedPatch`，局部不足→`insufficientLocalSupport`，退化→`localGeometryDegenerate`，残差→`localFitResidualTooHigh`，近并行→`rayIncidenceTooShallow`，平行/后方/无射线保原；`previewErrorMessage='几何吸附失败：<原因>；原始点回退不可靠（…）'`；`选点` 灰禁；**仍 LOCKED、auto 推荐不变、不切其他表面**；解锁 → AUTO。
- 锁定成功（`lockSurface`）需全表面约束 RMS ≤.04 m 且 `_lockedAttempt` 有可靠预览（几何或合格原始点回退）；否则不锁定 + hint。SWITCH：目标约束 RMS 门仍先执行（rough 目标仍 `切换失败`），之后几何/回退；成功 → LOCKED(new)（几何或回退预览），失败 → SWITCH 无旧坐标；不切回旧表面。
- AUTO：不启用局部几何吸附（仍是自动/人工表面 anchor）；无可靠表面旧 raw 回退、P2 特征确认仍为显式保留例外。

### 22.4 UI

- 几何成功：HUD 同 phase 4（`已锁定 · 表面 i/N`），note 为空；预览/aux center=局部平面∩射线，主屏青点/雷达仍显示锁定表面成员。
- 原始点回退：HUD 仍 `已锁定 · 表面 i/N`；`measure-surface-note` = `原始点回退：<原因>`（如 `局部拟合残差过大…`）；aux center=回退原始点；`选点` 用该原始点。
- 明确失败：note=原因文本、`选点` 灰禁、无表面预览/aux；仍显示锁定与解锁；不自动切面。
- 测试：v0.43 widget 显示点云降采样后 bump（±.06）：全局 RMS≈.039<.04 锁定，局部拟合失败 → 回退提示/aux=原始点/选点成功/解锁 note 消失。

### 22.5 精度（不承诺固定毫米）

- 合成：48 配置×12 样本；无噪声全视角误差≈0；噪声↑、间距↑、sinθ↓ → 误差↑（按 1/sinθ 放大）；示例：d=.02/σ=.01/sin1 med .34mm；d=.10/σ=.02/sin1 med 6.3mm，sin.25 p95 38.9mm；仅 d=.05/σ=.02/sin.25 拒绝 2/12。
- 实际 PCD（0.26、0.21；各 14 锚点×3 视角；0.6m 大邻域参考平面自参照，参考 RMS≈9.6–10.3mm）：几何中位 1.4–9.0 mm，原始最近点 4.8–9.0 mm；sin=.25 时几何 5.3/9.0 mm，0.21 样本略差于原始点（4.8mm）；几何不是所有视角都优于原始点，实际误差含参考面噪声；需外部标定/靶标验证真实精度。
- 默认阈值/权重为启发式；仅局部平面（不做曲面/角点/圆柱）；未真机/性能基准；轨道 pan 射线与旧 raw 回退例外同前。

### 22.6 测试

- `test/picking/surface_geometry_snap_test.dart` 9 项（稠密、稀疏 4 点、倾斜 30°+三视角、σ=.01/.02 噪声、退化共线/3 点、service 稠密 planeSnap 字段、bump 回退、边缘回退+远处明确失败、近并行回退）；`surface_geometry_accuracy_test.dart` 2 项（合成/实际）；`pcd_measure_test.dart` +1 v0.43（共 18）。
- 全量 **591 pass**、picking **91**、measure **18**、analyze clean、format 146；phase-4 单测 `snapResult.model` 断言更新为局部 `PlaneModel`（kind 仍 planeProjection、position 仍射线∩平面、rough 切换失败/quick tap 同选点不变）。


---

## 23. v0.44 第六阶段：新旧选点系统完整集成与回归

> 证据：[p2-25-pick-system-integration-regression](../docs/evidence/phase2/p2-25-pick-system-integration-regression/README.md)（新旧对照、模块职责、完整调用链、兼容表、状态一致性、性能、精度遗留、旧路径移除结论）。不新增复杂算法；测量业务层未重写；精度问题沿用 v0.43。

### 23.1 统一入口（所有普通入口同一 service）

- **刷新**：`_refreshMeasureCandidates` 仅一次 `SurfaceSnapService.updateFromController(force:false)` → 一次 `collectPickCandidatesAt`（全 display；选区/pose 过滤；budget 500k；cap 512）→ 同 pool 分组/auto/锁定预览 + legacy raw fallback 候选（inner/depth/screen 排序、cap12）；页面不再调用 `pickCandidatesAt`（去掉第二遍全 display 扫描）。页面 `_measureCandidates/_measureCandidateIndex` 仅作显示镜像，与 `SurfaceSnapState.rawCandidates/rawCandidateIndex` 同步；非 picker 工具不扫描。
- **候选切换 / 换一个**：`_cycleMeasureCandidate` → 特征循环 | surface `selectNextSurface` | raw `selectNextRawCandidate`（service 拥有选中，`rawSelectedDisplayIndex` 对账：同视图/换一个后保留；消失→最近项；显著相机/枢轴移动→重置到新准星最近候选）。raw 列表/循环仅在 `AUTO && options.isEmpty && rawCandidates.isNotEmpty`（`isRawFallbackMode`）有效；可靠表面/LOCKED 下 `select*RawCandidate` 返回 false。
- **表面切换/锁定/解锁**：`_selectNext/PreviousSurface` → service；`_toggleSurfaceLock`（AUTO→force fresh→`lockSurface`；LOCKED/SWITCH→`unlockSurface`）；`可切换`、label、目标/顺序全由 service。
- **确认**：`_confirmMeasurePoint`：特征优先（显式几何特征，原分支）；否则 `priorRevision=_surfaceState.revision` → `updateFromController(force:true)`（绕过缓存）→ **版本守卫** `fresh.revision<=priorRevision` → `选点结果已过期，请重试` 不提交；`fresh.preview != null` → `_addMeasurePoint(preview.result.position)`；else `fresh.isRawFallbackMode` → `_addMeasurePoint(fresh.selectedRawCandidate.sourcePosition)`；else 表面管理失败原因 hint / 无可靠表面空 raw 的 `无候选点`；不添点。**无任何页面 raw 直取分支**。
- **环绕快速点击**：`_onMeasureTapAt` 始终 `_confirmMeasurePoint()`（与准星选点同 service/fresh/约束/raw/版本）；旧 28px tap 位置原始点捷径删除；飞行模式仍由 look 层吞 tap，用选点 FAB。
- **P2 特征优先级**：`_pickMode`：feature > surfacePreview > surfaceUnavailable > rawFallback > none；特征模式 `_uiPreview = null`，overlay/aux/雷达/标签只用特征点（修复 v0.43 锁定态下特征模式泄漏 surface preview 的 bug）；`_surfaceModeActive=false` 隐藏 lock；service 的 LOCKED 状态/约束原样保留；特征确认不动约束，确认后 feature 清空 + immediate refresh 恢复锁预览；`回准星` 同；特征为显式几何选择，不属普通 raw 旁路。

### 23.2 状态一致性

- `SurfaceSnapState.revision`：真实 `_buildState`（每次 `_update`/强制 refresh/lock/unlock/switch 等重算）递增；raw 选择 `withRawSelection` +1；tiny-motion 缓存命中不变。`confirm` 强制 fresh 并要求 `fresh.revision > priorRevision`；旧预览（90ms debounce 未触发）不会被提交；stale 测试：移动准星 D/E 后不等防抖立即确认，使用 D/E 最新结果（C→D→E 长度正确；若复用旧 D 则重复无结果）。
- raw 选中的对账与重置见 §23.1；表面 ID/层重排：稳定世界 key + 成员重叠≥50% 关联（v0.42/v0.43 测试保持）；锁定离开支持 → preview null+原因（仍 LOCKED）；重载 → `_invalidateMeasurePicksForReload`：取消 timer、reset service/feature/aux/features/镜像、清草稿/提示（records 保留）；选区 actions/工具切换/退出 → reset；相机模式/飞行 → 保留 lock + 新射线重算；数据重新加载后 `_lastView` 清空、`force` 确认。
- 90ms 防抖期间 UI 旧预览仅显示；`选点`/快速点击不读旧镜像或缓存预览。非 picker（OBB/自动高度场等）刷新短路，不扫描/不更新 service。

### 23.3 性能（Windows 桌面测试 VM，合成大点云；非真机）

- 121,225 源点（局部 35×35 y=0 平面 + 120k 远景随机点）→ display **117,579**；viewer 800×360；snapRadius 16；pool 512、validOptions 3、raw 12、局部平面 n=41。
- 强制全量刷新（单次全 display 扫描+分组+AUTO）：中位 **11.40 ms**（max 81.10，n=6，含一次 JIT/GC 峰）；同视图 tiny-motion 缓存 **2.92 µs/次**（n=100，revision 不变，0 扫描/0 分组/0 拟合）；confirm force 中位 **12.22 ms**（max 20.80）；显著相机移动 cache miss 中位 **9.80 ms**（n=3）；LOCKED 几何强制刷新中位 **11.65 ms**（max 12.49，n=5；planeSnap，support=9，fittingError≈0，confidence=.764）。90ms debounce 理论 ≤11.1 次/s，桌面预算充足。
- 优化：单次扫描；`_ViewSignature` tiny-motion 缓存（数据/选区/参数一致且眼<0.5mm、视角<0.09° → 返回旧 state；confirm/lock force 绕过）；90ms debounce；aux range/features 按 key 缓存、aux widget 局部缓存；无 build 期重型计算；锁定模型/成员间距缓存；局部几何只在 LOCKED/SWITCH。
- 未单独微基准 aux 刷新；未真机/长期稳定性/不同设备测试。详见证据 §7。

### 23.4 兼容性 / 测试 / 旧路径

- 兼容：长度、角度、面积、高度场三点基准、OBB/特征、选区过滤、撤销/清除/草稿、结果展示/完成全部原测试通过；新增可靠表面多工具（角度 45.0°、面积 0.040 m²）；特征+锁定优先级；raw 快速点击=选点等价；旧预览过期。`_addMeasurePoint`/测量计算/记录代码未改。
- 新增测试：`surface_pick_integration_test.dart` 3（raw 同 pool/排序/cap12、displayIndex 对账/消失重置、可靠表面/锁定禁用 raw、revision/grouping 清 raw）；`pcd_measure_test.dart` +4（共 22）；`surface_pick_perf_test.dart` 1。全量 **599 pass**、picking **95**、measure **22**、analyze clean、format **148**。
- **旧直接路径**：生产 `lib/ui`、`lib/picking` **零 `pickCandidatesAt` 调用**；旧 API 仅保留为低层兼容/测试（`viewer_measure_candidates_test`、`viewer_pick_pool_test`、部分旧测量测试直接调用它断言）；raw fallback 由 service 从同一 pool 统一提供。**可以安全移除生产旧直接点选路径**；本次未删 API 以兼容旧测试/外部调用，建议迁移这些直接调用测试后再删除/弃用 `pickCandidatesAt`。详细清单见证据 §9。
- 未解精度：局部平面 only（无曲面/边/角点/圆柱）；实际样本参考平面自参照（~10mm）、浅视角几何可劣于原始点；无固定毫米承诺；轨道 pan 未反投影；无外部标定/真机验证。


### 23.5 后续 v0.45：测量「特征」按钮移除

用户 2026-12-28 23:13 要求去掉测量 HUD 的「特征」按钮。v0.45 已从 `pcd_viewer_page.dart` 移除 `measure-feature`（特征/回准星）及 P2 特征选点模式（`_featurePick/_pickFeatures/_ensurePickFeatures/_toggleFeaturePick/_cycleFeaturePick/_applyFeaturePick/_resetFeatureState`、确认 feature 分支、循环分支、aux/overlay features 入参、`_pickMode.feature`）。现在 `_pickMode` 优先级为 surfacePreview > surfaceUnavailable > rawFallback > none；测量入口仅剩准星 `选点`、环绕快速点击（=选点）、`换一个`（raw fallback）、表面 `上一个/下一个`、锁定/解锁。`lib/measure/pick_features.dart` 与 `PcdPickAuxViews.features/activeFeature` 可选 API 作为未接线代码保留；OBB 体积/其它测量工具未动。对应测试：删除 v0.38 特征选点与 v0.44 特征优先两个 widget 测试，新增 v0.45 特征按钮缺席测试；`pcd_measure_test.dart` 22→21 项，全量 598；详见证据 `p2-26-measure-hud-fast-pcd-polish/README.md`。选点/锁定/几何/回退业务逻辑未变；精度遗留问题同 §22。

### 24. v0.49 稳健平面锁定（当前生产路径）

- 生产 `SurfaceSnapService.lockSurface` 和表面切换不再直接对整组做普通 PCA，而是使用 `SurfaceLockConstraint.tryFromSurfaceRobust`；旧 `tryFromSurface` 仅为底层几何/精度测试兼容保留。
- 新 `RobustPlaneFit`：确定性 RANSAC（固定种子、≤768 假设），默认内点阈值 .03 m、最少 4 点、内点比例 ≥60%、内点 RMS ≤ .03 m；平面假设须距锁定种子 ≤ .12 m；同时用面内 0.10 m 覆盖格数与内点数量共同评分，防致密小点簇压过宽平面；对内点做 3 轮分类/PCA 精修，并检查面内最小展布 ≥ .015 m、覆盖至少 4 格。
- 页面/服务仍通过 16 px 候选池选择表面，但点“锁定”或“切换”时若持有查看器控制器，会从**完整 display 点集**按目标锚点重新取局部球 patch：半径=`clamp(spacing × 4, 0.25, 0.50 m)`，不受 25k/300k 渲染 LOD 或 512 候选上限限制，仍尊重当前选区与显示密度（`localPickCandidatesAroundSource`）。
- 锁定 `SurfaceCandidate` 只包含内点（含平面模型、内点成员、内点 displayIndex）；预览、确认和 raw fallback 都使用这份内点快照。原选中组的 displayIndex 另存为 `SurfaceLockConstraint.associationDisplayIndices`，标签/切换重叠匹配继续按原组；`SurfaceSnapPreview.associationDisplayIndices` 令 UI “其它表面”过滤一致。
- 失败的锁定/切换原因现在带具体拟合诊断（内点比例、覆盖、RMS 等）。成功约束提供 `inlierRatio / inlierCount / inputCount / coverageCells / p95ResidualMeters / planeRmsMeters / planeMaxResidualMeters`；AUTO/LOCKED/SWITCH 状态机、世界平面求交、稳定 identity、raw 回退语义保持。
- 行为变化：局部小凸起不再把健康平面拉坏或触发 raw 回退，而是以内点平面成功锁定；粗糙棋盘/随机非平面仍拒绝；明显双面混合取主导一致平面，无法达到比例/RMS/展布门时明确失败，不取平均斜面。
- 测试：`robust_plane_fit_test.dart` 6、`local_patch_query_test.dart` 1；全量 **624 pass**、picking 102、analyze clean、format 153。限制：仅局部平面，阈值需真机标定；AUTO 初始候选分组逻辑不变；本轮未推送 GitHub。

### 25. v0.50 拟合质量分级（当前生产路径，先用于测试）

- 新增 `PlaneFitQuality`（高/中/低）与 `kRobustPlaneFitTiers`：高 ±3 cm / 内点≥60% / RMS≤3 cm；中 ±5 cm / ≥55% / ≤4 cm；低 ±8 cm / ≥55% / ≤5 cm。`RobustPlaneFit.fitGraded` 先以最紧带宽定位并精修平面，然后逐档用同一平面重分类残差、算比例/RMS/覆盖/展布；平面/质心不因档位重拟合。严格单档 `fit` 保留给旧兼容/底层测试。
- 生产 `SurfaceLockConstraint.tryFromSurfaceRobust` 走分级；约束保存 `quality / qualityThresholdMeters / inlierRatio / inlierCount / inputCount / planeRmsMeters / coverageCells`，新增 `qualityNote`。旧 `tryFromSurface` 的 quality=null，不显示等级。
- `SurfaceSnapService` 的锁定/切换 RMS 检查改用 `_withinLockRms`：有 quality 的约束由分级自身门限保证；旧全点约束仍用 4 cm。失败信息带每档诊断。
- `SurfaceGeometrySnapper` 对分级约束按档调整局部 PCA 门：`maxFitRms = max(3.5cm, 带宽)`、`maxPointResidual = max(8.5cm, 带宽×1.5)`，confidence residual 因子使用同一上限；高等级/旧约束不变。测量 HUD 在锁定且可预览时持续显示 `拟合质量：中（5cm内 66%，RMS 2.5 cm，…）`，解锁后消失；raw 回退提示并列。
- 行为：7 cm 厚地面按低档锁定并通过几何吸附；旧 5/9 主导层用例按中档通过，切换失败夹具改为 8/8、16 cm 间隔；50/50 或 54/46 的 16 cm 双层、随机、共线仍被拒绝；4 cm 双层若全部落在 3 cm 带内会判高，等级不是总厚度检测器。
- 测试：`robust_plane_fit_test.dart` +4、`surface_geometry_snap_test.dart` +1、`pcd_measure_test.dart` +1；全量 **630 pass**、picking 107、analyze clean、format 153；本地 debug APK 成功；未真机、未提交/推送。证据 `docs/evidence/phase2/p2-31-plane-fit-grading/README.md`。

### 34. v0.59 漫游自由旋转（当前生产路径）

- **视角状态**：漫游相机不再使用 `_flyYawDeg/_flyPitchDeg` 球面参数，改为 `_flyForward/_flyUp` 两个正交方向向量（`point_cloud_viewer.dart`）；`_freeFlyPoseFromOrientation` 由 `right=forward×up` 构造 `ViewerCameraPose`。
- **拖动**：`freeFlyLookBy(deltaYaw, deltaPitch)` 无角度 clamp；yaw 绕当前世界 up 旋转 forward/up，pitch 绕当前局部 right 旋转 forward/up，Rodrigues 更新后重新正交归一化。因此可连续越过正上/正下与 ±180°，不会在 ±85° 停住；`_flyEntryForward/_flyEntryUp` 用于复位。
- **兼容 getter**：`freeFlyYawDegrees/freeFlyPitchDegrees` 由 forward 反算，普通姿态下继续供 `locked_region_pick_test` 的夹具使用；实际姿态以向量为准，倒置后的 pitch getter 只为主值。
- **验证**：`pcd_measure_test.dart` 漫游测试新增 200° 往返断言（forward.y/up.y 与 Rodrigues 期望一致、-200° 回到 entry）；measure 29、locked_region 2、picking 116；全量 665、analyze clean、format 157、debug APK 成功；未真机、未提交/推送。证据 `docs/evidence/phase2/p2-40-free-fly-rotation/README.md`。

### 33. v0.58 密度上限均匀抽稀与截面记录（当前生产路径）

- **Post 配额**：`PointCloudRenderScheduler.update` 在 `chunks.hierarchicalSampling` 且可见候选超过预算时改走 `_assignDensityCapQuotas`。先对可见 `_candidateCounts` 二分查找最大统一上限 `T`，满足 `Σmin(count_i,T)≤limit`；然后每块 `q_i=min(count_i,T)`，零头由仍高于上限的密集块逐块 +1 分配（≤1 点差）。低于上限的稀疏块全部保留，高于上限的密集块统一降到同一密度上限；块内仍取 `samplingOrder` 的空间层级前缀。全量/未超预算走原快路径；live 哈希比例路径不变。
- **入口与影响**：该分支只作用于 post smoothing budget，默认流畅 300k；完整模式/数据/display/picking/量测/Focus 全量；原生和 `uniformInteraction` 快捷路径未改。
- **截面记录**：`_activeTool == section` 时右下 FAB 显示「记录」/`bookmark_add_rounded`，`onPressed` 仍走 `_calculateActiveTool` → `_recordSection()`；后者直接读取实时 `_sectionPreview` 添加 `MeasureRecord`，无预览才提示「截面无点」。体积保持「计算」。
- **测试**：scheduler 新增 `v0.58 density cap keeps sparse chunks whole...`（3/100/100 点，预算53，稀疏3全部保留、密集各25）；3×27 预算30 仍每块10；measure 测试断言截面 FAB 文案「记录」、切换体积为「计算」。全量 665、picking 116、controller 34、chunk 14、page 28；analyze clean、format 157、debug APK 成功；未真机、未提交/推送。证据 `docs/evidence/phase2/p2-39-density-cap-section-record/README.md`。

### 32. v0.57 非完整显示均匀稀疏、先选工具与边缘 HUD（当前生产路径）

- **显示采样**：post 模式 chunk 的 `samplingOrder` 仍是八叉树 BFS，但每层改为最深坐标位优先的位反转顺序，并用互补八分体顺序（0,7,4,3,2,5,6,1）轮转；部分层前缀先分散到多个粗八分体、继而覆盖每个轴的上下半区。调度器在 `chunkManager.hierarchicalSampling` 下给每个可见非空 chunk 至少 9 点覆盖基数（预算足够时）：根最近点 + 八个八分体各一点，之后按剩余预算比例加密。live mapping 继续用稳定哈希与单点基数；默认流畅上限恢复 300k，完整模式全量。显示预算只影响提交索引，测量/选区/picking/Focus 仍读取完整 `displayIndices`。
- **测量流程**：`_measureToolChosen/_measureToolChooserOpen` 控制两阶段。进入测量先显示五工具选择器；`_measureToolReady = measuring && chosen && !chooserOpen` 是 overlay/准星/雷达/FAB/参数 HUD 的统一门控。未选工具关闭退出测量；已选工具点「切换工具」→关闭选择器会返回原工具并保留草稿及原窗口开合；选不同工具才清空草稿。返回键同样先处理选择器。
- **锁定与精度**：两者移到 x≈10 的最左竖栏（雷达下方），精度仍只在 AUTO、且 `_surfaceModeActive` 时显示；切换工具和吸附也在该栏。非选点工具时 overlay 不绘制雷达，左栏只保留切换工具；旋转中心仍在中央状态列与右上控件之间。
- **工具 HUD**：截面参数拆分到左下两张独立卡片（轴/厚度/移动；位置/点数/±），计算保留右下 FAB；体积拆分“方法/范围/基准”和“网格/顶部/三点进度”，高度场三点选点（`_measurePickerActive`）时左栏变长，卡片左缘移到 150 且可用宽度收缩后自动换行；面积完成后「完成」同样避开左栏。窗口只保留相机、结果、撤销/清空/退出、记录。
- **验证**：chunk manager 14、scheduler 13、`pcd_measure_test.dart` 29（含未选工具门控、截面操作不遮画布中心、切换器返回原工具、体积卡与左栏不重叠）；全量 664、picking 116、controller 34、page 28；analyze clean、format 157、debug APK 成功；未真机、未提交/推送。证据 `docs/evidence/phase2/p2-38-hud-tool-flow-uniform-sparse/README.md`。

### 31. v0.56 雷达候选随准星、可移动截面框与事后均匀稀疏（当前生产路径）

- **雷达随准星**：`SurfaceSnapState.poolCandidates` 保存 latest 准星候选池；`_measureRadarView` 在表面模式使用该池并合并当前活动锚点（按 displayIndex 去重），raw fallback 保持原列表。页面除 controller listener 外监听 `camera`，仅当 `_measurePickerActive` 时按 90ms 节流刷新候选（`_onMeasureCameraChanged`），拖动手势中也会更新雷达；动画/绘制仍按实时投影。新增平移后候选变化的 widget 测试。
- **HUD**：中央状态列限宽；`measure-lock` 移出列，定位在雷达右缘与中央列之间；`measure-pick-pivot` 移出列，定位在中央列与右上角控件之间（窄屏图标模式）；中央列只保留状态/精度控件。新增 800×360 几何位置断言。
- **截面**：截面框由全显示点云三轴包围范围生成四角（overlay 画框+中心手柄）；`measure-section-move` 进入后全屏手势层支持沿截面轴屏幕投影拖动、或点击最近显示点定位；位置限制在轴范围，实时重算，计算严格使用新位置；原 +/- 与厚度、凸包面积保留，飞行模式不能拖动。v0.36 回归覆盖框四角、拖动后位置>1.0m、新记录不再 X=1.000。
- **事后 PCD 均匀稀疏**：post 模式 `ChunkManager` 启用每 chunk 八叉树 BFS 采样顺序，chunk 配额前缀在静态/手势都先铺满粗尺度再加密；live 仍哈希；默认流畅上限 150k（原 300k）；数据/picking/测量全量。新增层级前缀覆盖所有八分体的单测和 post/live 开关测试。
- **验证**：全量 **658 pass**、picking **116**、`pcd_measure_test.dart` **27**、controller **34**、chunk manager **11**、scheduler **12**、page **28**、analyze clean、format 157、本地 debug APK 成功；未真机、未提交/推送。证据 `docs/evidence/phase2/p2-37-radar-hud-section-uniform/README.md`。
- **限制**：雷达候选 11Hz 节流；HUD 按宽度布局极窄屏用图标；截面轴对齐、框跨全范围、面积为薄片凸包、移动时占单指拖动；层级采样不改变 chunk 点数配额，构建耗时未量化。

### 30. v0.55 准星射线修正与点选旋转中心（当前生产路径）

- **选点根因**：自由环绕平移后，绘制投影包含 `camera.translation`，但 `SurfaceSnapService` 的 `CameraRay` 仍旧来自 `cameraWorldPositionSource/cameraForwardSource`（只由旋转+pivot 决定），所以屏幕中心已经平移过的平面仍被旧射线指向 pivot，表现成选到坐标轴/旧旋转中心与平面的交点；旧 `_ViewSignature` 也未包含平移。
- **准星射线**：`PointCloudViewerController.cameraRayThroughScreen(screenPoint)` 对 `_buildProjectionMatrix()` 求逆，在投影深度 z=0 和 z=1 反投影两点得到真实方向；第一人称/free-fly 原点用真实相机位置，Orbit 原点沿射线后退 `max(orbitDistance,3m)`。`updateFromController` 的 `CameraRay`、`CameraDepthAxis`、`_viewSignature` 统一使用该射线（中心射线）。选点仍使用锁定 region 成员过滤+最近真实点，不产生投影点。测试覆盖正交/透视平移及锁定区域平移后的选点。
- **点选旋转中心**：新增 `pivotPickMode` / `beginPivotPick` / `cancelPivotPick`；激活后 `PointCloudViewer.onTapUp` 优先消费下一次单击到 `pickPivotAt`，不触发宿主/测量 tap；`onDoubleTapDown` 在模式内关闭。命中最近显示点（屏幕 30px）后设置 pivot 并退出；失败保持模式；取消、加载/清空/新实时会话、选区模式、归零均清除。入口：地图工具 `viewer-pick-pivot` 与测量 HUD `measure-pick-pivot`（仅自由 Orbit），原双击与 `viewer-reset-pivot` 保留。
- **验证**：新增 4 项（controller 正交/透视平移射线；picking 锁定区域平移后选点；widget 单击设中心并消费宿主 tap；measure HUD 入口）；全量 **654 pass**、picking **116**、`pcd_measure_test.dart` **25**、controller **33**、widget **10**、analyze clean、format 157、本地 debug APK 成功；未真机、未提交/推送。证据 `docs/evidence/phase2/p2-36-crosshair-ray-pivot-pick/README.md`。
- **限制**：旋转中心按当前显示点选取（30px 内），不选空白、不做数字输入；第一人称/free-fly 不提供独立 Orbit 中心；准星射线基于实际投影矩阵，未做 1GB 性能专项。

### 29. v0.54 多平面切换、锁定后局部真实点吸附、实时慢启动（当前生产路径）

- **多平面候选**：测量分组启用 `PlanarPatchSplitter`（其余通用分组默认关闭）：对空间簇提取主平面，余点若形成法向差 ≥18° 的第二平面且两组均 ≥12 点/≥12% 原簇，则拆分为独立 SurfaceCandidate 并递归最多 4 次；平行层不拆。墙面/地面拐角因此出现 `表面 1/2`、`表面 2/2`，UI 的上一/下一/自动可切换；手动选择由 SurfacePickService 按成员重叠保持。
- **锁定服从选择**：`SurfaceSnapService._fitLockSurface` 先对所选手动/自动表面做组内 PCA 参考平面，过滤局部球候选到该平面 `max(6cm, spacing×1.25)` 范围内，再运行稳健 RANSAC/PCA 与连通区域；避免邻面点更多时锁定又选回邻面。质量分级、HUD 区域统计与后续网格路径不变。
- **锁定后点吸附**：`_planeMemberAttempt` 在已有 region 上增加局部支撑查询：以射线-平面交点为中心、半径 `max(锁定半径, 2×region.cellSize)`（0.05–5m），读取完整 display 的局部候选并按 region 成员过滤；世界近距门 `max(0.15m, spacing×2.5, region.cellSize×1.5)`。即使 16px 准星池为空，只要区域内有点仍吸附最近真实成员；无点时仍提示，不做平面投影/跨面回退。
- **实时慢启动**：仅实时建模启用；新会话显示点超过 1200 后，静态提交预算以 smoothstep 用 6s 增长到 25k（100ms tick），只限制提交渲染，source/display/测量/选区/颜色仍全量；新提交点沿用淡入。`beginLivePreview` 重新武装，静态事后 viewer 与未启用嵌入不变。
- **验证**：新增 3 项平面拆分纯测试、1 项锁定区域候选池为空吸附测试、2 项服务手动选面/较小平面测试、1 项 widget 墙地切换测试、2 项慢启动纯策略测试、1 项 controller 慢启动测试；全量 **650 pass**、picking **115**、`pcd_measure_test.dart` **24**、controller **32**、analyze clean、format 157、本地 debug APK 成功；未真机、未提交/推送。证据 `docs/evidence/phase2/p2-35-plane-switch-picking-live-ramp/README.md`。
- **限制**：拆分只针对显著的平面（≥12点/12%、≥18°）；小第二平面仍合并；曲面可能被拆分。锁定后选点仍是局部真实点，不生成点；慢启动只影响首段提交预算，稳态仍 25k，未做 1GB 性能专项。

### 28. v0.53 连通平面区域约束、区域重拟合与连续平面网格（当前生产路径）

- **连续性约束**：锁定生产质量档后，不再把“到无限平面距离在带宽内”的全部点都当区域。`ConnectedPlaneRegionFitter.fit` 在完整 display 点集上按残差带宽筛选、投影到平面二维占用格，从种子最近占用格做 8 邻域 BFS，只保留种子连通分量；再用连通成员迭代重拟合平面（默认 2 轮），返回 `ConnectedPlaneRegionResult`/`SurfacePlanarRegion`。格长为点距的 1.25 倍（查看器取 `max(显示体素, 分组点距)×1.25`，本地回退取 `max(分组点距×1.25, .02 m)`），避免点距等于格长时的浮点量化碎裂。资格遮罩（选区）之外的点不参与生长。
- **锁定**：`_fitLockSurface` 先走原有稳健拟合；成功且为生产质量档后，再由控制器跨完整显示集建立连通区域（无控制器测试在局部候选集运行同一算法）。失败直接返回“无法建立连续平面区域（种子附近没有足够连通的平面内点）”，不退回旧的共面全点语义。`SurfaceLockConstraint.withPlanarRegion` 把约束平面/质心改为区域重拟合结果，保留局部质量档统计，新增 `region` 与 HUD 后缀“；连续区域 N点/M格（RMS x.x cm）”。
- **选点**：`_planeMemberAttempt` 保留当前候选池和世界近距门 `max(0.15m, spacingEstimate×2.5)`；如果约束有 `region`，候选必须位于区域成员索引内（`containsDisplayIndex`），然后在射线前方取离射线最近的真实点；不满足时返回 `noPlanePointNearRay`，不跨面、不投影、不回退旧 raw。`quality=null` 的 legacy 约束仍走旧几何吸附路径。
- **连续面显示**：`PointCloudViewerController.setSurfacePlanarRegion` 只高亮区域成员并淡化其他点，同时用区域成员的平面占用格生成 `Mesh3D`。只对实际占用格生成面，不填凸包/大孔洞；格长从连通格长（≥4 cm）起，超过 6000 格时逐轮加倍；每格 4 个三角（正反双面）避开 ditredi `Face3D` 背面剔除，最大约 24000 三角。点云→网格→轨迹/坐标轴的顺序提交；**没有深度排序/严格遮挡**，这是本轮明确限制。
- **失效处理**：页面 `_syncSurfaceIsolation` 传入 `constraint.region`；若 `region.inputPointCount != viewer.displayPointCount`（密度/数据变化），调用 `invalidateLock` 放弃旧锁，避免旧 display 索引用于新点集。解锁/重载/清空仍清隔离与网格。
- **验证**：新增 6 项算法 + 1 项查看器测试；service 锁定测试增加 region 成员数/二分/HUD 断言；widget 两步流程与 7cm 厚地面对照增加连续区域/`hasSurfaceMesh`/三角形数断言。全量 **640 pass**、picking **109**、`pcd_measure_test.dart` **23**、analyze clean、本地 debug APK 成功；未真机、未提交/推送。证据 `docs/evidence/phase2/p2-34-connected-planar-region/README.md`。
- **限制**：连通区域仍是同步主 isolate 扫描，未做 1 GB 手机实时性能优化；面积是占用格估计；小孔洞可能被格合并；网格是平面片而非曲面重建；选点仍需候选池内有点且通过世界近距门。

### 26. v0.51 测量 HUD 强制精度按钮（当前生产路径）

- 用户确认采用“测量 HUD 强制精度：高/中/低”：按所选档位带宽/门限完整拟合与标注，不自动升档或降档。锁定按钮右侧新增 pill（key `measure-fit-precision`，默认高），点击循环 高→中→低→高；仅 AUTO 表面模式显示，锁定/切换时隐藏（先解锁再换档）；切换清除失败 hint。页面 `initState` 把 `SurfaceSnapService.forcedQuality` 设为高。
- 新增 `RobustPlaneFit.fitForQuality`：按档位配置（高 3cm/60%/RMS3cm、中 5cm/55%/RMS4cm、低 8cm/55%/RMS5cm）重新运行完整 RANSAC/PCA，失败直接返回，不调用 `fitGraded`、不自动换档；结果 quality/带宽即所选档。`fitGraded` 自动最高档仍保留给服务层/测试。`forcedQuality`（null=自动）经 `tryFromSurfaceRobust` 传入锁定/切换；`reset` 不清除该偏好（页面实例内保持）。
- 强制档成功时锁定约束 quality=所选档，HUD 显示对应 `拟合质量：高/中/低（…）` 与统计，几何吸附按该档 RMS/最大残差上限；失败时显示所选档诊断（例如“平面内点比例不足（54/100 = 54% < 60%）”），AUTO 预览保留，用户手动切中/低再锁定。
- 测试：`robust_plane_fit_test.dart` 新增 1 项强制档测试（干净数据强制中/低仍标中/低；±7cm 粗糙数据强制高失败、中/低成功）；`pcd_measure_test.dart` v0.50 用例改为验证默认高失败→点两次切中/低→低档成功→按钮隐藏→HUD 低档 note 与几何预览。全量 **631 pass**、picking 108、analyze clean、format 153、本地 debug APK 成功；未真机、未提交/推送。证据 `docs/evidence/phase2/p2-32-forced-fit-precision/README.md`。

### 27. v0.52 先选平面、再选点＋平面隔离＋移除俯/侧辅助视图（当前生产路径）

- **两阶段**：AUTO 阶段仅选择平面；长度/角度/面积工具禁用直接“选点”（`_requiresPlaneFirst`；FAB 禁用，环绕快速点击也拦截并提示“请先点‘锁定’选定平面，再在平面内选点”），测量 HUD 持久提示“先锁定选定平面，再在平面内选点”，主画面 `showSnap=false` 不画吸附圈。体积高度场三点基准保留原直接选点。
- **选平面**：`SurfaceSnapService.lockSurface()` 不再要求 `_lastRay`，`_attemptSwitch()` 不再以 `_lockedAttempt` 的 preview 成功为前提；拟合成功即提交 LOCKED（或 SWITCH→LOCKED）。因此旧“射线离拟合面 31–34m 导致锁定前几何吸附失败”的场景会先成功选面，再由选点阶段提示无平面内点。失败仅来自平面拟合失败。
- **平面隔离/淡化**：`PointCloudViewerController.setSurfacePlaneIsolation` 扫描完整 display 点，保留到拟合并锁定平面距离 ≤ 所选质量带宽（3/5/8cm）的点原色，其余点用 Focus 同款降亮度（亮度×0.42，不删点）。相同平面缓存，无重复全量着色；解锁、数据重载、密度变化、清空/恢复默认时 `_clearSurfaceIsolationState`；页面 `_syncSurfaceIsolation` 在锁定约束有 quality 时设置、否则清除。高亮为**全部共面 display 点**，不是连通平面分割。
- **面内吸点（真实点）**：`_planeMemberAttempt` 取当前候选池（`_lastPoolCandidates`，默认 16px/512，无池时回退 legacy 约束内点）；将候选过滤为到平面距离 ≤ 带宽的真实点；在射线前方取点到射线垂直距离最小者（平局按 screenDistance→depth→displayIndex），并限制世界近距 `max(0.15m, spacingEstimate×2.5)`；返回 `GeometricPickResult.rawPoint`，snapType 新增 `planeMemberSnap`（“面内点吸附”），`fittingError`=点到平面残差，`supportPointCount=1`。不做局部 PCA 平面投影、不做原始点回退；找不到时 `SurfacePreviewIssue.noPlanePointNearRay`（“准星附近没有选定平面上的点”），confirm 不可用。
- **legacy**：带 quality 的生产约束走新路径；`quality=null` 的旧约束仍走 `SurfaceGeometrySnapper`（平面投影/raw fallback 保留给底层测试）。`GeometricSnapType.planeSnap/planeProjection/lockedRawFallback` 仍存在但不用于生产新锁定预览。
- **移除辅助视图**：测量页删除俯/侧 `PcdPickAuxViews` 块、`_auxRangePoints/_auxRangeKey/_getAuxRange/_isPreviewSurface` 及导入；`lib/ui/library/pcd_pick_aux_views.dart` 已删除；旧 v0.38 辅助视图测试改为“小视图已移除，raw 候选切换/选点仍可用”。
- **测试**：新增 2 项（查看器平面隔离 16亮/2暗/清除；射线未命中仍可选面）；更新 `surface_snap_service_test`、`surface_geometry_snap_test`、`surface_pick_integration_test`、`surface_pick_perf_test` 与 `pcd_measure_test` 的锁定吸附/两步流程/隔离/移除 aux 断言。全量 **633 pass**、picking **109**、`pcd_measure_test.dart` 23、analyze clean、format 152、本地 debug APK 成功；未真机、未提交/推送。证据 `docs/evidence/phase2/p2-33-plane-first-two-stage/README.md`。
