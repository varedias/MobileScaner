import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/formatters.dart';
import '../../files/recorded_file.dart' show fileNameOf;
import '../../theme.dart';
import '../../viewer/pcd_file_parser.dart';
import '../../viewer/point_cloud_viewer.dart';
import '../files/file_dialogs.dart' show describeFileError;
import '../viewer_settings_page.dart';
import '../widgets/legend_card.dart';
import '../widgets/overlay_panel.dart';
import '../widgets/pt_buttons.dart';

/// 建图成果（`.pcd`）的查看页：与实时建图共用同一个 [PointCloudViewer]。
///
/// 页面职责：
///  * 用独立的 [PointCloudViewerController] 加载 [filePath]（不触碰实时任务
///    的查看器状态），首屏自动加载，失败时可重试；
///  * 全屏深色画布：顶部栏（返回、文件名、点数 / 大小 / 格式、分享）、右侧
///    轨道（适配 / 显示）、左下角图例（[LegendCard]）；
///  * 「显示」打开非模态 [OverlayPanel] + [ViewerSettingsPanel]：点大小、
///    着色方式、背景、坐标轴、显示点数、自由选区、旋转中心归零、恢复默认、
///    数据概览；
///  * 点击未被面板遮挡的画布关闭设置面板；系统返回键先关面板、再退出页面；
///  * 分享通过 `share_plus` 调起系统分享面板（文件以 `application/octet-stream`
///    发送，无上传 / 服务器逻辑）。
///
/// 测试可注入 [controller]（普通入口不传，页面自建并负责 dispose）。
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
      // 文件缺失 / 无权限：大小保持未知，由加载错误视图说明原因。
    }
  }

  void _onViewerMessage(String message) {
    final text = message.trim();
    if (text.isEmpty) return;
    _snack(text);
  }

  void _snack(String text) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(text, maxLines: 3, overflow: TextOverflow.ellipsis),
        duration: const Duration(seconds: 3),
        margin: const EdgeInsets.fromLTRB(14, 0, 14, 18),
      ),
    );
  }

  /// 把控制器 / 解析器的原始错误整理成适合用户阅读的短句。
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

  /// 顶部返回箭头与系统返回键语义一致：先关设置面板，再退出页面。
  void _handleBack() {
    if (_overlayOpen) {
      _closeOverlay();
      return;
    }
    Navigator.of(context).maybePop();
  }

  Future<void> _share() async {
    try {
      await Share.shareXFiles(<XFile>[
        XFile(widget.filePath, mimeType: 'application/octet-stream'),
      ], text: _title);
    } catch (error) {
      _snack('分享失败：${describeFileError(error)}');
    }
  }

  /// 顶栏副标题：`点数 · 大小 · 格式 · RGB`，缺失项自动省略。
  String _infoLine(PointCloudViewerController c) {
    final parts = <String>[];
    if (c.sourcePointCount > 0 || c.hasData) {
      parts.add('${formatThousands(c.sourcePointCount)} 点');
    }
    final bytes = _fileBytes;
    if (bytes != null) parts.add(formatBytes(bytes));
    final dataType = c.dataType.trim();
    if (dataType.isNotEmpty) parts.add(dataType.toUpperCase());
    if (c.hasColorSource) parts.add('RGB');
    if (parts.isEmpty) return '正在读取点云信息…';
    return parts.join(' · ');
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_overlayOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _overlayOpen) _closeOverlay();
      },
      child: Scaffold(
        key: const ValueKey<String>('pcd-viewer-page'),
        backgroundColor: Colors.black,
        body: ListenableBuilder(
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
              fit: StackFit.expand,
              children: <Widget>[
                PointCloudViewer(
                  controller: c,
                  // 点击未被设置面板遮挡的画布 → 关闭面板。
                  onTap: _overlayOpen ? _closeOverlay : null,
                ),
                if (loading)
                  Positioned.fill(child: _ViewerLoadingView(title: _title)),
                if (failed)
                  Positioned.fill(
                    child: _ViewerMessageView(
                      key: const ValueKey<String>('pcd-viewer-error'),
                      icon: Icons.broken_image_outlined,
                      iconColor: PtColors.warning,
                      iconBackground: PtColors.warningSurface,
                      iconBorder: PtColors.warningBorder,
                      title: '点云加载失败',
                      message: _displayError(c.lastError),
                      onRetry: () => unawaited(_load()),
                      onBack: _handleBack,
                      retryKey: const ValueKey<String>('pcd-viewer-retry'),
                      backKey: const ValueKey<String>('pcd-viewer-error-back'),
                    ),
                  ),
                if (empty)
                  Positioned.fill(
                    child: _ViewerMessageView(
                      key: const ValueKey<String>('pcd-viewer-empty'),
                      icon: Icons.inbox_outlined,
                      iconColor: PtColors.info,
                      iconBackground: const Color(0xFF14283A),
                      iconBorder: const Color(0xFF26465C),
                      title: '点云为空',
                      message: '该 PCD 文件没有可显示的点。\n可以返回地图库选择其它成果。',
                      onRetry: () => unawaited(_load()),
                      onBack: _handleBack,
                      retryKey: const ValueKey<String>(
                        'pcd-viewer-empty-retry',
                      ),
                      backKey: const ValueKey<String>('pcd-viewer-empty-back'),
                    ),
                  ),
                SafeArea(
                  minimum: EdgeInsets.zero,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final size = constraints.biggest;
                      final isSide =
                          size.width > size.height * 1.15 && size.width >= 560;
                      return Stack(
                        clipBehavior: Clip.none,
                        children: <Widget>[
                          if (showChrome && legend != null)
                            Positioned(
                              left: 12,
                              bottom: 16,
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth: math.min(
                                    300.0,
                                    math.max(140.0, size.width - 92),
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
                              right: 10,
                              bottom: 16,
                              child: _ViewerRail(
                                onFit: c.resetView,
                                onDisplay: _openOverlay,
                              ),
                            ),
                          // 顶栏最后绘制，保证始终可点（加载 / 错误 / 设置面板打开时都能返回）。
                          Positioned(
                            top: 0,
                            left: 0,
                            right: 0,
                            child: _ViewerTopBar(
                              title: _title,
                              info: _infoLine(c),
                              onBack: _handleBack,
                              onShare: () => unawaited(_share()),
                            ),
                          ),
                          if (_overlayOpen)
                            _buildOverlayPanel(size: size, isSide: isSide),
                        ],
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// 非模态「显示设置」面板：竖屏贴底（最高 66% 屏高），宽屏右侧停靠。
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
        top: 8,
        bottom: 8,
        right: 10,
        width: width,
        child: panel,
      );
    }
    final maxHeight = math.min(
      size.height * 0.66,
      math.max(240.0, size.height - 24),
    );
    return Positioned(
      left: 10,
      right: 10,
      bottom: 12,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: panel,
      ),
    );
  }
}

/// 顶栏：返回、文件名 + 信息行、分享。底部带渐隐遮罩，避免盖住点云时文字发虚。
class _ViewerTopBar extends StatelessWidget {
  const _ViewerTopBar({
    required this.title,
    required this.info,
    required this.onBack,
    required this.onShare,
  });

  final String title;
  final String info;
  final VoidCallback onBack;
  final VoidCallback onShare;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 18),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            Color(0xE604080D),
            Color(0xB304080D),
            Color(0x0004080D),
          ],
          stops: <double>[0.0, 0.62, 1.0],
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          PtIconButton(
            key: const ValueKey<String>('pcd-viewer-back'),
            icon: Icons.arrow_back_rounded,
            tooltip: '返回',
            semanticLabel: '返回地图库',
            onPressed: onBack,
            background: const Color(0xCC12222F),
            borderColor: PtColors.border,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  title,
                  key: const ValueKey<String>('pcd-viewer-title'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: PtText.bodyStrong.copyWith(
                    fontSize: 15,
                    height: 1.25,
                    letterSpacing: 0.1,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  info,
                  key: const ValueKey<String>('pcd-viewer-info'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    height: 1.25,
                    color: PtColors.muted,
                    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          PtIconButton(
            key: const ValueKey<String>('pcd-viewer-share'),
            icon: Icons.ios_share_rounded,
            tooltip: '分享文件',
            semanticLabel: '分享 PCD 文件',
            onPressed: onShare,
            background: const Color(0xCC12222F),
            borderColor: PtColors.border,
          ),
        ],
      ),
    );
  }
}

/// 右侧悬浮轨道：适配（重置视角 + 旋转中心）与显示（打开显示设置）。
class _ViewerRail extends StatelessWidget {
  const _ViewerRail({required this.onFit, required this.onDisplay});

  final VoidCallback onFit;
  final VoidCallback onDisplay;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xE60D1B27),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: PtColors.border),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.34),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _RailButton(
            key: const ValueKey<String>('pcd-viewer-fit'),
            icon: Icons.fit_screen_rounded,
            label: '适配',
            tooltip: '适配视图：重置视角与旋转中心',
            onTap: onFit,
          ),
          Container(
            width: 26,
            height: 1,
            margin: const EdgeInsets.symmetric(vertical: 3),
            color: PtColors.border,
          ),
          _RailButton(
            key: const ValueKey<String>('pcd-viewer-display'),
            icon: Icons.tune_rounded,
            label: '显示',
            tooltip: '显示设置',
            onTap: onDisplay,
          ),
        ],
      ),
    );
  }
}

/// 轨道上的单个图标按钮（上图标下文字）。
class _RailButton extends StatelessWidget {
  const _RailButton({
    super.key,
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: tooltip,
      child: ExcludeSemantics(
        child: Tooltip(
          message: tooltip,
          excludeFromSemantics: true,
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(13),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: SizedBox(
                width: 46,
                height: 52,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Icon(icon, size: 20, color: PtColors.text),
                    const SizedBox(height: 3),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        height: 1.1,
                        color: PtColors.textSoft,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 首次加载 / 重试中的居中占位（不拦截顶栏返回）。
class _ViewerLoadingView extends StatelessWidget {
  const _ViewerLoadingView({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 96, 24, 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: const Color(0xE612222F),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: PtColors.borderStrong),
                ),
                child: const Center(
                  child: SizedBox(
                    width: 26,
                    height: 26,
                    child: CircularProgressIndicator(strokeWidth: 2.4),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text('正在加载点云…', style: PtText.bodyStrong.copyWith(fontSize: 15)),
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 260),
                child: Text(
                  title,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: PtText.muted.copyWith(fontSize: 12),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 加载失败 / 空点云时的居中提示卡片（含重试与返回）。
class _ViewerMessageView extends StatelessWidget {
  const _ViewerMessageView({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.iconBackground,
    required this.iconBorder,
    required this.title,
    required this.message,
    required this.onRetry,
    required this.onBack,
    required this.retryKey,
    required this.backKey,
  });

  final IconData icon;
  final Color iconColor;
  final Color iconBackground;
  final Color iconBorder;
  final String title;
  final String message;
  final VoidCallback onRetry;
  final VoidCallback onBack;
  final Key retryKey;
  final Key backKey;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 88, 20, 28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Container(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
            decoration: BoxDecoration(
              color: const Color(0xF20E1B26),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: PtColors.borderStrong),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.42),
                  blurRadius: 30,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Center(
                  child: Container(
                    width: 58,
                    height: 58,
                    decoration: BoxDecoration(
                      color: iconBackground,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: iconBorder),
                    ),
                    child: Icon(icon, size: 28, color: iconColor),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: PtText.panelTitle.copyWith(fontSize: 18.5),
                ),
                const SizedBox(height: 8),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: PtText.muted.copyWith(fontSize: 12.5, height: 1.5),
                ),
                const SizedBox(height: 18),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: PtPrimaryButton(
                        key: retryKey,
                        label: '重试',
                        icon: Icons.refresh_rounded,
                        height: 44,
                        onPressed: onRetry,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: PtSecondaryButton(
                        key: backKey,
                        label: '返回',
                        icon: Icons.arrow_back_rounded,
                        height: 44,
                        dense: true,
                        onPressed: onBack,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
