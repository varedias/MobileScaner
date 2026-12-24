import 'package:flutter/material.dart';

import '../../theme.dart';

/// 文件 / 地图库等 Tab 页共用的深色页头：大标题 + 说明 + 右侧操作按钮。
///
/// 只负责呈现，不包含 SafeArea / Scaffold；宿主页自行包裹 [SafeArea]。
/// 标题与说明均限制单行省略，右侧 [trailing] 固定不收缩，避免 360 宽 +
/// 1.3× 字体时溢出。
class PageHeader extends StatelessWidget {
  const PageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  /// 主标题，例如 `文件管理` / `地图库`。
  final String title;

  /// 副标题，例如 `录包与点云 · 本地存储`。
  final String? subtitle;

  /// 右侧操作（通常是刷新按钮）。
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final sub = subtitle?.trim() ?? '';
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 12, 10, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  title,
                  key: const ValueKey<String>('page-title'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: PtText.heroTitle.copyWith(
                    fontSize: 25,
                    letterSpacing: -0.2,
                    height: 1.2,
                  ),
                ),
                if (sub.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 3),
                  Text(
                    sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: PtText.muted.copyWith(
                      fontSize: 12.5,
                      color: PtColors.muted,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...<Widget>[
            const SizedBox(width: 8),
            trailing!,
          ],
        ],
      ),
    );
  }
}
