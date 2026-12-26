# P1-9 — Android 模拟器回归（Phase 1 代码，非设备 FPS）

- 时间：2026-12-26 18:22–18:29（Asia/Shanghai）。
- 设备：仅 Android 模拟器 `Medium_Phone_API_36.1`（x86_64；物理 1080×2400，应用横屏 2400×1080）；`-no-window -gpu swiftshader_indirect`。
- 构建：`flutter --no-version-check build apk --debug --no-pub`（commit 之后的 P1-8 代码树；P1-9 只加文档，无产品代码变化）。
  - `build/app/outputs/flutter-apk/app-debug.apk`，**153,228,229 B**，SHA-256 `7B2F01E1CFE25960ABE640D6413A5CFEA467465F12F96705FB3E50859E608D2B`（debug 构建；未重新打包 zip/正式签名；仓库不提交 APK）。
  - `adb install -r` 成功（保留旧数据/地图/录包）；app 上报 versionName 0.26.0 / versionCode 35（pubspec 未改）。
- 自动化：`build/phase1_bench/emu_reg.py`（存档 `emulator_helper.py`）：`uiautomator dump` 读文本/bounds，`adb shell input tap/swipe/motionevent`，`adb exec-out screencap -p` 截图。
- 真机 vivo 仍未测；iOS/Web/桌面/鸿蒙未运行；**未采 FrameTiming / 设备 FPS**（无 Profile/真机采集；以下只是截图与 UI 文本核对，不把模拟器当性能证据）。

## 实跑步骤与观察

| # | 操作 | 观察（UI 文本 / 截图） |
|---|---|---|
| 1 | 启动 → `地图` → 打开真实 `L_20261225_074816_H.pcd` | 原始 **279,110** / 显示 **111,841**；原点第一人称视角（大部分近点黄，与 0.26 基线截图 01 一致）；无崩溃。 |
| 2 | 展开 `数据概览` | `提交: 65,947`（< 显示 111,841；UI 标签已由"渲染点数"改为"提交"；`pcd-viewer-fact-render` 显示提交值）；`大小 4.26 MB / BINARY / 旋转中心 (0,0,0) / 距离着色 / 轨迹 207 点`。`01-real-post-overview-submitted-65947.png` |
| 3 | `聚焦` → 轻点画布 (1200,650) | `聚焦中 · 1.2m · 已选中 1577 点 · 轻点画布重新选择`；球内亮青、球外保留距离色相降亮；提交变 **66,121**（post 宿主姿态流更新导致可见 chunk 略变；Focus 不筛选/不删点）。`02-real-focus-1577-highlight.png` |
| 4 | `退出` Focus → 单指拖动 (1300,700)→(900,640) | 进入自由 Orbit；`回到第一人称` 出现；`提交: 111,841`（=显示的整图取景，AABB cull ~0，符合校准）；距离渐变黄→青→蓝→浅蓝清晰。`03-real-drag-orbit-submitted-111841.png` |
| 5 | `回到第一人称` | 回原点第一人称；`回到第一人称` 消失；`提交: 66,121` 恢复；无崩溃。 |
| 6 | `工具` → `开始选区` → `input motionevent` 画闭合框 (1000,650)-(1350,850) | `选区完成：显示 14847 / 111841 个点`；`提交: 14,847`（selectedCount 全 display 计算；只有可见 chunk ∩ mask 提交；数据/显示仍 279,110/111,841）；聚焦/选区互不影响。`04-real-selection-submitted-14847.png` |
| 7 | `工具` → `清除选区` | toast `已取消选中，恢复全量显示`；`提交: 66,121`；`已筛选` 提示消失；无崩溃。 |
| 8 | `显示` → 点云密度 `标准 0.25m` | `显示: 20,742`（原始仍 279,110）；overview/标签正常；随后切回 `超密 0.08m` → 显示回到 111,841。`05-real-density-standard-display-20742.png` |
| 9 | `全屏` → `退出全屏` | 全屏隐藏顶栏/概览/工具；`退出全屏` 可退出；`06-real-fullscreen.png`。 |
| 10 | 返回地图 → 打开旧图 `L_20261224_161930_H.pcd`（12 列无重力侧车） | 原始 **280,217** / 显示 **111,652**；`提交: 111,652`；无 `回到第一人称`、无第一人称；自由 Orbit fallback 正常；`07-old-map-orbit-fallback.png`。 |
| 11 | 文件 → 筛选录包 → `test_replay (7).zz` → `回放测试`（默认 0.75×） | 进入 live 全屏；约 8 s 截图可见实时增长的点云与黄→蓝/青距离渐变、实时参考环/轨迹；`08-live-replay.png`。回放结束结果卡：`建图完成`，`L_20261226_102806_H.pcd`，**完整点云 283,744 点**，`有效匹配 739`，`单帧耗时 52.8 ms`，`用时 00:32`（与 0.26 基线的 283,889 点/731 匹配/77.9 ms/00:33 同量级；每次回放受模拟器时序影响）。`09-live-replay-result-283744.png`。 |

未在模拟器上单独覆盖：live 回放中的 Focus 图标/选中数、live 选区、回放后拖动→Orbit→回到第一人称、多张地图连续切换、长时运行内存/发热、系统返回键全屏退出（自动化测试覆盖对应 controller/widget/页面逻辑；模拟器只做上述冒烟）。回放中近点时有时刻较稀是模拟器 CPU 时序/起始阶段，不是数据丢失（最终 283,744）。

## 结论与限制

- Phase 1 代码（P1-8 树）在 Android 模拟器上**可启动、真实 279k 后原点第一人称/数据概览/提交数、Focus 全 display 高亮、拖动进 Orbit + 回到第一人称、选区 + 清除、密度、全屏、旧图 fallback、live 回放完成**均正常；本轮未遇到崩溃/ANR。
- 观察到的 `提交 < 显示`（第一人称 65,947/66,121/14,847；Orbit 111,841）与校准/单元测试语义一致；`数据概览` 不再出现旧的"渲染点数"。
- 不声称：模拟器帧率/FPS、真机性能、回放确定性（模拟器时序敏感）、所有手势组合、5M+。
- 截图在 `docs/evidence/phase1/p1-9/screenshots/`；构建日志 `../logs/apk-build.log`；自动化辅助 `../emulator_helper.py` 与主仓库 `build/phase1_bench/emu_reg.py`。
