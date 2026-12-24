import 'package:flutter/material.dart';

import 'capture_style.dart';

/// 列表加载中：居中的主色转圈（无说明文案）。
class LibraryLoadingView extends StatelessWidget {
  const LibraryLoadingView({super.key, this.message});

  /// 保留参数兼容旧调用；浅色 Capture 风格下不展示文字。
  final String? message;

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: SizedBox(
        width: 28,
        height: 28,
        child: CircularProgressIndicator(
          strokeWidth: 2.6,
          color: CaptureColors.primary,
        ),
      ),
    );
  }
}

/// Capture 风格空状态：可选图标 + 一句短标题 + 可选短提示 + 可选操作按钮。
///
/// 使用 [SingleChildScrollView] + 最小高度居中，800×360 / 1.3× 字体下不会溢出。
class LibraryEmptyView extends StatelessWidget {
  const LibraryEmptyView({
    super.key,
    required this.title,
    this.hint,
    this.icon,
    this.actionLabel,
    this.actionIcon,
    this.actionKey,
    this.onAction,
    this.secondaryLabel,
    this.secondaryKey,
    this.onSecondary,
  });

  /// 短标题：`暂无 PCD 文件` / `暂无文件`。
  final String title;

  /// 可选短提示（≤ 一行，例如 `建图完成后将显示在这里`）。
  final String? hint;

  /// 可选图标组件（地图库传点阵图标；文件页可不传）。
  final Widget? icon;

  final String? actionLabel;
  final IconData? actionIcon;
  final Key? actionKey;
  final VoidCallback? onAction;
  final String? secondaryLabel;
  final Key? secondaryKey;
  final VoidCallback? onSecondary;

  @override
  Widget build(BuildContext context) {
    final tip = hint?.trim() ?? '';
    final hasAction = onAction != null && (actionLabel ?? '').isNotEmpty;
    final hasSecondary =
        onSecondary != null && (secondaryLabel ?? '').isNotEmpty;
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: (constraints.maxHeight - 36).clamp(
                0.0,
                double.infinity,
              ),
            ),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (icon != null) ...<Widget>[
                    icon!,
                    const SizedBox(height: 10),
                  ],
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                      height: 1.35,
                      color: CaptureColors.muted,
                    ),
                  ),
                  if (tip.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 4),
                    Text(
                      tip,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w400,
                        height: 1.4,
                        color: CaptureColors.faint,
                      ),
                    ),
                  ],
                  if (hasAction) ...<Widget>[
                    const SizedBox(height: 14),
                    CapturePillButton(
                      key: actionKey,
                      label: actionLabel!,
                      icon: actionIcon,
                      height: 40,
                      onPressed: onAction,
                    ),
                  ],
                  if (hasSecondary) ...<Widget>[
                    const SizedBox(height: 4),
                    CaptureTextButton(
                      key: secondaryKey,
                      label: secondaryLabel!,
                      onPressed: onSecondary,
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 加载失败：简短标题 + 一行错误 + 蓝色「重试」按钮（无长说明）。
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
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Icon(
              Icons.error_outline_rounded,
              size: 36,
              color: CaptureColors.faint,
            ),
            const SizedBox(height: 8),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                height: 1.3,
                color: CaptureColors.text,
              ),
            ),
            const SizedBox(height: 4),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Text(
                message,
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
            const SizedBox(height: 12),
            CapturePillButton(
              key: retryKey,
              label: '重试',
              icon: Icons.refresh_rounded,
              height: 40,
              onPressed: onRetry,
            ),
          ],
        ),
      ),
    );
  }
}

/// 列表顶部的轻量错误条（已有数据、仅刷新失败时使用）。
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
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
      decoration: BoxDecoration(
        color: CaptureColors.warningSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: CaptureColors.warningBorder),
      ),
      child: Row(
        children: <Widget>[
          const Icon(
            Icons.error_outline_rounded,
            size: 16,
            color: CaptureColors.warning,
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              message,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                height: 1.35,
                color: CaptureColors.warning,
              ),
            ),
          ),
          CaptureTextButton(
            key: retryKey,
            label: '重试',
            onPressed: onRetry,
            fontSize: 12.5,
          ),
        ],
      ),
    );
  }
}
