import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../../core/formatters.dart';
import '../../files/recorded_file.dart' show fileNameOf;
import '../../viewer/coverage_analyzer.dart';
import '../../viewer/pcd_file_parser.dart';
import '../../viewer/point_cloud_viewer.dart';
import '../../viewer/trajectory.dart';
import '../../viewer/viewer_pose.dart';
import '../files/capture_style.dart';
import '../map_tools_panel.dart';
import '../viewer_analysis_bar.dart';
import '../viewer_settings_page.dart';
import '../widgets/overlay_panel.dart';

/// 回看页可打开的浮窗：`显示`（显示设置）与 `工具`（地图工具）。
/// 同一时间只开一个；两者都非模态、右侧停靠。
enum _ViewerPanel { display, mapTools }

/// 建图成果（`.pcd`）的查看页（Capture 浅色外壳 + 黑色点云画布）。
///
/// 两种显示模式（默认**窗口模式**）：
///  * **窗口模式**：白色顶栏（返回 + 文件名）、白色 `数据概览` 卡片
///    （`原始: N · 显示: M`，点按展开：渲染 / 大小 / 格式 / 旋转中心 /
///    着色 / 轨迹），下方黑色画布；
///  * **全屏模式**：隐藏顶栏与数据概览，黑色 [PointCloudViewer] 铺满整个
///    屏幕，右下工具保持可见；`全屏` ↔ `退出全屏` 切换，系统返回键先退出
///    全屏（不弹页面），再返回才离开页面；退出全屏恢复顶栏 / 概览；
///    查看器控制器、设置、选区、旋转中心与相机全部保持（不重新加载）。
///
/// 其它约定：
///  * 黑色画布（实时 / 回看共用 [PointCloudViewer]）：**不叠加任何图例 /
///    LegendCard**，画布中心保持干净；默认按**距离着色**（彩虹）显示，
///    显示设置中可选 `距离着色`（默认）/ `高度着色` / `单色`；
///  * 右下角常驻浮动工具簇（窗口 / 全屏两种模式同一位置）：
///    `适配`（白，resetView）、`工具`（蓝，打开「地图工具」浮窗）、`显示`
///    （蓝，打开「显示设置」浮窗）、`全屏` / `退出全屏`（白）—— 分享保持
///    移除（文件分享保留在「文件」页）；无需先开菜单即可直接操作；
///  * v0.22 拆分为两个互斥的非模态 [OverlayPanel] 浮窗（右侧停靠，全屏下
///    同样可用，关闭后回到画布与工具；点未被遮挡的画布、面板返回 / 关闭、
///    系统返回都会先关闭当前浮窗）：
///    - **显示设置**（`显示`）：只含显示控制 —— 点大小 / 着色 / 背景 /
///      坐标轴 / 轨迹开关 / 点云密度 / 恢复默认（`ViewerSettingsPanel`
///      默认仍含完整地图操作，实时建图页行为不变）；
///    - **地图工具**（`工具`，[MapToolsPanel]）：自由选区（开始/退出选区、
///      清除选区、已筛选统计；开始选区后自动收起面板让出画布）/ 旋转中心
///      （当前值 + 旋转中心归零）/ 重新加载（重读 PCD + 轨迹侧车，保留相机、
///      旋转中心、全屏与面板）/ 数据概览（原始 / 显示 / 渲染 / 旋转中心）；
///  * 重新加载见 [_reloadMap]：已有数据时不闪回 loading / error，新数据 /
///    新轨迹到达后概览与统计自动刷新；
///  * **轨迹叠加（v0.20）**：PCD 解析完成后读取同目录侧车
///    `<base>_trajectory.csv`（[trajectorySidecarPathForPcd] +
///    [TrajectoryCsv.readPosesFile]）；有效点 ≥ 2 时 `setTrajectory`，由共享
///    [PointCloudViewer] 自动绘制暖金色轨迹折线 + 最新位姿标记（本页不画
///    图例 / 不做距离标签）；无侧车或点不足则无轨迹（旧 PCD 不受影响）。
///    轨迹不阻塞首帧，随全屏切换 / 适配 / 设置 / 选区保留，重试 / 重新加载
///    时按侧车重新读取；
///  * **设备位姿视角（v0.25）**：新 15 列侧车（姿态 q + 重力 g）里有完整
///    设备位姿（[TrajectoryCsv.lastDevicePose]）时，加载后
///    `activatePostDevicePose` 把相机定格在末位姿（朝向由姿态 / 重力决定，
///    默认视角 + 标准 5m 跟随范围，局部场景边界 ±15）；之后单指拖动会交还
///    轨道相机（不跳变），左下分析条出现 `回到设备视角`；旧 12 列侧车 /
///    无侧车 / 无效位姿 → 不激活，保持原来 3.0× 全局自由视角（不伪造
///    位姿 / 重力）。重新加载时按新侧车重新判定，旧位姿不会泄漏到无位姿
///    地图（`resetDevicePose`）；详见 [_loadTrajectory]；
///  * **分析工具条（v0.25）**：[ViewerAnalysisBar] 常驻左下角（右下四工具
///    上方）：`聚焦`（点亮关注区域高亮，不筛选点云）/ `热力`（覆盖热力图 +
///    `证据充分 / 覆盖不足 / 无有效点 / 无法判断` 计数，旧数据灰色
///    `无法判断：…`，无百分比）/ `回到设备视角`；轨迹位姿 → `CoveragePose`
///    （viewer 坐标 / 秒）+ 最新重力 → `updateCoverageInputs` 在
///    [_loadTrajectory] 中喂给控制器；无轨迹 → 空输入 + null 重力；
///  * 加载 / 失败 / 空点云状态用浅色占位（无长说明），失败可重试；
///  * 页面自建控制器（测试可注入 [controller]），不触碰实时任务的查看器。
class PcdViewerPage extends StatefulWidget {
  const PcdViewerPage({
    super.key,
    required this.filePath,
    this.fileName,
    this.controller,
  });

  /// 要打开的本地 PCD 文件绝对路径。
  final String filePath;

  /// 展示用文件名；省略时取 [filePath] 的最后一段。
  final String? fileName;

  /// 可选注入的查看器控制器（测试 / 嵌入）；为 `null` 时页面自建。
  final PointCloudViewerController? controller;

  @override
  State<PcdViewerPage> createState() => _PcdViewerPageState();
}

class _PcdViewerPageState extends State<PcdViewerPage> {
  late final PointCloudViewerController _viewer;
  late final bool _ownsViewer;
  late final String _title;

  StreamSubscription<String>? _messageSub;

  /// 当前打开的浮窗（null = 未打开）；`显示` / `工具` 互斥。
  _ViewerPanel? _panel;
  bool get _overlayOpen => _panel != null;
  bool _isFullscreen = false;
  bool _overviewExpanded = false;
  bool _loadCompleted = false;
  int? _fileBytes;

  /// 每次 [_load] 递增；异步读取 PCD / 轨迹侧车返回后丢弃过期结果。
  int _loadSeq = 0;

  @override
  void initState() {
    super.initState();
    _viewer =
        widget.controller ??
        PointCloudViewerController(parser: PcdFileParser());
    _ownsViewer = widget.controller == null;
    final explicit = widget.fileName?.trim() ?? '';
    _title = explicit.isNotEmpty ? explicit : fileNameOf(widget.filePath);
    _messageSub = _viewer.messages.listen(_onViewerMessage);
    unawaited(_readFileSize());
    unawaited(_load());
  }

  @override
  void dispose() {
    _messageSub?.cancel();
    _messageSub = null;
    if (_ownsViewer) _viewer.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // 加载 / 提示
  // ---------------------------------------------------------------------------

  /// 加载（或重新加载）[PcdViewerPage.filePath]，随后读取轨迹侧车 +
  /// 设备位姿 + 覆盖分析输入（v0.25）。
  ///
  /// 顺序：先 `loadSnapshot`（PCD 解析完成即通知首帧，画布 / 概览不必等
  /// CSV）→ 再读同目录的 `<base>_trajectory.csv`（小文件快读，见
  /// [_loadTrajectory]）。过期请求（seq 变化 / 已销毁）直接丢弃。失败信息
  /// 由控制器 `lastError` 暴露。
  Future<void> _load() async {
    final seq = ++_loadSeq;
    if (_loadCompleted && mounted) {
      setState(() => _loadCompleted = false);
    }
    await _viewer.loadSnapshot(widget.filePath);
    if (!mounted || seq != _loadSeq) return;
    await _loadTrajectory(seq);
    if (!mounted || seq != _loadSeq) return;
    setState(() => _loadCompleted = true);
  }

  /// 轨迹侧车 → 轨迹折线 / 设备位姿相机 / 覆盖分析输入（v0.25）。
  ///
  /// * `readPosesFile` 读完整位姿（位置 + 可选姿态 + 可选重力）；tracked
  ///   位置 ≥ 2 → `setTrajectory`（≥2 才画暖金线；无侧车 / 点不足 / 加载失败
  ///   → `clearTrajectory`，旧行为不变）；
  /// * 覆盖分析输入（独立于折线 / 位姿相机）：全部 tracked 位姿 →
  ///   `CoveragePose(position: sourceToViewer(p.position), time: p.time)`；
  ///   最新非空 `gravityWorld` → `gravityViewer = sourceToViewer(g)`，旧 12 列
  ///   侧车 / 无重力 → `null`（热力图显示「无法判断」）。即使没有完整设备
  ///   位姿也会喂入（旧地图可给出「无法判断」原因）；
  /// * 设备位姿相机：仅当点云已显示且存在完整设备位姿（最新一个姿态 + 重力
  ///   都有效的 tracked 行，`TrajectoryCsv.lastDevicePose`）→
  ///   `activatePostDevicePose`（末位姿 + 姿态 / 重力朝向 + 默认视角与标准
  ///   5m 跟随范围）。旧 12 列侧车 / 无侧车 / 无效位姿 → 不激活，保持全局
  ///   自由视角（不伪造重力 / 位姿）；
  /// * **重新加载**：从带位姿的新侧车地图重载到旧侧车 / 无侧车 / 无有效位姿
  ///   的地图时，控制器仍保留上一张地图的位姿相机 → `resetDevicePose()`
  ///   回到全局自由视角，旧位姿 / 旧「回到设备视角」不泄漏；首次加载旧地图
  ///   时控制器本来就没有位姿，无需重置。
  /// * 重新加载时 `loadSnapshot` 先按旧输入强制算过一次覆盖；输入更新后若
  ///   热力图开启，立即 `refreshCoverageNow()` 按新点云 + 新位姿重算
  ///   （`updateCoverageInputs` 有 0.7s 节流，不能只等它）。
  Future<void> _loadTrajectory(int seq) async {
    final poses = await TrajectoryCsv.readPosesFile(
      trajectorySidecarPathForPcd(widget.filePath),
    );
    if (!mounted || seq != _loadSeq) return;
    final positions = <vm.Vector3>[for (final p in poses) p.position];
    final loaded = _viewer.hasData && positions.length >= 2;
    if (loaded) {
      _viewer.setTrajectory(positions);
    } else {
      _viewer.clearTrajectory();
    }
    // 覆盖分析输入：全部 tracked 位姿（viewer 坐标 / 秒）+ 最新有效重力。
    vm.Vector3? gravityViewer;
    for (var i = poses.length - 1; i >= 0; i--) {
      final g = poses[i].gravityWorld;
      if (g != null) {
        gravityViewer = sourceToViewer(g);
        break;
      }
    }
    _viewer.updateCoverageInputs(
      poses: <CoveragePose>[
        for (final p in poses)
          CoveragePose(position: sourceToViewer(p.position), time: p.time),
      ],
      gravityViewer: loaded ? gravityViewer : null,
    );
    // 设备位姿相机：最新完整位姿（姿态 + 重力）有效才激活；否则保持全局视角。
    final last = loaded ? TrajectoryCsv.lastDevicePose(poses) : null;
    var activated = false;
    if (last != null && last.orientation != null && last.gravityWorld != null) {
      activated = _viewer.activatePostDevicePose(
        ViewerDevicePose(
          position: last.position,
          orientation: last.orientation,
          gravityWorld: last.gravityWorld,
          timestamp: last.time,
        ),
      );
    }
    // 重载到无位姿的旧地图：清掉上一张地图的设备位姿 / 跟随 / 位姿相机，
    // 回到全局自由视角（旧位姿相机与旧「回到设备视角」不泄漏）。
    if (!activated &&
        (_viewer.hasDevicePose ||
            _viewer.poseCameraActive ||
            _viewer.followEnabled)) {
      _viewer.resetDevicePose();
    }
    // 重新加载：输入刚更新，热力图若开启则立即按新数据重算（绕过 0.7s 节流）。
    if (_viewer.coverageEnabled) _viewer.refreshCoverageNow();
  }

  Future<void> _readFileSize() async {
    try {
      final length = await File(widget.filePath).length();
      if (!mounted) return;
      setState(() => _fileBytes = length);
    } catch (_) {
      // 文件缺失 / 无权限：大小保持未知，由加载错误状态说明。
    }
  }

  /// 「地图工具 → 重新加载」：重新从磁盘读取 PCD + 轨迹侧车（复用 [_load]）。
  ///
  /// 已有数据时控制器走**非首次加载**路径：保留相机 / 旋转中心 / 选区 /
  /// 全屏 / 面板，加载期间继续显示旧点云（不闪回 loading / error 页）；
  /// 新数据到达后概览、轨迹侧车与统计自动更新。失败且仍有旧数据时只给
  /// 短提示 `重新加载失败`，不清空当前画面；成功给短提示 `已重新加载`。
  Future<void> _reloadMap() async {
    if (_viewer.isLoading) return;
    await _load();
    if (!mounted) return;
    unawaited(_readFileSize());
    if (_viewer.lastError != null && _viewer.hasData) {
      showCaptureSnack(context, '重新加载失败');
    } else if (_viewer.hasData) {
      showCaptureSnack(context, '已重新加载');
    }
  }

  void _onViewerMessage(String message) {
    final text = message.trim();
    if (text.isEmpty || !mounted) return;
    showCaptureSnack(context, text);
  }

  /// 把控制器 / 解析器的原始错误压缩成一句短提示（不展示长路径 / 堆栈）。
  String _displayError(String? error) {
    var text = (error ?? '').trim();
    for (final prefix in const <String>[
      'PCD 加载失败: Exception: ',
      'PCD 加载失败: ',
      'Exception: ',
    ]) {
      if (text.startsWith(prefix)) {
        text = text.substring(prefix.length).trim();
        break;
      }
    }
    if (text.contains('PCD 文件不存在')) return '文件不存在或已被移动';
    if (text.contains('PCD 文件为空')) return '文件为空';
    if (text.length > 60) return '无法读取该 PCD 文件';
    return text.isEmpty ? '无法读取该 PCD 文件' : text;
  }

  // ---------------------------------------------------------------------------
  // 导航 / 操作
  // ---------------------------------------------------------------------------

  /// 打开指定浮窗（`显示` / `工具`）；同一时间只开一个，已开同一个则保持。
  void _openPanel(_ViewerPanel panel) {
    if (!_viewer.hasData || _panel == panel) return;
    setState(() => _panel = panel);
  }

  void _closeOverlay() {
    if (_panel == null) return;
    setState(() => _panel = null);
  }

  /// `显示` 工具：开 / 关「显示设置」浮窗（只含显示相关控制）。
  void _toggleOverlay() {
    if (_panel == _ViewerPanel.display) {
      _closeOverlay();
    } else {
      _openPanel(_ViewerPanel.display);
    }
  }

  /// `工具` 工具：开 / 关「地图工具」浮窗（自由选区 / 旋转中心 / 重新加载 /
  /// 数据概览）。
  void _toggleMapTools() {
    if (_panel == _ViewerPanel.mapTools) {
      _closeOverlay();
    } else {
      _openPanel(_ViewerPanel.mapTools);
    }
  }

  /// 全屏切换：隐藏顶栏与数据概览，画布铺满；再次点击「退出全屏」恢复。
  /// 只切换布局，不重建控制器、不重新加载点云（视图 / 设置 / 选区保持）。
  void _toggleFullscreen() {
    if (!_viewer.hasData) return;
    setState(() {
      _isFullscreen = !_isFullscreen;
      // 进入 / 退出全屏时若设置面板开着，留在原面板（全屏下也支持）；这里不动。
    });
  }

  /// 退出全屏（系统返回键 / 状态视图返回时使用），恢复顶栏与数据概览。
  void _exitFullscreen() {
    if (!_isFullscreen) return;
    setState(() => _isFullscreen = false);
  }

  /// 返回语义：先关设置面板 → 再退出全屏 → 最后才离开页面。
  /// 窗口模式下顶栏返回箭头使用它；全屏下顶栏隐藏，由系统返回键触发。
  void _handleBack() {
    if (_overlayOpen) {
      _closeOverlay();
      return;
    }
    if (_isFullscreen) {
      _exitFullscreen();
      return;
    }
    Navigator.of(context).maybePop();
  }

  void _toggleOverview() =>
      setState(() => _overviewExpanded = !_overviewExpanded);

  /// 旋转中心（PCD 源坐标）短文本：`(x, y, z)`。
  String _pivotLabel(PointCloudViewerController c) {
    final pivot = c.pivotSource;
    return '(${pivot.x.toStringAsFixed(2)}, '
        '${pivot.y.toStringAsFixed(2)}, '
        '${pivot.z.toStringAsFixed(2)})';
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final isSide = screen.width > screen.height * 1.15 && screen.width >= 560;
    return PopScope(
      // 面板打开 / 全屏时拦截系统返回：先关面板 → 再退出全屏 → 最后才出页面。
      canPop: !_overlayOpen && !_isFullscreen,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_overlayOpen) {
          _closeOverlay();
        } else if (_isFullscreen) {
          _exitFullscreen();
        }
      },
      child: Scaffold(
        key: const ValueKey<String>('pcd-viewer-page'),
        backgroundColor: _isFullscreen ? Colors.black : CaptureColors.surface,
        body: SafeArea(
          // 全屏：不保留任何安全区留白，黑色画布铺满整屏。
          top: !_isFullscreen,
          bottom: false,
          left: !_isFullscreen,
          right: !_isFullscreen,
          child: ListenableBuilder(
            listenable: _viewer,
            builder: (context, _) {
              final c = _viewer;
              final insets = MediaQuery.paddingOf(context);
              final hasData = c.hasData;
              final loading = !hasData && (c.isLoading || !_loadCompleted);
              final failed = !hasData && !loading && c.lastError != null;
              final empty = !hasData && !loading && !failed;
              // 画布上不渲染 LegendCard；右下工具簇与左下分析条在数据就绪且
              // 任一浮窗关闭时显示（窗口 / 全屏同一位置，不因全屏而隐藏）；
              // 浮窗打开时一起让位，避免与右侧面板重叠。
              final showTools = hasData && _panel == null;
              final showAnalysis = hasData && _panel == null;

              return Stack(
                children: <Widget>[
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      // 顶栏 / 概览用 Offstage 隐藏（而不是从 Column 的子节点里移除），
                      // 保持子节点顺序稳定：点云画布的 State 与绘制器在进出全屏时
                      // 被复用，相机 / 旋转中心 / 选区 / 设置全部原样保留，不重新加载。
                      Offstage(
                        offstage: _isFullscreen,
                        child: _ViewerHeader(
                          title: _title,
                          onBack: _handleBack,
                        ),
                      ),
                      Offstage(
                        offstage: _isFullscreen || !hasData,
                        child: hasData
                            ? _OverviewCard(
                                controller: c,
                                fileBytes: _fileBytes,
                                expanded: _overviewExpanded,
                                onToggle: _toggleOverview,
                                pivotLabel: _pivotLabel(c),
                              )
                            : const SizedBox.shrink(),
                      ),
                      Expanded(
                        child: Stack(
                          fit: StackFit.expand,
                          children: <Widget>[
                            const ColoredBox(color: Colors.black),
                            PointCloudViewer(
                              controller: c,
                              // 点击未被设置面板遮挡的画布 → 关闭面板。
                              onTap: _overlayOpen ? _closeOverlay : null,
                            ),
                            if (loading || failed || empty)
                              Positioned.fill(
                                child: loading
                                    ? const _ViewerLoadingView()
                                    : failed
                                    ? _ViewerStateView(
                                        key: const ValueKey<String>(
                                          'pcd-viewer-error',
                                        ),
                                        icon: Icons.broken_image_outlined,
                                        title: '加载失败',
                                        message: _displayError(c.lastError),
                                        onRetry: () => unawaited(_load()),
                                        onBack: _handleBack,
                                        retryKey: const ValueKey<String>(
                                          'pcd-viewer-retry',
                                        ),
                                        backKey: const ValueKey<String>(
                                          'pcd-viewer-error-back',
                                        ),
                                      )
                                    : _ViewerStateView(
                                        key: const ValueKey<String>(
                                          'pcd-viewer-empty',
                                        ),
                                        icon: Icons.inbox_outlined,
                                        title: '点云为空',
                                        onRetry: () => unawaited(_load()),
                                        onBack: _handleBack,
                                        retryKey: const ValueKey<String>(
                                          'pcd-viewer-empty-retry',
                                        ),
                                        backKey: const ValueKey<String>(
                                          'pcd-viewer-empty-back',
                                        ),
                                      ),
                              ),
                            if (showAnalysis) _buildAnalysisBar(c, insets),
                            if (showTools) _buildTools(c, insets),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (_overlayOpen)
                    _buildOverlayPanel(
                      size: screen,
                      isSide: isSide,
                      insets: insets,
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// 左下角共享分析工具条（v0.25，[ViewerAnalysisBar]）：`聚焦` /（聚焦时
  /// `清除` + `退出` + 状态说明）/ `热力`（覆盖热力图 + 图例：4 类计数或旧数据
  /// `无法判断：…`）/ `回到设备视角`（仅当有完整设备位姿且已因手动拖动离开
  /// 位姿跟随）。放在右下四工具行的**上方**（bottom = 60），与工具不重叠；
  /// 宽限制 430，窄屏 / 1.3× 由组件内部 [Wrap] 自行换行；浮窗打开时与工具
  /// 一起让位。不传 `onReturnToDeviceView` → 组件内部调用
  /// `controller.setFollowEnabled(true)` 回到设备位姿视角。
  /// 聚焦 / 热力只影响高亮 / 叠加层，从不修改点云 / 不重载 / 不重新解析；
  /// 聚焦模式下轻点画布由 [PointCloudViewer] 转发 `controller.focusAt`。
  Widget _buildAnalysisBar(PointCloudViewerController c, EdgeInsets insets) {
    return Positioned(
      left: 12 + insets.left,
      right: 12 + insets.right,
      bottom: 60 + insets.bottom,
      child: Align(
        alignment: Alignment.bottomLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 430),
          // 窗口模式画布较矮（800×360 + 1.3× 时仅 ~237 高），用紧凑分析条
          // （更小内边距 / 字号，省略 R 说明但保留全部按钮、状态与图例行），
          // 保证「热力图例 + 聚焦状态」同时展开时仍完全落在画布内、不压工具；
          // 全屏空间充足，用完整版（含 `R≈… · …m 网格` 说明）。
          child: ViewerAnalysisBar(controller: c, compact: !_isFullscreen),
        ),
      ),
    );
  }

  /// 右下角常驻浮动工具簇（窗口 / 全屏同一位置）：
  /// `适配` · `工具` · `显示` · `全屏` / `退出全屏`（4 个；分享保持移除）。
  /// 直接可见、无需先开菜单；用 [Wrap] 在极窄 / 大字体下自动换行并保持
  /// 右对齐，避免横向溢出。`工具` 打开「地图工具」浮窗，`显示` 打开只含
  /// 显示控制的「显示设置」浮窗。
  Widget _buildTools(PointCloudViewerController c, EdgeInsets insets) {
    final maxWidth = math.min(520.0, MediaQuery.sizeOf(context).width - 24);
    return Positioned(
      right: 12 + insets.right,
      bottom: 12 + insets.bottom,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Wrap(
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            CapturePillButton(
              key: const ValueKey<String>('pcd-viewer-fit'),
              label: '适配',
              icon: Icons.fit_screen_rounded,
              tone: CaptureButtonTone.surface,
              height: 40,
              radius: 14,
              onPressed: c.resetView,
            ),
            CapturePillButton(
              key: const ValueKey<String>('pcd-viewer-map-tools'),
              label: '工具',
              icon: Icons.handyman_rounded,
              height: 40,
              radius: 14,
              onPressed: _toggleMapTools,
            ),
            CapturePillButton(
              key: const ValueKey<String>('pcd-viewer-display'),
              label: '显示',
              icon: Icons.tune_rounded,
              height: 40,
              radius: 14,
              onPressed: _toggleOverlay,
            ),
            CapturePillButton(
              key: const ValueKey<String>('pcd-viewer-fullscreen'),
              label: _isFullscreen ? '退出全屏' : '全屏',
              icon: _isFullscreen
                  ? Icons.fullscreen_exit_rounded
                  : Icons.fullscreen_rounded,
              tone: CaptureButtonTone.surface,
              height: 40,
              radius: 14,
              onPressed: _toggleFullscreen,
            ),
          ],
        ),
      ),
    );
  }

  /// 非模态右侧浮窗：横屏右侧停靠（几乎全高），极窄时贴底；窗口 / 全屏
  /// 均可用，位置避开全屏时的系统栏安全区。按 [_panel] 渲染：
  ///  * `显示` → 标题 `显示设置` + `ViewerSettingsPanel(includeMapTools: false)`
  ///    （仅点云显示 / 点云密度 / 恢复默认）；
  ///  * `工具` → 标题 `地图工具` + [MapToolsPanel]（自由选区 / 旋转中心 /
  ///    重新加载 / 数据概览）。
  Widget _buildOverlayPanel({
    required Size size,
    required bool isSide,
    required EdgeInsets insets,
  }) {
    final isMapTools = _panel == _ViewerPanel.mapTools;
    final panel = OverlayPanel(
      key: const ValueKey<String>('pcd-viewer-overlay-panel'),
      title: isMapTools ? '地图工具' : '显示设置',
      onBack: _closeOverlay,
      onClose: _closeOverlay,
      side: isSide,
      child: isMapTools
          ? MapToolsPanel(
              key: const ValueKey<String>('pcd-viewer-map-tools-panel'),
              controller: _viewer,
              onReload: _reloadMap,
              reloading: _viewer.isLoading,
              // 开始 / 退出选区后关闭面板，让画布无遮挡；再次点「工具」可
              // 清除选区或退出选区。
              onRequestClose: _closeOverlay,
            )
          : ViewerSettingsPanel(
              key: const ValueKey<String>('pcd-viewer-display-panel'),
              controller: _viewer,
              includeMapTools: false,
            ),
    );
    if (isSide) {
      final width = (size.width * 0.47).clamp(300.0, 380.0).toDouble();
      return Positioned(
        top: 6 + insets.top,
        bottom: 8 + insets.bottom,
        right: 8 + insets.right,
        width: width,
        child: panel,
      );
    }
    final maxHeight = math.min(
      size.height * 0.72,
      math.max(240.0, size.height - 24),
    );
    return Positioned(
      left: 10 + insets.left,
      right: 10 + insets.right,
      bottom: 10 + insets.bottom,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: panel,
      ),
    );
  }
}

/// 窗口模式的白色顶栏：仅返回箭头 + 文件名。
///
/// 适配 / 显示 / 全屏全部收进右下角常驻工具簇（不再放顶栏图标）。
/// 全屏模式下整个顶栏隐藏（黑色画布铺满整屏）。
class _ViewerHeader extends StatelessWidget {
  const _ViewerHeader({required this.title, required this.onBack});

  final String title;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: CaptureColors.surface,
      padding: const EdgeInsets.fromLTRB(4, 4, 8, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          CaptureIconButton(
            key: const ValueKey<String>('pcd-viewer-back'),
            icon: Icons.arrow_back_rounded,
            tooltip: '返回',
            semanticLabel: '返回地图',
            onPressed: onBack,
            color: CaptureColors.text,
            size: 44,
            iconSize: 24,
          ),
          const SizedBox(width: 2),
          Expanded(
            child: Text(
              title,
              key: const ValueKey<String>('pcd-viewer-title'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 21,
                fontWeight: FontWeight.w600,
                height: 1.2,
                letterSpacing: -0.1,
                color: CaptureColors.text,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 白色 `数据概览` 卡片：`原始: N · 显示: M`；点按展开更多事实（渲染 / 大小 /
/// 格式 / 旋转中心 / 着色 / 轨迹）。全部为实时数值，无说明文案；`轨迹` 仅在
/// 侧车轨迹已加载（≥ 2 个有效点）时出现，值为 `N 点`。
class _OverviewCard extends StatelessWidget {
  const _OverviewCard({
    required this.controller,
    required this.fileBytes,
    required this.expanded,
    required this.onToggle,
    required this.pivotLabel,
  });

  final PointCloudViewerController controller;
  final int? fileBytes;
  final bool expanded;
  final VoidCallback onToggle;
  final String pivotLabel;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final bytes = fileBytes;
    final dataType = c.dataType.trim();
    final summary =
        '原始: ${formatThousands(c.sourcePointCount)} · 显示: ${formatThousands(c.displayPointCount)}';
    return Container(
      key: const ValueKey<String>('pcd-viewer-overview'),
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      decoration: captureCardDecoration(),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: const ValueKey<String>('pcd-viewer-overview-toggle'),
          borderRadius: BorderRadius.circular(CaptureRadii.card),
          onTap: onToggle,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 7, 10, 7),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          const Text(
                            '数据概览',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              height: 1.25,
                              color: CaptureColors.text,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            summary,
                            key: const ValueKey<String>('pcd-viewer-info'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                              height: 1.3,
                              color: CaptureColors.muted,
                              fontFeatures: <FontFeature>[
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(
                      expanded
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      size: 22,
                      color: CaptureColors.muted,
                    ),
                  ],
                ),
                if (expanded) ...<Widget>[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 14,
                    runSpacing: 4,
                    children: <Widget>[
                      _OverviewFact(
                        valueKey: const ValueKey<String>(
                          'pcd-viewer-fact-render',
                        ),
                        label: '渲染',
                        value: formatThousands(c.renderedPointCount),
                      ),
                      _OverviewFact(
                        valueKey: const ValueKey<String>(
                          'pcd-viewer-fact-size',
                        ),
                        label: '大小',
                        value: bytes == null ? '—' : formatBytes(bytes),
                      ),
                      _OverviewFact(
                        valueKey: const ValueKey<String>(
                          'pcd-viewer-fact-format',
                        ),
                        label: '格式',
                        value: dataType.isEmpty ? '—' : dataType.toUpperCase(),
                      ),
                      _OverviewFact(
                        valueKey: const ValueKey<String>(
                          'pcd-viewer-fact-pivot',
                        ),
                        label: '旋转中心',
                        value: pivotLabel,
                      ),
                      // 着色方式跟随当前 ViewerSettings：距离着色（默认，彩虹）/
                      // 高度着色 / 单色；这里不展示近 / 远距离或 RGB 标签。
                      _OverviewFact(
                        valueKey: const ValueKey<String>(
                          'pcd-viewer-fact-color',
                        ),
                        label: '着色',
                        value: c.settings.colorMode.label,
                      ),
                      // 轨迹事实：仅当侧车轨迹已加载（≥ 2 个有效点）时出现。
                      // 轨迹折线 / 最新位姿标记由共享 PointCloudViewer 自动绘制，
                      // 本页不叠加图例或近 / 远标签。
                      if (c.hasTrajectory)
                        _OverviewFact(
                          valueKey: const ValueKey<String>(
                            'pcd-viewer-fact-trajectory',
                          ),
                          label: '轨迹',
                          value: '${formatThousands(c.trajectoryPointCount)} 点',
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 概览展开后的一项事实：`标签: 值`（值是独立的 [Text]，key 便于自动化读取）。
class _OverviewFact extends StatelessWidget {
  const _OverviewFact({
    required this.label,
    required this.value,
    required this.valueKey,
  });

  final String label;
  final String value;
  final Key valueKey;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          '$label: ',
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            height: 1.35,
            color: CaptureColors.muted,
          ),
        ),
        Text(
          value,
          key: valueKey,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            height: 1.35,
            color: CaptureColors.textSoft,
            fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

/// 加载中占位（浅色、无说明文案；不拦截顶栏返回）。
class _ViewerLoadingView extends StatelessWidget {
  const _ViewerLoadingView();

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: CaptureColors.bg,
      child: Center(
        child: SizedBox(
          width: 28,
          height: 28,
          child: CircularProgressIndicator(
            strokeWidth: 2.6,
            color: CaptureColors.primary,
          ),
        ),
      ),
    );
  }
}

/// 加载失败 / 空点云时的浅色占位：图标 + 短标题 + 可选短错误 + 重试 / 返回。
class _ViewerStateView extends StatelessWidget {
  const _ViewerStateView({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    required this.onRetry,
    required this.onBack,
    required this.retryKey,
    required this.backKey,
  });

  final IconData icon;
  final String title;
  final String? message;
  final VoidCallback onRetry;
  final VoidCallback onBack;
  final Key retryKey;
  final Key backKey;

  @override
  Widget build(BuildContext context) {
    final detail = message?.trim() ?? '';
    return ColoredBox(
      color: CaptureColors.bg,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 40, color: CaptureColors.faint),
              const SizedBox(height: 8),
              Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  height: 1.3,
                  color: CaptureColors.text,
                ),
              ),
              if (detail.isNotEmpty) ...<Widget>[
                const SizedBox(height: 4),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Text(
                    detail,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w400,
                      height: 1.45,
                      color: CaptureColors.muted,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: <Widget>[
                  CapturePillButton(
                    key: retryKey,
                    label: '重试',
                    icon: Icons.refresh_rounded,
                    height: 40,
                    onPressed: onRetry,
                  ),
                  CapturePillButton(
                    key: backKey,
                    label: '返回',
                    icon: Icons.arrow_back_rounded,
                    tone: CaptureButtonTone.surface,
                    height: 40,
                    onPressed: onBack,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
