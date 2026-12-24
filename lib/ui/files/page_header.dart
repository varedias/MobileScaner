import 'package:flutter/material.dart';

import 'capture_style.dart';

/// Capture 风格的浅色页头：大标题 + 可选的事实性摘要（数量 / 大小）+ 右侧操作。
///
/// 不包含副标题或说明文案；只负责呈现，不包 SafeArea / Scaffold。
class PageHeader extends StatelessWidget {
  const PageHeader({
    super.key,
    required this.title,
    this.summary,
    this.summaryKey,
    this.actions = const <Widget>[],
  });

  /// 页标题：`文件` / `地图` / `设置`。
  final String title;

  /// 可选的紧凑摘要（例如 `3 个成果 · 共 4.42 MB`），紧跟标题、单行省略。
  final String? summary;
  final Key? summaryKey;

  /// 右侧图标操作（导入 / 刷新等）。
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final sub = summary?.trim() ?? '';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
      child: SizedBox(
        height: 46,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Text(
              title,
              key: const ValueKey<String>('page-title'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w700,
                height: 1.15,
                letterSpacing: -0.2,
                color: CaptureColors.text,
              ),
            ),
            if (sub.isNotEmpty) ...<Widget>[
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  sub,
                  key: summaryKey,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    height: 1.3,
                    color: CaptureColors.muted,
                    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ] else
              const Spacer(),
            ...actions,
          ],
        ),
      ),
    );
  }
}
