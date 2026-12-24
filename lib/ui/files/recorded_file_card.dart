import 'package:flutter/material.dart';

import '../../core/formatters.dart';
import '../../files/recorded_file.dart';
import '../../theme.dart';

/// 文件卡片「更多」菜单里的操作。
enum RecordedFileAction { share, rename, delete }

/// 文件库 / 地图库共用的文件卡片。
///
/// 展示：类别图标、文件名、类别徽标（`点云 · PCD` / `录包 · ZZ` / `录包 · PCAP`）、
/// 点云成果的 `POINTS` 数量、大小、修改时间；右侧为「更多」菜单（分享 / 重命名 /
/// 删除）。整卡可点击（点云 → PCD 查看器；录包 → 信息弹层）。
///
/// 元信息行使用 [Wrap]，在 360 宽 + 1.3× 字体下自动换行，不产生横向溢出。
class RecordedFileCard extends StatelessWidget {
  const RecordedFileCard({
    super.key,
    required this.file,
    required this.onTap,
    required this.onAction,
    this.pointCount,
  });

  /// 文件模型。
  final RecordedFile file;

  /// 点云文件的 `POINTS` 数量（头部解析失败 / 非 PCD 时为 `null`）。
  final int? pointCount;

  /// 点按整卡。
  final VoidCallback onTap;

  /// 「更多」菜单选择后的回调。
  final ValueChanged<RecordedFileAction> onAction;

  @override
  Widget build(BuildContext context) {
    final isMap = file.isMap;
    final accent = isMap ? PtColors.accent : PtColors.warning;
    final iconBg = isMap ? const Color(0xFF12313A) : PtColors.warningSurface;
    final iconBorder = isMap ? const Color(0xFF29525B) : PtColors.warningBorder;
    final semanticParts = <String>[
      file.displayLabel,
      file.name,
      file.formattedSize,
      file.formattedTime,
      if (pointCount != null) 'POINTS $pointCount',
    ];
    return Semantics(
      button: true,
      label: semanticParts.join('，'),
      child: Material(
        color: Colors.transparent,
        child: Ink(
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: <Color>[Color(0xFF102130), Color(0xFF0C1925)],
            ),
            borderRadius: BorderRadius.circular(PtRadii.card),
            border: Border.all(color: PtColors.border),
          ),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(PtRadii.card),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 2, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: iconBg,
                      borderRadius: BorderRadius.circular(13),
                      border: Border.all(color: iconBorder),
                    ),
                    child: Icon(
                      isMap
                          ? Icons.scatter_plot_rounded
                          : Icons.inventory_2_outlined,
                      size: 21,
                      color: accent,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          file.name,
                          key: ValueKey<String>('file-name-${file.name}'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: PtText.tileTitle.copyWith(
                            fontSize: 14.5,
                            height: 1.3,
                          ),
                        ),
                        const SizedBox(height: 7),
                        Wrap(
                          spacing: 6,
                          runSpacing: 5,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: <Widget>[
                            _KindBadge(
                              label: file.displayLabel,
                              color: accent,
                              background: iconBg,
                              border: iconBorder,
                            ),
                            if (isMap)
                              _MetaText(
                                textKey: ValueKey<String>(
                                  'file-points-${file.name}',
                                ),
                                icon: Icons.blur_on_rounded,
                                text:
                                    'POINTS ${pointCount == null ? '—' : formatThousands(pointCount!)}',
                                color: PtColors.accent,
                                emphasized: true,
                              ),
                            _MetaText(
                              textKey: ValueKey<String>(
                                'file-size-${file.name}',
                              ),
                              icon: Icons.sd_storage_outlined,
                              text: file.formattedSize,
                            ),
                            _MetaText(
                              textKey: ValueKey<String>(
                                'file-time-${file.name}',
                              ),
                              icon: Icons.schedule_rounded,
                              text: file.formattedTime,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  PopupMenuButton<RecordedFileAction>(
                    key: ValueKey<String>('file-more-${file.name}'),
                    tooltip: '更多操作',
                    padding: EdgeInsets.zero,
                    icon: const Icon(
                      Icons.more_vert_rounded,
                      size: 20,
                      color: PtColors.muted,
                    ),
                    color: const Color(0xFF102330),
                    surfaceTintColor: Colors.transparent,
                    elevation: 8,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: const BorderSide(color: PtColors.borderStrong),
                    ),
                    onSelected: onAction,
                    itemBuilder: (context) =>
                        <PopupMenuEntry<RecordedFileAction>>[
                          _actionItem(
                            key: ValueKey<String>(
                              'file-action-share-${file.name}',
                            ),
                            action: RecordedFileAction.share,
                            icon: Icons.ios_share_rounded,
                            label: '分享',
                            color: PtColors.textSoft,
                          ),
                          _actionItem(
                            key: ValueKey<String>(
                              'file-action-rename-${file.name}',
                            ),
                            action: RecordedFileAction.rename,
                            icon: Icons.drive_file_rename_outline_rounded,
                            label: '重命名',
                            color: PtColors.textSoft,
                          ),
                          _actionItem(
                            key: ValueKey<String>(
                              'file-action-delete-${file.name}',
                            ),
                            action: RecordedFileAction.delete,
                            icon: Icons.delete_outline_rounded,
                            label: '删除',
                            color: PtColors.danger,
                          ),
                        ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  PopupMenuItem<RecordedFileAction> _actionItem({
    required Key key,
    required RecordedFileAction action,
    required IconData icon,
    required String label,
    required Color color,
  }) {
    return PopupMenuItem<RecordedFileAction>(
      key: key,
      value: action,
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 9),
          Text(
            label,
            style: PtText.body.copyWith(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

/// 类别徽标（`点云 · PCD` / `录包 · ZZ` / `录包 · PCAP`）。
class _KindBadge extends StatelessWidget {
  const _KindBadge({
    required this.label,
    required this.color,
    required this.background,
    required this.border,
  });

  final String label;
  final Color color;
  final Color background;
  final Color border;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: border),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          height: 1.2,
          letterSpacing: 0.2,
          color: color,
        ),
      ),
    );
  }
}

/// 带小图标的元信息（大小 / 修改时间 / POINTS）。
class _MetaText extends StatelessWidget {
  const _MetaText({
    required this.icon,
    required this.text,
    this.textKey,
    this.color,
    this.emphasized = false,
  });

  final IconData icon;
  final String text;

  /// 落在内部 [Text] 上的 key（便于测试 / 自动化直接读取文案）。
  final Key? textKey;
  final Color? color;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final fg = color ?? PtColors.muted;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Icon(icon, size: 12, color: emphasized ? fg : PtColors.faint),
        const SizedBox(width: 3),
        // Flexible + ellipsis：大字体（1.3× / 系统最大字号）下 Wrap 换行时
        // 仍不会超出卡片可用宽度。
        Flexible(
          child: Text(
            text,
            key: textKey,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: emphasized ? FontWeight.w700 : FontWeight.w500,
              height: 1.25,
              color: fg,
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}
