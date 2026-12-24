import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/formatters.dart';
import '../../files/recorded_file.dart' show fileNameOf;
import '../../viewer/pcd_file_parser.dart';
import '../../viewer/point_cloud_viewer.dart';
import '../files/capture_style.dart';
import '../viewer_settings_page.dart';
import '../widgets/legend_card.dart';
import '../widgets/overlay_panel.dart';

/// 建图成果（`.pcd`）的查看页（Capture 浅色外壳 + 黑色点云画布）。
///
/// 结构与 Capture PCD 查看器一致：
///  * 白色顶栏：返回、文件名、右侧图标（适配 / 显示 / 分享）；
///  * 白色 `数据概览` 卡片：`原始: N · 显示: M`（点按展开：渲染 / 大小 /
///    格式 / 旋转中心）；无数据时隐藏；
///  * 黑色 [PointCloudViewer] 画布（与实时建图共用同一组件）：左下紧凑
///    [LegendCard]，右下 `适配`（白）与 `显示`（蓝）胶囊按钮；
///  * `显示` 打开非模态 [OverlayPanel] + [ViewerSettingsPanel]（点大小 /
///    着色 / 背景 / 坐标轴 / 显示点数 / 自由选区 / 旋转中心归零 / 恢复默认 /
///    数据概览）；点未被遮挡的画布、面板返回 / 关闭、顶栏返回或系统返回都会
///    先关闭面板；
///  * 加载 / 失败 / 空点云状态用浅色占位（无长说明），失败可重试；
///  * 分享走 `share_plus`；页面自建控制器（测试可注入 [controller]），不触碰
///    实时任务的查看器。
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
  bool _overlayOpen = false;
  bool _overviewExpanded = false;
  bool _loadCompleted = false;
  int? _fileBytes;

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

  /// 加载（或重新加载）[PcdViewerPage.filePath]。失败信息由控制器
  /// `lastError` 暴露，这里只负责完成标记与重建。
  Future<void> _load() async {
    if (_loadCompleted && mounted) {
      setState(() => _loadCompleted = false);
    }
    await _viewer.loadSnapshot(widget.filePath);
    if (!mounted) return;
    setState(() => _loadCompleted = true);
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

  void _openOverlay() {
    if (_overlayOpen || !_viewer.hasData) return;
    setState(() => _overlayOpen = true);
  }

  void _closeOverlay() {
    if (!_overlayOpen) return;
    setState(() => _overlayOpen = false);
  }

  void _toggleOverlay() {
    if (_overlayOpen) {
      _closeOverlay();
    } else {
      _openOverlay();
    }
  }

  /// 顶部返回箭头与系统返回键语义一致：先关设置面板，再退出页面。
  void _handleBack() {
    if (_overlayOpen) {
      _closeOverlay();
      return;
    }
    Navigator.of(context).maybePop();
  }

  void _toggleOverview() =>
      setState(() => _overviewExpanded = !_overviewExpanded);

  Future<void> _share() async {
    try {
      await Share.shareXFiles(<XFile>[
        XFile(widget.filePath, mimeType: 'application/octet-stream'),
      ], text: _title);
    } catch (_) {
      if (mounted) showCaptureSnack(context, '分享失败');
    }
  }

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
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final screen = MediaQuery.sizeOf(context);
    final isSide = screen.width > screen.height * 1.15 && screen.width >= 560;
    return PopScope(
      canPop: !_overlayOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _overlayOpen) _closeOverlay();
      },
      child: Scaffold(
        key: const ValueKey<String>('pcd-viewer-page'),
        backgroundColor: CaptureColors.surface,
        body: SafeArea(
          bottom: false,
          child: ListenableBuilder(
            listenable: _viewer,
            builder: (context, _) {
              final c = _viewer;
              final hasData = c.hasData;
              final loading = !hasData && (c.isLoading || !_loadCompleted);
              final failed = !hasData && !loading && c.lastError != null;
              final empty = !hasData && !loading && !failed;
              final legend = hasData ? c.legend : null;
              final showChrome = hasData && !_overlayOpen;

              return Stack(
                children: <Widget>[
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      _ViewerHeader(
                        title: _title,
                        onBack: _handleBack,
                        onShare: () => unawaited(_share()),
                        onFit: hasData ? c.resetView : null,
                        onDisplay: hasData ? _toggleOverlay : null,
                      ),
                      if (hasData)
                        _OverviewCard(
                          controller: c,
                          fileBytes: _fileBytes,
                          expanded: _overviewExpanded,
                          onToggle: _toggleOverview,
                          pivotLabel: _pivotLabel(c),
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
                            if (showChrome && legend != null)
                              Positioned(
                                left: 12,
                                bottom: 12 + bottomInset,
                                child: ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: math.min(
                                      300.0,
                                      math.max(160.0, screen.width - 280),
                                    ),
                                  ),
                                  child: LegendCard(
                                    text: legend.text,
                                    colors: legend.colors,
                                    lowLabel: legend.lowLabel,
                                    highLabel: legend.highLabel,
                                  ),
                                ),
                              ),
                            if (showChrome)
                              Positioned(
                                right: 12,
                                bottom: 12 + bottomInset,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    CapturePillButton(
                                      key: const ValueKey<String>(
                                        'pcd-viewer-fit',
                                      ),
                                      label: '适配',
                                      icon: Icons.fit_screen_rounded,
                                      tone: CaptureButtonTone.surface,
                                      height: 40,
                                      radius: 14,
                                      onPressed: c.resetView,
                                    ),
                                    const SizedBox(width: 8),
                                    CapturePillButton(
                                      key: const ValueKey<String>(
                                        'pcd-viewer-display',
                                      ),
                                      label: '显示',
                                      icon: Icons.tune_rounded,
                                      height: 40,
                                      radius: 14,
                                      onPressed: _toggleOverlay,
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (_overlayOpen)
                    _buildOverlayPanel(size: screen, isSide: isSide),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// 非模态「显示设置」面板：横屏右侧停靠（几乎全高），极窄时贴底。
  Widget _buildOverlayPanel({required Size size, required bool isSide}) {
    final panel = OverlayPanel(
      key: const ValueKey<String>('pcd-viewer-overlay-panel'),
      title: '显示设置',
      onBack: _closeOverlay,
      onClose: _closeOverlay,
      side: isSide,
      child: ViewerSettingsPanel(controller: _viewer),
    );
    if (isSide) {
      final width = (size.width * 0.47).clamp(300.0, 380.0).toDouble();
      return Positioned(
        top: 6,
        bottom: 8,
        right: 8,
        width: width,
        child: panel,
      );
    }
    final maxHeight = math.min(
      size.height * 0.72,
      math.max(240.0, size.height - 24),
    );
    return Positioned(
      left: 10,
      right: 10,
      bottom: 10,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: panel,
      ),
    );
  }
}

/// 白色顶栏：返回、文件名、右侧图标（适配 / 显示 / 分享）。
class _ViewerHeader extends StatelessWidget {
  const _ViewerHeader({
    required this.title,
    required this.onBack,
    required this.onShare,
    required this.onFit,
    required this.onDisplay,
  });

  final String title;
  final VoidCallback onBack;
  final VoidCallback onShare;
  final VoidCallback? onFit;
  final VoidCallback? onDisplay;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: CaptureColors.surface,
      padding: const EdgeInsets.fromLTRB(4, 4, 6, 4),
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
          if (onFit != null)
            CaptureIconButton(
              key: const ValueKey<String>('pcd-viewer-fit-top'),
              icon: Icons.fit_screen_rounded,
              tooltip: '适配视图',
              onPressed: onFit,
              color: CaptureColors.text,
              size: 42,
              iconSize: 21,
            ),
          if (onDisplay != null)
            CaptureIconButton(
              key: const ValueKey<String>('pcd-viewer-display-top'),
              icon: Icons.tune_rounded,
              tooltip: '显示设置',
              onPressed: onDisplay,
              color: CaptureColors.text,
              size: 42,
              iconSize: 21,
            ),
          CaptureIconButton(
            key: const ValueKey<String>('pcd-viewer-share'),
            icon: Icons.ios_share_rounded,
            tooltip: '分享文件',
            semanticLabel: '分享 PCD 文件',
            onPressed: onShare,
            color: CaptureColors.text,
            size: 42,
            iconSize: 21,
          ),
        ],
      ),
    );
  }
}

/// 白色 `数据概览` 卡片：`原始: N · 显示: M`；点按展开更多事实（渲染 / 大小 /
/// 格式 / 旋转中心）。全部为实时数值，无说明文案。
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
                      if (c.hasColorSource)
                        const _OverviewFact(
                          valueKey: ValueKey<String>('pcd-viewer-fact-color'),
                          label: '颜色',
                          value: 'RGB',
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
