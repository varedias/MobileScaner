# v0.42（第四阶段）— Auto Surface Snap 表面锁定状态机

> 用户 2026-12-28 22:07：正式表面锁定；AUTO / LOCKED / SWITCH 三态；锁定数据用源/世界坐标几何；确认与快速点击不得绕过锁定；边界检查；锁定/解锁 UI、视觉提示、无预览禁用确认+原因；不重写测量业务层。

## 1. 新文件 / 分层

- `lib/picking/surface_lock.dart`：`CameraRay`（源坐标相机射线）；`SurfaceLockConstraint`（世界约束）；`SurfaceRayHitResult` / `SurfaceLockHit` / `SurfaceRayMiss`。
- `lib/picking/surface_snap_service.dart`：`SurfaceSnapService` 统一门面（AUTO 推荐/人工目标委托既有 `SurfacePickService`；新增 LOCKED/SWITCH 状态机）；`SurfaceSnapState`、`SurfaceSnapPreview`、`SurfaceSnapMode`、`SurfacePreviewIssue`、`SurfaceLockOutcome`。
- 既有 `SurfacePickService`（v0.41）不改语义；`picking.dart` 导出新文件；页面字段改为 `SurfaceSnapService`；测量草稿/记录/工具函数未重写。
- 测试：新增 `test/picking/surface_snap_service_test.dart` 12 项；`test/files/pcd_measure_test.dart` +3 项 v0.42（共 17）。

## 2. 三态状态机

| 状态 | 目标/预览 | 准星/相机变化 | 锁定操作 | 切换操作 |
|---|---|---|---|---|
| `auto` | `autoRecommendedSurfaceId`（`manualSelectedSurfaceId` 可选人工覆盖）；预览=当前 option 的 anchor 结果（`surfacePoint`） | 每次刷新重算分组/自动推荐/人工重叠对账；同 v0.41 | `measure-lock`（锁定）→ 拟合当前目标约束并验证当前射线命中 → `locked`；失败保持 `auto`+hint | prev/next/自动 同 v0.41（只改 manual 目标，不进入 LOCKED） |
| `locked` | `lockedSurfaceId` = **世界几何派生的稳定身份**（`lock-<centroid>_<normal>_<patchRadius>`，非动态 ID/下标）；预览/确认只用 `lockedConstraint` 与**当前相机射线**求交 → `planeProjection` | **不自动跳转**；新更近候选仅更新 options/auto（解锁后使用）；锁定对象只按世界约束保持。准星/相机/飞行/切相机模式后重新求交；离开 patch/平行/在后方 → `preview=null`，仍 LOCKED，确认禁用，note 显示原因 | `measure-lock`（解锁）→ `auto`（清 manual/switch，自动推荐生效） | prev/next 或 selectSurface → `switching`（旧约束/预览立即清除） |
| `switching` | 目标 = 新 `SurfaceCandidate` 快照（成员集为稳定关联 token）；无 `lockedConstraint`、无旧预览 | 失败后本态可持久：每次刷新用目标表面重建约束+当前射线重试；成功 → `locked(new)`；失败保持 `switching`、`preview=null`、`snapResult=null`、原因；**绝不保留旧表面坐标作为新结果** | `measure-lock`（解锁）→ `auto`（清目标；自动推荐生效） | 可再 prev/next 或 select 其他有效目标；成功后锁定新面 |

- `surfaceId` 仅作当前 options 的标识；锁定身份/关联不使用候选数组下标或动态 id 作为唯一身份。
- 表面模型重建/ID 复用：锁定约束自带成员源点、displayIndex 集合（仅关联 token）、平面/质心/patch 半径；label/切换目标通过**成员 displayIndex 重叠 ≥50%**匹配当前 option，不依赖 id 相等。`lockedSurfaceId` 由质心/法线/patch 半径派生，候选层/ID 重排后不变（测试：新增更近前表面后旧锁定面 label 变 `表面 2/3`，旧平面结果不变、ID 不变、可切换数 2）。
- 锁定几何：对锁定目标成员源点做局部最小二乘平面（协方差 + Jacobi 3×3 特征分解，最小特征向量=法线）；`planeRmsMeters`、`patchRadiusMeters`（面内最大半径）、质心、成员快照。lock 要求 RMS ≤ `fitResidualToleranceMeters*(1-minFitQuality)`（默认 .05×.8=.04 m）；否则 `surfaceNotPlanar` 不锁定。求交：`t=(centroid-origin)·n/(dir·n)`，`t>0`，交点面内距质心 ≤ `patchRadius×1.15+0.02 m` → 命中；否则 miss 原因（parallel / behindCamera / outsidePatch）。结果 anchor=距交点最近的锁定成员源点，`residualMeters=anchor→交点距离`，`model=plane`，`confidence=target score`。**这是局部平面约束，不是通用曲面/RANSAC 拟合**；粗糙/弯曲目标可能无法锁定或切换失败（测试中 ±0.08 棋盘粗糙目标即触发切换失败）。
- 射线来源：`updateFromController` 取 `cameraWorldPositionSource` + `cameraForwardSource`（第一人称/自由飞行=实际眼点+视线；轨道=相机位置+视线、穿过 pivot）。相机移动后（服务测试：新 origin (0.2,0.1,0)+新方向；及 widget 第一人称）用新射线与原锁定平面重新求交。

## 3. 确认 / 快速点击（重点）

- `_confirmMeasurePoint()`：
  1. P2 特征优先（原分支不变；显式特征确认是保留的功能，不属于普通原始点绕过）。
  2. **surface-managed**（`mode != auto || hasReliableSurface`）：fresh `updateFromController`（当前相机射线/最新分组）→ 仅取 `snapResult`/`preview.result`（AUTO=当前自动/人工表面 anchor；LOCKED=锁定平面与当前射线交点；SWITCH 成功=LOCKED 新表面最新交点；SWITCH 失败→null）→ `_addMeasurePoint(result.position)`；无 preview → hint `previewErrorMessage`/`lastActionMessage`，**不添加、不回退 raw**。移除了旧 `pickCandidatesAt` 在表面管理态的 fresh 原始点分支。
  3. 仅 AUTO 且**无可靠表面**：保留 v0.41 显式旧原始点回退（`候选 i/N`、`无可靠表面` note、旧 fresh raw 确认）；该回退不属于三种表面状态，没有表面约束可绕过。
- `_onMeasureTapAt()`：只要 feature 或 surface-managed，**立即转调 `_confirmMeasurePoint()`**，与准星“选点”完全同路径/同结果（含无预览→不添点）；只有 AUTO 无可靠表面且无特征时保留旧“28px 最近原始点”回退。测试：锁定后表面后，画布中心仍有更近的前表面原始点；快速点击画布→记录第一点仍为锁定后表面交点，解锁自动前表面后第二点得到 `0.600 m`；若点击/确认绕过锁定取最近前点会重复/无长度。
- `PcdMeasureConfirmFab.enabled`：surface-managed 且无 reliable preview → false（灰色、`onTap:null`）；P2 特征/旧 raw 回退/空候选旧逻辑仍可用。锁定状态 `measure-lock`=解锁；切换失败仍可解锁或再切其他有效目标。
- 测量草稿仍 `List<vm.Vector3>`；`_addMeasurePoint` 的重复检测/记录/工具计算/完成/选区逻辑未改（仅传入的 source position 来自统一服务 preview）。

## 4. UI 变化

- 状态胶囊 `measure-candidate`：
  - AUTO：`表面 i/N`（`· 手动` 同 v0.41）；
  - LOCKED：`已锁定 · 表面 i/N`（label 随当前 options 重叠刷新；目标不在当前候选时保留最后 label，仍按世界约束工作）；
  - SWITCH 失败：`切换失败 · 表面 j/N`；成功后直接变 `已锁定 · 表面 j/N`（目标表面变化立即可见）。
- 新按钮 `measure-lock`（胶囊下方，`CapturePillButton`）：AUTO 可靠表面显示 `锁定`（lock icon）；LOCKED/SWITCH 显示 `解锁`（lock_open icon）；P2 特征/raw 回退不显示；快捷键无。
- 已有 `measure-surface-prev/next`：AUTO（>1 表面）同 v0.41；LOCKED 仅当存在其他有效表面（`canSwitch`，排除与锁定约束成员重叠的目标）显示；单表面 `已锁定 · 表面 1/1` 无切换器；SWITCH 失败若还有其他 option 可继续切换。AUTO `自动` pill 仅 manual AUTO；LOCKED/SWITCH 不显示（解锁按钮回 AUTO）。
- 无可靠预览：note `measure-surface-note` 显示原因（`准星已移出锁定表面范围` / `准星射线与锁定表面平行` / `准星未指向前方锁定表面` / `表面拟合质量不足，无法锁定` / `目标表面拟合质量不足，无法锁定` / `目标表面不在当前候选范围内`），FAB 禁用；主屏无表面成员/表面环/标签（仅保留十字），俯/侧小屏隐藏（测试 `PcdPickAuxViews` findsNothing）。
- 预览有效时：主屏成员青点/雷达/表面标签/环、俯/侧小屏 center=服务 preview.position、当前面成员青环、其他有效面 snap 橙环（排除与当前预览面重叠的 option）；LOCKED 预览位置=射线∩锁定平面（可不在任何原始点上），标签 `已锁定 · …`。
- P2 特征/回选点、选区、飞行、Dock/窗口布局、旧 raw 回退的 `换一个`/cycle 全部保留。

## 5. 状态边界（代码检查）

| 事件 | 锁定/状态处理 | 说明 |
|---|---|---|
| 进入测量 / 退出测量 | **释放**（`_resetSurfacePick` → AUTO，无锁） | 每次进入从 AUTO 开始 |
| 切换测量工具 | **释放**（`_setMeasureTool` 重置） | 新工具新上下文 |
| 相机模式 轨道↔飞行、进入/退出飞行 | **保留**；刷新用新相机射线重算 preview | `_onMeasureCameraMode` 只清旧候选+立即刷新，不 reset；无预览→禁用/原因 |
| 飞行中移动/转向、轨道旋转 | **保留**；锁定约束固定，按新射线求交 | 常规刷新/立即刷新 |
| 修改选区（区域动作/清除/取消） | **释放**（现有 `_resetSurfacePick`） | 选点范围变化，旧锁定面不再有效 |
| 清除草稿 / 撤销 / 删除记录 | **保留** | 只动点/记录，不动锁定目标 |
| 切换特征点 / 回准星 | **保留**在 service；特征模式临时覆盖预览/确认 | 特征确认仍旧显式特征点；回准星后刷新恢复锁定/自动预览（相机期间可能已变） |
| PCD 数据重新加载 | **失效/释放**：`_load()` 起始 `_resetSurfacePick()` | 旧世界约束不再对应当前数据；重载后重新 AUTO。`SurfaceSnapService.invalidateLock(reason)` 提供显式失效（单测：→ AUTO + reason） |
| 锁定表面失效 | 两类：① 准星射线离开锁定 patch/平行/后方 → 仍 LOCKED、preview=null、禁用、原因；可解锁/切换；② 数据/选区/工具/退出使约束失效 → 释放回 AUTO（`invalidateLock`/reset） | 不会因候选重算/相机移动/新前表面而“无故丢失” |
| 切换同一锁定表面 | 忽略/不进入 SWITCH | 切换目标必须是与锁定成员不重叠的其他有效 option |
| SWITCH 失败 | 保持 `switching`，无 preview/snap/old 坐标；可重试（新刷新/切其他目标）或解锁 | 成功后 `locked(new)`，旧约束已清除 |

## 6. 测试结果

- `test/picking/surface_snap_service_test.dart` **12 项**（+ 既有 picking 68 → **80 pass**）：
  - 约束几何：平面拟合/法线/RMS/patch/identityKey、同几何同 key、射线命中/跨屏移动/出 patch/平行/后方；粗糙与 <3 点不可用；
  - 锁定前表面→跨准星射线仍在原平面；相机移动新 origin+方向重新求交；锁定后新增更近前表面不跳转（旧平面 z=2、label 表面 2/3、稳定 ID、2 个可切换目标）；
  - 主动切到后表面→LOCKED 新面 label 2/2、z=2.4、preview surface=后表面、auto 仍前；再 prev 回前；单表面锁/无切换；AUTO manual 后表面锁定→解锁回 auto 前（manual 清）；解锁回 AUTO；出 patch → preview/snapResult null + 原因 + 仍锁定，解锁恢复；SWITCH 失败（粗糙后表面）→ switching、preview/snapResult/anchor null、旧 lock 清空、原因、解锁回 AUTO；`invalidateLock`/reset。
- `test/files/pcd_measure_test.dart` **17 项**（原 14 + 3 v0.42 全过）：
  - 双平面：AUTO 表面 1/2 → 下一后表面（手动）→ 锁定 → `已锁定 · 表面 2/2`、`解锁`、无自动 pill、aux center 3.6/高亮 9；**quick tap 画布中心**（存在更近 raw 前点）→ 第 2 点、仍锁定后表面；解锁 → `表面 1/2`、auto front、aux center 3.0；选点 → 长度 1 = **0.600 m**（确认不绕过锁定约束）。
  - 粗糙后表面目标：锁定前表面→下一 → `切换失败 · 表面 2/2` + note 含 `拟合质量不足`、无 aux 预览、解锁按钮、`选点` 禁用（点击无点、无记录）；解锁→AUTO `表面 1/2`、选点正常。
  - 有效后表面：锁定前→下一 → `已锁定 · 表面 2/2`、aux center 3.6、other=前表面 3.0；prev→`已锁定 · 表面 1/2`、center 3.0；解锁→`表面 1/2`。
  - 单表面测试扩展：锁定 `已锁定 · 表面 1/1`、无 prev/next/auto、解锁回 `表面 1/1`。
  - 既有 14 项（含 G1、选区、P2 特征、1.3× 双面切换、无可靠提示+raw 回退）全部保持通过。
- 全量 `flutter test --no-pub` → **579 tests all pass**（564 + 15）；`flutter analyze --no-pub` → **No issues found**；`dart format` → **143 files 0 changed**。
- 日志：`logs/full-test-579.log`、`measure-widgets-17.log`、`picking-80.log`、`surface-snap-service-12.log`、`lock-ui-3.log`、`analyze.log`、`format-check.log`。

## 7. 限制（如实）

- **未真机/未重测性能**：锁定/切换/每次刷新仍同步做候选 collect（第二遍扫描）+ 分组 O(n²) + 锁定时平面拟合（仅锁定/切换瞬间 O(n)）；未新增设备基准。
- **局部平面假设**：约束为成员局部最小二乘平面 + 面内圆形 patch；曲面/明显粗糙面可能锁定失败或 SWITCH 失败（会显示原因、禁用确认，不会悄悄用旧坐标）；不提供 RANSAC/曲面拟合/多平面模型。
- **轨道平移 (pan) 的准星射线**：射线用相机位置 + 视线方向（穿过 pivot）；轨道旋转与第一人称/飞行精确；轨道平移（`translation != 0`）未做屏幕反投影补偿，可能偏离平移后的准星理论交点。未真机实测。
- **保留的显式例外**：P2 特征点确认（保留功能）与 AUTO 无可靠表面时的旧稀疏原始点回退（明确 `无可靠表面`，不属于 AUTO/LOCKED/SWITCH 表面管理）；表面管理的三态中不存在 raw 绕过。若要求连稀疏原始点也禁用，需要另行改旧测量流程/测试。
- **锁定表面在相机远离后**：仍按世界约束存在（只要约束有效），不因当前 options 不含它而失效；label 保留最后值；当前 options 可能显示其它面供切换。数据重载/选区/工具/退出才会释放（`_load`/reset 路径有代码，未逐一做 widget 边界测试，已在代码检查+服务 `invalidateLock`/reset 单测覆盖失效逻辑）。
