import 'package:flutter/material.dart';

import '../../theme.dart';
import '../widgets/pt_buttons.dart';

/// 文件 / 地图库列表的加载中占位（居中转圈 + 文案）。
class LibraryLoadingView extends StatelessWidget {
  const LibraryLoadingView({super.key, this.message = '正在读取文件…'});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(strokeWidth: 2.4),
            ),
            const SizedBox(height: 14),
            Text(message, style: PtText.muted),
          ],
        ),
      ),
    );
  }
}

/// 文件 / 地图库的空状态：图标 + 标题 + 操作提示 + 可选操作按钮。
///
/// 使用 [SingleChildScrollView] + 最小高度居中，保证 360×800、1.3× 字体以及
/// 横屏 / 小高度窗口都不会溢出。
class LibraryEmptyView extends StatelessWidget {
  const LibraryEmptyView({
    super.key,
    required this.icon,
    required this.title,
    required this.hint,
    this.actionLabel,
    this.actionIcon,
    this.actionKey,
    this.onAction,
    this.secondaryLabel,
    this.secondaryKey,
    this.onSecondary,
  });

  final IconData icon;
  final String title;
  final String hint;

  /// 主操作按钮（例如 `从设备导入` / `刷新`）。
  final String? actionLabel;
  final IconData? actionIcon;
  final Key? actionKey;
  final VoidCallback? onAction;

  /// 可选次操作（例如筛选为空时的 `查看全部文件`）。
  final String? secondaryLabel;
  final Key? secondaryKey;
  final VoidCallback? onSecondary;

  @override
  Widget build(BuildContext context) {
    final hasPrimary = onAction != null && (actionLabel ?? '').isNotEmpty;
    final hasSecondary =
        onSecondary != null && (secondaryLabel ?? '').isNotEmpty;
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 28),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: (constraints.maxHeight - 44).clamp(
                0.0,
                double.infinity,
              ),
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 300),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Center(
                      child: Container(
                        width: 68,
                        height: 68,
                        decoration: BoxDecoration(
                          color: PtColors.accentSurface,
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(color: PtColors.borderStrong),
                        ),
                        child: Icon(icon, size: 32, color: PtColors.accent),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      title,
                      textAlign: TextAlign.center,
                      style: PtText.bodyStrong.copyWith(
                        fontSize: 16.5,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      hint,
                      textAlign: TextAlign.center,
                      style: PtText.muted.copyWith(
                        fontSize: 12.5,
                        height: 1.55,
                      ),
                    ),
                    if (hasPrimary) ...<Widget>[
                      const SizedBox(height: 20),
                      PtPrimaryButton(
                        key: actionKey,
                        label: actionLabel!,
                        icon: actionIcon,
                        expand: true,
                        height: 44,
                        onPressed: onAction,
                      ),
                    ],
                    if (hasSecondary) ...<Widget>[
                      const SizedBox(height: 8),
                      PtSecondaryButton(
                        key: secondaryKey,
                        label: secondaryLabel!,
                        icon: Icons.list_alt_rounded,
                        expand: true,
                        height: 42,
                        dense: true,
                        onPressed: onSecondary,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 加载失败占位：图标 + 标题 + 错误详情 + 重试按钮。
class LibraryErrorView extends StatelessWidget {
  const LibraryErrorView({
    super.key,
    required this.message,
    required this.onRetry,
    this.retryKey,
    this.title = '加载失败',
  });

  final String message;
  final String title;
  final VoidCallback onRetry;
  final Key? retryKey;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Center(
                child: Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: PtColors.warningSurface,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: PtColors.warningBorder),
                  ),
                  child: const Icon(
                    Icons.folder_off_outlined,
                    size: 30,
                    color: PtColors.warning,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                title,
                textAlign: TextAlign.center,
                style: PtText.bodyStrong.copyWith(fontSize: 16.5),
              ),
              const SizedBox(height: 8),
              Text(
                message,
                textAlign: TextAlign.center,
                style: PtText.muted.copyWith(height: 1.5),
              ),
              const SizedBox(height: 18),
              PtPrimaryButton(
                key: retryKey,
                label: '重试',
                icon: Icons.refresh_rounded,
                height: 44,
                onPressed: onRetry,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 列表顶部的轻量错误横幅（已有数据、仅刷新失败时使用）。
class InlineErrorBanner extends StatelessWidget {
  const InlineErrorBanner({
    super.key,
    required this.message,
    required this.onRetry,
    this.retryKey,
  });

  final String message;
  final VoidCallback onRetry;
  final Key? retryKey;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 0, 14, 8),
      padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
      decoration: BoxDecoration(
        color: PtColors.warningSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: PtColors.warningBorder),
      ),
      child: Row(
        children: <Widget>[
          const Icon(
            Icons.error_outline_rounded,
            size: 16,
            color: PtColors.warning,
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              message,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: PtText.error.copyWith(color: PtColors.warningBright),
            ),
          ),
          TextButton(
            key: retryKey,
            onPressed: onRetry,
            style: TextButton.styleFrom(
              foregroundColor: PtColors.warningBright,
              minimumSize: const Size(44, 36),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            ),
            child: const Text('重试'),
          ),
        ],
      ),
    );
  }
}
