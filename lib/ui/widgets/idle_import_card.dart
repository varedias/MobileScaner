import 'package:flutter/material.dart';

import '../../theme.dart';
import 'pt_buttons.dart';

/// Simple centered import card shown when there is no session, no point cloud
/// and no import in progress.
///
/// The simplified UI deliberately has no illustration, demo button, live-capture
/// entry or project management here — only the PCAP/ZZ import call to action.
/// The embedded Capture PCD viewer always paints a dark background, so the card
/// is dark glass with light ink (the old light-map variant is gone).
class IdleImportCard extends StatelessWidget {
  const IdleImportCard({
    super.key,
    required this.onPick,
    required this.enabled,
    this.compact = false,
  });

  static const String title = '选择录包开始建图';
  static const String caption = '支持 .pcap 与 .zz 后缀 · Mid‑360 点云 + IMU';
  static const String buttonLabel = '选择 PCAP / ZZ 文件';
  static const String engineHint = '可在右上角切换 SLAM 引擎';

  /// Invokes `controller.pickPcap()`.
  final VoidCallback onPick;

  /// False while an action is in flight (busy / importing), which dims the
  /// primary button.
  final bool enabled;

  /// Short (landscape) layout: icon, copy and button on one row.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    const titleColor = PtColors.text;
    const captionColor = PtColors.muted;
    const hintColor = PtColors.muted;
    const surface = Color(0xF212222F);
    const border = Color(0xFF26414F);

    final iconTile = Container(
      width: compact ? 38 : 44,
      height: compact ? 38 : 44,
      decoration: BoxDecoration(
        color: const Color(0xFF17343E),
        borderRadius: BorderRadius.circular(compact ? 11 : 13),
        border: Border.all(color: const Color(0xFF234653)),
      ),
      child: Icon(
        Icons.file_upload_outlined,
        size: compact ? 19 : 22,
        color: PtColors.accent,
      ),
    );

    final titleText = Text(
      title,
      key: const ValueKey<String>('idle-title'),
      textAlign: compact ? TextAlign.left : TextAlign.center,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: compact ? 18 : 21,
        fontWeight: FontWeight.w700,
        height: 1.25,
        letterSpacing: -0.2,
        color: titleColor,
      ),
    );

    final captionText = Text(
      caption,
      key: const ValueKey<String>('idle-caption'),
      textAlign: compact ? TextAlign.left : TextAlign.center,
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: compact ? 11.5 : 12,
        fontWeight: FontWeight.w500,
        height: 1.45,
        color: captionColor,
      ),
    );

    final hint = const Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        Icon(Icons.memory_rounded, size: 13, color: hintColor),
        SizedBox(width: 4),
        Flexible(
          child: Text(
            engineHint,
            key: ValueKey<String>('idle-engine-hint'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              height: 1.3,
              color: hintColor,
            ),
          ),
        ),
      ],
    );

    final button = PtPrimaryButton(
      key: const ValueKey<String>('idle-pick'),
      label: buttonLabel,
      icon: Icons.folder_open_rounded,
      expand: !compact,
      height: compact ? 40 : 46,
      onPressed: enabled ? onPick : null,
    );

    final decoration = BoxDecoration(
      color: surface,
      borderRadius: BorderRadius.circular(compact ? 18 : 22),
      border: Border.all(color: border),
      boxShadow: <BoxShadow>[
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.32),
          blurRadius: compact ? 20 : 26,
          offset: const Offset(0, 10),
        ),
      ],
    );

    if (compact) {
      return Container(
        key: const ValueKey<String>('idle-import-card'),
        constraints: const BoxConstraints(maxWidth: 600),
        decoration: decoration,
        padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
        child: Row(
          children: <Widget>[
            iconTile,
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  titleText,
                  const SizedBox(height: 2),
                  captionText,
                  const SizedBox(height: 4),
                  hint,
                ],
              ),
            ),
            const SizedBox(width: 10),
            button,
          ],
        ),
      );
    }

    return Container(
      key: const ValueKey<String>('idle-import-card'),
      constraints: const BoxConstraints(maxWidth: 320),
      decoration: decoration,
      padding: const EdgeInsets.fromLTRB(14, 16, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Center(child: iconTile),
          const SizedBox(height: 10),
          titleText,
          const SizedBox(height: 5),
          captionText,
          const SizedBox(height: 14),
          button,
          const SizedBox(height: 8),
          Center(child: hint),
        ],
      ),
    );
  }
}
