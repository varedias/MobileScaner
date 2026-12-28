# v0.41（第三阶段）— Auto Surface Snap 自动表面推荐 + 人工切换

> 用户 2026-12-28 21:36：在 phase 2 分组基础上实现自动推荐、上一/下一表面切换、HUD 表面序号；不实现正式锁定；不删除 ViewerPickCandidate / P2 特征；不改测量草稿/工具业务；UI 不自行排序表面。

## 1. 统一选点服务：`lib/picking/surface_pick_service.dart`

- `SurfacePickConfig`：`minSupportPoints=6`、`minSupportFraction=0.05`（阈值=max(6, ceil(5%×分析候选))）、`minContinuity=0.5`、`minClusterQuality=0.30`、`fitResidualToleranceMeters=0.05`、`minFitQuality=0.2`、权重 depth .40 / support .20 / continuity .15 / cluster .15 / fit .10（fit 不可用时不参与并归一化）、`manualRetentionMinOverlapFraction=0.5`。
- **有效性（噪点过滤）**：必须同时满足 ① `representativeDepthMeters` 有限；② `memberCount ≥ 支持阈值`（绝对 6 + 相对 5%）；③ 连续性 ≥ .5；④ 聚类质量 ≥ .30；⑤ 若 `planeResidualMeters != null`：fitQuality=clamp(1−residual/.05,0,1) ≥ .2。任一不满足 → `SurfacePickEvaluation.rejectionReasons`（missingDepth/insufficientSupport/lowContinuity/lowClusterQuality/poorPlaneFit），不进入 `options`、不会被自动推荐。
- **连续性**：组内每成员在 phase-2 `clusterRadius` 内的邻居数（cap=4）/4 的均值；密实面≈1，细链≈0.44，孤立点 0（源↔相机为等距变换）。
- **聚类质量**：phase-2 `SurfaceCandidate.geometricQuality.score`；手动构造缺质量时 fallback=0.7×支持(饱和8)+0.3×紧致(3×spacing)。
- **自动推荐（综合评分，不单纯按深度）**：
  - `frontness = clamp(1 − (depth − minValidDepth)/max(depthSpan, spacing, .01), 0,1)`（单面/同深度=1）；
  - `supportScore=clamp(support/(3×minSupport),0,1)`；
  - `score = Σ(factor×weight)/Σ可用weight`（fit 可用才加入）；
  - auto = 最高 score；依次 tie-break：frontness↓、support↓、depth↑（近者）、id↑。
  - 典型：不同深度无明显差异 → 前表面胜；同深度两有效面 → 支持/质量更高者胜（UI 实测右 25 点面优先于左 9 点面，虽同深度/ID 靠后）。
- **表面顺序/序号**：`options` 仅有效面，按 representativeDepth 升序（同深度：score↓、support↓、id↑）；`activeIndex` 0-based；HUD `表面 activeIndex+1/validSurfaceCount`。
- **人工切换**：`selectNextSurface()` / `selectPreviousSurface()`（循环；仅 valid 面；≤1 有效时返回 false 不改状态）；`selectSurface(id)`；`clearManualSelection()`（回自动）。全部由 service 改变状态；UI 只读 state，不排序。
- **状态字段**（`SurfacePickState`）：
  - `autoRecommendedSurfaceId`：自动推荐（每次更新重算，独立保留）；
  - `manualSelectedSurfaceId`：人工切换（null=无；切换后保留，即使等于 auto；`自动`/clear 清除）；
  - `activeSurfaceId = manual ?? auto`；`origin`（none/auto/manual）、`isManualOverride`、`activeIndex`、`validSurfaceCount`、`canSwitch=(valid>1)`；
  - `isLocked`：**阶段 3 恒为 false**（字段预留，无 lock 方法/UI；正式锁定留阶段 4）；
  - `activeOption.surface`（SurfaceCandidate）、`anchorRawCandidate`、`snapResult`（GeometricPickResult）。
- **Snap 目标**：anchor = 当前表面成员中 screenDistance 最小（再 legacy depth、displayIndex）；无 model → `GeometricPickResult.computed(kind: surfacePoint, position: anchor.sourcePosition, residual 0, confidence=score, label='表面 i/N', surfaceCandidates:[active], anchorRawCandidate: anchor)`；若未来附 `PlaneModel`/SurfaceModel → 投影到模型（PlaneModel→planeProjection，residual=anchor→投影距离；fitQuality 参与评分）。
- **动态候选组**：
  - 自动：每次按新分组重算；前表面消失→自动后移；只剩噪点/空→`auto=null`、options 空，不随意选。
  - 人工：按成员 **displayIndex 重叠**对账（旧手动成员在新有效组中保留比例 ≥0.5 → 跟随新 ID/新序号，即使组重排/ID 变化）；旧表面消失或掉到无效 → 清 manual 回 auto；`valid ≤1` → 清 manual（无意义切换）。
- **入口**：`updateFromController(controller,{center,poolRadius=16,maxPoolCandidates=512,maxScanPoints=500000})` = collector→CameraDepthAxis→grouping→recommend；`updateFromCandidates(pool,camera)`；`updateFromGrouping(result)`（测试/动态分组）；`reset()`。

## 2. 页面/UI 接入（`pcd_viewer_page.dart` + widgets）

- `_refreshMeasureCandidates`（同一 90ms/立即刷新）同时：旧 `pickCandidatesAt`（保留原始回退/P2/雷达兼容）+ `_surfacePickService.updateFromController`（仅 picker active 且非特征模式）。吸附 8/16/26 改变 → 新池 radius → 重算自动/按重叠保留 manual。
- **表面模式**（可靠表面、非特征）：状态胶囊 `measure-candidate` = `表面 i/N`（自动）或 `表面 i/N · 手动`；右下切换器（仅 `valid>1`）：`measure-surface-prev` / `measure-surface-next`（40px 圆形、‡/›）；manual 时额外 `自动` pill（`measure-surface-auto`）。`measure-cycle` 隐藏。
- **主屏 overlay**：`PcdMeasureOverlay` 新参数 `surfacePreviewSources`（当前表面成员→青色小点，最多采样160）、`surfaceSnapSource`（环/标签位置；标签 `表面 i/N`）、`surfaceLabel`；`candidates/candidateIndex` 传当前表面成员与 anchor，雷达显示表面成员（>56 采样并强制包含 anchor），当前 anchor 高亮；草稿预览使用 snap 位置（不是旧 anchor）；十字/磁吸环/雷达保留。
- **俯/侧小屏**：`PcdPickAuxViews.highlightedSurfaceSources`（当前表面成员青色环）；center=当前表面 snap 位置；`otherCandidates`=其它有效表面的 snap 点（橙环）；P2 特征菱形/activeFeature 不变；主屏/雷达/辅助屏全部保留。切换只 setState 读 service 新 state → 立即更新预览，不重算分组。
- **正常点选**：`_confirmMeasurePoint` 顺序：① 特征选择（原逻辑不变）② 表面模式：**重新** `updateFromController`（fresh），有可靠表面 → `_addMeasurePoint(snapResult.position)`（沿用原草稿/重复检测/完成/记录/工具逻辑；草稿仍 `List<vm.Vector3>`），随后 immediate 刷新；无可靠 → 回退旧 fresh 原始点候选查询 ③ 旧原始点逻辑不变。快速点击（orbit tap）保持旧原始点快捷方式，不参与表面切换。
- **回退**：无可靠表面但有原始候选 → `measure-candidate` 仍 `候选 i/N`（旧行为），新增状态胶囊下方持久提示 `measure-surface-note` = `无可靠表面`；保留旧 `measure-cycle`（原始点循环）、辅助小屏（旧 raw 中心/其它候选）、`选点` 旧 fresh 原始点；明确不冒充表面。空候选 → `未对准`（无 note）。
- **P2 特征**：`measure-feature`/回准星/换一个特征、小屏特征菱形、特征确认全部保留；特征激活时隐藏表面切换器/表面预览，`选点`仍优先特征；回准星后恢复表面模式。
- **重置**：进入/退出测量、切换工具、切体积方法/基准、选区动作/清除/取消 → `_surfacePickService.reset()`（manual 清空）；撤销/清空/删除记录/飞行等不重置 manual（下次刷新按重叠对账）。`_pivotTo` 测试 helper 接受 `表面` 文本。

## 3. 测试结果

- **服务单测** `test/picking/surface_pick_service_test.dart`（13）：
  - 自动前置（2.0/2.4 → auto 前、options 前→后、frontness 1/0、snap=surfacePoint 表面 1/2、locked false）；
  - 同深度两有效面（左9/右25）→ 支持者 auto 且为表面1（不是简单深度/ID 顺序）；
  - 2 点前置噪点 + 后 25 点有效 → 噪点拒绝 insufficientSupport、auto=有效后面；
  - 仅噪点 → auto null/active -1/origin none；空 → 空 state；
  - 低聚类质量/低连续性（8 点链 continuity 14/32=.4375）/差拟合（residual .08）均被拒，valid wins；fit .01 → fitQuality .8、score 参与、PlaneModel→planeProjection + residual .01；
  - 三面切换：next→表面2/3手动、next→3/3、next循环→1/3、prev→3/3、selectSurface、无效 id false、自动→回auto；auto 始终保留；
  - 单面：valid=1、canSwitch=false、next/prev/select false、manual null；
  - 动态：前消失→auto 后移；仅噪点/空→none；插入更近新面使旧后表面 ID l2→l3 时 manual 按成员重叠跟随（auto=新面1、manual=表面3/3、index2）；旧面消失→manual清空回auto；移除到仅一面→manual清空；掉到 3 点无效→manual清空 none。
- **Widget** `test/files/pcd_measure_test.dart`（现 14 项，+3 v0.41）：
  1. 双平面（first-person +X，x=3.0/3.6 各 3×3；**1.3× 字体**）：自动 `表面 1/2`；prev/next 出现、cycle/auto/note 不出现；aux center=3.0、highlighted 9、other 1=3.6；next → `表面 2/2 · 手动`、aux center 3.6、auto 出现；prev → `表面 1/2 · 手动`；自动 → `表面 1/2`、auto 消失；切到后表面确认 → 第2点、manual 保留、aux 仍 3.6；再 prev→前表面确认 → `长度 1` = **0.600 m**（后 anchor→前 anchor；证明确认跟随所选表面，不是旧最近 raw 前点）。
  2. 单面 3×3 x=3.0：`表面 1/1`；prev/next/auto/cycle 全部 findsNothing；aux highlighted 9、other 空；确认后仍 `表面 1/1`。
  3. 稀疏候选（旧多候选云）：`候选 1/N` + `measure-surface-note`=`无可靠表面`；无表面切换/auto；`measure-cycle` 存在且换一个正常；aux highlighted 空；无异常。
- **回归**：既有 11 项测量 widget 全过（含 G1/选区/P2 特征/1.3×）；`test/picking` 全部 + viewer_pick_pool 仍过；全量 **564 tests all pass**（548+16）；`flutter analyze --no-pub` clean；`dart format` **140 files 0 changed**。
- 日志：`logs/full-test-564.log`、`measure-widgets-14.log`、`surface-13x.log`、`surface-pick-service-13.log`、`analyze.log`、`format-check.log`。

## 4. 实际 UI 变化 / 限制

- 表面模式 HUD：`表面 i/N`（自动） / `表面 i/N · 手动`；右下 ‹ › + （手动时）自动；主屏青色表面成员点 + 表面标签 + 表面成员雷达；俯/侧小屏当前面成员青色环、其它面 snap 橙环；仍保留十字/雷达/辅助小屏/特征胶囊/选区/选点 FAB。
- 无可靠表面：原始点回退 + `无可靠表面` 持久提示；无表面切换。P2 特征模式不变。
- **未做**：正式锁定（`isLocked` 恒 false，无锁定/解锁 UI/方法）；平面拟合/RANSAC（surface model null，snap=anchor 原始点，planeProjection 仅在外部附 PlaneModel 时）；倾斜且深度重叠双面的分离保证；真机/性能重测（表面分组在每次 90ms/立即刷新时同步运行：collector 再扫一次 display + 分组 O(n²)；未新增设备基准）；快速点击仍走原始点（非表面）；UI 1.3× 仅主切换流程测试，辅助小屏/飞行全组合未专项重测。
