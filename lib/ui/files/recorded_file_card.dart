import 'package:flutter/material.dart';

import '../../core/formatters.dart';
import '../../files/recorded_file.dart';
import 'capture_style.dart';

/// 文件卡片「更多」菜单里的操作。
enum RecordedFileAction {
  share,

  /// 回放测试：仅录包（`.zz` / `.pcap`）且宿主提供回调时出现。
  replay,

  /// 快速出 PCD（v0.29）：仅录包且宿主提供回调时出现。后台以最高速跑算法、
  /// 不显示建模过程，完成后直接打开 PCD。
  fastPcd,
  rename,
  delete,
}

/// Capture 风格的白色文件卡片（文件 / 地图库共用）。
///
/// 结构：点阵 / 录包图标（多选模式下换成圆形勾选框）· 文件名 · 类别徽标 +
/// `POINTS n`（点云）+ 大小 + 修改时间 · 右侧 3 点菜单（分享 / 回放测试 /
/// 重命名 / 删除；多选模式下隐藏）。整卡可点，可长按进入多选。
/// 元信息行使用 [Wrap]，在 1.3× 字体下自动换行，不产生溢出。
class RecordedFileCard extends StatelessWidget {
  const RecordedFileCard({
    super.key,
    required this.file,
    required this.onTap,
    required this.onAction,
    this.pointCount,
    this.showReplay = false,
    this.showFastPcd = false,
    this.selectionMode = false,
    this.selected = false,
    this.onLongPress,
  });

  /// 文件模型。
  final RecordedFile file;

  /// 点云文件的 `POINTS` 数量（解析失败 / 非 PCD 时为 `null`）。
  final int? pointCount;

  /// 是否在「更多」菜单里显示「回放测试」（仅录包 + 宿主提供回调时为 true）。
  final bool showReplay;

  /// 是否在「更多」菜单里显示「快速出 PCD」（仅录包 + 宿主提供回调时为 true）。
  final bool showFastPcd;

  /// 多选模式：左侧显示圆形勾选框、隐藏 3 点菜单；点按由宿主切换选中。
  final bool selectionMode;

  /// 多选模式下当前文件是否已选中（高亮边框 + 浅蓝底 + 勾选）。
  final bool selected;

  /// 点按整卡（普通模式：打开查看器 / 录包弹层；多选模式：切换选中）。
  final VoidCallback onTap;

  /// 长按整卡（文件管理页用于进入多选并选中该文件）。
  final VoidCallback? onLongPress;

  /// 「更多」菜单选择后的回调。
  final ValueChanged<RecordedFileAction> onAction;

  @override
  Widget build(BuildContext context) {
    final isMap = file.isMap;
    final semanticParts = <String>[
      file.displayLabel,
      file.name,
      file.formattedSize,
      file.formattedTime,
      if (pointCount != null) 'POINTS $pointCount',
    ];
    final decoration = selected
        ? BoxDecoration(
            color: const Color(0xFFEAF3FB),
            borderRadius: BorderRadius.circular(CaptureRadii.card),
            border: Border.all(
              color: CaptureColors.primary.withValues(alpha: 0.55),
              width: 1.3,
            ),
            boxShadow: const <BoxShadow>[
              BoxShadow(
                color: Color(0x0D000000),
                blurRadius: 10,
                offset: Offset(0, 2),
              ),
            ],
          )
        : captureCardDecoration();
    return Semantics(
      button: true,
      selected: selectionMode ? selected : null,
      label: selectionMode
          ? '${selected ? '已选中' : '未选中'}，${semanticParts.join('，')}'
          : semanticParts.join('，'),
      child: Material(
        color: Colors.transparent,
        child: Ink(
          decoration: decoration,
          child: InkWell(
            onTap: onTap,
            onLongPress: onLongPress,
            borderRadius: BorderRadius.circular(CaptureRadii.card),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 2, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: <Widget>[
                  SizedBox(
                    width: 36,
                    height: 36,
                    child: Center(
                      child: selectionMode
                          ? _SelectionCheck(
                              key: ValueKey<String>('file-check-${file.name}'),
                              selected: selected,
                            )
                          : isMap
                          ? const CaptureDotsIcon(size: 26)
                          : const Icon(
                              Icons.inventory_2_outlined,
                              size: 23,
                              color: CaptureColors.text,
                            ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          file.name,
                          key: ValueKey<String>('file-name-${file.name}'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w600,
                            height: 1.25,
                            color: CaptureColors.text,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Wrap(
                          spacing: 6,
                          runSpacing: 2,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: <Widget>[
                            _KindTag(label: file.displayLabel, isMap: isMap),
                            if (isMap) ...<Widget>[
                              _MetaText(
                                textKey: ValueKey<String>(
                                  'file-points-${file.name}',
                                ),
                                text:
                                    'POINTS ${pointCount == null ? '—' : formatThousands(pointCount!)}',
                                color: CaptureColors.primary,
                                emphasized: true,
                              ),
                              const _Dot(),
                            ],
                            _MetaText(
                              textKey: ValueKey<String>(
                                'file-size-${file.name}',
                              ),
                              text: file.formattedSize,
                            ),
                            const _Dot(),
                            _MetaText(
                              textKey: ValueKey<String>(
                                'file-time-${file.name}',
                              ),
                              text: file.formattedTime,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (selectionMode)
                    const SizedBox(width: 12)
                  else
                    PopupMenuButton<RecordedFileAction>(
                      key: ValueKey<String>('file-more-${file.name}'),
                      tooltip: '更多操作',
                      padding: EdgeInsets.zero,
                      icon: const Icon(
                        Icons.more_vert_rounded,
                        size: 22,
                        color: CaptureColors.muted,
                      ),
                      color: CaptureColors.surface,
                      surfaceTintColor: Colors.transparent,
                      elevation: 6,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: const BorderSide(color: CaptureColors.border),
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
                              color: CaptureColors.textSoft,
                            ),
                            if (showReplay && file.isArchive)
                              _actionItem(
                                key: ValueKey<String>(
                                  'file-action-replay-${file.name}',
                                ),
                                action: RecordedFileAction.replay,
                                icon: Icons.play_circle_outline_rounded,
                                label: '回放测试',
                                color: CaptureColors.primary,
                              ),
                            if (showFastPcd && file.isArchive)
                              _actionItem(
                                key: ValueKey<String>(
                                  'file-action-fastpcd-${file.name}',
                                ),
                                action: RecordedFileAction.fastPcd,
                                icon: Icons.bolt_rounded,
                                label: '快速出 PCD',
                                color: CaptureColors.primary,
                              ),
                            _actionItem(
                              key: ValueKey<String>(
                                'file-action-rename-${file.name}',
                              ),
                              action: RecordedFileAction.rename,
                              icon: Icons.drive_file_rename_outline_rounded,
                              label: '重命名',
                              color: CaptureColors.textSoft,
                            ),
                            _actionItem(
                              key: ValueKey<String>(
                                'file-action-delete-${file.name}',
                              ),
                              action: RecordedFileAction.delete,
                              icon: Icons.delete_outline_rounded,
                              label: '删除',
                              color: CaptureColors.danger,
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
      height: 42,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 19, color: color),
          const SizedBox(width: 9),
          Text(
            label,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w500,
              height: 1.25,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

/// 多选模式下的圆形勾选框（Capture 浅色风格）：选中 = 主色实心 + 白色对勾。
class _SelectionCheck extends StatelessWidget {
  const _SelectionCheck({super.key, required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: Container(
        width: 22,
        height: 22,
        decoration: BoxDecoration(
          color: selected ? CaptureColors.primary : CaptureColors.surface,
          shape: BoxShape.circle,
          border: Border.all(
            color: selected
                ? CaptureColors.primary
                : CaptureColors.borderStrong,
            width: 1.6,
          ),
        ),
        child: selected
            ? const Icon(Icons.check_rounded, size: 15, color: Colors.white)
            : null,
      ),
    );
  }
}

/// 类别徽标（`点云 · PCD` / `录包 · ZZ` / `录包 · PCAP`）。
class _KindTag extends StatelessWidget {
  const _KindTag({required this.label, required this.isMap});

  final String label;
  final bool isMap;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: isMap ? CaptureColors.activeFill : CaptureColors.bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          height: 1.2,
          letterSpacing: 0.2,
          color: isMap ? CaptureColors.primary : CaptureColors.muted,
        ),
      ),
    );
  }
}

/// 元信息文本（`POINTS n` / 大小 / 修改时间），key 直接落在 [Text] 上。
class _MetaText extends StatelessWidget {
  const _MetaText({
    required this.text,
    this.textKey,
    this.color,
    this.emphasized = false,
  });

  final String text;
  final Key? textKey;
  final Color? color;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      key: textKey,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 12,
        fontWeight: emphasized ? FontWeight.w600 : FontWeight.w500,
        height: 1.3,
        color: color ?? CaptureColors.muted,
        fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
      ),
    );
  }
}

/// 元信息之间的分隔点。
class _Dot extends StatelessWidget {
  const _Dot();

  @override
  Widget build(BuildContext context) {
    return const Text(
      '·',
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        height: 1.3,
        color: CaptureColors.faint,
      ),
    );
  }
}
